(in-package :icicl)

;;;; Saving and opening profiles: two dialogs, and the work they start, which is
;;;; done on another thread since a long profile takes a while.

(defstruct job
  (state :working)      ; then :DONE or :FAILED
  text                  ; what to say of it
  profile)              ; the one that was opened, if any

(defvar *job* nil "The latest saving or opening, or NIL.")
(defvar *dialog-asked* nil "The dialog to open in the next frame: :SAVE, :OPEN or NIL.")
(defvar *path* "" "What is written in the field for the file.")
(defvar *saved* #() "The files to choose from.")

(defun job-working-p () (and *job* (eq :working (job-state *job*))))

(defun forget-job () (setf *job* nil))

(defun start-job (text function)
  "Call FUNCTION, which sets what is to be known in the job it gets, on a new thread."
  (let ((job (make-job :text text)))
    (setf *job* job)
    (bt:make-thread
     (lambda ()
       (handler-case (progn (funcall function job)
                            (setf (job-state job) :done))
         (error (condition)
           (setf (job-text job) (princ-to-string condition)
                 (job-state job) :failed)))
       (wake))
     :name "icicl files")))

(defun begin-saving (path)
  (let ((profile *profile*) (name (uiop:native-namestring path)))
    (start-job (format nil "Saving ~a." name)
               (lambda (job)
                 (save-profile profile path)
                 (setf (job-text job) (format nil "Saved in ~a." name))))))

(defun begin-opening (path)
  (start-job (format nil "Opening ~a." (uiop:native-namestring path))
             (lambda (job) (setf (job-profile job) (open-profile path)))))

(defun finish-opening ()
  "Show the profile that was asked for, if it has been read by now."
  (when (and *job* (eq :done (job-state *job*)) (job-profile *job*))
    (stop-profile)
    (setf *profile* (job-profile *job*) *job* nil *focus* '() *function* nil)))

(defun show-job ()
  (when *job*
    (ui:with-style (:text (ui:style (if (eq :failed (job-state *job*)) :bad :text-dim)))
      (ui:wrapped-text "~a" (job-text *job*)))))

;;; Asking for a file

(defun can-save-p () (and *profile* (profile-batches *profile*) (not (job-working-p)) t))

(defun ask-to-save () (when (can-save-p) (setf *dialog-asked* :save)))
(defun ask-to-open () (unless (job-working-p) (setf *dialog-asked* :open)))

(defun path-field (fresh)
  "The field for the file. Returns true when Enter is pressed in it."
  (when fresh (focus-field :path))
  (ui:text-field :path *path* :width 640 :hint "Path of a file")
  (ui:item-entered-p))

(defun dialog-buttons (label path entered action)
  "Call ACTION with PATH when the button LABEL, or Enter, is pressed. PATH may be NIL."
  (let ((pressed (ui:with-disabled ((null path)) (ui:button label :primary t :width 90))))
    (ui:same-line)
    (cond ((and path (or pressed entered))
           (ui:close-popup)
           (funcall action path))
          ((or (ui:button "Cancel" :width 90) (rl:key-pressed-p :escape))
           (ui:close-popup)))))

(defun save-dialog (fresh)
  (let* ((entered (path-field fresh)) (path (written-path *path*))
         (taken (and path (ignore-errors (probe-file path)))))
    (ui:dim-text (if taken
                     "There is a file by that name, which will be replaced."
                     "Sources are saved for the functions you have looked at."))
    ;; Enter alone replaces nothing.
    (dialog-buttons (if taken "Replace" "Save") path (and entered (not taken)) #'begin-saving)))

(defun saved-list ()
  "Let one of the saved profiles be chosen. Returns its path when it is clicked."
  (let ((clicked nil))
    (ui:with-style (:gap-y 0)
      (ui:child ("saved" :width 640 :height 240)
        (ui:do-visible (i (length *saved*) :height (+ 4 (ui:text-height)))
          (destructuring-bind (name date path) (aref *saved* i)
            (when (choice name date nil :id i) (setf clicked path))))))
    clicked))

(defun open-dialog (fresh)
  (let ((chosen (if (plusp (length *saved*))
                    (saved-list)
                    (ui:dim-text "No profiles have been saved in the usual place.")))
        (entered (path-field fresh)))
    (cond ((pathnamep chosen)
           (ui:close-popup)
           (begin-opening chosen))
          (t (dialog-buttons "Open" (written-path *path*) entered #'begin-opening)))))

(defun list-saved ()
  (setf *saved* (map 'vector (lambda (path)
                               (list (file-namestring path)
                                     (format-date (or (ignore-errors (file-write-date path)) 0))
                                     path))
                     (saved-profiles))))

(defun archive-dialogs ()
  "Draw the dialogs while they are open, and do what was asked. Call it outside
all windows."
  (finish-opening)
  (let ((dropped (first (rl:dropped-files))) (asked (shiftf *dialog-asked* nil)))
    (when (and dropped (not (job-working-p)))
      (begin-opening (uiop:parse-native-namestring dropped)))
    (case asked
      (:save (setf *path* (suggested-path *profile*))
       (ui:open-popup "Save this profile" :modal t))
      (:open (setf *path* "")
       (list-saved)
       (ui:open-popup "Open a profile" :modal t)))
    (ui:modal ("Save this profile") (save-dialog (eq asked :save)))
    (ui:modal ("Open a profile") (open-dialog (eq asked :open)))))
