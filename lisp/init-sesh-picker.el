;;; init-sesh-picker.el --- Session and project picker -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep collection, annotation and preview outside the storage layer.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;;; Picker

(defun lazyemacs-sesh--branch (root)
  "Return ROOT's Git branch by reading .git/HEAD, without running Git."
  (when (and root (not (file-remote-p root)))
    (let ((git (expand-file-name ".git" root)))
      ;; Worktrees and submodules have a .git file pointing at the real one.
      (when (file-regular-p git)
        (setq git (with-temp-buffer
                    (insert-file-contents git)
                    (and (re-search-forward "^gitdir: *\\(.+\\)$" nil t)
                         (expand-file-name (match-string 1) root)))))
      (when-let* ((head (and git (not (file-remote-p git)) (expand-file-name "HEAD" git)))
                  ((file-readable-p head)))
        (let ((ref (string-trim (with-temp-buffer (insert-file-contents head) (buffer-string)))))
          (if (string-prefix-p "ref: refs/heads/" ref)
              (substring ref 16)
            (substring ref 0 (min 7 (length ref)))))))))

(defun lazyemacs-sesh--ago (time)
  "Describe TIME (seconds since the epoch) relative to now."
  (if (not (numberp time)) ""
    (let ((seconds (- (float-time) time)))
      (cond ((< seconds 60) "now")
            ((< seconds 3600) (format "%dm ago" (/ seconds 60)))
            ((< seconds 86400) (format "%dh ago" (/ seconds 3600)))
            (t (format "%dd ago" (/ seconds 86400)))))))

(defun lazyemacs-sesh-rows ()
  "Return live sessions first, then closed sessions in recency order."
  (let ((live (lazyemacs-sesh--live-names)))
    (append
     (mapcar (lambda (name)
               (let ((tabs (mapcar #'cdr (project-tab-sessions--tabs name))))
                 (append (lazyemacs-sesh--tab-summary name tabs)
                         (list :tabs (mapcar (lambda (tab) (alist-get 'name tab)) tabs)
                               :open t))))
             live)
     (seq-remove (lambda (row) (member (plist-get row :name) live))
                 (lazyemacs-sesh--saved)))))

(defun lazyemacs-sesh-row-label (row)
  "Describe ROW without running any external processes."
  (let* ((name (plist-get row :name))
         (index (plist-get row :current))
         (waiting (seq-count (lambda (entry)
                               (and (eq (cadr entry) 'blocked) (equal (nth 2 entry) name)))
                             (bound-and-true-p lazyemacs-agent--snapshot))))
    (string-join
     (delq nil (list (and (> waiting 0) (format "%d waiting" waiting))
                     (if (plist-get row :open) "open"
                       (lazyemacs-sesh--ago (plist-get row :last-used)))
                     (and (natnump index) (nth index (plist-get row :tabs)))
                     (ignore-errors (lazyemacs-sesh--branch (plist-get row :root)))))
     "  ·  ")))

(defun lazyemacs-sesh--annotation (root layouts time &optional directory-p)
  "Format an annotation from ROOT, LAYOUTS count and last-used TIME.
DIRECTORY-P omits ROOT, which is then already the candidate itself."
  (let ((branch (lazyemacs-sesh--branch root)))
    (concat
     (unless directory-p
       (propertize (format " %-36s" (if root (abbreviate-file-name root) "no project"))
                   'face 'completions-annotations))
     (propertize (format " %-18s" (or branch "")) 'face 'font-lock-constant-face)
     (unless directory-p
       (concat
        (propertize (format " %-10s" (if layouts (format "%d layout%s" layouts (if (= layouts 1) "" "s")) ""))
                    'face 'completions-annotations)
        (propertize (format " %s" (lazyemacs-sesh--ago time)) 'face 'shadow))))))

(defun lazyemacs-sesh--configured-root (name)
  "Return the canonical root of configured session NAME."
  (when-let* ((root (plist-get (cdr (assoc name lazyemacs-sesh-sessions)) :root)))
    (lazyemacs-sesh--dir root)))

(defun lazyemacs-sesh--zoxide-directories ()
  "Return zoxide's directories, most frequent first, or nil without zoxide."
  (when-let* ((zoxide (executable-find "zoxide")))
    (with-temp-buffer
      ;; A remote default directory cannot be a process's working directory.
      (let ((default-directory (expand-file-name "~/")))
        (when (eq 0 (ignore-errors (call-process zoxide nil '(t nil) nil "query" "--list")))
          (seq-take (split-string (buffer-string) "\n" t) lazyemacs-sesh-zoxide-limit))))))

(defun lazyemacs-sesh--git (directory &rest args)
  "Run Git with ARGS in DIRECTORY; return its output or nil on failure."
  (when-let* ((git (executable-find "git"))
              ((not (file-remote-p directory))))
    (with-temp-buffer
      (let ((default-directory (file-name-as-directory directory)))
        (when (eq 0 (apply #'call-process git nil '(t nil) nil args))
          (buffer-string))))))

(defun lazyemacs-sesh--worktrees (&optional directory)
  "Return the Git worktrees of DIRECTORY's repository, main worktree first."
  (let ((directory (or directory
                       (lazyemacs-sesh--live-root (lazyemacs-sesh--current))
                       default-directory)))
    (when (and (not (file-remote-p directory)) (file-directory-p directory)
               (locate-dominating-file directory ".git"))
      (when-let* ((output (lazyemacs-sesh--git directory "worktree" "list" "--porcelain")))
        (let (worktrees)
          (dolist (line (split-string output "\n" t))
            (when (string-prefix-p "worktree " line)
              (push (file-name-as-directory (substring line 9)) worktrees)))
          (nreverse worktrees))))))

(defun lazyemacs-sesh--claim (directories taken)
  "Return DIRECTORIES not in hash TAKEN, canonicalized, and claim them."
  (let (result)
    (dolist (directory directories)
      (let ((canonical (ignore-errors (lazyemacs-sesh--dir directory))))
        (when (and canonical (not (gethash canonical taken))
                   (or (file-remote-p canonical) (file-directory-p canonical)))
          (puthash canonical t taken)
          (push canonical result))))
    (nreverse result)))

(defvar lazyemacs-sesh--external-cache (make-hash-table :test #'equal)
  "External directory results by source and working directory.")
(declare-function consult--async-indicator "consult")
(declare-function consult--async-refresh "consult")
(declare-function consult--async-static "consult")

(defun lazyemacs-sesh--async-wrap (async)
  "Use normal completion for input and refresh as directories arrive.
All sources provide unfiltered items.  This keeps literal paths and
Orderless filtering, including the full values of display/path pairs."
  (lambda (sink)
    (let* ((refresh (funcall (consult--async-refresh) sink))
           (source (funcall async (funcall (consult--async-indicator) refresh))))
      (lambda (action)
        (funcall source (if (stringp action) "" action))))))
(declare-function consult--buffer-state "consult")

(defun lazyemacs-sesh--external (kind directory program taken)
  "Provide Consult with cached KIND paths, updating via PROGRAM in DIRECTORY.
TAKEN belongs to this picker.  Each process is started at most once and
cannot deliver results after the picker has closed."
  (let ((key (cons kind directory)))
    (lambda (sink)
      (let (process input closed source)
        (cl-labels
            ((publish
              (paths)
              (when source (funcall source 'destroy))
              (let ((items (mapcar (lambda (dir) (cons (abbreviate-file-name dir) dir))
                                   (lazyemacs-sesh--claim paths (copy-hash-table taken)))))
                (setq source (funcall (consult--async-static items) sink))
                (funcall source 'setup)
                (when input (funcall source input))))
             (finish
              (proc _event)
              (when (memq (process-status proc) '(exit signal))
                (unwind-protect
                    (when (and (not closed) (eq (process-status proc) 'exit)
                               (zerop (process-exit-status proc)))
                      (let* ((lines (with-current-buffer (process-buffer proc)
                                      (split-string (buffer-string) "\n" t)))
                             (paths (if (eq kind 'git)
                                        (seq-keep (lambda (line)
                                                    (when (string-prefix-p "worktree " line)
                                                      (substring line 9))) lines)
                                      (seq-take lines lazyemacs-sesh-zoxide-limit))))
                        (puthash key paths lazyemacs-sesh--external-cache)
                        (publish paths)))
                  (when (buffer-live-p (process-buffer proc))
                    (kill-buffer (process-buffer proc)))))))
          (lambda (action)
            (pcase action
              ('setup
               (publish (gethash key lazyemacs-sesh--external-cache))
               (let ((default-directory directory)
                     (buffer (generate-new-buffer " *session paths*")))
                 (condition-case nil
                     (setq process (make-process :name "session-paths" :buffer buffer
                                                 :command program :stderr nil :noquery t
                                                 :connection-type 'pipe :sentinel #'finish))
                   (file-error (kill-buffer buffer)))))
              ('destroy
               (setq closed t)
               (when (and process (process-live-p process)) (delete-process process))
               (when source (funcall source action)))
              (_ (when (stringp action) (setq input action))
                 (when source (funcall source action))))))))))

(defun lazyemacs-sesh--preview-text (name)
  "Describe NAME's layouts without visiting any files or starting terminals."
  (let ((data (or (lazyemacs-sesh--serialize name) (lazyemacs-sesh--saved-data name))))
    (when data
      (with-temp-buffer
        (insert (propertize name 'face 'bold) "\n" (or (plist-get data :root) "No project") "\n")
        (dolist (tab (plist-get data :tabs))
          (insert "\n" (or (plist-get tab :name) "Layout") "\n")
          (dolist (entry (plist-get tab :buffers))
            (let ((spec (cdr entry)))
              (insert "  " (if (stringp (cadr spec)) (cadr spec) (car entry)) "\n"))))
        (buffer-string)))))

(defun lazyemacs-sesh--preview ()
  "Build a temporary, read-only Consult preview for this picker."
  (let ((state (consult--buffer-state)) buffer)
    (lambda (action name)
      (pcase action
        ('preview
         (if-let* ((text (and name (lazyemacs-sesh--preview-text name))))
             (progn
               (unless (buffer-live-p buffer) (setq buffer (generate-new-buffer " *Session preview*")))
               (with-current-buffer buffer
                 (special-mode)
                 (let ((inhibit-read-only t)) (erase-buffer) (insert text) (goto-char (point-min))))
               (funcall state action buffer))
           (funcall state action nil)))
        ('return (funcall state action nil)
                 (when (buffer-live-p buffer) (kill-buffer buffer)))
        (_ (funcall state action nil))))))

(defun lazyemacs-sesh--sources (&optional async)
  "Return session picker sources, using ASYNC discovery for interactive use."
  (let* ((rows (lazyemacs-sesh-rows))
         (by-name (make-hash-table :test #'equal))
         (live (seq-keep (lambda (row) (and (plist-get row :open) (plist-get row :name))) rows))
         (saved (seq-remove (lambda (row) (plist-get row :open)) rows))
         (annotate (lambda (name)
                     (let ((row (gethash name by-name)))
                       (concat "  " (lazyemacs-sesh-row-label row)
                               (let ((count (length (plist-get row :tabs))))
                                 (format "  %d layout%s  " count (if (= count 1) "" "s")))
                               (or (plist-get row :root) "")))))
         (saved-names (mapcar (lambda (data) (plist-get data :name)) saved))
         (configured (seq-remove (lambda (name) (or (member name live) (member name saved-names)))
                                 (mapcar #'car lazyemacs-sesh-sessions)))
         (taken (make-hash-table :test #'equal))
         (item (lambda (icon target &optional display)
                 (cons (if (or (not lazyemacs-icons) (string-empty-p icon)) (or display target)
                         (concat icon " " (or display target)))
                       target))))
    (dolist (row rows) (puthash (plist-get row :name) row by-name))
    ;; A directory that already has a session is reached through that session.
    (dolist (name live)
      (when-let* ((root (lazyemacs-sesh--live-root name))) (puthash root t taken)))
    (dolist (data saved)
      (when-let* ((root (plist-get data :root))) (puthash root t taken)))
    (dolist (name configured)
      (when-let* ((root (ignore-errors (lazyemacs-sesh--configured-root name))))
        (puthash root t taken)))
    (let* ((root (or (lazyemacs-sesh--live-root (lazyemacs-sesh--current)) default-directory))
           (worktrees (unless async (lazyemacs-sesh--claim (lazyemacs-sesh--worktrees) taken)))
           (projects (lazyemacs-sesh--claim (project-known-project-roots) taken))
           (zoxide (and (not async) (executable-find "zoxide")
                        (lazyemacs-sesh--claim (lazyemacs-sesh--zoxide-directories) taken)))
           (directory-annotate (lambda (directory)
                                 (lazyemacs-sesh--annotation directory nil nil t)))
           (directory-source
            (lambda (name narrow icon directories)
              (list :name name :narrow narrow :category 'lazyemacs-session
                    :items (mapcar (lambda (directory)
                                     (funcall item icon directory (abbreviate-file-name directory)))
                                   directories)
                    :annotate directory-annotate))))
      (delq nil
            (list
             (list :name "Sessions" :state #'lazyemacs-sesh--preview :preview-key "M-." :narrow ?s :category 'lazyemacs-session
                   :items (mapcar (lambda (name) (funcall item "●" name)) live)
                   :annotate annotate)
             (list :name "Saved" :state #'lazyemacs-sesh--preview :preview-key "M-." :narrow ?d :category 'lazyemacs-session
                   :items (mapcar (lambda (data) (funcall item "◌" (plist-get data :name))) saved)
                   :annotate annotate)
             (list :name "Configured" :narrow ?c :category 'lazyemacs-session
                   :items (mapcar (lambda (name) (funcall item "⚙" name)) configured)
                   :annotate (lambda (name)
                               (lazyemacs-sesh--annotation
                                (ignore-errors (lazyemacs-sesh--configured-root name))
                                (length (plist-get (cdr (assoc name lazyemacs-sesh-sessions)) :layouts))
                                nil)))
             (if (not async) (funcall directory-source "Worktrees" ?w "" worktrees)
               (when (and (not (file-remote-p root)) (executable-find "git"))
                 (list :name "Worktrees" :narrow ?w :category 'lazyemacs-session
                       :annotate directory-annotate
                       :async (lazyemacs-sesh--external
                               'git root '("git" "worktree" "list" "--porcelain") taken))))
             (funcall directory-source "Projects" ?p "" projects)
             (if (not async) (and zoxide (funcall directory-source "Zoxide" ?z "" zoxide))
               (when (executable-find "zoxide")
                 (list :name "Zoxide" :narrow ?z :category 'lazyemacs-session
                       :annotate directory-annotate
                       :async (lazyemacs-sesh--external
                               'zoxide (expand-file-name "~/") '("zoxide" "query" "--list") taken)))))))))

(defun lazyemacs-sesh-connect ()
  "Pick a session, project, zoxide directory, or worktree and connect to it.
Narrow with s (live), d (saved), c (configured), w (worktrees), p (projects)
and z (zoxide).  Typing a new name creates an empty session.  C-. acts on
the candidate: detach, kill, rename, forget, open its root, and more."
  (interactive)
  (require 'consult)
  (let ((selected (consult--multi (lazyemacs-sesh--sources (and (fboundp 'consult--async-static)
                                                              (fboundp 'consult--async-indicator)
                                                              (fboundp 'consult--async-refresh)))
                                  :async-wrap #'lazyemacs-sesh--async-wrap
                                  :prompt "Connect: "
                                  :require-match nil
                                  :sort nil
                                  :history 'lazyemacs-sesh-history)))
    (when (and selected (not (string-empty-p (string-trim (car selected)))))
      (lazyemacs-sesh-connect-to (car selected)))))

(defun lazyemacs-sesh--read (prompt &optional live-only)
  "Read a session name with PROMPT; LIVE-ONLY limits completion to live ones.
Any input is accepted, so Embark can pass directory candidates too."
  (let ((names (if live-only (lazyemacs-sesh--live-names)
                 (delete-dups (append (lazyemacs-sesh--live-names)
                                      (mapcar (lambda (data) (plist-get data :name))
                                              (lazyemacs-sesh--saved))
                                      (mapcar #'car lazyemacs-sesh-sessions))))))
    (completing-read prompt
                     (lambda (string predicate action)
                       (if (eq action 'metadata)
                           '(metadata (category . lazyemacs-session)
                                      (annotation-function . my/session-annotation)
                                      (display-sort-function . identity))
                         (complete-with-action action names string predicate)))
                     nil nil nil 'lazyemacs-sesh-history (lazyemacs-sesh--current))))

(provide 'init-sesh-picker)
;;; init-sesh-picker.el ends here
