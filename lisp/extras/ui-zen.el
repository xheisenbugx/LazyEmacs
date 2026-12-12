;;; ui-zen.el --- Zen mode on SPC u z: centered text without distractions -*- lexical-binding: t; -*-

;;; Commentary:
;; A small built-in stand-in for LazyVim's Snacks zen mode (or the olivetti
;; package): `SPC u z' centers the current buffer in its window with wide
;; margins and hides line numbers and the mode line.  Toggle it again to
;; restore them.  `my/zen-width' sets the width of the text column.

;;; Code:

(defcustom my/zen-width 100
  "Text width, in columns, of buffers in `my/zen-mode'."
  :type 'integer :group 'lazyemacs)

(defvar-local my/zen--saved nil
  "Settings replaced by `my/zen-mode', restored when it is turned off.")

(defvar my/zen--buffers nil)
(defvar my/zen-mode)

(defun my/zen--update-margins (&optional frame)
  "Center Zen windows on FRAME.  Restore only margins owned by Zen."
  (dolist (win (window-list frame 'nomini))
    (let ((saved (window-parameter win 'my/zen-margins)))
      (cond
       ((buffer-local-value 'my/zen-mode (window-buffer win))
        (unless (eq (car saved) (window-buffer win))
          (set-window-parameter win 'my/zen-margins (cons (window-buffer win) (window-margins win))))
        (let ((margin (max 0 (/ (- (window-total-width win) my/zen-width) 2))))
          (set-window-margins win margin margin)))
       (saved
        ;; A new buffer may already have installed its own margins.
        (when (eq (car saved) (window-buffer win))
          (set-window-margins win (cadr saved) (cddr saved)))
        (set-window-parameter win 'my/zen-margins nil))))))

(defun my/zen--stop ()
  "Release buffer and frame resources on mode change or buffer death."
  (setq my/zen-mode nil
        my/zen--buffers (delq (current-buffer) my/zen--buffers))
  (remove-hook 'kill-buffer-hook #'my/zen--stop t)
  (remove-hook 'change-major-mode-hook #'my/zen--stop t)
  (unless my/zen--buffers
    (remove-hook 'window-size-change-functions #'my/zen--update-margins)
    (remove-hook 'window-buffer-change-functions #'my/zen--update-margins))
  (when my/zen--saved
    (setq-local mode-line-format (car my/zen--saved))
    (when (cadr my/zen--saved) (display-line-numbers-mode 1))
    (setq my/zen--saved nil))
  (mapc #'my/zen--update-margins (frame-list)))

(define-minor-mode my/zen-mode
  "Center this buffer and hide its line numbers and mode line."
  :lighter " Zen"
  (if (not my/zen-mode) (my/zen--stop)
    (unless my/zen--saved
      (setq my/zen--saved (list mode-line-format (bound-and-true-p display-line-numbers-mode)))
      (setq-local mode-line-format nil)
      (display-line-numbers-mode -1)
      (push (current-buffer) my/zen--buffers)
      (add-hook 'kill-buffer-hook #'my/zen--stop nil t)
      (add-hook 'change-major-mode-hook #'my/zen--stop nil t)
      (add-hook 'window-size-change-functions #'my/zen--update-margins)
      (add-hook 'window-buffer-change-functions #'my/zen--update-margins)
      (mapc #'my/zen--update-margins (frame-list)))))

(with-eval-after-load 'init-keymaps
  (keymap-set my/leader-ui-map "z" '("Zen mode" . my/zen-mode)))

(provide 'ui-zen)
;;; ui-zen.el ends here
