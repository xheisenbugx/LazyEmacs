;;; init-dashboard.el --- Startup dashboard -*- lexical-binding: t; -*-

;;; Commentary:
;; The Emacs counterpart of LazyVim's start screen.  It appears when Emacs
;; starts without files to visit (and in new emacsclient frames), offers the
;; same one-key actions as LazyVim, and lists recent files and projects.
;; Disable it with (setq lazyemacs-dashboard nil) in user/early.el.
;;
;; The dashboard uses Emacs state so its single-letter actions are not
;; shadowed by Evil motions; SPC still opens the leader menu.

;;; Code:

(require 'seq)
(require 'text-property-search)
(require 'recentf)

(defconst lazyemacs-dashboard-logo
  '(
    "██╗      █████╗ ███████╗██╗   ██╗███████╗███╗   ███╗ █████╗  ██████╗███████╗"
    "██║     ██╔══██╗╚══███╔╝╚██╗ ██╔╝██╔════╝████╗ ████║██╔══██╗██╔════╝██╔════╝"
    "██║     ███████║  ███╔╝  ╚████╔╝ █████╗  ██╔████╔██║███████║██║     ███████╗"
    "██║     ██╔══██║ ███╔╝    ╚██╔╝  ██╔══╝  ██║╚██╔╝██║██╔══██║██║     ╚════██║"
    "███████╗██║  ██║███████╗   ██║   ███████╗██║ ╚═╝ ██║██║  ██║╚██████╗███████║"
    "╚══════╝╚═╝  ╚═╝╚══════╝   ╚═╝   ╚══════╝╚═╝     ╚═╝╚═╝  ╚═╝ ╚═════╝╚══════╝")
  "Wide logo, shown when the window is wide enough.")

(defconst lazyemacs-dashboard-actions
  '(("f" "Find file" find-file)
    ("n" "New file" my/new-file)
    ("p" "Projects" lazyemacs-sesh-connect)
    ("g" "Find text" consult-ripgrep)
    ("r" "Recent files" consult-recent-file)
    ("c" "Config" my/open-init-file)
    ("s" "Restore session" lazyemacs-sesh-restore)
    ("l" "Packages" list-packages)
    ("x" "Lazy Extras" lazyemacs-extras)
    ;; Closes only an emacsclient frame; quits a standalone Emacs.
    ("w" "Workspaces" lazyemacs-workspaces)
    ("?" "Guided tour" lazyemacs-tour)
    (":" "Commands" lazyemacs-commands)
    ("q" "Quit" save-buffers-kill-terminal))
  "Dashboard actions as (KEY LABEL COMMAND), matching LazyVim's start screen.")

(defvar lazyemacs-dashboard-buffer-name "*lazyemacs*")

(defface lazyemacs-dashboard-logo '((t :inherit font-lock-keyword-face :weight bold))
  "Face for the dashboard logo."
  :group 'lazyemacs)
(defface lazyemacs-dashboard-key '((t :inherit font-lock-constant-face :weight bold))
  "Face for dashboard action keys."
  :group 'lazyemacs)
(defface lazyemacs-dashboard-heading '((t :inherit font-lock-function-name-face :weight bold))
  "Face for dashboard section headings."
  :group 'lazyemacs)
(defface lazyemacs-dashboard-footer '((t :inherit shadow))
  "Face for the dashboard footer."
  :group 'lazyemacs)

(defvar-keymap lazyemacs-dashboard-mode-map
  :doc "Keys for `lazyemacs-dashboard-mode'."
  :parent button-buffer-map
  "j" #'forward-button
  "k" #'backward-button
  "RET" #'push-button)

(define-derived-mode lazyemacs-dashboard-mode special-mode "Dashboard"
  "Major mode for the LazyEmacs start screen."
  (setq-local cursor-type 'box
              buffer-read-only t
              truncate-lines t
              display-line-numbers nil)
  (add-hook 'window-size-change-functions #'lazyemacs-dashboard--resize nil t))

(pcase-dolist (`(,key ,_label ,command) lazyemacs-dashboard-actions)
  (keymap-set lazyemacs-dashboard-mode-map key command))
(with-eval-after-load 'init-keymaps
  (keymap-set lazyemacs-dashboard-mode-map "SPC" my/leader-map))
(with-eval-after-load 'evil
  (evil-set-initial-state 'lazyemacs-dashboard-mode 'emacs))

(defun lazyemacs-dashboard--insert-centered (text width &optional face)
  "Insert TEXT centered in WIDTH columns using FACE, then a newline."
  (insert (make-string (max 0 (/ (- width (string-width text)) 2)) ?\s)
          (if face (propertize text 'face face) text)
          "\n"))

(defun lazyemacs-dashboard--recent ()
  "Stop looking after five available paths, never probing remote hosts."
  (let ((paths recentf-list) files)
    (while (and paths (< (length files) 5))
      (let ((file (pop paths)))
        (when (or (file-remote-p file) (file-exists-p file))
          (push file files))))
    (nreverse files)))

(defun lazyemacs-dashboard--path (file width)
  "Fit FILE in WIDTH, preserving as much of its tail as possible."
  (let ((path (abbreviate-file-name file)))
    (if (<= (string-width path) width) path
      (concat (truncate-string-to-width path 5) "…"
              (truncate-string-to-width path (string-width path)
                                        (+ 6 (- (string-width path) width)))))))

(defvar-local lazyemacs-dashboard--width nil)
(defvar-local lazyemacs-dashboard--compact nil)

(defun lazyemacs-dashboard--compact-p (window)
  "Keep enough space for the session list and keyboard shortcuts in WINDOW."
  (or (< (window-body-width window) 82) (< (window-body-height window) 34)))

(defun lazyemacs-dashboard--render (&optional window)
  "Draw once for WINDOW.  Put resumable work before the shortcut list."
  (let* ((inhibit-read-only t)
         (window (or window (get-buffer-window) (selected-window)))
         (width (window-body-width window))
         (compact (lazyemacs-dashboard--compact-p window))
         (columns (max 12 (min 66 (- width 4))))
         (indent (max 0 (/ (- width columns) 2)))
         (padding (make-string indent ?\s))
         (pairs (>= columns 44)))
    (setq lazyemacs-dashboard--width width lazyemacs-dashboard--compact compact)
    (erase-buffer)
    (insert "\n")
    (when lazyemacs-failed-modules
      (lazyemacs-dashboard--insert-centered
       (format "Failed to load: %s  (SPC h D for details)"
               (mapconcat (lambda (entry) (symbol-name (car entry)))
                          (reverse lazyemacs-failed-modules) ", "))
       width 'error))
    (when (fboundp 'lazyemacs-sesh-dashboard-insert)
      (lazyemacs-sesh-dashboard-insert indent columns (if compact 3 5)))
    (dolist (row (if compact '("L A Z Y E M A C S") lazyemacs-dashboard-logo))
      (lazyemacs-dashboard--insert-centered row width 'lazyemacs-dashboard-logo))
    (insert "\n")
    (let ((right nil))
      (pcase-dolist (`(,key ,label ,command) lazyemacs-dashboard-actions)
        (insert (if right (make-string (max 1 (- (+ indent (/ columns 2)) (current-column))) ?\s)
                  padding)
                (propertize key 'face 'lazyemacs-dashboard-key) "  ")
        (insert-text-button label 'action (lambda (_) (call-interactively command))
                            'target command 'follow-link t 'face 'default)
        (unless (setq right (and pairs (not right))) (insert "\n")))
      (when right (insert "\n")))
    (when (fboundp 'lazyemacs-agent-dashboard-insert)
      (lazyemacs-agent-dashboard-insert indent columns))
    (pcase-dolist (`(,heading ,paths ,command)
                   `(("Recent files" ,(lazyemacs-dashboard--recent) find-file)
                     ("Projects" ,(when (fboundp 'project-known-project-roots)
                                    (seq-take (project-known-project-roots) 5))
                      project-switch-project)))
      (when paths
        (insert "\n" padding (propertize heading 'face 'lazyemacs-dashboard-heading) "\n")
        (dolist (path paths)
          (insert padding)
          (insert-text-button (lazyemacs-dashboard--path path columns)
                              'target (cons command path) 'follow-link t
                              'action (lambda (_) (funcall command path)))
          (insert "\n"))))
    (insert "\n")
    (lazyemacs-dashboard--insert-centered
     (format "%d packages activated  ·  init %.2fs  ·  SPC h P profile"
             (length package-activated-list)
             (if after-init-time (float-time (time-subtract after-init-time before-init-time)) 0))
     width 'lazyemacs-dashboard-footer)
    (goto-char (point-min))
    (forward-button 1)
    (set-buffer-modified-p nil)))

(defun lazyemacs-dashboard--resize (window)
  "Reflow WINDOW only across width or compact layout changes."
  (with-current-buffer (window-buffer window)
    (when (and (derived-mode-p 'lazyemacs-dashboard-mode)
               ;; The daemon's invisible window can share this buffer with
               ;; the selected client.  Only the active copy owns its reflow.
               (or (eq window (selected-window))
                   (not (eq (window-buffer (selected-window)) (current-buffer))))
               (or (not (eql (window-body-width window) lazyemacs-dashboard--width))
                   (not (eq lazyemacs-dashboard--compact
                            (lazyemacs-dashboard--compact-p window)))))
      (let* ((position (window-point window))
             (line (line-number-at-pos position))
             (target (get-text-property position 'target)))
        (lazyemacs-dashboard--render window)
        (if target
            (when-let* ((match (text-property-search-forward 'target target #'equal t)))
              (goto-char (prop-match-beginning match)))
          (goto-char (point-min))
          (forward-line (1- line)))
        (set-window-point window (point))))))

(defun lazyemacs-dashboard-buffer ()
  "Return the freshly rendered dashboard."
  (let ((buffer (get-buffer-create lazyemacs-dashboard-buffer-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'lazyemacs-dashboard-mode)
        (lazyemacs-dashboard-mode))
      (lazyemacs-dashboard--render))
    buffer))

(defun lazyemacs-dashboard ()
  "Show the LazyEmacs start screen."
  (interactive)
  (switch-to-buffer (lazyemacs-dashboard-buffer)))

(defun lazyemacs-dashboard--startup ()
  "Show the dashboard if startup left only the scratch buffer on screen.
Files named on the command line and restored desktops take precedence."
  (when (and lazyemacs-dashboard
             (one-window-p t)
             (equal (buffer-name (window-buffer)) "*scratch*"))
    (lazyemacs-dashboard)))

(unless noninteractive
  (add-hook 'emacs-startup-hook #'lazyemacs-dashboard--startup 90)
  ;; emacsclient -c without files shows `initial-buffer-choice'.
  (when (and lazyemacs-dashboard (daemonp))
    (setq initial-buffer-choice #'lazyemacs-dashboard-buffer)))

(provide 'init-dashboard)
;;; init-dashboard.el ends here
