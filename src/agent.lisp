;;;; The part that runs in the image being profiled. icicl sends this file's
;;;; text there over Slynk, so it may use only CL, SBCL and its contribs.
;;;;
;;;; START makes a thread that samples, summarizes, and sends the result to
;;;; icicl over a local socket once a second. Nothing is asked of the thread
;;;; that serves Slynk, which may be one that draws frames. Sampling ends when
;;;; icicl closes the socket.

(defpackage :icicl-agent
  (:use :cl)
  (:export #:start #:where))
(in-package :icicl-agent)

(defvar *collector* nil "The sampling thread, while it runs.")
(defvar *wanted* nil "The run that should go on; earlier ones end.")
(defvar *functions* (make-hash-table :test 'equal :synchronized t)
  "Frame name -> debug function, for WHERE.")


;;; Names

(defun print-frame-name (name)
  (let ((*package* (find-package :keyword)) (*print-pretty* nil) (*print-length* 8)
        (*print-level* 4) (*print-readably* nil))
    (string-downcase (prin1-to-string name))))

(defun entry-point-name (name)
  "The function an external entry point such as (SB-C::XEP F) belongs to."
  (if (and (consp name)
           (member (first name) '(sb-c::xep sb-c::&more-processor sb-c::&optional-processor)))
      (second name)
      name))

(defvar *libraries* :unread "(start end name) of code from files, read once a batch.")

(defun read-libraries ()
  (ignore-errors
   (with-open-file (maps "/proc/self/maps" :external-format :latin-1)
     (loop for line = (read-line maps nil)
           while line
           for dash = (position #\- line)
           for space = (position #\Space line)
           for slash = (position #\/ line :from-end t)
           when (and slash (char= #\x (char line (+ space 3))))
             collect (list (parse-integer line :end dash :radix 16)
                           (parse-integer line :start (1+ dash) :end space :radix 16)
                           (format nil "C code in ~a" (subseq line (1+ slash))))))))

(defun library-name (address)
  (when (eq *libraries* :unread) (setf *libraries* (read-libraries)))
  (or (third (find-if (lambda (library) (< (1- (first library)) address (second library)))
                      *libraries*))
      "unknown"))

(defun frame-name (info address)
  "Text for INFO, what sb-sprof has recorded for one stack frame."
  (typecase info
    (null (library-name address))
    (string info)
    (symbol (string-downcase info))
    (sb-di:debug-fun
     (let ((name (entry-point-name (sb-di:debug-fun-name info))))
       (if (and (stringp name) (eql 0 (search "Unknown fn" name)))
           "unnamed function"
           (let ((text (print-frame-name name)))
             (setf (gethash text *functions*) info)
             text))))
    (t "code without a name")))

(defun where (name)
  "The file and the index of the toplevel form that define the frame NAME."
  (let ((function (gethash name *functions*)))
    (when function
      (ignore-errors
       (let ((location (sb-di:debug-fun-start-location function)))
         (list (sb-di:debug-source-namestring (sb-di:code-location-debug-source location))
               (sb-di:code-location-toplevel-form-offset location)))))))

;;; Trees of calls: (name self . children)

(defun child (node name)
  (or (find name (cddr node) :key #'first :test #'string=)
      (let ((child (list name 0)))
        (push child (cddr node))
        child)))

(defun innermost (trace mode)
  "Index of the frame to blame. For :alloc that is the innermost Lisp function,
not the allocator it called."
  (or (and (eq mode :alloc)
           (loop for i from 0 below (length trace) by 2
                 when (typep (aref trace i) 'sb-di:debug-fun) return i))
      0))

(defun add-trace (root trace multiplicity names mode)
  "Count TRACE below ROOT. It alternates frames and offsets, innermost first."
  (let ((node root))
    (loop for i from (- (length trace) 2) downto (innermost trace mode) by 2
          for info = (aref trace i)
          for name = (or (gethash info names) (frame-name info (aref trace (1+ i))))
          do (when info (setf (gethash info names) name))
             ;; C code without symbols: one frame for each stay in a library.
             (unless (and (null info) (string= name (first node)))
               (setf node (child node name))))
    (incf (second node) multiplicity)))

;;; Finding code. sb-sprof records serial numbers of code objects and looks
;;; them up by walking the heap. In SBCL 2.6.9 that walk passes over some
;;; recently compiled code, whose functions would then have no name. So add
;;; the functions that can be reached by name; that needs no heap walk.

(defun add-code (function table)
  (when (functionp function)
    (let ((code (sb-kernel:fun-code-header (sb-kernel:%fun-fun function))))
      (setf (gethash (sb-kernel:%code-serialno code) table) code))))

(defun add-function (function table)
  (if (typep function 'generic-function)
      (dolist (method (sb-mop:generic-function-methods function))
        (let ((function (sb-mop:method-function method)))
          (add-code function table)
          (when (typep function 'sb-pcl::%method-function)
            (add-code (sb-pcl::%method-function-fast-function function) table))))
      (add-code function table)))

(defun function-named (name)
  "The function called NAME, a symbol or a list (SETF symbol); or NIL."
  (cond ((not (fboundp name)) nil)
        ((and (symbolp name) (or (macro-function name) (special-operator-p name))) nil)
        (t (fdefinition name))))

(defun add-package-functions (package table)
  (do-symbols (symbol package)
    (when (eq (symbol-package symbol) package)
      (add-function (function-named symbol) table)
      (add-function (function-named (list 'setf symbol)) table))))

(defun add-named-functions (table)
  (dolist (package (list-all-packages))
    (unless (sb-int:system-package-p package)
      (add-package-functions package table))))

(defun code-by-serial-number ()
  (let ((table (sb-sprof::build-serialno-to-code-map)))
    (add-named-functions table)
    (remhash 0 table)
    table))

(defun take-traces (code)
  "Empty sb-sprof's buffers: a list of (thread (trace . multiplicity)...)."
  (let ((taken '()) (mask (sb-sprof::sb-toggle-sigprof (sb-sys:int-sap 0) 1)))
    ;; Threads are locked meanwhile, so do no more than copy.
    (sb-sprof::call-with-each-profile-buffer
     (lambda (buffer thread usage)
       (declare (ignore usage))
       (push (cons thread (sb-sprof::extract-traces buffer code)) taken)))
    (setf (sb-alien:extern-alien "sb_sprof_enabled" sb-alien:int) 0)
    (sb-sprof::sb-toggle-sigprof (sb-sys:int-sap 0) mask)
    taken))

(defun summarize (mode)
  "The number of traces sampled, and their tree with threads outermost."
  (let ((root (list "all" 0)) (count 0) (names (make-hash-table :test 'eq))
        (*libraries* :unread))
    (loop for (thread . traces) in (take-traces (code-by-serial-number))
          unless (or (eq thread sb-thread:*current-thread*) (null traces))
            do (let ((top (child root (or (sb-thread:thread-name thread) "unnamed thread"))))
                 (loop for (trace . multiplicity) in traces
                       do (incf count multiplicity)
                          (add-trace top trace multiplicity names mode))))
    (values count root)))

;;; Collecting

(defun milliseconds-since (start)
  (round (* 1000 (- (get-internal-real-time) start)) internal-time-units-per-second))

(defun send (stream message)
  "Send the list MESSAGE as its length in characters, a newline, and its text."
  (let* ((*package* (find-package :keyword)) (*print-pretty* nil) (*print-length* nil)
         (*print-level* nil) (*print-circle* nil) (*print-readably* nil)
         (*print-base* 10) (*print-radix* nil) (*print-case* :upcase)
         (text (prin1-to-string message)))
    (format stream "~d~%~a" (length text) text)
    (finish-output stream)))

(defun collect-batch (stream mode interval)
  (let ((start (get-internal-real-time)))
    (sb-sprof:start-profiling :mode mode :sample-interval interval
                              :max-samples 20000 :threads :all)
    (sleep 1)
    (sb-sprof:stop-profiling)
    (let ((elapsed (milliseconds-since start)) (stopped (get-internal-real-time)))
      (multiple-value-bind (count tree) (summarize mode)
        (send stream (list :mode mode :elapsed elapsed :count count
                           :pause (milliseconds-since stopped) :tree tree))))))

(defun collect (stream run mode interval)
  (handler-case
      (unwind-protect
           (loop while (eql *wanted* run) do (collect-batch stream mode interval))
        (sb-sprof:reset))
    (stream-error () nil)               ; icicl has closed the connection
    (error (condition)
      (ignore-errors (send stream (list :failure (princ-to-string condition)))))))

(defun call-with-connection (port function)
  (let ((socket (make-instance 'sb-bsd-sockets:inet-socket :type :stream :protocol :tcp)))
    (unwind-protect
         (progn
           (sb-bsd-sockets:socket-connect socket #(127 0 0 1) port)
           (let ((stream (sb-bsd-sockets:socket-make-stream
                          socket :input t :output t :buffering :full
                                 :external-format :utf-8)))
             (unwind-protect (funcall function stream)
               (ignore-errors (close stream :abort t)))))
      (ignore-errors (sb-bsd-sockets:socket-close socket)))))

(defun start (port key mode interval)
  "Sample every INTERVAL seconds of MODE :cpu, :time or :alloc, and send the
results to icicl, which listens on PORT and expects KEY first."
  (let ((previous *collector*) (run (list port)))
    (setf *wanted* run
          *collector*
          (sb-thread:make-thread
           (lambda ()
             (when previous (sb-thread:join-thread previous :default nil))
             (call-with-connection port (lambda (stream)
                                          (send stream (list :key key))
                                          (collect stream run mode interval))))
           :name "icicl collector")))
  t)
