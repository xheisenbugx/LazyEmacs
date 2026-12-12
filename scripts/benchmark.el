;;; benchmark.el --- Repeatable workflow timing probes -*- lexical-binding: t; -*-

;;; Commentary:
;; Loaded by the isolated integration runner with --benchmark.  Synthetic
;; data stays inside its temporary state directory.  No performance gates.

;;; Code:

(defmacro lazyemacs-measure (name &rest body)
  "Report NAME, elapsed milliseconds and GC time for BODY."
  (declare (indent 1))
  `(let ((started (current-time)) (gc-start gc-elapsed))
     (prog1 (progn ,@body)
       (message "Workflow   %-28s %8.2f ms  (GC %.2f ms)" ,name
                (* 1000 (float-time (time-since started))) (* 1000 (- gc-elapsed gc-start))))))

(let* ((root (expand-file-name "sample/" user-emacs-directory))
       (file (expand-file-name "sample.el" root))
       (lazyemacs-sesh-open-root-function #'ignore)
       (lazyemacs-dashboard nil)
       (recentf-list nil))
  (make-directory root t)
  (with-temp-file file (dotimes (_ 10000) (insert "(message \"example\")\n")))
  (dotimes (i 500)
    (let ((path (expand-file-name (format "%d.txt" i) root)))
      (with-temp-file path (insert "sample\n"))
      (push path recentf-list)))
  (dotimes (i 100)
    (let ((name (format "Project %d" i)))
      (lazyemacs-sesh--write-file (lazyemacs-sesh--file name)
                                  (list :name name :last-used i :tabs '((:name "Code"))))))
  (message "Workflow   module loading %.2f ms" (apply #'+ (mapcar #'cadr lazyemacs-profile-times)))
  (lazyemacs-measure "dashboard, empty cache" (lazyemacs-dashboard))
  (lazyemacs-measure "dashboard, primed cache" (lazyemacs-dashboard))
  (lazyemacs-measure "picker local sources" (lazyemacs-sesh--sources t))
  (lazyemacs-sesh-connect-to root)
  (lazyemacs-measure "first Lisp file" (find-file file))
  (lazyemacs-measure "symbol completion" (all-completions "lazyemacs-" obarray #'fboundp))
  (when (executable-find "rg")
    (lazyemacs-measure "ripgrep 10000 hits"
      (with-temp-buffer
        (unless (eq 0 (call-process "rg" nil t nil "example" file))
          (error "Benchmark search failed")))))
  (my/session-new-layout "tests")
  (find-file (car recentf-list))
  (lazyemacs-sesh-detach "sample")
  (lazyemacs-measure "reopen two layouts" (lazyemacs-sesh-connect-to "sample"))
  (lazyemacs-measure "100 session previews"
    (dotimes (_ 100) (lazyemacs-sesh--preview-text "sample")))
  (when-let* ((rss (ignore-errors (alist-get 'rss (process-attributes (emacs-pid))))))
    (message "Workflow   resident memory after probes %.1f MiB" (/ rss 1024.0))))
(kill-emacs 0)
;;; benchmark.el ends here
