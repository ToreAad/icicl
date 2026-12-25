(in-package :icicl)

;;;; What a symbol names, where that was defined, and the text there.

;;; Kinds

(defun find-class-kind (symbol)
  (let ((class (find-class symbol nil)))
    (typecase class
      (null nil)
      (structure-class "structure")
      (built-in-class "built-in class")
      (t (if (subtypep class 'condition) "condition" "class")))))

(defun symbol-kinds (symbol)
  "Names of the kinds of things SYMBOL names, such as (\"function\")."
  (remove nil
          (list (cond ((special-operator-p symbol) "special operator")
                      ((macro-function symbol) "macro")
                      ((not (fboundp symbol)) nil)
                      ((typep (fdefinition symbol) 'generic-function) "generic function")
                      (t "function"))
                (find-class-kind symbol)
                (cond ((keywordp symbol) nil)
                      ((constantp symbol) "constant")
                      ((or (boundp symbol)
                           (eq (sb-int:info :variable :kind symbol) :special))
                       "variable")))))

(defun qualified-name (symbol)
  "SYMBOL as PACKAGE:NAME, which FIND-QUALIFIED reads back."
  (format nil "~a:~a" (package-name (symbol-package symbol)) (symbol-name symbol)))

(defun find-qualified (string)
  (let* ((colon (position #\: string))
         (package (and colon (find-package (subseq string 0 colon)))))
    (when package
      (values (find-symbol (subseq string (1+ colon)) package)))))

(defun print-name (symbol) (string-downcase (symbol-name symbol)))

(defun print-lisp (object &key (margin 78))
  (let ((*print-pretty* t) (*print-right-margin* margin) (*print-case* :downcase)
        (*print-length* 60) (*print-level* 7) (*print-circle* t))
    (handler-case (prin1-to-string object)
      (error () "#<unprintable object>"))))

(defun signature (symbol)
  (when (and (fboundp symbol) (not (special-operator-p symbol)))
    (let ((*package* (symbol-package symbol)))
      (print-lisp (cons symbol (sb-introspect:function-lambda-list symbol)) :margin 64))))

(defun documentation-of (symbol)
  "Alist of kind -> docstring."
  (loop for (doc-type . label) in '((function . "Function") (type . "Type")
                                    (variable . "Variable") (setf . "Setf"))
        for text = (ignore-errors (documentation symbol doc-type))
        when text collect (cons label text)))

(defun callers (symbol)
  "Symbols of the functions known to call SYMBOL."
  (when (and (fboundp symbol) (not (special-operator-p symbol)))
    (labels ((name-symbol (name)
               (cond ((symbolp name) name)
                     ((and (consp name) (eq (first name) 'setf)) (second name))
                     ((consp name) (some #'name-symbol (rest name))))))
      (let ((names (ignore-errors
                    (mapcar #'car (if (macro-function symbol)
                                      (sb-introspect:who-macroexpands symbol)
                                      (sb-introspect:who-calls symbol))))))
        (sort (remove-duplicates (remove-if-not #'symbol-package
                                                (remove nil (mapcar #'name-symbol names))))
              #'string< :key #'symbol-name)))))

(defun disassembly (symbol)
  (when (and (fboundp symbol) (not (special-operator-p symbol))
             (not (macro-function symbol)))
    (with-output-to-string (out) (disassemble symbol :stream out))))

;;; Definitions

(defstruct definition kind detail source)

(defun definitions (symbol)
  (loop for type in '(:function :macro :generic-function :method :class :structure
                      :condition :variable :constant :type)
        nconc (loop for source in (ignore-errors
                                   (sb-introspect:find-definition-sources-by-name symbol type))
                    repeat 60
                    when (sb-introspect:definition-source-pathname source)
                      collect (make-definition
                               :kind (substitute #\Space #\- (string-downcase type))
                               :detail (and (eq type :method)
                                            (print-lisp (sb-introspect::definition-source-description
                                                         source)))
                               :source source))))

(defun locate-source (pathname)
  "PATHNAME, or its counterpart below a loaded system's directory: libraries
built by Nix may record a directory that is not there at run time."
  (let ((pathname (translate-logical-pathname pathname)))
    (or (probe-file pathname)
        (loop for name in (asdf:already-loaded-systems)
              for root = (ignore-errors (asdf:system-source-directory name))
              when root
                do (loop for tail on (rest (pathname-directory pathname))
                         for candidate = (merge-pathnames
                                          (make-pathname :directory (cons :relative tail)
                                                         :defaults pathname)
                                          root)
                         when (probe-file candidate)
                           do (return-from locate-source candidate))))))

;;; Source text

(defvar *files* (make-hash-table :test #'equal)
  "Pathname -> (write date, text, vector of the (start . end) of its forms).")

(defun skip-blanks (text position)
  "The position of the next form at or after POSITION, past comments."
  (loop
    (setf position (or (position-if-not (lambda (c) (find c '(#\Space #\Tab #\Newline #\Return #\Page)))
                                        text :start position)
                       (return nil)))
    (cond ((char= (char text position) #\;)
           (setf position (or (position #\Newline text :start position) (return nil))))
          ((eql (search "#|" text :start2 position :end2 (min (length text) (+ position 2)))
                position)
           (setf position (+ 2 (or (search "|#" text :start2 position) (return nil)))))
          (t (return position)))))

(defun form-bounds (text)
  (let ((*read-suppress* t) (bounds (make-array 64 :adjustable t :fill-pointer 0))
        (position 0))
    (handler-case
        (loop for start = (skip-blanks text position)
              while start
              do (setf position (with-input-from-string (in text :start start)
                                  (read in)
                                  (+ start (file-position in))))
                 (vector-push-extend (cons start position) bounds))
      (error ()))
    bounds))

(defun file-forms (pathname)
  (let ((date (file-write-date pathname)) (cached (gethash pathname *files*)))
    (unless (eql date (first cached))
      (let ((text (uiop:read-file-string pathname)))
        (setf cached (list date text (form-bounds text))
              (gethash pathname *files*) cached)))
    (values (second cached) (third cached))))

(defun package-at (text position)
  "The package that the last IN-PACKAGE before POSITION names."
  (let ((start (search "(in-package " text :end2 position :from-end t :test #'char-equal)))
    (or (when start
          (let* ((from (+ start (length "(in-package ")))
                 (to (position #\) text :start from)))
            (find-package (string-upcase (string-trim "#:\"' " (subseq text from to))))))
        (find-package :cl-user))))

(defun definition-text (definition)
  "The text of DEFINITION, its line, pathname and package; or NIL."
  (let ((source (definition-source definition)))
    (toplevel-form-text (sb-introspect:definition-source-pathname source)
                        (first (sb-introspect:definition-source-form-path source)))))

(defun toplevel-form-text (file index)
  "The text of the toplevel form numbered INDEX in FILE, its line, the file's
pathname, and the package there; or NIL."
  (let ((pathname (locate-source file)))
    (when (and pathname index)
      (multiple-value-bind (text bounds) (file-forms pathname)
        (when (< index (length bounds))
          (destructuring-bind (start . end) (aref bounds index)
            (values (string-right-trim '(#\Newline #\Space) (subseq text start end))
                    (1+ (count #\Newline text :end start))
                    pathname
                    (package-at text start))))))))

;;; Highlighting

(defun constituentp (char)
  (not (find char '(#\Space #\Tab #\Newline #\Return #\( #\) #\" #\; #\' #\` #\,))))

(defun tokenize (text)
  "Split Lisp TEXT into (class . string), class being NIL for plain text."
  (let ((tokens '()) (position 0) (end (length text)))
    (flet ((take (class to)
             (push (cons class (subseq text position to)) tokens)
             (setf position to)))
      (loop while (< position end)
            for char = (char text position)
            for next = (and (< (1+ position) end) (char text (1+ position)))
            do (cond ((char= char #\;)
                      (take :comment (or (position #\Newline text :start position) end)))
                     ((and (char= char #\#) (eql next #\|))
                      (let ((close (search "|#" text :start2 position)))
                        (take :comment (if close (+ 2 close) end))))
                     ((and (char= char #\#) (eql next #\\))
                      (take :string (or (position-if-not #'constituentp text
                                                         :start (min end (+ 3 position)))
                                        end)))
                     ((char= char #\")
                      (take :string
                            (loop for i from (1+ position) below end
                                  do (case (char text i)
                                       (#\\ (incf i))
                                       (#\" (return (1+ i))))
                                  finally (return end))))
                     ((constituentp char)
                      (let ((to (or (position-if-not #'constituentp text :start position) end)))
                        (take (cond ((find char ":&") :keyword)
                                    ((digit-char-p char) :number)
                                    (t :symbol))
                              to)))
                     (t (take nil (1+ position))))))
    (nreverse tokens)))

(defun resolve-token (string package)
  "The symbol STRING names in PACKAGE, if there is one."
  (let* ((string (string-upcase (string-left-trim "#" string)))
         (colon (position #\: string)))
    (if colon
        (let ((other (find-package (subseq string 0 colon))))
          (and other (find-symbol (string-left-trim ":" (subseq string colon)) other)))
        (find-symbol string package))))

(defun highlight (text package link)
  "TEXT as nodes. LINK makes the node of a symbol that has a definition."
  (let ((links 0))
    (loop for (class . string) in (tokenize text)
          for symbol = (and (eq class :symbol) (resolve-token string package))
          collect (cond ((and symbol (eq (symbol-package symbol) (find-package :cl)))
                         `(:span :class "tok-cl" ,string))
                        ((and symbol (symbol-package symbol) (< links 250) (symbol-kinds symbol))
                         (incf links)
                         (funcall link symbol string))
                        ((member class '(nil :symbol)) string)
                        (t `(:span :class ,(format nil "tok-~(~a~)" class) ,string))))))

;;; Objects

(defun hash-table-parts (table)
  (loop for key being the hash-keys of table using (hash-value value)
        repeat 200
        collect (cons (print-lisp key) value)))

(defun object-parts (object)
  "A description of OBJECT and an alist of label -> part."
  (typecase object
    (hash-table (values (format nil "A hash table with ~:d entries." (hash-table-count object))
                        (hash-table-parts object)))
    (string (values (format nil "A string of length ~:d." (length object)) '()))
    ((or number character) (values (format nil "A ~(~a~)." (type-of object)) '()))
    (t (multiple-value-bind (description namedp parts)
           (ignore-errors (sb-impl::inspected-parts object))
         (values (string-trim '(#\Newline #\Space) (or description ""))
                 (loop for part in parts
                       for index from 0 below 200
                       collect (if (and namedp (consp part))
                                   (cons (let ((*print-case* :downcase))
                                           (princ-to-string (car part)))
                                         (cdr part))
                                   (cons (princ-to-string index) part))))))))
