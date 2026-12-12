;;; init-core.el --- Safe defaults, persistence, and platform integration -*- lexical-binding: t; -*-

;;; Commentary:
;; This module contains behavior that should be available everywhere, before
;; any UI or programming-language package is loaded.

;;; Code:

(setq load-prefer-newer t
      use-short-answers t
      sentence-end-double-space nil
      require-final-newline t
      kill-do-not-save-duplicates t
      kill-ring-max 300
      save-interprogram-paste-before-kill t
      read-process-output-max (* 4 1024 1024)
      process-adaptive-read-buffering nil
      ;; Git is the only configured VCS.  Avoid probing every built-in backend
      ;; whenever a local file is visited.
      vc-handled-backends '(Git)
      confirm-kill-emacs #'y-or-n-p
      use-dialog-box nil
      use-file-dialog nil)

;; Emacs 31 warns about third-party files without a lexical-binding cookie
;; (for example yasnippet-snippets).  Users can't fix those files, and the
;; *Warnings* popup at startup lands in a side window over the restored
;; layout.  Suppressing the type keeps it in the *Warnings* log, unshown.
(require 'warnings)
(add-to-list 'warning-suppress-types '(files missing-lexbind-cookie))

;; Prefer UTF-8 at every boundary unless a file explicitly declares otherwise.
(set-language-environment "UTF-8")
(prefer-coding-system 'utf-8-unix)
(set-default-coding-systems 'utf-8-unix)

;; Recovery files live in ignored state directories, away from source trees.
(let ((backups (locate-user-emacs-file "var/backups/"))
      (autosaves (locate-user-emacs-file "var/auto-save/")))
  (make-directory backups t)
  (make-directory autosaves t)
  (setq make-backup-files lazyemacs-enable-recovery
        backup-inhibited (not lazyemacs-enable-recovery)
        backup-directory-alist `(("." . ,backups))
        backup-by-copying t
        version-control t
        kept-new-versions 6
        kept-old-versions 2
        delete-old-versions t
        auto-save-default lazyemacs-enable-recovery
        auto-save-file-name-transforms `((".*" ,autosaves t))
        auto-save-list-file-prefix (expand-file-name ".saves-" autosaves)
        create-lockfiles t))

;; macOS Command becomes Super, Option stays Meta, and right Option remains
;; available for entering accented/international characters.
;; These variables exist only in macOS builds; declare them so the module
;; byte-compiles cleanly on Linux and Windows too.
(defvar mac-command-modifier)
(defvar mac-option-modifier)
(defvar mac-right-option-modifier)
(defvar ns-use-proxy-icon)
(when (eq system-type 'darwin)
  (setq mac-command-modifier 'super
        mac-option-modifier 'meta
        mac-right-option-modifier 'none
        ns-use-proxy-icon nil
        frame-resize-pixelwise t))

(use-package diminish
  :demand t)

(defcustom lazyemacs-performance 'balanced
  "GC scheduling preset.  Balanced keeps the original settings."
  :type '(choice (const balanced) (const low-memory) (const throughput))
  :group 'lazyemacs)

(defcustom lazyemacs-large-file-bytes (* 5 1024 1024)
  "Skip automatic language services and decorations above this many bytes.
Set nil to disable the size limit."
  :type '(choice (const nil) natnum) :group 'lazyemacs)

(defun lazyemacs-large-file-p ()
  "Check the size of this buffer without accessing the file system."
  (and lazyemacs-large-file-bytes
       (> (1- (or (position-bytes (point-max)) (point-max))) lazyemacs-large-file-bytes)))

(defun lazyemacs-lighten-large-buffer ()
  "Avoid expensive decoration and completion in large buffers."
  (when (lazyemacs-large-file-p)
    (setq-local corfu-auto nil)
    (dolist (mode '(indent-bars-mode display-line-numbers-mode hl-todo-mode))
      (when (bound-and-true-p buffer-file-name)
        (when (and (boundp mode) (symbol-value mode)) (funcall mode -1))))))

(add-hook 'prog-mode-hook #'lazyemacs-lighten-large-buffer 95)

;; gcmh raises the allocation threshold while typing and collects while idle.
;; Balanced keeps the previous 1 GiB threshold.  Lower thresholds can
;; trade resident memory for more frequent pauses in large projects.
(use-package gcmh
  :demand t
  :diminish
  :custom
  (gcmh-low-cons-threshold (* 16 1024 1024))
  (gcmh-high-cons-threshold
   (* 1024 1024 (pcase lazyemacs-performance ('low-memory 128) ('throughput 1536) (_ 1024))))
  ;; Wait for a genuine pause instead of collecting between picker keystrokes.
  (gcmh-idle-delay (pcase lazyemacs-performance ('low-memory 3) ('throughput 20) (_ 15)))
  :config
  (gcmh-mode 1))

;; GUI applications launched from the Dock, a desktop launcher, or systemd do
;; not inherit the interactive shell's PATH.  Import it early so lsp-mode,
;; formatters, ripgrep, and Ghostel find the same tools as your terminal.
;; Windows GUI Emacs already receives the system PATH.
(use-package exec-path-from-shell
  :if (and (memq system-type '(darwin gnu/linux berkeley-unix))
           (or (daemonp) (memq window-system '(mac ns x pgtk))))
  :demand t
  :custom
  (exec-path-from-shell-variables
   '("PATH" "MANPATH" "GOPATH" "PYENV_ROOT" "NVM_DIR" "MISE_DATA_DIR"))
  :config
  (exec-path-from-shell-initialize))

;;; Persistent history

(use-package savehist
  :ensure nil
  :init
  (savehist-mode 1)
  :custom
  (history-length 1000)
  (savehist-autosave-interval 60)
  ;; The kill ring is deliberately not saved: it often holds passwords and
  ;; tokens copied in passing, and savehist writes it to disk in plain text.
  (savehist-additional-variables
   '(search-ring regexp-search-ring)))

(use-package saveplace
  :ensure nil
  :init
  (save-place-mode 1))

(defvar my/recentf-save-timer nil "Periodic recent-file save timer.")

(use-package recentf
  :ensure nil
  :init
  (recentf-mode 1)
  :custom
  (recentf-max-saved-items 500)
  (recentf-auto-cleanup 'never)
  ;; Privileged TRAMP methods are never offered again as recent files.
  ;; Other remote files are kept; the dashboard and pickers list them without
  ;; connecting.
  (recentf-exclude
   '("/tmp/" "/ssh:" "[/|]\\(?:sudo\\|su\\|doas\\|sudoedit\\):"
     "COMMIT_EDITMSG" "git-rebase-todo"))
  :config
  ;; Save periodically, not only on exit.  Waiting for the first interval keeps
  ;; this disk write away from the first picker or automatic LSP startup.
  (when (timerp my/recentf-save-timer)
    (cancel-timer my/recentf-save-timer))
  (setq my/recentf-save-timer
        (run-at-time (* 5 60) (* 5 60) #'recentf-save-list)))

(use-package so-long
  :ensure nil
  :init
  ;; Protect the editor from pathological one-line/minified files.
  (global-so-long-mode 1))

(use-package autorevert
  :ensure nil
  :init
  (global-auto-revert-mode 1)
  :custom
  ;; Prefer file notifications (FSEvents, inotify, w32notify) over scanning
  ;; every buffer each interval.
  ;; Dired and other non-file buffers remain manually refreshable with `g'.
  (auto-revert-avoid-polling t)
  (global-auto-revert-non-file-buffers nil)
  (auto-revert-verbose nil))

(use-package uniquify
  :ensure nil
  :custom
  ;; Show enough of a path to distinguish buffers with identical filenames.
  (uniquify-buffer-name-style 'forward)
  (uniquify-separator " / ")
  (uniquify-after-kill-buffer-p t))

;;; Small configuration helpers

(defun my/open-init-file ()
  "Open the main configuration entry point."
  (interactive)
  (find-file (expand-file-name "config.el" lazyemacs-user-directory)))

(defun my/reload-init-file ()
  "Evaluate one configuration module explicitly.
Restart Emacs after changing early-init.el or package initialization."
  (interactive)
  (let* ((directory (expand-file-name "lisp/" lazyemacs-root-directory))
         (file (completing-read "Reload module: "
                                (directory-files directory nil "\\.el\\'") nil t)))
    (when (member file '("init-packages.el" "init-package-policy.el" "init-lsp-booster.el"))
      (user-error "Restart Emacs after changing package initialization or LSP transport"))
    (load-file (expand-file-name file directory))
    (message "Evaluated %s; removed settings may still require a restart" file)))

(defun my/copy-buffer-file-name ()
  "Copy the current file or Dired directory path to the kill ring."
  (interactive)
  (if-let* ((path (or buffer-file-name
                     (and (derived-mode-p 'dired-mode)
                          default-directory))))
      (progn
        (kill-new (abbreviate-file-name path))
        (message "Copied %s" (abbreviate-file-name path)))
    (user-error "The current buffer is not visiting a file or directory")))

;; A server makes subsequent `emacsclient' invocations effectively instant.
;; Batch validation must not leave a background server behind.
(declare-function server-running-p "server" (&optional name))
(use-package server
  :ensure nil
  :if (not noninteractive)
  :config
  (unless (server-running-p)
    (server-start)))

(provide 'init-core)
;;; init-core.el ends here
