;;; init-agent-process.el --- Starting terminal agents -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep starting terminal agents separate from session persistence.

;;; Code:

(declare-function ghostel-exec "ghostel")

(require 'seq)
(require 'subr-x)

;;; Starting agents

(defun lazyemacs-agent--root ()
  "Return the project root, or the current directory outside a project."
  (if-let* ((project (project-current nil)))
      (expand-file-name (project-root project))
    (expand-file-name default-directory)))

(defun lazyemacs-agent--choose (ask)
  "Return the agent to start, asking among the installed ones when ASK."
  (if (not ask)
      (lazyemacs-agent--default)
    (completing-read "Agent: " (or (lazyemacs-agent--installed) (mapcar #'car lazyemacs-agents))
                     nil t nil nil (lazyemacs-agent--default))))

(defun lazyemacs-agent--buffer-name (data)
  "Return a buffer name for the agent DATA."
  (generate-new-buffer-name
   (format "*%s: %s*" (plist-get data :agent)
           (truncate-string-to-width
            (let ((task (if lazyemacs-private-tasks "" (plist-get data :task))))
              (if (and task (not (string-empty-p task))) task
                (file-name-nondirectory (directory-file-name (plist-get data :directory)))))
            40 nil nil "…"))))

(defun lazyemacs-agent--claim-tab (buffer data)
  "Name the selected tab after DATA's task and mark it as BUFFER's tab."
  (tab-bar-rename-tab (truncate-string-to-width
                       (let ((task (if lazyemacs-private-tasks "" (plist-get data :task))))
                         (if (string-empty-p (or task "")) (plist-get data :agent) task))
                       24 nil nil "…"))
  (setf (alist-get 'lazyemacs-agent (cdr (tab-bar--current-tab-find))) buffer))

(defun lazyemacs-agent--exec (buffer data resume prompt &optional argv)
  "Run agent DATA in terminal BUFFER, RESUME or with PROMPT; return BUFFER.
ARGV, when given, is the command already built by `lazyemacs-agent--command'."
  (require 'ghostel)
  (let ((argv (or argv (lazyemacs-agent--command data resume prompt))))
    (with-current-buffer buffer
      (setq default-directory (plist-get data :directory))
      (ghostel-exec buffer (car argv) (cdr argv)))
    (with-current-buffer buffer
      (setq-local lazyemacs-agent data
                  lazyemacs-agent--changed (float-time)
                  ;; Keep a finished agent's output; RET resumes from the list.
                  ghostel-kill-buffer-on-exit nil
                  ;; `done' means unread: looking at the agent acknowledges it.
                  ghostel-status-auto-acknowledge 'seen
                  ;; This module notifies about agents itself.
                  ghostel-notification-functions nil)
      (add-hook 'kill-buffer-hook #'lazyemacs-agent--schedule-refresh nil t))
    (lazyemacs-agent--schedule-refresh)
    buffer))

(defun lazyemacs-agent--start (data prompt display)
  "Start agent DATA with PROMPT and return its buffer.
DISPLAY is `tab' for a new tab in this session, `here' to replace this
tab's windows, or `side' to show it beside the code."
  (lazyemacs-agent--require-terminal)
  (let* ((argv (lazyemacs-agent--command data nil prompt))
         (buffer (get-buffer-create (lazyemacs-agent--buffer-name data))))
    (with-current-buffer buffer (setq default-directory (plist-get data :directory)))
    ;; Show the buffer first: the terminal takes the size of its window.
    (pcase display
      ('tab (let ((tab-bar-new-tab-choice "*scratch*")) (tab-bar-new-tab))
            (switch-to-buffer buffer)
            (lazyemacs-agent--claim-tab buffer data))
      ('here (delete-other-windows)
             (switch-to-buffer buffer)
             (lazyemacs-agent--claim-tab buffer data))
      (_ (select-window (lazyemacs-agent--display-side buffer))))
    (condition-case err
        (lazyemacs-agent--exec buffer data nil prompt argv)
      (error (kill-buffer buffer)
             (signal (car err) (cdr err))))))

(defun lazyemacs-agent--slug (text)
  "Return TEXT as a short branch-name fragment."
  (let ((slug (string-trim (replace-regexp-in-string "[^a-z0-9]+" "-" (downcase text)) "-+" "-+")))
    (string-trim-right (truncate-string-to-width slug 40) "-+")))

(defun lazyemacs-agent--branch-for (root task agent)
  "Return an unused branch name in ROOT's repository for TASK run by AGENT."
  (let* ((slug (if lazyemacs-private-tasks "" (lazyemacs-agent--slug task)))
         (base (concat lazyemacs-agent-branch-prefix
                       (if (string-empty-p slug)
                           (format "%s-%s" agent (format-time-string "%m%d-%H%M"))
                         slug)))
         (branch base)
         (suffix 2))
    (while (lazyemacs-sesh--git root "show-ref" "--verify" "--quiet" (concat "refs/heads/" branch))
      (setq branch (format "%s-%d" base suffix)
            suffix (1+ suffix)))
    branch))

(defun lazyemacs-agent--new-arguments ()
  "Read the arguments of `lazyemacs-agent-new'."
  (let* ((agent (lazyemacs-agent--choose current-prefix-arg))
         (task (read-string (format "Task for %s (empty starts it without one): " agent)
                            nil 'my/agent-task-history))
         (root (lazyemacs-agent--root))
         (where (if (and (not (file-remote-p root)) (lazyemacs-sesh--worktrees root))
                    (pcase (car (read-multiple-choice
                                 "Run it in"
                                 '((?h "here" "This checkout, in a new tab of this session")
                                   (?w "worktree" "A new Git worktree, branch and session"))))
                      (?w 'worktree)
                      (_ 'here))
                  'here)))
    (list task agent where)))

(defun lazyemacs-agent-new (task agent where)
  "Start AGENT on TASK, WHERE is `here' or `worktree'; return its buffer.
Here, the agent gets a new tab in this session.  In a worktree, it gets a
new branch named after the task, a worktree beside the repository and a
session of its own, as `SPC TAB w' makes.  TASK is the agent's first
prompt.  With a prefix argument, ask which agent to start."
  (interactive (lazyemacs-agent--new-arguments))
  (let ((root (lazyemacs-agent--root))
        (task (string-trim task)))
    (pcase where
      ('worktree
       (let* ((base (lazyemacs-sesh--branch root))
              (branch (lazyemacs-agent--branch-for root task agent)))
         ;; Check the agent before making a worktree that would sit unused.
         (lazyemacs-agent--command (lazyemacs-agent--make agent root task) nil nil)
         (lazyemacs-sesh-worktree-add root branch)
         (let ((directory (or (lazyemacs-sesh--live-root (lazyemacs-sesh--current))
                              (user-error "The worktree session has no directory"))))
           (lazyemacs-agent--start
            (lazyemacs-agent--make agent directory task :worktree t :branch branch :base base)
            task 'here))))
      (_ (lazyemacs-agent--start (lazyemacs-agent--make agent root task) task 'tab)))))

(provide 'init-agent-process)
;;; init-agent-process.el ends here
