(in-package :icicl)

;;;; The frame: all of the interface, as raclette draws it. FRAME is called by
;;;; its name, so it and all it calls can be redefined while the window is open.

(defparameter *layout*
  '(:column 0.3 ("Profile")
    (:column 0.5 ("Calls")
     (:row 0.4 ("Functions") ("Function"))))
  "How the windows of the profile are docked at first.")

(defvar *failure* nil "What went wrong in the last frame, or NIL.")

(defun menus ()
  (ui:main-menu-bar ()
    (ui:menu ("icicl")
      (when (ui:menu-item "Go to anything" :shortcut "Ctrl+K") (setf *palette-asked* t))
      (ui:separator)
      (when (ui:menu-item "Quit" :shortcut "Ctrl+Q") (rl:close-window)))
    (ui:menu ("View")
      (ui:menu-toggle "This image" *image-open*)
      (ui:menu-toggle "Symbols" *symbols-open*)
      (ui:menu-toggle "Listener" *listener-open*)
      (ui:separator)
      (when (ui:menu-item "Dark" :checked (eq ui:*style* *dark-style*)) (use-style *dark-style*))
      (when (ui:menu-item "Light" :checked (eq ui:*style* *light-style*)) (use-style *light-style*))
      (ui:separator)
      (when (ui:menu-item "Dock as at first") (setf (ui:dock-layout) *layout*))))
  (when (ui:shortcut-p "Ctrl+Q") (rl:close-window)))

(defun windows ()
  (ui:dock-space :layout *layout*)
  (profile-window)
  (calls-window)
  (functions-window)
  (function-window)
  (image-window)
  (symbols-window)
  (listener-window)
  (palette))

(defun failure-window ()
  (ui:window ("Something went wrong" :x 60 :y 60 :width 640 :height 260)
    (ui:child ("message" :height -40) (ui:wrapped-text "~a" *failure*))
    (when (ui:button "Go on" :primary t) (setf *failure* nil))
    (ui:same-line)
    (when (ui:button "Quit") (rl:close-window))))

(defun frame ()
  (rl:clear (ui:ink :menu-bar))
  (ui:with-ui ()
    (cond (*failure* (failure-window))
          (t (menus)
             (windows)))))
