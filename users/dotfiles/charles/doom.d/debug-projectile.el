;;; debug-projectile.el --- Capture Projectile's prefixless dirconfig warning -*- lexical-binding: t; -*-
;;
;; Temporary. Projectile once warned that a .projectile file held the XML of
;; a .project file, and the file was gone moments later. This saves the file
;; and its context at the moment of the warning. Delete this file and its
;; `load!' in config.el once the cause is known.
;; Must load under `emacs -Q': no Doom macros here.

(require 'projectile)

(defvar +projectile-debug-dir nil
  "Directory for the saved files. nil means projectile-dirconfig-debug/
in `doom-state-dir', or in `user-emacs-directory' outside Doom.")

(defun +projectile-debug-prefixless-a (project-root cfg)
  "Before Projectile warns about prefixless entries, save the file and context.
Runs as :before advice on `projectile--maybe-warn-prefixless-entries', with
the same condition, so it saves once per root. Return the save directory."
  (when (and projectile-warn-on-prefixless-dirconfig-lines
             cfg
             (projectile-dirconfig-prefixless-ignore cfg)
             (not (gethash project-root projectile--prefixless-dirconfig-warned-projects)))
    (let* ((base (or +projectile-debug-dir
                     (expand-file-name "projectile-dirconfig-debug/"
                                       (if (boundp 'doom-state-dir) doom-state-dir user-emacs-directory))))
           (dir (file-name-as-directory
                 (expand-file-name (format-time-string "%Y%m%dT%H%M%S.%3N") base)))
           (file (expand-file-name projectile-dirconfig-file project-root))
           (dot-project (expand-file-name ".project" project-root)))
      (make-directory dir t)
      (when (file-exists-p file) (copy-file file (expand-file-name "dirconfig" dir) t t))
      (when (file-exists-p dot-project) (copy-file dot-project (expand-file-name "dot-project" dir) t t))
      (with-temp-file (expand-file-name "report.el" dir)
        (let ((print-length nil) (print-level nil))
          (pp `((time . ,(format-time-string "%F %T.%N"))
                (project-root . ,project-root)
                (projectile-dirconfig-file . ,projectile-dirconfig-file)
                (file . ,file)
                (file-exists . ,(file-exists-p file))
                (file-truename . ,(file-truename file))
                (file-attributes . ,(file-attributes file 'string))
                (prefixless . ,(projectile-dirconfig-prefixless-ignore cfg))
                (cache-entry . ,(gethash project-root projectile--dirconfig-cache))
                (buffer . ,(buffer-name))
                (buffer-file . ,buffer-file-name)
                (default-directory . ,default-directory)
                (root-files . ,(ignore-errors (directory-files project-root nil nil t))))
              (current-buffer)))
        (insert "\n;; Backtrace:\n" (with-output-to-string (backtrace))))
      (message "Projectile dirconfig debug: saved %s" dir)
      dir)))

(advice-add 'projectile--maybe-warn-prefixless-entries :before #'+projectile-debug-prefixless-a)

(provide 'debug-projectile)
;;; debug-projectile.el ends here
