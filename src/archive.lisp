(in-package :icicl)

;;;; Profiles in files. A file is one list, as text, with a batch on each line:
;;;;
;;;;   (:icicl-profile 1 :mode :cpu :program "..." :saved 3976000000
;;;;    :sources ((name title text) ...) :batches ((:mode :cpu ...) ...))
;;;;
;;;; Batches are as the agent sends them, newest first. The sources are those that
;;;; were looked at, since the program may be gone when the file is opened.

(defparameter *archive-version* 1)

(defclass absent-target (target) ()
  (:documentation "The program that a profile from a file is of."))

(defmethod ask ((target absent-target) text)
  (declare (ignore text))
  (error "~a is known only from a file." (target-name target)))

;;; Writing

(defun batch-message (batch)
  "BATCH as the agent sent it."
  (list :mode (batch-mode batch) :elapsed (batch-elapsed batch) :count (batch-count batch)
        :pause (batch-pause batch) :tree (batch-tree batch)))

(defun known-sources (profile)
  "Lists of the name of a function, and the title and text of its source."
  (let ((sources (profile-sources profile)))
    (sb-ext:with-locked-hash-table (sources)
      (loop for name being the hash-keys of sources using (hash-value listing)
            when (listing-p listing)
              collect (list name (listing-title listing) (listing-text listing))))))

(defun print-profile (profile out)
  (with-standard-io-syntax
    ;; Not readably, which for some strings is a notation of SBCL's own.
    (let ((*package* (find-package :keyword)) (*print-readably* nil))
      (format out "(:icicl-profile ~d :mode ~s :program ~s :saved ~d~% :sources (~{~s~^~%  ~})~% :batches (~{~s~^~%  ~}))~%"
              *archive-version* (profile-mode profile) (target-name (profile-target profile))
              (get-universal-time) (known-sources profile)
              (mapcar #'batch-message (profile-batches profile))))))

(defun save-profile (profile path)
  "Write PROFILE to PATH. A file that is there is replaced once all is written."
  (let* ((name (uiop:native-namestring path))
         (part (format nil "~a.~36r.part" name (random (expt 36 8) (make-random-state t))))
         (written nil))
    (ensure-directories-exist path)
    (unwind-protect
         (progn
           (with-open-file (out (uiop:parse-native-namestring part)
                                :direction :output :if-exists :error :external-format :utf-8)
             (print-profile profile out))
           (sb-posix:rename part name)
           (setf written t))
      (unless written (ignore-errors (sb-posix:unlink part))))
    path))

;;; Reading

(defun list-of-p (test object)
  "True if OBJECT is a proper list, and TEST is true of all in it."
  (and (listp object) (ignore-errors (list-length object)) (every test object)))

(defparameter *tree-depth* 1000
  "How deep a tree in a file may be. The trees that are drawn and merged are walked
by functions that call themselves, and sb-sprof keeps some 60 frames of a stack.")

(defun tree-p (object &optional (room *tree-depth*))
  "True if OBJECT is (name count . trees), and no deeper than ROOM."
  (and (plusp room)
       (list-of-p #'identity object)
       (stringp (first object))
       (typep (second object) 'unsigned-byte)
       (every (lambda (child) (tree-p child (1- room))) (cddr object))))

(defun source-p (object)
  (and (list-of-p #'stringp object) (= 3 (length object))))

(defun batch-message-p (object)
  (and (list-of-p #'identity object)
       (evenp (length object))
       (destructuring-bind (&key mode elapsed count pause tree &allow-other-keys) object
         (and (assoc mode *modes*)
              (every (lambda (number) (typep number 'unsigned-byte)) (list elapsed count pause))
              (tree-p tree)))))

(defparameter *archive-start* "(:icicl-profile ")

(defun refuse-character (stream character)
  (declare (ignore stream))
  (error "There is a ~a outside the strings." character))

(defvar *archive-readtable*
  (let ((readtable (copy-readtable nil)))
    (dolist (character '(#\# #\' #\` #\,) readtable)
      (set-macro-character character #'refuse-character nil readtable)))
  "Reads what PRINT-PROFILE writes: lists, strings, numbers and keywords, and none
of the characters that mean more. With #1= a list could contain itself, #100000000()
is a vector of that size, and for each ' the reader calls itself, as it does for
each list.")

(defun nested-within-p (text limit)
  "True if no list in TEXT is inside more than LIMIT others, itself counted. This
is found out before the text is read, since the reader calls itself for each
list, and a full stack cannot always be recovered from."
  (let ((depth 0) (escaped nil) (within nil)) ; WITHIN: NIL, the " or | that ends it, or :COMMENT
    (loop for character across text
          do (cond (escaped (setf escaped nil))
                   ((eq within :comment) (when (eql character #\Newline) (setf within nil)))
                   ((eql character #\\) (setf escaped t))
                   (within (when (eql character within) (setf within nil)))
                   (t (case character
                        ((#\" #\|) (setf within character))
                        (#\; (setf within :comment))
                        (#\( (when (> (incf depth) limit) (return nil)))
                        (#\) (decf depth)))))
          finally (return t))))

(defun archive-start-p (path)
  "True if the file PATH begins as a profile does. No more of it is read: it may
be anything, of any size."
  (with-open-file (in path :external-format :utf-8)
    (let ((start (make-string (length *archive-start*))))
      (and (= (length start) (read-sequence start in))
           (string= start *archive-start*)))))

(defun read-archive (path)
  "The list in the file PATH. It is not evaluated, whatever is in it."
  (let ((text (handler-case (and (archive-start-p path)
                                 (uiop:read-file-string path :external-format :utf-8))
                (file-error () (error "~a cannot be read." (uiop:native-namestring path)))
                (stream-error () nil))))
    (unless text
      (error "~a is not a profile saved by icicl." (file-namestring path)))
    ;; A tree is in the list of a batch, in that of the batches, in that of the file.
    (or (and (nested-within-p text (+ 3 *tree-depth*))
             (ignore-errors (let ((*readtable* *archive-readtable*)) (read-plainly text))))
        (error "~a is damaged." (file-namestring path)))))

(defun archived-profile (&key mode program saved sources batches)
  "A profile of what a file has, or NIL if that is not as it should be."
  (when (and (assoc mode *modes*) (stringp program) (typep saved 'unsigned-byte)
             (list-of-p #'source-p sources) (list-of-p #'batch-message-p batches))
    (let ((profile (make-instance 'profile :mode mode :target (make-instance 'absent-target))))
      (setf (target-name (profile-target profile)) program
            (profile-status profile) :opened
            (profile-message profile) (format-date saved)
            (profile-batches profile) (loop for batch in batches
                                            collect (apply #'make-batch batch)))
      (loop for (name title text) in sources
            do (setf (gethash name (profile-sources profile))
                     (make-listing :title title :text text
                                   :lines (token-lines text (find-package :cl-user)))))
      profile)))

(defun open-profile (path)
  "The profile that SAVE-PROFILE wrote to PATH."
  (let* ((archive (read-archive path)) (version (ignore-errors (second archive))))
    (unless (eql version *archive-version*)
      (error "~a was saved by another version of icicl." (file-namestring path)))
    (or (ignore-errors (apply #'archived-profile (cddr archive)))
        (error "~a is damaged." (file-namestring path)))))

;;; Names of files

(defun format-date (time &optional (control "~d-~2,'0d-~2,'0d ~2,'0d:~2,'0d"))
  (multiple-value-bind (second minute hour day month year) (decode-universal-time time)
    (format nil control year month day hour minute second)))

(defun archive-directory () (uiop:xdg-data-home "icicl/"))

(defun suggested-path (profile)
  "Text of a path for PROFILE, with the name of the program and the time."
  (let* ((name (target-name (profile-target profile)))
         (program (ppcre:regex-replace-all "[^\\w.-]+" (subseq name 0 (position #\, name)) "-")))
    (format nil "~a~a-~a.icicl" (uiop:native-namestring (archive-directory)) program
            (format-date (get-universal-time) "~d~2,'0d~2,'0d-~2,'0d~2,'0d~2,'0d"))))

(defun written-path (text)
  "The pathname that TEXT means to a person, or NIL if it names no file."
  (let* ((text (string-trim " " text))
         (text (if (uiop:string-prefix-p "~/" text)
                   (concatenate 'string (uiop:native-namestring (user-homedir-pathname))
                                (subseq text 2))
                   text))
         (path (ignore-errors (uiop:parse-native-namestring text))))
    (when (and path (pathname-name path))
      (merge-pathnames path (uiop:getcwd)))))

(defun saved-profiles ()
  "Paths of the files where icicl saves by itself, newest first."
  (mapcar #'cdr (sort (loop for path in (uiop:directory-files (archive-directory) "*.icicl")
                            collect (cons (or (ignore-errors (file-write-date path)) 0) path))
                      #'> :key #'car)))
