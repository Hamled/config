;;; jdtls.el --- JDT.ls setup from jdtls-info -*- lexical-binding: t; -*-
;;
;; Builds the JDT.ls command and workspace configuration from the JSON that
;; `jdtls-info' (config-devenv, on PATH through direnv) prints for a project.
;; Must load under `emacs -Q': no Doom macros here.

(require 'cl-lib)
(require 'subr-x)
;; Loads Eglot at startup (about 0.1 s under emacs -Q), so that the server
;; class and its methods are plain top-level definitions.
(require 'eglot)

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

(defun +jdtls-workspace-folder-dirs (root info)
  "Return the JDT.ls workspace folders: ROOT and the existing dep builds in INFO.
JDT.ls deletes Gradle projects outside its workspace folders on every start,
so the included builds must be workspace folders to survive a restart."
  (cons root (cl-loop for dep in (plist-get info :deps)
                      when (plist-get dep :exists) collect (plist-get dep :build))))

(defun +jdtls--import-status-summary (status reporters)
  "Return (READY . TEXT) for the last JDT.ls STATUS and Eglot progress REPORTERS.
STATUS is (TYPE . MESSAGE) from `language/status', or nil. JDT.ls sends
ServiceReady once the first import finishes. REPORTERS are the values of
`eglot--progress-reporters'. Only mode-line reporters below 100% count as
running."
  (let* ((type (car status))
         (running (cl-loop for pr in (+jdtls--running-reporters reporters)
                           collect (let ((title (nth 2 pr)) (msg (nth 3 pr)) (pct (nth 4 pr)))
                                     ;; JDT.ls repeats the title and percentage in the message.
                                     (string-join
                                      (delq nil (list (unless (and msg (string-prefix-p title msg)) title)
                                                      msg
                                                      (when (and pct (not (and msg (string-search "%" msg))))
                                                        (format "%s%%" pct))))
                                      " "))))
         (ready (and (equal type "ServiceReady") (null running))))
    (cons ready
          (format "JDT.ls import %s (%s); %s"
                  (if (equal type "ServiceReady") "finished" "not finished")
                  (cond ((null status) "no status yet")
                        ((equal type (cdr status)) type)
                        (t (format "%s: %s" type (cdr status))))
                  (if running (concat "running: " (string-join running ", ")) "no tasks running")))))

(defun +jdtls--running-reporters (reporters)
  "Return the Eglot mode-line REPORTERS below 100%."
  (cl-remove-if-not (lambda (pr) (and (eq (car-safe pr) 'eglot--mode-line-reporter)
                                      (not (eql (nth 4 pr) 100))))
                    reporters))

(defun +jdtls--mode-line-text (status reporters)
  "Return the mode-line text for JDT.ls STATUS and REPORTERS, or nil when idle.
STATUS is (TYPE . MESSAGE) from `language/status', or nil. REPORTERS are the
values of `eglot--progress-reporters'."
  (let ((running (+jdtls--running-reporters reporters)))
    (pcase (car status)
      ("Error" "JDT.ls error")
      ("ServiceReady"
       (when running
         (concat "JDT.ls " (downcase (string-remove-suffix
                                      "..." (car (split-string (or (nth 2 (car running)) "busy")))))
                 (when (cdr running) (format " +%d" (length (cdr running)))))))
      (_ "JDT.ls importing"))))

(defun +jdtls--command-data-dir (command)
  "Return the argument after -data in the JDT.ls COMMAND list."
  (cadr (member "-data" command)))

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

;;; Eglot integration

(define-error '+jdtls-info-error "jdtls-info failed")

(defclass +jdtls-server (eglot-lsp-server)
  ((status :initform nil :accessor +jdtls-server-status
           :documentation "Last `language/status' from JDT.ls, as (TYPE . MESSAGE)."))
  :documentation "JDT.ls started by `+jdtls-contact'.")

(cl-defmethod eglot-handle-notification
  ((server +jdtls-server) (_method (eql language/status)) &key type message &allow-other-keys)
  "Remember the last JDT.ls status, for `+jdtls-import-status' and the mode line."
  (setf (+jdtls-server-status server) (cons type message))
  (force-mode-line-update t))

(defvar +jdtls--projects (make-hash-table :test 'equal)
  "Project root -> (INFO . JAVA-HOME), filled when JDT.ls starts.
The workspace configuration function runs in a temp buffer without the
direnv environment, so it reads these values from here.")

(defun +jdtls--run-info (dir)
  "Run jdtls-info for DIR with the current buffer's environment and return INFO.
Signal `+jdtls-info-error' with stderr on failure."
  (let ((env process-environment)
        (path exec-path)
        (err (make-temp-file "jdtls-info-err")))
    (unwind-protect
        (with-temp-buffer
          (setq-local process-environment env
                      exec-path path
                      default-directory (file-name-as-directory dir))
          (if (eql 0 (call-process "jdtls-info" nil (list t err) nil (expand-file-name dir)))
              (progn (goto-char (point-min))
                     (condition-case e
                         (json-parse-buffer :object-type 'plist :array-type 'list
                                            :null-object nil :false-object nil)
                       (json-error
                        (signal '+jdtls-info-error
                                (list (format "jdtls-info printed output that is not JSON: %S\n%s"
                                              e (buffer-string)))))))
            (signal '+jdtls-info-error
                    (list (with-temp-buffer (insert-file-contents err) (buffer-string))))))
      (delete-file err))))

(defun +jdtls--show-error (text)
  (with-current-buffer (get-buffer-create "*jdtls-info*")
    (let ((inhibit-read-only t)) (erase-buffer) (insert text))
    (display-buffer (current-buffer))))

(defun +jdtls--dep-names (deps)
  (mapconcat (lambda (d) (format "%s@%s" (plist-get d :coordinate) (plist-get d :version))) deps ", "))

(defun +jdtls--ask (prompt)
  "Ask PROMPT with `y-or-n-p'. Quitting cancels the Eglot start.
`inhibit-quit' is bound to nil, because `eglot-ensure' starts servers from
`post-command-hook', where quitting is inhibited."
  (condition-case nil
      (let ((inhibit-quit nil)) (y-or-n-p prompt))
    (quit (user-error "JDT.ls not started"))))

(defvar +jdtls--no-create nil
  "Non-nil means do not offer to create missing worktrees.
Bound after a failed background create, so that the start does not ask again.")

(defvar +jdtls--creating (make-hash-table :test 'equal)
  "Gradle directory -> running `jdtls-info --create' process.")

(defun +jdtls--check-not-creating (dir)
  "Signal `user-error' if a background create for DIR is still running."
  (when (process-live-p (gethash dir +jdtls--creating))
    (user-error "jdtls-info: still creating dependency worktrees for %s; JDT.ls starts when that finishes" dir)))

(defun +jdtls--start-eglot ()
  "Start Eglot for the current buffer, as `+jdtls-restart' does."
  (apply #'eglot (eglot--guess-contact)))

(defun +jdtls--create-finished (proc dir buffer)
  "Handle the end of the `jdtls-info --create' PROC for DIR, started from BUFFER.
On success, start Eglot in BUFFER. On failure, show the output and start
Eglot without the missing worktrees."
  (let ((ok (eql 0 (process-exit-status proc)))
        (out (process-buffer proc)))
    (unwind-protect
        (if ok
            (message "jdtls-info: dependency worktrees created, starting JDT.ls")
          (+jdtls--show-error (with-current-buffer out (buffer-string)))
          (display-warning 'jdtls "Creating dependency worktrees failed, see *jdtls-info*. Starting JDT.ls without them."))
      (kill-buffer out)
      (remhash dir +jdtls--creating))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (let ((+jdtls--no-create (not ok)))
          (condition-case e (+jdtls--start-eglot)
            (error (display-warning 'jdtls (error-message-string e)))))))))

(defun +jdtls--create-async (dir buffer)
  "Run `jdtls-info --create' for DIR in the background, then start Eglot.
Eglot starts in BUFFER, with BUFFER's environment. Git may not prompt, so a
fetch that needs a password fails instead of waiting. Return the process."
  (+jdtls--check-not-creating dir)
  (let ((proc (with-current-buffer buffer
                (let ((process-environment
                       (append '("GIT_TERMINAL_PROMPT=0" "GIT_SSH_COMMAND=ssh -o BatchMode=yes")
                               process-environment))
                      (default-directory (file-name-as-directory dir)))
                  (make-process
                   :name "jdtls-info-create" :noquery t
                   :buffer (generate-new-buffer " *jdtls-info-create*")
                   :command (list "jdtls-info" "--create" (expand-file-name dir))
                   :sentinel (lambda (proc _event)
                               (unless (process-live-p proc)
                                 (+jdtls--create-finished proc dir buffer))))))))
    (process-put proc :jdtls-dir dir)
    (puthash dir proc +jdtls--creating)
    (message "jdtls-info: creating dependency worktrees in the background...")
    proc))

(defun +jdtls--info-for-buffer (root)
  "Return INFO for the current buffer's Gradle project under ROOT, nil in the fallback.
Asks before creating worktrees and before the fallback start."
  (let* ((dir (or (locate-dominating-file default-directory "gradlew") root))
         (_ (+jdtls--check-not-creating dir))
         (info (condition-case e
                   (progn (message "jdtls-info: querying Gradle...")
                          (+jdtls--run-info dir))
                 (+jdtls-info-error
                  (+jdtls--show-error (cadr e))
                  (unless (+jdtls--ask "jdtls-info failed. Start JDT.ls without Lombok and included builds? ")
                    (user-error "JDT.ls not started"))
                  nil))))
    (when-let* ((missing (+jdtls-missing-default-deps info)))
      (if (and (not +jdtls--no-create)
               (+jdtls--ask (format "Create dependency worktrees for %s? " (+jdtls--dep-names missing))))
          (progn (+jdtls--create-async dir (current-buffer))
                 (user-error "jdtls-info: creating dependency worktrees; JDT.ls starts when that finishes"))
        (display-warning 'jdtls (format "No included build for missing worktrees: %s" (+jdtls--dep-names missing)))))
    (when-let* ((missing (+jdtls-missing-override-deps info)))
      (display-warning 'jdtls (format "Override paths do not exist: %s"
                                      (mapconcat (lambda (d) (plist-get d :worktree)) missing ", "))))
    (when (plist-get info :lombokUnresolved)
      (display-warning 'jdtls "The Lombok jar is not downloaded yet. Run Gradle online once, then reconnect."))
    (when-let* ((unresolved (plist-get info :unresolved)))
      (display-warning 'jdtls (format "Not downloaded yet, no included build: %s. Run Gradle online once, then reconnect."
                                      (string-join unresolved ", "))))
    info))

(defun +jdtls--initialization-options (server)
  ;; With the settings here, the first Gradle import already has the included
  ;; builds. Without them, JDT.ls imports once, then again after
  ;; didChangeConfiguration (tested with JDT.ls 1.63.0 on 2026-12-30).
  ;; JDT.ls takes its root paths from :workspaceFolders here, else rootUri. It
  ;; ignores the LSP workspaceFolders field (BaseInitHandler, JDT.ls 1.63.0).
  (list :settings (eglot--workspace-configuration-plist server)
        :workspaceFolders (vconcat (mapcar (lambda (f) (plist-get f :uri))
                                           (eglot-workspace-folders server)))))

(defun +jdtls-contact (_interactive project)
  "Eglot contact function for JDT.ls in PROJECT."
  (let* ((root (expand-file-name (project-root project)))
         (data-dir (+jdtls-data-directory root (project-name project)))
         (info (and (executable-find "jdtls-info") (+jdtls--info-for-buffer root))))
    (puthash root (cons info (getenv "JAVA_HOME")) +jdtls--projects)
    `(+jdtls-server ,@(+jdtls-command info data-dir) :initializationOptions +jdtls--initialization-options)))

(defun +jdtls-workspace-configuration (server)
  "Default `eglot-workspace-configuration': generated settings for JDT.ls servers."
  (when (cl-intersection '(java-mode java-ts-mode) (eglot--major-modes server))
    (let ((entry (gethash (expand-file-name (project-root (eglot--project server))) +jdtls--projects)))
      (+jdtls-settings +jdtls-extra-settings (car entry) (cdr entry)))))

(defun +jdtls-restart (&optional before-start)
  "Stop JDT.ls for this project and start it with a new jdtls-info result.
Use this after a change to `.jdtls-deps.overrides': `eglot-reconnect' reuses
the old command and settings. Call BEFORE-START, if non-nil, between the two."
  (interactive)
  (when-let* ((server (eglot-current-server))) (eglot-shutdown server))
  (when before-start (funcall before-start))
  (apply #'eglot (eglot--guess-contact)))

(defun +jdtls-reset-data ()
  "Stop JDT.ls for this project, delete its data directory, and start it again."
  (interactive)
  (let* ((project (or (project-current) (user-error "No project for this buffer")))
         (dir (+jdtls-data-directory (project-root project) (project-name project))))
    (+jdtls-restart (lambda ()
                      (when (and (file-directory-p dir) (y-or-n-p (format "Delete %s? " dir)))
                        (delete-directory dir t))))))

(defun +jdtls-import-status ()
  "Show whether JDT.ls finished importing this buffer's project.
Return non-nil when the import finished and no JDT.ls task is running.
The mode line shows a short form of this, see `+jdtls-mode-line'."
  (interactive)
  (let* ((server (eglot-current-server))
         (summary (cond ((null server) '(nil . "No Eglot server for this buffer"))
                        ((not (object-of-class-p server '+jdtls-server))
                         '(nil . "This buffer's Eglot server was not started by +jdtls-contact"))
                        (t (+jdtls--import-status-summary
                            (+jdtls-server-status server)
                            (hash-table-values (eglot--progress-reporters server)))))))
    (message "%s" (cdr summary))
    (car summary)))

(defun eglot-jdtls-project-config-update (server)
  "Send a signal to SERVER to update the Java project configuration.
When called interactively, use the currently active server"
  (interactive (list (eglot--current-server-or-lose)))
  (jsonrpc-notify server :java/projectConfigurationsUpdate
                  (list :identifiers (eglot--TextDocumentIdentifier))))

(defun +jdtls--extend-to-xref-h ()
  "Let dependency files reached by go-to-definition use this JDT.ls server.
Without it, Eglot starts a second JDT.ls for the dependency worktree."
  (setq-local eglot-extend-to-xref t))
(add-hook 'java-mode-hook #'+jdtls--extend-to-xref-h)
(add-hook 'java-ts-mode-hook #'+jdtls--extend-to-xref-h)

(defun +jdtls-open-log ()
  "Open the JDT.ls log (<data dir>/.metadata/.log) of this buffer's server."
  (interactive)
  (let* ((server (eglot--current-server-or-lose))
         (dir (or (+jdtls--command-data-dir (process-command (jsonrpc--process server)))
                  (user-error "This buffer's Eglot server has no -data argument")))
         (log (expand-file-name ".metadata/.log" dir)))
    (unless (file-exists-p log) (user-error "No JDT.ls log yet: %s" log))
    (find-file-read-only-other-window log)
    (auto-revert-tail-mode 1)))

(defun +jdtls-mode-line ()
  "Mode-line text: Eglot progress, and the running JDT.ls activity.
Doom's mode line hides Eglot's own indicator, which includes the progress."
  (when-let* (((eglot-managed-p))
              (server (eglot-current-server)))
    (let* ((progress (format-mode-line eglot-mode-line-progress nil nil (current-buffer)))
           (reporters (hash-table-values (eglot--progress-reporters server)))
           (text (and (object-of-class-p server '+jdtls-server)
                      (+jdtls--mode-line-text (+jdtls-server-status server) reporters)))
           (parts (delq nil (list (and text (propertize text 'face 'warning
                                                        'help-echo (lambda (&rest _)
                                                                     (cdr (+jdtls--import-status-summary
                                                                           (+jdtls-server-status server)
                                                                           (hash-table-values (eglot--progress-reporters server)))))))
                                  (and (not (string-empty-p progress)) progress)))))
      ;; The result is a mode-line construct, so escape the % in the progress.
      (and parts (string-replace "%" "%%" (concat (string-join parts " ") " "))))))

(cl-defmethod eglot-workspace-folders ((server +jdtls-server))
  "The project root and the existing dependency builds of SERVER."
  (let ((root (expand-file-name (project-root (eglot--project server)))))
    (vconcat (mapcar (lambda (dir) (list :uri (eglot-path-to-uri dir) :name (abbreviate-file-name dir)))
                     (+jdtls-workspace-folder-dirs root (car (gethash root +jdtls--projects)))))))

(setf (alist-get '(java-mode java-ts-mode) eglot-server-programs nil nil #'equal) #'+jdtls-contact)
(setq-default eglot-workspace-configuration #'+jdtls-workspace-configuration)
;; Not keyed on `eglot--managed-mode': doom-modeline deletes that entry.
(add-to-list 'mode-line-misc-info '(:eval (+jdtls-mode-line)))

(provide 'jdtls)
;;; jdtls.el ends here
