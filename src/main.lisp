(in-package :icicl)

;;;; Starting and stopping.

(defun run-sampler ()
  "Once a second, note how icicl itself is doing."
  (loop for second from 0
        do (take-sample)
           (when *image-open*
             ;; This walks the heap, which is too slow for a frame.
             (when (or (null *heap-types*) (zerop (mod second 10)))
               (setf *heap-types* (heap-by-type 12)))
             (wake))
           (sleep 1)))

(defun show-window ()
  "Open the window, and return when it has been closed. Profiling ends with it,
and a profile that is being saved is saved first."
  (pushnew 'count-gc sb-ext:*after-gc-hooks*)
  (ui:reset-ui)
  (use-style *dark-style*)
  (setf *open* t)
  (let ((sampler (bt:make-thread 'run-sampler :name "icicl sampler")))
    (unwind-protect
         ;; IDLE: draw only when something happens, or WAKE says so.
         (rl:run 'frame :title "icicl" :width 1280 :height 860 :idle t)
      (setf *open* nil)
      (stop-profile)
      (bt:destroy-thread sampler)
      (finish-saving))))

(defun start ()
  "Open the window from a REPL, on a thread of its own, unless it is open."
  (unless *open*
    (bt:make-thread 'show-window :name "icicl window"))
  t)

(defun stop ()
  "Close the window."
  (when *open* (rl:call-in-window #'rl:close-window))
  t)

(defun report-failure (condition)
  "Let the next frame show CONDITION, which this one met, and go on."
  (let ((restart (find-restart 'rl:skip-frame condition)))
    (when restart
      (setf *failure* (princ-to-string condition))
      (rl:request-frame 2)
      (invoke-restart restart))))

(defvar *interrupted* nil "True after the first Ctrl C.")

(defun handle-interrupt (signal info context)
  "Have the window closed after a Ctrl C, and exit at once after a second.
SBCL's own handler unwinds the stack, here out of SDL while it waits for events.
On Wayland that leaves the connection to the screen locked, and closing the
window then waits for ever."
  (declare (ignore signal info context))
  (if (shiftf *interrupted* t)
      (sb-ext:exit :code 130 :abort t)
      ;; Another thread, since this one may be holding a lock that STOP needs.
      (bt:make-thread #'stop :name "icicl stopper")))

(defparameter *usage* "Usage: icicl [--version | FILE]")

(defun main (&optional (arguments (uiop:command-line-arguments)))
  "The executable's entry point. ARGUMENTS may name a saved profile to open.
Returns an exit code."
  (cond ((equal arguments '("--version"))
         (format t "icicl ~a~%" (asdf:component-version (asdf:find-system :icicl)))
         0)
        ((or (rest arguments)
             (and arguments (or (uiop:string-prefix-p "-" (first arguments))
                                (null (written-path (first arguments))))))
         (format *error-output* "~a~%" *usage*)
         2)
        (t (setf *samples* '() *gc-count* 0 *interrupted* nil)
           (sb-sys:enable-interrupt sb-unix:sigint #'handle-interrupt)
           (when arguments (begin-opening (written-path (first arguments))))
           (handler-case
               (handler-bind ((error #'report-failure))
                 (show-window)
                 0)
             (error (condition)
               (format *error-output* "icicl could not start: ~a~%" condition)
               1)))))
