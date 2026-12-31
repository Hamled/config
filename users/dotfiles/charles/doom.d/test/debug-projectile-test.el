;;; test/debug-projectile-test.el --- Tests for debug-projectile.el -*- lexical-binding: t; -*-
;; Run: emacs -Q --batch -L . -L <straight>/repos/projectile -l test/debug-projectile-test.el -f ert-run-tests-batch-and-exit
(require 'ert)
(require 'projectile)
(require 'debug-projectile)

(defmacro debug-projectile-test--with-root (contents &rest body)
  "Run BODY with `root' a temp dir whose .projectile holds CONTENTS, and `out' the debug dir."
  (declare (indent 1))
  `(let* ((root (file-name-as-directory (make-temp-file "dp-root" t)))
          (out (file-name-as-directory (make-temp-file "dp-out" t)))
          (+projectile-debug-dir out)
          (projectile--prefixless-dirconfig-warned-projects (make-hash-table :test 'equal)))
     (unwind-protect
         (progn (with-temp-file (expand-file-name ".projectile" root) (insert ,contents))
                ,@body)
       (delete-directory root t)
       (delete-directory out t))))

(ert-deftest debug-projectile-saves-file-and-report ()
  (debug-projectile-test--with-root "<?xml version=\"1.0\"?>\n"
    (projectile-parse-dirconfig-file root)
    (let ((saved (directory-files out t "\\`[0-9]")))
      (should (= 1 (length saved)))
      (should (equal (with-temp-buffer (insert-file-contents (expand-file-name "dirconfig" (car saved)))
                                       (buffer-string))
                     "<?xml version=\"1.0\"?>\n"))
      (should (string-search root (with-temp-buffer
                                    (insert-file-contents (expand-file-name "report.el" (car saved)))
                                    (buffer-string)))))))

(ert-deftest debug-projectile-ignores-prefixed-files ()
  (debug-projectile-test--with-root "-build\n"
    (projectile-parse-dirconfig-file root)
    (should-not (directory-files out nil "\\`[0-9]"))))
