;;; workflow-early.el --- Practical startup options -*- lexical-binding: t; -*-
;; Merge into user/early.el. See docs/examples.md for prerequisites and checks.
(setq lazyemacs-dashboard nil
      lazyemacs-org-directory (expand-file-name "notes/" (getenv "HOME"))
      lazyemacs-extras '(editor-subword ui-relative-numbers))
