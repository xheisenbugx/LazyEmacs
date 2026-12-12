;;; init-agent-views.el --- Agent counts, sidebar and dashboard -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep agent counts, sidebar and dashboard separate from session persistence.

;;; Code:

(require 'seq)
(require 'subr-x)

;;; Mode line and tab bar

(defvar lazyemacs-agent--snapshot nil
  "Agents at the last refresh, as (BUFFER STATE SESSION), most urgent first.")

(defvar lazyemacs-agent--mode-line-text nil
  "The mode line's agent counts, or nil when nothing counts.")

(defvar lazyemacs-agent--refresh-timer nil)

(defun lazyemacs-agent--schedule-refresh (&rest _)
  "Refresh the agent indicators soon, once for a burst of changes."
  (unless lazyemacs-agent--refresh-timer
    (setq lazyemacs-agent--refresh-timer
          (run-with-timer 0.05 nil #'lazyemacs-agent--refresh))))

(defun lazyemacs-agent--counts (entries states)
  "Return \"◆1 ●2\" counting ENTRIES in each of STATES, or nil."
  (let ((parts (delq nil (mapcar (lambda (state)
                                   (let ((count (seq-count (lambda (entry) (eq (nth 1 entry) state))
                                                           entries)))
                                     (and (> count 0)
                                          (propertize (format "%s%d" (lazyemacs-agent--glyph state) count)
                                                      'face (intern (format "lazyemacs-agent-%s" state))))))
                                 states))))
    (and parts (string-join parts " "))))

(defvar-keymap lazyemacs-agent--mode-line-map
  :doc "Clicks on the agent counts."
  "<mode-line> <mouse-1>" #'lazyemacs-agent-select)

(defun lazyemacs-agent--refresh ()
  "Recompute the agent snapshot and the views showing it."
  (when (timerp lazyemacs-agent--refresh-timer)
    (cancel-timer lazyemacs-agent--refresh-timer))
  (setq lazyemacs-agent--refresh-timer nil)
  (setq lazyemacs-agent--snapshot
        (mapcar (lambda (buffer)
                  (list buffer (lazyemacs-agent-state buffer) (lazyemacs-agent--session buffer)))
                (lazyemacs-agent--sorted (lazyemacs-agent-buffers))))
  (setq lazyemacs-agent--mode-line-text
        (when-let* ((text (lazyemacs-agent--counts lazyemacs-agent--snapshot
                                                   '(blocked error done working unavailable))))
          (propertize (concat " " text " ")
                      'mouse-face 'mode-line-highlight
                      'local-map lazyemacs-agent--mode-line-map
                      'help-echo (mapconcat (pcase-lambda (`(,buffer ,state ,session))
                                              (format "%s %s — %s (%s)"
                                                      (lazyemacs-agent--glyph state)
                                                      (lazyemacs-agent--title buffer)
                                                      (lazyemacs-agent--describe buffer state)
                                                      (or session "no session")))
                                            lazyemacs-agent--snapshot "\n"))))
  (force-mode-line-update t)
  (lazyemacs-agents--sidebar-refresh))

(defun lazyemacs-agent-mode-line-string ()
  "Return the agent counts for the mode line."
  (and lazyemacs-agent-mode-line lazyemacs-agent--mode-line-text))

(defvar lazyemacs-agent-mode-line-construct '(:eval (lazyemacs-agent-mode-line-string))
  "Mode line construct counting agents by state.")
(put 'lazyemacs-agent-mode-line-construct 'risky-local-variable t)

(defun lazyemacs-agent-tab-bar-item ()
  "Tab bar items for other sessions with agents that need you."
  (let ((current (lazyemacs-sesh--current))
        sessions)
    (pcase-dolist (`(,buffer ,state ,session) lazyemacs-agent--snapshot)
      (when (and session (not (equal session current))
                 (memq state lazyemacs-agent--attention)
                 (not (assoc session sessions)))
        (push (list session buffer state) sessions)))
    (mapcar (pcase-lambda (`(,session ,buffer ,state))
              `(,(intern (format "lazyemacs-agent-session-%s" session))
                menu-item
                ,(concat " " (propertize session 'face 'shadow) (lazyemacs-agent--glyph state) " ")
                ,(lambda () (interactive) (lazyemacs-agent-show buffer))
                :help ,(format "%s: %s %s" session (lazyemacs-agent--title buffer)
                               (lazyemacs-agent--describe buffer state))))
            (nreverse sessions))))

(defvar lazyemacs-agent--tab-name-format nil
  "The tab name format function that agents' tab names extend.")

(defun lazyemacs-agent-tab-name-format (tab index)
  "Format TAB at INDEX, followed by the state of the agent it holds."
  (let ((name (funcall (or lazyemacs-agent--tab-name-format #'tab-bar-tab-name-format-default)
                       tab index))
        (buffer (alist-get 'lazyemacs-agent (cdr tab))))
    (if (and (bufferp buffer) (buffer-live-p buffer))
        (concat name (lazyemacs-agent--glyph (lazyemacs-agent-state buffer)) " ")
      name)))

;;; Sidebar

(defvar lazyemacs-agents-buffer-name "*Agents*"
  "Name of the agents sidebar buffer.")

(defvar lazyemacs-agents--sidebar-timer nil
  "Timer that keeps the sidebar's ages current while it is shown.")

(defun lazyemacs-agents--at-point ()
  "Return the agent on the sidebar line at point."
  (or (get-text-property (point) 'lazyemacs-agent)
      (user-error "No agent on this line")))

(defun lazyemacs-agents-show-at-point ()
  "Show the agent on this line, keeping the sidebar."
  (interactive)
  (let ((buffer (lazyemacs-agents--at-point)))
    (select-window (or (window-main-window) (selected-window)))
    (lazyemacs-agent-show buffer)))

(defmacro lazyemacs-agents--at-point-command (command)
  "Return a command running COMMAND on the sidebar line's agent."
  `(lambda () ,(format "Run `%s' on the agent at point." command)
     (interactive)
     (,command (lazyemacs-agents--at-point))))

(defconst lazyemacs-agents-keys
  '(("RET" . "show") ("n" . "new task") ("r" . "review") ("c" . "pull request")
    ("s" . "stop") ("R" . "resume") ("x" . "close") ("g" . "refresh")
    ("j" . "down") ("k" . "up") ("q" . "hide"))
  "The sidebar's keys and what they do, as `lazyemacs-agents-help' lists them.")

(defun lazyemacs-agents-refresh ()
  "Redraw the sidebar and the agent indicators now."
  (interactive)
  (lazyemacs-agent--refresh))

(defun lazyemacs-agents-help ()
  "List the sidebar's keys in the echo area."
  (interactive)
  (message "%s" (mapconcat (pcase-lambda (`(,key . ,label))
                             (concat (propertize key 'face 'help-key-binding) " " label))
                           lazyemacs-agents-keys "  ")))

(defvar-keymap lazyemacs-agents-mode-map
  :doc "Keys of the agents sidebar."
  :parent special-mode-map
  "?" #'lazyemacs-agents-help
  "RET" #'lazyemacs-agents-show-at-point
  "j" #'next-line
  "k" #'previous-line
  "n" #'lazyemacs-agent-new
  "g" #'lazyemacs-agents-refresh
  "r" (lazyemacs-agents--at-point-command lazyemacs-agent-review)
  "c" (lazyemacs-agents--at-point-command lazyemacs-agent-pull-request)
  "s" (lazyemacs-agents--at-point-command lazyemacs-agent-stop)
  "R" (lazyemacs-agents--at-point-command lazyemacs-agent-resume)
  "x" (lazyemacs-agents--at-point-command lazyemacs-agent-close))

(define-derived-mode lazyemacs-agents-mode special-mode "Agents"
  "The agents of every session, most urgent first.
\\{lazyemacs-agents-mode-map}"
  (setq-local truncate-lines t
              cursor-type nil
              display-line-numbers nil))

(defun lazyemacs-agents--render ()
  "Draw the sidebar in the current buffer."
  (let* ((inhibit-read-only t)
         (line (line-number-at-pos))
         (window (get-buffer-window (current-buffer)))
         (width (if window (window-width window) lazyemacs-agent-sidebar-width))
         (groups nil))
    (pcase-dolist (`(,buffer ,state ,session) lazyemacs-agent--snapshot)
      (let ((group (or session "No session")))
        (if-let* ((entry (assoc group groups)))
            (setcdr entry (append (cdr entry) (list (cons buffer state))))
          (setq groups (append groups (list (list group (cons buffer state))))))))
    (erase-buffer)
    (insert (propertize " Agents" 'face 'bold)
            (propertize "  n new · RET show · ? keys" 'face 'shadow) "\n")
    (unless groups
      (insert "\n " (propertize "No agents.  n starts one." 'face 'shadow) "\n"))
    (pcase-dolist (`(,group . ,entries) groups)
      (insert "\n " (propertize group 'face (if (equal group (lazyemacs-sesh--current))
                                              'font-lock-keyword-face 'font-lock-function-name-face))
              "\n")
      (pcase-dolist (`(,buffer . ,state) entries)
        (let* ((age (lazyemacs-agent--age buffer))
               (title (truncate-string-to-width (lazyemacs-agent--title buffer)
                                                (max 8 (- width (length age) 7)) nil nil "…")))
          (insert (propertize
                   (concat "  " (lazyemacs-agent--glyph state) " " title
                           (make-string (max 1 (- width (string-width title) (length age) 6)) ?\s)
                           (propertize age 'face 'shadow) "\n")
                   'lazyemacs-agent buffer
                   'help-echo (format "%s — %s%s" (plist-get (lazyemacs-agent--data buffer) :agent)
                                      (lazyemacs-agent--describe buffer state)
                                      (if-let* ((message (lazyemacs-agent--message buffer)))
                                          (concat ": " message) "")))))))
    (goto-char (point-min))
    (forward-line (1- line))))

(defun lazyemacs-agents--sidebar-refresh ()
  "Redraw the sidebar when it is shown; stop its timer when it is not."
  (if-let* ((buffer (get-buffer lazyemacs-agents-buffer-name))
            ((get-buffer-window buffer t)))
      (with-current-buffer buffer (lazyemacs-agents--render))
    (when (timerp lazyemacs-agents--sidebar-timer)
      (cancel-timer lazyemacs-agents--sidebar-timer)
      (setq lazyemacs-agents--sidebar-timer nil))))

(defun lazyemacs-agents-sidebar ()
  "Show or hide the sidebar listing every session's agents."
  (interactive)
  (let ((buffer (get-buffer-create lazyemacs-agents-buffer-name)))
    (if-let* ((window (get-buffer-window buffer)))
        (delete-window window)
      (with-current-buffer buffer
        (unless (derived-mode-p 'lazyemacs-agents-mode) (lazyemacs-agents-mode)))
      (display-buffer-in-side-window
       buffer `((side . right) (slot . 1) (window-width . ,lazyemacs-agent-sidebar-width)
                (preserve-size . (t . nil))
                (window-parameters (no-delete-other-windows . t))))
      (lazyemacs-agent--refresh)
      (unless (timerp lazyemacs-agents--sidebar-timer)
        (setq lazyemacs-agents--sidebar-timer
              (run-with-timer 30 30 #'lazyemacs-agents--sidebar-refresh))))))

;;; Dashboard and doctor

(defun lazyemacs-agent-dashboard-insert (indent width)
  "Insert up to five agents into the dashboard at INDENT, WIDTH wide."
  (when-let* ((entries (seq-take (or lazyemacs-agent--snapshot
                                     (progn (lazyemacs-agent--refresh) lazyemacs-agent--snapshot))
                                 5)))
    (insert "\n" (make-string indent ?\s)
            (propertize "Agents" 'face 'lazyemacs-dashboard-heading) "\n")
    (pcase-dolist (`(,buffer ,state ,session) entries)
      (let* ((glyph (lazyemacs-agent--glyph state))
             (where (string-join (delq nil (list (lazyemacs-agent--describe buffer state)
                                                 session)) "  "))
             (room (- width (string-width where) (string-width glyph) 1))
             (label (truncate-string-to-width (lazyemacs-agent--title buffer)
                                              (max 8 (1- room)) nil nil "…")))
        (insert (make-string indent ?\s) glyph " ")
        (insert-text-button label 'action (lambda (_) (lazyemacs-agent-show buffer))
                            'target buffer 'follow-link t)
        (insert (make-string (max 1 (- room (string-width label))) ?\s)
                (propertize where 'face 'shadow) "\n")))))

(defun lazyemacs-agent-doctor-section ()
  "Print which agents are installed."
  (princ "\nCoding agents (optional; SPC a)\n")
  (princ (format "Module support  %s\nGhostel  %s\nAgent status  %s\n"
                 (if (my/ghostel-available-p) "yes" "no")
                 (cond ((featurep 'ghostel-module) "native module loaded")
                       ((locate-library "ghostel") "installed, module not loaded")
                       (t "missing"))
                 (cond ((fboundp 'ghostel-status-buffer-state) "ready")
                       ((and (not (featurep 'ghostel)) (locate-library "ghostel-status"))
                        "installed, load a terminal to verify")
                       (t "unavailable. Update Ghostel and restart"))))
  (pcase-dolist (`(,name . ,definition) lazyemacs-agents)
    (let ((program (plist-get definition :program)))
      (princ (format "%-26s %s %s\n" name program (if (executable-find program) "ok" "not installed"))))))

(provide 'init-agent-views)
;;; init-agent-views.el ends here
