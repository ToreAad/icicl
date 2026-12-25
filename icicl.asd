(asdf:defsystem "icicl"
  :description "A live profiler for running SBCL images, built with CLOG"
  :version "0.2.0"
  :license "MIT"
  :depends-on ("clog" "bordeaux-threads" "spectacl" "sb-introspect" "sb-posix" "sb-sprof")
  :pathname "src/"
  :serial t
  :components ((:file "agent")        ; also sent, as text, to the image profiled
               (:file "package")
               (:file "dom")          ; s-expression HTML, regions, events
               (:file "image")        ; what the image tells about itself
               (:file "source")       ; definitions and their source text
               (:file "chart")
               (:file "target")       ; talking to the image profiled
               (:file "profile")      ; samples: collecting, merging, ranking
               (:file "app")          ; sessions, routes, the frame around a view
               (:file "view-profile")
               (:file "view-image")
               (:file "view-symbols")
               (:file "view-listener")
               (:file "palette")
               (:file "main"))
  :in-order-to ((asdf:test-op (asdf:test-op "icicl/tests"))))

(asdf:defsystem "icicl/tests"
  :depends-on ("icicl" "fiveam" "slynk")
  :pathname "tests/"
  :components ((:file "tests"))
  :perform (asdf:test-op (op c)
             (unless (uiop:symbol-call :fiveam :run! :icicl)
               (error "Tests failed."))))
