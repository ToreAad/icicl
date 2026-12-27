(in-package :icicl)

;;;; What the windows of the interface share. raclette calls FRAME, in app.lisp,
;;;; whenever something happens, and all that is seen is made anew from the
;;;; variables of the program. All of that is on one thread, so nothing here
;;;; may take long: slow work is done on other threads, which then call WAKE.

(defvar *open* nil "True while the window is on the screen.")

(defun wake ()
  "Have the window drawn again. Any thread may call this."
  (when *open* (rl:call-in-window (lambda ()))))

(defvar *cache* (make-hash-table :synchronized t)
  "Name -> (keys . value), for what takes too long to do in every frame.")

(defun call-cached (name keys function)
  (let ((entry (gethash name *cache*)))
    (unless (and entry (equal keys (car entry)))
      (setf entry (cons keys (funcall function))
            (gethash name *cache*) entry))
    (cdr entry)))

(defmacro cached ((name &rest keys) &body body)
  "The value of BODY, computed again only when one of KEYS has changed."
  `(call-cached ,name (list ,@keys) (lambda () ,@body)))

;;; The look: raclette's styles, in icicl's green.

(defparameter *dark-style*
  (list* :accent #x2B8F77FF :accent-hot #x4FC0A5FF :accent-active #x237863FF
         :selected #x4FC0A550 :selection #x4FC0A560 ui:*dark-style*))
(defparameter *light-style*
  (list* :accent #x0B7261FF :accent-hot #x128A76FF :accent-active #x085A4CFF
         :selected #x0B726130 :selection #x0B726140 ui:*light-style*))

;;; Text

(defun shorten (text length)
  (if (> (length text) length)
      (concatenate 'string (subseq text 0 length) " …")
      text))

(defun width-of (text)
  (rl:text-width text :size (ui:style :font-size) :font (or (ui:style :font) rl:*font*)))

(defun write-text (text x y ink)
  "Write TEXT at X, Y in the style in use. Returns where it ends."
  (rl:draw-text text x y ink :size (ui:style :font-size) :font (or (ui:style :font) rl:*font*)))

(defun fit (text room)
  "TEXT, or as much of its beginning as is no wider than ROOM."
  (if (<= (width-of text) room)
      text
      (loop for end from (1- (length text)) downto 0
            for part = (concatenate 'string (subseq text 0 end) "…")
            when (or (zerop end) (<= (width-of part) room)) return part)))

(defmacro in-mono (&body body)
  "Show the text in BODY in the font for code."
  `(ui:with-style (:font rl:*mono-font* :font-size 13) ,@body))

(defun readings (readings)
  "Figures beside each other. Each is (label value note)."
  (loop for (label value note) in readings
        for left from 0 by 190
        do (when (plusp left) (ui:same-line :at left))
           (ui:group ()
             (ui:dim-text "~a" label)
             (ui:heading "~a" value)
             (ui:dim-text "~a" note))))

(defun links (label choices)
  "LABEL and CHOICES, a list of (text . value), on as many lines as they need.
Returns the value of the one clicked."
  (let ((room (ui:available-width)) (used (width-of label)) (chosen nil))
    (ui:dim-text "~a" label)
    (loop for (text . value) in choices
          for width = (+ (ui:style :gap-x) (width-of text))
          do (cond ((<= (+ used width) room) (ui:same-line) (incf used width))
                   (t (setf used width)))
             (when (ui:link text :id value) (setf chosen value)))
    chosen))

;;; Places to draw in

(defun area (width height)
  "Take room to draw in. Returns its x, y, width and height, as values. Whether
the mouse is there, ITEM-HOVERED-P and ITEM-CLICKED-P say."
  (ui:group () (ui:gap width height))
  (ui:item-rectangle))

(defun mouse-between-p (left right) (and (<= left (rl:mouse-x)) (< (rl:mouse-x) right)))

(defun focus-field (label)
  "Put the cursor in the text field LABEL, which is drawn next. raclette exports
nothing for this."
  (raclette.ui::activate-keyboard (ui:make-id label) :shown t))

;;; Lists

(defun choice (label note selected &key id)
  "A line to choose, with NOTE at its right. Returns true when it is clicked."
  (let ((clicked (ui:selectable (fit label (- (ui:available-width) (width-of note) 24))
                                selected :id (or id label) :close nil)))
    (multiple-value-bind (x y width) (ui:item-rectangle)
      (write-text note (- (+ x width) (width-of note) 6) (+ y 2) (ui:ink :text-dim)))
    clicked))

(defun line-pitch () "From one CHOICE to the next." (+ 4 (ui:text-height) (ui:style :gap-y)))

(defun show-list (name items chosen describe)
  "Let one of ITEMS, a vector, be chosen; return it when it is clicked. DESCRIBE
returns the label and the note of an item. When CHOSEN has changed by other
means than a click here, scroll to it."
  (let ((clicked nil))
    (ui:with-style (:gap-y 0)
      (ui:child (name)
        (let ((shown (ui:make-id :shown)) (place (position chosen items)))
          (when (and place (not (eq chosen (ui:remembered shown))))
            (setf (ui:remembered shown) chosen)
            (ui:scroll-to (* (line-pitch) (- place 5))))
          (ui:do-visible (i (length items) :height (+ 4 (ui:text-height)))
            (let ((item (aref items i)))
              (multiple-value-bind (label note) (funcall describe item)
                (when (choice label note (eq item chosen) :id item)
                  (setf clicked item (ui:remembered shown) item))))))))
    clicked))

;;; Code

(defun show-code-line (pieces link)
  "Draw a line of a LISTING. Returns the symbol in it that was clicked, if LINK."
  (multiple-value-bind (x y) (area (ui:available-width) (ui:text-height))
    (let ((hovered (and link (ui:item-hovered-p))) (clicked nil))
      (loop for (text ink symbol) in pieces
            for end = (write-text text x y (ui:ink ink))
            do (when (and hovered symbol (mouse-between-p x end))
                 (rl:set-cursor :pointer)
                 (rl:draw-rectangle x (+ y (ui:text-height) -2) (- end x) 1 (ui:ink :accent-hot))
                 (when (ui:item-clicked-p) (setf clicked symbol)))
               (setf x end))
      clicked)))

(defun wrap-line (pieces columns)
  "PIECES, a line of a LISTING, as a list of lines of at most COLUMNS characters."
  (let ((lines '()) (line '()) (room columns))
    (flet ((end-line () (push (nreverse line) lines) (setf line '() room columns)))
      (loop for (text ink symbol) in pieces
            do (when (< room (length text) (1+ columns)) (end-line))
               (loop while (> (length text) room)
                     do (push (list (subseq text 0 room) ink symbol) line)
                        (setf text (subseq text room))
                        (end-line))
               (push (list text ink symbol) line)
               (decf room (length text))))
    (nreverse (cons (nreverse line) lines))))

(defun wrapped-lines (listing columns)
  (coerce (loop for pieces across (listing-lines listing) nconc (wrap-line pieces columns))
          'vector))

(defun show-listing (name listing &key link (least 120))
  "Show LISTING, scrolling, at LEAST so high. NAME tells it from others that are
seen at the same time. Returns the symbol in it that was clicked, if LINK."
  (let ((clicked nil))
    (ui:dim-text "~a" (listing-title listing))
    (ui:same-line)
    (when (ui:small-button "Copy") (setf (rl:clipboard) (listing-text listing)))
    (in-mono
      (ui:with-style (:gap-y 1)
        (ui:child ((listing-title listing) :height (max least (ui:available-height)))
          (let* ((columns (max 20 (floor (ui:available-width) (width-of "m"))))
                 (lines (cached (name listing columns) (wrapped-lines listing columns))))
            (ui:do-visible (i (length lines))
              (let ((symbol (show-code-line (aref lines i) link)))
                (when symbol (setf clicked symbol))))))))
    clicked))
