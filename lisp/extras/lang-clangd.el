;;; lang-clangd.el --- C and C++ with native tree-sitter modes and clangd -*- lexical-binding: t; -*-

;;; Commentary:
;; Emacs ships c-ts-mode and c++-ts-mode and lsp-mode ships a clangd client,
;; so C and C++ need no extra packages (LazyVim's lang.clangd extra).  This:
;;
;; - adds the c and cpp grammars to `lazyemacs-grammars' (install them with
;;   `SPC h T') and uses the native modes once those grammars exist;
;; - starts clangd automatically when it is installed, as LazyEmacs does for
;;   the languages it configures by default.
;;
;; clangd reads compile_commands.json; generate it with your build system,
;; for example `cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON'.

;;; Code:

(require 'init-languages)

(add-to-list 'lazyemacs-grammar-libraries 'c-ts-mode t)
(lazyemacs-register-language
 '("C/C++" ("clangd")
   ((c-mode c-ts-mode (c))
    (c++-mode c++-ts-mode (cpp))
    (c-or-c++-mode c-or-c++-ts-mode (c cpp)))))

(provide 'lang-clangd)
;;; lang-clangd.el ends here
