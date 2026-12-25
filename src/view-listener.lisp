(in-package :icicl)

;;;; A listener into this image. The transcript is shared by every window;
;;;; each window has its own inspector.

(defstruct entry
  number package input thread
  (status :running)                     ; :running :done :failed :interrupted
  (output "") (values '()) error backtrace (milliseconds 0))

(defvar *transcript* '() "Newest first.")
(defvar *listener-package* (find-package :icicl))

(defparameter *examples*
  '("(setf (accent) \"#b4431f\")"
    "(progn (setf *wordmark* \"my-app\") (refresh))"
    "(toast \"Hello from the listener\")"
    "*sessions*"
    "(clog:create-button (session-body *session*)
  :content \"Made in the listener\" :class \"floating\")")
  "Forms the listener offers.")

;;; Evaluation

(defun read-forms (text)
  (with-input-from-string (in text)
    (loop for form = (read in nil in)
          until (eq form in)
          collect form)))

(defun call-reporting (entry function)
  "Call FUNCTION, recording in ENTRY an error and the stack at that point."
  (handler-case
      (handler-bind ((error (lambda (condition)
                              (declare (ignore condition))
                              (setf (entry-backtrace entry)
                                    (with-output-to-string (out)
                                      (sb-debug:print-backtrace :stream out :count 24))))))
        (funcall function))
    ((or error storage-condition) (condition)
      (setf (entry-status entry) :failed
            (entry-error entry) (format nil "~(~a~)~%~a" (type-of condition) condition)))))

(defun evaluate (entry)
  (let* ((*package* *listener-package*)
         (output (make-string-output-stream))
         (*standard-output* output) (*error-output* output) (*trace-output* output)
         (start (get-internal-real-time)))
    (unwind-protect
         (progn
           (call-reporting entry
                           (lambda ()
                             (let ((results '()))
                               (dolist (form (read-forms (entry-input entry)))
                                 (setf results (multiple-value-list (eval form))))
                               (setf (entry-values entry) results
                                     *** ** ** * * (first results)))))
           (when (eq (entry-status entry) :running)
             (setf (entry-status entry) :done)))
      (when (eq (entry-status entry) :running)
        (setf (entry-status entry) :interrupted))
      (setf *listener-package* *package*
            (entry-output entry) (get-output-stream-string output)
            (entry-milliseconds entry) (round (* 1000 (- (get-internal-real-time) start))
                                              internal-time-units-per-second)
            (entry-thread entry) nil)
      (broadcast 'show-transcript))))

(defun submit (text)
  "Evaluate TEXT on a thread of its own, so the page stays usable meanwhile."
  (let ((text (string-trim '(#\Space #\Newline #\Tab) text))
        (session *session*))
    (when (plusp (length text))
      (let ((entry (make-entry :number (1+ (length *transcript*)) :input text
                               :package (package-name *listener-package*))))
        (push entry *transcript*)
        (setf (state :history) nil
              (entry-thread entry)
              (bt:make-thread (lambda ()
                                (let ((*session* session)) (evaluate entry)))
                              :name "icicl listener"))
        (broadcast 'show-transcript)))))

;;; The view

(defun view-listener ()
  (render "view"
          `(:section :class "listener"
             (:div :id "transcript" :class "transcript" :aria-live "polite")
             (:div :class "prompt"
               (:label :for "listener-input" :id "prompt")
               (:textarea :id "listener-input" :rows 1 :spellcheck "false" :autocomplete "off"
                          :placeholder "A form to evaluate"
                          :on-keys ,(list (cons "enter" #'submit-input)
                                          (cons "mod+arrowup" (lambda () (recall 1)))
                                          (cons "mod+arrowdown" (lambda () (recall -1)))))
               (:button :class "primary" :on-click ,#'submit-input "Evaluate"))
             (:p :class "hint" "Enter evaluates, Shift Enter starts a new line, Ctrl ↑ recalls."))
          '(:aside :class "inspector" :id "inspector"))
  (show-transcript)
  (render-inspector)
  (clog:focus (element "listener-input")))

(defun submit-input ()
  (let ((text (clog:value (element "listener-input"))))
    (setf (clog:value (element "listener-input")) "")
    (submit text)))

(defun recall (step)
  "Put an earlier input back in the prompt."
  (let* ((inputs (remove-duplicates (mapcar #'entry-input *transcript*)
                                    :test #'equal :from-end t))
         (index (max -1 (min (1- (length inputs)) (+ step (or (state :history) -1))))))
    (setf (state :history) index
          (clog:value (element "listener-input")) (if (minusp index) "" (nth index inputs)))))

(defun recent-entries (count)
  "The last COUNT entries, oldest first."
  (reverse (loop for entry in *transcript* repeat count collect entry)))

(defun show-transcript ()
  (when (eq (state :view) :listener)
    (render "prompt" (string-downcase (package-name *listener-package*)))
    (render "transcript"
            (if *transcript*
                (mapcar #'entry-node (recent-entries 60))
                (examples-node)))
    (setf (clog:scroll-top (element "transcript")) 1000000)))

(defun examples-node ()
  `(:div :class "examples"
     (:h1 "This page is running in the image you are typing into.")
     (:p "Every open window sees the same transcript. Try one of these:")
     ,@(loop for example in *examples*
             collect (let ((example example))
                       `(:button :class "example" :on-click ,(lambda () (submit example))
                                 (:pre ,@(highlight example (find-package :icicl)
                                                    (lambda (symbol text)
                                                      (declare (ignore symbol))
                                                      text))))))))

(defun entry-node (entry)
  `(:div :class ,(format nil "entry ~(~a~)" (entry-status entry))
     (:pre :class "input" ,(entry-input entry))
     ,(when (plusp (length (entry-output entry)))
        `(:pre :class "output" ,(entry-output entry)))
     ,@(ecase (entry-status entry)
         (:running `((:p :class "status" "Running "
                         (:button :class "text-button"
                                  :on-click ,(lambda () (interrupt entry)) "Interrupt"))))
         (:interrupted '((:p :class "status" "Interrupted")))
         (:failed `((:p :class "error" ,(entry-error entry))
                    (:details (:summary "Backtrace") (:pre ,(or (entry-backtrace entry) "")))))
         (:done (loop for value in (entry-values entry)
                      collect (let ((value value))
                                `(:button :class "result" :title "Inspect"
                                          :on-click ,(lambda ()
                                                       (inspect-object value)
                                                       (render-inspector))
                                          (:pre ,(print-lisp value)))))))
     ,(when (> (entry-milliseconds entry) 100)
        `(:p :class "status" ,(format nil "~:d ms" (entry-milliseconds entry))))))

(defun interrupt (entry)
  (let ((thread (entry-thread entry)))
    (when (and thread (bt:thread-alive-p thread))
      (sb-thread:terminate-thread thread))))

;;; The inspector

(defun inspect-object (object)
  "Show OBJECT in this window's inspector, on top of what it showed."
  (push object (state :inspected)))

(defun render-inspector ()
  (if (null (state :inspected))
      (render "inspector" '(:p :class "empty" "Click a result to inspect it."))
      (let ((object (first (state :inspected))))
        (multiple-value-bind (description parts) (object-parts object)
          (render "inspector"
                  `(:header
                    ,(when (rest (state :inspected))
                       `(:button :class "text-button"
                                 :on-click ,(lambda ()
                                              (pop (state :inspected))
                                              (render-inspector))
                                 "Back"))
                    (:button :class "text-button"
                             :on-click ,(lambda ()
                                          (setf (state :inspected) '())
                                          (render-inspector))
                             "Clear"))
                  `(:pre :class "object" ,(shorten (print-lisp object :margin 44) 400))
                  `(:p :class "description" ,description)
                  `(:div :class "parts"
                     ,@(loop for (label . part) in parts
                             collect (part-row label part))))))))

(defun shorten (text length)
  (if (> (length text) length)
      (concatenate 'string (subseq text 0 length) " …")
      text))

(defun part-row (label part)
  `(:button :class "part"
            :on-click ,(lambda () (inspect-object part) (render-inspector))
            (:span :class "part-label" ,(shorten label 40))
            (:span :class "part-value"
                   ,(let ((*print-pretty* nil))
                      (shorten (substitute #\Space #\Newline (print-lisp part)) 120)))))
