;;; jdtls.el --- JDT.ls setup from jdtls-info -*- lexical-binding: t; -*-
;;
;; Builds the JDT.ls command and workspace configuration from the JSON that
;; `jdtls-info' (config-devenv, on PATH through direnv) prints for a project.
;; Must load under `emacs -Q': no Doom macros here.

(require 'cl-lib)
(require 'subr-x)

(defvar-local +jdtls-extra-settings nil
  "Extra JDT.ls settings for this project, as a `:java ...' plist.
Set it in `.dir-locals.el'. Generated settings are merged on top.")
(put '+jdtls-extra-settings 'safe-local-variable
     (lambda (v) (and (listp v) (not (functionp v)))))

(defun +jdtls-data-directory (root name)
  "Return the JDT.ls data directory for project ROOT named NAME."
  (let ((state (or (getenv "XDG_STATE_HOME") (expand-file-name "~/.local/state")))
        (hash (substring (secure-hash 'sha1 (directory-file-name (expand-file-name root))) 0 8)))
    (expand-file-name (format "jdtls/%s-%s" name hash) state)))

(defun +jdtls-command (info data-dir)
  "Return the JDT.ls command for INFO (nil in the fallback) and DATA-DIR."
  (append '("jdtls")
          (when-let* ((lombok (plist-get info :lombok)))
            (list (concat "--jvm-arg=-javaagent:" lombok)))
          (list "-data" data-dir)))

(defun +jdtls-include-build-args (info)
  "Return the Gradle `--include-build' arguments for the existing deps in INFO."
  (cl-loop for dep in (plist-get info :deps)
           when (plist-get dep :exists)
           append (list "--include-build" (plist-get dep :build))))

(defun +jdtls--plist-p (v)
  (and (consp v) (keywordp (car v))))

(defun +jdtls--merge (a b)
  "Deep-merge plist B into plist A. B wins, except where both values are plists."
  (let ((out (copy-sequence a)))
    (cl-loop for (k v) on b by #'cddr
             do (setq out (plist-put out k (if (and (+jdtls--plist-p v) (+jdtls--plist-p (plist-get out k)))
                                               (+jdtls--merge (plist-get out k) v)
                                             v))))
    out))

(defun +jdtls--get-in (plist keys)
  (dolist (k keys plist) (setq plist (plist-get plist k))))

(defun +jdtls-settings (extra info java-home)
  "Merge EXTRA (dir-local settings) with settings generated from INFO and JAVA-HOME.
Generated `--include-build' arguments go after any arguments in EXTRA."
  (let ((args (vconcat (+jdtls--get-in extra '(:java :import :gradle :arguments))
                       (+jdtls-include-build-args info))))
    (+jdtls--merge extra `(:java (:import (:gradle (:arguments ,args :java (:home ,java-home))))))))

(defun +jdtls--missing (info source)
  (cl-remove-if-not (lambda (dep) (and (equal (plist-get dep :source) source)
                                       (not (plist-get dep :exists))))
                    (plist-get info :deps)))

(defun +jdtls-missing-default-deps (info)
  "Return the deps in INFO whose default worktree does not exist."
  (+jdtls--missing info "default"))

(defun +jdtls-missing-override-deps (info)
  "Return the deps in INFO whose override path does not exist."
  (+jdtls--missing info "override"))

(provide 'jdtls)
;;; jdtls.el ends here
