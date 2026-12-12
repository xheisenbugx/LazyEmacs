;;; init-development.el --- Tree-sitter, LSP, diagnostics, and formatting -*- lexical-binding: t; -*-

;;; Commentary:
;; lsp-mode is the sole Language Server Protocol client.  It integrates with
;; xref, ElDoc, Corfu, and Flycheck.  Apheleia handles asynchronous
;; format-on-save independently of the language server.

;;; Code:

(require 'seq)

(defgroup my/development nil
  "Programming and language-server settings."
  :group 'tools)

(defcustom my/lsp-visual-extras nil
  "Whether lsp-mode should continuously maintain extra visual decorations.

When non-nil, enable reference highlighting, headerline breadcrumbs, inlay
hints, and modeline code-action indicators.  These are attractive but each can
request data or rebuild overlays as point and buffers change.  Diagnostics,
completion, Eldoc, xref, and every explicit LSP command work either way."
  :type 'boolean
  :group 'my/development)

(defcustom my/lsp-diagnostics-enabled t
  "Whether LSP diagnostics should be enabled when a client starts.

This controls lsp-mode's Flycheck diagnostics integration.  Change it through
Customize for a persistent default, or use
`my/lsp-toggle-diagnostics' to toggle diagnostics during a session."
  :type 'boolean
  :group 'my/development)

(defcustom my/lsp-auto-start-delay 0.25
  "Idle seconds before automatically loading lsp-mode for a new buffer.

The short delay lets Emacs display and fontify a file before loading lsp-mode
for the first time.  `my/lsp-start' remains an immediate manual command."
  :type 'number
  :group 'my/development)

(defvar flycheck-current-errors)
(defvar flycheck-display-errors-function)
(defvar apheleia-formatters)

;; Packages loaded on demand.  Every caller requires the library or checks
;; that lsp-mode is attached first.
(declare-function apheleia--get-formatters "apheleia" (&optional interactive))
(declare-function flycheck-display-error-at-point "flycheck" ())
(declare-function flycheck-display-error-messages "flycheck" (errors))
(declare-function flycheck-error-level "flycheck" (err))
(declare-function flycheck-error-pos "flycheck" (err))
(declare-function lsp--locations-to-xref-items "lsp-mode" (locations))
(declare-function lsp--text-document-position-params "lsp-mode" (&optional identifier position))
(declare-function lsp-describe-thing-at-point "lsp-mode" ())
(declare-function lsp-enable-which-key-integration "lsp-mode" (&optional all-modes))
(declare-function lsp-execute-code-action-by-kind "lsp-mode" (command-kind))
(declare-function lsp-feature? "lsp-mode" (method))
(declare-function lsp-find-declaration "lsp-mode" (&optional display-action))
(declare-function lsp-find-type-definition "lsp-mode" (&optional display-action))
(declare-function lsp-format-region "lsp-mode" (s e))
(declare-function lsp-inlay-hints-mode "lsp-mode" (&optional arg))
(declare-function lsp-lens-refresh "lsp-lens" (&optional render? buffer))
(declare-function lsp-request "lsp-mode" (method params &rest args))
(declare-function lsp-signature-activate "lsp-mode" ())

(defvar-local my/lsp-auto-start-timer nil
  "Pending automatic lsp-mode startup timer for the current buffer.")

;;; Tree-sitter and language modes

;; Level 3 retains comprehensive syntax highlighting while avoiding the most
;; decorative and expensive level-4 captures during buffer previews.
(setq treesit-font-lock-level 3)

;; Avoid treesit-auto's global `set-auto-mode-0' advice.  On macOS it probed
;; every grammar several times for every visited or previewed file, adding
;; roughly 1.5 seconds to `find-file' and therefore to Consult previews too.
;; Use the built-in modes directly for grammars that are already installed;
;; ordinary major modes remain dependable fallbacks on other machines.
(require 'init-languages)

(use-package markdown-mode
  :mode
  (("README\\.md\\'" . gfm-mode)
   ("\\.md\\'" . markdown-mode))
  :custom
  (markdown-fontify-code-blocks-natively t)
  (markdown-command "pandoc"))

(use-package yaml-mode
  :mode "\\.ya?ml\\'")

(use-package terraform-mode
  :mode "\\.tf\\'")

(use-package dotenv-mode
  :mode "\\.env\\(?:\\..*\\)?\\'")

(use-package go-mode
  :mode "\\.go\\'")

(use-package rust-mode
  :mode "\\.rs\\'")

(use-package lua-mode
  :mode "\\.lua\\'")

(use-package dockerfile-mode
  :mode "\\(?:Dockerfile\\|Containerfile\\)\\(?:\\..*\\)?\\'")

(use-package graphql-mode
  :mode "\\.graphqls?\\'")

;; Prisma mode is not currently published in the configured ELPA archives.
;; conf-mode provides dependable comments/indentation instead of making startup
;; depend on an unversioned Git checkout.
(add-to-list 'auto-mode-alist '("\\.prisma\\'" . conf-mode))

(use-package restclient
  :mode "\\.http\\'")

(use-package editorconfig
  :demand t
  :init
  (editorconfig-mode 1))

;;; Language Server Protocol

(defun my/executable-find-any (&rest commands)
  "Return the first executable found among COMMANDS."
  (seq-some #'executable-find commands))

(defun my/lsp-add-installed-servers-to-path ()
  "Put servers installed by `SPC c m' on `exec-path'.
lsp-mode installs npm-based servers below `var/lsp/servers/npm/'.  Adding
their executable directories lets automatic startup detect them exactly like
servers installed by the system package manager."
  (let ((npm (no-littering-expand-var-file-name "lsp/servers/npm/")))
    (when (file-directory-p npm)
      (dolist (package (directory-files npm t directory-files-no-dot-files-regexp))
        (let ((bin (if (eq system-type 'windows-nt)
                       package
                     (expand-file-name "bin" package))))
          (when (file-directory-p bin)
            (add-to-list 'exec-path bin t)))))))

(my/lsp-add-installed-servers-to-path)

(defun my/language-server-available-p ()
  "Return non-nil when this buffer's language server is installed.

This guard prevents lsp-mode from prompting or emitting an error every time a
language without an installed server is opened."
  (apply #'my/executable-find-any (cadr (lazyemacs-current-language))))

(defun my/lsp-start ()
  "Start lsp-mode in the current buffer."
  (interactive)
  ;; lsp-pyright is a separate client package.  Requiring it before startup
  ;; registers basedpyright/pyright for both Python major modes.
  (when (derived-mode-p 'python-mode 'python-ts-mode)
    (require 'lsp-pyright))
  (lsp-deferred))

(defun my/lsp-ensure ()
  "Schedule lsp-mode when a local language server is installed.

Deferring the package load until Emacs is idle keeps the initial file visit and
Consult preview responsive."
  (when (and (not (lazyemacs-large-file-p))
             (not (file-remote-p default-directory))
             (or (my/language-server-available-p)
                 ;; Installation is asynchronous; detect newly installed servers.
                 (progn (my/lsp-add-installed-servers-to-path)
                        (my/language-server-available-p))))
    (when (timerp my/lsp-auto-start-timer)
      (cancel-timer my/lsp-auto-start-timer))
    (setq my/lsp-auto-start-timer
          (run-with-idle-timer
           my/lsp-auto-start-delay nil
           (lambda (buffer)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (setq my/lsp-auto-start-timer nil)
                 (when (and (not (bound-and-true-p lsp-mode))
                            (not (file-remote-p default-directory))
                            (my/language-server-available-p))
                   (my/lsp-start)))))
           (current-buffer)))))

;;; Commands used by the leader keymaps

(defun my/lsp-code-actions ()
  "Select an lsp-mode code action."
  (interactive)
  (call-interactively #'lsp-execute-code-action))

(defun my/lsp-rename ()
  "Rename the symbol at point using lsp-mode."
  (interactive)
  (call-interactively #'lsp-rename))

(defun my/lsp-organize-imports ()
  "Organize imports using lsp-mode."
  (interactive)
  (call-interactively #'lsp-organize-imports))

(defun my/lsp-source-actions ()
  "Select a source-level code action, such as fixing all or sorting imports."
  (interactive)
  (my/lsp-require-feature "textDocument/codeAction")
  (lsp-execute-code-action-by-kind "source"))

(defun my/lsp-run-codelens ()
  "Pick and run a code lens in the current buffer."
  (interactive)
  (my/lsp-require-feature "textDocument/codeLens")
  (unless (bound-and-true-p lsp-lens-mode) (lsp-lens-mode 1))
  (lsp-avy-lens))

(defun my/lsp-refresh-codelens ()
  "Refresh code lenses in the current buffer."
  (interactive)
  (my/lsp-require-feature "textDocument/codeLens")
  (lsp-lens-refresh t))

(defun my/lsp-install-server ()
  "Install a language server into LazyEmacs's state, like LazyVim's Mason.
Servers that lsp-mode cannot install automatically must be installed with
your platform's package manager or the language's own toolchain."
  (interactive)
  (require 'lsp-mode)
  (call-interactively #'lsp-install-server)
  (message "Installing in the background; reopen the file once it finishes"))

(defun my/lsp-restart ()
  "Restart the active lsp-mode workspace."
  (interactive)
  (call-interactively #'lsp-workspace-restart))

(defun my/lsp-shutdown ()
  "Shut down the active lsp-mode workspace."
  (interactive)
  (call-interactively #'lsp-workspace-shutdown))

(defun my/lsp-workspace-symbols ()
  "Select a symbol from the active lsp-mode workspace."
  (interactive)
  (call-interactively #'consult-lsp-symbols))

(defun my/lsp-file-symbols ()
  "Select file symbols using LSP when attached, otherwise Imenu."
  (interactive)
  (call-interactively
   (if (bound-and-true-p lsp-managed-mode)
       #'consult-lsp-file-symbols
     #'consult-imenu)))

(defun my/lsp-find-definitions ()
  "Use LSP definitions in managed buffers, otherwise use the xref backend."
  (interactive)
  (call-interactively
   (if (bound-and-true-p lsp-managed-mode)
       #'lsp-find-definition
     #'xref-find-definitions)))

(defun my/lsp-find-implementations ()
  "Find implementations using lsp-mode."
  (interactive)
  (call-interactively #'lsp-find-implementation))

(defun my/lsp-find-references ()
  "Use LSP references in managed buffers, otherwise use the xref backend."
  (interactive)
  (call-interactively
   (if (bound-and-true-p lsp-managed-mode)
       #'lsp-find-references
     #'xref-find-references)))

(defun my/lsp-require-feature (method)
  "Require an attached server supporting METHOD."
  (require 'lsp-mode)
  (unless (and (bound-and-true-p lsp-managed-mode) (lsp-feature? method))
    (user-error "The current LSP server does not support %s" method)))

(defun my/lsp-find-type-definition ()
  "Find the type definition at point."
  (interactive)
  (my/lsp-require-feature "textDocument/typeDefinition")
  (call-interactively #'lsp-find-type-definition))

(defun my/lsp-find-declaration ()
  "Find the declaration at point."
  (interactive)
  (my/lsp-require-feature "textDocument/declaration")
  (call-interactively #'lsp-find-declaration))

(defun my/lsp-signature-help ()
  "Show signature help without taking over Ctrl-K window navigation."
  (interactive)
  (my/lsp-require-feature "textDocument/signatureHelp")
  (lsp-signature-activate))

(defun my/lsp-toggle-inlay-hints ()
  "Toggle inlay hints in the current managed buffer."
  (interactive)
  (my/lsp-require-feature "textDocument/inlayHint")
  (lsp-inlay-hints-mode 'toggle))

(defun my/lsp-call-hierarchy (outgoing)
  "Pick incoming callers, or callees when OUTGOING is non-nil."
  ;; lsp-mode names the capability callHierarchy; the wire request uses prepare.
  (my/lsp-require-feature "textDocument/callHierarchy")
  (let* ((items (lsp-request "textDocument/prepareCallHierarchy"
                             (lsp--text-document-position-params)))
         (choices (seq-map-indexed
                   (lambda (item index)
                     (cons (format "%d: %s" (1+ index) (plist-get item :name)) item))
                   items))
         (item (cond ((null choices) (user-error "No callable symbol at point"))
                     ((null (cdr choices)) (cdar choices))
                     (t (cdr (assoc (completing-read "Symbol: " choices nil t) choices)))))
         (calls (lsp-request (if outgoing "callHierarchy/outgoingCalls"
                              "callHierarchy/incomingCalls")
                            (list :item item)))
         (locations (seq-map
                     (lambda (call)
                       (let ((target (plist-get call (if outgoing :to :from))))
                         (list :uri (plist-get target :uri)
                               :range (plist-get target :selectionRange)))) calls))
         (xrefs (lsp--locations-to-xref-items locations)))
    (unless xrefs (user-error "No %s calls" (if outgoing "outgoing" "incoming")))
    (xref-show-xrefs (lambda () xrefs) nil)))

(defun my/lsp-incoming-calls ()
  "Find callers of the symbol at point."
  (interactive)
  (my/lsp-call-hierarchy nil))

(defun my/lsp-outgoing-calls ()
  "Find callees of the symbol at point."
  (interactive)
  (my/lsp-call-hierarchy t))

(defun my/diagnostic-next-level (level count)
  "Visit COUNT diagnostics of exactly LEVEL in the current buffer."
  (require 'flycheck)
  (let* ((positions (sort
                     (delete-dups
                      (mapcar #'flycheck-error-pos
                              (seq-filter (lambda (error)
                                            (eq (flycheck-error-level error) level))
                                          flycheck-current-errors))) #'<))
         (candidates (if (< count 0)
                         (reverse (seq-filter (lambda (p) (< p (point))) positions))
                       (seq-filter (lambda (p) (> p (point))) positions)))
         (target (nth (1- (abs count)) candidates)))
    (unless target (user-error "No more %s diagnostics" level))
    (goto-char target)
    (my/show-diagnostic-at-point)))

(defun my/next-error-diagnostic (count)
  "Move forward COUNT error diagnostics."
  (interactive "p")
  (my/diagnostic-next-level 'error count))
(defun my/previous-error-diagnostic (count)
  "Move backward COUNT error diagnostics."
  (interactive "p")
  (my/diagnostic-next-level 'error (- count)))
(defun my/next-warning-diagnostic (count)
  "Move forward COUNT warning diagnostics."
  (interactive "p")
  (my/diagnostic-next-level 'warning count))
(defun my/previous-warning-diagnostic (count)
  "Move backward COUNT warning diagnostics."
  (interactive "p")
  (my/diagnostic-next-level 'warning (- count)))

;; Evil checks the outer command before it runs.  These wrappers must carry
;; their own jump property so C-o can return even after a same-file LSP jump.
(with-eval-after-load 'evil
  (dolist (command '(my/lsp-find-definitions
                     my/lsp-find-implementations
                     my/lsp-find-references
                     my/lsp-find-type-definition my/lsp-find-declaration
                     my/lsp-incoming-calls my/lsp-outgoing-calls))
    (evil-set-command-property command :jump t)))

(defun my/lsp-diagnostics ()
  "Select a diagnostic from the active lsp-mode workspace."
  (interactive)
  (call-interactively #'consult-lsp-diagnostics))

(defun my/lsp-file-diagnostics ()
  "Select a diagnostic from the current file."
  (interactive)
  (call-interactively #'consult-lsp-file-diagnostics))

;; The leader commands are wrappers, so Consult sees their names in
;; `this-command'.  Give them the same delayed automatic preview as their
;; underlying xref and consult-lsp commands.
(with-eval-after-load 'consult
  (consult-customize
   my/lsp-find-definitions my/lsp-find-implementations my/lsp-find-references
   my/lsp-diagnostics my/lsp-file-diagnostics
   my/lsp-workspace-symbols my/lsp-file-symbols
   :preview-key '(:debounce 0.4 any)))

(defun my/lsp-apply-diagnostics-default ()
  "Apply `my/lsp-diagnostics-enabled' to the current managed buffer."
  (unless my/lsp-diagnostics-enabled
    ;; lsp-mode has a diagnostics integration mode in addition to Flycheck.
    (when (bound-and-true-p lsp-diagnostics-mode)
      (lsp-diagnostics-mode -1))
    (when (bound-and-true-p flycheck-mode)
      (flycheck-mode -1))))

(defun my/lsp-toggle-diagnostics ()
  "Toggle lsp-mode Flycheck diagnostics in the current buffer.

The new value also becomes the default for managed buffers opened later in
this Emacs session.  Use Customize to persist the choice across restarts."
  (interactive)
  (unless (bound-and-true-p lsp-managed-mode)
    (user-error "Start an LSP server before toggling its diagnostics"))
  (let ((enable (not (and (bound-and-true-p lsp-diagnostics-mode)
                          (bound-and-true-p flycheck-mode)))))
    (setq my/lsp-diagnostics-enabled enable)
    (require 'lsp-diagnostics)
    (require 'flycheck)
    (if enable
        (progn
          (lsp-diagnostics-mode 1)
          (flycheck-mode 1))
      (lsp-diagnostics-mode -1)
      (flycheck-mode -1))
    (message "Diagnostics %s" (if enable "enabled" "disabled"))))

;;; lsp-mode

(defun my/lsp-mode-setup ()
  "Apply buffer-local integration after lsp-mode starts."
  (lsp-enable-which-key-integration)
  ;; Run after lsp-mode's own configure hooks have enabled their provider.
  (add-hook 'lsp-configure-hook #'my/lsp-apply-diagnostics-default t t))

(use-package lsp-mode
  :commands
  (lsp lsp-deferred lsp-format-buffer lsp-rename lsp-organize-imports
       lsp-execute-code-action lsp-find-definition lsp-find-implementation
       lsp-find-references lsp-describe-session
       lsp-workspace-restart lsp-workspace-shutdown)
  :hook
  (lsp-mode . my/lsp-mode-setup)
  :init
  ;; basedpyright is the configured Python server.  Disable ty-ls so lsp-mode
  ;; does not attach two Python servers when the optional `ty' binary exists.
  (setq lsp-disabled-clients
        (cons 'ty-ls
              (remove 'ty-ls
                      (and (boundp 'lsp-disabled-clients)
                           lsp-disabled-clients))))
  :custom
  ;; C-c L exposes lsp-mode's complete built-in command map while C-c c keeps
  ;; the smaller command set defined by this configuration.
  (lsp-keymap-prefix "C-c L")
  ;; project.el already knows our manifest files, so reuse its root directly
  ;; instead of prompting to import every new project into lsp-mode's session.
  (lsp-auto-guess-root t)
  (lsp-guess-root-without-session t)
  ;; `:none' disables lsp-mode's Company setup, not its CAPF.  The LSP CAPF
  ;; remains active and is rendered by Corfu.
  (lsp-completion-provider :none)
  (lsp-completion-enable t)
  (lsp-enable-snippet t)
  ;; Flycheck is the only diagnostics frontend.
  (lsp-diagnostics-provider :flycheck)
  ;; lsp-mode uses this timer for highlights, links, lenses, and other refresh
  ;; work.  Half a second is its documented performance-oriented setting.
  (lsp-idle-delay 0.5)
  (lsp-log-io nil)
  (lsp-keep-workspace-alive nil)
  ;; Most language servers watch their own workspace.  lsp-mode's additional
  ;; recursive watchers can become expensive in monorepos and generated trees.
  (lsp-enable-file-watchers nil)
  ;; Tree-sitter/major modes provide these presentation features without extra
  ;; protocol traffic or overlays maintained after every server notification.
  (lsp-enable-folding nil)
  (lsp-enable-links nil)
  (lsp-enable-text-document-color nil)
  (lsp-lens-enable my/lsp-visual-extras)
  ;; Keep navigation responsive by default.  Set `my/lsp-visual-extras' to t
  ;; before this module loads if the continuously updated decorations are worth
  ;; their extra requests and redisplay work on a particular setup.
  (lsp-enable-symbol-highlighting my/lsp-visual-extras)
  (lsp-headerline-breadcrumb-enable my/lsp-visual-extras)
  (lsp-modeline-code-actions-enable my/lsp-visual-extras)
  (lsp-enable-on-type-formatting nil)
  (lsp-inlay-hint-enable my/lsp-visual-extras)
  (lsp-eldoc-render-all nil)
  (lsp-session-file
   (no-littering-expand-var-file-name "lsp/session-v1"))
  (lsp-server-install-dir
   (no-littering-expand-var-file-name "lsp/servers/"))
  :config
  ;; LSP candidates have their own completion category.  Explicitly selecting
  ;; Orderless avoids a server-specific prefix-only fallback.
  (add-to-list 'completion-category-overrides
               '(lsp-capf (styles orderless))))

(use-package lsp-pyright
  :after lsp-mode
  :defer t
  :init
  (setq lsp-pyright-langserver-command
        (if (executable-find "basedpyright-langserver")
            "basedpyright"
          "pyright")))

(use-package consult-lsp
  :after (consult lsp-mode)
  :commands
  (consult-lsp-diagnostics consult-lsp-file-diagnostics
   consult-lsp-symbols consult-lsp-file-symbols)
  :config
  (consult-customize
   consult-lsp-diagnostics consult-lsp-file-diagnostics
   consult-lsp-symbols consult-lsp-file-symbols
   :preview-key '(:debounce 0.4 any)))

(mapc #'lazyemacs-language-hooks lazyemacs-languages)

(require 'init-diagnostics)

(require 'init-format)

;;; Snippets and compilation

(use-package yasnippet
  :diminish yas-minor-mode
  :hook
  ((prog-mode text-mode conf-mode) . yas-minor-mode)
  :commands (yas-insert-snippet yas-new-snippet yas-visit-snippet-file))

;; Yasnippet is only the expansion engine; it intentionally ships without a
;; general-purpose snippet library.  Install the maintained community
;; collection so common programming and text modes have useful snippets.
;; `no-littering' keeps `etc/yasnippet/snippets/' in `yas-snippet-dirs' as a
;; separate location for snippets created with `yas-new-snippet'.
(use-package yasnippet-snippets
  ;; Its autoload initializes the collection when Yasnippet first starts.  Keep
  ;; this declaration deferred so startup does not scan snippets prematurely.
  :defer t)

(use-package compile
  :ensure nil
  :commands (compile recompile project-compile)
  :custom
  (compilation-scroll-output 'first-error)
  (compilation-always-kill t)
  (compilation-ask-about-save nil))

(provide 'init-development)
;;; init-development.el ends here
