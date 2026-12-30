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
