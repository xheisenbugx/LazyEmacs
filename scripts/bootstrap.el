;;; bootstrap.el --- Install LazyEmacs packages without opening a frame -*- lexical-binding: t; -*-

;;; Commentary:
;; Run from the checkout that Emacs will use as its init directory:
;;
;;   emacs --batch --load scripts/bootstrap.el              # packages only
;;   emacs --batch --load scripts/bootstrap.el --grammars   # plus tree-sitter grammars
;;
;;   emacs --batch --load scripts/bootstrap.el --locked     # strict version check
;;
;; This performs the downloads that the first interactive launch would do, so
;; that launch is fast and any network or compiler problem is reported in the
;; terminal.  It installs into this checkout's elpa/ and var/ directories and
;; never touches another Emacs configuration.

;;; Code:

(defun lazyemacs-bootstrap-locked ()
  "Attempt supported restores before loading packages, then check every version."
  (require 'init-lock)
  (let ((locked (or (lazyemacs-lock-read) (error "Missing or empty package lock"))))
    (when (lazyemacs-lock-diff locked (lazyemacs-lock-installed))
      (package-refresh-contents)
      (dolist (step (lazyemacs-lock-restore-plan locked (lazyemacs-lock-installed)))
        ;; An earlier step may already have pulled in this dependency.
        (let ((desc (cadr (assq (cadr step) package-alist))))
          (unless (and desc (lazyemacs-lock--same-p
                             (nth 2 step) (cdr (lazyemacs-lock-entry desc))))
            (message "%s" (lazyemacs-lock--apply step))))))
    (lazyemacs-lock-verify)))

(let* ((root (file-name-directory
              (directory-file-name (file-name-directory load-file-name))))
       (locked (member "--locked" command-line-args-left))
       (grammars (member "--grammars" command-line-args-left)))
  (when locked
    (setq command-line-args-left (delete "--locked" command-line-args-left))
    (add-hook 'lazyemacs-before-install-hook #'lazyemacs-bootstrap-locked))
  ;; Emacs would otherwise reject the flag as an unknown option.
  (setq command-line-args-left (delete "--grammars" command-line-args-left))
  (when (equal (getenv "LAZYEMACS_OFFLINE") "1")
    (error "Unset LAZYEMACS_OFFLINE to bootstrap; installation needs the network"))
  ;; package.el computed its directories from the default init directory
  ;; before this script ran; point every one of them at the checkout.
  (setq user-emacs-directory root
        package-user-dir (expand-file-name "elpa" root)
        package-gnupghome-dir (expand-file-name "elpa/gnupg" root))
  (message "Installing LazyEmacs packages into %selpa/ ..." root)
  (load (expand-file-name "early-init.el" root) nil t)
  (load (expand-file-name "init.el" root) nil t)
  (when locked (lazyemacs-lock-verify))
  ;; Dirvish compiles some extensions before their siblings are on the
  ;; load path.  Verify the installed extensions after activation.
  (require 'dirvish-side)
  (require 'dirvish-rsync)
  (when (fboundp 'package-quickstart-refresh)
    (package-quickstart-refresh))
  (when grammars
    (message "Compiling tree-sitter grammars ...")
    (lazyemacs-install-grammars))
  (message "LazyEmacs is ready: %d packages installed.  Start Emacs normally."
           (length package-alist)))

;;; bootstrap.el ends here
