;;; init-doctor.el --- Extra sections for the LazyEmacs doctor -*- lexical-binding: t; -*-

;;; Commentary:
;; `lazyemacs-doctor' (SPC h D) lives in init-distribution.el so it works even
;; when a feature module fails.  The sections here need the feature modules:
;; formatter and language-server executables per
;; language, and stale session locks.  Like the rest of the doctor they only
;; look: no process is launched and nothing is installed.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'init-distribution)

(defvar apheleia-mode-alist)
(defvar apheleia-formatters)

(defvar lazyemacs-languages)
(declare-function lazyemacs-language-buffer-modes "init-languages")
(declare-function lazyemacs-current-language "init-languages")

(defun lazyemacs-doctor--formatters (modes)
  "Return Apheleia's formatter executables for the first of MODES it knows."
  (when (and (boundp 'apheleia-mode-alist) (boundp 'apheleia-formatters))
    (when-let* ((formatter (seq-some (lambda (mode) (alist-get mode apheleia-mode-alist)) modes)))
      (delete-dups
       (seq-keep (lambda (name)
                   ;; Commands are lists like ("prettier" ...) or ("apheleia-npx"
                   ;; "prettier" ...), whose wrapper ships with Apheleia.  Lisp
                   ;; formatters have no executable to check.
                   (let ((command (alist-get name apheleia-formatters)))
                     (when (consp command)
                       (seq-find (lambda (part)
                                   (and (stringp part) (not (string-prefix-p "apheleia-" part))))
                                 command))))
                 (ensure-list formatter))))))

(defun lazyemacs-doctor--executables (names)
  "Describe which of NAMES are installed, or say none are needed."
  (if (null names)
      "-"
    (mapconcat (lambda (name) (format "%s %s" name (if (executable-find name) "ok" "MISSING")))
               names ", ")))

(defun lazyemacs-doctor-language-section ()
  "Print formatter and language-server availability for each language."
  ;; Apheleia's tables are plain data; loading the library starts nothing.
  (require 'apheleia nil t)
  (princ "\nLanguage tooling (formatter | language server; one server suffices)\n")
  (dolist (entry (bound-and-true-p lazyemacs-languages))
    (princ (format "%-26s %s | %s\n" (car entry)
                   (lazyemacs-doctor--executables
                    (lazyemacs-doctor--formatters (lazyemacs-language-buffer-modes entry)))
                   (lazyemacs-doctor--executables (cadr entry))))))

(defun lazyemacs-doctor-current ()
  "Describe this buffer using the same rules as automatic startup and formatting."
  (cond ((file-remote-p default-directory) "Remote buffer. Automatic local tooling is paused.\n")
        ((fboundp 'lazyemacs-current-language)
         (let* ((entry (lazyemacs-current-language))
                (server (seq-some #'executable-find (cadr entry))))
           (concat
            (when entry
              (format "%s  %s\n" (car entry)
                      (cond ((bound-and-true-p lsp-managed-mode) "Server attached")
                            (server (concat "Found " server ". M-x my/lsp-start to attach."))
                            ((cadr entry)
                             (format "Install %s with SPC c m or your package manager."
                                     (string-join (cadr entry) " or ")))
                            (t "No automatic server configured"))))
            (when (fboundp 'lazyemacs-formatter-description)
              (format "Formatter  %s\n" (lazyemacs-formatter-description)))
            (unless (executable-find "rg")
              (if (executable-find "grep")
                  "Project search will use grep. Install ripgrep for faster searches.\n"
                "Project search needs ripgrep or grep.\n")))))))

(defun lazyemacs-doctor--read-lock (file)
  "Read the session lock plist in FILE, or nil for an unreadable lock.
Session locks record both a host and a PID; a PID alone is not an owner."
  (ignore-errors
    (with-temp-buffer
      (insert-file-contents file)
      (let ((data (read (current-buffer))))
        (and (plistp data) data)))))

(defun lazyemacs-doctor-session-locks-section ()
  "Print session lock files with their owning process, when sessions are on."
  (when-let* ((directory (bound-and-true-p lazyemacs-sesh-directory))
              ((file-directory-p directory)))
    (princ "\nSession locks\n")
    (dolist (guard (directory-files directory nil "\\.lock\\.claim\\'"))
      (princ (format "%s  busy. If persistent, check for interrupted writes.\n" guard)))
    (let ((locks (directory-files directory t "\\.lock\\'")))
      (unless locks (princ "No session is locked.\n"))
      (dolist (file locks)
        (let* ((data (lazyemacs-doctor--read-lock file))
               (pid (plist-get data :pid))
               (host (plist-get data :host)))
          (princ (format "%-30s pid %-8s host %s: %s\n" (file-name-nondirectory file)
                         (or pid "?")
                         (or host "?")
                         (cond ((or (not (integerp pid)) (not (stringp host))) "unknown owner")
                               ((not (equal host (system-name))) "other host (cannot check here)")
                               ((eql pid (emacs-pid)) "this Emacs")
                               (t (pcase (lazyemacs-emacs-process-status pid)
                                    ('running "running")
                                    ('stale "STALE (no owning Emacs process)")
                                    (_ "unknown (cannot check process here)")))))))))))

(add-hook 'lazyemacs-doctor-sections #'lazyemacs-doctor-language-section)
(add-hook 'lazyemacs-doctor-sections #'lazyemacs-doctor-session-locks-section 30)

(provide 'init-doctor)
;;; init-doctor.el ends here
