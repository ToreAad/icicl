(in-package :icicl)

;;;; The profile: how busy the target is, its calls as an icicle graph, the
;;;; functions that cost most, and the source of the one chosen.

(defparameter *ranges* '((10 "10 s") (60 "1 min") (300 "5 min")))
(defparameter *modes* '((:cpu "CPU time") (:alloc "Allocation") (:time "Elapsed time")))
(defparameter *row-height* 22)
(defparameter *functions-shown* 18)

(defun view-profile ()
  (render "view"
          '(:div :id "profile-controls" :class "controls")
          '(:p :id "profile-status" :class "profile-status")
          `(:div :id "profile-body" :class "profile-body"))
  (render-controls)
  (show-profile))

;;; Controls

(defun choices (label options chosen choose)
  "A row of buttons, one of them pressed. OPTIONS are (value text)."
  `(:div :class "choices" :role "group" :aria-label ,label
     ,@(loop for (value text) in options
             collect (let ((value value))
                       `(:button :aria-pressed ,(if (equal value chosen) "true" "false")
                                 :on-click ,(lambda () (funcall choose value))
                                 ,text)))))

(defun chooser (key)
  (lambda (value)
    (setf (state key) value)
    (render-controls)
    (show-profile)))

(defun profiling-p ()
  (and *profile* (member (profile-status *profile*) '(:connecting :running)) t))

(defun render-controls ()
  (let ((busy (profiling-p)) (remote (not (eq (state :target) :self))))
    (render "profile-controls"
            (choices "Image" '((nil "Another image") (:self "This image"))
                     (state :target) (chooser :target))
            (when remote
              `(:label :class "port" "Slynk port"
                 (:input :id "port" :inputmode "numeric" :value ,(state :port "4005")
                         :on-input ,(lambda (value) (setf (state :port) value))
                         :on-keys ,(list (cons "enter" #'begin-profile)))))
            (choices "Measure" *modes* (state :mode :cpu) (chooser :mode))
            (if busy
                `(:button :class "primary" :on-click ,(lambda () (stop-profile) (show-everywhere))
                          "Stop")
                `(:button :class "primary" :on-click ,#'begin-profile "Start")))))

(defun begin-profile ()
  (let ((target (if (eq (state :target) :self)
                    :self
                    (ignore-errors (parse-integer (state :port "4005"))))))
    (cond ((or (eq target :self) (and target (< 0 target 65536)))
           (setf (state :focus) '() (state :function) nil)
           (start-profile target (state :mode :cpu))
           (show-everywhere))
          (t (show-toast "A port is a number from 1 to 65535." :error)))))

(defun show-everywhere ()
  (broadcast 'show-profile))

;;; What is drawn again when a batch arrives

(defun show-profile ()
  (when (eq (state :view) :profile)
    (unless (eq (state :shown-busy :unknown) (profiling-p))
      (setf (state :shown-busy) (profiling-p))
      (render-controls))
    (render "profile-status" (status-line *profile*))
    (cond ((null *profile*) (render "profile-body" (introduction)))
          ((profile-batches *profile*) (render-profile *profile*))
          (t (render "profile-body")))))

(defun status-line (profile)
  (when profile
    (let ((name (target-name (profile-target profile))))
      (ecase (profile-status profile)
        (:connecting "Connecting and loading the profiler there.")
        (:running (format nil "Sampling ~a." name))
        (:stopped (format nil "Stopped. These are the last samples from ~a." name))
        (:failed `(:span :class "bad" ,(profile-message profile)))))))

(defun introduction ()
  '(:div :class "introduction"
    (:h1 "See where a running Lisp program spends its time.")
    (:p "Enter the port of its Slynk server and press Start. icicl loads a sampling "
        "profiler into that image over the connection; the program needs no changes and "
        "keeps running. Sampling ends when you stop it or close icicl.")))

(defun render-profile (profile)
  (let* ((range (state :range 10))
         (root (profile-tree profile range))
         (batches (recent-batches profile range)))
    (render "profile-body"
            '(:dl :id "profile-readings" :class "readings")
            `(:section (:h2 ,(load-title profile) (:small ,(load-unit profile)))
                       (:div :id "load-chart"))
            '(:section (:header :id "graph-header" :class "graph-header")
              (:div :id "graph" :class "graph"))
            '(:div :class "profile-tables"
              (:section (:h2 "Costliest functions") (:div :id "functions"))
              (:section :id "function" :class "function")))
    (render "profile-readings" (profile-readings profile batches))
    (render "load-chart" (load-chart profile))
    (render "graph-header" (graph-header))
    (render "graph" (graph profile root))
    (render "functions" (function-table root))
    (render "function" (function-detail profile root))))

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
  (list (reading (load-title profile) (load-text profile (average (mapcar #'batch-load batches)))
                 "average in the range")
        (reading "Samples" (format-count (reduce #'+ batches :key #'batch-count))
                 (format nil "from ~d second~:p" (length batches)))
        (reading "Unsampled" (format nil "~d ms" (round (average (mapcar #'batch-pause batches))))
                 "a second, to summarize")))

(defun load-chart (profile)
  (time-chart (reverse (recent-batches profile +window+)) #'batch-load
              :kind :bar :label (format nil "~a, last two minutes" (load-title profile))
              :tip (lambda (batch)
                     (format nil "~a~%~:d samples" (load-text profile (batch-load batch))
                             (batch-count batch)))))

;;; The icicle graph

(defun graph-header ()
  `((:h2 "Calls" (:small "Callers above, callees below. The stronger the color, the more a function does itself."))
    ,(choices "Range" *ranges* (state :range 10) (chooser :range))))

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

(defun graph (profile root)
  (let* ((path (state :focus '()))
         (focus (or (find-path root path) (progn (setf path '()) root)))
         (above (ancestor-cells root path))
         (cells (append above
                        (graph-cells focus path (length above) 0
                                     (/ 100 (max 1 (node-total focus))))))
         (rows (1+ (reduce #'max cells :key #'cell-depth :initial-value 0))))
    `(:div :class "cells" :style ,(format nil "height:~dpx" (* rows *row-height*))
       :on-pick ,(lambda (number) (pick-cell profile (parse-integer number)))
       ,@(loop for cell in cells collect (cell-html profile cell (node-total root))))))

(defun pick-cell (profile number)
  (let ((path (numbered-path profile number)))
    (setf (state :focus) path
          (state :function) (and (rest path) (first (last path))))
    (show-profile)))

(defun heat (node)
  "0 to 3: how much of NODE's time is its own."
  (let ((share (/ (node-self node) (max 1 (node-total node)))))
    (cond ((> share 0.6) 3) ((> share 0.25) 2) ((> share 0.05) 1) (t 0))))

(defun cell-class (cell)
  (let* ((node (cell-frame cell)) (name (node-name node)))
    (format nil "cell ~a heat-~d~@[ ~a~]~@[ ~a~]"
            (cond ((null (rest (cell-path cell))) "thread")
                  ((system-name-p name) "system")
                  (t "program"))
            (heat node)
            (and (equal name (state :function)) "chosen")
            (and (> (cell-left cell) 50) "left"))))

(defun share-text (part whole)
  (format nil "~,1f%" (* 100 (/ part (max 1 whole)))))

(defun cell-html (profile cell whole)
  (let* ((node (cell-frame cell)) (name (node-name node)))
    `(:div :class ,(cell-class cell) :data-pick ,(path-number profile (cell-path cell))
           :style ,(format nil "left:~,3f%;width:~,3f%;top:~dpx" (cell-left cell)
                           (cell-width cell) (* *row-height* (cell-depth cell)))
           :data-tip ,(format nil "~a~%~a of all samples, ~a itself" name
                              (share-text (node-total node) whole)
                              (share-text (node-self node) whole))
           ,(when (> (cell-width cell) 2)
              `(:span ,(short-name name))))))

;;; Functions

(defun function-table (root)
  (let ((whole (node-total root)) (key (state :sort #'usage-self)))
    `(:table :on-pick ,(lambda (name)
                         (setf (state :function) name)
                         (show-profile))
      (:thead (:tr (:th "Function")
                   ,(sort-heading "Itself" #'usage-self key root)
                   ,(sort-heading "With callees" #'usage-total key root)
                   (:th)))
      (:tbody
       ,@(loop for usage in (rank-functions root key)
               repeat *functions-shown*
               unless (zerop (funcall key usage))
                 collect (function-row usage whole key))))))

(defun sort-heading (text key chosen root)
  `(:th :class "num" :aria-sort ,(and (eq key chosen) "descending")
        (:button :on-click ,(lambda ()
                              (setf (state :sort) key)
                              (render "functions" (function-table root)))
                 ,text)))

(defun function-row (usage whole key)
  (let ((name (usage-name usage)))
    `(:tr :aria-selected ,(and (equal name (state :function)) "true")
          (:td (:button :class "mono" :data-pick ,name :title ,name ,(short-name name)))
          (:td :class "num" ,(share-text (usage-self usage) whole))
          (:td :class "num" ,(share-text (usage-total usage) whole))
          (:td :class "share"
               (:i :style ,(format nil "width:~a" (percent (funcall key usage) (max 1 whole))))))))

(defun function-detail (profile root)
  (let ((name (state :function)))
    (if (null name)
        '((:h2 "Function")
          (:p :class "empty" "Click a function in the graph or the table to see its callers and source."))
        `((:h2 :class "mono" ,name)
          ,(callers-node (callers-in root name))
          ,(frame-listing profile name)))))

(defun callers-node (callers)
  `(:p :class "called-by" :on-pick ,(lambda (name)
                                     (setf (state :function) name)
                                     (show-profile))
      ,(if callers "Called by " "Not called in this range.")
      ,@(loop for ((name . nil) . more) on callers
              repeat 6
              collect `(:button :class "text-button mono" :data-pick ,name ,(short-name name))
              when more collect " ")))

(defun frame-listing (profile name)
  (multiple-value-bind (text line pathname package) (frame-source profile name)
    (if text
        `(:figure
          (:figcaption ,(format nil "~a, line ~:d" (file-namestring pathname) line))
          (:pre :class "code"
                ,@(highlight text package (lambda (symbol string)
                                            (declare (ignore symbol))
                                            string))))
        '(:p :class "empty" "Its source is not known, or not on this machine."))))
