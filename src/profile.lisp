(in-package :icicl)

;;;; The profile that is shown: batches of samples from the target,
;;;; merged into trees of calls and ranked by function.

(defstruct (node (:constructor make-node (name &optional (self 0))))
  name self (total 0) (children '()))

(defstruct batch mode elapsed count pause tree)

(defclass profile ()
  ((target :initarg :target :reader profile-target)
   (mode :initarg :mode :reader profile-mode)
   (status :initform :connecting :accessor profile-status
           :documentation ":connecting :running :stopped :failed, or :opened from a file.")
   (message :initform nil :accessor profile-message
            :documentation "Why it failed, or when the file that was opened was saved.")
   (batches :initform '() :accessor profile-batches :documentation "Newest first.")
   (sources :initform (make-hash-table :test #'equal :synchronized t) :reader profile-sources
            :documentation "Name of a function -> its LISTING, NIL or :ASKING.")))

(defvar *profile* nil "The current or latest profile, or NIL.")

(defparameter *modes* '((:cpu "CPU time") (:alloc "Allocation") (:time "Elapsed time")))
(defparameter *sample-interval* 1/200 "Seconds between samples.")
(defparameter *batches-kept* 300)

;;; Trees

(defun child-named (node name)
  (or (find name (node-children node) :key #'node-name :test #'string=)
      (let ((child (make-node name)))
        (push child (node-children node))
        child)))

(defun merge-tree (node tree)
  "Add TREE, a list (name self . children), to NODE. Returns NODE."
  (destructuring-bind (self . children) (rest tree)
    (incf (node-self node) self)
    (loop for child in children
          do (merge-tree (child-named node (first child)) child))
    node))

(defun finish-tree (node)
  "Add up the totals below NODE and put children in a lasting order."
  (setf (node-children node) (sort (node-children node) #'string< :key #'node-name)
        (node-total node) (+ (node-self node)
                             (loop for child in (node-children node)
                                   sum (node-total (finish-tree child)))))
  node)

(defun recent-batches (profile seconds)
  (loop for batch in (profile-batches profile) repeat seconds collect batch))

(defun profile-tree (profile seconds)
  "The calls of the last SECONDS."
  (let ((root (make-node "All threads")))
    (dolist (batch (recent-batches profile seconds) (finish-tree root))
      (merge-tree root (batch-tree batch)))))

(defun find-path (node path)
  "The node reached from NODE through the names in PATH, or NIL."
  (loop for name in path
        while node
        do (setf node (find name (node-children node) :key #'node-name :test #'string=)))
  node)

;;; Functions

(defstruct (usage (:constructor make-usage (name))) name (self 0) (total 0))

(defun main-child (node)
  "The child with at least 99 percent of NODE's samples, or NIL."
  (find-if (lambda (child) (>= (node-total child) (* 99/100 (node-total node))))
           (node-children node)))

(defun essential (node)
  "NODE, or the frame below it where a program starts: past the frames that
only SBCL's way of starting threads puts there, and the odd sample in them.
Second value: names passed."
  (loop with passed = '()
        with few = (/ (node-total node) 100)
        for child = (main-child node)
        while (and child (<= (node-self child) few) (system-name-p (node-name child)))
        do (push (node-name child) passed)
           (setf node child)
        finally (return (values node (reverse passed)))))

(defun usage-before-p (key)
  (let ((other (if (eq key #'usage-self) #'usage-total #'usage-self)))
    (lambda (a b)
      (let ((x (funcall key a)) (y (funcall key b)))
        (if (= x y) (> (funcall other a) (funcall other b)) (> x y))))))

(defun rank-functions (root &optional (key #'usage-self))
  "USAGE of every function a program below ROOT's threads uses, largest KEY
first. A recursive function counts once in a stack."
  (let ((table (make-hash-table :test #'equal)))
    (labels ((usage (name)
               (or (gethash name table) (setf (gethash name table) (make-usage name))))
             (walk (node above)
               (let ((usage (usage (node-name node))) (name (node-name node)))
                 (incf (usage-self usage) (node-self node))
                 (unless (member name above :test #'string=)
                   (incf (usage-total usage) (node-total node)))
                 (dolist (child (node-children node)) (walk child (cons name above))))))
      (dolist (thread (node-children root))
        (dolist (node (node-children (essential thread))) (walk node '()))))
    (sort (loop for usage being the hash-values of table collect usage)
          (usage-before-p key))))

(defun callers-in (root name)
  "Alist of caller -> samples for the function NAME, largest first."
  (let ((table (make-hash-table :test #'equal)))
    (labels ((walk (node)
               (dolist (child (node-children node))
                 (when (string= name (node-name child))
                   (incf (gethash (node-name node) table 0) (node-total child)))
                 (walk child))))
      (walk root))
    (sort (loop for caller being the hash-keys of table using (hash-value count)
                collect (cons caller count))
          #'> :key #'cdr)))

(defun name-packages (name)
  "The packages that the frame NAME mentions."
  (let ((packages '()))
    (ppcre:do-register-groups (package) ("([^\\s()'\":#]+)::?[^\\s()]" name packages)
      (push package packages))))

(defun system-name-p (name)
  "True if the frame NAME belongs to SBCL or C, not to a program or library."
  (every (lambda (package)
           (or (string= package "common-lisp") (uiop:string-prefix-p "sb-" package)))
         (name-packages name)))

(defun short-name (name)
  "NAME without package prefixes."
  (ppcre:regex-replace-all "(?<![^\\s('#])[^\\s():\"]+::?(?=[^\\s])" name ""))

;;; Measures

(defun batch-load (batch)
  "Percent of one processor for :cpu; otherwise samples a second."
  (let ((per-second (/ (* 1000 (batch-count batch)) (max 1 (batch-elapsed batch)))))
    (if (eq (batch-mode batch) :cpu)
        (* 100 per-second *sample-interval*)
        per-second)))

;;; Collecting

(defun add-batch (profile message)
  (let ((batch (apply #'make-batch message)))
    (push batch (profile-batches profile))
    (when (> (length (profile-batches profile)) *batches-kept*)
      (setf (profile-batches profile) (recent-batches profile *batches-kept*)))))

(defun follow (profile feed)
  "Add what arrives on FEED until PROFILE is stopped or its target ends."
  (loop while (eq (profile-status profile) :running)
        for message = (read-message feed)
        do (cond ((null message)
                  (when (eq (profile-status profile) :running)
                    (error "~a has ended or no longer answers."
                           (target-name (profile-target profile)))))
                 ((getf message :failure)
                  (error "Sampling failed: ~a" (getf message :failure)))
                 (t (add-batch profile message)
                    (wake)))))

(defun run-profile (profile)
  (let ((target (profile-target profile)) (feed (open-feed)))
    (handler-case
        (unwind-protect
             (progn
               (install-agent target)
               (identify target)
               (ask target (format nil "(icicl-agent:start ~d ~s ~s ~a)" (feed-port feed)
                                   (feed-key feed) (profile-mode profile) *sample-interval*))
               (accept-agent feed)
               (when (eq (profile-status profile) :connecting)
                 (setf (profile-status profile) :running))
               (follow profile feed))
          (close-feed feed))
      (error (condition)
        (setf (profile-message profile) (princ-to-string condition)
              (profile-status profile) :failed)))
    (wake)))

(defun stop-profile ()
  (when (and *profile* (member (profile-status *profile*) '(:connecting :running)))
    (setf (profile-status *profile*) :stopped)))

(defun start-profile (target mode)
  "Profile TARGET, a port number or :self, in MODE :cpu, :time or :alloc."
  (stop-profile)
  (let ((profile (make-instance 'profile
                                :mode mode
                                :target (if (eq target :self)
                                            (make-instance 'target)
                                            (make-instance 'remote-target :port target)))))
    (setf *profile* profile)
    (bt:make-thread (lambda () (run-profile profile)) :name "icicl reader")
    profile))

;;; Source

(defun frame-source (profile name)
  "Source text, line, pathname and package of the frame NAME; or NIL."
  (destructuring-bind (&optional file index)
      (ignore-errors
       (ask (profile-target profile) (format nil "(icicl-agent:where ~s)" name)))
    (when (and file index)
      (toplevel-form-text file index))))

(defun frame-listing (profile name)
  "The source of the frame NAME, NIL if it is not known, or :ASKING. The target may
take seconds to answer, so it is asked on another thread."
  (let ((sources (profile-sources profile)))
    (multiple-value-bind (listing found) (gethash name sources)
      (cond (found listing)
            (t (setf (gethash name sources) :asking)
               (bt:make-thread
                (lambda ()
                  (setf (gethash name sources)
                        (ignore-errors
                         (multiple-value-call #'source-listing (frame-source profile name))))
                  (wake))
                :name "icicl source")
               :asking)))))
