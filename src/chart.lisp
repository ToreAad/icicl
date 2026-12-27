(in-package :icicl)

;;;; Charts of the last two minutes.

(defun nice-step (maximum)
  "A round step that divides MAXIMUM into two to five parts."
  (loop with target = (max 1 (/ maximum 4))
        for magnitude = 1 then (* magnitude 10)
        do (loop for factor in '(1 2 5)
                 when (>= (* factor magnitude) target)
                   do (return-from nice-step (* factor magnitude)))))

(defun draw-scale (left top width height step most)
  "Lines across the chart at each STEP up to MOST, with their numbers at the left."
  (loop for tick from 0 to most by step
        for y = (+ top (* height (- 1 (/ tick most))))
        for text = (format nil "~:d" tick)
        do (rl:draw-rectangle left y width 1 (ui:ink :border))
           (write-text text (- left 8 (width-of text)) (- y (/ (ui:text-height) 2)) (ui:ink :text-dim))))

(defun time-chart (samples key tip &key (mark (constantly nil)) (height (ui:available-height)))
  "A bar for each of SAMPLES, oldest first, one a second. KEY returns how high it
is and TIP what to say of it when it is pointed at. Those for which MARK is true
get a notch."
  (let* ((largest (reduce #'max samples :key key :initial-value 1))
         (step (nice-step largest))
         (most (* step (ceiling (* 21/20 largest) step)))
         (offset (- +window+ (length samples)))
         (pointed nil))
    (multiple-value-bind (x y width height) (area (ui:available-width) height)
      (let* ((margin (+ 12 (width-of (format nil "~:d" most))))
             (left (+ x margin)) (width (- width margin))
             (top (+ y (/ (ui:text-height) 2))) (tall (max 10 (- height (* 2 (ui:text-height)))))
             (column (/ width +window+)) (hovered (ui:item-hovered-p)))
        (draw-scale left top width tall step most)
        (loop for sample in samples
              for at from offset
              for bar-left = (+ left (* at column))
              for bar = (* tall (/ (funcall key sample) most))
              for over = (and hovered (mouse-between-p bar-left (+ bar-left column)))
              do (rl:draw-rectangle bar-left (- (+ top tall) bar) (max 1 (- column 1)) bar
                                    (ui:ink (if over :accent-hot :accent)))
                 (when (funcall mark sample)
                   (rl:draw-rectangle bar-left top (max 2 (- column 1)) 5 (ui:ink :warning)))
                 (when over (setf pointed sample)))
        (write-text "2 min ago" left (+ top tall 4) (ui:ink :text-dim))
        (write-text "now" (- (+ left width) (width-of "now")) (+ top tall 4) (ui:ink :text-dim))))
    (when pointed
      (ui:tooltip () (ui:text "~a" (funcall tip pointed))))))
