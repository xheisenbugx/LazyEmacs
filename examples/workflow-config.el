;;; workflow-config.el --- Practical late overrides -*- lexical-binding: t; -*-
;; Merge into user/config.el; modules, extras and Customize have loaded already.
;; Keep relative numbers in code, but hide them in prose.
(add-hook 'text-mode-hook (lambda () (display-line-numbers-mode -1)))
(with-eval-after-load 'org
  (setq org-log-done 'time))

;; C-c followed by a letter is reserved for users. Do not overwrite an existing
;; personal prefix; choose another unused letter if this check reports a clash.
(defvar my/workflow-map (make-sparse-keymap))
(let ((binding (keymap-lookup global-map "C-c U")))
  (unless (or (null binding) (eq binding my/workflow-map))
    (user-error "C-c U already has a binding; choose an unused personal prefix")))
(keymap-set my/workflow-map "r" #'recompile)
(keymap-set my/workflow-map "s" #'lazyemacs-sesh-save)
(keymap-set my/workflow-map "c" #'lazyemacs-sesh-connect)
(keymap-global-set "C-c U" my/workflow-map)

;; Keep Python's classic mode even when its tree-sitter grammar is installed.
;; A private remapping survives lazyemacs-refresh-language-modes.
(setf (alist-get 'python-mode major-mode-remap-alist) 'python-mode)

;; Declaration only: no directory is created, file visited or command run here.
;; Change this root to your own project before connecting via SPC f p.
(lazyemacs-define-session "notes"
  :root (expand-file-name "notes/" (getenv "HOME"))
  :layouts '(("write" :file "README.md") ("files" :dired ".")))
