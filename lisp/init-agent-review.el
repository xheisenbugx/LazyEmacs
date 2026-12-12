;;; init-agent-review.el --- Agent review and worktree cleanup -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep agent review and worktree cleanup separate from session persistence.

;;; Code:

(defvar ghostel-query-before-killing)

(require 'seq)
(require 'subr-x)

;;; Reviewing and finishing tasks

(defun lazyemacs-agent--directory (buffer)
  "Return the existing directory BUFFER's agent works in."
  (let ((directory (plist-get (lazyemacs-agent--data buffer) :directory)))
    (unless (and directory (file-directory-p directory))
      (user-error "%s no longer exists" (or directory "The agent's directory")))
    directory))

(defun lazyemacs-agent--dirty-p (directory)
  "Return non-nil when DIRECTORY's checkout has uncommitted changes."
  (let ((status (lazyemacs-sesh--git directory "status" "--porcelain")))
    (and status (not (string-empty-p (string-trim status))))))

(defun lazyemacs-agent-review (buffer)
  "Review the changes of BUFFER's agent in Magit.
A task in its own worktree shows everything since it branched from its
base, committed or not; other agents show the checkout's status."
  (interactive (list (lazyemacs-agent--target "Review agent: ")))
  (let* ((directory (lazyemacs-agent--directory buffer))
         (base (plist-get (lazyemacs-agent--data buffer) :base))
         (fork (and base (lazyemacs-sesh--git directory "merge-base" base "HEAD"))))
    (lazyemacs-agent--visit-session buffer)
    (let ((default-directory directory))
      (cond ((not (require 'magit nil t)) (vc-dir directory))
            ((and fork (not (string-empty-p (string-trim fork))))
             (magit-diff-working-tree (string-trim fork)))
            (t (magit-status-setup-buffer directory))))))

(defun lazyemacs-agent-pull-request (buffer)
  "Push the branch of BUFFER's agent and open a pull request.
Uncommitted changes come first: the agent can commit them, or Magit opens
for you to.  The pull request is opened with the GitHub CLI when installed."
  (interactive (list (lazyemacs-agent--target "Pull request for agent: ")))
  (let* ((directory (lazyemacs-agent--directory buffer))
         (branch (or (lazyemacs-sesh--branch directory)
                     (user-error "%s is not on a Git branch" (abbreviate-file-name directory)))))
    (cond
     ((lazyemacs-agent--dirty-p directory)
      (if (and (lazyemacs-agent--running-p buffer)
               (y-or-n-p (format "Uncommitted changes in %s.  Ask the agent to commit them? "
                                 (abbreviate-file-name directory))))
          (progn (lazyemacs-agent--submit buffer lazyemacs-agent-commit-prompt)
                 (message "Asked the agent to commit; run SPC a c again when it is done"))
        (if (require 'magit nil t) (magit-status-setup-buffer directory) (vc-dir directory))
        (message "Commit the changes, then run SPC a c again")))
     ((y-or-n-p (format "Push %s to origin and open a pull request? " branch))
      (let ((default-directory directory))
        (compile (concat "git push -u origin HEAD"
                         (if (executable-find "gh") " && gh pr create --web --fill" ""))))
      (unless (executable-find "gh")
        (message "Pushing %s; install the GitHub CLI (gh) to open pull requests from here"
                 branch))))))

(defun lazyemacs-agent--kill (buffer)
  "Kill agent BUFFER and its process without asking."
  (when (buffer-live-p buffer)
    (let ((kill-buffer-query-functions nil)
          (ghostel-query-before-killing nil))
      (kill-buffer buffer))))

(defun lazyemacs-agent--swap (old new)
  "Show NEW wherever agent buffer OLD is shown, and hand it OLD's tabs."
  (dolist (window (get-buffer-window-list old nil t))
    (set-window-buffer window new))
  (dolist (frame (frame-list))
    (dolist (tab (funcall tab-bar-tabs-function frame))
      (when (eq old (alist-get 'lazyemacs-agent (cdr tab)))
        (setf (alist-get 'lazyemacs-agent (cdr tab)) new)))))

(defun lazyemacs-agent--replace (buffer make)
  "Replace agent BUFFER by the buffer MAKE returns, keeping BUFFER's name.
MAKE is called with the name; BUFFER is killed afterwards."
  (let ((name (buffer-name buffer)))
    (with-current-buffer buffer
      (rename-buffer (generate-new-buffer-name (concat " " name " (old)"))))
    (condition-case err
        (let ((new (funcall make name)))
          (lazyemacs-agent--swap buffer new)
          (lazyemacs-agent--kill buffer)
          (lazyemacs-agent--schedule-refresh)
          new)
      ((error quit)
       (when (buffer-live-p buffer)
         (with-current-buffer buffer (rename-buffer name t)))
       (signal (car err) (cdr err))))))

(defun lazyemacs-agent-stop (buffer)
  "Stop BUFFER's agent; resume it later with RET or `SPC a R'."
  (interactive (list (lazyemacs-agent--target "Stop agent: " #'lazyemacs-agent--running-p)))
  (unless (lazyemacs-agent--managed-p buffer)
    (user-error "LazyEmacs did not start %s; stop it in its terminal" (buffer-name buffer)))
  (when (or (not (called-interactively-p 'any))
            (y-or-n-p (format "Stop %s? " (lazyemacs-agent--title buffer))))
    (let ((data (buffer-local-value 'lazyemacs-agent buffer)))
      (lazyemacs-agent--replace buffer (lambda (name) (lazyemacs-agent--placeholder data name))))))

(defun lazyemacs-agent-resume (buffer)
  "Resume BUFFER's stopped agent, continuing its conversation."
  (interactive (list (lazyemacs-agent--target
                      "Resume agent: "
                      (lambda (buffer) (and (lazyemacs-agent--managed-p buffer)
                                            (not (lazyemacs-agent--running-p buffer)))))))
  (when (lazyemacs-agent--running-p buffer)
    (user-error "%s is already running" (lazyemacs-agent--title buffer)))
  (lazyemacs-agent--require-terminal)
  (let* ((data (copy-sequence (buffer-local-value 'lazyemacs-agent buffer)))
         (argv (progn (lazyemacs-agent--directory buffer)
                      (lazyemacs-agent--command data t nil))))
    (when (and (equal (plist-get data :agent) "codex")
               (member "--last" argv)
               (not (y-or-n-p "No conversation ID. Resume the latest Codex chat in this directory? ")))
      (user-error "Resume cancelled"))
    (unless (get-buffer-window buffer)
      (lazyemacs-agent-show buffer))
    (lazyemacs-agent--replace
     buffer (lambda (name)
              (let ((new (get-buffer-create name)))
                ;; Shown before it starts, so the terminal gets the window's size.
                (lazyemacs-agent--swap buffer new)
                (condition-case err
                    (lazyemacs-agent--exec new data t nil argv)
                  ((error quit)
                   (when (buffer-live-p new)
                     (lazyemacs-agent--swap new buffer)
                     (lazyemacs-agent--kill new))
                   (signal (car err) (cdr err)))))))))

(defun lazyemacs-agent-compare (left right)
  "Compare committed changes in LEFT and RIGHT agent worktrees."
  (interactive (list (lazyemacs-agent--read "First task: ")
                     (lazyemacs-agent--read "Second task: ")))
  (let* ((default-directory (lazyemacs-agent--directory left))
         (other (lazyemacs-agent--directory right))
         (a (lazyemacs-sesh--git default-directory "rev-parse" "HEAD"))
         (b (lazyemacs-sesh--git other "rev-parse" "HEAD")))
    (unless (and a b (member (lazyemacs-sesh--dir other)
                              (mapcar #'lazyemacs-sesh--dir (lazyemacs-sesh--worktrees))))
      (user-error "Choose two worktrees from the same repository"))
    (require 'magit)
    (magit-diff-range (concat (string-trim a) ".." (string-trim b)))))

(defun lazyemacs-agent-close (buffer)
  "Close the task of BUFFER's agent: stop it and close its tab.
A task in its own worktree also loses its session and the worktree;
its branch is kept."
  (interactive (list (lazyemacs-agent--target "Close agent task: " #'lazyemacs-agent--managed-p)))
  (let* ((data (lazyemacs-agent--data buffer))
         (title (lazyemacs-agent--title buffer))
         (directory (plist-get data :directory))
         (worktree (and (plist-get data :worktree) directory (file-directory-p directory)
                        (lazyemacs-sesh--dir directory)))
         (session (and worktree (lazyemacs-sesh--live-for-root worktree)))
         (victims (and session (lazyemacs-sesh--kill-candidates session worktree)))
         (status (and worktree (lazyemacs-sesh--git worktree "status" "--porcelain")))
         (unsaved (and worktree
                       (seq-filter
                        (lambda (b)
                          (let ((file (buffer-file-name b)))
                            (and file (buffer-modified-p b) (not (file-remote-p file))
                                 (file-in-directory-p file worktree))))
                        (buffer-list))))
         force)
    (when worktree
      (unless status (user-error "Could not inspect worktree. Task kept"))
      (with-help-window "*Close worktree*"
        (princ (format "%s\nBranch  %s\n\n%s\nUnsaved buffers\n%s\n" worktree
                       (plist-get data :branch) (if (string-empty-p status) "Clean" status)
                       (if unsaved (mapconcat #'buffer-file-name unsaved "\n") "None")))))
    (when (y-or-n-p (if worktree
                        (format "Close %s, its session and worktree %s (branch %s stays)? "
                                title (abbreviate-file-name worktree) (plist-get data :branch))
                      (format "Close %s? " title)))
      (when (and worktree (or (not (string-empty-p status)) unsaved))
        (unless (yes-or-no-p (format "%s has changes that are not committed.  Delete them? "
                                     (abbreviate-file-name worktree)))
          (user-error "Kept %s; commit or stash its changes first" title))
        (setq force t))
      ;; Close a task's own tab, unless it is the last one of its session.
      (let ((index (lazyemacs-agent--tab-index buffer)))
        (when (and index (not worktree)
                   (cdr (project-tab-sessions--tabs (lazyemacs-agent--session buffer))))
          (tab-bar-close-tab (1+ index))))
      (if (not worktree)
          (lazyemacs-agent--kill buffer)
        (let ((main (car (lazyemacs-sesh--worktrees worktree)))
              (saved (or session (plist-get (lazyemacs-sesh--saved-for-root worktree) :name))))
          (unless (and main (not (file-equal-p main worktree)))
            (user-error "Cannot verify the main worktree. Task kept"))
          (when (and saved (lazyemacs-sesh--lock-owner saved))
            (user-error "Session %s is open elsewhere" saved))
          ;; Stop the process but retain a resumable placeholder on failure.
          (when (lazyemacs-agent--running-p buffer)
            (setq buffer (lazyemacs-agent--replace
                          buffer (lambda (name) (lazyemacs-agent--placeholder data name)))))
          (when session (lazyemacs-sesh--save session))
          (unless (equal status (lazyemacs-sesh--git worktree "status" "--porcelain"))
            (user-error "Worktree changed. Review and retry close"))
          (with-temp-buffer
            (let ((default-directory main))
              (unless (eq 0 (apply #'call-process "git" nil t nil "worktree" "remove"
                                   (append (and force '("--force")) (list worktree))))
                (user-error "Task retained. Retry close after resolving: %s"
                            (string-trim (buffer-string))))))
          (when session
            (let ((lazyemacs-sesh--inhibit-save t)) (lazyemacs-sesh--close session)))
          (lazyemacs-agent--kill buffer)
          (dolist (victim victims)
            (when (buffer-live-p victim)
              (when (or (not (buffer-modified-p victim)) (memq victim unsaved))
                (when (memq victim unsaved)
                  (with-current-buffer victim (set-buffer-modified-p nil)))
                (lazyemacs-agent--kill victim))))
          (when (and saved (file-exists-p (lazyemacs-sesh--file saved)))
            (lazyemacs-sesh-forget saved))))
      (lazyemacs-agent--schedule-refresh)
      (message "Closed %s%s" title
               (if worktree (format "; branch %s is kept" (plist-get data :branch)) "")))))

(provide 'init-agent-review)
;;; init-agent-review.el ends here
