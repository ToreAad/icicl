(in-package :icicl)

;;;; Packages, their symbols, and what each symbol is.

(defparameter *symbols-shown* 400)

(defun view-symbols ()
  (unless (state :package) (setf (state :package) (find-package :clog)))
  (render "view"
          `(:section :class "column packages"
             (:input :type "search" :placeholder "Filter packages" :aria-label "Filter packages"
                     :value ,(state :package-filter "")
                     :on-input ,(lambda (value)
                                  (setf (state :package-filter) value)
                                  (render-packages)))
             (:div :id "packages" :class "list"))
          `(:section :class "column symbols"
             (:input :type "search" :placeholder "Filter symbols" :aria-label "Filter symbols"
                     :value ,(state :symbol-filter "")
                     :on-input ,(lambda (value)
                                  (setf (state :symbol-filter) value)
                                  (render-symbol-list)))
             (:div :id "symbols" :class "list"))
          '(:article :id "detail" :class "detail"))
  (render-symbols)
  (show-current-rows))

(defun show-current-rows ()
  "Scroll the lists to what is chosen in them."
  (dolist (list '("packages" "symbols"))
    (clog:js-execute (session-body *session*)
                     (format nil "$('#~a [aria-current]').each(function(){this.scrollIntoView({block:'center'})})"
                             list))))

(defun render-symbols ()
  (render-packages)
  (render-symbol-list)
  (render-detail))

(defun matches-p (filter name) (search filter name :test #'char-equal))

(defun external-count (package)
  (let ((count 0))
    (do-external-symbols (symbol package count)
      (declare (ignore symbol))
      (incf count))))

(defun row (current function &rest content)
  `(:button :class "row" :aria-current ,(and current "true") :on-click ,function ,@content))

(defun render-packages ()
  (let ((filter (state :package-filter "")))
    (render "packages"
            (loop for package in (sort (list-all-packages) #'string< :key #'package-name)
                  for name = (package-name package)
                  when (matches-p filter name)
                    collect (let ((package package))
                              (row (eq package (state :package))
                                   (lambda ()
                                     (setf (state :package) package
                                           (state :symbol) nil
                                           (state :symbol-filter) "")
                                     (view-symbols))
                                   `(:span ,(string-downcase name))
                                   `(:small ,(format-count (external-count package)))))))))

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

(defun render-symbol-list ()
  (let* ((internal (state :internal))
         (symbols (package-symbols (state :package) internal (state :symbol-filter "")))
         (count (length symbols)))
    (render "symbols"
            `(:div :class "list-note"
               (:span ,(if (> count *symbols-shown*)
                           (format nil "First ~d of ~:d" *symbols-shown* count)
                           (format nil "~:d defined" count)))
               (:button :class "text-button"
                        :on-click ,(lambda ()
                                     (setf (state :internal) (not internal))
                                     (render-symbol-list))
                        ,(if internal "Exported only" "Include internal")))
            (if (null symbols)
                '(:p :class "empty" "No definitions match. Include internal symbols or change the filter.")
                (loop for symbol in symbols
                      repeat *symbols-shown*
                      collect (let ((symbol symbol))
                                (row (eq symbol (state :symbol))
                                     (lambda () (show-symbol symbol))
                                     `(:span ,(print-name symbol))
                                     `(:small ,(first (symbol-kinds symbol))))))))))

;;; One symbol

(defun symbol-link (symbol text)
  (link :symbols text :symbol symbol :class "ref"))

(defun render-detail ()
  (let ((symbol (state :symbol)))
    (if (null symbol)
        (render "detail"
                `(:div :class "blank"
                   (:h1 ,(string-downcase (package-name (state :package))))
                   (:p ,(or (documentation (state :package) t)
                            "Choose a symbol to see its documentation, source, callers and machine code."))))
        (let ((definitions (definitions symbol)))
          (render "detail"
                  `(:header
                    (:p :class "kinds" ,(format nil "~{~a~^, ~} in ~(~a~)" (symbol-kinds symbol)
                                                (package-name (symbol-package symbol))))
                    (:h1 ,(print-name symbol))
                    ,(let ((signature (signature symbol)))
                       (when signature `(:pre :class "signature" ,signature))))
                  (loop for (label . text) in (documentation-of symbol)
                        collect `(:p :class "doc" :title ,label ,text))
                  (class-section symbol)
                  (value-section symbol)
                  `(:div :class "tabs" :role "tablist"
                     ,@(loop for (pane title) in '((:source "Source") (:callers "Callers")
                                                   (:code "Machine code"))
                             collect (pane-tab pane title)))
                  '(:div :id "pane"))
          (render-pane symbol definitions)))))

(defun pane-tab (pane title)
  `(:button :role "tab" :class "tab"
            :aria-selected ,(if (eq pane (state :pane :source)) "true" "false")
            :on-click ,(lambda () (setf (state :pane) pane) (render-detail))
            ,title))

(defun class-links (classes)
  (loop for (class . more) on classes
        for name = (class-name class)
        when (and name (symbolp name) (symbol-package name))
          collect (symbol-link name (print-name name))
          and collect (if more ", " "")))

(defun class-section (symbol)
  (let ((class (find-class symbol nil)))
    (when class
      (ignore-errors (sb-mop:finalize-inheritance class))
      (let ((slots (ignore-errors (sb-mop:class-slots class)))
            (subclasses (sb-mop:class-direct-subclasses class)))
        `(:dl :class "class"
          (:div (:dt "Superclasses") (:dd ,@(class-links (sb-mop:class-direct-superclasses class))))
          ,(when subclasses
             `(:div (:dt "Subclasses") (:dd ,@(class-links subclasses))))
          ,(when slots
             `(:div (:dt "Slots")
                    (:dd :class "mono"
                         ,(format nil "~(~{~a~^, ~}~)"
                                  (mapcar (lambda (slot)
                                            (symbol-name (sb-mop:slot-definition-name slot)))
                                          slots))))))))))

(defun value-section (symbol)
  (when (and (boundp symbol) (not (keywordp symbol)))
    (let ((value (symbol-value symbol)))
      `(:div :class "value"
        (:pre ,(let ((text (print-lisp value)))
                 (if (> (length text) 600)
                     (concatenate 'string (subseq text 0 600) " …")
                     text)))
        (:button :class "text-button"
                 :on-click ,(lambda () (inspect-object value) (navigate :listener))
                 "Inspect value")))))

(defun render-pane (symbol definitions)
  (render "pane"
          (ecase (state :pane :source)
            (:source (source-pane definitions))
            (:callers
             (let ((callers (callers symbol)))
               (if callers
                   `(:ul :class "callers"
                         ,@(loop for caller in callers
                                 collect `(:li ,(symbol-link caller (print-name caller))
                                               (:small ,(string-downcase
                                                         (package-name (symbol-package caller)))))))
                   '(:p :class "empty" "The compiler recorded no callers."))))
            (:code
             (let ((text (disassembly symbol)))
               (if text
                   `(:pre :class "code" ,text)
                   '(:p :class "empty" "Only functions have machine code.")))))))

(defun source-pane (definitions)
  (if (null definitions)
      '(:p :class "empty" "No source location was recorded.")
      (let ((chosen (or (nth (state :definition 0) definitions) (first definitions))))
        (list
         (when (rest definitions)
           `(:div :class "definitions"
              ,@(loop for definition in definitions
                      for index from 0
                      collect (let ((index index))
                                (row (eq definition chosen)
                                     (lambda ()
                                       (setf (state :definition) index)
                                       (render-detail))
                                     `(:span ,(definition-kind definition) " "
                                             ,(or (definition-detail definition) "")))))))
         (source-listing chosen)))))

(defun source-listing (definition)
  (multiple-value-bind (text line pathname package) (definition-text definition)
    (if text
        `(:figure
          (:figcaption ,(format nil "~a, line ~:d" (file-namestring pathname) line))
          (:pre :class "code" ,@(highlight text package #'symbol-link)))
        `(:p :class "empty"
             ,(format nil "The source file ~a is not on this machine."
                      (file-namestring (sb-introspect:definition-source-pathname
                                        (definition-source definition))))))))
