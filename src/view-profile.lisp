(in-package :icicl)

;;;; The profile, in four windows: Profile says what is measured and how busy the
;;;; target is, Calls is the icicle graph, Functions ranks what costs most, and
;;;; Function shows the callers and the source of the one chosen.

(defparameter *ranges* '((10 "10 s") (60 "1 min") (300 "5 min")))
(defparameter *row-height* 22)

(defvar *target* :remote "What to profile: :REMOTE, the program at *PORT*, or :SELF.")
(defvar *port* "4005" "What is written in the field for the port.")
(defvar *mode* :cpu)
(defvar *range* 10 "How many seconds the graph and the functions are about.")
(defvar *focus* '() "The path of names that the graph is zoomed to.")
(defvar *function* nil "The name of the function chosen.")
(defvar *order* '(1 . :down) "The column that sorts the functions, and which way.")

(defun profiling-p ()
  (and *profile* (member (profile-status *profile*) '(:connecting :running)) t))

(defun current-tree ()
  (cached (:tree *profile* (profile-batches *profile*) *range*)
    (profile-tree *profile* *range*)))

(defun choose-function (name) (setf *function* name))

;;; What to measure

(defun chosen-target ()
  "A port number, :SELF, or NIL if what is written is not a port."
  (if (eq *target* :self)
      :self
      (let ((port (ignore-errors (parse-integer *port*))))
        (and port (< 0 port 65536) port))))

(defun begin-profile ()
  (let ((target (chosen-target)))
    (when target
      (setf *focus* '() *function* nil)
      (forget-job)
      (start-profile target *mode*))))

(defun target-controls ()
  (ui:radio-button "Another program" *target* :remote)
  (ui:same-line)
  (ui:radio-button "icicl itself" *target* :self)
  (ui:same-line :gap 24)
  (ui:with-disabled ((eq *target* :self))
    (ui:text-field "Slynk port" *port* :width 70)
    (when (ui:item-entered-p) (begin-profile)))
  (ui:same-line :gap 24)
  (ui:combo nil *mode* (mapcar #'first *modes*) :width 130
            :key (lambda (mode) (second (assoc mode *modes*)))))

(defun profile-controls ()
  (ui:with-disabled ((profiling-p)) (target-controls))
  (ui:same-line :gap 24)
  (if (profiling-p)
      (when (ui:button "Stop" :primary t :width 90) (stop-profile))
      (ui:with-disabled ((null (chosen-target)))
        (when (ui:button "Start" :primary t :width 90) (begin-profile))))
  (ui:same-line :gap 24)
  (ui:with-disabled ((not (can-save-p)))
    (when (ui:button "Save...") (ask-to-save)))
  (ui:same-line)
  (ui:with-disabled ((job-working-p))
    (when (ui:button "Open...") (ask-to-open))))

(defun show-status ()
  (cond ((not (or (profiling-p) (chosen-target)))
         (ui:colored-text :bad "A port is a number from 1 to 65535."))
        ((null *profile*) (ui:dim-text "Nothing is being profiled."))
        (t (let ((name (target-name (profile-target *profile*))))
             (ecase (profile-status *profile*)
               (:connecting (ui:text "Connecting and loading the profiler there."))
               (:running (ui:text "Sampling ~a." name))
               (:stopped (ui:text "Stopped. These are the last samples from ~a." name))
               (:opened (ui:text "From a file saved ~a. These are samples from ~a."
                                 (profile-message *profile*) name))
               (:failed (ui:with-style (:text (ui:style :bad))
                          (ui:wrapped-text "~a" (profile-message *profile*)))))))))

(defun load-title (profile)
  (ecase (profile-mode profile)
    (:cpu "Processor use") (:alloc "Allocation") (:time "Activity")))

(defun load-unit (profile)
  (if (eq (profile-mode profile) :cpu) "Percent of one core" "Samples per second"))

(defun average (values)
  (if values (/ (reduce #'+ values) (length values)) 0))

(defun load-text (profile load)
  (if (eq (profile-mode profile) :cpu)
      (format nil "~d%" (round load))
      (format nil "~:d/s" (round load))))

(defun profile-readings (profile batches)
  (let ((load (average (mapcar #'batch-load batches)))
        (samples (reduce #'+ batches :key #'batch-count))
        (pause (round (average (mapcar #'batch-pause batches)))))
    (readings
     (list (list (load-title profile) (load-text profile load) "average in the range")
           (list "Samples" (format-count samples)
                 (format nil "from ~d second~:p" (length batches)))
           (list "Unsampled" (format nil "~d ms" pause) "a second, to summarize")))))

(defun load-chart (profile)
  (time-chart (reverse (recent-batches profile +window+)) #'batch-load
              (lambda (batch)
                (format nil "~a~%~:d samples" (load-text profile (batch-load batch))
                        (batch-count batch)))
              :height (max 80 (ui:available-height))))

(defun profile-window ()
  (ui:window ("Profile")
    (profile-controls)
    (show-status)
    (show-job)
    (when (and *profile* (profile-batches *profile*))
      (ui:spacing)
      (ui:group () (profile-readings *profile* (recent-batches *profile* *range*)))
      (ui:same-line :at 600)
      (ui:group ()
        (ui:dim-text "~a" (load-unit *profile*))
        (load-chart *profile*)))))

;;; The icicle graph

(defstruct (cell (:constructor make-cell)) frame path depth left width)

(defun graph-cells (node path depth left scale)
  "Cells for NODE and what it calls. SCALE is percent of the width per sample."
  (let ((width (* scale (node-total node))))
    (when (> width 0.15)
      (multiple-value-bind (inner passed)
          (if (= (length path) 1) (essential node) node)
        (let ((inner-path (append path passed)))
          (cons (make-cell :frame node :path path :depth depth :left left :width width)
                (loop for child in (node-children inner)
                      for x = left then (+ x previous)
                      for previous = (* scale (node-total child))
                      nconc (graph-cells child (append inner-path (list (node-name child)))
                                         (1+ depth) x scale))))))))

(defun ancestor-cells (root path)
  "Full-width cells for ROOT and the frames of PATH but the last, without
those before the program starts."
  (let ((hidden (length (and (rest path)
                             (nth-value 1 (essential (find-path root (subseq path 0 1))))))))
    (loop with depth = -1
          for length from 0 below (length path)
          for part = (subseq path 0 length)
          unless (<= 2 length (1+ hidden))
            collect (make-cell :frame (find-path root part) :path part :depth (incf depth)
                               :left 0 :width 100))))

(defun all-cells (root path)
  "Cells for the graph below ROOT, zoomed to PATH if it is there."
  (let* ((focus (or (find-path root path) (progn (setf path '()) root)))
         (above (ancestor-cells root path)))
    (append above
            (graph-cells focus path (length above) 0 (/ 100 (max 1 (node-total focus)))))))

(defun pick-cell (cell)
  "Zoom the graph to CELL, and choose its function."
  (let ((path (cell-path cell)))
    (setf *focus* path)
    (choose-function (and (rest path) (first (last path))))))

(defun share-text (part whole)
  (format nil "~,1f%" (* 100 (/ part (max 1 whole)))))

(defun cell-color (cell)
  "Green for the program and gray for the system, stronger the more of its time is
the function's own."
  (let ((node (cell-frame cell)))
    (if (null (rest (cell-path cell)))
        (ui:ink :header)
        (rl:mix (ui:ink :child)
                (ui:ink (if (system-name-p (node-name node)) :text-dim :accent))
                ;; Never so strong that the name on it is hard to read.
                (+ 1/4 (* 9/20 (/ (node-self node) (max 1 (node-total node)))))))))

(defun draw-cell (cell x y width over)
  (let ((height (1- *row-height*)) (name (node-name (cell-frame cell))))
    (rl:draw-rectangle x y (max 1 (1- width)) height (cell-color cell) :radius 2)
    (when (or over (equal name *function*))
      (rl:draw-rectangle x y (max 1 (1- width)) height (ui:ink (if over :text :accent-hot))
                         :radius 2 :outline 1.5))
    (when (> width 24)
      (write-text (fit (short-name name) (- width 10)) (+ x 5)
                  (+ y (/ (- height (ui:text-height)) 2)) (ui:ink :text)))))

(defun draw-cells (cells)
  "Draw CELLS in the room there is. Returns the one under the mouse."
  (let ((rows (1+ (reduce #'max cells :key #'cell-depth :initial-value 0))) (pointed nil))
    (multiple-value-bind (x y width) (area (ui:available-width) (* rows *row-height*))
      (loop with hovered = (ui:item-hovered-p)
            for cell in cells
            for left = (+ x (* width 1/100 (cell-left cell)))
            for wide = (* width 1/100 (cell-width cell))
            for top = (+ y (* *row-height* (cell-depth cell)))
            for over = (and hovered (mouse-between-p left (+ left wide))
                            (<= top (rl:mouse-y)) (< (rl:mouse-y) (+ top *row-height*)))
            do (draw-cell cell left top wide over)
               (when over (setf pointed cell))))
    pointed))

(defun cell-tip (cell whole)
  (let ((node (cell-frame cell)))
    (ui:tooltip ()
      (ui:text "~a" (node-name node))
      (ui:dim-text "~a of all samples, ~a itself" (share-text (node-total node) whole)
                   (share-text (node-self node) whole)))))

(defun introduction ()
  (ui:heading "See where a running Lisp program spends its time.")
  (ui:wrapped-text "Enter the port of its Slynk server above and press Start. icicl loads a sampling profiler into that program over the connection. The program needs no changes and keeps running. Sampling ends when you stop it or close icicl."))

(defun range-choice ()
  (loop for (seconds text) in *ranges*
        do (ui:radio-button text *range* seconds)
           (ui:same-line))
  (ui:dim-text "Callers above, callees below. The stronger the color, the more a function does itself."))

(defun calls-window ()
  (ui:window ("Calls")
    (cond ((null *profile*) (introduction))
          ((null (profile-batches *profile*)) (ui:dim-text "No samples yet."))
          (t (range-choice)
             (ui:child ("graph")
               (let* ((root (current-tree))
                      (cell (draw-cells (cached (:cells root *focus*) (all-cells root *focus*)))))
                 (when cell
                   (when (ui:item-clicked-p) (pick-cell cell))
                   (cell-tip cell (node-total root)))))))))

;;; Functions

(defun function-order () *order*)
(defun (setf function-order) (order)
  "Sort by a column of numbers with the largest first, when it is first clicked.
The last column, of bars, sorts nothing."
  (destructuring-bind (column . direction) order
    (when (< column 3)
      (setf *order* (cons column (if (and (plusp column) (/= column (car *order*)))
                                     :down
                                     direction))))))

(defun sorted-functions (root)
  (cached (:functions root *order*)
    (coerce (ui:sort-rows (rank-functions root) *order* #'usage-name #'usage-self #'usage-total)
            'vector)))

(defun share-bar (part whole)
  (multiple-value-bind (x y width height) (area (- (ui:available-width) 12) (ui:text-height))
    (rl:draw-rectangle x (+ y 5) (* width (/ part (max 1 whole))) (- height 10) (ui:ink :accent)
                       :radius 2)))

(defun function-row (usage whole)
  "Returns true when it is clicked."
  (let ((name (usage-name usage)))
    (ui:row (:id name :clickable t :selected (equal name *function*))
      (ui:cell () (in-mono (ui:text "~a" (short-name name))))
      (ui:cell () (ui:text "~a" (share-text (usage-self usage) whole)))
      (ui:cell () (ui:text "~a" (share-text (usage-total usage) whole)))
      (ui:cell () (share-bar (if (eql 2 (car *order*)) (usage-total usage) (usage-self usage))
                             whole)))))

(defun functions-table (usages whole)
  "Show USAGES, a vector. Choosing a row chooses its function."
  (ui:table ("functions" '("Function" ("Itself" :width 70 :align :right)
                           ("With callees" :width 100 :align :right)
                           ("" :width 70))
                         :height :fill :sort (function-order))
    (ui:do-visible-rows (i (length usages))
      (let ((usage (aref usages i)))
        (when (function-row usage whole) (choose-function (usage-name usage)))))))

(defun functions-window ()
  (ui:window ("Functions")
    (when (and *profile* (profile-batches *profile*))
      (let ((root (current-tree)))
        (functions-table (sorted-functions root) (node-total root))))))

(defun show-callers (name)
  (let ((callers (cached (:callers (current-tree) name) (callers-in (current-tree) name))))
    (if callers
        (let ((caller (links "Called by" (loop for (caller . nil) in callers
                                               repeat 6
                                               collect (cons (short-name caller) caller)))))
          (when caller (choose-function caller)))
        (ui:dim-text "Not called in this range."))))

(defun function-window ()
  (ui:window ("Function")
    (if (null *function*)
        (ui:dim-text "Click a function in the graph or the table to see its callers and source.")
        (let ((listing (frame-listing *profile* *function*)))
          (in-mono (ui:wrapped-text "~a" *function*))
          (show-callers *function*)
          (case listing
            (:asking (ui:dim-text "Asking the program for its source."))
            ((nil) (ui:dim-text (if (eq :opened (profile-status *profile*))
                                    "Its source was not saved with the profile."
                                    "Its source is not known, or not on this machine.")))
            (t (show-listing :function listing)))))))
