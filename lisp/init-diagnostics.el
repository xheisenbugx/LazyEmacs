;;; init-diagnostics.el --- Diagnostics and documentation -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep help and local diagnostics available without a language server.

;;; Code:

(defvar flycheck-display-errors-function)
(declare-function flycheck-display-error-messages "flycheck" (errors))
(declare-function flycheck-display-error-at-point "flycheck" ())


;;; Diagnostics and documentation

(defun my/show-diagnostic-at-point ()
  "Show diagnostics explicitly in the echo area, without opening Eldoc."
  (interactive)
  (require 'flycheck)
  (let ((flycheck-display-errors-function #'flycheck-display-error-messages))
    (flycheck-display-error-at-point)))

(defun my/show-documentation ()
  "Show documentation for the symbol at point now, like LazyVim's K.
Attached language servers answer a hover request, Emacs Lisp uses Helpful,
and every other buffer asks ElDoc afresh instead of redisplaying its last
result."
  (interactive)
  (cond
   ((and (bound-and-true-p lsp-managed-mode)
         (lsp-feature? "textDocument/hover"))
    (lsp-describe-thing-at-point))
   ((derived-mode-p 'emacs-lisp-mode 'lisp-interaction-mode 'lisp-data-mode)
    (let ((symbol (symbol-at-point)))
      (unless symbol (user-error "No symbol at point"))
      (if (require 'helpful nil t) (helpful-symbol symbol) (describe-symbol symbol))))
   ;; An interactive request bypasses ElDoc's "same position" cache and its
   ;; buffer display function pops up the result.
   (t (eldoc-print-current-symbol-info t))))

;; Evil's K runs `evil-lookup'; pointing it here keeps K an ordinary Evil
;; binding that mode-local maps (Magit, Dired) can still override.
(with-eval-after-load 'evil
  (setq evil-lookup-func #'my/show-documentation))

(use-package flycheck
  :commands
  (flycheck-list-errors flycheck-next-error flycheck-previous-error)
  :custom
  ;; lsp-mode uses Flycheck's idle-change refresh to redisplay diagnostics that
  ;; the server pushed while a buffer is modified.  A generous delay keeps
  ;; that necessary refresh away from active typing.
  (flycheck-check-syntax-automatically '(save mode-enabled idle-change))
  (flycheck-idle-change-delay 0.8)
  ;; Keep error underlines/list navigation, but do not feed errors to Eldoc
  ;; or show them automatically when point lands on an error.
  (flycheck-display-errors-function nil)
  (flycheck-indication-mode 'right-fringe)
  (flycheck-emacs-lisp-load-path 'inherit)
  ;; Checkdoc's docstring style rules flood private configuration and
  ;; scratch files with warnings; keep the byte-compiler checker only.
  (flycheck-disabled-checkers '(emacs-lisp-checkdoc)))

(defun my/flycheck-without-lsp ()
  "Check this file with Flycheck's own checkers when no server will.
Emacs Lisp files use the byte compiler checker; shell scripts use ShellCheck
when it is installed and bash-language-server is not.  Unsaved, remote and
LSP-managed buffers are left alone."
  (when (and buffer-file-name (not (lazyemacs-large-file-p))
             (not (file-remote-p buffer-file-name))
             (not (my/language-server-available-p))
             (or (derived-mode-p 'emacs-lisp-mode)
                 (executable-find "shellcheck")))
    (require 'flycheck)
    (flycheck-mode 1)))

(add-hook 'emacs-lisp-mode-hook #'my/flycheck-without-lsp)
(add-hook 'sh-mode-hook #'my/flycheck-without-lsp)
(add-hook 'bash-ts-mode-hook #'my/flycheck-without-lsp)

(use-package consult-flycheck
  :after (consult flycheck)
  :commands consult-flycheck)

(use-package eldoc
  :ensure nil
  :custom
  (eldoc-idle-delay 0.35)
  (eldoc-echo-area-use-multiline-p nil)
  (eldoc-documentation-strategy #'eldoc-documentation-compose-eagerly))

(provide 'init-diagnostics)
;;; init-diagnostics.el ends here
