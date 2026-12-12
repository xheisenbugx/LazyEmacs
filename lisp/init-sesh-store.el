;;; init-sesh-store.el --- Session data and lock ownership -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep filesystem and ownership operations separate from frame changes.

;;; Code:

(require 'url-util)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;;; Session files

(defun lazyemacs-sesh--file (name &optional extension)
  "Return the file for session NAME, with EXTENSION (default \".eld\").
Names are percent-encoded, so every name maps to a portable file name."
  (expand-file-name (concat (url-hexify-string name) (or extension ".eld"))
                    lazyemacs-sesh-directory))

(defun lazyemacs-sesh--read-file (file)
  "Read the first form of FILE as data, or return nil.
`read' never evaluates code, so this is safe for untrusted files."
  (ignore-errors
    (with-temp-buffer
      (insert-file-contents file)
      (read (current-buffer)))))

(defvar lazyemacs-sesh--summaries (make-hash-table :test #'equal)
  "Per-file metadata cache.  Full layouts are read only on demand.")

(defun lazyemacs-sesh--write-file (file data)
  "Write DATA privately via a unique sibling of FILE."
  (make-directory (file-name-directory file) t)
  (let ((temp (make-temp-file (expand-file-name ".session-" (file-name-directory file))))
        (print-length nil) (print-level nil) (print-circle nil)
        (coding-system-for-write 'utf-8-unix))
    (unwind-protect
        (progn
          (with-temp-file temp
            (insert ";; LazyEmacs session data -*- mode: lisp-data -*-\n")
            (prin1 data (current-buffer))
            (insert "\n"))
          (rename-file temp file t)
          (remhash file lazyemacs-sesh--summaries))
      (when (file-exists-p temp) (delete-file temp)))))

(defun lazyemacs-sesh--saved-data (name)
  "Return the saved data for session NAME, or nil."
  (let ((data (lazyemacs-sesh--read-file (lazyemacs-sesh--file name))))
    (and (plistp data) (equal (plist-get data :name) name) data)))

(defun lazyemacs-sesh--summary (file attrs)
  "Get FILE's small summary, invalidating it when ATTRS change."
  (let ((stamp (list (file-attribute-modification-time attrs)
                     (file-attribute-size attrs) (file-attribute-inode-number attrs)))
        (cached (gethash file lazyemacs-sesh--summaries)))
    (if (equal stamp (car cached)) (cdr cached)
      (let* ((data (lazyemacs-sesh--read-file file))
             (tabs (and (plistp data) (plist-get data :tabs)))
             (name (and (plistp data) (plist-get data :name)))
             (summary
              (and (stringp name) (proper-list-p tabs) (seq-every-p #'plistp tabs)
                   (or (null (plist-get data :root)) (stringp (plist-get data :root)))
                   (list :name name :root (plist-get data :root)
                         :last-used (and (numberp (plist-get data :last-used))
                                         (plist-get data :last-used))
                         :tabs (mapcar (lambda (tab)
                                         (let ((label (plist-get tab :name)))
                                           (and (stringp label) label))) tabs)
                         :current (plist-get data :current)))))
        (puthash file (cons stamp summary) lazyemacs-sesh--summaries)
        summary))))

(defun lazyemacs-sesh--saved ()
  "Return summaries of saved sessions, most recently used first."
  (when (file-directory-p lazyemacs-sesh-directory)
    (seq-sort-by
     (lambda (data) (or (plist-get data :last-used) 0)) #'>
     (seq-keep (lambda (entry)
                 (and (cdr entry) (lazyemacs-sesh--summary (car entry) (cdr entry))))
               (directory-files-and-attributes lazyemacs-sesh-directory t "\\.eld\\'" t)))))

(defun lazyemacs-sesh--saved-for-root (root)
  "Read the full session matching ROOT, if any."
  (when-let* ((summary (seq-find (lambda (item) (equal root (plist-get item :root)))
                                 (lazyemacs-sesh--saved))))
    (lazyemacs-sesh--saved-data (plist-get summary :name))))

;;; Locks

(defun lazyemacs-sesh--pid-alive-p (pid)
  "Return non-nil when local Emacs PID is running or cannot be checked.
Preserve ownership when process metadata is unavailable."
  (not (eq (lazyemacs-emacs-process-status pid) 'stale)))

(defun lazyemacs-sesh--lock-owner (name)
  "Return the lock plist of NAME when another live Emacs owns it."
  (let* ((lock (lazyemacs-sesh--read-file (lazyemacs-sesh--file name ".lock")))
         (pid (and (plistp lock) (plist-get lock :pid)))
         (host (and (plistp lock) (plist-get lock :host))))
    (cond ((not (integerp pid)) nil)
          ((not (equal host (system-name))) lock) ; cannot check; respect it
          ((= pid (emacs-pid)) nil)
          ((lazyemacs-sesh--pid-alive-p pid) lock))))

(defun lazyemacs-sesh--owned-p (lock name)
  "Whether LOCK belongs to this process and NAME (including legacy locks)."
  (and (plistp lock)
       (equal (plist-get lock :pid) (emacs-pid))
       (equal (plist-get lock :host) (system-name))
       (equal (or (plist-get lock :name) name) name)))

(defun lazyemacs-sesh--with-claim (file action)
  "Serialize lock creation, stale replacement and release for FILE.
Creating a directory is exclusive even when two writers race.  A crash
during this short critical section leaves a visible, conservative guard."
  (let ((guard (concat file ".claim")))
    (make-directory (file-name-directory file) t)
    (condition-case nil (make-directory guard)
      (file-already-exists
       (user-error "Busy session lock %s. Check other processes before removing %s" file guard)))
    (unwind-protect (funcall action) (delete-directory guard))))

(defun lazyemacs-sesh--lock (name)
  "Exclusively claim NAME, respecting foreign, unknown and aliased owners."
  (let ((file (lazyemacs-sesh--file name ".lock")))
    (unless (lazyemacs-sesh--owned-p (lazyemacs-sesh--read-file file) name)
      (lazyemacs-sesh--with-claim
       file
       (lambda ()
         (let ((before (lazyemacs-sesh--read-file file)))
           (when (and (file-exists-p file)
                      (not (and (plistp before) (integerp (plist-get before :pid))
                                (stringp (plist-get before :host)))))
             (user-error "Cannot verify owner of %s. Inspect this lock before retrying" file))
           (when-let* ((owner (lazyemacs-sesh--lock-owner name)))
             (user-error "Session %s is open in another Emacs (PID %s on %s)"
                         name (plist-get owner :pid) (plist-get owner :host)))
           (when (or (and (file-exists-p (lazyemacs-sesh--file name))
                          (not (lazyemacs-sesh--saved-data name)))
                     (and (plist-get before :name) (not (equal name (plist-get before :name)))))
             (user-error "Session %s conflicts with another name or unreadable save" name))
           (unless (equal before (lazyemacs-sesh--read-file file))
             (user-error "Session lock changed for %s" name))
           (lazyemacs-sesh--write-file
            file (list :pid (emacs-pid) :host (system-name) :name name))))))))

(defun lazyemacs-sesh--unlock (name)
  "Release only this Emacs's own lock on NAME."
  (let ((file (lazyemacs-sesh--file name ".lock")))
    (when (file-exists-p file)
      (lazyemacs-sesh--with-claim
       file (lambda ()
              (when (lazyemacs-sesh--owned-p (lazyemacs-sesh--read-file file) name)
                (delete-file file)))))))

(provide 'init-sesh-store)
;;; init-sesh-store.el ends here
