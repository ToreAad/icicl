(in-package :icicl)

;;;; Saving and opening profiles: two dialogs, and the work they start, which is
;;;; done on another thread since a long profile takes a while.

(defstruct job
  (state :working)      ; then :DONE or :FAILED
  text                  ; what to say of it
  profile               ; the one that was opened, if any
  thread                ; where it is done
  saving)               ; true if it writes a file

(defvar *job* nil "The latest saving or opening, or NIL.")
(defvar *dialog-asked* nil "The dialog to open: :SAVE, :OPEN or NIL.")
(defvar *dialog-opened* nil "The dialog that opened in the last frame, if any.")
(defvar *to-save* nil "The profile that the dialog for saving is about.")
(defvar *path* "" "What is written in the field for the file.")
(defvar *saved* #() "The files to choose from.")

(defun job-working-p () (and *job* (eq :working (job-state *job*))))

(defun saving-p () (and (job-working-p) (job-saving *job*) t))

(defun forget-job ()
  "Say no more of the latest saving or opening. A saving that is under way is
kept, since FINISH-SAVING is to wait for it."
  (unless (saving-p) (setf *job* nil)))

(defun start-job (text function &key saving)
  "Call FUNCTION, which sets what is to be known in the job it gets, on a new thread."
  (let ((job (make-job :text text :saving saving)))
    (setf *job* job
          (job-thread job)
          (bt:make-thread
           (lambda ()
             ;; Not only errors: a full stack or heap is none, and would end icicl.
             (handler-case (progn (funcall function job)
                                  (setf (job-state job) :done))
               (serious-condition (condition)
                 (setf (job-text job) (princ-to-string condition)
                       (job-state job) :failed)))
             (wake))
           :name "icicl files"))
    job))

(defun begin-saving (path &optional (profile *profile*))
  (let ((name (uiop:native-namestring path)))
    (start-job (format nil "Saving ~a." name)
               (lambda (job)
                 (save-profile profile path)
                 (setf (job-text job) (format nil "Saved in ~a." name)))
               :saving t)))

(defun finish-saving ()
  "Wait until the profile that is being saved is in its file. When icicl ends,
the thread that writes ends with it, wherever it is."
  (when (saving-p) (bt:join-thread (job-thread *job*))))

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
  "The field for the file. Returns true when Enter is pressed in it. If FRESH,
it gets the keyboard."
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
    (dialog-buttons (if taken "Replace" "Save") path (and entered (not taken))
                    (lambda (path) (begin-saving path *to-save*)))))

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

(defun dialog-open-p ()
  (or (ui:popup-open-p "Save this profile") (ui:popup-open-p "Open a profile")))

(defun archive-dialogs ()
  "Draw the dialogs while they are open, and do what was asked. Call it outside
all windows."
  (finish-opening)
  (let* ((dropped (first (rl:dropped-files)))
         (asked (shiftf *dialog-asked* nil))
         ;; The field gets the keyboard in the frame after the one where the dialog
         ;; opens. An Enter that chose Save in a menu or on a button is then over,
         ;; and says nothing of the path; and when a menu closes, the keyboard is
         ;; taken back to where it was, at the end of that frame.
         (fresh (shiftf *dialog-opened* nil))
         (opening (cond ((dialog-open-p) nil) ; it is to be answered first
                        ((and dropped (not (job-working-p)))
                         (begin-opening (uiop:parse-native-namestring dropped))
                         nil)
                        (t asked))))
    (case opening
      ;; The profile is the one there is now, whatever is shown when Save is pressed.
      (:save (setf *to-save* *profile* *path* (suggested-path *profile*))
       (ui:open-popup "Save this profile" :modal t))
      (:open (setf *path* "")
       (list-saved)
       (ui:open-popup "Open a profile" :modal t)))
    (setf *dialog-opened* opening)
    (ui:modal ("Save this profile") (save-dialog (eq fresh :save)))
    (ui:modal ("Open a profile") (open-dialog (eq fresh :open)))))
