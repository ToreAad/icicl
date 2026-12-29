(defpackage :icicl/tests
  (:use :cl :fiveam)
  (:local-nicknames (:rl :raclette) (:ui :raclette.ui))
  (:import-from :icicl #:nice-step #:tokenize #:token-lines
                #:form-bounds #:definitions #:definition-text #:search-index #:build-index
                #:find-qualified #:qualified-name #:format-bytes
                #:system-name-p #:short-name #:make-node #:merge-tree #:finish-tree
                #:rank-functions #:callers-in #:usage-name #:usage-self #:usage-total))
(in-package :icicl/tests)

(def-suite :icicl)
(in-suite :icicl)

(test steps-are-round
  (is (= 50 (nice-step 200)))
  (is (= 100 (nice-step 201)))
  (is (= 1 (nice-step 1))))

(test tokens-cover-the-text
  (let ((text "(defun f (x) \"a \\\" b\" #\\( ; c
 #| d |# :key 12)"))
    (is (equal text (format nil "~{~a~}" (mapcar #'cdr (tokenize text)))))
    (is (equal '(:string . "#\\(") (find "#\\(" (tokenize text) :key #'cdr :test #'equal)))))

(test lines-of-tokens-cover-the-text
  (let ((text (format nil "(defun f (x)~%  \"two~%lines\")~%")))
    (is (equal text (format nil "~{~{~a~}~^~%~}"
                            (map 'list (lambda (line) (mapcar #'first line))
                                 (token-lines text (find-package :icicl))))))
    (is (equal '(("nice-step" :text nice-step))
               (coerce (aref (token-lines "nice-step" (find-package :icicl)) 0) 'list)))))

(test long-lines-are-wrapped
  (flet ((wrap (columns &rest texts)
           (mapcar (lambda (line) (format nil "~{~a~}" (mapcar #'first line)))
                   (icicl::wrap-line (loop for text in texts collect (list text :text nil))
                                     columns))))
    (is (equal '("abc de") (wrap 6 "abc" " " "de")))
    (is (equal '("abc " "def") (wrap 5 "abc" " " "def")))
    (is (equal '("abcd" "ef") (wrap 4 "abcdef")))
    (is (equal '("") (wrap 4)))))

(test forms-are-found
  (let ((text "; one
(a) #| two |# (b :c)
"))
    (is (equal '("(a)" "(b :c)")
               (loop for (start . end) across (form-bounds text)
                     collect (string-trim '(#\Newline #\Space) (subseq text start end)))))))

(test source-of-a-function
  (let ((text (definition-text (first (definitions 'nice-step)))))
    (is (eql 0 (search "(defun nice-step" text)))))

(test source-of-a-library-function
  (let ((text (definition-text (first (definitions 'rl:measure-text)))))
    (is (eql 0 (search "(defun measure-text" text)))))

(test names-are-found
  (build-index)
  (is (eq 'rl:measure-text (first (search-index "measure-text" 5))))
  (is (eq 'nice-step (find-qualified (qualified-name 'nice-step)))))

(test bytes-are-for-people
  (is (equal "1.5 GB" (format-bytes (* 1536 1024 1024)))))

(test names-are-sorted-into-system-and-program
  (is-true (system-name-p "sb-kernel::two-arg-+"))
  (is-true (system-name-p "common-lisp:mapcar"))
  (is-true (system-name-p "foreign function memcpy"))
  (is-false (system-name-p "clonsol.runtime:pset"))
  (is-false (system-name-p "(flet sb-impl::body :in game::draw)"))
  (is (equal "(flet body :in draw)" (short-name "(flet sb-impl::body :in game::draw)")))
  (is (equal "(setf x)" (short-name "(common-lisp:setf game:x)"))))

(test trees-merge-and-rank
  (let ((root (make-node "all")))
    (merge-tree root '("all" 0 ("main" 0 ("f" 1 ("g" 2) ("f" 3)))))
    (merge-tree root '("all" 0 ("main" 0 ("f" 0 ("g" 5)))))
    (finish-tree root)
    (let ((ranked (rank-functions root)))
      (is (equal '(("g" 7 7) ("f" 4 11))
                 (loop for u in ranked
                       collect (list (usage-name u) (usage-self u) (usage-total u))))))
    (is (equal '(("f" . 7)) (callers-in root "g")))))

(test startup-frames-are-passed
  (let ((root (make-node "thread")))
    (merge-tree root '("thread" 0 ("sb-thread::run" 1 ("sb-impl::odd" 1)
                                   ("app::main" 0 ("app::work" 500)))))
    (finish-tree root)
    (multiple-value-bind (node passed) (icicl::essential root)
      (is (equal '("sb-thread::run") passed))
      (is-true (icicl::find-path node '("app::main" "app::work"))))))

(defun burn (seconds)
  (loop with end = (+ (get-internal-real-time) (* seconds internal-time-units-per-second))
        while (< (get-internal-real-time) end)
        sum (loop for i below 10000 sum (sqrt (float i)))))

(defun wait-until (test)
  (loop repeat 150 until (funcall test) do (sleep 0.1) finally (return (funcall test))))

(test a-slynk-server-can-be-profiled
  ;; This image profiles itself, but over a real connection.
  (let* ((port (slynk:create-server :port 0 :dont-close t))
         (work (bt:make-thread (lambda () (burn 14)) :name "burner"))
         (profile (icicl::start-profile port :cpu)))
    (unwind-protect
         (progn
           (is-true (wait-until (lambda () (> (length (icicl::profile-batches profile)) 3))))
           (is (null (icicl::profile-message profile)))
           (let ((names (mapcar #'usage-name
                                (rank-functions (icicl::profile-tree profile 60)))))
             (is-true (find "icicl/tests::burn" names :test #'equal)))
           (is (eql 0 (search "(defun burn" (icicl::frame-source profile "icicl/tests::burn")))))
      (icicl::stop-profile)
      (bt:join-thread work)
      (slynk:stop-server port))))

(test a-silent-port-is-explained
  (let ((profile (icicl::start-profile 1 :cpu)))
    (is-true (wait-until (lambda () (eq :failed (icicl::profile-status profile)))))
    (is-true (search "Nothing answers on port 1" (icicl::profile-message profile)))))

;;; The interface, drawn without a screen: see docs/testing.md of raclette.

(defvar *frame* 'icicl::frame "The function that draws a frame.")

(defun draw (window &rest frames)
  "Draw a frame of WINDOW after each list of events in FRAMES, and some more."
  (dolist (events (append frames '(() () ())))
    (apply #'rl:frame window *frame* events)))

(defun press (key) (list (list (list :key-down key)) (list (list :key-up key))))

(defun write-in (window text &optional (key :return))
  (apply #'draw window (list (list :text text)) (press key)))

(defun click (window x y)
  (draw window (list (list :mouse-move x y)) '((:mouse-down :left)) '((:mouse-up :left))))

(defun made-up-profile ()
  "A profile with one batch, of a program that is mostly in GAME::DRAW."
  (let ((profile (make-instance 'icicl::profile :mode :cpu :target (make-instance 'icicl::target))))
    (setf (icicl::profile-status profile) :stopped)
    (icicl::add-batch profile '(:mode :cpu :elapsed 1000 :count 100 :pause 5
                                :tree ("all" 0 ("main" 0 ("game::run" 0 ("game::draw" 90)
                                                          ("game::move" 10))))))
    profile))

(defun call-with-directory (function)
  "Call FUNCTION with a new directory, where icicl will also save by itself."
  (let ((directory (uiop:ensure-directory-pathname
                    (sb-posix:mkdtemp (uiop:native-namestring
                                       (merge-pathnames "icicl-XXXXXX" (uiop:temporary-directory))))))
        (before (uiop:getenv "XDG_DATA_HOME")))
    (unwind-protect
         (progn (setf (uiop:getenv "XDG_DATA_HOME") (uiop:native-namestring directory))
                (funcall function directory))
      (if before
          (setf (uiop:getenv "XDG_DATA_HOME") before)
          (sb-posix:unsetenv "XDG_DATA_HOME"))
      (uiop:delete-directory-tree directory :validate t))))

(defmacro with-directory ((directory) &body body)
  `(call-with-directory (lambda (,directory) (declare (ignorable ,directory)) ,@body)))

(defun write-text-file (path text)
  (with-open-file (out path :direction :output :if-exists :supersede :external-format :utf-8)
    (write-string text out))
  path)

(defun failure-of (function)
  "What the error says that FUNCTION ends with, or NIL."
  (handler-case (progn (funcall function) nil)
    (error (condition) (princ-to-string condition))))

(test a-saved-profile-is-the-same-when-opened
  (with-directory (directory)
    (let ((profile (made-up-profile)) (path (merge-pathnames "new/a.icicl" directory))
          (text (format nil "(defun draw ()~%  \"blåbær \\\" ~~a\")")))
      (icicl::add-batch profile (list :mode :cpu :elapsed 1001 :count 1 :pause 6
                                      :tree (list "all" 0 (list (coerce "a \"b\" λ" 'simple-string) 1))))
      (setf (icicl::target-name (icicl::profile-target profile)) "game, SBCL 2, process 3"
            (gethash "game::draw" (icicl::profile-sources profile))
            (icicl::make-listing :title "game.lisp, line 3" :text text)
            (gethash "game::move" (icicl::profile-sources profile)) :asking)
      ;; Twice: the second replaces the first.
      (icicl::save-profile profile path)
      (icicl::save-profile profile path)
      (is (= 1 (length (uiop:directory-files (uiop:pathname-directory-pathname path)))))
      (let ((opened (icicl::open-profile path)))
        (is (equalp (icicl::profile-batches profile) (icicl::profile-batches opened)))
        (is (equalp (icicl::profile-tree profile 60) (icicl::profile-tree opened 60)))
        (is (eq :cpu (icicl::profile-mode opened)))
        (is (eq :opened (icicl::profile-status opened)))
        (is (equal "game, SBCL 2, process 3"
                   (icicl::target-name (icicl::profile-target opened))))
        (is (equal text (icicl::listing-text (icicl::frame-listing opened "game::draw"))))
        (icicl::frame-listing opened "game::move")
        (is-true (wait-until (lambda () (null (icicl::frame-listing opened "game::move")))))))))

(test other-files-are-refused
  (with-directory (directory)
    (let ((path (merge-pathnames "a.icicl" directory)))
      (flet ((refusal (text)
               (write-text-file path text)
               (or (failure-of (lambda () (icicl::open-profile path))) "")))
        (is-true (search "not a profile" (refusal "")))
        (is-true (search "not a profile" (refusal "hello")))
        (is-true (search "another version" (refusal "(:icicl-profile 2)")))
        (is-true (search "damaged" (refusal "(:icicl-profile 1 :mode :cpu")))
        (is-true (search "damaged" (refusal "(:icicl-profile 1 :mode :cpu :saved #.(+ 1 2))")))
        (is-true (search "damaged" (refusal "(:icicl-profile 1 . 3)")))
        (dolist (tree '("(\"all\")" "(\"all\" 0 3)" "(\"all\" 0 . 3)" "(all 0)"))
          (is-true (search "damaged"
                           (refusal (format nil "(:icicl-profile 1 :mode :cpu :program \"p\" :saved 1 :sources () :batches ((:mode :cpu :elapsed 1 :count 1 :pause 1 :tree ~a)))" tree)))))))
    (is-true (search "cannot be read"
                     (failure-of (lambda ()
                                   (icicl::open-profile (merge-pathnames "none" directory))))))))

(defun archive-text (tree)
  "Text of a file with one batch, whose tree is the text TREE."
  (format nil "(:icicl-profile 1 :mode :cpu :program \"p\" :saved 1 :sources () :batches ((:mode :cpu :elapsed 1 :count 1 :pause 1 :tree ~a)))" tree))

(defun deep-tree (levels)
  "Text of a tree of calls LEVELS deep."
  (with-output-to-string (out)
    (loop repeat (1- levels) do (write-string "(\"f\" 0 " out))
    (write-string "(\"f\" 1)" out)
    (loop repeat (1- levels) do (write-char #\) out))))

(defun shared-tree (levels)
  "Text of a tree where both children at each level are the same list."
  (if (zerop levels)
      "(\"f\" 1)"
      (format nil "(\"f\" 0 #~d=~a #~:*~:*~d#)" levels (shared-tree (1- levels)))))

(test trees-that-cannot-be-walked-are-refused
  (with-directory (directory)
    (let ((path (merge-pathnames "a.icicl" directory)))
      (flet ((refusal (tree)
               (write-text-file path (archive-text tree))
               (or (failure-of (lambda () (icicl::open-profile path))) "")))
        ;; One that contains itself, one that takes 2^64 steps to walk, and two
        ;; that fill the stack of the reader.
        (is-true (search "damaged" (refusal "#1=(\"all\" 0 #1#)")))
        (is-true (search "damaged" (refusal (shared-tree 64))))
        (is-true (search "damaged" (refusal (deep-tree 1000000))))
        (is-true (search "damaged"
                         (refusal (format nil "(\"all\" ~a0)"
                                          (make-string 1000000 :initial-element #\')))))
        (is-true (search "damaged" (refusal "#100000000(\"all\" 0)")))
        (is-true (search "damaged" (refusal (deep-tree (1+ icicl::*tree-depth*)))))
        ;; The deepest that is taken can be merged and ranked.
        (is (equal "" (refusal (deep-tree icicl::*tree-depth*))))
        (let ((tree (icicl::profile-tree (icicl::open-profile path) 60)))
          (is (= 1 (icicl::node-total tree)))
          (is (= 1 (length (rank-functions tree)))))))))

(test lists-are-counted-as-the-reader-meets-them
  (is-true (icicl::nested-within-p "(a (b) (c))" 2))
  (is-false (icicl::nested-within-p "(a (b (c)))" 2))
  ;; What is in a string, a name or a comment opens no list.
  (is-true (icicl::nested-within-p (format nil "(\"((\\\"((\" |((| \\( ; ((~%)") 1))
  ;; A string that ends after a \, and a comment that ends after one.
  (is-false (icicl::nested-within-p "(\"\\\\\" (()))" 2))
  (is-false (icicl::nested-within-p (format nil "(; \\~%(()))") 2)))

(test a-file-is-refused-by-its-beginning
  ;; This one has no end, so reading all of it first would never be done.
  (is-true (search "not a profile"
                   (failure-of (lambda () (icicl::open-profile #p"/dev/zero"))))))

(test paths-are-as-people-write-them
  (is (null (icicl::written-path "")))
  (is (null (icicl::written-path "/tmp/")))
  (is (equal "/tmp/a[1].icicl" (uiop:native-namestring (icicl::written-path " /tmp/a[1].icicl "))))
  (is (uiop:subpathp (icicl::written-path "~/a.icicl") (user-homedir-pathname)))
  (is (uiop:absolute-pathname-p (icicl::written-path "a.icicl"))))

(defmacro with-interface ((window) &body body)
  "Run BODY with an interface that nobody has used yet."
  `(let ((icicl::*profile* nil) (icicl::*function* nil) (icicl::*focus* '())
         (icicl::*job* nil) (icicl::*path* "") (icicl::*saved* #())
         (icicl::*dialog-asked* nil) (icicl::*dialog-opened* nil) (icicl::*to-save* nil)
         (icicl::*order* '(1 . :down)) (icicl::*transcript* '()) (icicl::*input* "")
         (icicl::*image-open* nil) (icicl::*symbols-open* nil) (icicl::*listener-open* nil)
         (ui:*style* icicl::*dark-style*)
         (,window (rl:make-offscreen-window 1280 860)))
     (draw ,window)
     ,@body))

(test every-window-can-be-drawn
  (with-interface (window)
    (icicl::take-sample)
    (setf icicl::*profile* (made-up-profile) icicl::*function* "game::draw"
          icicl::*heap-types* (icicl::heap-by-type 3)
          icicl::*image-open* t icicl::*listener-open* t)
    (draw window)
    (dolist (symbol '(nice-step icicl::profile icicl::*profile* rl:run ui:window))
      (icicl::show-symbol symbol)
      (draw window)
      (is-true icicl::*symbols-open*))))

(test a-click-in-the-graph-chooses-a-function
  (with-interface (window)
    (setf icicl::*profile* (made-up-profile))
    (draw window)
    ;; Rows from the top: all threads, the thread, run, and below it draw, at the left.
    (loop for y from 260 to 560 by 10
          until (equal "game::draw" icicl::*function*)
          do (setf icicl::*focus* '())
             (click window 300 y))
    (is (equal "game::draw" icicl::*function*))
    (is (equal '("main" "game::run" "game::draw") icicl::*focus*))))

(test the-palette-goes-to-a-symbol
  (with-interface (window)
    (setf icicl::*palette-asked* t)
    (draw window)
    (write-in window "nice-step")
    (is-true icicl::*symbols-open*)
    (is (eq 'nice-step icicl::*symbol-shown*))))

(test the-listener-evaluates
  (with-interface (window)
    (let ((entry (progn (icicl::submit "(+ 1 2)") (first icicl::*transcript*))))
      (setf icicl::*listener-open* t)
      (is-true (wait-until (lambda () (eq :done (icicl::entry-status entry)))))
      (is (equal '(3) (icicl::entry-values entry)))
      (draw window)
      (icicl::recall 1)
      (is (equal "(+ 1 2)" icicl::*input*)))))

(test a-bad-port-does-not-start
  (with-interface (window)
    (let ((icicl::*port* "x") (icicl::*target* :remote))
      (draw window)
      (is (null (icicl::chosen-target)))
      (icicl::begin-profile)
      (is (null icicl::*profile*)))))

(defun job-done-p () (not (icicl::job-working-p)))

(defun fill-the-stack (n) (1+ (fill-the-stack (1+ n))))

(test a-job-that-fills-the-stack-fails
  (let ((icicl::*job* nil))
    (icicl::start-job "Working." (lambda (job) (declare (ignore job)) (fill-the-stack 0)))
    (is-true (wait-until #'job-done-p))
    (is (eq :failed (icicl::job-state icicl::*job*)))
    (is-true (search "stack" (icicl::job-text icicl::*job*)))))

(defun long-profile ()
  "A profile that takes a while to write."
  (let ((profile (made-up-profile))
        (tree (list* "all" 0 (loop for i below 4000
                                   collect (list (format nil "game::function-~d" i) i)))))
    (dotimes (i 300 profile)
      (icicl::add-batch profile (list :mode :cpu :elapsed 1000 :count 100 :pause 5 :tree tree)))))

(test a-save-is-finished-before-icicl-ends
  (with-directory (directory)
    (let* ((icicl::*job* nil) (icicl::*profile* (long-profile))
           (path (merge-pathnames "long.icicl" directory)))
      (icicl::begin-saving path)
      (is-true (icicl::saving-p))
      ;; Starting to profile forgets what was said of files, but not this.
      (icicl::forget-job)
      (is-true (icicl::saving-p))
      ;; As SHOW-WINDOW does when the window has closed.
      (icicl::finish-saving)
      (is (eq :done (icicl::job-state icicl::*job*)))
      (is (equal (list path) (uiop:directory-files directory)))
      (is (= icicl::*batches-kept* (length (icicl::profile-batches (icicl::open-profile path))))))))

(test a-profile-is-saved-and-opened-in-the-window
  (with-directory (directory)
    (with-interface (window)
      (setf icicl::*profile* (made-up-profile))
      (icicl::ask-to-save)
      (draw window)
      (apply #'draw window (press :return))
      (is-true (wait-until #'job-done-p))
      (is (eq :done (icicl::job-state icicl::*job*)))
      (draw window)
      (let ((files (icicl::saved-profiles)))
        (is (= 1 (length files)))
        (icicl::ask-to-open)
        (draw window)
        (is (= 1 (length icicl::*saved*)))
        (setf icicl::*function* "game::draw")
        (write-in window (uiop:native-namestring (first files)))
        (is-true (wait-until #'job-done-p))
        (draw window)
        (is (eq :opened (icicl::profile-status icicl::*profile*)))
        (is (null icicl::*function*))
        ;; What cannot be opened leaves the profile there is.
        (draw window (list (list :drop-file (uiop:native-namestring directory))))
        (is-true (wait-until #'job-done-p))
        (draw window)
        (is (eq :failed (icicl::job-state icicl::*job*)))
        (is (eq :opened (icicl::profile-status icicl::*profile*)))
        (draw window (list (list :drop-file (uiop:native-namestring (first files)))))
        (is-true (wait-until #'job-done-p))
        (draw window)
        (is (null icicl::*job*))))))

(defun dialog-open-p (window)
  "True if a dialog for a file is open in WINDOW. That is asked in a frame of it."
  (let ((open nil))
    (rl:frame window (lambda () (funcall *frame*) (setf open (icicl::dialog-open-p))))
    open))

(defun saved-with-enter-p (window)
  "With the dialog for saving just asked for, true if it is open and nothing was
saved, and Enter then saves what there is in one file."
  (and (dialog-open-p window)
       (null icicl::*job*)
       (null (icicl::saved-profiles))
       (progn (apply #'draw window (press :return))
              (wait-until #'job-done-p))
       (not (dialog-open-p window))
       (= 1 (length (icicl::saved-profiles)))))

(test save-chosen-in-the-menu-with-enter-shows-the-dialog
  (with-directory (directory)
    (with-interface (window)
      (setf icicl::*profile* (made-up-profile))
      ;; icicl > Save this profile..., with the keyboard alone.
      (dolist (key '(:left-alt :down :down :down :return))
        (apply #'draw window (press key)))
      (is-true (saved-with-enter-p window)))))

(defvar *on-button* nil "True if the button of BUTTON-FRAME has the keyboard.")

(defun button-frame ()
  "A window with one button, which asks to save as the one in Profile does."
  (rl:clear 0)
  (ui:with-ui ()
    (ui:window ("Button" :x 20 :y 20 :width 300 :height 120)
      (when (ui:button "Save...") (icicl::ask-to-save))
      (setf *on-button* (ui:item-active-p)))
    (icicl::archive-dialogs)))

(test save-chosen-on-a-button-with-enter-shows-the-dialog
  (with-directory (directory)
    (with-interface (window)
      (let ((*frame* 'button-frame) (*on-button* nil))
        (setf icicl::*profile* (made-up-profile))
        (apply #'draw window (press :tab))
        (is-true *on-button*)
        (apply #'draw window (press :return))
        (is-true (saved-with-enter-p window))))))

(test a-file-dropped-on-a-dialog-is-not-opened
  (with-directory (directory)
    (with-interface (window)
      (let ((old (icicl::save-profile (long-profile) (merge-pathnames "old.icicl" directory)))
            (profile (made-up-profile)))
        (setf icicl::*profile* profile)
        (icicl::ask-to-save)
        (draw window)
        (draw window (list (list :drop-file (uiop:native-namestring old))))
        (is (null icicl::*job*))
        (is-true (saved-with-enter-p window))
        (is (eq profile icicl::*profile*))
        ;; What was saved is the profile that was there, with its one batch.
        (is (= 1 (length (icicl::profile-batches
                          (icicl::open-profile (first (icicl::saved-profiles)))))))
        ;; A file dropped in the frame where a dialog is asked for is opened, and
        ;; the dialog is not.
        (icicl::ask-to-save)
        (draw window (list (list :drop-file (uiop:native-namestring old))))
        (is-false (dialog-open-p window))
        (is-true (wait-until #'job-done-p))
        (draw window)
        (is (eq :opened (icicl::profile-status icicl::*profile*)))))))
