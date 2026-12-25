(in-package :icicl)

;;;; The image being profiled: this one, or another reached through its Slynk
;;;; server. spectacl speaks that protocol. It is used to install the agent, to
;;;; start it and to ask where a function comes from; the samples arrive on a
;;;; socket of their own, see FEED below.

(defparameter *agent-text*
  (uiop:read-file-string (asdf:system-relative-pathname :icicl "src/agent.lisp")))

(defparameter *profiler-fasl*
  (let ((home (sb-int:sbcl-homedir-pathname)))
    (and home (namestring (merge-pathnames "contrib/sb-sprof.fasl" home))))
  "sb-sprof for a target that cannot REQUIRE it, as executables cannot.")

(defparameter *timeout* 5000 "Milliseconds to wait for a target's answer.")

(defclass target ()
  ((name :initform "this image" :accessor target-name))
  (:documentation "The image icicl runs in."))

(defclass remote-target (target)
  ((port :initarg :port :reader target-port)))

(defgeneric ask (target text)
  (:documentation "The value in TARGET of the form in TEXT, which must be readable."))

(defmethod ask ((target target) text)
  (let ((*package* (find-package :cl-user)))
    (eval (read-from-string text))))

(defmethod ask ((target remote-target) text)
  ;; Slynk shortens long strings, but not inside a list; so ask for a list of
  ;; the printed value.
  (let ((form (format nil "(let ((*print-pretty* nil) (*package* (find-package :keyword))) (list (prin1-to-string ~a)))"
                      text)))
    (handler-case
        (read-plainly
         (first (read-plainly
                 (nth-value 1 (spectacl::eval-with-slynk "localhost" (target-port target) form
                                                         :package-name "CL-USER"
                                                         :timeout-ms *timeout*)))))
      (spectacl::transport-error (condition)
        (error "~a" (if (eq (spectacl::transport-error-reason condition) :connection-refused)
                   (format nil "Nothing answers on port ~d. Is a Slynk server running there?"
                           (target-port target))
                   (first-line (spectacl::spectacl-error-message condition)))))
      (spectacl::spectacl-error (condition)
        (error "~a" (first-line (spectacl::spectacl-error-message condition)))))))

(defun read-plainly (text)
  "Read TEXT from another image, which may not make this one evaluate."
  (let ((*package* (find-package :keyword)))
    (values (spectacl::safe-read-from-string text))))

(defun first-line (text)
  (subseq text 0 (or (position #\Newline text) (length text))))

;;; Installing the agent

(defun installer ()
  "Text of a form that starts loading the agent, or says how that went. The
work is done on a new thread: Slynk may run on one that draws frames."
  (let ((*package* (find-package :cl)) (*print-pretty* nil))
    (format nil "(cond ((equal (get :icicl :ready) ~d) :ready)
 ((get :icicl :failure) (prog1 (list :failure (get :icicl :failure)) (setf (symbol-plist :icicl) nil)))
 ((get :icicl :loading) :loading)
 (t (setf (get :icicl :loading) t)
  (sb-thread:make-thread
   (lambda ()
    (handler-case
     (let ((*package* (find-package :cl-user)) (*readtable* (copy-readtable nil))
           (*standard-output* (make-broadcast-stream)) (*error-output* (make-broadcast-stream)))
      (handler-bind ((warning (function muffle-warning)))
       (unless (find-package :sb-sprof)
        (handler-case (require :sb-sprof) (error () (load ~s))))
       (load (make-string-input-stream ~s))
       (setf (symbol-plist :icicl) (list :ready ~:*~:*~:*~d))))
     (error (condition) (setf (get :icicl :failure) (princ-to-string condition)))))
   :name \"icicl installer\")
  :loading))"
            (sxhash *agent-text*) *profiler-fasl* *agent-text*)))

(defmethod install-agent ((target target)) target)

(defmethod install-agent ((target remote-target))
  (loop with form = (installer)
        repeat 100
        for answer = (ask target form)
        do (cond ((eq answer :ready) (return target))
                 ((consp answer) (error "The profiler could not load there: ~a" (second answer))))
           (sleep 0.2)
        finally (error "The profiler did not finish loading.")))

(defparameter *identity-form*
  "(list (let ((program (file-namestring sb-ext:*runtime-pathname*)))
          (if (search \"sbcl\" program)
              (car (last (pathname-directory (sb-ext:parse-native-namestring (sb-unix:posix-getcwd) nil *default-pathname-defaults* :as-directory t))))
              program))
        (lisp-implementation-version)
        (sb-unix:unix-getpid))"
  "A program's name, or for plain sbcl the directory it was started in.")

(defun identify (target)
  "Learn what TARGET is called."
  (when (typep target 'remote-target)
    (destructuring-bind (program version process)
        (ask target *identity-form*)
      (setf (target-name target)
            (format nil "~a, SBCL ~a, process ~d" program version process)))))

;;; The feed: messages from the agent

(defclass feed ()
  ((listener :initarg :listener :reader feed-listener)
   (key :initform (format nil "~36r" (random (expt 36 24) (make-random-state t))) :reader feed-key)
   (socket :initform nil :accessor feed-socket)
   (stream :initform nil :accessor feed-stream))
  (:documentation "A local port where one agent, which knows KEY, sends messages."))

(defun open-feed ()
  (let ((listener (make-instance 'sb-bsd-sockets:inet-socket :type :stream :protocol :tcp)))
    (sb-bsd-sockets:socket-bind listener #(127 0 0 1) 0)
    (sb-bsd-sockets:socket-listen listener 1)
    (make-instance 'feed :listener listener)))

(defun feed-port (feed)
  (nth-value 1 (sb-bsd-sockets:socket-name (feed-listener feed))))

(defun close-feed (feed)
  (when (feed-stream feed) (ignore-errors (close (feed-stream feed) :abort t)))
  (dolist (socket (list (feed-socket feed) (feed-listener feed)))
    (when socket (ignore-errors (sb-bsd-sockets:socket-close socket)))))

(defun read-message (feed)
  "The next message, or NIL when the agent has gone."
  (let* ((stream (feed-stream feed))
         (length (handler-case (parse-integer (or (read-line stream nil) ""))
                   (error () nil))))
    (when length
      (let ((text (make-string length)))
        (when (= length (read-sequence text stream))
          (read-plainly text))))))

(defun accept-agent (feed)
  "Wait for the agent, which first has to end an earlier run, and check its key."
  (unless (sb-sys:wait-until-fd-usable
           (sb-bsd-sockets:socket-file-descriptor (feed-listener feed)) :input 10)
    (error "The profiler was started there, but does not connect back."))
  (setf (feed-socket feed) (sb-bsd-sockets:socket-accept (feed-listener feed))
        (feed-stream feed) (sb-bsd-sockets:socket-make-stream
                            (feed-socket feed) :input t :output t :buffering :full
                                               :external-format :utf-8 :timeout 10))
  (unless (equal (feed-key feed) (getf (read-message feed) :key))
    (error "Another program connected in place of the profiler.")))
