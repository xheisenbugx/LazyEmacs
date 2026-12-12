;;; init-sesh-layouts.el --- Session layout serialization -*- lexical-binding: t; -*-

;;; Commentary:
;; Persist only restorable windows and portable buffer descriptions.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;;; Serializing layouts

(defun lazyemacs-sesh--map-state (state function)
  "Copy window STATE, renaming each buffer with FUNCTION.
Window histories are dropped: they name buffers that are not restored."
  (cond ((not (consp state)) state)
        ((and (eq (car state) 'buffer) (consp (cdr state)) (stringp (cadr state)))
         `(buffer ,(funcall function (cadr state)) ,@(cddr state)))
        ((proper-list-p state)
         (mapcar (lambda (item) (lazyemacs-sesh--map-state item function))
                 (seq-remove (lambda (item)
                               (and (consp item) (memq (car item) '(prev-buffers next-buffers))))
                             state)))
        (t (cons (lazyemacs-sesh--map-state (car state) function)
                 (lazyemacs-sesh--map-state (cdr state) function)))))

(defun lazyemacs-sesh--window-node-p (node)
  "Return non-nil when NODE is a window in a window state tree."
  (and (consp node) (memq (car node) '(leaf hc vc))))

(defun lazyemacs-sesh--transient-node-p (node)
  "Return non-nil for side windows and popup leaves in window state NODE.
They belong to the moment (warnings, help, compilation), not the layout."
  (let ((attributes (cdr node)))
    (or (alist-get 'window-side (cdr (assq 'parameters attributes)))
        (when-let* (((eq (car node) 'leaf))
                    (name (cadr (assq 'buffer attributes)))
                    (buffer (and (stringp name) (get-buffer name))))
          (and (not (lazyemacs-sesh--buffer-spec buffer))
               (or (string-match-p "\\`\\*\\(Warnings\\|Messages\\|Backtrace\\|Compile-Log\\)\\*" name)
                   (and (fboundp 'popper-popup-p) (popper-popup-p buffer))))))))

(defun lazyemacs-sesh--strip-node (node)
  "Return window state NODE without transient windows, or nil if none remain."
  (cond
   ((lazyemacs-sesh--transient-node-p node) nil)
   ((eq (car node) 'leaf) node)
   (t (let ((kept (delq nil (mapcar #'lazyemacs-sesh--strip-node
                                    (seq-filter #'lazyemacs-sesh--window-node-p (cdr node))))))
        (cond ((null kept) nil)
              ((null (cdr kept)) (car kept))
              (t (cons (car node)
                       (append (seq-remove #'lazyemacs-sesh--window-node-p (cdr node)) kept))))))))

(defun lazyemacs-sesh--restorable-name-p (name)
  "Return non-nil when buffer NAME is live and can be recreated."
  (when-let* ((buffer (and (stringp name) (get-buffer name))))
    (lazyemacs-sesh--buffer-spec buffer)))

(defun lazyemacs-sesh--prefer-restorable (node)
  "Show the most recent restorable buffer in windows of NODE that lack one.
A window showing Magit or help after a file comes back with that file
instead of *scratch*; the window's own history says which one."
  (cond
   ((not (lazyemacs-sesh--window-node-p node)) node)
   ((eq (car node) 'leaf)
    (let* ((attributes (cdr node))
           (buffer (assq 'buffer attributes))
           (previous (seq-find (lambda (entry) (lazyemacs-sesh--restorable-name-p (car-safe entry)))
                               (cdr (assq 'prev-buffers attributes)))))
      (if (or (not buffer) (lazyemacs-sesh--restorable-name-p (cadr buffer)) (not previous))
          node
        (let ((props (copy-alist (cddr buffer))))
          (setf (alist-get 'start props) (nth 1 previous)
                (alist-get 'point props) (nth 2 previous))
          (cons 'leaf (mapcar (lambda (item)
                                (if (eq item buffer) `(buffer ,(car previous) ,@props) item))
                              attributes))))))
   (t (cons (car node) (mapcar #'lazyemacs-sesh--prefer-restorable (cdr node))))))

(defun lazyemacs-sesh--strip-state (state)
  "Remove side windows and popups from window STATE.
A state is (SIZES . ROOT-NODE); nil means nothing worth keeping."
  (when (and (consp state) (lazyemacs-sesh--window-node-p (cdr state)))
    (when-let* ((root (lazyemacs-sesh--strip-node
                       (lazyemacs-sesh--prefer-restorable (cdr state)))))
      (cons (car state) root))))

(defun lazyemacs-sesh--terminal-p (buffer)
  "Return non-nil when BUFFER is a terminal or a saved terminal placeholder."
  (with-current-buffer buffer
    (derived-mode-p 'ghostel-mode 'my/session-terminal-mode 'eshell-mode
                    'term-mode 'vterm-mode)))

(defun lazyemacs-sesh--buffer-spec (buffer)
  "Describe how to recreate BUFFER, or return nil if it is not restorable."
  (with-current-buffer buffer
    (cond (lazyemacs-sesh--pending-spec)
          ((run-hook-with-args-until-success 'lazyemacs-sesh-buffer-spec-functions buffer))
          (buffer-file-name (list :file buffer-file-name))
          ((derived-mode-p 'dired-mode) (list :dired (expand-file-name default-directory)))
          ((lazyemacs-sesh--terminal-p buffer)
           (list :terminal (expand-file-name (or my/session-terminal-directory
                                                 default-directory)))))))

(defun lazyemacs-sesh--tab-state (tab frame)
  "Return the writable window state of TAB on FRAME."
  (if (eq (car tab) 'current-tab)
      (window-state-get (frame-root-window frame) 'writable)
    (alist-get 'ws tab)))

(defun lazyemacs-sesh--tab-summary (name tabs)
  "Summarize NAME and TABS without capturing expensive window states."
  (let ((current (seq-position tabs 'current-tab (lambda (tab type) (eq (car tab) type)))))
    (list :version 1 :name name
          :root (seq-some (lambda (tab) (alist-get 'project-tab-sessions-root tab)) tabs)
          :last-used (if current (float-time)
                       (apply #'max 0 (mapcar (lambda (tab) (or (alist-get 'time tab) 0)) tabs)))
          :current (or current
                       (seq-position tabs (seq-reduce (lambda (best tab)
                                                        (if (> (or (alist-get 'time tab) 0)
                                                               (or (alist-get 'time best) 0))
                                                            tab best))
                                                      tabs (car tabs)))))))

(defun lazyemacs-sesh--serialize (name &optional frame)
  "Return the saved form of session NAME on FRAME, or nil if not live there."
  (let* ((frame (or frame (selected-frame)))
         (tabs (seq-filter (lambda (tab) (equal name (alist-get 'group tab)))
                           (funcall tab-bar-tabs-function frame)))
         (summary (and tabs (lazyemacs-sesh--tab-summary name tabs))))
    (when summary
      (append
       summary
       (list
        :tabs
        (mapcar
         (lambda (tab)
           (let* ((buffers nil)
                  (state (lazyemacs-sesh--map-state
                          (lazyemacs-sesh--strip-state (lazyemacs-sesh--tab-state tab frame))
                          (lambda (buffer-name)
                            (when-let* ((buffer (get-buffer buffer-name))
                                        (spec (lazyemacs-sesh--buffer-spec buffer)))
                              (push (cons buffer-name spec) buffers))
                            buffer-name))))
             (list :name (alist-get 'name tab)
                   :explicit (and (alist-get 'explicit-name tab) t)
                   :state state
                   :buffers (nreverse buffers))))
         tabs))
       ;; Extra data from other modules, such as the session's agents.
       (mapcan (lambda (function) (copy-sequence (funcall function name)))
               lazyemacs-sesh-save-functions)))))

(defun lazyemacs-sesh--worth-saving-p (data)
  "Return non-nil when DATA holds a root, files, or named layouts."
  (or (plist-get data :root)
      (seq-some (lambda (tab) (or (plist-get tab :buffers) (plist-get tab :explicit)))
                (plist-get data :tabs))))

(defun lazyemacs-sesh--has-buffers-p (data)
  "Return non-nil when saved DATA has a restorable buffer in some layout."
  (seq-some (lambda (tab) (plist-get tab :buffers)) (plist-get data :tabs)))

(provide 'init-sesh-layouts)
;;; init-sesh-layouts.el ends here
