;;; init-distribution.el --- LazyEmacs public configuration -*- lexical-binding: t; -*-

;;; Commentary:
;; Stable user-facing options, private configuration loading, and diagnostics.
;; Every `lazyemacs-*' option below is part of the public interface: set it in
;; user/early.el (loaded before any feature module) and restart Emacs.

;;; Code:

(require 'package)

(defgroup lazyemacs nil
  "An Evil-first Emacs distribution inspired by LazyVim."
  :group 'convenience
  :link '(url-link "https://github.com/xheisenbugx/LazyEmacs"))

(defcustom lazyemacs-user-directory
  (expand-file-name (or (getenv "LAZYEMACS_USER_DIR") "user/") user-emacs-directory)
  "Private configuration directory.  Set LAZYEMACS_USER_DIR before startup."
  :type 'directory :group 'lazyemacs)

(defcustom lazyemacs-private-tasks nil
  "Keep task commands and agent prompts out of new LazyEmacs state.
Set in early.el.  Existing histories and external programs are unaffected."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-icons t
  "Use icons for navigation and status.  Set nil for plain text."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-enable-mail nil
  "Load the optional mu4e integration.  Restart after changing this option."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-enable-recovery t
  "Keep backup and auto-save recovery files under var/."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-offline (equal (getenv "LAZYEMACS_OFFLINE") "1")
  "Prevent package downloads and metadata refreshes.
Set LAZYEMACS_OFFLINE=1 before startup to use installed packages only.
Missing dependencies produce an error naming the package.  This option
controls package management, not network access by language servers or tools."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-prefer-tree-sitter t
  "Use native language modes when their grammars are already installed.
No grammars are downloaded automatically.  Restart after changing this option."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-dark-theme 'catppuccin
  "Dark theme used at startup and by the theme toggle."
  :type 'symbol :group 'lazyemacs)

(defcustom lazyemacs-light-theme 'modus-operandi-tinted
  "Light theme used by the theme toggle."
  :type 'symbol :group 'lazyemacs)

(defcustom lazyemacs-fonts
  '("BlexMono Nerd Font Mono" "JetBrainsMono Nerd Font Mono" "Iosevka Nerd Font Mono"
    ;; Platform defaults: macOS, Linux, then Windows.
    "Menlo" "DejaVu Sans Mono" "Cascadia Mono" "Consolas")
  "Font families to try in order; retain the Emacs font if none is installed."
  :type '(repeat string) :group 'lazyemacs)

(defcustom lazyemacs-font-height 140
  "Default font height in tenths of a point."
  :type 'integer :group 'lazyemacs)

(defcustom lazyemacs-dashboard t
  "Show the LazyEmacs dashboard when Emacs starts without files to visit."
  :type 'boolean :group 'lazyemacs)

(defcustom lazyemacs-org-directory (expand-file-name "org/" (getenv "HOME"))
  "Directory for Org agenda and capture files."
  :type 'directory :group 'lazyemacs)

(defun lazyemacs-load-user-file (name)
  "Load private file NAME if it exists, preserving errors for diagnosis."
  (let ((file (expand-file-name name lazyemacs-user-directory)))
    (when (file-exists-p file)
      (load file nil 'nomessage))))

(defvar lazyemacs-failed-modules nil
  "Modules that failed to load at startup, as (FEATURE . ERROR) entries.")

(defun lazyemacs-emacs-process-status (pid)
  "Return `running', `stale', or `unknown' for a local Emacs PID.
An absent process on a supported system or a recycled non-Emacs PID is stale.
Failed probes and missing command metadata are unknown; preserve those locks.
All probes use a local directory, even when called from a remote buffer.
This uses Emacs process metadata without launching a program."
  (condition-case nil
      (let ((directory
             (catch 'local
               (dolist (candidate (list temporary-file-directory invocation-directory))
                 ;; Do not expand relative names against a TRAMP directory or
                 ;; ask a remote handler whether its directory exists.
                 (when (and (stringp candidate) (file-name-absolute-p candidate)
                            (not (string-prefix-p "~" candidate))
                            (not (find-file-name-handler candidate 'process-attributes))
                            (not (find-file-name-handler candidate 'file-directory-p)))
                   (let ((default-directory candidate))
                     (when (file-directory-p candidate) (throw 'local candidate))))))))
        (if (not directory) 'unknown
          (let* ((default-directory directory)
                 (attributes (process-attributes pid))
                 (command (alist-get 'comm attributes)))
            (cond
             ;; Nil also means the OS cannot provide process metadata.  Only
             ;; infer absence if this same local API can see our own process.
             ((null attributes)
              (if (and (/= pid (emacs-pid)) (process-attributes (emacs-pid)))
                  'stale 'unknown))
             ((or (not (stringp command)) (equal command "")) 'unknown)
             ((string-match-p "emacs" (downcase command)) 'running)
             (t 'stale)))))
    (error 'unknown)))

(defvar lazyemacs-strict-modules
  (or noninteractive (and (getenv "LAZYEMACS_STRICT") t))
  "Non-nil makes a module load error abort startup instead of being skipped.
Batch runs (tests, bootstrap, CI) are strict so failures stay loud; set the
LAZYEMACS_STRICT environment variable to get the same in a normal session.
Starting Emacs with --debug-init also stops at the error.")

(defvar lazyemacs-profile-times nil
  "Module, elapsed milliseconds, library count and collections during init.")

(defun lazyemacs-require-module (feature)
  "Load FEATURE while collecting inexpensive startup counters."
  (let ((start (current-time)) (gcs gcs-done) (files (length load-history)))
    (unwind-protect (lazyemacs--load-module feature)
      (push (list feature (* 1000 (float-time (time-since start)))
                  (- (length load-history) files) (- gcs-done gcs))
            lazyemacs-profile-times))))

(defun lazyemacs--load-module (feature)
  "Load module FEATURE; report a failure and continue unless strict.
Failures are recorded in `lazyemacs-failed-modules', shown as a warning and
listed by the dashboard and `lazyemacs-doctor'."
  (if lazyemacs-strict-modules
      (require feature)
    ;; `condition-case-unless-debug' still enters the debugger under
    ;; --debug-init, where the backtrace is the point.
    (condition-case-unless-debug err
        (require feature)
      (error
       (push (cons feature err) lazyemacs-failed-modules)
       (display-warning
        'lazyemacs
        (format "Module %s failed to load and was skipped: %s
Restart with --debug-init for a backtrace; SPC h D lists failed modules."
                feature (error-message-string err))
        :error)
       nil))))

(defvar lazyemacs-doctor-sections nil
  "Functions that print additional sections of `lazyemacs-doctor'.
Each is called with `standard-output' directed at the report and must not
launch processes or install anything.  Add them with `add-hook'.")

(defun lazyemacs-doctor--fold (heading)
  "Make the report section starting at HEADING expandable with RET."
  (with-current-buffer "*LazyEmacs Doctor*"
    (save-excursion
      (goto-char (point-min))
      (when (search-forward heading nil t)
        (let* ((inhibit-read-only t)
               (start (line-beginning-position))
               (end (line-end-position))
               (body (make-overlay end (or (and (search-forward "\n\n" nil t)
                                                 (match-beginning 0)) (point-max)))))
          (overlay-put body 'evaporate t)
          (overlay-put body 'invisible t)
          (make-text-button
           start end 'follow-link t 'help-echo "RET shows or hides this section"
           'action (lambda (_) (overlay-put body 'invisible (not (overlay-get body 'invisible))))))))))

(defun lazyemacs-doctor ()
  "Display a read-only environment report; never install or run external tools."
  (interactive)
  (let ((current (when (fboundp 'lazyemacs-doctor-current)
                   (condition-case err (lazyemacs-doctor-current)
                     (error (format "Tooling check failed: %s\n" (error-message-string err))))))
        (mode major-mode)
        (managed (bound-and-true-p lsp-managed-mode))
        ;; Probe local tools even when the command was invoked in TRAMP.
        (default-directory (expand-file-name "~/")))
    (with-help-window "*LazyEmacs Doctor*"
      (princ (format "LazyEmacs environment\n\n%s\nEmacs: %s\nSystem: %s\nSource: %s\nState: %s\nPrivate: %s\n"
                     (or current "") emacs-version system-type
                     (if (boundp 'lazyemacs-root-directory) lazyemacs-root-directory "not loaded")
                     user-emacs-directory lazyemacs-user-directory))
      (princ (format "Package network: %s\nCurrent mode: %s\nLSP attached here: %s\n"
                     (if lazyemacs-offline "offline" "allowed for installation/updates")
                     mode (if managed "yes" "no")))
      (princ (format "Failed modules: %s\n"
                     (if lazyemacs-failed-modules
                         (mapconcat (lambda (entry)
                                      (format "%s (%s)" (car entry)
                                              (error-message-string (cdr entry))))
                                    (reverse lazyemacs-failed-modules) "; ")
                       "none")))
      (princ "\nPress RET on an underlined heading to show details.\n")
      (princ "\nTools (one installed alternative suffices)\n")
      (dolist (group '(("File search" "fd" "fdfind" "find")
                       ("Text search" "rg" "grep")
                       ("Spell checking" "aspell" "hunspell")))
        (princ (format "%-18s %-24s %s\n" (car group) (string-join (cdr group) " / ")
                       (or (seq-some #'executable-find (cdr group)) "MISSING"))))
      (dolist (entry (append
                      '(("git" . "projects and Git")
                        ("cc" . "grammar compilation") ("cmake" . "native module builds")
                        ("shellcheck" . "shell diagnostics without the Bash LSP")
                        ("emacs-lsp-booster" . "optional buffered JSON transport")
                        ("debugpy-adapter" . "Python debugging (pip install debugpy)")
                        ("dlv" . "Go debugging"))
                      (when lazyemacs-enable-mail
                        '(("mu" . "mail index") ("mbsync" . "mail sync")
                          ("msmtp" . "mail delivery")))))
        (princ (format "%-30s %-25s %s\n" (car entry)
                       (or (executable-find (car entry)) "MISSING") (cdr entry))))
      (princ (format "\nDynamic modules: %s\nTree-sitter: %s\nMail enabled: %s\nRecovery enabled: %s\n"
                     (and (boundp 'module-file-suffix) module-file-suffix)
                     (and (fboundp 'treesit-available-p) (treesit-available-p))
                     lazyemacs-enable-mail lazyemacs-enable-recovery))
      (when (fboundp 'treesit-language-available-p)
        (princ "\nGrammar availability (no automatic downloads)\n")
        (dolist (language (if (boundp 'lazyemacs-grammars) lazyemacs-grammars
                            '(typescript tsx javascript python go rust json css yaml bash)))
          (princ (format "%-16s %s\n" language
                         (if (treesit-language-available-p language) "ready" "missing or incompatible"))))
        (princ "Install missing grammars with SPC h T (M-x lazyemacs-install-grammars), then reopen the file.\n"))
      (run-hooks 'lazyemacs-doctor-sections)
      (when (boundp 'package-alist)
        (princ "\nInstalled packages (versions; VC packages may report 0)\n")
        (dolist (entry (sort (copy-sequence package-alist)
                            (lambda (a b) (string< (symbol-name (car a)) (symbol-name (car b))))))
          (princ (format "%-30s %s\n" (car entry)
                         (package-version-join (package-desc-version (cadr entry))))))))
    (dolist (section '("Tools (one installed" "Grammar availability"
                       "Language tooling" "Installed packages (versions"))
      (lazyemacs-doctor--fold section))))

(make-directory lazyemacs-user-directory t)
(provide 'init-distribution)
;;; init-distribution.el ends here
