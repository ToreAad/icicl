(asdf:defsystem "icicl"
  :description "A live profiler for running SBCL images, built with raclette"
  :version "0.2.0"
  :license "MIT"
  :depends-on ("raclette" "bordeaux-threads" "cl-ppcre" "spectacl" "sb-introspect" "sb-posix" "sb-sprof")
  :pathname "src/"
  :serial t
  :components ((:file "agent")        ; also sent, as text, to the image profiled
               (:file "package")
               (:file "image")        ; what the image tells about itself
               (:file "source")       ; definitions and their source text
               (:file "widgets")      ; what the windows of the interface share
               (:file "chart")
               (:file "target")       ; talking to the image profiled
               (:file "profile")      ; samples: collecting, merging, ranking
               (:file "archive")      ; profiles in files
               (:file "view-profile")
               (:file "view-archive") ; the dialogs for them
               (:file "view-image")
               (:file "view-symbols")
               (:file "view-listener")
               (:file "palette")
               (:file "app")          ; the frame: menus, dock and windows
               (:file "main"))
  :in-order-to ((asdf:test-op (asdf:test-op "icicl/tests"))))

(asdf:defsystem "icicl/tests"
  :depends-on ("icicl" "fiveam" "slynk")
  :pathname "tests/"
  :components ((:file "tests"))
  :perform (asdf:test-op (op c)
             (unless (uiop:symbol-call :fiveam :run! :icicl)
               (error "Tests failed."))))
