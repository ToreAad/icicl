(require :asdf)
(asdf:load-system "icicl")
(asdf:load-system "slynk")

;; The development image: the page on localhost:8420, and Slynk on
;; ICICL_SLYNK_PORT (default 4006) for SLY and spectacl. After redefining
;; a view, (icicl:refresh) draws every open window again.
(let ((port (parse-integer (or (uiop:getenvp "ICICL_SLYNK_PORT") "4006"))))
  (uiop:symbol-call :slynk :create-server :port port :dont-close t)
  (format t "icicl is at ~a, Slynk on port ~d~%" (icicl:start) port))
