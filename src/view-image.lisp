(in-package :icicl)

;;;; The image's vital signs.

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

(defun reading (label value note)
  `(:div :class "reading" (:dt ,label) (:dd ,value (:small ,note))))

(defun action (label note function)
  `(:button :class "action" :on-click ,(lambda () (funcall function) (take-reading))
            (:b ,label) (:span ,note)))

(defun view-image ()
  (render "view"
          '(:section :class "vitals" :id "vitals")
          `(:div :class "charts"
             (:section (:h2 "Heap in use" (:small "MB. A notch marks a garbage collection."))
                       (:div :id "heap-chart"))
             (:section (:h2 "Allocation" (:small "MB per second"))
                       (:div :id "consed-chart")))
          `(:section :class "actions"
             (:h2 "Give it work")
             ,(action "Allocate 400 MB" "Dropped at once, so the collector runs"
                      (lambda () (allocate-garbage 400)))
             ,(action "Hold 100 MB" "Raises the floor until released"
                      (lambda () (hold-memory 100)))
             ,(action "Release and collect" "A full collection" #'release-memory))
          '(:div :class "tables"
            (:section (:h2 "Heap by type" (:small "Every 10 seconds")) (:div :id "heap-types"))
            (:section (:h2 "Threads") (:div :id "threads"))))
  (setf (state :types-at) nil)
  (render-readings))

(defun take-reading ()
  (setf (state :types-at) nil)
  (render-readings))

(defun render-readings ()
  (let* ((samples (reverse *samples*))
         (latest (first *samples*))
         (last-gc (find-if #'plusp *samples* :key #'sample-gcs))
         (limit (sb-ext:dynamic-space-size))
         (usage (sb-kernel:dynamic-usage)))
    (render "vitals"
            `(:div :class "hero"
               (:div :class "hero-value" ,(format-bytes usage))
               (:div :class "hero-label" ,(format nil "in use of ~a" (format-bytes limit)))
               (:div :class "meter" (:i :style ,(format nil "width:~a" (percent usage limit)))))
            `(:dl :class "readings"
               ,(reading "Allocating"
                         (format nil "~a/s" (format-bytes (if latest (sample-consed latest) 0)))
                         "over the last second")
               ,(reading "Collections" (format-count *gc-count*)
                         (if last-gc
                             (format nil "latest took ~d ms" (sample-pause last-gc))
                             "none in the last 2 min"))
               ,(reading "Held" (format-bytes (* 100 +mb+ (length *ballast*)))
                         "until released")))
    (when samples
      (render "heap-chart"
              (time-chart samples (lambda (s) (megabytes (sample-usage s)))
                          :tip #'usage-tip :label "Heap in use, last two minutes"))
      (render "consed-chart"
              (time-chart samples (lambda (s) (megabytes (sample-consed s)))
                          :kind :bar :tip #'consed-tip
                          :label "Allocation rate, last two minutes")))
    (let ((now (get-universal-time)))
      (when (or (null (state :types-at)) (>= (- now (state :types-at)) 10))
        (setf (state :types-at) now)
        (render "heap-types" (heap-table (heap-by-type 12)))))
    (render "threads"
            `(:ul :class "threads" ,@(loop for name in (threads) collect `(:li ,name))))))

(defun heap-table (rows)
  (let ((most (reduce #'max rows :key #'second :initial-value 1)))
    `(:table
      (:thead (:tr (:th "Type") (:th :class "num" "Objects") (:th :class "num" "Size") (:th)))
      (:tbody
       ,@(loop for (type bytes objects) in rows
               collect `(:tr (:td :class "mono"
                                  ,(if (and (symbolp type) (symbol-package type))
                                       (link :symbols (print-name type) :symbol type)
                                       (print-lisp type)))
                             (:td :class "num" ,(format-count objects))
                             (:td :class "num" ,(format-bytes bytes))
                             (:td :class "share"
                                  (:i :style ,(format nil "width:~a" (percent bytes most))))))))))
