(in-package :icicl)

;;;; The window This image: the vital signs of icicl itself.

(defvar *image-open* nil "True while the window is there.")
(defvar *heap-types* '() "What HEAP-BY-TYPE said last. The sampler asks it.")

(defun megabytes (bytes) (/ bytes +mb+))

(defun usage-tip (sample)
  (format nil "~a in use~%~a~@[~%~a~]"
          (format-bytes (sample-usage sample))
          (format-clock (sample-time sample))
          (when (plusp (sample-gcs sample))
            (format nil "~d collection~:p, ~d ms" (sample-gcs sample) (sample-pause sample)))))

(defun consed-tip (sample)
  (format nil "~a/s~%~a" (format-bytes (sample-consed sample))
          (format-clock (sample-time sample))))

(defun image-readings ()
  (let ((latest (first *samples*)) (last-gc (find-if #'plusp *samples* :key #'sample-gcs)))
    (readings
     (list (list "In use" (format-bytes (sb-kernel:dynamic-usage))
                 (format nil "of ~a" (format-bytes (sb-ext:dynamic-space-size))))
           (list "Allocating"
                 (format nil "~a/s" (format-bytes (if latest (sample-consed latest) 0)))
                 "over the last second")
           (list "Collections" (format-count *gc-count*)
                 (if last-gc
                     (format nil "latest took ~d ms" (sample-pause last-gc))
                     "none in the last 2 min"))
           (list "Held" (format-bytes (* 100 +mb+ (length *ballast*))) "until released")))))

(defun work-buttons ()
  (when (ui:button "Allocate 400 MB") (allocate-garbage 400))
  (ui:hint "Dropped at once, so the collector runs")
  (ui:same-line)
  (when (ui:button "Hold 100 MB") (hold-memory 100))
  (ui:hint "Raises the floor until released")
  (ui:same-line)
  (when (ui:button "Release and collect") (release-memory))
  (ui:hint "A full collection"))

(defun heap-row (type bytes objects)
  "Returns true when it is clicked."
  (ui:row (:id type :clickable t)
    (ui:cell () (in-mono (ui:text "~a" (print-lisp type))))
    (ui:cell () (ui:text "~a" (format-count objects)))
    (ui:cell () (ui:text "~a" (format-bytes bytes)))))

(defun heap-table ()
  (ui:table ("heap" '("Type" ("Objects" :width 90 :align :right) ("Size" :width 80 :align :right)))
    (loop for (type bytes objects) in *heap-types*
          do (when (and (heap-row type bytes objects) (symbolp type) (symbol-package type))
               (show-symbol type)))))

(defun image-window ()
  (ui:window ("This image" :open *image-open* :width 860 :height 720)
    (let ((samples (reverse *samples*)))
      (image-readings)
      (ui:separator "Heap in use, MB. A notch marks a garbage collection.")
      (time-chart samples (lambda (sample) (megabytes (sample-usage sample))) #'usage-tip
                  :height 130 :mark (lambda (sample) (plusp (sample-gcs sample))))
      (ui:separator "Allocation, MB per second")
      (time-chart samples (lambda (sample) (megabytes (sample-consed sample))) #'consed-tip
                  :height 130)
      (work-buttons)
      (ui:separator "Heap by type, every 10 seconds")
      (heap-table)
      (ui:separator "Threads")
      (dolist (name (threads)) (ui:bullet-text "~a" name)))))
