(in-package :icicl)

;;;; Time charts, drawn here and sent as SVG and HTML. The tooltip is CSS, so
;;;; pointing at a chart costs no round trip.

(defun nice-step (maximum)
  "A round step that divides MAXIMUM into two to five parts."
  (loop with target = (max 1 (/ maximum 4))
        for magnitude = 1 then (* magnitude 10)
        do (loop for factor in '(1 2 5)
                 when (>= (* factor magnitude) target)
                   do (return-from nice-step (* factor magnitude)))))

(defun percent (part whole) (format nil "~,2f%" (* 100 (/ part whole))))

(defun series-path (values top closed)
  "Path data for VALUES, right-aligned in +WINDOW+ columns of 0-100 units."
  (let ((offset (- +window+ (length values))))
    (with-output-to-string (out)
      (loop for value in values
            for x from (+ offset 0.5)
            for command = #\M then #\L
            do (format out "~a~,1f ~,2f" command x (- 100 (* 100 (/ value top)))))
      (when (and closed values)
        (format out "L~,1f 100L~,1f 100Z" (- +window+ 0.5) (+ offset 0.5))))))

(defun time-chart (samples key &key (kind :line) tip label)
  "SAMPLES (oldest first) over the last two minutes. KEY gives megabytes."
  (let* ((values (mapcar key samples))
         (step (nice-step (max 1 (reduce #'max values :initial-value 1))))
         (top (* step (ceiling (* 1.05 (reduce #'max values :initial-value 1)) step)))
         (offset (- +window+ (length samples))))
    `(:div :class "chart" :role "img" :aria-label ,label
       (:div :class "chart-y"
         ,@(loop for tick from 0 to top by step
                 collect `(:span :style ,(format nil "bottom:~a" (percent tick top))
                                 ,(format-count tick))))
       (:div :class "chart-plot"
         ,@(loop for tick from 0 to top by step
                 collect `(:i :class ,(if (zerop tick) "grid base" "grid")
                              :style ,(format nil "bottom:~a" (percent tick top))))
         ,(when (eq kind :line)
            `(:svg :viewbox ,(format nil "0 0 ~d 100" +window+) :preserveaspectratio "none"
                   (:path :class "area" :d ,(series-path values top t))
                   (:path :class "line" :d ,(series-path values top nil))))
         (:div :class "chart-cols"
           ,@(loop repeat offset collect '(:div))
           ,@(loop for sample in samples
                   for value in values
                   for column from offset
                   collect `(:div :class ,(if (> column (/ +window+ 2)) "col left" "col")
                                  :data-tip ,(funcall tip sample)
                                  ,(when (eq kind :bar)
                                     `(:b :style ,(format nil "height:~a" (percent value top))))
                                  ,(when (and (eq kind :line) (plusp (sample-gcs sample)))
                                     '(:em)))))
         ,(when (and values (eq kind :line))
            `(:i :class "dot" :style ,(format nil "bottom:~a"
                                              (percent (first (last values)) top)))))
       (:div :class "chart-x" (:span "2 min ago") (:span "1 min ago") (:span "now")))))
