(in-package :icicl)

;;;; Ctrl K: go to any view, action or definition in the image.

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

(defun palette-actions ()
  (append
   (loop for (view nil title) in *views*
         collect (let ((view view))
                   (list title "View" (lambda () (navigate view)))))
   (list (list "Switch light/dark" "Action" #'switch-theme)
         (list "Collect garbage" "Action"
               (lambda () (sb-ext:gc :full t) (show-toast "Collected")))
         (list "Reset accent and name" "Action"
               (lambda () (setf *wordmark* "icicl" (accent) nil) (refresh))))))

(defun palette-items ()
  (let ((query (string-downcase (string-trim " " (state :query "")))))
    (append (remove-if-not (lambda (item) (matches-p query (first item))) (palette-actions))
            (when (> (length query) 1)
              (loop for symbol in (search-index query 40)
                    collect (let ((symbol symbol))
                              (list (print-name symbol)
                                    (format nil "~a in ~(~a~)" (first (symbol-kinds symbol))
                                            (package-name (symbol-package symbol)))
                                    (lambda () (show-symbol symbol)))))))))

(defun toggle-palette ()
  (if (state :palette) (close-palette) (open-palette)))

(defun close-palette ()
  (setf (state :palette) nil)
  (render "palette"))

(defun open-palette ()
  (build-index)
  (setf (state :palette) t (state :query) "" (state :choice) 0)
  (render "palette"
          `(:div :class "backdrop" :on-click ,#'close-palette)
          `(:div :class "palette" :role "dialog" :aria-label "Go to anything"
             (:input :id "palette-input" :type "text" :autocomplete "off" :spellcheck "false"
                     :placeholder ,(format nil "Find a view, an action or one of ~:d definitions"
                                           (length *index*))
                     :on-input ,(lambda (value)
                                  (setf (state :query) value (state :choice) 0)
                                  (render-palette-items))
                     :on-keys ,(list (cons "arrowdown" (lambda () (move-choice 1)))
                                     (cons "arrowup" (lambda () (move-choice -1)))
                                     (cons "enter" #'choose-current)
                                     (cons "escape" #'close-palette)))
             (:div :id "palette-items" :class "palette-items")))
  (render-palette-items)
  (clog:focus (element "palette-input")))

(defun move-choice (step)
  (setf (state :choice)
        (max 0 (min (+ step (state :choice 0)) (1- (length (palette-items))))))
  (render-palette-items)
  (clog:execute (element (format nil "choice-~d" (state :choice)))
                "scrollIntoView({block:'nearest'})"))

(defun choose (item)
  (close-palette)
  (funcall (third item)))

(defun choose-current ()
  ;; The last keystrokes may still be on their way through ON-INPUT.
  (setf (state :query) (clog:value (element "palette-input")))
  (let ((item (nth (state :choice 0) (palette-items))))
    (when item (choose item))))

(defun render-palette-items ()
  (render "palette-items"
          (or (loop for item in (palette-items)
                    for index from 0
                    collect (let ((item item))
                              `(:button :id ,(format nil "choice-~d" index) :class "row"
                                        :tabindex "-1"
                                        :aria-current ,(and (= index (state :choice 0)) "true")
                                        :on-click ,(lambda () (choose item))
                                        (:span ,(first item)) (:small ,(second item)))))
              '((:p :class "empty" "Nothing by that name.")))))
