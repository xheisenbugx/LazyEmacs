;;; init-agent-providers.el --- Provider commands and availability -*- lexical-binding: t; -*-

;;; Commentary:
;; Keep provider commands and availability separate from session persistence.

;;; Code:

(require 'seq)
(require 'subr-x)

;;; Agent commands

(defun lazyemacs-agent--safe-prompt (prompt)
  "Return PROMPT so that a CLI cannot read it as an option."
  (if (string-prefix-p "-" prompt) (concat " " prompt) prompt))

(defun lazyemacs-agent-claude-args (data resume prompt)
  "Arguments for Claude Code running agent DATA, RESUME or with PROMPT.
The conversation id is the agent's id, so resuming finds it exactly."
  (append (if resume
              (list "--resume" (plist-get data :id))
            (append (list "--session-id" (plist-get data :id))
                    (let ((task (plist-get data :task)))
                      (and task (not (string-empty-p task)) (list "--name" task)))))
          (and prompt (not resume) (not (string-empty-p prompt))
               (list (lazyemacs-agent--safe-prompt prompt)))))

(defconst lazyemacs-agent--uuid-pattern
  "\\`[[:xdigit:]]\\{8\\}\\(?:-[[:xdigit:]]\\{4\\}\\)\\{3\\}-[[:xdigit:]]\\{12\\}\\'")

(defun lazyemacs-agent-codex-args (data resume prompt)
  "Arguments for Codex, RESUME or with PROMPT.
Prefer an explicit conversation UUID.  Older saves use the directory default."
  (if resume
      (let ((id (plist-get data :conversation-id)))
        (list "resume" (if (and (stringp id) (string-match-p lazyemacs-agent--uuid-pattern id))
                           id "--last")))
    (and prompt (not (string-empty-p prompt))
         (list (lazyemacs-agent--safe-prompt prompt)))))

(defun lazyemacs-agent--definition (name)
  "Return the plist of agent NAME from `lazyemacs-agents'."
  (cdr (assoc name lazyemacs-agents)))

(defun lazyemacs-agent--installed ()
  "Return the names of the agents whose program is installed."
  (seq-filter (lambda (name)
                (executable-find (plist-get (lazyemacs-agent--definition name) :program)))
              (mapcar #'car lazyemacs-agents)))

(defun lazyemacs-agent--default ()
  "Return the agent to start without asking."
  (let ((installed (lazyemacs-agent--installed)))
    (cond ((member lazyemacs-agent-default installed) lazyemacs-agent-default)
          (installed (car installed))
          (t lazyemacs-agent-default))))

(defun lazyemacs-agent--require-terminal ()
  "Signal a `user-error' unless agents can run in a Ghostel terminal."
  (unless (my/ghostel-available-p)
    (user-error "Agents run in Ghostel terminals, which need Emacs built with module support")))

(defun lazyemacs-agent--command (data resume prompt)
  "Return the argv starting agent DATA, RESUME or with PROMPT.
Signal a `user-error' when the agent is unknown or not installed."
  (let* ((name (plist-get data :agent))
         (definition (or (lazyemacs-agent--definition name)
                         (user-error "No agent named %s in `lazyemacs-agents'" name)))
         (program (plist-get definition :program))
         (args (plist-get definition :args))
         (default-directory (plist-get data :directory)))
    (unless (executable-find program (file-remote-p default-directory))
      (user-error "%s is not installed (looked for %s)" name program))
    (cons program
          (if (functionp args)
              (funcall args data resume prompt)
            (append args (and prompt (not resume) (not (string-empty-p prompt))
                              (list (lazyemacs-agent--safe-prompt prompt))))))))

(provide 'init-agent-providers)
;;; init-agent-providers.el ends here
