(in-package :icicl)

;;;; Starting and stopping.

(defparameter *port* 8420)

(defun directory-setting (variable default)
  (uiop:ensure-directory-pathname (or (uiop:getenvp variable) default)))

(defun local-request-p (headers)
  "True if the request names this machine and comes from a page of our own.
The listener can run anything, and browsers let every site open websockets to
localhost; so check Origin, and Host against DNS rebinding."
  (let ((host (gethash "host" headers))
        (origin (gethash "origin" headers)))
    (and (stringp host)
         (member (subseq host 0 (position #\: host)) '("localhost" "127.0.0.1")
                 :test #'string-equal)
         (or (null origin)
             (string-equal origin (format nil "http://~a" host))))))

(defun guard (app)
  "Middleware that serves local requests only. A websocket must name its origin."
  (lambda (env)
    (let ((headers (getf env :headers)))
      (if (and (local-request-p headers)
               (or (string/= (getf env :path-info) "/clog") (gethash "origin" headers)))
          (funcall app env)
          '(403 (:content-type "text/plain") ("Only pages served by this image may connect."))))))

(defun stamp-files (html)
  "Give scripts and styles in HTML addresses of their own for this run. Files in
the Nix store are dated 1970, so browsers would keep those of an older icicl."
  (ppcre:regex-replace-all "(href|src)=\"(/[^\"]+\\.(?:css|js))\"" html
                           (format nil "\\1=\"\\2?~d\"" *started*)))

(defun stamp-look (url html)
  "Put the current theme and accent in the boot page, so nothing flashes."
  (declare (ignore url))
  (let* ((html (stamp-files html)) (mark (search "data-theme=\"\"" html)))
    (if mark
        (format nil "~adata-theme=\"~@[~a~]\"~@[ style=\"--accent:~a\"~]~a"
                (subseq html 0 mark) *theme* *accent*
                (subseq html (+ mark (length "data-theme=\"\""))))
        html)))

(defun start (&key (port *port*) browser)
  "Serve the page on localhost:PORT. Does nothing if it is already served."
  (unless (clog:is-running-p)
    (let ((assets (directory-setting "ICICL_ASSETS" "assets/")))
      (setf *port* port
            clog-connection:*break-on-error* nil)
      (pushnew 'count-gc sb-ext:*after-gc-hooks*)
      (clog-connection::add-plugin-path "^/js/jquery" assets)
      (clog-connection::add-plugin-path "^/fonts/" assets)
      (take-sample)
      (clog:initialize 'open-session
                       :host "127.0.0.1" :port port
                       :lack-middleware-list (list #'guard)
                       :boot-function 'stamp-look
                       :static-root (directory-setting
                                     "ICICL_STATIC"
                                     (asdf:system-relative-pathname :icicl "static/")))
      (loop for (nil path) in (rest *views*)
            do (clog:set-on-new-window 'open-session :path path))
      (setf *sampler* (bt:make-thread 'run-sampler :name "icicl sampler"))))
  (let ((url (format nil "http://localhost:~d" *port*)))
    (when browser (ignore-errors (clog:open-browser :url url)))
    url))

(defun say-goodbye ()
  "Tell open windows that the image is going, so they do not look alive."
  (dolist (session (live-sessions))
    (ignore-errors (clog:close-connection (clog:window (session-body session)))))
  (sleep 0.2))

(defun stop ()
  (say-goodbye)
  (when (and *sampler* (bt:thread-alive-p *sampler*))
    (bt:destroy-thread *sampler*))
  (setf *sampler* nil *sessions* '())
  (clog:shutdown))

(defparameter *usage* "Usage: icicl [--port N] [--no-browser] [--version]")

(defun main (&optional (arguments (uiop:command-line-arguments)))
  "The executable's entry point. Returns an exit code."
  (let ((browser t))
    (loop while arguments
          for argument = (pop arguments)
          do (cond ((equal argument "--version")
                    (format t "icicl ~a~%"
                            (asdf:component-version (asdf:find-system :icicl)))
                    (return-from main 0))
                   ((equal argument "--no-browser") (setf browser nil))
                   ((and (equal argument "--port") arguments
                         (ignore-errors (setf *port* (parse-integer (pop arguments))))))
                   (t (format *error-output* "~a~%" *usage*)
                      (return-from main 2))))
    ;; The wrapper's library path is for this image, not for the browser.
    (sb-posix:unsetenv "LD_LIBRARY_PATH")
    (setf *started* (get-universal-time) *samples* '() *gc-count* 0)
    (handler-case
        (progn
          (format t "icicl is at ~a (Ctrl C stops it)~%" (start :browser browser))
          (finish-output)
          (loop (sleep 3600)))
      (sb-sys:interactive-interrupt () (say-goodbye) 0)
      (error (condition)
        (format *error-output* "icicl could not start: ~a~%" condition)
        1))))
