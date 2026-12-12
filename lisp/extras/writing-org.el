;;; writing-org.el --- Wrap prose and emphasize Org headings -*- lexical-binding: t; -*-

;;; Commentary:
;; Use built-in faces so code and tables retain their default spacing.

;;; Code:

(defun my/writing-org ()
  "Use a little more space and stronger headings in Org buffers."
  (setq-local line-spacing 0.15)
  (visual-line-mode 1)
  (unless (assq 'org-level-1 face-remapping-alist)
    (face-remap-add-relative 'org-level-1 :height 1.2 :weight 'bold)
    (face-remap-add-relative 'org-level-2 :height 1.1 :weight 'bold)))

(add-hook 'org-mode-hook #'my/writing-org)
(add-hook 'text-mode-hook #'visual-line-mode)

(provide 'writing-org)
;;; writing-org.el ends here
