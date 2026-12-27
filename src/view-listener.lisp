(in-package :icicl)

;;;; The window Listener: evaluates forms in this image.

(defstruct entry
  number package input thread
  (status :running)                     ; :running :done :failed :interrupted
  (output "") (values '()) error backtrace (milliseconds 0))

(defvar *listener-open* nil "True while the window is there.")
(defvar *transcript* '() "Newest first.")
(defvar *listener-package* (find-package :icicl))
(defvar *input* "" "What is written in the prompt.")
(defvar *recalled* -1 "Which earlier input is in the prompt, or -1.")

(defparameter *examples*
  '("(heap-by-type 5)"
    "*profile*"
    "(room)"
    "(setf ui:*style* (list* :accent #xB4431FFF *dark-style*))")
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
      (clrhash *cache*)                 ; there may be new definitions
      (wake))))

(defun submit (text)
  "Evaluate TEXT on a thread of its own, so the window stays usable meanwhile."
  (let ((text (string-trim '(#\Space #\Newline #\Tab) text)))
    (when (plusp (length text))
      (let ((entry (make-entry :number (1+ (length *transcript*)) :input text
                               :package (package-name *listener-package*))))
        (push entry *transcript*)
        (setf *recalled* -1
              (entry-thread entry)
              (bt:make-thread (lambda () (evaluate entry)) :name "icicl listener"))))))

(defun interrupt (entry)
  (let ((thread (entry-thread entry)))
    (when (and thread (bt:thread-alive-p thread))
      (sb-thread:terminate-thread thread))))

;;; The window

(defun submit-input ()
  (submit *input*)
  (setf *input* ""))

(defun recall (step)
  "Put an earlier input back in the prompt."
  (let ((inputs (remove-duplicates (mapcar #'entry-input *transcript*)
                                   :test #'equal :from-end t)))
    (setf *recalled* (max -1 (min (1- (length inputs)) (+ step *recalled*)))
          *input* (if (minusp *recalled*) "" (nth *recalled* inputs)))))

(defun recent-entries (count)
  "The last COUNT entries, oldest first."
  (reverse (loop for entry in *transcript* repeat count collect entry)))

(defun offer-examples ()
  (ui:text "This window evaluates in icicl itself. Try one of these:")
  (dolist (example *examples*)
    (when (in-mono (ui:link example)) (submit example))))

(defun type-name (object)
  (let ((type (type-of object)))
    (string-downcase (princ-to-string (if (consp type) (first type) type)))))

(defun show-outcome (entry)
  (ecase (entry-status entry)
    (:running (ui:dim-text "Running")
     (ui:same-line)
     (when (ui:small-button "Interrupt") (interrupt entry)))
    (:interrupted (ui:dim-text "Interrupted"))
    (:failed (ui:colored-text :bad "~a" (entry-error entry))
     (ui:tree-node ("Backtrace") (ui:dim-text "~a" (or (entry-backtrace entry) ""))))
    (:done (loop for value in (entry-values entry)
                 for index from 0
                 do (ui:with-id (index)
                      (ui:inspect-object value :label (type-name value)))))))

(defun show-entry (entry)
  (ui:colored-text :accent-hot "~a" (entry-input entry))
  (when (plusp (length (entry-output entry)))
    (ui:dim-text "~a" (shorten (string-right-trim '(#\Newline) (entry-output entry)) 20000)))
  (show-outcome entry)
  (when (> (entry-milliseconds entry) 100)
    (ui:dim-text "~:d ms" (entry-milliseconds entry)))
  (ui:spacing))

(defun prompt ()
  (ui:text "~(~a~)>" (package-name *listener-package*))
  (ui:same-line)
  (ui:text-field :listener *input* :width -100 :hint "A form to evaluate")
  (when (ui:item-active-p)
    (when (rl:key-pressed-p :up) (recall 1))
    (when (rl:key-pressed-p :down) (recall -1)))
  (let ((entered (ui:item-entered-p)))
    (ui:same-line)
    (when (or (ui:button "Evaluate" :primary t :width :fill) entered) (submit-input))))

(defun listener-window ()
  (ui:window ("Listener" :open *listener-open* :width 820 :height 520)
    (in-mono
      (ui:child ("transcript" :height (- (+ (ui:field-height) (ui:style :gap-y))) :stick t)
        (if *transcript*
            (dolist (entry (recent-entries 60))
              (ui:with-id (entry) (show-entry entry)))
            (offer-examples)))
      (prompt))))
