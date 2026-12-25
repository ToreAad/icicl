(in-package :icicl)

;;;; Windows onto the image: sessions, routes, and the frame around a view.

(defvar *sessions* '() "Every open browser window.")
(defvar *wordmark* "icicl")
(defvar *theme* nil "NIL follows the system; \"light\" and \"dark\" do not.")
(defvar *accent* nil "A CSS color that replaces the stylesheet's accent, or NIL.")

(defparameter *views*
  '((:profile "/" "Profile" view-profile)
    (:image "/image" "This image" view-image)
    (:symbols "/symbols" "Symbols" view-symbols)
    (:listener "/listener" "Listener" view-listener)))

(defun view-path (view) (second (assoc view *views*)))
(defun view-title (view) (third (assoc view *views*)))

(defun path-view (path)
  (or (first (find path *views* :key #'second :test #'equal)) :profile))

(defun live-sessions ()
  (setf *sessions* (remove-if-not (lambda (s) (clog:validp (session-body s))) *sessions*)))

(defun broadcast (function &rest arguments)
  "Call FUNCTION for every open window, on a thread of its own: the caller may
hold its window's lock."
  (bt:make-thread (lambda ()
                    (dolist (session (live-sessions))
                      (apply #'call-in-session session function arguments)))
                  :name "icicl broadcast"))

;;; Look, shared by all windows

(defun show-look ()
  (let ((root (clog:document-element (clog:html-document (session-body *session*)))))
    (setf (clog:attribute root "data-theme") (or *theme* "")
          (clog:attribute root "style") (if *accent* (format nil "--accent:~a" *accent*) ""))))

(defun theme () *theme*)
(defun (setf theme) (theme)
  (setf *theme* theme)
  (broadcast 'show-look)
  theme)

(defun switch-theme ()
  (let ((dark (if *theme*
                  (equal *theme* "dark")
                  (clog:js-true-p
                   (clog:js-query (session-body *session*)
                                  "matchMedia('(prefers-color-scheme: dark)').matches")))))
    (setf (theme) (if dark "light" "dark"))))

(defun accent () *accent*)
(defun (setf accent) (color)
  "Give every open window the accent COLOR, such as \"#b4431f\"; NIL resets it."
  (when (and color (find-if (lambda (c) (find c ";\"<>{}")) color))
    (error "~s is not a color." color))
  (setf *accent* color)
  (broadcast 'show-look)
  color)

(defvar *toasts* 0)

(defun show-toast (message &optional (kind :note))
  (render "toast"
          `(:div :class ,(format nil "toast ~(~a~)" kind) :data-n ,(incf *toasts*)
                 :role "status" ,message)))

(defun toast (message)
  "Show MESSAGE in every open window."
  (broadcast 'show-toast (princ-to-string message))
  message)

;;; Navigation

(defun link (view text &key class current symbol)
  "A link to VIEW, or to SYMBOL in the symbol browser."
  `(:a :class ,class :href ,(if symbol (symbol-path symbol) (view-path view))
       :aria-current ,(and current "page")
       :on-click ,(lambda () (if symbol (show-symbol symbol) (navigate view)))
       ,text))

(defun symbol-path (symbol)
  (format nil "/symbols?s=~a" (quri:url-encode (qualified-name symbol))))

(defun navigate (view &key (path (view-path view)) (push t))
  (setf (state :view) view)
  (when push (clog:url-push-state (clog:window (session-body *session*)) path))
  (render-frame))

(defun show-symbol (symbol &key (push t))
  (setf (state :package) (symbol-package symbol)
        (state :symbol) symbol
        (state :definition) 0
        (state :pane) :source)
  (unless (eq (nth-value 1 (find-symbol (symbol-name symbol) (symbol-package symbol)))
              :external)
    (setf (state :internal) t))
  (if (eq (state :view) :symbols)
      (progn
        (when push
          (clog:url-push-state (clog:window (session-body *session*)) (symbol-path symbol)))
        (render-symbols))
      (navigate :symbols :path (symbol-path symbol) :push push)))

(defun follow-location ()
  "Show what the address bar says."
  (let* ((location (clog:location (session-body *session*)))
         (view (path-view (clog:path-name location)))
         (search (clog:url-search location))
         (symbol (and (eq view :symbols) (> (length search) 3)
                      (find-qualified (quri:url-decode (subseq search 3))))))
    (if symbol
        (show-symbol symbol :push nil)
        (navigate view :push nil))))

;;; The frame

(defun render-frame ()
  (let ((view (state :view)))
    (setf (clog:title (clog:html-document (session-body *session*)))
          (format nil "~a · ~a" (view-title view) *wordmark*))
    (render "app"
            `(:header :class "rail"
               (:div :class "wordmark" ,*wordmark*)
               (:nav :aria-label "Views"
                 ,@(loop for (key nil title) in *views*
                         collect (link key title :class "nav" :current (eq key view))))
               (:div :class "rail-tools"
                 (:button :class "rail-button" :on-click ,#'open-palette
                          "Go to anything" (:kbd "Ctrl K"))
                 (:button :class "rail-button"
                          :on-click ,#'switch-theme
                          "Switch light/dark"))
               (:dl :class "facts" :id "facts"))
            `(:main :id "view" :class ,(format nil "view view-~(~a~)" view)))
    (render-facts)
    (render-view)))

(defun render-facts ()
  (flet ((fact (label value) `(:div (:dt ,label) (:dd ,value))))
    (render "facts"
            (fact "Lisp" (format nil "~a ~a" (lisp-implementation-type)
                                 (lisp-implementation-version)))
            (fact "Process" (princ-to-string (sb-posix:getpid)))
            (fact "Up" (format-duration (- (get-universal-time) *started*)))
            (fact "Windows" (princ-to-string (length *sessions*))))))

(defun render-view ()
  (funcall (fourth (assoc (state :view) *views*))))

(defun refresh ()
  "Draw every open window again, as after redefining a view."
  (broadcast (lambda ()
               (clrhash (session-regions *session*))
               (render-frame)))
  t)

;;; Lifetime

(defun open-session (body)
  "CLOG calls this on a new thread for each browser window."
  (let ((session (make-instance 'session :body body)))
    (push session *sessions*)
    (clog:set-html-on-close
     body "<div class=\"closed\"><h1>The image has stopped</h1><p>Start icicl again, then reload this page.</p></div>")
    (call-in-session
     session
     (lambda ()
       (clog:set-on-pop-state (clog:window body)
                              (lambda (window)
                                (declare (ignore window))
                                (call-in-session session 'follow-location)))
       (let ((keys (list (cons "mod+k" #'toggle-palette))))
         (setf (handler "body" :on-keys) keys)
         (bind "body" :on-keys keys :body))
       (follow-location)))))

(defun tick ()
  "Once a second, for each window."
  (when (state :view)
    (render-facts)
    (when (eq (state :view) :image) (render-readings))))

(defvar *sampler* nil)

(defun run-sampler ()
  (loop
    (sleep 1)
    (take-sample)
    (dolist (session (live-sessions))
      (call-in-session session 'tick))))
