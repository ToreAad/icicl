(require :asdf)
(asdf:load-system "icicl")

(defun icicl-entry ()
  (sb-ext:disable-debugger)
  (sb-ext:exit :code (icicl:main) :abort t))

(sb-ext:save-lisp-and-die "icicl"
                          :toplevel #'icicl-entry
                          :save-runtime-options t
                          :executable t)
