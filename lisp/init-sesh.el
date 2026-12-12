;;; init-sesh.el --- sesh-style sessions: one picker, per-session files -*- lexical-binding: t; -*-

;;; Commentary:
;; A session is a native tab group (see init-workspaces.el); this module makes
;; sessions work like https://github.com/joshmedeski/sesh does for tmux:
;;
;; - One picker, `lazyemacs-sesh-connect' (s-p, SPC TAB g, SPC p p), lists
;;   live sessions, saved-but-closed sessions, configured sessions, known
;;   projects, zoxide directories, and the current repository's Git worktrees.
;;   Every entry goes through `lazyemacs-sesh-connect-to', so choosing a name
;;   or a directory always does the right thing: switch, restore, build, or
;;   create.
;; - Each session is saved to its own file under var/sessions/ (its tabs,
;;   window layouts, file/Dired/terminal buffers, project root, and last use)
;;   and is loaded only when you connect to it.  This replaces the single
;;   global desktop; the desktop is kept only to import an older save.
;; - A lock file per session lets two Emacs processes own different sessions.
;; - Sessions can be declared in user/config.el (`lazyemacs-define-session')
;;   or in a project's `.lazyemacs-session.el' data file.  A project file is
;;   read, never loaded, and its commands run only after you trust it.
;; - Buffers remember which sessions showed them, so `SPC ,' and H/L stay
;;   inside the current session while every buffer remains reachable.
;;
;; bin/lazyemacs-connect connects from a shell (tmux, sesh, zoxide) through
;; emacsclient.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'tab-bar)
(require 'project)
(require 'url-util)
(require 'project-tab-sessions)
(require 'init-distribution)
(require 'init-session)
(require 'init-workspaces)

(declare-function consult--multi "consult")
(declare-function consult--buffer-query "consult")
(declare-function consult--buffer-state "consult")
(declare-function consult--buffer-pair "consult")
(declare-function consult-buffer "consult")
(declare-function consult-ripgrep "consult")
(declare-function magit-status-setup-buffer "magit-status")
(declare-function lazyemacs-dashboard "init-dashboard")
(declare-function my/terminal-create "init-tools")
(declare-function my/terminal-send "init-tools")
(declare-function my/project-ghostel "init-tools")
(defvar lazyemacs-dashboard)

;;; Options

(defgroup lazyemacs-sesh nil
  "Sesh-style project sessions."
  :group 'lazyemacs
  :prefix "lazyemacs-sesh-")

(defcustom lazyemacs-sesh-directory (no-littering-expand-var-file-name "sessions/")
  "Directory holding one saved file and one lock file per session."
  :type 'directory)

(defcustom lazyemacs-sesh-state-file (no-littering-expand-var-file-name "sesh-state.eld")
  "File recording which sessions were open when Emacs last exited."
  :type 'file)

(defcustom lazyemacs-sesh-trust-file (no-littering-expand-var-file-name "sesh-trusted.eld")
  "File recording trusted `.lazyemacs-session.el' files by root and SHA-256."
  :type 'file)

(defcustom lazyemacs-sesh-restore-on-startup t
  "Non-nil reopens the sessions that were open when Emacs last exited.
Starting Emacs with --no-desktop skips the restore once."
  :type 'boolean)

(defcustom lazyemacs-sesh-save-interval 60
  "Idle seconds before live sessions are saved, or nil to save only on exit."
  :type '(choice (const :tag "Only on exit and switch" nil) natnum))

(defcustom lazyemacs-sesh-zoxide-limit 200
  "Maximum number of zoxide directories shown in the session picker."
  :type 'natnum)

(defcustom lazyemacs-sesh-clone-directory
  (if (file-directory-p "~/Workspace/") "~/Workspace/" "~/")
  "Directory into which `lazyemacs-sesh-clone' clones repositories."
  :type 'directory)

(defcustom lazyemacs-sesh-open-root-function #'dired
  "Function called with the root directory of a newly created session."
  :type 'function)

(defcustom lazyemacs-sesh-scope-buffers t
  "Non-nil makes `SPC ,' and H/L prefer buffers shown in this session."
  :type 'boolean)

(defcustom lazyemacs-sesh-mode-line t
  "Non-nil shows the current session name in the mode line."
  :type 'boolean)

(defcustom lazyemacs-sesh-local-file ".lazyemacs-session.el"
  "Name of the per-project session data file."
  :type 'string)

(defvar lazyemacs-sesh-sessions nil
  "Configured sessions as (NAME . PLIST); see `lazyemacs-define-session'.")

(defvar lazyemacs-sesh-history nil
  "Minibuffer history for session pickers.")

(defvar lazyemacs-sesh--previous nil
  "Session that was current before the last session switch.")

(defvar lazyemacs-sesh--inhibit-save nil
  "Non-nil after `lazyemacs-sesh-stop-saving' for the rest of this Emacs.")

(defvar lazyemacs-sesh--unsaveable nil
  "Sessions being restored or whose restore failed; they are never saved.
Saving them would replace a good file with a partial layout.")

(defvar lazyemacs-sesh--failed nil
  "Sessions that failed to restore at startup, kept for the next startup.")

(defvar lazyemacs-sesh--written (make-hash-table :test #'equal)
  "Last text written per session, to skip identical writes.")

(defvar lazyemacs-sesh--no-restore-arg (member "--no-desktop" command-line-args)
  "Non-nil when Emacs was started with --no-desktop.
Desktop removes the flag during `after-init-hook', so read it at load time.")

(defvar-local lazyemacs-sesh--buffer-sessions nil
  "Names of the sessions in which this buffer has been shown.")
(put 'lazyemacs-sesh--buffer-sessions 'permanent-local t)

;; Other modules (agents, for one) keep their own buffers in session files
;; through these hooks, without this module knowing about them.

(defvar lazyemacs-sesh-buffer-spec-functions nil
  "Functions describing how to recreate a buffer in a saved layout.
Each is called with a buffer and returns a printable spec, a list starting
with a keyword, or nil to let the next function or the built-in kinds
\(files, Dired, terminals) decide.  The spec comes back to
`lazyemacs-sesh-restore-buffer-functions'.")

(defvar lazyemacs-sesh-restore-buffer-functions nil
  "Functions recreating a buffer from a spec of an unknown kind.
Each is called with the SPEC and the buffer's saved NAME and returns a
buffer, or nil to let the next function try.")

(defvar lazyemacs-sesh-save-functions nil
  "Functions adding data to a session's file.
Each is called with the session NAME and returns a property list, which
is appended to the saved data; keep it printable.")

(defvar lazyemacs-sesh-restore-functions nil
  "Functions run after a session is restored, with its saved DATA.")

;;; Live sessions

(defun lazyemacs-sesh--current ()
  "Return the current session name."
  (alist-get 'group (tab-bar--current-tab-find)))

(defun lazyemacs-sesh--live-p (name)
  "Return non-nil when NAME is a live session in the selected frame."
  (and (stringp name) (project-tab-sessions--tabs name) t))

(defun lazyemacs-sesh--live-names ()
  "Return live session names, current first and then most recent.
Groups whose names start with a space are internal placeholders."
  (seq-remove (lambda (name) (or (null name) (string-prefix-p " " name)))
              (my/session-names)))

(defun lazyemacs-sesh--live-root (name)
  "Return the project root of live session NAME."
  (seq-some (lambda (entry) (alist-get 'project-tab-sessions-root (cdr entry)))
            (project-tab-sessions--tabs name)))

(defun lazyemacs-sesh--dir (directory)
  "Return DIRECTORY as a canonical directory name.
Remote names are only expanded, to avoid opening connections."
  (let ((expanded (expand-file-name directory)))
    (file-name-as-directory
     (if (file-remote-p expanded) expanded (file-truename expanded)))))

(defun lazyemacs-sesh--live-for-root (root)
  "Return the live session whose project root is ROOT."
  (seq-find (lambda (name) (equal root (lazyemacs-sesh--live-root name)))
            (lazyemacs-sesh--live-names)))

;;; Session directories as projects

;; A session made from a directory outside version control, such as a zoxide
;; entry, has a root but no project, so `SPC p f', `SPC /' and project
;; terminals would prompt for one.  This backend makes the session's directory
;; the project.  It runs after `project-try-vc', so a repository inside the
;; directory is still its own project, and before `my/project-try-manifest',
;; so a package.json below the root does not split the session.

(defvar lazyemacs-sesh--root-projects t
  "Non-nil lets `lazyemacs-sesh--try-root' find projects.
Connecting binds it to nil, so a directory inside another session's root
gets a session of its own.")

(defun lazyemacs-sesh--live-roots ()
  "Return the roots of live sessions in every frame."
  (delete-dups
   (delq nil (mapcar (lambda (tab) (alist-get 'project-tab-sessions-root (cdr tab)))
                     (seq-mapcat (lambda (frame) (frame-parameter frame 'tabs))
                                 (frame-list))))))

(defun lazyemacs-sesh--try-root (directory)
  "Return a project for DIRECTORY from the session directories.
DIRECTORY belongs to the innermost live session root containing it.  A known
project root counts on its own after its session closes, so the dashboard
and `project-switch-project' can reopen it."
  (when lazyemacs-sesh--root-projects
    (let* ((directory (lazyemacs-sesh--dir directory))
           (root (or (seq-reduce (lambda (best root)
                                   (if (and (string-prefix-p root directory)
                                            (> (length root) (length best)))
                                       root
                                     best))
                                 (lazyemacs-sesh--live-roots) nil)
                     ;; Known roots are abbreviated; check existence last, as
                     ;; project.el forgets roots that are gone.
                     (and (member (abbreviate-file-name directory)
                                  (project-known-project-roots))
                          (file-directory-p directory)
                          directory))))
      ;; The shape `project-try-vc' returns for a directory without a VCS.
      (and root (list 'vc nil root)))))

(add-hook 'project-find-functions #'lazyemacs-sesh--try-root 80)

(require 'init-sesh-store)

(require 'init-sesh-layouts)

(defun lazyemacs-sesh--save (name &optional quiet force)
  "Save live session NAME to its file.  Return non-nil when saved.
With QUIET, skip sessions owned by another Emacs instead of signaling.
Unless FORCE (an explicit save), never save a session that is restoring
or failed to restore, and never replace a file that has buffers with a
layout that has none."
  (when-let* (((not lazyemacs-sesh--inhibit-save))
              ((or force (not (member name lazyemacs-sesh--unsaveable))))
              (data (lazyemacs-sesh--serialize name))
              ((lazyemacs-sesh--worth-saving-p data)))
    (if (or (and quiet (lazyemacs-sesh--lock-owner name))
            (and (not force)
                 (not (lazyemacs-sesh--has-buffers-p data))
                 (lazyemacs-sesh--has-buffers-p (lazyemacs-sesh--saved-data name))))
        nil
      (lazyemacs-sesh--lock name)
      (let ((text (prin1-to-string (plist-put (copy-sequence data) :last-used nil)))
            (file (lazyemacs-sesh--file name)))
        ;; Unreadable objects would make the whole file unloadable later.
        (when (string-match-p "#<" text)
          (setq data (plist-put data :tabs
                                (mapcar (lambda (tab)
                                          (if (string-match-p "#<" (prin1-to-string tab))
                                              (plist-put (copy-sequence tab) :state nil)
                                            tab))
                                        (plist-get data :tabs)))))
        (unless (and (equal text (gethash name lazyemacs-sesh--written))
                     (file-exists-p file))
          (lazyemacs-sesh--record name data)
          (puthash name text lazyemacs-sesh--written))
        t))))

(defun lazyemacs-sesh-save (name)
  "Save session NAME now (the current session interactively)."
  (interactive (list (lazyemacs-sesh--read "Save session: " t)))
  (unless (lazyemacs-sesh--live-p name) (user-error "No live session named %s" name))
  (let ((lazyemacs-sesh--inhibit-save nil))
    (if (lazyemacs-sesh--save name nil t)
        (progn
          (setq lazyemacs-sesh--unsaveable (delete name lazyemacs-sesh--unsaveable))
          (message "Saved session %s" name))
      (message "Session %s has nothing to save" name))))

(defun lazyemacs-sesh--write-state ()
  "Record the live sessions and the current one for the next startup."
  (unless lazyemacs-sesh--inhibit-save
    (lazyemacs-sesh--write-file
     lazyemacs-sesh-state-file
     (list :sessions (seq-filter #'lazyemacs-sesh--saved-data
                                 (delete-dups (append (lazyemacs-sesh--live-names)
                                                      lazyemacs-sesh--failed)))
           :current (lazyemacs-sesh--current)
           :previous lazyemacs-sesh--previous))))

(defun lazyemacs-sesh-save-all (&optional quiet)
  "Save every live session and remember them for the next startup.
With QUIET, skip sessions owned by another Emacs instead of failing."
  (interactive)
  (when (and lazyemacs-sesh--inhibit-save (called-interactively-p 'interactive))
    (setq lazyemacs-sesh--inhibit-save nil))
  (let ((saved 0) (skipped nil))
    (dolist (name (lazyemacs-sesh--live-names))
      ;; Sessions owned by another Emacs are skipped, never overwritten.
      (cond ((lazyemacs-sesh--save name t) (setq saved (1+ saved)))
            ((lazyemacs-sesh--lock-owner name) (push name skipped))))
    (lazyemacs-sesh--write-state)
    (unless quiet
      (message "Saved %d session%s%s" saved (if (= saved 1) "" "s")
               (if skipped (format "; %s open in another Emacs" (string-join skipped ", ")) "")))
    saved))

(defun lazyemacs-sesh-stop-saving ()
  "Stop saving sessions for the rest of this Emacs, like LazyVim's `SPC q d'.
Saved files are kept; quitting will not overwrite them.  `SPC q S' resumes."
  (interactive)
  (setq lazyemacs-sesh--inhibit-save t)
  (message "Sessions will not be saved in this Emacs"))

(require 'init-sesh-restore)
(require 'init-sesh-history)

;;; Connecting

(defun lazyemacs-sesh--note-switch (from to)
  "Remember FROM as the previous session after switching to TO."
  (when (and from (not (equal from to)))
    (setq lazyemacs-sesh--previous from)))

(defun lazyemacs-sesh--after-select (from-tab to-tab)
  "Save the session left when moving from FROM-TAB to TO-TAB."
  (let ((from (alist-get 'group from-tab))
        (to (alist-get 'group to-tab)))
    (unless (equal from to)
      (lazyemacs-sesh--note-switch from to)
      (when (lazyemacs-sesh--live-p from)
        (ignore-errors (lazyemacs-sesh--save from t))))))

(defun lazyemacs-sesh--unique-name (name root)
  "Return NAME, or NAME qualified by ROOT if another session uses it."
  (let ((candidate name) (suffix 1))
    (while (or (lazyemacs-sesh--live-p candidate)
               (let ((data (lazyemacs-sesh--saved-data candidate)))
                 (and (file-exists-p (lazyemacs-sesh--file candidate))
                      (or (not data) (not root) (not (equal root (plist-get data :root))))))
               (and (assoc candidate lazyemacs-sesh-sessions)
                    (not (equal root (lazyemacs-sesh--configured-root candidate)))))
      (setq candidate (format "%s (%s)%s" name (abbreviate-file-name (or root "new"))
                              (if (= suffix 1) "" (format " <%d>" suffix)))
            suffix (1+ suffix)))
    candidate))

(defun lazyemacs-sesh--create (name &optional root)
  "Create an empty session NAME, bound to project ROOT when non-nil."
  (lazyemacs-sesh--lock name)
  (lazyemacs-sesh--new-tab name root)
  (when root
    (let ((default-directory root))
      (funcall lazyemacs-sesh-open-root-function root)))
  name)

(defun lazyemacs-sesh--connect-directory (directory)
  "Connect to the session for DIRECTORY's project, creating it if needed."
  (let* ((directory (lazyemacs-sesh--dir directory))
         (project (let ((lazyemacs-sesh--root-projects nil))
                    (project-current nil directory)))
         (root (if project (project-tab-sessions--root project) directory)))
    ;; A directory outside version control becomes a project of its own.
    (project-remember-project (or project (list 'vc nil root)))
    (if-let* ((live (lazyemacs-sesh--live-for-root root)))
        (project-tab-sessions-switch live)
      (if-let* ((data (lazyemacs-sesh--saved-for-root root)))
          (lazyemacs-sesh--restore data)
        (let ((name (lazyemacs-sesh--unique-name
                     (if project (project-name project)
                       (file-name-nondirectory (directory-file-name root)))
                     root)))
          (if-let* ((config (lazyemacs-sesh--local-config root)))
              (lazyemacs-sesh--build (or (plist-get config :name) name)
                                     (plist-put config :root root)
                                     (lazyemacs-sesh--local-file root))
            (lazyemacs-sesh--create name root)))))))

(defun lazyemacs-sesh-connect-to (target)
  "Connect to TARGET: a session name, a directory, or a new session name.
A live session is selected, a saved one is restored, a configured one is
built, and a directory opens (or creates) the session for its project."
  (interactive (list (lazyemacs-sesh--read "Connect to session or directory: ")))
  (setq target (string-trim target))
  (when (string-empty-p target) (user-error "Session name is empty"))
  (let ((from (lazyemacs-sesh--current)))
    (unless (equal from target)
      (when (lazyemacs-sesh--live-p from) (ignore-errors (lazyemacs-sesh--save from t))))
    (prog1
        (cond ((lazyemacs-sesh--live-p target) (project-tab-sessions-switch target))
              ((lazyemacs-sesh--saved-data target) (lazyemacs-sesh--restore (lazyemacs-sesh--saved-data target)))
              ((assoc target lazyemacs-sesh-sessions)
               (lazyemacs-sesh--build target (cdr (assoc target lazyemacs-sesh-sessions)) t))
              ((and (or (string-match-p "[/\\~]" target) (member target '("." "..")))
                    (file-directory-p (expand-file-name target)))
               (lazyemacs-sesh--connect-directory target))
              (t (lazyemacs-sesh--create target)))
      (lazyemacs-sesh--note-switch from (lazyemacs-sesh--current)))))

(defun lazyemacs-sesh-last ()
  "Switch to the previous session, restoring it if it was closed."
  (interactive)
  (let ((previous lazyemacs-sesh--previous))
    (unless (and previous (not (equal previous (lazyemacs-sesh--current)))
                 (or (lazyemacs-sesh--live-p previous)
                     (lazyemacs-sesh--saved-data previous)))
      (user-error "No previous session"))
    (lazyemacs-sesh-connect-to previous)))

(require 'init-sesh-picker)

;;; Detach, kill, rename, forget

(defun lazyemacs-sesh--leave (name)
  "Select a session other than NAME, creating Main when NAME is the last one."
  (let ((others (remove name (lazyemacs-sesh--live-names))))
    (cond
     ((not (equal name (lazyemacs-sesh--current))))
     ((and lazyemacs-sesh--previous (member lazyemacs-sesh--previous others))
      (project-tab-sessions-switch lazyemacs-sesh--previous))
     (others (project-tab-sessions-switch (car others)))
     (t
      ;; The last session is closing: open a fresh default session.  When it
      ;; is the default session itself, use a temporary name until it closes.
      (let ((tab-bar-new-tab-choice "*scratch*")) (tab-bar-new-tab))
      (tab-bar-change-tab-group (if (equal name project-tab-sessions-default-group)
                                    " lazyemacs-sesh-new"
                                  project-tab-sessions-default-group))
      (when (and (bound-and-true-p lazyemacs-dashboard) (fboundp 'lazyemacs-dashboard))
        (lazyemacs-dashboard))))))

(defun lazyemacs-sesh--close (name)
  "Close the layouts of live session NAME, keeping buffers and processes."
  (lazyemacs-sesh--leave name)
  (tab-bar-close-group-tabs name)
  (when (project-tab-sessions--tabs " lazyemacs-sesh-new")
    (dolist (entry (project-tab-sessions--tabs " lazyemacs-sesh-new"))
      (tab-bar-change-tab-group project-tab-sessions-default-group (car entry))))
  (lazyemacs-sesh--unlock name)
  (setq lazyemacs-sesh--previous name)
  (force-mode-line-update t))

(defun lazyemacs-sesh-detach (name)
  "Save session NAME and close its layouts, keeping its buffers.
Connect again (s-p) to bring the layouts back."
  (interactive (list (lazyemacs-sesh--read "Detach session: " t)))
  (unless (lazyemacs-sesh--live-p name) (user-error "No live session named %s" name))
  (lazyemacs-sesh--save name)
  (lazyemacs-sesh--close name)
  (message "Detached session %s" name))

(defun lazyemacs-sesh--kill-candidates (name root)
  "Return the buffers that killing session NAME with ROOT would kill."
  (let ((others (remove name (lazyemacs-sesh--live-names))))
    (seq-filter
     (lambda (buffer)
       (let ((sessions (buffer-local-value 'lazyemacs-sesh--buffer-sessions buffer))
             (name-of (buffer-name buffer)))
         (and (not (string-prefix-p " " name-of))
              ;; Dirvish owns these transient subprocess buffers.  They inherit
              ;; the project directory, but its pending sentinels still need
              ;; to read and dispose of them after the Dired buffer is closed.
              (not (string-prefix-p "*dirvish-batch*" name-of))
              (not (member name-of '("*scratch*" "*Messages*")))
              (not (equal name-of (bound-and-true-p lazyemacs-dashboard-buffer-name)))
              (not (seq-intersection sessions others))
              (if root
                  (let ((file (with-current-buffer buffer
                                (or buffer-file-name (expand-file-name default-directory)))))
                    (and (not (file-remote-p file))
                         (file-in-directory-p file root)))
                (equal sessions (list name))))))
     (buffer-list))))

(defun lazyemacs-sesh-kill (name)
  "Close session NAME and kill its buffers and their processes.
Buffers under the session root that another live session shows are kept.
The saved file stays; use `lazyemacs-sesh-forget' to delete it."
  (interactive (list (lazyemacs-sesh--read "Kill session: " t)))
  (unless (lazyemacs-sesh--live-p name) (user-error "No live session named %s" name))
  (let* ((root (lazyemacs-sesh--live-root name))
         (victims (lazyemacs-sesh--kill-candidates name root)))
    (when (y-or-n-p (format "Kill session %s and %d buffer%s%s? " name (length victims)
                            (if (= (length victims) 1) "" "s")
                            (if root (format " under %s" (abbreviate-file-name root)) "")))
      ;; Killing discards the live layout; only detaching saves it.
      (let ((lazyemacs-sesh--inhibit-save t)) (lazyemacs-sesh--close name))
      (save-some-buffers nil (lambda () (memq (current-buffer) victims)))
      (dolist (buffer victims)
        (when (buffer-live-p buffer)
          (when-let* ((process (get-buffer-process buffer)))
            (set-process-query-on-exit-flag process nil))
          (kill-buffer buffer)))
      (message "Killed session %s" name))))

(defun lazyemacs-sesh-rename (name new-name)
  "Rename session NAME to NEW-NAME, live or saved, including its file."
  (interactive
   (let ((name (lazyemacs-sesh--read "Rename session: ")))
     (list name (read-string "New session name: " name))))
  (setq new-name (string-trim new-name))
  (when (string-empty-p new-name) (user-error "Session name is empty"))
  (unless (equal name new-name)
    (let ((live (lazyemacs-sesh--live-p name))
          (source (lazyemacs-sesh--file name))
          (target (lazyemacs-sesh--file new-name))
          acquired)
      ;; On a case-insensitive volume TARGET may be SOURCE itself.
      (when (or (lazyemacs-sesh--live-p new-name) (file-exists-p target))
        (user-error "Session %s already exists or aliases a saved session" new-name))
      (lazyemacs-sesh--lock name)
      (unwind-protect
          (let ((data (lazyemacs-sesh--saved-data name)))
            (unless (or live data) (user-error "No session named %s" name))
            (lazyemacs-sesh--lock new-name)
            (setq acquired t)
            (when (file-exists-p target) (user-error "Session %s appeared" new-name))
            (when data
              (setq data (plist-put data :name new-name))
              (lazyemacs-sesh--write-file target data)
              (unless (equal data (lazyemacs-sesh--saved-data new-name))
                (error "Cannot verify renamed session. Original retained")))
            (when live (my/session-rename name new-name))
            (dolist (buffer (buffer-list))
              (with-current-buffer buffer
                (when (member name lazyemacs-sesh--buffer-sessions)
                  (setq lazyemacs-sesh--buffer-sessions
                        (cons new-name (delete name lazyemacs-sesh--buffer-sessions))))))
            (when (equal lazyemacs-sesh--previous name) (setq lazyemacs-sesh--previous new-name))
            (when (member name lazyemacs-sesh--unsaveable)
              (setq lazyemacs-sesh--unsaveable
                    (cons new-name (delete name lazyemacs-sesh--unsaveable))))
            (when data (delete-file source))
            (remhash source lazyemacs-sesh--summaries)
            (remhash name lazyemacs-sesh--written)
            (when live (lazyemacs-sesh--save new-name t)))
        (unless (lazyemacs-sesh--live-p name) (lazyemacs-sesh--unlock name))
        (when (and acquired (not (lazyemacs-sesh--live-p new-name)))
          (lazyemacs-sesh--unlock new-name))))))

(defun lazyemacs-sesh-forget (name)
  "Delete the saved file of session NAME.  A live session must be closed first."
  (interactive (list (lazyemacs-sesh--read "Forget saved session: ")))
  (when (lazyemacs-sesh--live-p name)
    (user-error "Session %s is open; detach or kill it before forgetting it" name))
  (let ((file (lazyemacs-sesh--file name)))
    (unless (file-exists-p file) (user-error "No saved session named %s" name))
    (lazyemacs-sesh--lock name)
    (unwind-protect
        (progn
          (unless (lazyemacs-sesh--saved-data name) (user-error "Cannot verify %s" name))
          (delete-file file)
          (remhash file lazyemacs-sesh--summaries))
      (lazyemacs-sesh--unlock name))
    (remhash name lazyemacs-sesh--written)
    (message "Forgot session %s" name)))

(require 'init-sesh-config)

(defun lazyemacs-sesh-dired (target)
  "Connect to TARGET and open its root in Dired."
  (interactive (list (lazyemacs-sesh--read "Open session root: ")))
  (dired (lazyemacs-sesh--connect-root target)))

(defun lazyemacs-sesh-magit (target)
  "Connect to TARGET and show its Git status."
  (interactive (list (lazyemacs-sesh--read "Git status of session: ")))
  (let ((root (lazyemacs-sesh--connect-root target)))
    (require 'magit)
    (magit-status-setup-buffer root)))

(defun lazyemacs-sesh-terminal (target)
  "Connect to TARGET and show its project terminal."
  (interactive (list (lazyemacs-sesh--read "Terminal in session: ")))
  (let ((default-directory (lazyemacs-sesh--connect-root target)))
    (my/project-ghostel)))

(defun lazyemacs-sesh-find-file (target)
  "Connect to TARGET and find a file in its root."
  (interactive (list (lazyemacs-sesh--read "Find file in session: ")))
  (let ((default-directory (lazyemacs-sesh--connect-root target)))
    (if (project-current nil default-directory)
        (project-find-file)
      (call-interactively #'find-file))))

(defun lazyemacs-sesh-ripgrep (target)
  "Connect to TARGET and search its root with ripgrep."
  (interactive (list (lazyemacs-sesh--read "Search session: ")))
  (consult-ripgrep (lazyemacs-sesh--connect-root target)))

;;; Worktrees and clones

(defun lazyemacs-sesh--target-directory (target)
  "Return the directory of session or directory TARGET."
  (or (lazyemacs-sesh--live-root target)
      (plist-get (lazyemacs-sesh--saved-data target) :root)
      (ignore-errors (lazyemacs-sesh--configured-root target))
      (and (file-directory-p (expand-file-name target)) (lazyemacs-sesh--dir target))
      (user-error "No directory for %s" target)))

(defun lazyemacs-sesh-worktree-add (target branch)
  "Create a Git worktree for BRANCH beside TARGET's repository and connect.
The worktree goes to ../REPO-BRANCH; BRANCH is created when it is new."
  (interactive
   (list (lazyemacs-sesh--read "Repository session or directory: ")
         (read-string "Branch for the new worktree: ")))
  (setq branch (string-trim branch))
  (when (string-empty-p branch) (user-error "Branch name is empty"))
  (let* ((directory (lazyemacs-sesh--target-directory target))
         (main (or (car (lazyemacs-sesh--worktrees directory))
                   (user-error "%s is not in a Git repository" directory)))
         (repo (file-name-nondirectory (directory-file-name main)))
         (worktree (expand-file-name
                    (format "%s-%s" repo (replace-regexp-in-string "[/\\\\:]" "-" branch))
                    (file-name-directory (directory-file-name main))))
         (exists (lazyemacs-sesh--git main "show-ref" "--verify" "--quiet"
                                      (concat "refs/heads/" branch))))
    (unless (file-directory-p worktree)
      (with-temp-buffer
        (let ((default-directory main))
          (unless (eq 0 (apply #'call-process "git" nil t nil "worktree" "add"
                               (if exists (list worktree branch)
                                 (list "-b" branch worktree))))
            (user-error "git worktree add failed: %s" (string-trim (buffer-string)))))))
    (lazyemacs-sesh-connect-to worktree)))

(defun lazyemacs-sesh--clone-target (url)
  "Return the directory name for cloning URL."
  (let ((name (replace-regexp-in-string
               "\\.git\\'" ""
               (car (last (split-string (string-trim-right url "/+") "[/:]" t))))))
    (expand-file-name name lazyemacs-sesh-clone-directory)))

(defun lazyemacs-sesh-clone (url &optional directory)
  "Clone URL into `lazyemacs-sesh-clone-directory' and connect to it.
With a prefix argument, ask for the DIRECTORY.  Cloning runs in the
background; its output is in the *lazyemacs-clone* buffer."
  (interactive
   (let ((url (read-string "Clone repository URL: ")))
     (list url (when current-prefix-arg
                 (read-directory-name "Clone into: " nil nil nil
                                      (file-name-nondirectory (lazyemacs-sesh--clone-target url)))))))
  (when (string-empty-p (string-trim url)) (user-error "Repository URL is empty"))
  (let ((target (expand-file-name (or directory (lazyemacs-sesh--clone-target url))))
        (buffer (get-buffer-create "*lazyemacs-clone*")))
    (when (file-exists-p target) (user-error "%s already exists" target))
    (make-directory (file-name-directory (directory-file-name target)) t)
    (with-current-buffer buffer
      (let ((inhibit-read-only t)) (erase-buffer) (insert "git clone " url "\n")))
    (make-process
     :name "lazyemacs-clone"
     :buffer buffer
     :command (list (or (executable-find "git") "git") "clone" "--" url target)
     :sentinel (lambda (process _event)
                 (when (memq (process-status process) '(exit signal))
                   (if (and (eq (process-status process) 'exit)
                            (zerop (process-exit-status process)))
                       (progn (message "Cloned %s" url)
                              (lazyemacs-sesh-connect-to target))
                     (display-buffer buffer)
                     (message "Cloning %s failed; see *lazyemacs-clone*" url)))))))

;;; Shell entry point (bin/lazyemacs-connect)

(defun lazyemacs-sesh--client-frames ()
  "Return visible frames that can show a session, most recent first."
  (seq-filter (lambda (frame)
                (and (frame-visible-p frame)
                     (not (eq frame terminal-frame))
                     (not (frame-parameter frame 'parent-frame))))
              (cons (selected-frame) (frame-list))))

(defun lazyemacs-sesh-cli-has-frame-p ()
  "Return t when a visible frame exists, for `lazyemacs-connect -c'."
  (and (lazyemacs-sesh--client-frames) t))

(defun lazyemacs-sesh-cli-connect (target)
  "Connect to TARGET in the most recent visible frame and raise it.
Called by bin/lazyemacs-connect through emacsclient."
  (let ((frame (or (car (lazyemacs-sesh--client-frames)) (selected-frame))))
    (with-selected-frame frame
      (lazyemacs-sesh-connect-to target))
    (select-frame-set-input-focus frame)
    (lazyemacs-sesh--current)))

;;; Restoring the sessions open at exit

(defun lazyemacs-sesh-restore (&optional startup)
  "Reopen the sessions that were open when Emacs last exited.
With STARTUP, replace the pristine startup layout instead of keeping it."
  (interactive)
  (let* ((state (lazyemacs-sesh--read-file lazyemacs-sesh-state-file))
         (state (and (plistp state) state))
         (names (seq-filter #'lazyemacs-sesh--saved-data (plist-get state :sessions)))
         (current (plist-get state :current))
         (pristine (and startup (lazyemacs-sesh--current)))
         restored)
    (cond
     ((and (not names) startup) nil)
     ((not names)
      (user-error "No saved sessions to restore; sessions are saved on exit or with SPC q S"))
     (t
      ;; At startup the default session is an empty tab: let a saved version
      ;; of it restore in place instead of selecting the empty one.
      (when pristine (tab-bar-change-tab-group " lazyemacs-sesh-startup"))
      (unwind-protect
          (dolist (name names)
            (unless (lazyemacs-sesh--live-p name)
              ;; One broken session must not keep the others from reopening.
              (condition-case err
                  (progn (lazyemacs-sesh--restore (lazyemacs-sesh--saved-data name))
                         (setq lazyemacs-sesh--failed (delete name lazyemacs-sesh--failed))
                         (push name restored))
                (error
                 (unless (member name lazyemacs-sesh--failed)
                   (setq lazyemacs-sesh--failed (append lazyemacs-sesh--failed (list name))))
                 (message "Could not restore session %s: %s" name (error-message-string err))))))
        (when pristine
          (let ((others (lazyemacs-sesh--live-names)))
            (if (not others)
                (tab-bar-change-tab-group pristine)
              (when (equal (lazyemacs-sesh--current) " lazyemacs-sesh-startup")
                (project-tab-sessions-switch (car others)))
              (tab-bar-close-group-tabs " lazyemacs-sesh-startup")))))
      (when (lazyemacs-sesh--live-p current)
        (project-tab-sessions-switch current))
      (setq lazyemacs-sesh--previous
            (let ((previous (plist-get state :previous)))
              (and (not (equal previous (lazyemacs-sesh--current))) previous)))
      (message "Restored %d session%s" (length restored) (if (= (length restored) 1) "" "s"))
      (nreverse restored)))))

(defun lazyemacs-sesh-restore-last ()
  "Restore the most recently used saved session that is not open."
  (interactive)
  (let ((data (seq-find (lambda (data) (not (lazyemacs-sesh--live-p (plist-get data :name))))
                        (lazyemacs-sesh--saved))))
    (unless data (user-error "No closed saved session"))
    (lazyemacs-sesh-connect-to (plist-get data :name))))

(defun lazyemacs-sesh-import-desktop ()
  "Restore the desktop saved by older LazyEmacs versions as sessions.
Each restored tab group is then saved to its own session file."
  (interactive)
  (my/session-restore-desktop)
  (message "Imported the desktop as %d session files" (lazyemacs-sesh-save-all t)))

(defun lazyemacs-sesh--startup ()
  "Restore the sessions open at exit unless disabled or in batch mode."
  (when (and lazyemacs-sesh-restore-on-startup
             (not lazyemacs-sesh--no-restore-arg)
             (not noninteractive))
    (condition-case err
        (lazyemacs-sesh-restore t)
      (error (message "Could not restore sessions: %s" (error-message-string err))))))

(defun lazyemacs-sesh--startup-daemon (&rest _)
  "Restore sessions in the first client frame of a daemon."
  (remove-hook 'server-after-make-frame-hook #'lazyemacs-sesh--startup-daemon)
  (lazyemacs-sesh--startup))

(defun lazyemacs-sesh--kill-emacs ()
  "Save sessions and release this Emacs's locks."
  (ignore-errors (lazyemacs-sesh-save-all t))
  (dolist (name (lazyemacs-sesh--live-names))
    (ignore-errors (lazyemacs-sesh--unlock name))))

;;; Session-scoped buffers

(defun lazyemacs-sesh--mark-buffer (buffer session)
  "Record that BUFFER was shown in SESSION."
  (when (and session (buffer-live-p buffer)
             (not (string-prefix-p " " (buffer-name buffer)))
             (not (minibufferp buffer)))
    (with-current-buffer buffer
      (unless (member session lazyemacs-sesh--buffer-sessions)
        (push session lazyemacs-sesh--buffer-sessions)))))

(defun lazyemacs-sesh--track-windows (frame)
  "Record the buffers shown on FRAME as belonging to its current session."
  (let ((session (alist-get 'group (tab-bar--current-tab-find nil frame))))
    (dolist (window (window-list frame 'nomini))
      (lazyemacs-sesh--mark-buffer (window-buffer window) session))))

(defun lazyemacs-sesh-buffer-p (buffer &optional session)
  "Return non-nil when BUFFER was shown in SESSION (default: the current one)."
  (let ((session (or session (lazyemacs-sesh--current))))
    (or (not session)
        (member session (buffer-local-value 'lazyemacs-sesh--buffer-sessions
                                            (get-buffer buffer))))))

(defvar lazyemacs-sesh-buffer-source
  (list :name "Session buffers" :narrow ?s :category 'buffer :face 'consult-buffer
        :history 'buffer-name-history :default t
        :state (lambda () (consult--buffer-state))
        :items (lambda ()
                 (consult--buffer-query :sort 'visibility
                                        :predicate #'lazyemacs-sesh-buffer-p
                                        :as #'consult--buffer-pair)))
  "Consult source of buffers shown in the current session.")

(defvar lazyemacs-sesh-all-buffers-source
  (list :name "All buffers" :narrow ?a :hidden t :category 'buffer :face 'consult-buffer
        :history 'buffer-name-history
        :state (lambda () (consult--buffer-state))
        :items (lambda () (consult--buffer-query :sort 'visibility :as #'consult--buffer-pair)))
  "Consult source of every buffer, hidden until narrowed with `a'.")

(defvar lazyemacs-sesh-buffer-sources
  '(lazyemacs-sesh-buffer-source lazyemacs-sesh-all-buffers-source
    consult-source-recent-file)
  "Sources of `lazyemacs-sesh-buffer'.")

(defun lazyemacs-sesh-buffer ()
  "Switch to a buffer of this session; type `a SPC' to see all buffers."
  (interactive)
  (require 'consult)
  (if lazyemacs-sesh-scope-buffers
      (consult-buffer lazyemacs-sesh-buffer-sources)
    (consult-buffer)))

(defun lazyemacs-sesh--skip-buffer-p (_window buffer _bury-or-kill)
  "Return non-nil when BUFFER does not belong to the current session."
  (not (lazyemacs-sesh-buffer-p buffer)))

(defun my/session-previous-buffer ()
  "Show the previous buffer of this window that belongs to this session."
  (interactive)
  (let ((switch-to-prev-buffer-skip (if lazyemacs-sesh-scope-buffers
                                        #'lazyemacs-sesh--skip-buffer-p
                                      switch-to-prev-buffer-skip)))
    (previous-buffer)))

(defun my/session-next-buffer ()
  "Show the next buffer of this window that belongs to this session."
  (interactive)
  (let ((switch-to-prev-buffer-skip (if lazyemacs-sesh-scope-buffers
                                        #'lazyemacs-sesh--skip-buffer-p
                                      switch-to-prev-buffer-skip)))
    (next-buffer)))

;;; Display

(defun lazyemacs-sesh-mode-line-string ()
  "Return the current session name for the mode line."
  (when-let* ((name (and lazyemacs-sesh-mode-line (lazyemacs-sesh--current))))
    (propertize (format " %s " name) 'face 'shadow
                'help-echo "Session (s-p switches)")))

(defvar lazyemacs-sesh-mode-line-construct '(:eval (lazyemacs-sesh-mode-line-string))
  "Mode line construct showing the current session.")
(put 'lazyemacs-sesh-mode-line-construct 'risky-local-variable t)

(defun lazyemacs-sesh-dashboard-insert (indent width &optional limit)
  "Insert LIMIT recent sessions at INDENT, WIDTH wide."
  (when-let* ((rows (seq-take
                     (seq-remove (lambda (row)
                                   (and (plist-get row :open)
                                        (equal (plist-get row :name) "Main")
                                        (not (plist-get row :root))
                                        (not (cdr (plist-get row :tabs)))))
                                 (lazyemacs-sesh-rows))
                     (or limit 5))))
    (insert (make-string indent ?\s)
            (propertize "Sessions" 'face 'lazyemacs-dashboard-heading) "\n")
    (dolist (row rows)
      (let* ((name (plist-get row :name))
             (label (truncate-string-to-width name (max 10 (/ width 2)) nil nil "…")))
        (insert (make-string indent ?\s))
        (insert-text-button label 'action (lambda (_) (lazyemacs-sesh-connect-to name))
                            'follow-link t 'target (cons 'session name))
        (insert "  " (propertize (truncate-string-to-width
                                  (lazyemacs-sesh-row-label row)
                                  (max 1 (- width (string-width label) 2)) nil nil "…")
                                 'face 'shadow) "\n")))
    (insert "\n")))

;;; Embark actions

(dolist (binding '(("RET" . lazyemacs-sesh-connect-to)
                   ("d" . lazyemacs-sesh-detach)
                   ("k" . lazyemacs-sesh-detach)
                   ("D" . lazyemacs-sesh-kill)
                   ("r" . lazyemacs-sesh-rename)
                   ("o" . lazyemacs-sesh-dired)
                   ("g" . lazyemacs-sesh-magit)
                   ("t" . lazyemacs-sesh-terminal)
                   ("f" . lazyemacs-sesh-find-file)
                   ("/" . lazyemacs-sesh-ripgrep)
                   ("x" . lazyemacs-sesh-forget)
                   ("w" . lazyemacs-sesh-worktree-add)
                   ("b" . lazyemacs-sesh-rebuild)
                   ("s" . lazyemacs-sesh-save)))
  (keymap-set my/embark-session-map (car binding) (cdr binding)))

(with-eval-after-load 'embark
  ;; Keep the picker open after actions that change the list, and refresh it.
  (dolist (action '(lazyemacs-sesh-detach lazyemacs-sesh-rename lazyemacs-sesh-forget
                    lazyemacs-sesh-save))
    (setf (alist-get action embark-quit-after-action) nil))
  (dolist (action '(lazyemacs-sesh-detach lazyemacs-sesh-rename lazyemacs-sesh-forget))
    (add-to-list 'embark-post-action-hooks `(,action embark--restart))))

;;; Compatibility with earlier session commands

(defalias 'my/session-save #'lazyemacs-sesh-save-all
  "Save every live session (formerly the global desktop).")
(defalias 'my/session-restore #'lazyemacs-sesh-restore
  "Reopen the sessions open at exit (formerly the global desktop).")
(defalias 'my/session-stop-saving #'lazyemacs-sesh-stop-saving
  "Stop saving sessions for the rest of this Emacs.")

;;; Activation

(add-hook 'tab-bar-tab-post-select-functions #'lazyemacs-sesh--after-select)
(add-hook 'window-buffer-change-functions #'lazyemacs-sesh--track-windows)
(unless (member 'lazyemacs-sesh-mode-line-construct (ensure-list global-mode-string))
  ;; A mode-line list starting with a symbol is a conditional, so lead with "".
  (setq global-mode-string
        (append (if (and (consp global-mode-string) (stringp (car global-mode-string)))
                    global-mode-string
                  (cons "" (ensure-list global-mode-string)))
                '(lazyemacs-sesh-mode-line-construct))))

(defvar lazyemacs-sesh--save-timer nil)

(defun lazyemacs-sesh-reset-timer ()
  "Apply the configured interval, replacing any previous timer."
  (when (timerp lazyemacs-sesh--save-timer) (cancel-timer lazyemacs-sesh--save-timer))
  (setq lazyemacs-sesh--save-timer
        (when (and lazyemacs-sesh-save-interval (> lazyemacs-sesh-save-interval 0))
          (run-with-idle-timer lazyemacs-sesh-save-interval t #'lazyemacs-sesh-save-all t))))

;; Batch runs (tests, scripts) never restore, autosave, or write on exit.
(unless noninteractive
  (add-hook 'kill-emacs-hook #'lazyemacs-sesh--kill-emacs)
  (lazyemacs-sesh-reset-timer)
  (if (daemonp)
      (add-hook 'server-after-make-frame-hook #'lazyemacs-sesh--startup-daemon)
    (add-hook 'after-init-hook #'lazyemacs-sesh--startup 90)))

(provide 'init-sesh)
;;; init-sesh.el ends here
