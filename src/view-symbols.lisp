(in-package :icicl)

;;;; The window Symbols: packages, their symbols, and what each symbol is.

(defvar *symbols-open* nil "True while the window is there.")
(defvar *package-filter* "")
(defvar *symbol-filter* "")
(defvar *internal* nil "True to list symbols that are not exported too.")
(defvar *package-shown* (find-package :raclette))
(defvar *symbol-shown* nil)
(defvar *definition* nil "Which of the DEFINITIONS of the symbol is shown.")

(defun show-symbol (symbol)
  "Show SYMBOL in the window Symbols."
  (unless (eq (nth-value 1 (find-symbol (symbol-name symbol) (symbol-package symbol)))
              :external)
    (setf *internal* t))
  (unless (eq *package-shown* (symbol-package symbol))
    (setf *package-shown* (symbol-package symbol) *symbol-filter* ""))
  (setf *symbol-shown* symbol *symbols-open* t)
  (ui:focus-window "Symbols"))

(defun matches-p (filter name) (search filter name :test #'char-equal))

;;; Lists

(defun external-count (package)
  (let ((count 0))
    (do-external-symbols (symbol package count)
      (declare (ignore symbol))
      (incf count))))

(defun packages-matching (filter)
  "Lists of a package and the count of what it exports, a vector."
  (coerce (loop for package in (sort (list-all-packages) #'string< :key #'package-name)
                when (matches-p filter (package-name package))
                  collect package)
          'vector))

(defun package-symbols (package internal filter)
  (let ((symbols '()))
    (flet ((consider (symbol)
             (when (and (eq (symbol-package symbol) package)
                        (matches-p filter (symbol-name symbol))
                        (symbol-kinds symbol))
               (push symbol symbols))))
      (if internal
          (do-symbols (symbol package) (consider symbol))
          (do-external-symbols (symbol package) (consider symbol))))
    (sort (remove-duplicates symbols) #'string< :key #'symbol-name)))

(defun package-list ()
  (ui:text-field nil *package-filter* :hint "Filter packages" :width :fill)
  (let ((chosen (show-list "packages"
                           (cached (:packages *package-filter*) (packages-matching *package-filter*))
                           *package-shown*
                           (lambda (package)
                             (values (string-downcase (package-name package))
                                     (format-count (external-count package)))))))
    (when chosen
      (setf *package-shown* chosen *symbol-shown* nil *symbol-filter* ""))))

(defun symbol-list ()
  (ui:text-field nil *symbol-filter* :hint "Filter symbols" :width :fill)
  (ui:checkbox "Include internal" *internal*)
  (let* ((symbols (cached (:symbols *package-shown* *internal* *symbol-filter*)
                    (coerce (package-symbols *package-shown* *internal* *symbol-filter*) 'vector)))
         (chosen (show-list "symbols" symbols *symbol-shown*
                            (lambda (symbol)
                              (values (print-name symbol) (first (symbol-kinds symbol)))))))
    (when chosen (setf *symbol-shown* chosen))))

;;; One symbol

(defun symbol-links (label symbols)
  "LABEL and SYMBOLS on some lines, each to be clicked."
  (let ((chosen (links label (loop for symbol in symbols collect (cons (print-name symbol) symbol)))))
    (when chosen (show-symbol chosen))))

(defun class-symbols (classes)
  (loop for class in classes
        for name = (class-name class)
        when (and name (symbolp name) (symbol-package name)) collect name))

(defun show-class (class)
  (ignore-errors (sb-mop:finalize-inheritance class))
  (let ((slots (ignore-errors (sb-mop:class-slots class)))
        (subclasses (class-symbols (sb-mop:class-direct-subclasses class))))
    (symbol-links "Superclasses" (class-symbols (sb-mop:class-direct-superclasses class)))
    (when subclasses (symbol-links "Subclasses" subclasses))
    (when slots
      (ui:wrapped-text "Slots: ~(~{~a~^, ~}~)"
                       (mapcar (lambda (slot) (symbol-name (sb-mop:slot-definition-name slot)))
                               slots)))))

(defun describe-symbol (symbol)
  "What there is to say of SYMBOL before its source."
  (ui:dim-text "~{~a~^, ~} in ~(~a~)" (symbol-kinds symbol) (package-name (symbol-package symbol)))
  (ui:heading "~a" (print-name symbol))
  (let ((signature (cached (:signature symbol) (signature symbol))))
    (when signature (in-mono (ui:text "~a" signature))))
  (loop for (nil . text) in (cached (:documentation symbol) (documentation-of symbol))
        do (ui:wrapped-text "~a" text))
  (when (find-class symbol nil) (show-class (find-class symbol)))
  (when (and (boundp symbol) (not (keywordp symbol)))
    (ui:inspect-object (symbol-value symbol) :label "value")))

(defun definition-label (definition)
  (format nil "~a ~@[~a~]" (definition-kind definition) (definition-detail definition)))

(defun show-source (symbol)
  (let ((definitions (cached (:definitions symbol) (definitions symbol))))
    (unless (member *definition* definitions) (setf *definition* (first definitions)))
    (when (rest definitions)
      (ui:combo nil *definition* definitions :key #'definition-label :test #'eq :width :fill))
    (if (null definitions)
        (ui:dim-text "No source location was recorded.")
        (let ((listing (cached (:source *definition*)
                         (multiple-value-call #'source-listing (definition-text *definition*)))))
          (if listing
              (let ((clicked (show-listing :source listing :link t :least 240)))
                (when clicked (show-symbol clicked)))
              (ui:dim-text "Its source file is not on this machine."))))))

(defun show-machine-code (symbol)
  (let ((listing (cached (:disassembly symbol)
                   (let ((text (disassembly symbol)))
                     (when text
                       (make-listing :title "Disassembly" :text text
                                     :lines (map 'vector (lambda (line) (list (list line :text nil)))
                                                 (uiop:split-string text :separator '(#\Newline)))))))))
    (if listing
        (show-listing :machine-code listing :least 240)
        (ui:dim-text "Only functions have machine code."))))

(defun show-detail (symbol)
  (describe-symbol symbol)
  (ui:tabs ("panes")
    (ui:tab ("Source") (show-source symbol))
    (ui:tab ("Callers")
      (let ((callers (cached (:callers-of symbol) (callers symbol))))
        (if callers
            (symbol-links "" callers)
            (ui:dim-text "The compiler recorded no callers."))))
    (ui:tab ("Machine code") (show-machine-code symbol))))

(defun show-package (package)
  (ui:heading "~(~a~)" (package-name package))
  (ui:wrapped-text "~a" (or (documentation package t)
                            "Choose a symbol to see its documentation, source, callers and machine code.")))

(defun symbols-window ()
  (ui:window ("Symbols" :open *symbols-open* :width 1100 :height 680)
    (ui:child ("package-column" :width 220 :border nil :background nil) (package-list))
    (ui:same-line)
    (ui:child ("symbol-column" :width 280 :border nil :background nil) (symbol-list))
    (ui:same-line)
    (ui:child ("detail" :border nil :background nil)
      (if *symbol-shown*
          (ui:with-id (*symbol-shown*) (show-detail *symbol-shown*))
          (show-package *package-shown*)))))
