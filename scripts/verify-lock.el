;;; verify-lock.el --- Offline lock comparison -*- lexical-binding: t; -*-

;;; Commentary:
;; Run with -Q --batch.  --report shows drift on a latest-package install.

;;; Code:

(require 'package)
(let* ((root (file-name-directory (directory-file-name (file-name-directory load-file-name))))
       (user-emacs-directory root)
       (package-user-dir (expand-file-name "elpa" root))
       (report (member "--report" command-line-args-left)))
  (setq command-line-args-left (delete "--report" command-line-args-left))
  (add-to-list 'load-path (expand-file-name "lisp" root))
  (package-load-all-descriptors)
  (require 'init-lock)
  (lazyemacs-lock-verify report))

;;; verify-lock.el ends here
