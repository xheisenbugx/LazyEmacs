;;; init-sesh-config.el --- Configured sessions and project trust -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep project data and explicit command approval together.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;;; Configured sessions

(defun lazyemacs-define-session (name &rest plist)
  "Declare session NAME, built the first time you connect to it.
PLIST supports :root (a directory), :startup (a function run in the root
after the layouts are built), and :layouts, a list of (NAME . LAYOUT) where
LAYOUT is a plist of any of:
  :file FILE        visit FILE (relative to the root)
  :dired DIRECTORY  show DIRECTORY in Dired (split right of a file)
  :terminal COMMAND start a terminal in the root and run COMMAND (\"\" for a shell)
  :command COMMAND  call COMMAND in the root after the rest of the layout
Once saved, the session restores from its file; use the Embark action
\"rebuild\" (b) to build it from this declaration again."
  (setf (alist-get name lazyemacs-sesh-sessions nil nil #'equal) plist)
  name)

(defun lazyemacs-sesh--local-file (root)
  "Return ROOT's session data file name."
  (expand-file-name lazyemacs-sesh-local-file root))

(defun lazyemacs-sesh--local-config (root)
  "Read ROOT's `.lazyemacs-session.el' as data, or return nil."
  (let ((file (lazyemacs-sesh--local-file root)))
    (when (and (not (file-remote-p file)) (file-readable-p file))
      (let ((data (lazyemacs-sesh--read-file file)))
        (if (plistp data) data
          (message "Ignoring %s: it must contain one property list" file)
          nil)))))

(defun lazyemacs-sesh--runs-commands-p (plist)
  "Return non-nil when session PLIST would run commands."
  (or (plist-get plist :startup)
      (seq-some (lambda (layout)
                  (and (consp layout)
                       (or (plist-get (cdr layout) :terminal) (plist-get (cdr layout) :command))))
                (plist-get plist :layouts))))

(defun lazyemacs-sesh--file-hash (file)
  "Return the SHA-256 of FILE's contents."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (secure-hash 'sha256 (current-buffer))))

(defun lazyemacs-sesh--trusted-p (file)
  "Return non-nil when FILE, as it is now, has been trusted."
  (let ((trusted (lazyemacs-sesh--read-file lazyemacs-sesh-trust-file)))
    (and (listp trusted)
         (member (cons (expand-file-name file) (lazyemacs-sesh--file-hash file)) trusted)
         t)))

(defun lazyemacs-sesh-revoke-trust ()
  "Inspect trusted projects and revoke approval for one file."
  (interactive)
  (let* ((trusted (lazyemacs-sesh--read-file lazyemacs-sesh-trust-file))
         (file (if trusted (completing-read "Revoke project trust: " trusted nil t)
                 (user-error "No project files are trusted"))))
    (lazyemacs-sesh--write-file lazyemacs-sesh-trust-file
                                (assoc-delete-all file trusted))
    (message "Revoked approval for %s" file)))

(defun lazyemacs-sesh--trust (file config root)
  "Show CONFIG commands in ROOT and approve only this version of FILE."
  (let* ((key (cons (expand-file-name file) (lazyemacs-sesh--file-hash file)))
         (trusted (lazyemacs-sesh--read-file lazyemacs-sesh-trust-file)))
    (unless (equal config (plist-put (lazyemacs-sesh--local-config root) :root root))
      (user-error "Project configuration changed. Reopen the project"))
    (or (member key trusted)
        (save-window-excursion
          (with-help-window "*Project commands*"
            (princ (format "Working directory  %s\nSource  %s\n\n" root file))
            (dolist (layout (plist-get config :layouts))
              (dolist (field '(:terminal :command))
                (when-let* ((value (plist-get (cdr layout) field)))
                  (princ (format "%s  %s  %S\n" (car layout) field value)))))
            (when-let* ((startup (plist-get config :startup)))
              (princ (format "Startup  %S\n" startup))))
          (when (y-or-n-p (format "Allow these commands in %s? " root))
            (unless (equal (cdr key) (lazyemacs-sesh--file-hash file))
              (user-error "Project configuration changed during approval"))
            (lazyemacs-sesh--write-file
             lazyemacs-sesh-trust-file (cons key (assoc-delete-all (car key) trusted)))
            t)))))

(defun lazyemacs-sesh--build-layout (session layout-name layout root allowed)
  "Fill the selected tab of SESSION with LAYOUT named LAYOUT-NAME in ROOT.
Commands run only when ALLOWED; otherwise terminals become placeholders."
  (let* ((default-directory root)
         (file (plist-get layout :file))
         (directory (plist-get layout :dired))
         (terminal (plist-get layout :terminal))
         (command (plist-get layout :command))
         (shown nil))
    (lazyemacs-sesh--reset-windows)
    (when (and file (file-readable-p (expand-file-name file root)))
      (find-file (expand-file-name file root))
      (setq shown t))
    (when (and directory (file-directory-p (expand-file-name directory root)))
      (when shown (select-window (split-window-right)))
      (dired (expand-file-name directory root))
      (setq shown t))
    (when terminal
      (when shown (select-window (split-window-below)))
      (let ((name (format "*%s:%s*" session layout-name)))
        (if (not allowed)
            (switch-to-buffer (my/session-restore-terminal nil name root))
          (let ((buffer (my/terminal-create name '(display-buffer-same-window))))
            (when (and (stringp terminal) (not (string-empty-p terminal)))
              (my/terminal-send buffer terminal)))))
      (setq shown t))
    (when (and command allowed)
      (if (commandp command) (call-interactively command) (funcall command)))
    (unless shown
      (when (or file directory)
        (message "Session %s: skipped missing %s" session (or file directory)))
      (dired root))))

(defun lazyemacs-sesh--build (name plist trust)
  "Build session NAME from configuration PLIST.
TRUST is t for configuration from the user's own files, or the data file
whose commands need a one-time confirmation."
  (let* ((root (lazyemacs-sesh--dir (or (plist-get plist :root) default-directory)))
         (layouts (or (plist-get plist :layouts) '(("main" :dired "."))))
         (allowed (or (eq trust t)
                      (not (lazyemacs-sesh--runs-commands-p plist))
                      (lazyemacs-sesh--trust trust plist root))))
    (unless (file-directory-p root)
      (user-error "Session %s: directory %s does not exist" name root))
    (unless allowed
      (message "Session %s: commands from %s were not run" name (abbreviate-file-name trust)))
    (lazyemacs-sesh--lock name)
    (dolist (layout layouts)
      (let ((layout-name (format "%s" (car layout))))
        (lazyemacs-sesh--new-tab name root)
        (tab-bar-rename-tab layout-name)
        (lazyemacs-sesh--build-layout name layout-name (cdr layout) root allowed)
        (lazyemacs-sesh--track-windows (selected-frame))))
    (project-tab-sessions-select-tab 1)
    (when-let* ((startup (plist-get plist :startup))
                ((and allowed (functionp startup))))
      (let ((default-directory root)) (funcall startup)))
    name))

(defun lazyemacs-sesh-rebuild (name)
  "Rebuild session NAME from its configuration, replacing its live layouts."
  (interactive (list (lazyemacs-sesh--read "Rebuild session: ")))
  (let* ((root (or (lazyemacs-sesh--live-root name)
                   (plist-get (lazyemacs-sesh--saved-data name) :root)))
         (configured (cdr (assoc name lazyemacs-sesh-sessions)))
         (local (and (not configured) root (lazyemacs-sesh--local-config root))))
    (unless (or configured local)
      (user-error "Session %s has no configuration to rebuild from" name))
    (when (lazyemacs-sesh--live-p name)
      ;; Build under the real name, then drop the old layouts.
      (dolist (entry (project-tab-sessions--tabs name))
        (setf (alist-get 'group (cdr (cdr entry))) " lazyemacs-sesh-old")))
    (if configured
        (lazyemacs-sesh--build name configured t)
      (lazyemacs-sesh--build name (plist-put local :root root) (lazyemacs-sesh--local-file root)))
    (when (project-tab-sessions--tabs " lazyemacs-sesh-old")
      (tab-bar-close-group-tabs " lazyemacs-sesh-old"))
    (project-tab-sessions-switch name)))

;;; Actions in the session root

(defun lazyemacs-sesh--connect-root (target)
  "Connect to TARGET and return its root directory."
  (lazyemacs-sesh-connect-to target)
  (or (lazyemacs-sesh--live-root (lazyemacs-sesh--current))
      (user-error "Session %s has no project directory" target)))

(provide 'init-sesh-config)
;;; init-sesh-config.el ends here
