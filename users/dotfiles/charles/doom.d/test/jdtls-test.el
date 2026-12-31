;;; test/jdtls-test.el --- Tests for jdtls.el -*- lexical-binding: t; -*-
;; Run: emacs -Q --batch -L . -l test/jdtls-test.el -f ert-run-tests-batch-and-exit
(require 'ert)
(require 'jdtls)

(defconst jdtls-test-info
  '(:lombok "/c/lombok.jar" :lombokUnresolved nil :unresolved nil
    :deps ((:coordinate "a:x" :version "1" :source "default" :worktree "/w/x" :build "/w/x/java" :exists t)
           (:coordinate "a:y" :version "2" :source "default" :worktree "/w/y" :build "/w/y" :exists nil)
           (:coordinate "a:z" :version "3" :source "none" :worktree nil :build nil :exists nil)
           (:coordinate "a:o" :version "4" :source "override" :worktree "/o" :build "/o" :exists nil))))

(defun jdtls-test--get (plist &rest keys)
  (dolist (k keys plist) (setq plist (plist-get plist k))))

(ert-deftest jdtls-test-data-directory ()
  (let ((process-environment (cons "XDG_STATE_HOME=/s" process-environment)))
    (should (equal (+jdtls-data-directory "/p/app/" "app")
                   (concat "/s/jdtls/app-" (substring (secure-hash 'sha1 "/p/app") 0 8))))))

(ert-deftest jdtls-test-data-directory-spaces ()
  (let ((process-environment (cons "XDG_STATE_HOME=/s" process-environment)))
    (should (string-prefix-p "/s/jdtls/my app-" (+jdtls-data-directory "/p/my app" "my app")))))

(ert-deftest jdtls-test-data-directory-default-state ()
  (let ((process-environment (cons "XDG_STATE_HOME" process-environment)))
    (should (string-prefix-p (expand-file-name "~/.local/state/jdtls/app-")
                             (+jdtls-data-directory "/p/app" "app")))))

(ert-deftest jdtls-test-command ()
  (should (equal (+jdtls-command jdtls-test-info "/d")
                 '("jdtls" "--jvm-arg=-javaagent:/c/lombok.jar" "-data" "/d")))
  (should (equal (+jdtls-command nil "/d") '("jdtls" "-data" "/d"))))

(ert-deftest jdtls-test-include-build-args ()
  (should (equal (+jdtls-include-build-args jdtls-test-info) '("--include-build" "/w/x/java")))
  (should (equal (+jdtls-include-build-args nil) nil)))

(ert-deftest jdtls-test-settings-merge ()
  (let ((s (+jdtls-settings '(:java (:import (:gradle (:arguments ["--info"])) :format (:enabled :json-false)))
                            jdtls-test-info "/jdk")))
    (should (equal (jdtls-test--get s :java :import :gradle :arguments)
                   ["--info" "--include-build" "/w/x/java"]))
    (should (equal (jdtls-test--get s :java :import :gradle :java :home) "/jdk"))
    (should (equal (jdtls-test--get s :java :format) '(:enabled :json-false)))))

(ert-deftest jdtls-test-settings-fallback ()
  (let ((s (+jdtls-settings nil nil "/jdk")))
    (should (equal (jdtls-test--get s :java :import :gradle :arguments) []))
    (should (equal (jdtls-test--get s :java :import :gradle :java :home) "/jdk"))))

(ert-deftest jdtls-test-missing ()
  (should (equal (mapcar (lambda (d) (plist-get d :coordinate)) (+jdtls-missing-default-deps jdtls-test-info))
                 '("a:y")))
  (should (equal (mapcar (lambda (d) (plist-get d :coordinate)) (+jdtls-missing-override-deps jdtls-test-info))
                 '("a:o"))))

(ert-deftest jdtls-test-extra-settings-safe ()
  (should (funcall (get '+jdtls-extra-settings 'safe-local-variable) '(:java (:x 1))))
  (should-not (funcall (get '+jdtls-extra-settings 'safe-local-variable) (lambda () 1))))

(ert-deftest jdtls-test-run-info-bad-output ()
  "Output that is not JSON signals `+jdtls-info-error', so the fallback runs."
  (let* ((bin (make-temp-file "jdtls-bin" t))
         (exec-path (cons bin exec-path)))
    (unwind-protect
        (progn
          (with-temp-file (expand-file-name "jdtls-info" bin) (insert "#!/bin/sh\necho\n"))
          (set-file-modes (expand-file-name "jdtls-info" bin) #o755)
          (should-error (+jdtls--run-info temporary-file-directory) :type '+jdtls-info-error))
      (delete-directory bin t))))

;;; Background --create

(defmacro jdtls-test--with-fake-info (script &rest body)
  "Run BODY with a fake jdtls-info on `exec-path' that runs SCRIPT (sh).
BIN is bound to its directory, and LOG to a log file inside it."
  (declare (indent 1))
  `(let* ((bin (make-temp-file "jdtls-bin" t))
          (log (expand-file-name "log" bin))
          (exec-path (cons bin exec-path))
          (+jdtls--creating (make-hash-table :test 'equal)))
     (unwind-protect
         (progn
           (with-temp-file (expand-file-name "jdtls-info" bin)
             (insert "#!/bin/sh\nlog=" log "\n" ,script))
           (set-file-modes (expand-file-name "jdtls-info" bin) #o755)
           ,@body)
       (delete-directory bin t))))

(defun jdtls-test--wait (proc)
  (while (or (process-live-p proc) (gethash (process-get proc :jdtls-dir) +jdtls--creating))
    (accept-process-output nil 0.05)))

(ert-deftest jdtls-test-create-async-success ()
  "A successful create starts Eglot once in the buffer, with prompts allowed."
  (jdtls-test--with-fake-info
      "echo \"$* GTP=$GIT_TERMINAL_PROMPT SSH=$GIT_SSH_COMMAND\" > $log\n"
    (let (starts)
      (cl-letf (((symbol-function '+jdtls--start-eglot)
                 (lambda () (push (list (current-buffer) +jdtls--no-create) starts))))
        (with-temp-buffer
          (let ((proc (+jdtls--create-async bin (current-buffer))))
            (should (gethash bin +jdtls--creating))
            (jdtls-test--wait proc)
            (should (equal starts (list (list (current-buffer) nil))))
            (should-not (gethash bin +jdtls--creating))
            (let ((line (with-temp-buffer (insert-file-contents log) (buffer-string))))
              (should (string-match-p (concat "^--create " (regexp-quote (expand-file-name bin))) line))
              (should (string-match-p "GTP=0" line))
              (should (string-match-p "BatchMode=yes" line)))))))))

(ert-deftest jdtls-test-create-async-failure ()
  "A failed create shows its output and starts Eglot without the create prompt."
  (jdtls-test--with-fake-info "echo boom >&2\nexit 1\n"
    (let (starts)
      (cl-letf (((symbol-function '+jdtls--start-eglot)
                 (lambda () (push +jdtls--no-create starts)))
                ((symbol-function 'display-warning) #'ignore))
        (with-temp-buffer
          (jdtls-test--wait (+jdtls--create-async bin (current-buffer)))
          (should (equal starts '(t)))
          (should (string-match-p "boom" (with-current-buffer "*jdtls-info*" (buffer-string)))))))))

(ert-deftest jdtls-test-create-async-running ()
  "A second create for the same directory while one runs is refused."
  (jdtls-test--with-fake-info "sleep 0.5\n"
    (cl-letf (((symbol-function '+jdtls--start-eglot) #'ignore))
      (with-temp-buffer
        (let ((proc (+jdtls--create-async bin (current-buffer))))
          (should-error (+jdtls--create-async bin (current-buffer)) :type 'user-error)
          ;; Another buffer of the same project gets no second create prompt.
          (cl-letf (((symbol-function '+jdtls--run-info)
                     (lambda (&rest _) '(:deps ((:coordinate "a:y" :version "2" :source "default"
                                                 :worktree "/w/y" :build "/w/y" :exists nil)))))
                    ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Prompted"))))
            (let ((default-directory (file-name-as-directory bin)))
              (should-error (+jdtls--info-for-buffer bin) :type 'user-error)))
          (jdtls-test--wait proc))))))

(ert-deftest jdtls-test-info-for-buffer-create-in-background ()
  "Yes to the create prompt starts the background create and does not start JDT.ls now."
  (let ((info '(:deps ((:coordinate "a:y" :version "2" :source "default" :worktree "/w/y" :build "/w/y" :exists nil))))
        created)
    (cl-letf (((symbol-function '+jdtls--run-info) (lambda (&rest _) info))
              ((symbol-function 'y-or-n-p) (lambda (&rest _) t))
              ((symbol-function '+jdtls--create-async) (lambda (dir buf) (push (list dir buf) created))))
      (with-temp-buffer
        (let ((default-directory temporary-file-directory))
          (should-error (+jdtls--info-for-buffer "/r/") :type 'user-error)
          (should (equal created (list (list "/r/" (current-buffer))))))))))

(ert-deftest jdtls-test-info-for-buffer-no-create ()
  "With `+jdtls--no-create', missing worktrees only warn."
  (let ((info '(:deps ((:coordinate "a:y" :version "2" :source "default" :worktree "/w/y" :build "/w/y" :exists nil))))
        (+jdtls--no-create t))
    (cl-letf (((symbol-function '+jdtls--run-info) (lambda (&rest _) info))
              ((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Prompted")))
              ((symbol-function 'display-warning) #'ignore))
      (let ((default-directory temporary-file-directory))
        (should (equal (+jdtls--info-for-buffer "/r/") info))))))

(ert-deftest jdtls-test-info-for-buffer-quit-cancels ()
  "Quitting the create prompt cancels the start: no create, no decline warning."
  (let ((info '(:deps ((:coordinate "a:y" :version "2" :source "default" :worktree "/w/y" :build "/w/y" :exists nil))))
        created warned)
    (cl-letf (((symbol-function '+jdtls--run-info) (lambda (&rest _) info))
              ((symbol-function 'y-or-n-p) (lambda (&rest _) (signal 'quit nil)))
              ((symbol-function '+jdtls--create-async) (lambda (&rest _) (setq created t)))
              ((symbol-function 'display-warning) (lambda (&rest _) (setq warned t))))
      (let ((default-directory temporary-file-directory))
        (should (equal (cadr (should-error (+jdtls--info-for-buffer "/r/") :type 'user-error))
                       "JDT.ls not started"))
        (should-not created)
        (should-not warned)))))

(ert-deftest jdtls-test-info-for-buffer-quit-fallback-cancels ()
  "Quitting the fallback prompt after a jdtls-info failure also cancels the start."
  (cl-letf (((symbol-function '+jdtls--run-info) (lambda (&rest _) (signal '+jdtls-info-error '("boom"))))
            ((symbol-function '+jdtls--show-error) #'ignore)
            ((symbol-function 'y-or-n-p) (lambda (&rest _) (signal 'quit nil))))
    (let ((default-directory temporary-file-directory))
      (should (equal (cadr (should-error (+jdtls--info-for-buffer "/r/") :type 'user-error))
                     "JDT.ls not started")))))

;;; Workspace folders

(ert-deftest jdtls-test-workspace-folder-dirs ()
  "The root plus each dependency build that exists, default or override."
  (should (equal (+jdtls-workspace-folder-dirs "/r/" jdtls-test-info) '("/r/" "/w/x/java")))
  (should (equal (+jdtls-workspace-folder-dirs "/r/" nil) '("/r/"))))

(ert-deftest jdtls-test-initialization-options-folders ()
  "JDT.ls reads its root paths only from initializationOptions.workspaceFolders."
  (require 'eglot)
  (cl-letf (((symbol-function 'eglot--workspace-configuration-plist) (lambda (_) '(:java (:x 1))))
            ((symbol-function 'eglot-workspace-folders)
             (lambda (_) [(:uri "file:///r" :name "/r") (:uri "file:///w/x/java" :name "/w/x/java")])))
    (should (equal (+jdtls--initialization-options 'server)
                   '(:settings (:java (:x 1)) :workspaceFolders ["file:///r" "file:///w/x/java"])))))

;;; Import status

(ert-deftest jdtls-test-import-status-summary ()
  "Ready only after ServiceReady with no progress task still running."
  (should (equal (+jdtls--import-status-summary '("ServiceReady" . "ServiceReady") nil)
                 '(t . "JDT.ls import finished (ServiceReady); no tasks running")))
  (should (equal (+jdtls--import-status-summary
                  '("ServiceReady" . "ServiceReady")
                  '((eglot--mode-line-reporter "t1" "Synchronizing projects" "scoreboard-api" 40)
                    (eglot--mode-line-reporter "t2" "Building" "done" 100)))
                 '(nil . "JDT.ls import finished (ServiceReady); running: Synchronizing projects scoreboard-api 40%")))
  ;; JDT.ls repeats the title and the percentage inside the message.
  (should (equal (+jdtls--import-status-summary
                  '("ServiceReady" . "ServiceReady")
                  '((eglot--mode-line-reporter "t3" "Building" "Building - 9% (Found 2 errors)" 9)))
                 '(nil . "JDT.ls import finished (ServiceReady); running: Building - 9% (Found 2 errors)")))
  (should (equal (+jdtls--import-status-summary '("Starting" . "Init...") nil)
                 '(nil . "JDT.ls import not finished (Starting: Init...); no tasks running")))
  (should (equal (+jdtls--import-status-summary nil nil)
                 '(nil . "JDT.ls import not finished (no status yet); no tasks running"))))

(ert-deftest jdtls-test-reset-data-does-not-remember-project ()
  "`+jdtls-reset-data' must not make project.el write its project list."
  (let (args)
    (cl-letf (((symbol-function 'project-current)
               (lambda (&rest a) (setq args a) '(transient . "/r/")))
              ((symbol-function 'project-root) (lambda (_) "/r/"))
              ((symbol-function 'project-name) (lambda (_) "r"))
              ((symbol-function '+jdtls-restart) #'ignore))
      (+jdtls-reset-data)
      (should-not (car args)))))

;;; Log and mode line

(ert-deftest jdtls-test-command-data-dir ()
  "The data directory is the argument after -data in the server command."
  (should (equal (+jdtls--command-data-dir '("jdtls" "--jvm-arg=-javaagent:/l.jar" "-data" "/s/jdtls/x"))
                 "/s/jdtls/x"))
  (should-not (+jdtls--command-data-dir '("jdtls"))))

(ert-deftest jdtls-test-server-class-defined-on-load ()
  "Loading jdtls.el alone defines the server class (checked in a fresh Emacs)."
  (let ((dir (file-name-directory (locate-library "jdtls"))))
    (should (equal (with-output-to-string
                     (call-process (expand-file-name invocation-name invocation-directory) nil standard-output nil
                                   "-Q" "--batch" "-L" dir "--eval"
                                   "(progn (require 'jdtls) (princ (if (find-class '+jdtls-server nil) \"yes\" \"no\")))"))
                   "yes"))))
(ert-deftest jdtls-test-mode-line-text ()
  "The mode line names every running JDT.ls activity, and shows nothing when idle."
  (should-not (+jdtls--mode-line-text '("ServiceReady" . "ServiceReady") nil))
  (should-not (+jdtls--mode-line-text '("ServiceReady" . "ServiceReady")
                                      '((eglot--mode-line-reporter "t" "Building" "done" 100))))
  (should (equal (+jdtls--mode-line-text '("Starting" . "Init...") nil) "JDT.ls importing"))
  (should (equal (+jdtls--mode-line-text nil nil) "JDT.ls importing"))
  (should (equal (+jdtls--mode-line-text '("Error" . "x") nil) "JDT.ls error"))
  ;; After ServiceReady, the first word of the running task title, without "...".
  (should (equal (+jdtls--mode-line-text '("ServiceReady" . "ServiceReady")
                                         '((eglot--mode-line-reporter "t" "Synchronize Gradle projects with workspace" "s" 5)))
                 "JDT.ls synchronize"))
  (should (equal (+jdtls--mode-line-text '("ServiceReady" . "ServiceReady")
                                         '((eglot--mode-line-reporter "t" "Searching..." "80% 106 files" 80)))
                 "JDT.ls searching"))
  ;; More than one task: the first title and a count of the others.
  (should (equal (+jdtls--mode-line-text '("ServiceReady" . "ServiceReady")
                                         '((eglot--mode-line-reporter "a" "Building" "b" 10)
                                           (eglot--mode-line-reporter "b" "Synchronizing projects" "s" 40)
                                           (eglot--mode-line-reporter "c" "Done" "d" 100)))
                 "JDT.ls building +1")))
