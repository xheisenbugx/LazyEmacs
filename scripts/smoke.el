;;; smoke.el --- Exercise an interactive terminal or graphical daemon client -*- lexical-binding: t; -*-

;;; Commentary:
;; Run in a disposable installation.  Exit the terminal with the result,
;; or signal an error to the client that evaluated this file in a daemon.

;;; Code:

(defun lazyemacs-smoke ()
  "Exercise real windows and keyboard navigation without icon fonts."
  (when lazyemacs-failed-modules (error "Broken modules %S" lazyemacs-failed-modules))
  (let ((lazyemacs-icons nil)
        (frame (if (daemonp) (seq-find #'display-graphic-p (visible-frame-list))
                 (selected-frame))))
    (unless frame (error "No graphical client frame"))
    (with-selected-frame frame
      (unless (or (daemonp) (and (= 80 (frame-width)) (= 24 (frame-total-lines))))
        (error "Expected an 80x24 terminal"))
      (sit-for 0.3)
      (lazyemacs-dashboard)
      (unless (button-at (point)) (error "Dashboard does not start on an action"))
      (forward-button 1)
      (let ((target (get-text-property (point) 'target)))
        (when (daemonp)
          (set-frame-size frame 100 45)
          (sit-for 0.3)
          (lazyemacs-dashboard--resize (selected-window))
          (set-frame-size frame 65 22)
          (sit-for 0.3)
          (lazyemacs-dashboard--resize (selected-window)))
        (unless (and target (equal target (get-text-property (point) 'target)))
          (error "Lost selected dashboard action")))
      (dolist (theme (list my/light-theme my/dark-theme))
        (my/load-theme theme)
        (redisplay t)
        (unless (memq theme custom-enabled-themes) (error "Theme failed %s" theme)))
      (message "LazyEmacs display checks passed")
      t)))

(if (daemonp) (lazyemacs-smoke)
  (add-hook 'emacs-startup-hook
            (lambda ()
              (condition-case err (progn (lazyemacs-smoke) (kill-emacs 0))
                (error (message "Display check failed %S" err) (kill-emacs 1))))
            99))

;;; smoke.el ends here
