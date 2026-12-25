(in-package :icicl)

;;;; The image observing itself: one sample a second, kept for two minutes.

(defconstant +window+ 120 "Samples kept.")

(defstruct sample
  time            ; universal time
  usage           ; bytes in dynamic space
  consed          ; bytes allocated since the previous sample
  (gcs 0)         ; collections since the previous sample
  (pause 0))      ; milliseconds they took

(defvar *samples* '() "Newest first.")
(defvar *gc-count* 0)
(defvar *started* (get-universal-time))
(defvar *ballast* '() "Memory held on purpose, from the page's buttons.")

(defun count-gc () (incf *gc-count*))

(let ((consed 0) (gcs 0) (run-time 0))
  (defun take-sample ()
    (let ((new-consed (sb-ext:get-bytes-consed))
          (new-gcs *gc-count*)
          (new-run-time sb-ext:*gc-run-time*))
      (push (make-sample :time (get-universal-time)
                         :usage (sb-kernel:dynamic-usage)
                         :consed (if *samples* (max 0 (- new-consed consed)) 0)
                         :gcs (- new-gcs gcs)
                         :pause (round (* 1000 (- new-run-time run-time))
                                       internal-time-units-per-second))
            *samples*)
      (setf consed new-consed gcs new-gcs run-time new-run-time)
      (when (> (length *samples*) +window+)
        (setf *samples* (subseq *samples* 0 +window+))))))

(defconstant +mb+ (* 1024 1024))

(defun allocate-garbage (megabytes)
  "Allocate MEGABYTES in small pieces and drop them."
  (let ((keep nil))
    (dotimes (i (* megabytes 16) (null keep))
      (setf keep (make-array 65536 :element-type '(unsigned-byte 8))))))

(defun hold-memory (megabytes)
  (push (make-array (* megabytes +mb+) :element-type '(unsigned-byte 8) :initial-element 1)
        *ballast*))

(defun release-memory ()
  (setf *ballast* '())
  (sb-ext:gc :full t))

(defun heap-by-type (count)
  "The COUNT types that use most of the heap: (type bytes objects) each."
  (loop for (bytes objects type) in (sb-vm::type-breakdown :dynamic)
        repeat count
        collect (list type bytes objects)))

(defun threads ()
  (sort (mapcar (lambda (thread)
                  (or (sb-thread:thread-name thread) "unnamed"))
                (remove-if-not #'sb-thread:thread-alive-p (sb-thread:list-all-threads)))
        #'string-lessp))

;;; Numbers for people

(defun format-count (n) (format nil "~:d" n))

(defun format-bytes (bytes)
  (cond ((< bytes 1024) (format nil "~d B" bytes))
        ((< bytes +mb+) (format nil "~d KB" (round bytes 1024)))
        ((< bytes (* 10 +mb+)) (format nil "~,1f MB" (/ bytes +mb+)))
        ((< bytes (* 1024 +mb+)) (format nil "~d MB" (round bytes +mb+)))
        (t (format nil "~,1f GB" (/ bytes +mb+ 1024)))))

(defun format-duration (seconds)
  (cond ((< seconds 60) (format nil "~d s" seconds))
        ((< seconds 3600) (format nil "~d min" (floor seconds 60)))
        (t (format nil "~d h ~d min" (floor seconds 3600) (mod (floor seconds 60) 60)))))

(defun format-clock (time)
  (multiple-value-bind (second minute hour) (decode-universal-time time)
    (format nil "~2,'0d:~2,'0d:~2,'0d" hour minute second)))
