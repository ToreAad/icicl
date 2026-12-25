(defpackage :icicl/tests
  (:use :cl :fiveam)
  (:import-from :icicl #:tree-html #:nice-step #:local-request-p #:tokenize
                #:form-bounds #:definitions #:definition-text #:search-index #:build-index
                #:find-qualified #:qualified-name #:object-parts #:format-bytes
                #:system-name-p #:short-name #:make-node #:merge-tree #:finish-tree
                #:rank-functions #:callers-in #:usage-name #:usage-self #:usage-total))
(in-package :icicl/tests)

(def-suite :icicl)
(in-suite :icicl)

(test html-is-escaped
  (is (equal "<p title=\"&quot;&lt;\">a &lt;b&gt; &amp;</p>"
             (tree-html "r" '((:p :title "\"<" "a <b> &"))))))

(test events-get-ids
  (multiple-value-bind (html bindings) (tree-html "r" (list (list :button :on-click #'list "x")))
    (is (equal "<button id=\"r-1\">x</button>" html))
    (is (equal '("r-1" :on-click) (subseq (first bindings) 0 2)))))

(test nil-attributes-and-children-are-left-out
  (is (equal "<a>12</a>" (tree-html "r" '((:a :class nil nil 1 (2)))))))

(test steps-are-round
  (is (= 50 (nice-step 200)))
  (is (= 100 (nice-step 201)))
  (is (= 1 (nice-step 1))))

(defun headers (&rest plist)
  (let ((table (make-hash-table :test #'equal)))
    (loop for (key value) on plist by #'cddr do (setf (gethash key table) value))
    table))

(test only-local-pages-may-connect
  (is-true (local-request-p (headers "host" "localhost:8420" "origin" "http://localhost:8420")))
  (is-false (local-request-p (headers "host" "localhost:8420" "origin" "https://example.com")))
  (is-false (local-request-p (headers "host" "example.com:8420")))
  (is-false (local-request-p (headers))))

(test tokens-cover-the-text
  (let ((text "(defun f (x) \"a \\\" b\" #\\( ; c
 #| d |# :key 12)"))
    (is (equal text (format nil "~{~a~}" (mapcar #'cdr (tokenize text)))))
    (is (equal '(:string . "#\\(") (find "#\\(" (tokenize text) :key #'cdr :test #'equal)))))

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
  (let ((text (definition-text (first (definitions 'clog:escape-for-html)))))
    (is (eql 0 (search "(defun escape-for-html" text)))))

(test names-are-found
  (build-index)
  (is (eq 'clog:create-div (first (search-index "create-div" 5))))
  (is (eq 'nice-step (find-qualified (qualified-name 'nice-step)))))

(test objects-have-parts
  (is (equal '(("0" . 1) ("1" . 2)) (nth-value 1 (object-parts '(1 2)))))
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
