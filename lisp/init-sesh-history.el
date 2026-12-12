;;; init-sesh-history.el --- Session versions and layout recovery -*- lexical-binding: t; -*-

;;; Commentary:
;; A stable history ID survives renames.  Keep version-one session filenames
;; readable by previous releases.  Recover by opening copies, never overwriting.

;;; Code:

(require 'seq)

(defcustom lazyemacs-sesh-versions 5
  "Number of previous autosaves to keep for each session."
  :type 'natnum :group 'lazyemacs-sesh)

(defun lazyemacs-sesh--history-directory (data)
  "Return the snapshot directory for DATA without trusting a saved path."
  (let ((id (plist-get data :history-id)))
    (unless (and (stringp id) (string-match-p "\\`[0-9a-f]\\{64\\}\\'" id))
      (user-error "Save the session first to initialize its history"))
    (expand-file-name (concat "history/" id "/") lazyemacs-sesh-directory)))

(defun lazyemacs-sesh--record (name data)
  "Preserve the previous version before replacing NAME with DATA."
  (let* ((old (lazyemacs-sesh--saved-data name))
         (id (or (plist-get old :history-id)
                 (secure-hash 'sha256 (format "%s:%s:%s" name (current-time) (emacs-pid)))))
         (new (plist-put (copy-sequence data) :history-id id))
         (dir (lazyemacs-sesh--history-directory new)))
    (when (and old (> lazyemacs-sesh-versions 0) (not lazyemacs-private-tasks))
      (lazyemacs-sesh--write-file
       (expand-file-name (format-time-string "auto-%Y%m%d-%H%M%S-%6N.eld") dir) old))
    (lazyemacs-sesh--write-file (lazyemacs-sesh--file name) new)
    (when (file-directory-p dir)
      (dolist (file (nthcdr lazyemacs-sesh-versions
                            (reverse (directory-files dir t "\\`auto-.*\\.eld\\'"))))
        (delete-file file)))))

(defun lazyemacs-sesh-snapshot (label)
  "Save an explicitly named snapshot LABEL of the current workspace."
  (interactive "sSnapshot label: ")
  (let* ((name (lazyemacs-sesh--current))
         (_ (unless (lazyemacs-sesh--save name)
              (user-error "Nothing to snapshot, or session saving is paused")))
         (data (lazyemacs-sesh--saved-data name))
         (dir (lazyemacs-sesh--history-directory data))
         (file (expand-file-name (concat (format-time-string "saved-%Y%m%d-%H%M%S-%6N-")
                                         (url-hexify-string label) ".eld") dir)))
    (lazyemacs-sesh--write-file file data)
    (message "Snapshot saved for %s" name)
    file))

(defun lazyemacs-sesh-recover (name &optional single)
  "Open a version of NAME as a separate session.
With prefix SINGLE, restore one layout in a new tab in the current session."
  (interactive (list (lazyemacs-sesh--read "Recover session: ") current-prefix-arg))
  (let* ((latest (or (lazyemacs-sesh--saved-data name) (user-error "No saved session")))
         (dir (and (plist-get latest :history-id) (lazyemacs-sesh--history-directory latest)))
         (files (and dir (file-directory-p dir) (directory-files dir nil "\\.eld\\'")))
         (choices (cons '("Current save") (mapcar (lambda (f) (cons (url-unhex-string f) f))
                                                (reverse files))))
         (pick (completing-read "Version: " choices nil t))
         (file (cdr (assoc pick choices)))
         (data (if file (lazyemacs-sesh--read-file (expand-file-name file dir)) latest))
         (tabs (plist-get data :tabs)))
    (unless tabs (user-error "No readable layouts"))
    (if single
        (let* ((choices (cl-loop for tab in tabs for i from 1
                                 collect (cons (format "%d  %s" i (plist-get tab :name)) tab)))
               (tab (cdr (assoc (completing-read "Layout: " choices nil t) choices))))
          (my/session-new-layout (or (plist-get tab :name) "Recovered"))
          (lazyemacs-sesh--put-state (plist-get tab :state) (plist-get tab :buffers)))
      (lazyemacs-sesh--restore
       (plist-put (copy-sequence data) :name
                  (lazyemacs-sesh--unique-name (concat name " (recovered)") nil))))))

(provide 'init-sesh-history)
;;; init-sesh-history.el ends here
