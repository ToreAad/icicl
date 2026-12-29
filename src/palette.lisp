(in-package :icicl)

;;;; Ctrl K: go to any window, action or definition in the image.

(defvar *index* #() "Lowercase name and symbol of everything worth finding.")

(defun build-index ()
  (let ((seen (make-hash-table :test #'eq))
        (own (find-package :icicl)))
    (flet ((consider (symbol)
             (when (and (symbol-package symbol) (symbol-kinds symbol))
               (setf (gethash symbol seen) t))))
      (dolist (package (list-all-packages))
        (unless (eq package (find-package :keyword))
          (do-external-symbols (symbol package) (consider symbol))))
      (do-symbols (symbol own)
        (when (eq (symbol-package symbol) own) (consider symbol))))
    (setf *index* (coerce (loop for symbol being the hash-keys of seen
                                collect (cons (print-name symbol) symbol))
                          'vector))))

(defun search-index (query count)
  "The COUNT best matches: exact, then prefix, then anywhere; short names first."
  (let ((matches '()))
    (loop for (name . symbol) across *index*
          for position = (search query name)
          when position
            do (push (cons (+ (length name)
                              (cond ((string= name query) 0)
                                    ((zerop position) 100)
                                    (t 1000)))
                           symbol)
                     matches))
    (loop for (nil . symbol) in (sort matches #'< :key #'car)
          repeat count
          collect symbol)))

(defvar *query* "")
(defvar *choice* 0 "The number of the item chosen.")
(defvar *palette-asked* nil "True to open the palette in the next frame.")

(defun use-style (style) (setf ui:*style* style))

(defun switch-style ()
  (use-style (if (eq ui:*style* *light-style*) *dark-style* *light-style*)))

(defun palette-actions ()
  "Lists of a title, what kind of thing it is, and a function that does it."
  (append
   (loop for title in '("Profile" "Calls" "Functions" "Function")
         collect (let ((title title))
                   (list title "Window" (lambda () (ui:focus-window title)))))
   (list (list "This image" "Window"
               (lambda () (setf *image-open* t) (ui:focus-window "This image")))
         (list "Symbols" "Window"
               (lambda () (setf *symbols-open* t) (ui:focus-window "Symbols")))
         (list "Listener" "Window"
               (lambda () (setf *listener-open* t) (ui:focus-window "Listener")))
         (list "Open a profile" "Action" #'ask-to-open)
         (list "Save this profile" "Action" #'ask-to-save)
         (list "Switch light/dark" "Action" #'switch-style)
         (list "Collect garbage" "Action" (lambda () (sb-ext:gc :full t))))))

(defun symbol-item (symbol)
  "SYMBOL as an item of the palette."
  (let ((kind (first (symbol-kinds symbol))) (package (package-name (symbol-package symbol))))
    (list (print-name symbol)
          (format nil "~a in ~(~a~)" kind package)
          (lambda () (show-symbol symbol)))))

(defun palette-items (query)
  "What matches QUERY, a vector of lists as PALETTE-ACTIONS has them."
  (let ((query (string-downcase (string-trim " " query))))
    (coerce
     (append (remove-if-not (lambda (item) (matches-p query (first item))) (palette-actions))
             (when (> (length query) 1)
               (mapcar #'symbol-item (search-index query 40))))
     'vector)))

(defun open-palette ()
  (build-index)
  (setf *query* "" *choice* 0)
  (ui:open-popup "palette" :x (max 0 (/ (- (rl:window-width) 580) 2)) :y 80))

(defun move-choice (step count)
  (setf *choice* (max 0 (min (+ *choice* step) (1- count))))
  t)

(defun palette-list (items moved)
  "Show ITEMS, scrolled to the choice if it has MOVED. Returns the one clicked."
  (let ((clicked nil))
    (ui:with-style (:gap-y 0)
      (ui:child ("items" :width 560 :height 400 :border nil :background nil)
        (when moved (ui:scroll-to (* (line-pitch) (- *choice* 5))))
        (ui:do-visible (i (length items) :height (+ 4 (ui:text-height)))
          (destructuring-bind (title note action) (aref items i)
            (when (choice title note (= i *choice*) :id i) (setf clicked action))))))
    clicked))

(defun palette-body (fresh)
  (when fresh (focus-field :query))
  (when (ui:text-field :query *query* :width 560
                       :hint (format nil "Find a window, an action or one of ~:d definitions"
                                     (length *index*)))
    (setf *choice* 0))
  (let* ((entered (ui:item-entered-p))
         (items (cached (:palette *query* *index*) (palette-items *query*)))
         (count (length items))
         (moved (cond ((rl:key-pressed-p :down :repeat t) (move-choice 1 count))
                      ((rl:key-pressed-p :up :repeat t) (move-choice -1 count))))
         (action (or (palette-list items moved)
                     (and entered (< *choice* count) (third (aref items *choice*))))))
    (when (zerop count) (ui:dim-text "Nothing by that name."))
    (when (or action (rl:key-pressed-p :escape)) (ui:close-popup))
    (when action (funcall action))))

(defun palette ()
  "Draw the palette while it is open. Call it outside all windows."
  (let ((asked (or (shiftf *palette-asked* nil) (ui:shortcut-p "Ctrl+K"))))
    (when asked (open-palette))
    (ui:popup ("palette") (palette-body asked))))
