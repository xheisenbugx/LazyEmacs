;;; init-discovery.el --- Explore the running distribution -*- lexical-binding: t; -*-

;;; Commentary:
;; Use the actual leader map, session summaries and Customize declarations.
;; The tour and overview work without a graphical display or icon fonts.

;;; Code:

(require 'button)
(require 'seq)

(defun lazyemacs--prerequisite (command)
  "Give a short prerequisite for COMMAND when relevant."
  (let ((name (symbol-name command)))
    (cond ((not (commandp command)) "unavailable · SPC h D")
          ((eq command 'consult-ripgrep) (if (executable-find "rg") "rg" "grep fallback"))
          ((string-prefix-p "lazyemacs-agent-" name) "Ghostel + agent CLI")
          ((string-prefix-p "dape" name) "debug adapter")
          ((string-prefix-p "lsp-" name) "language server")
          ((string-prefix-p "magit" name) "Git")
          ((string-prefix-p "project-" name) "project")
          (t ""))))

(defun lazyemacs--commands (map prefix &optional parents)
  "List labelled commands below PREFIX in MAP, skipping cycles via PARENTS."
  (unless (memq map parents)
    (let (choices)
      (map-keymap
       (lambda (event entry)
         (when (and (consp entry) (stringp (car entry)) (not (eq event 'tab)))
           (let ((key (concat prefix " " (key-description (vector event))))
                 (command (cdr entry)))
             (cond ((keymapp command)
                    (setq choices (nconc (lazyemacs--commands command key (cons map parents))
                                         choices)))
                   ((symbolp command)
                    (push (cons (format "%-14s %-30s %s  %s" key (car entry) command
                                        (lazyemacs--prerequisite command))
                                command)
                          choices))))))
       map)
      choices)))

(defun lazyemacs-commands ()
  "Search the current leader bindings and run the selected command here."
  (interactive)
  (let* ((items (lazyemacs--commands my/leader-map "SPC"))
         (command (cdr (assoc (completing-read "Action: " items nil t) items))))
    (unless (commandp command) (user-error "Command unavailable. Check SPC h D"))
    (setq this-command command)
    (call-interactively command)))

(defun lazyemacs-inspect (customize)
  "Inspect a distribution setting, or edit it with prefix CUSTOMIZE."
  (interactive "P")
  (let* ((names (apropos-internal "\\`\\(?:lazyemacs-\\|my/\\)" #'custom-variable-p))
         (option (intern (completing-read "Setting: " names nil t))))
    (if customize (customize-option option) (describe-variable option))))

(defun lazyemacs-profile (record)
  "Show elapsed module times.  With prefix RECORD start or finish profiling."
  (interactive "P")
  (if record
      (my/profiler-toggle)
    (with-help-window "*LazyEmacs Profile*"
      (princ (format "Startup modules including dependencies · %d collections so far\n"
                     gcs-done))
      (princ "Use C-u M-x lazyemacs-profile twice to sample CPU and allocations.\n\n")
      (princ "Module                         ms    Libraries  GCs\n")
      (pcase-dolist (`(,name ,ms ,libraries ,gcs)
                     (seq-sort-by #'cadr #'> lazyemacs-profile-times))
        (princ (format "%-25s %8.2f %9d %4d\n" name ms libraries gcs))))))

(define-derived-mode lazyemacs-guide-mode special-mode "LazyEmacs"
  "Navigate actions with TAB and RET."
  (use-local-map (make-composed-keymap button-buffer-map lazyemacs-guide-mode-map)))

(with-eval-after-load 'evil
  (evil-set-initial-state 'lazyemacs-guide-mode 'emacs))

(defun lazyemacs--page (title render)
  "Show a keyboard-accessible page named TITLE drawn by RENDER."
  (let ((buffer (get-buffer-create (format "*LazyEmacs %s*" title)))
        (directory default-directory))
    (with-current-buffer buffer
      (lazyemacs-guide-mode)
      (setq-local default-directory directory)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (propertize title 'face 'bold) "    TAB move   RET open   q back\n\n")
        (funcall render)
        (goto-char (point-min))
        (when-let* ((button (next-button (point)))) (goto-char (button-start button)))))
    (pop-to-buffer-same-window buffer)))

(defun lazyemacs-tour ()
  "Guide a first project edit without opening any files automatically."
  (interactive)
  (lazyemacs--page
   "Guided tour"
   (lambda ()
     (insert "Return here with SPC h ? or M-x lazyemacs-tour.\n\n")
     (pcase-dolist
         (`(,label ,command ,hint)
          '(("1   SPC p p   Open a project" lazyemacs-sesh-connect
             "Choose a session or type a directory. SPC SPC finds a file.")
            ("2   SPC /     Search" consult-ripgrep
             "Type a search and press RET to visit a match.")
            ("3   SPC s r   Edit search results" my/search-replace
             "RET exports. Edits change source buffers immediately.\n    Finish with \\ c and review buffers before saving.")
            ("4   SPC q S   Save workspaces" lazyemacs-sesh-save-all
             "Save edited files separately. Return to a workspace with SPC p p.")
            ("5   SPC h a   Find another action" lazyemacs-commands
             "Search by key, description or command. SPC h D checks missing tools.")))
       (insert-text-button label 'action (lambda (_) (call-interactively command))
                           'follow-link t)
       (insert "\n    " hint "\n\n")))))

(defun lazyemacs-workspaces ()
  "Browse running and saved workspaces with read-only previews."
  (interactive)
  (lazyemacs--page
   "Workspaces"
   (lambda ()
     (insert-text-button "Open project or session" 'action (lambda (_) (lazyemacs-sesh-connect)))
     (insert "\n")
     (dolist (row (lazyemacs-sesh-rows))
       (let ((name (plist-get row :name)))
         (insert "\n")
         (insert-text-button name 'action (lambda (_) (lazyemacs-sesh-connect-to name)))
         (insert "   " (lazyemacs-sesh-row-label row) "   ")
         (insert-text-button
          "Preview" 'action
          (lambda (_)
            (let ((text (lazyemacs-sesh--preview-text name)))
              (lazyemacs--page "Layouts" (lambda () (insert (or text "No saved layouts")))))))
         (let ((root (plist-get row :root)))
           (insert "\n    " (or root "No project"))
           (when-let* ((result (and root (alist-get root my/project-test-results nil nil #'equal))))
             (insert (format "   Tests %s" (car result))))
           (insert "\n"))))
     (when (fboundp 'lazyemacs-agent-dashboard-insert)
       (lazyemacs-agent-dashboard-insert 0 60)))))

(provide 'init-discovery)
;;; init-discovery.el ends here
