;;; init-format.el --- Formatter resolution and commands -*- lexical-binding: t; -*-

;;; Commentary:
;; Use the same resolution rules for interactive commands and Doctor.

;;; Code:

(defvar apheleia-formatters)
(defvar apheleia-formatter)
(declare-function apheleia--get-formatters "apheleia" (&optional interactive))


;;; Formatting

(defun lazyemacs-project-biome-p ()
  "Whether this local buffer should prefer the project's Biome configuration."
  (and (not (file-remote-p default-directory))
       (not (local-variable-p 'apheleia-formatter))
       (derived-mode-p 'js-mode 'js-ts-mode 'typescript-ts-mode 'tsx-ts-mode
                       'typescript-mode 'json-mode 'json-ts-mode 'css-mode 'css-ts-mode)
       (or (locate-dominating-file default-directory "biome.json")
           (locate-dominating-file default-directory "biome.jsonc"))))

(defun my/project-formatter ()
  "Honor explicit formatter settings before considering Biome."
  (when (lazyemacs-project-biome-p) (setq-local apheleia-formatter 'biome)))

(defun lazyemacs-formatter-description ()
  "Explain formatter selection without enabling modes or running tools."
  (if (not (require 'apheleia nil t)) "Apheleia unavailable"
    (let* ((biome (lazyemacs-project-biome-p))
           (apheleia-formatter (if biome 'biome apheleia-formatter))
           (names (ignore-errors (apheleia--get-formatters))))
      (if names
          (mapconcat (lambda (name)
                       (let ((program (my/formatter-available-p name)))
                         (format "%s (%s)" name
                                 (cond ((stringp program) program)
                                       (program "built in")
                                       (t "missing, using LSP or indentation")))))
                     names " then ")
        "LSP when supported, otherwise indentation"))))

(defun my/format-buffer (&optional beg end)
  "Format the buffer, or the region BEG to END without formatting outside it."
  (interactive (when (use-region-p) (list (region-beginning) (region-end))))
  (if (and beg end)
      (progn
        (when (and (bound-and-true-p evil-visual-state-minor-mode)
                   (eq evil-visual-selection 'block))
          (user-error "Select a contiguous region for range formatting"))
        (unless (and (bound-and-true-p lsp-managed-mode)
                     (lsp-feature? "textDocument/rangeFormatting"))
          (user-error "Range formatting needs a supporting LSP server; use = to indent"))
        (lsp-format-region beg end))
    (require 'apheleia)
    (my/project-formatter)
    (let ((formatters (apheleia--get-formatters)))
      (if (and formatters (seq-every-p #'my/formatter-available-p formatters))
          (apheleia-format-buffer formatters)
        ;; Apheleia would only report a missing program; format with the
        ;; language server, or at least reindent, instead.
        (when formatters
          (message "Formatter %s is not installed; using %s instead"
                   (mapconcat #'symbol-name formatters ", ")
                   (if (my/lsp-can-format-p) "the language server" "indentation")))
        (if (my/lsp-can-format-p)
            (lsp-format-buffer)
          (indent-region (point-min) (point-max)))))))

(defun my/lsp-can-format-p ()
  "Return non-nil when an attached language server formats whole buffers."
  (and (bound-and-true-p lsp-managed-mode)
       (lsp-feature? "textDocument/formatting")))

(defun my/formatter-available-p (formatter)
  "Return non-nil when Apheleia's FORMATTER can run here.
Lisp formatters always can.  Commands need their program on `exec-path';
for Apheleia's apheleia-npx wrapper (and the `npx' marker) that is the
wrapped tool, found on `exec-path' or in a node_modules/.bin directory."
  (let ((command (alist-get formatter apheleia-formatters)))
    (cond
     ((or (null command) (functionp command)) t)
     ((consp command)
      (let* ((words (remq 'npx command))
             (program (car words))
             (program (if (equal program "apheleia-npx") (cadr words) program)))
        (or (not (stringp program))
            (executable-find program)
            (unless (file-remote-p default-directory)
              (let* ((relative (concat "node_modules/.bin/" program))
                     (dir (locate-dominating-file default-directory relative))
                     (file (and dir (expand-file-name relative dir))))
                (and file (file-executable-p file) file))))))
     (t t))))

(defun my/toggle-global-format-on-save ()
  "Toggle format-on-save across eligible buffers, including future buffers."
  (interactive)
  (require 'apheleia)
  (apheleia-global-mode (if (bound-and-true-p apheleia-global-mode) -1 1))
  (message "Global format on save %s" (if apheleia-global-mode "enabled" "disabled")))

(defun my/toggle-format-on-save ()
  "Toggle Apheleia's format-on-save behavior in the current buffer."
  (interactive)
  ;; Keep the formatter completely off the file-opening path until requested.
  (require 'apheleia)
  (my/project-formatter)
  (if (bound-and-true-p apheleia-mode)
      (apheleia-mode -1)
    (apheleia-mode 1))
  (message "Format on save %s" (if apheleia-mode "enabled" "disabled")))

(use-package apheleia
  :commands (apheleia-mode apheleia-format-buffer)
  :hook (apheleia-mode . my/project-formatter))

(provide 'init-format)
;;; init-format.el ends here
