;;; init-languages.el --- Native modes with dependable fallbacks -*- lexical-binding: t; -*-
;;; Commentary:
;; Probe installed grammars once, not for every file or Consult preview.
;; Compilation and downloading remain explicit user actions.
;;; Code:
(require 'treesit)
(require 'cl-lib)
(require 'seq)

(defvar lazyemacs-languages
  '(("JSON" ("vscode-json-language-server")
     ((json-mode json-ts-mode (json)) (js-json-mode json-ts-mode (json))))
    ("TypeScript/JavaScript" ("typescript-language-server")
     ((typescript-mode typescript-ts-mode (typescript)) (js-mode js-ts-mode (javascript)))
     (tsx-ts-mode jsx-ts-mode))
    ("Python" ("basedpyright-langserver" "pyright-langserver" "pylsp")
     ((python-mode python-ts-mode (python))))
    ("Go" ("gopls") ((go-mode go-ts-mode (go))))
    ("Rust" ("rust-analyzer") ((rust-mode rust-ts-mode (rust))))
    ("CSS" ("vscode-css-language-server") ((css-mode css-ts-mode (css))))
    ("HTML" ("vscode-html-language-server") nil (html-mode html-ts-mode mhtml-mode))
    ("YAML" ("yaml-language-server") ((yaml-mode yaml-ts-mode (yaml))))
    ("Dockerfile" ("docker-langserver") ((dockerfile-mode dockerfile-ts-mode (dockerfile))))
    ("Lua" ("lua-language-server") ((lua-mode lua-ts-mode (lua))))
    ("Shell" ("bash-language-server") ((sh-mode bash-ts-mode (bash))) nil
     lazyemacs-bash-buffer-p)
    ("TOML" nil ((conf-toml-mode toml-ts-mode (toml)))))
  "Ordered rows of name, servers, mode mappings, extra modes and guard.
JSON precedes JS because js-json-mode derives from js-mode.")

(defun lazyemacs-bash-buffer-p ()
  "Return non-nil for dialects served by bash-language-server."
  (memq (bound-and-true-p sh-shell) '(sh bash)))

(defun lazyemacs-language-buffer-modes (entry)
  "Return all the major modes of ENTRY, with native modes first."
  (delete-dups (append (mapcar #'cadr (nth 2 entry))
                       (mapcar #'car (nth 2 entry)) (copy-sequence (nth 3 entry)))))

(defun lazyemacs-current-language ()
  "Return the language specification for this buffer."
  (seq-find (lambda (entry)
              (and (apply #'derived-mode-p (lazyemacs-language-buffer-modes entry))
                   (or (null (nth 4 entry)) (funcall (nth 4 entry)))))
            lazyemacs-languages))

(defvar lazyemacs-language-modes (seq-mapcat (lambda (row) (copy-sequence (nth 2 row)))
                                            lazyemacs-languages)
  "Mode mappings, including private entries.")

(defun lazyemacs-language-hooks (entry)
  "Enable deferred server startup for all eligible modes of ENTRY."
  (when (cadr entry)
    (dolist (mode (lazyemacs-language-buffer-modes entry))
      (add-hook (intern (format "%s-hook" mode)) #'my/lsp-ensure))))

(defun lazyemacs-register-language (entry)
  "Add a language ENTRY and its grammars, modes and hooks once."
  (cl-pushnew entry lazyemacs-languages :test #'equal)
  (dolist (mapping (nth 2 entry))
    (add-to-list 'lazyemacs-language-modes mapping t)
    (dolist (grammar (nth 2 mapping)) (add-to-list 'lazyemacs-grammars grammar t)))
  (lazyemacs-language-hooks entry)
  (lazyemacs-refresh-language-modes))

(defun lazyemacs-typescript-fallback-mode ()
  "Use regular TypeScript mode, even if TypeScript's native mode is enabled.
This preserves a non-parser fallback for TSX when only the TS grammar exists."
  (interactive)
  (typescript-mode))

(defun lazyemacs-refresh-language-modes ()
  "Select native modes whose grammars exist, preserving private remappings.
Run after installing a grammar, then reopen the file or use normal-mode."
  (interactive)
  (dolist (entry lazyemacs-language-modes)
    (pcase-let ((`(,fallback ,native ,grammars) entry))
      (let ((mapping (cons fallback native)))
        (if (and lazyemacs-prefer-tree-sitter (fboundp native)
                 (seq-every-p #'treesit-language-available-p grammars))
            (unless (assq fallback major-mode-remap-alist)
              (add-to-list 'major-mode-remap-alist mapping))
          (setq major-mode-remap-alist (delete mapping major-mode-remap-alist))))))
  ;; TSX has a separate grammar.  Without it, TypeScript mode still provides
  ;; editing, highlighting, and LSP instead of silently using Fundamental mode.
  (setf (alist-get "\\.tsx\\'" auto-mode-alist nil nil #'equal)
        (if (and lazyemacs-prefer-tree-sitter
                 (treesit-language-available-p 'tsx))
            'tsx-ts-mode 'lazyemacs-typescript-fallback-mode)))

;;; Grammar installation (the equivalent of nvim-treesitter's :TSInstall)

(defconst lazyemacs-grammar-libraries
  '(typescript-ts-mode js python go-ts-mode rust-ts-mode css-mode json-ts-mode
    yaml-ts-mode sh-script lua-ts-mode dockerfile-ts-mode toml-ts-mode)
  "Libraries whose loading registers grammar sources in Emacs 31.")

(defcustom lazyemacs-grammars
  '(typescript tsx javascript jsdoc python go gomod rust css json yaml bash lua
    dockerfile toml)
  "Grammars installed by `lazyemacs-install-grammars'."
  :type '(repeat symbol) :group 'lazyemacs)

(defun lazyemacs-install-grammars (&optional force)
  "Download and compile missing tree-sitter grammars, then enable native modes.
With prefix argument FORCE, reinstall every grammar in `lazyemacs-grammars'.
Compiling needs git and a C compiler (Xcode tools, build-essential, or MSYS2
gcc on Windows).  Nothing is downloaded automatically at startup.
Try every requested language, then signal a user error if any are unavailable,
so batch bootstrap cannot report success after a failed build."
  (interactive "P")
  (dolist (library lazyemacs-grammar-libraries)
    (require library nil t))
  (let (installed failed)
    (dolist (language lazyemacs-grammars)
      (when (or force (not (treesit-language-available-p language)))
        (if (not (assq language treesit-language-source-alist))
            (push language failed)
          (condition-case err
              (progn
                (treesit-install-language-grammar language)
                ;; Emacs catches compiler/download errors and warns instead
                ;; of signaling them.  Its return value is not a success flag.
                (if (treesit-language-available-p language)
                    (push language installed)
                  (push language failed)))
            (error (push language failed)
                   (message "Grammar %s failed: %s" language
                            (error-message-string err)))))))
    (lazyemacs-refresh-language-modes)
    (setq installed (nreverse installed)
          failed (nreverse failed))
    (message "Grammars installed: %s%s"
             (if installed (string-join (mapcar #'symbol-name installed) " ")
               "none needed")
             (if failed (format "; failed: %s (see *Messages*)"
                                (string-join (mapcar #'symbol-name failed) " "))
               ""))
    (when failed
      (user-error "Grammars unavailable: %s (see *Messages* for build errors)"
                  (string-join (mapcar #'symbol-name failed) " ")))))

(use-package typescript-mode
  :mode (("\\.[cm]?ts\\'" . typescript-mode)
         ("\\.tsx\\'" . typescript-mode)))

;; Emacs 31 declares typescript-mode as an extra parent of its native mode.
;; Define that parent's ancestry before Yasnippet merges JS/TS snippet tables;
;; an autoload alone leaves prog-mode before typescript-mode and creates a cycle.
(with-eval-after-load 'typescript-ts-mode
  (require 'typescript-mode))

(lazyemacs-refresh-language-modes)
(provide 'init-languages)
;;; init-languages.el ends here
