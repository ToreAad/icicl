(require :asdf)
(asdf:load-system "icicl")
(asdf:load-system "slynk")

;; The development image: the window, and Slynk on ICICL_SLYNK_PORT (default
;; 4006) for SLY and spectacl. What is redefined is seen in the next frame;
;; move the mouse over the window to get one. (icicl:start) opens it again.
(let ((port (parse-integer (or (uiop:getenvp "ICICL_SLYNK_PORT") "4006"))))
  (uiop:symbol-call :slynk :create-server :port port :dont-close t)
  (icicl:start)
  (format t "Slynk listens on port ~d~%" port))
