(in-package :icicl)

;;;; Views are functions that return s-expressions:
;;;;
;;;;   (:button :class "btn" :on-click #'collect "Collect garbage")
;;;;
;;;; RENDER turns a tree into HTML, sends it to a region of the page only if
;;;; it changed, and binds the closures in it to browser events through CLOG.

(defvar *session* nil "The browser window the current code runs for.")

(defclass session ()
  ((body :initarg :body :reader session-body)
   (regions :initform (make-hash-table :test #'equal) :reader session-regions
            :documentation "Region id -> the HTML the browser has.")
   (handlers :initform (make-hash-table :test #'equal) :reader session-handlers
             :documentation "\"id:event\" -> closure.")
   (state :initform (make-hash-table) :reader session-state)))

(defun state (key &optional default)
  "Per-window state, SETFable."
  (gethash key (session-state *session*) default))

(defun (setf state) (value key &optional default)
  (declare (ignore default))
  (setf (gethash key (session-state *session*)) value))

;;; Trees to HTML

(defun escape-html (string)
  (with-output-to-string (out)
    (loop for char across string
          do (case char
               (#\& (write-string "&amp;" out))
               (#\< (write-string "&lt;" out))
               (#\> (write-string "&gt;" out))
               (#\" (write-string "&quot;" out))
               (#\' (write-string "&#39;" out))
               (t (write-char char out))))))

(defstruct (emitter (:conc-name em-))
  (out (make-string-output-stream))
  prefix
  (count 0)
  (bindings '())                        ; (id event argument tag)
  (ids '()))

(defparameter *void-tags* '(:input :br :hr :img :path :line))

(defun event-attribute-p (key)
  (member key '(:on-click :on-input :on-keys :on-pick)))

(defun emit (node em)
  (cond ((null node))
        ((stringp node) (write-string (escape-html node) (em-out em)))
        ((atom node) (emit (princ-to-string node) em))
        ((eq (first node) :raw) (write-string (second node) (em-out em)))
        ((keywordp (first node)) (emit-element node em))
        (t (dolist (child node) (emit child em)))))

(defun emit-element (node em)
  (let* ((tag (first node))
         (out (em-out em))
         (name (string-downcase tag))
         (rest (rest node))
         (attributes (loop while (keywordp (first rest))
                           collect (cons (pop rest) (pop rest))))
         (events (remove-if-not (lambda (a) (and (event-attribute-p (car a)) (cdr a)))
                                attributes))
         (id (cdr (assoc :id attributes))))
    (cond (id (push id (em-ids em)))
          (events (setf id (format nil "~a-~d" (em-prefix em) (incf (em-count em))))
                  (push (cons :id id) attributes)))
    (format out "<~a" name)
    (loop for (key . value) in attributes
          unless (or (null value) (event-attribute-p key))
            do (if (eq value t)
                   (format out " ~(~a~)" key)
                   (format out " ~(~a~)=\"~a\"" key (escape-html (princ-to-string value)))))
    (write-char #\> out)
    (loop for (event . argument) in events
          do (push (list id event argument tag) (em-bindings em)))
    (unless (member tag *void-tags*)
      (dolist (child rest) (emit child em))
      (format out "</~a>" name))
    (when (member tag '(:path :line))   ; SVG has no void tags
      (format out "</~a>" name))))

(defun tree-html (prefix nodes)
  "The HTML of NODES, their event bindings, and the ids they contain."
  (let ((em (make-emitter :prefix prefix)))
    (emit nodes em)
    (values (get-output-stream-string (em-out em))
            (nreverse (em-bindings em))
            (em-ids em))))

;;; Events

(defun call-in-session (session function &rest arguments)
  "Call FUNCTION for SESSION. CLOG runs each event in its own thread, so take
the window's lock; and collect what is sent into one websocket message."
  (let ((*session* session)
        (body (session-body session)))
    (flet ((run (function &rest arguments)
             (clog:with-sync-event (body)
               (clog:with-connection-cache (body)
                 (apply function arguments)))))
      (handler-case (apply #'run function arguments)
        (error (condition)
          (ignore-errors (run 'show-toast (princ-to-string condition) :error)))))))

(defun element (id)
  "The CLOG object for the element with ID in the current window."
  (clog:attach-as-child (session-body *session*) id :clog-type 'clog:clog-form-element))

(defun key-filter (names)
  "JavaScript that drops every keydown but NAMES, such as \"mod+k\" or \"enter\"."
  (format nil "var k=((e.ctrlKey||e.metaKey)?'mod+':'')+(e.shiftKey?'shift+':'')~
               +(e.key||'').toLowerCase();~
               if([~{'~a'~^,~}].indexOf(k)<0)return;e.preventDefault();" names))

(defun handler (id event)
  "What the current window does on EVENT at the element ID, SETFable."
  (gethash (format nil "~a:~(~a~)" id event) (session-handlers *session*)))

(defun (setf handler) (function id event)
  (setf (gethash (format nil "~a:~(~a~)" id event) (session-handlers *session*)) function))

(defun handle-key (id key)
  (let ((action (cdr (assoc key (handler id :on-keys) :test #'equal))))
    (when action (funcall action))))

(defun bind (id event argument tag)
  "Bind EVENT on the element ID. The closure is looked up when the event
arrives, so rendering the same HTML again needs no traffic."
  (let* ((session *session*)
         (target (if (eq tag :body) (session-body session) (element id))))
    (flet ((fire (&rest arguments)
             (call-in-session session
                              (lambda ()
                                (let ((function (handler id event)))
                                  (when function (apply function arguments)))))))
      (ecase event
        (:on-click
         ;; A link stays a link: ctrl-click still opens another window.
         (clog::set-event target "click" (lambda (data) (declare (ignore data)) (fire))
                          :pre-eval (if (eq tag :a)
                                        "if(e.ctrlKey||e.metaKey||e.shiftKey)return;e.preventDefault();"
                                        "")))
        (:on-pick
         ;; One handler for everything inside that has a data-pick.
         (clog::set-event target "click" #'fire
                          :pre-eval "var p=e.target.closest('[data-pick]');if(!p)return;"
                          :call-back-script "+p.dataset.pick"))
        (:on-input
         (clog:set-on-input target
                            (lambda (object)
                              (call-in-session
                               session
                               (lambda ()
                                 (funcall (handler id event) (clog:value object)))))))
        (:on-keys
         (clog::set-event target "keydown"
                          (lambda (key) (call-in-session session 'handle-key id key))
                          :pre-eval (key-filter (mapcar #'car argument))
                          :call-back-script "+k"))))))

;;; Rendering

(defun render (id &rest nodes)
  "Show NODES in the element with ID, if they differ from what is there."
  (multiple-value-bind (html bindings ids) (tree-html id nodes)
    (let ((regions (session-regions *session*)))
      (loop for (element event argument) in bindings
            do (setf (handler element event) argument))
      (unless (equal html (gethash id regions))
        (dolist (inner ids) (remhash inner regions))
        (setf (gethash id regions) html
              (clog:inner-html (element id)) html)
        (loop for binding in bindings do (apply #'bind binding))))))
