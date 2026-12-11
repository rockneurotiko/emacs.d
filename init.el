;; -*- lexical-binding: t; -*-

(add-to-list 'load-path (expand-file-name "settings" user-emacs-directory))
(add-to-list 'custom-theme-load-path (expand-file-name "themes" user-emacs-directory))

(when (display-graphic-p)
  (when (boundp 'pgtk-wait-for-event-timeout)
    (setq pgtk-wait-for-event-timeout 0.001
          pgtk-use-im-context nil)))

;; Load a default theme, to avoid non themed emacs when errors or first setup
(load-theme 'noctalia t)

;; (load-theme 'tango-dark t)

(setq gnutls-algorithm-priority "NORMAL:-VERS-TLS1.3") ;; w/o this Emacs freezes when refreshing ELPA

;; Profile system: EMACS_PROFILE env var sets a named profile.
;; Individual EMACS_NO_* flags override per-feature.
;; Default profile is "full" (everything enabled).
;;
;; Usage:
;;   EMACS_PROFILE=tui emacs -nw           # TUI mode: no org, no AI, no GUI extras
;;   EMACS_NO_LSP=1 emacs -nw              # Disable LSP in any mode
;;   EMACS_PROFILE=tui EMACS_NO_GIT=1 ...  # TUI + no git

(defvar rock/profile (or (getenv "EMACS_PROFILE") "full"))

(defvar rock/features
  (let ((flags (make-hash-table :test 'equal)))
    ;; Start with everything enabled
    (dolist (f '("org" "ai" "lsp" "gui" "git"))
      (puthash f t flags))
    ;; Apply profile presets
    (when (string= rock/profile "tui")
      (puthash "org" nil flags)
      (puthash "ai" nil flags)
      (puthash "gui" nil flags))
    ;; Apply individual EMACS_NO_* overrides (always win)
    (dolist (f '("org" "ai" "lsp" "gui" "git"))
      (when (getenv (format "EMACS_NO_%s" (upcase f)))
        (puthash f nil flags)))
    flags))

(defun rock/feature-p (feature)
  "Return non-nil if FEATURE is enabled."
  (gethash feature rock/features))

;; Setup elpaca

;; Elpaca computes `elpaca-core-date' from its own table of Emacs release
;; dates and falls back to `emacs-build-time'.  On Emacs 31.1 that table
;; still stops at 30.2, and this build reports `emacs-build-time' as nil
;; (reproducible builds clear it), so elpaca warns "Unable to determine
;; elpaca-core-date" and falls back to -1 -- which makes every built-in
;; package dependency check fail.  Seed the value first; `elpaca-core-date'
;; is a plain `defvar', so the value set here wins.
(unless (boundp 'elpaca-core-date)
  (setq elpaca-core-date
        (list (or (cdr (assoc emacs-version
                              '(("31.1" . 20260824)) ; see etc/HISTORY
                              #'string-prefix-p))
                  (and emacs-build-time
                       (string-to-number
                        (format-time-string "%Y%m%d" emacs-build-time)))
                  ;; Unknown newer Emacs: assume "today" rather than -1.
                  (string-to-number (format-time-string "%Y%m%d"))))))

(defvar elpaca-installer-version 0.12)
(defvar elpaca-directory (expand-file-name "elpaca/" user-emacs-directory))
(defvar elpaca-builds-directory (expand-file-name "builds/" elpaca-directory))
(defvar elpaca-sources-directory (expand-file-name "sources/" elpaca-directory))
(defvar elpaca-order '(elpaca :repo "https://github.com/progfolio/elpaca.git"
                              :ref nil :depth 1 :inherit ignore
                              :files (:defaults "elpaca-test.el" (:exclude "extensions"))
                              :build (:not elpaca-activate)))
(let* ((repo  (expand-file-name "elpaca/" elpaca-sources-directory))
       (build (expand-file-name "elpaca/" elpaca-builds-directory))
       (order (cdr elpaca-order))
       (default-directory repo))
  (add-to-list 'load-path (if (file-exists-p build) build repo))
  (unless (file-exists-p repo)
    (make-directory repo t)
    (when (<= emacs-major-version 28) (require 'subr-x))
    (condition-case-unless-debug err
        (if-let* ((buffer (pop-to-buffer-same-window "*elpaca-bootstrap*"))
                  ((zerop (apply #'call-process `("git" nil ,buffer t "clone"
                                                  ,@(when-let* ((depth (plist-get order :depth)))
                                                      (list (format "--depth=%d" depth) "--no-single-branch"))
                                                  ,(plist-get order :repo) ,repo))))
                  ((zerop (call-process "git" nil buffer t "checkout"
                                        (or (plist-get order :ref) "--"))))
                  (emacs (concat invocation-directory invocation-name))
                  ((zerop (call-process emacs nil buffer nil "-Q" "-L" "." "--batch"
                                        "--eval" "(byte-recompile-directory \".\" 0 'force)")))
                  ((require 'elpaca))
                  ((elpaca-generate-autoloads "elpaca" repo)))
            (progn (message "%s" (buffer-string)) (kill-buffer buffer))
          (error "%s" (with-current-buffer buffer (buffer-string))))
      ((error) (warn "%s" err) (delete-directory repo 'recursive))))
  (unless (require 'elpaca-autoloads nil t)
    (require 'elpaca)
    (elpaca-generate-autoloads "elpaca" repo)
    (let ((load-source-file-function nil)) (load "./elpaca-autoloads"))))
(add-hook 'after-init-hook #'elpaca-process-queues)
(elpaca `(,@elpaca-order))

;; use-package settings and :setopt command

(require 'use-package)
(setq use-package-always-ensure t)
(setq use-package-verbose nil)

(defun use-package-normalize/:setopt (_name keyword args)
  (mapcar
   (lambda (elt)
     (use-package-as-one (symbol-name keyword) (list elt)
       (lambda (label arg)
         (unless (and (consp arg) (use-package-non-nil-symbolp (car arg)))
           (use-package-error
            (format "%s must be a (<symbol> . <value>) or list of these"
                    label)))
         arg)))
   args))

(defun use-package-handler/:setopt (name _keyword args rest state)
  (use-package-concat
   `((,'setopt
      ,@(cl-loop for (variable value) in args
                 append `(,variable ,value))))
   (use-package-process-keywords name rest state)))


(setopt use-package-keywords
        (mapcan
         (lambda (kw)
           (cond
            ;; ((and (eq kw :if)
            ;;       (not (memq kw use-package-extras-conditional-keywords)))
            ;;  `(:if ,@use-package-extras-conditional-keywords))

            ((eq kw :after)
             `(:after :setopt))

            (t (list kw))))
         use-package-keywords))

;; install use-package support to elpaca
(elpaca elpaca-use-package
  (elpaca-use-package-mode))

(use-package package
  :ensure nil
  :config (add-to-list 'package-archives '("melpa" . "https://melpa.org/packages/") t))

(use-package xref :ensure nil)

;; font settings

(defun font-exists-p (font)
  "check if font exists"
  (if (null (x-list-fonts font)) nil t))

(defvar rock/fontname "Sarasa Mono J Nerd Font")
(defvar rock/fontname-variable "Sarasa UI J Nerd Font")

(defvar rock/delete-trailing-whitespace-excluded-modes
  '(makefile-mode markdown-mode org-mode)
  "Major modes in which `delete-trailing-whitespace-mode' should not be enabled.")

;; Emacs 31 ships `delete-trailing-whitespace-mode', so the local shim this
;; config used to define is gone.  The built-in one hooks
;; `delete-trailing-whitespace-if-possible', which skips buffers where the
;; deletion would be pointless or unsafe.
(defun rock/enable-delete-trailing-whitespace ()
  "Enable `delete-trailing-whitespace-mode' unless excluded."
  (unless (apply #'derived-mode-p rock/delete-trailing-whitespace-excluded-modes)
    (delete-trailing-whitespace-mode 1)))

(defun add-point-to-find-tag-marker-ring (&rest r)
  "Advising function to use `find-tag-marker-ring' (R ignored)."
  (xref-push-marker-stack))

(define-globalized-minor-mode
  global-rock-delete-trailing-whitespace-mode
  delete-trailing-whitespace-mode
  rock/enable-delete-trailing-whitespace)

(use-package emacs :ensure nil
  :init
  (setopt use-short-answers t
          scroll-conservatively 30
          scroll-margin 0
          scroll-preserve-screen-position t
          hscroll-margin 2
          hscroll-step 1
          ;; Move point to the buffer boundary before signaling a scrolling error.
          scroll-error-top-bottom t
          ;; Avoid fontifying unfontified text while scrolling rapidly.
          fast-but-imprecise-scrolling t
          auto-window-vscroll nil
          redisplay-skip-fontification-on-input t
          confirm-kill-emacs 'yes-or-no-p
          kill-region-dwim 'emacs-word
          help-window-select t
          backup-by-copying t
          backup-directory-alist `(("." . ,(expand-file-name "backups/" user-emacs-directory)))
          custom-file (expand-file-name "custom.el" user-emacs-directory)
          delete-old-versions t
          kept-new-versions 6
          kept-old-versions 2
          version-control t
          create-lockfiles nil
          enable-recursive-minibuffers t
          desktop-save-mode nil
          initial-scratch-message nil
          initial-major-mode 'text-mode
          ;; nil: let Emacs show *scratch* naturally (splash suppressed by inhibit-startup-screen).
          ;; Setting this to t caused a two-panel split when opening `emacs -nw file`
          ;; because Emacs would display both *scratch* and the file.
          initial-buffer-choice nil
          inhibit-splash-screen t
          inhibit-startup-screen t
          inhibit-startup-message t
          isearch-lazy-count t
          isearch-allow-scroll 'unlimited
          custom-safe-themes t
          ring-bell-function #'ignore
          find-file-visit-truename t
          user-full-name "Rock Neurotiko"
          user-mail-address (concat "miguelglafuente" "@" "gmail" ".com")
          frame-title-format (concat "%b - " invocation-name "@" (system-name))
          text-mode-ispell-word-completion nil
          read-extended-command-predicate #'command-completion-default-include-p
          show-paren-style 'mixed
          window-combination-resize t

          completions-detailed t
          tab-always-indent 'complete
          completion-auto-help 'always
          completions-group t
          completion-auto-select 'second-tab

          mouse-wheel-tilt-scroll t
          mouse-wheel-flip-direction t

          ;; Disable cursor in non-selected windows and highlighting of non-selected windows. This is a personal preference that can be changed later if desired.
          highlight-nonselected-windows nil

          ;; killring settings https://emacsredux.com/blog/2026/04/07/stealing-from-the-best-emacs-configs/
          save-interprogram-paste-before-kill t
          kill-do-not-save-duplicates t

          ffap-machine-p-known 'reject
          set-mark-command-repeat-pop t

          delete-pair-push-mark t
          )

  :config
  (setq-default truncate-lines t
                display-line-numbers-width 3
                indent-tabs-mode nil
                fill-column 80
                tab-width 4
                cursor-in-non-selected-windows nil
                ;; Provide a "stick-to-edge" scrolling experience.
                scroll-up-aggressively 0.01
                scroll-down-aggressively 0.01
                ;; Auto-scroll to bottom only when you type, not when background output arrives.
                comint-scroll-to-bottom-on-input t
                comint-scroll-to-bottom-on-output nil
                )

  (add-hook 'after-save-hook
          #'executable-make-buffer-file-executable-if-script-p)

  ;; (auto-save-visited-mode 1)
  (tool-bar-mode -1)
  (menu-bar-mode -1)
  (show-paren-mode 1)
  (blink-cursor-mode -1)
  (global-visual-line-mode 1)
  (global-display-line-numbers-mode 1)
  (when (rock/feature-p "gui")
    (pixel-scroll-precision-mode))

  (save-place-mode 1) ;; remember cursor position in files
  ;; Recenter the screen after opening a file to ensure the saved cursor position is visible.
  (advice-add 'save-place-find-file-hook :after
            (lambda (&rest _)
              (when buffer-file-name (ignore-errors (recenter)))))
  ;; Emacs 31: also save places periodically instead of only at exit, so a
  ;; crash or kill -9 doesn't lose recent cursor positions.
  (setopt save-place-autosave-interval (* 60 5))

  ;; https://emacsredux.com/blog/2026/04/04/repeat-mode/
  ;; `repeat-mode' allows you to repeat certain commands by pressing the last key again.  For example, if you press `C-u C-SPC' to pop the mark, you can then press `C-SPC' repeatedly to keep popping the mark.
  (repeat-mode 1)
  (prefer-coding-system 'utf-8)
  (fringe-mode '(8 . 8))
  (global-rock-delete-trailing-whitespace-mode 1)
  (global-unset-key (kbd "C-h"))
  (global-unset-key (kbd "C-t"))
  (global-set-key (kbd "C-h") 'left-char)
  (global-set-key (kbd "C-t") 'right-char)

  ;; When Emacs opens a file at startup, close any extra split windows
  ;; (e.g., *scratch* or *elpaca-log*) so the file gets the whole frame.
  ;; (add-hook 'window-setup-hook
  ;;           (lambda ()
  ;;             (when (> (length (window-list)) 1)
  ;;               (let ((file-win (cl-find-if
  ;;                                (lambda (w) (buffer-file-name (window-buffer w)))
  ;;                                (window-list))))
  ;;                 (when file-win
  ;;                   (select-window file-win)
  ;;                   (delete-other-windows)))))
  ;;           t)

  :bind
  (("C-S-h m" . describe-mode)))

(use-package auth-source :ensure nil
  :setopt
  (auth-sources '("~/.authinfo.gpg" "~/.authinfo" "~/.netrc"))
  :init
  (defun efs/lookup-password (&rest keys)
    (let ((result (apply #'auth-source-search keys)))
      (if result
          (funcall (plist-get (car result) :secret))
        nil))))

(use-package plstore :ensure nil
  :init
  (setq plstore-encrypt-to nil)
  (add-to-list 'plstore-encrypt-to "7BEE07DBE45D6326"))

(use-package savehist :ensure nil
  :init
  (setq
   savehist-file (expand-file-name "savehist" user-emacs-directory)
   history-length t
   history-delete-duplicates t
   savehist-save-minibuffer-history t
   savehist-additional-variables '(kill-ring search-ring regexp-search-ring))
  :hook (elpaca-after-init . savehist-mode))

(use-package recentf
  :ensure nil
  :hook (elpaca-after-init . recentf-mode)
  :custom
  (recentf-filename-handlers '(abbreviate-file-name))
  (recentf-max-saved-items 400)
  (recentf-max-menu-items 400)
  (recentf-save-file (expand-file-name "recentf" user-emacs-directory))
  :hook (elpaca-after-init . #'recentf-cleanup))

(use-package autorevert
  :ensure nil
  :hook (elpaca-after-init . global-auto-revert-mode))

(use-package dired :ensure nil
  :setopt
  (dired-kill-when-opening-new-dired-buffer t))

(use-package winner :ensure nil
  :config
  (winner-mode t)
  ;; https://emacsredux.com/blog/2026/04/07/stealing-from-the-best-emacs-configs/
  (defun toggle-delete-other-windows ()
    "Delete other windows in frame if any, or restore previous window config."
    (interactive)
    (if (and winner-mode
             (equal (selected-window) (next-window)))
        (winner-undo)
      (delete-other-windows)))

  (global-set-key (kbd "C-x 1") #'toggle-delete-other-windows))

;; Emacs 31's window-x.el finally ships the real thing these bindings were
;; standing in for: full window *layout* rotation (not just swapping which
;; buffer sits in which window).
(when (>= emacs-major-version 31)
  (use-package window :ensure nil
    :bind
    ("C-x C-0" . window-layout-rotate-anticlockwise)
    ("C-x C-1" . window-layout-rotate-clockwise))
  )

(use-package recentf :ensure nil
  :init
  (recentf-mode 1))

(use-package uniquify
  :ensure nil
  :setopt
  (uniquify-buffer-name-style 'forward))

(defun rock/project-relative-path ()
  "Return the file path of the current buffer, relative to the project root.
If there’s no project or the buffer isn’t visiting a file, return nil."
  (when-let* ((file (buffer-file-name))
              (project (project-current))
              (root (project-root project)))
    (file-relative-name file root)))

(defun rock/project-relative-path-with-line-number ()
  "Return the project-relative file path of the current buffer with line number.
If there’s no project or file, return nil."
  (when-let* ((path (rock/project-relative-path)))
    (format "%s:%d" path (line-number-at-pos))))

(defun rock/project-relative-path-copy ()
  "Copy the project-relative file path of the current buffer to the kill ring."
  (interactive)
  (if-let* ((path (rock/project-relative-path)))
      (progn
        (kill-new path)
        (message "Copied: %s" path))
    (user-error "No project file path available")))

(defun rock/project-relative-path-with-line-number-copy ()
  "Copy the project-relative file path with line number to the kill ring."
  (interactive)
  (if-let* ((path (rock/project-relative-path-with-line-number)))
      (progn
        (kill-new path)
        (message "Copied: %s" path))
    (user-error "No project file path available")))

(defun rock/completions-reset-set (&rest completion-functions)
  "Reset completion-at-point-functions locally and add each function from COMPLETION-FUNCTIONS.
This function sets completion-at-point-functions to an empty list locally,
then adds each function from the arguments one by one using add-hook."
  (setq-local completion-at-point-functions nil)
  (cl-dolist (func completion-functions)
    (when (eq t (cond
                 ((fboundp func) t)
                 ((eq t func) t)
                 ((functionp func) t)
                 (t nil)))
      (add-hook 'completion-at-point-functions func 100 t)))
  )

(use-package project :ensure nil
  :bind (("C-c r P" . project-switch-project)
         ("C-c r k" . project-kill-buffers)
         ("C-c w r" . 'rock/project-relative-path-copy)
         ("C-c w l" . 'rock/project-relative-path-with-line-number-copy))

  :config
  (add-to-list 'vc-directory-exclusion-list "data/db")
  (add-to-list 'project-vc-extra-root-markers "mix.exs")

  (defun rock/project-auto-register ()
    "Ensure the current buffer's directory is registered as a project."
    (when (buffer-file-name)
      (when-let* ((project (project-current nil)))
        (project-remember-project project))))

  (add-hook 'find-file-hook #'rock/project-auto-register)
  )

(defun rock/keyboard-quit-dwim ()
  "Do-What-I-Mean behaviour for a general `keyboard-quit'.

The generic `keyboard-quit' does not do the expected thing when
the minibuffer is open.  Whereas we want it to close the
minibuffer, even without explicitly focusing it.

The DWIM behaviour of this command is as follows:

- When the region is active, disable it.
- When a minibuffer is open, but not focused, close the minibuffer.
- When the Completions buffer is selected, close it.
- In every other case use the regular `keyboard-quit'."
  (interactive)
  (cond
   ((region-active-p)
    (keyboard-quit))
   ((derived-mode-p 'completion-list-mode)
    (delete-completion-window))
   ((> (minibuffer-depth) 0)
    (abort-recursive-edit))
   (t
    (keyboard-quit))))

(define-key global-map (kbd "C-g") #'rock/keyboard-quit-dwim)

;; external dependencies

;; theme

;; (use-package doom-themes
;;   :if (rock/feature-p "gui")
;;   :ensure t
;;   :custom
;;   ;; Global settings (defaults)
;;   (doom-themes-enable-bold t)   ; if nil, bold is universally disabled
;;   (doom-themes-enable-italic t) ; if nil, italics is universally disabled
;;   :config
;;   ;; disable all existing themes
;;   (mapc #'disable-theme custom-enabled-themes)
;;   (load-theme 'doom-laserwave t)
;;   ;; (load-theme 'doom-nord t)
;;   ;; (load-theme 'doom-one t)

;;   ;; Enable flashing mode-line on errors
;;   (doom-themes-visual-bell-config)
;;   ;; Enable custom neotree theme (nerd-icons must be installed!)
;;   (doom-themes-neotree-config)
;;   ;; Corrects (and improves) org-mode's native fontification.
;;   (doom-themes-org-config))

(use-package kusanagi-theme
  :if (rock/feature-p "gui")
  :ensure (:host github :repo "LionyxML/kusanagi-theme")
  :config
  (load-theme 'kusanagi t))

(use-package ultra-scroll
  :ensure t
  :setopt
  (scroll-conservatively 3)
  (scroll-margin 0)
  :config
  (ultra-scroll-mode 1))

(use-package dimmer
  :ensure t
  :config
  (dimmer-configure-org)
  (dimmer-configure-magit)
  (dimmer-configure-posframe)
  (dimmer-mode t))

(use-package spacious-padding
  :if (rock/feature-p "gui")
  :ensure t
  :setopt
  (spacious-padding-widths
      '( :internal-border-width 10
         :header-line-width 4
         :mode-line-width 6
         :tab-width 4
         :right-divider-width 15
         :scroll-bar-width 8
         :fringe-width 8))
  :config
  (spacious-padding-mode +1))

(use-package fontaine
  :if (rock/feature-p "gui")
  :ensure t
  :demand t
  :setopt
  (fontaine-latest-state-file (locate-user-emacs-file "fontaine-latest-state.eld"))
  (fontaine-presets
   `((small
      :default-family ,rock/fontname
      :default-height 120
      :variable-pitch-family ,rock/fontname-variable)
     (regular
      :default-height 140) ; like this it uses all the fallback values and is named `regular'
     (medium
      :default-weight semilight
      :default-height 160
      :bold-weight extrabold)
     (large
      :inherit medium
      :default-height 180)
     (presentation
      :default-height 200)
     (t
      ;; I keep all properties for didactic purposes, but most can be
      ;; omitted.  See the fontaine manual for the technicalities:
      ;; <https://protesilaos.com/emacs/fontaine>.
      :default-family ,rock/fontname
      :default-weight regular
      :default-height 140

      :fixed-pitch-family nil ; falls back to :default-family
      :fixed-pitch-weight nil ; falls back to :default-weight
      :fixed-pitch-height 1.0

      :fixed-pitch-serif-family nil ; falls back to :default-family
      :fixed-pitch-serif-weight nil ; falls back to :default-weight
      :fixed-pitch-serif-height 1.0

      :variable-pitch-family ,rock/fontname-variable
      :variable-pitch-weight nil
      :variable-pitch-height 1.0

      :mode-line-active-family nil ; falls back to :default-family
      :mode-line-active-weight nil ; falls back to :default-weight
      :mode-line-active-height 0.9

      :mode-line-inactive-family nil ; falls back to :default-family
      :mode-line-inactive-weight nil ; falls back to :default-weight
      :mode-line-inactive-height 0.9

      :header-line-family nil ; falls back to :default-family
      :header-line-weight nil ; falls back to :default-weight
      :header-line-height 0.9

      :line-number-family nil ; falls back to :default-family
      :line-number-weight nil ; falls back to :default-weight
      :line-number-height 1.0

      :tab-bar-family nil ; falls back to :default-family
      :tab-bar-weight nil ; falls back to :default-weight
      :tab-bar-height 1.0

      :tab-line-family nil ; falls back to :default-family
      :tab-line-weight nil ; falls back to :default-weight
      :tab-line-height 1.0

      :bold-family nil ; use whatever the underlying face has
      :bold-weight bold

      :italic-family nil
      :italic-slant italic

      :line-spacing nil)))

  :bind
  ("C-c C-f" . fontaine-set-preset)
  :config
  ;; Set the last preset or fall back to desired style from `fontaine-presets'
  ;; (the `regular' in this case).
  (fontaine-set-preset (or (fontaine-restore-latest-preset) 'regular))

  ;; Persist the latest font preset when closing/starting Emacs and
  ;; while switching between themes.
  (fontaine-mode 1))

;; (use-package lin
;;   :ensure t
;;   :setopt
;;   (lin-face 'lin-magenta) ; check docstring for alternative styles

;;   :config
;;   (lin-global-mode 1))

(use-package show-font
  :ensure t
  ;; :bind
  ;; (("C-c s f" . show-font-select-preview)
  ;;  ("C-c s t" . show-font-tabulated))
  )

(defun rock/treesit-parser-for-lang-mode (lang-mode-symbol)
    (when (and (treesit-available-p)
               (treesit-language-available-p lang-mode-symbol))
      (treesit-parser-create lang-mode-symbol)))

(use-package indent-bars
  :ensure t
  :custom
  (indent-bars-no-descend-lists 'skip) ; prevent extra bars in nested lists
  (indent-bars-treesit-support t)
  (indent-bars-treesit-ignore-blank-lines-types '("module"))
  (indent-bars-treesit-wrap '((yaml block_mapping_pair comment)))
  :hook
  ((yaml-ts-mode emacs-lisp-mode) . indent-bars-mode))

(use-package undo-fu
  :config
  (global-unset-key (kbd "C-z"))
  (global-set-key (kbd "C-z")   'undo-fu-only-undo)
  (global-set-key (kbd "C-S-z") 'undo-fu-only-redo))

;; Compat must load before transient (transient 0.13+ uses static-when/static-if from compat)
(use-package compat :ensure t :demand t)

;; Ensure Elpaca updates transient to a compatible version for magit and claude-code-ide
;; Unload built-in transient first to avoid "already defined as something else" errors on Emacs 30+
(use-package transient
  :ensure t
  :demand t
  :after compat
  :init
  (when (and (featurep 'transient)
             (not (package-installed-p 'transient)))
    (unload-feature 'transient t)))

(use-package magit
  :if (rock/feature-p "git")
  :ensure t
  :after transient
  :bind (("C-c g" . magit-status)
	     ("C-c C-c" . with-editor-finish)
	     ("C-c C-k" . with-editor-cancel))
  :config
  (setcdr magit-status-sections-hook
    (push 'magit-insert-worktrees (cdr magit-status-sections-hook))))

(use-package git-link
  :if (rock/feature-p "git")
  :ensure (git-link :host github :repo "sshaw/git-link")
  :bind (("C-c C-l" . git-link)))

;;-------------------;
;;; Auto-Complete ;;;
;;-------------------;

(use-package orderless
    :ensure t
    :config
    (setopt completion-styles '(orderless partial-completion basic initials substring)
          completion-category-defaults nil
          completion-category-overrides '((file (styles basic partial-completion))))
    )

(use-package corfu
   :ensure t
    :after orderless
    :setopt
    (corfu-quit-at-boundary nil)
    (corfu-quit-no-match t)
    (corfu-cycle t)
    (corfu-auto t)
    :init
    (global-corfu-mode))

;; Make corfu popup come up in terminal overlay
(when (< emacs-major-version 31)
  (use-package corfu-terminal
    :if (not (display-graphic-p))
    :ensure t
    :config
    (corfu-terminal-mode)))

(use-package kind-icon
  :if (display-graphic-p)
  :ensure t
  :after corfu
  :config
  (add-to-list 'corfu-margin-formatters #'kind-icon-margin-formatter))

(use-package cape
  :ensure t
  ;; Bind dedicated completion commands
  ;; Alternative prefix keys: C-c p, M-p, M-+, ...
  :bind (("C-c p p" . completion-at-point) ;; capf
         ("C-c p t" . complete-tag)        ;; etags
         ("C-c p d" . cape-dabbrev)        ;; or dabbrev-completion
         ("C-c p h" . cape-history)
         ("C-c p f" . cape-file)
         ("C-c p k" . cape-keyword)
         ("C-c p s" . cape-elisp-symbol)
         ("C-c p e" . cape-elisp-block)
         ("C-c p a" . cape-abbrev)
         ("C-c p l" . cape-line)
          ("C-c p w" . cape-dict)
         ("C-c p :" . cape-emoji)
         ("C-c p \\" . cape-tex)
         ("C-c p _" . cape-tex)
         ("C-c p ^" . cape-tex)
         ("C-c p &" . cape-sgml)
         ("C-c p r" . cape-rfc1345))
  ;; :hook (elpaca-after-init . (lambda () (progn
  :init

  ;; Add to the global default value of `completion-at-point-functions' which is
  ;; used by `completion-at-point'.  The order of the functions matters, the
  ;; first function returning a result wins.  Note that the list of buffer-local
  ;; completion functions takes precedence over the global list.

  (add-hook 'completion-at-point-functions #'cape-dabbrev)
  (add-hook 'completion-at-point-functions #'cape-keyword)
  (add-hook 'completion-at-point-functions #'cape-file)
  (add-hook 'completion-at-point-functions #'cape-emoji)

  :hook
  (prog-mode . (lambda ()
                 (rock/completions-reset-set
                  #'cape-dabbrev
                  #'cape-keyword
                  #'cape-file
                  t)))
  (emacs-lisp-mode . (lambda ()
                       (rock/completions-reset-set
                        #'cape-elisp-symbol
                        #'cape-elisp-block
                        #'cape-dabbrev
                        #'cape-keyword
                        #'cape-file
                        t))))

(use-package vertico
  :ensure t
  :bind (
         :map minibuffer-mode-map
              ("DEL" . vertico-directory-delete-char)
              ("<left>" . vertico-directory-delete-char)
              ("M-DEL" . vertico-directory-delete-word)
              ("<right>" . vertico-insert)
         )
  :setopt
  (vertico-cycle t)
  (vertico-resize nil)
  (vertico-count 15)
  :init
  (vertico-mode)
  )

(use-package marginalia
  :ensure t
  :bind (:map minibuffer-local-map
         ("M-A" . marginalia-cycle))
  :hook (elpaca-after-init . marginalia-mode))

(defun rock--get-region-text ()
  (if (use-region-p)
      (buffer-substring-no-properties (region-beginning) (region-end))))

(defun consult-ripgrep-single-file ()
    "Call `consult-ripgrep' for the current buffer (a single file)."
    (interactive)
    (consult-ripgrep (list (shell-quote-argument buffer-file-name)) (rock--get-region-text))
    )

(defun consult-ripgrep-directory ()
    "Call `consult-ripgrep' for the current buffer's directory."
    (interactive)
    (consult-ripgrep `(,(file-name-directory buffer-file-name)) (rock--get-region-text))
    )

(use-package consult
  :ensure t
    :bind (;; A recursive grep
         ("C-c r p" . consult-ripgrep)
         ("C-c r g" . consult-ripgrep-directory)
         ("C-c r f" . consult-ripgrep-single-file)
         ("C-c r c" . consult-fd)
         ;; Search for files names recursively
         ("M-s M-f" . consult-find)
         ;; search through the outline (headings) of the file
         ("M-s M-o" . consult-outline)
         ("M-s M-i" . consult-imenu)
         ;; search the current buffer
         ("M-s M-l" . consult-line)
         ("M-g g" . consult-goto-line)
         ;; switch to another buffer, or bookmarked file, or recently
         ;; opened file.
         ("C-x b" . consult-buffer)
         ("M-y" . consult-yank-pop)
         :map isearch-mode-map
         ("M-e" . consult-isearch-history)         ;; orig. isearch-edit-string
         ("M-l" . consult-line)                  ;; needed by consult-line to detect isearch
         )
    :hook (completion-list-mode . consult-preview-at-point-mode)
    :setopt
    (consult-narrow-key "<")
    :init
      (advice-add 'consult-line :before 'add-point-to-find-tag-marker-ring)
      (advice-add 'consult-goto-line :before 'add-point-to-find-tag-marker-ring)
      (advice-add 'consult-ripgrep :before 'add-point-to-find-tag-marker-ring)
      (advice-add 'consult-ripgrep-directory :before 'add-point-to-find-tag-marker-ring)
      (advice-add 'consult-ripgrep-single-file :before 'add-point-to-find-tag-marker-ring)
      (advice-add 'consult-ripgrep-projectile :before 'add-point-to-find-tag-marker-ring)
      (advice-add 'consult-imenu :before 'add-point-to-find-tag-marker-ring)
)

(use-package move-text
  :ensure t
  :init
  (move-text-default-bindings)
  (defun rock/indent-region-advice (&rest ignored)
    (let ((deactivate deactivate-mark))
      (if (region-active-p)
          (indent-region (region-beginning) (region-end))
        (indent-region (line-beginning-position) (line-end-position)))
      (setq deactivate-mark deactivate)))

  (advice-add 'move-text-up :after 'rock/indent-region-advice)
  (advice-add 'move-text-down :after 'rock/indent-region-advice))

;; we start with meow even if it's external because it change how we use emacs
(require 'meow-settings)

(use-package avy
  :ensure t
  :bind (("C-c SPC" . avy-goto-char-timer)
         ("M-g C-g" . avy-goto-line)))


(use-package ace-window
  :ensure t
  :bind (("C-x o" . ace-window))
  :setopt
  (aw-keys '(?a ?o ?e ?u ?i ?d ?h ?t ?n ?s))
  (aw-dispatch-alist
  '((?q aw-delete-window "Delete Window")
	(?m aw-swap-window "Swap Windows")
	(?M aw-move-window "Move Window")
	(?c aw-copy-window "Copy Window")
	(?r aw-switch-buffer-in-window "Select Buffer")
	(?w aw-flip-window)
	(?g aw-switch-buffer-other-window "Switch Buffer Other Window")
	(?4 aw-split-window-fair "Split Fair Window")
	(?3 aw-split-window-vert "Split Vert Window")
	(?2 aw-split-window-horz "Split Horz Window")
	(?l delete-other-windows "Delete Other Windows")
	(?? aw-show-dispatch-help))))


(use-package nerd-icons
  :ensure t
  :setopt
  ;; The Nerd Font you want to use in GUI
  ;; "Symbols Nerd Font Mono" is the default and is recommended
  ;; but you can use any other Nerd Font if you want
  (nerd-icons-font-family "Symbols Nerd Font Mono")
  )

(use-package nerd-icons-completion
  :ensure t
  :after (nerd-icons marginalia vertico)
  :config
  (nerd-icons-completion-mode)
  ;; (add-hook 'marginalia-mode-hook #'nerd-icons-completion-marginalia-setup)
  :hook
  (marginalia-mode . nerd-icons-completion-marginalia-setup))

(use-package nerd-icons-corfu
  :ensure t
  :after (nerd-icons corfu)
  :config
  (add-to-list 'corfu-margin-formatters #'nerd-icons-corfu-formatter))


(use-package dashboard
  :if (rock/feature-p "gui")
  :ensure t
  :after (nerd-icons)
  :custom
  (setq dashboard-startupify-list '(dashboard-insert-banner
                                  dashboard-insert-newline
                                  dashboard-insert-banner-title
                                  dashboard-insert-newline
                                  dashboard-insert-navigator
                                  dashboard-insert-newline
                                  dashboard-insert-init-info
                                  dashboard-insert-items
                                  dashboard-insert-newline
                                  dashboard-insert-footer))
  :setopt
  ;; (initial-buffer-choice (lambda () (get-buffer-create dashboard-buffer-name)))

  (dashboard-items '((recents   . 5)
                          (projects  . 5)
                          (bookmarks . 5)
                          (agenda    . 5)
                          (registers . 5)))

  (dashboard-filter-agenda-entry 'dashboard-no-filter-agenda)

  (dashboard-navigation-cycle t)

  (dashboard-display-icons-p t)     ; display icons on both GUI and terminal
  (dashboard-icon-type 'nerd-icons) ; use `nerd-icons' package
  (dashboard-set-file-icons t)

  ;; :hook
  ;; (elpaca-after-init . dashboard-initialize)
  ;; (elpaca-after-init . dashboard-insert-startupify-lists)

  ;; :config
  ;; (dashboard-setup-startup-hook)

  :bind
    ("C-x C-t" . dashboard-open))

(use-package helpful
  :ensure t
  :bind
        (("C-S-h f" . helpful-callable)
         ("C-S-h v" . helpful-variable)
         ("C-S-h k" . helpful-key)
         ("C-S-h x" . helpful-command)
         ("C-S-h F" . helpful-function)
         ("C-c C-d" . helpful-at-point)))

(use-package embark
  :ensure t
  :after (avy)
  :bind
  (("C-." . embark-act)         ;; pick some comfortable binding
   ("C-;" . embark-dwim)        ;;
   ("C-S-h b" . embark-bindings)) ;; alternative for `describe-bindings'

  :init
  ; Optionally replace the key help with a completing-read interface
  (setq prefix-help-command #'embark-prefix-help-command)

  ;; Add the option to run embark when using avy
  (defun rock/avy-action-embark (pt)
    (unwind-protect
        (save-excursion
          (goto-char pt)
          (embark-act))
      (select-window
       (cdr (ring-ref avy-ring 0))))
    t)

  ;; After invoking avy-goto-char-timer, hit "." to run embark at the next
  ;; candidate you select
  (setf (alist-get ?. avy-dispatch-alist) 'rock/avy-action-embark)

  :config
  ;; Hide the mode line of the Embark live/completions buffers
  (add-to-list 'display-buffer-alist
               '("\\`\\*Embark Collect \\(Live\\|Completions\\)\\*"
                 nil
                 (window-parameters (mode-line-format . none)))))

(use-package embark-consult
  :ensure t ; only need to install it, embark loads it after consult if found
  :after (embark consult)
  :init
  :hook
  (embark-collect-mode . consult-preview-at-point-mode))

(use-package multiple-cursors
  :ensure t
  :bind (("C->" . mc/mark-next-like-this)
         ("C-<" . mc/mark-previous-like-this)
         ("C-M->" . mc/unmark-next-like-this)
         ("C-M-<" . mc/unmark-previous-like-this)
         ("C-c m a" . mc/mark-all-like-this)
         ("C-c m e" . mc/edit-lines)
         ("C-c m r" . mc/mark-all-in-region)
         ("C-c m d" . mc/mark-all-dwim)
         ("C-c m s" . mc/sort-regions)
         ("C-c m a" . mc/vertical-align-with-space)
         ))

(use-package phi-search
  :ensure t
  :bind (("C-s" . phi-search)
         ("C-S-s" . isearch-forward)
         ("C-r" . phi-search-backward)
         ("C-S-r" . isearch-backward)))

(use-package anzu
  :ensure t
  :diminish anzu-mode
  :config
  (global-anzu-mode +1)
  (global-set-key [remap query-replace] 'anzu-query-replace)
  (global-set-key [remap query-replace-regexp] 'anzu-query-replace-regexp)

  (custom-set-variables
   '(anzu-mode-lighter "")
   '(anzu-replace-to-string-separator " => ")
   ;; The match counter is rendered by the sleek-modeline `anzu' segment, so
   ;; anzu must not push its own indicator onto `mode-line-format' as well.
   '(anzu-cons-mode-line-p nil)
   )
  (require 'anzu-fixes)
  )

(use-package deadgrep
  :ensure t
  :bind (("C-c r C-g" . deadgrep)))

(use-package wgrep
  :ensure t
  :setopt
  (wgrep-auto-save-buffer t))

(use-package wgrep-deadgrep
  :ensure t)

(use-package yasnippet
  :ensure t
  :config
  (yas-global-mode 1))

(use-package yasnippet-snippets
  :ensure t
  :after yasnippet)

(use-package exec-path-from-shell
  :ensure t
  :config
  (exec-path-from-shell-copy-env "SSH_AGENT_PID")
  (exec-path-from-shell-copy-env "SSH_AUTH_SOCK"))

(use-package direnv
  :ensure t
  :config
  (direnv-mode))

;; language modes
;;(use-package erlang
;;  :ensure (erlang :host github :repo "erlang/otp" :branch "master" :files ("lib/tools/emacs/*.el"))
;;  )

(use-package elixir-mode
  :ensure t)

(use-package exunit
  :ensure t
  :diminish exunit-mode
  :hook
  (elixir-mode . exunit-mode)
  (elixir-ts-mode . exunit-mode))

(use-package json-mode :ensure t)


(use-package markdown-ts-mode
  :ensure nil
  :if (>= emacs-major-version 31)
  :mode ("\\.md\\'" "\\.mdx\\'" "\\.markdown\\'")
  :config
  (require 'markdown-ts-mode-x))

(use-package markdown-mode :ensure t
  :if (< emacs-major-version 31)
  :mode ("\\.md\\'" "\\.mdx\\'" "\\.markdown\\'"))

(use-package csv-mode :ensure t)

(use-package mark-graf :ensure t)

(use-package graphql-mode :ensure t)

(use-package fish-mode :ensure t)

(use-package just-mode :ensure t)

(use-package graphviz-dot-mode :ensure t)

(use-package hyprlang-ts-mode
  :ensure t
  :config
  (add-to-list 'treesit-language-source-alist
               '(hyprlang "https://github.com/tree-sitter-grammars/tree-sitter-hyprlang"))
  :setopt
  (hyprlang-ts-mode-indent-offset 2))

(use-package kdl-mode
  :ensure t)

(use-package kanata-kbd-mode
    :ensure (kanata-kbd-mode :host github :repo "chmouel/kanata-kbd-mode" :files ("*.el"))
    :mode ("\\.kbd\\'" . kanata-kbd-mode))

(use-package flycheck
  :if (rock/feature-p "lsp")
  :ensure t
  :setopt (flycheck-textlint-config (expand-file-name "~/.textlintrc.json"))
  :config
  ;; /usr/bin/textlint only resolves rules from NODE_PATH; they live in mise's global npm root.
  (setenv "NODE_PATH" (expand-file-name "~/.local/share/mise/installs/node/26.4.0/lib/node_modules"))
  :init (global-flycheck-mode))

(use-package mise
  :ensure t
  :hook
  (after-init . global-mise-mode))

(use-package vterm
  :ensure t
  :setopt
  (vterm-shell "/usr/bin/fish")
  (vterm-max-scrollback 10000)
  :hook
  (vterm-mode . (lambda ()
                  (setq show-trailing-whitespace nil)
                  (when (featurep 'autopair-mode)
                    (autopair-mode -1))))
  :bind
  (:map vterm-mode-map
        ("C-y" . vterm-yank)))

(use-package ghostel
  :bind (("C-x m" . ghostel)
         :map ghostel-semi-char-mode-map
         ("C-s"  . consult-line)
         ("M-<backspace>" . ghostel-backward-kill-word)
         ;; ;; I'm used to go up/down the shell history with M-n/p from eshell
         ;; ;; Simulate this behavior in ghostel by sending C-p and C-n
         ("M-p" . (lambda () (interactive) (ghostel-send-key "p" "ctrl")))
         ("M-n" . (lambda () (interactive) (ghostel-send-key "n" "ctrl")))
         :map project-prefix-map
         ("m" . ghostel-project)
         ("M" . ghostel-project-list-buffers))
  :config
  (defun ghostel-send-C-k-and-kill ()
    "Send `C-k' to ghostel.
Like normal Emacs `C-k'.  Kill to end of line and put content in kill-ring."
    (interactive)
    (kill-ring-save (point) (line-end-position))
    (ghostel-send-key "k" "ctrl"))

  (add-to-list 'project-switch-commands '(ghostel-project "Ghostel") t)
  (add-to-list 'project-switch-commands '(ghostel-project-list-buffers "Ghostel buffers") t)
  (add-to-list 'ghostel-eval-cmds '("magit-status-setup-buffer" magit-status-setup-buffer)))

(use-package ghostel-compile
  :ensure nil
  :after ghostel
  :hook (elpaca-after-init . ghostel-compile-global-mode))

(use-package ghostel-comint
  :ensure nil
  :after ghostel
  :hook (elpaca-after-init . ghostel-comint-global-mode))

(use-package consult-ghostel
  :ensure t
  :hook (elpaca-after-init . consult-ghostel-mode)
  :after (consult ghostel)
  :bind (("M-s m" . consult-ghostel)
         :map project-prefix-map
         ("m" . consult-ghostel-project)
         :map ghostel-semi-char-mode-map
         ("C-c h" . consult-ghostel-history)))

(use-package comment-dwim-2
  :bind
  ("M-;" . comment-dwim-2))

;; Terminal configs

(use-package kitty-graphics
  :ensure (kitty-graphics :host github :repo "cashmeredev/kitty-graphics.el" :files ("*.el"))
  :if (not (display-graphic-p))
  :config
  (setq kitty-gfx-enable-video t)
  (kitty-graphics-setup))

(use-package kkp
  :ensure t
  :demand t
  :config
  ;; (setq kkp-alt-modifier 'alt) ;; use this if you want to map the Alt keyboard modifier to Alt in Emacs (and not to Meta)

  ;; Tell Kitty this window is running an editor so `--when-focus-on
  ;; var:in_editor` conditional maps kick in and Kitty stops grabbing
  ;; keys we need (C-S-h, C-S-s, etc.).
  ;; MQ== is base64 for "1"; omitting the value clears the variable.
  (defun rock/kitty-set-user-var (name &optional value)
    "Set (or clear) a Kitty user variable via OSC 1337."
    (when (not (display-graphic-p))
      (send-string-to-terminal
       (if value
           (format "\e]1337;SetUserVar=%s=%s\e\\" name (base64-encode-string value t))
         (format "\e]1337;SetUserVar=%s\e\\" name)))))

  (defun rock/kitty-set-in-editor ()
    (rock/kitty-set-user-var "in_editor" "1"))
  (defun rock/kitty-clear-in-editor ()
    (rock/kitty-set-user-var "in_editor"))

  (add-hook 'after-init-hook  #'rock/kitty-set-in-editor)
  (add-hook 'kill-emacs-hook  #'rock/kitty-clear-in-editor)
  ;; Set immediately if we're already past init (e.g. Elpaca deferred load).
  (when (not (display-graphic-p))
    (rock/kitty-set-in-editor))

  ;; meow-esc-mode wraps input-decode-map's ESC entry with a menu-item
  ;; :filter, making ESC no longer a simple prefix key. When kkp's async
  ;; terminal-setup callback tries to define CSI sequences under ESC, it
  ;; fails with "starts with non-prefix key ESC". Fix: temporarily unwrap
  ;; meow-esc around kkp's keymap setup, then re-wrap so meow-esc sees
  ;; the full kkp keymaps.
  (defun rock/kkp--unwrap-meow-esc (orig-fn &rest args)
    "Temporarily disable meow-esc-mode around kkp terminal setup."
    (let ((meow-esc-was-active (bound-and-true-p meow-esc-mode)))
      (when meow-esc-was-active
        (meow-esc-mode -1))
      (apply orig-fn args)
      (when meow-esc-was-active
        (meow-esc-mode 1))))
  (advice-add 'kkp--terminal-setup :around #'rock/kkp--unwrap-meow-esc)

  (add-hook 'tty-setup-hook #'global-kkp-mode)
  ;; Enable immediately for the current terminal — tty-setup-hook already
  ;; fired before Elpaca loaded this package.
  (when (and (not (display-graphic-p))
             (terminal-parameter nil 'terminal-initted))
    (global-kkp-mode 1)))

(use-package xclip
  :if (not (display-graphic-p))
  :ensure t
  :setopt
  (xclip-method 'wl-copy)
  (xclip-program "wl-copy")
  :config
  (xclip-mode 1))

(use-package olivetti
  :ensure t
  :hook ((markdown-mode org-mode text-mode) . olivetti-mode)
  :custom
  (olivetti-body-width 140))

(use-package valign
  :ensure t
  :hook ((markdown-mode org-mode) . valign-mode))

;; (use-package shipit
;;   :ensure (:host github :repo "Daskeladden/shipit" :files ("lisp/*.el"))
;;   :after (magit marginalia)
;;   :config
;;   (shipit-init)
;;   :setopt
;;   (shipit-github-token (efs/lookup-password :host "api.github.com" :user "rockneurotiko"))
;;   ;; (shipit-use-svglib-icons t)              ; SVG icons (needs svg-lib)
;;   ;; (shipit-show-avatars t)                   ; show user avatars
;;   ;; (shipit-round-avatars t)                  ; round avatar images
;;   (shipit-notifications-enabled t)          ; poll for notifications
;;   (shipit-notifications-poll-frequency 300) ; poll interval (seconds)
;;   (shipit-render-markdown t)                ; render markdown in descriptions
;;   )

;; (use-package ewm
;;   :custom
;;   (ewm-output-config '(("eDP-1" :width 2560 :height 1600)))
;;   :bind (:map ewm-mode-map
;;          ("s-d" . consult-buffer)))

;; websocket is required
(use-package websocket
  :ensure t)

;; EXTERNAL settings except meow

(when (rock/feature-p "org")
  (require 'org-settings))

(require 'treesit-settings)

(require 'modeline-settings)

(when (rock/feature-p "lsp")
  (require 'eglot-settings))

(when (rock/feature-p "ai")
  (require 'agent-settings))

(put 'downcase-region 'disabled nil)
(put 'upcase-region 'disabled nil)
