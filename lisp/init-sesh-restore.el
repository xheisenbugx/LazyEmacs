;;; init-sesh-restore.el --- Recover saved windows and buffers -*- lexical-binding: t; -*-

;;; Commentary:
;; Restore one layout at a time without sacrificing the saved copy.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'seq)
(require 'subr-x)

(defvar-local lazyemacs-sesh--pending-spec nil)
(defvar lazyemacs-sesh--partial nil)

(defun lazyemacs-sesh--remote (spec name)
  "Offer explicit reconnection to remote SPEC instead of probing NAME."
  (let ((buffer (generate-new-buffer (format "*Reconnect %s*" name))))
    (with-current-buffer buffer
      (special-mode)
      (setq-local default-directory (expand-file-name "~/")
                  lazyemacs-sesh--pending-spec spec)
      (let ((inhibit-read-only t))
        (insert "Remote connection paused\n\n" (cadr spec) "\n\n")
        (insert-text-button
         "Reconnect" 'follow-link t 'action
         (lambda (_)
           (pcase spec
             (`(:file ,file) (find-file file))
             (`(:dired ,dir) (dired dir))
             (`(:terminal ,dir) (switch-to-buffer (my/session-restore-terminal nil name dir))))))
        (goto-char (point-min))
        (forward-button 1)))
    buffer))

;;; Restoring layouts

(defun lazyemacs-sesh--restore-buffer (spec name)
  "Recreate the buffer described by SPEC (originally called NAME), or nil."
  (pcase spec
    (`(,(or :file :dired :terminal) ,(and path (pred stringp)))
     (cond ((file-remote-p path) (lazyemacs-sesh--remote spec name))
           ((eq (car spec) :file) (and (file-readable-p path) (find-file-noselect path)))
           ((eq (car spec) :dired) (and (file-directory-p path) (dired-noselect path)))
           (t (let ((live (get-buffer name)))
                (if (and live (lazyemacs-sesh--terminal-p live)) live
                  (my/session-restore-terminal nil name path))))))
    ;; Extension buffers are restored through their registered adapters.
    (_ (run-hook-with-args-until-success 'lazyemacs-sesh-restore-buffer-functions
                                         spec name))))

(defun lazyemacs-sesh--reset-windows ()
  "Leave the selected tab with one ordinary window, selected.
Side windows (popups such as *Warnings*) cannot be the only window, so
`delete-other-windows' and `window-state-put' fail while one is selected."
  (dolist (window (window-list nil 'nomini))
    (when (and (window-live-p window) (window-parameter window 'window-side))
      (ignore-errors (delete-window window))))
  (when (window-parameter (selected-window) 'window-side)
    (select-window (window-main-window)))
  (delete-other-windows))

(defun lazyemacs-sesh--put-state (state buffers)
  "Show window STATE in the selected tab, recreating BUFFERS specs.
Missing files and directories are skipped; their windows show *scratch*."
  (when (and buffers (not state)) (setq lazyemacs-sesh--partial t))
  (let* ((fallback (get-scratch-buffer-create))
         (state (lazyemacs-sesh--map-state
                 state
                 (lambda (name)
                   (let* ((spec (cdr (assoc name buffers)))
                          (buffer (if spec
                                      (condition-case err (lazyemacs-sesh--restore-buffer spec name)
                                        (error (message "Could not open %s: %s" name
                                                        (error-message-string err)) nil))
                                    (get-buffer name))))
                     (when (and spec (not buffer)) (setq lazyemacs-sesh--partial t))
                     (buffer-name (or buffer fallback)))))))
    (lazyemacs-sesh--reset-windows)
    (when state
      (condition-case err
          (window-state-put state (selected-window) 'safe)
        (error (setq lazyemacs-sesh--partial t)
               (message "Could not restore a layout: %s" (error-message-string err))
               (lazyemacs-sesh--reset-windows)
               (switch-to-buffer fallback))))
    ;; Nothing survived: show the start screen instead of empty windows.
    (when (seq-every-p (lambda (window) (eq (window-buffer window) fallback))
                       (window-list nil 'nomini))
      (delete-other-windows)
      (if (and (bound-and-true-p lazyemacs-dashboard) (fboundp 'lazyemacs-dashboard))
          (lazyemacs-dashboard)
        (switch-to-buffer fallback)))))

(defun lazyemacs-sesh--new-tab (name root)
  "Open a tab in session NAME with project ROOT and select it."
  (if (lazyemacs-sesh--live-p name)
      (let ((tab-bar-new-tab-choice "*scratch*")) (tab-bar-new-tab))
    (project-tab-sessions-switch name))
  (unless (equal name (lazyemacs-sesh--current)) (tab-bar-change-tab-group name))
  (when root (project-tab-sessions--set-root (tab-bar--current-tab-find) root)))

(defun lazyemacs-sesh--restore (data)
  "Make the saved session DATA live and select its last active layout."
  (let ((name (plist-get data :name))
        (root (plist-get data :root))
        incomplete (done nil))
    (lazyemacs-sesh--lock name)
    (push name lazyemacs-sesh--unsaveable)
    (unwind-protect
        (progn
          (dolist (tab (or (plist-get data :tabs) '((:name nil))))
            (lazyemacs-sesh--new-tab name (and root (or (file-remote-p root) (file-directory-p root)) root))
            (when (plist-get tab :explicit) (tab-bar-rename-tab (plist-get tab :name)))
            (let ((lazyemacs-sesh--partial nil))
              (lazyemacs-sesh--put-state (plist-get tab :state) (plist-get tab :buffers))
              (when lazyemacs-sesh--partial (push (or (plist-get tab :name) "untitled") incomplete)))
            (lazyemacs-sesh--track-windows (selected-frame)))
          (let ((count (length (project-tab-sessions--tabs name))))
            (project-tab-sessions-select-tab (1+ (min (1- count) (or (plist-get data :current) 0)))))
          ;; Another module's broken data must not undo a good restore.
          (dolist (function lazyemacs-sesh-restore-functions)
            (condition-case err (funcall function data)
              (error (push (format "%s" function) incomplete)
                     (message "Could not restore part of session %s: %s"
                              name (error-message-string err)))))
          (setq done t))
      (if done
          (if incomplete
              (display-warning 'lazyemacs
                               (format "%s partly restored (%s). Autosave paused. M-x lazyemacs-sesh-save accepts the new layout."
                                       name (string-join incomplete ", ")))
            (setq lazyemacs-sesh--unsaveable (delete name lazyemacs-sesh--unsaveable)))
        ;; Drop the partial layout so nothing can save it over the good file.
        (when (lazyemacs-sesh--live-p name)
          (let* ((lazyemacs-sesh--inhibit-save t)
                 (tabs (funcall tab-bar-tabs-function))
                 ;; Any other tab, including the startup placeholder, will do.
                 (other (seq-position tabs name (lambda (tab group)
                                                  (not (equal group (alist-get 'group tab)))))))
            (ignore-errors
              (if (not other)
                  (lazyemacs-sesh--close name)
                (tab-bar-select-tab (1+ other))
                (tab-bar-close-group-tabs name)))))
        (ignore-errors (lazyemacs-sesh--unlock name))))
    ;; History metadata is stored separately from the live layout.  A legacy
    ;; save has no history ID until its next write, even when unchanged.
    (if (not (plist-get data :history-id))
        (remhash name lazyemacs-sesh--written)
      (let ((layout (map-delete (copy-sequence data) :history-id)))
        (puthash name (prin1-to-string (plist-put layout :last-used nil))
                 lazyemacs-sesh--written)))
    name))

(provide 'init-sesh-restore)
;;; init-sesh-restore.el ends here
