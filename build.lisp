(require :asdf)
(asdf:load-system "icicl")

(defun icicl-entry ()
  (sb-ext:disable-debugger)
  (sb-ext:exit :code (icicl:main) :abort t))

;; The saved core reopens libsqlite3, libssl and libffi by soname when it
;; starts; nix/package.nix wraps the executable so LD_LIBRARY_PATH finds them.
(sb-ext:save-lisp-and-die "icicl"
                          :toplevel #'icicl-entry
                          :save-runtime-options t
                          :executable t)
