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

(defun draw (window &rest frames)
  "Draw a frame of WINDOW after each list of events in FRAMES, and some more."
  (dolist (events (append frames '(() () ())))
    (apply #'rl:frame window 'icicl::frame events)))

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

(defmacro with-interface ((window) &body body)
  "Run BODY with an interface that nobody has used yet."
  `(let ((icicl::*profile* nil) (icicl::*function* nil) (icicl::*focus* '())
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
