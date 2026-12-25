;;;; A program to profile: it counts the words of a long text, over and over.
;;;; It is slow for a reason that docs/getting-started.md finds and fixes.
;;;;
;;;;   nix develop -c sbcl --load examples/wordcount.lisp

(require :asdf)
(asdf:load-system "slynk")

(defpackage :wordcount
  (:use :cl))
(in-package :wordcount)

;;; The text: 1,000 lines of ten words, from a vocabulary of 3,000.

(defun make-word (number)
  (format nil "word~36r" number))

(defun make-line ()
  (format nil "~{~a~^ ~}" (loop repeat 10 collect (make-word (random 3000)))))

(defvar *text* (loop repeat 1000 collect (make-line)))

;;; The counts

(defstruct entry word (count 0))

(defvar *entries* '() "An entry for each word seen in this round.")

(defun clear-entries ()
  (setf *entries* '()))

(defun find-entry (word)
  (find word *entries* :key #'entry-word :test #'string=))

(defun add-entry (word)
  (let ((entry (make-entry :word word)))
    (push entry *entries*)
    entry))

(defun count-word (word)
  (let ((entry (or (find-entry word) (add-entry word))))
    (incf (entry-count entry))))

;;; The work

(defun split-line (line)
  (loop for start = 0 then (1+ end)
        for end = (position #\Space line :start start)
        collect (subseq line start end)
        while end))

(defvar *rounds* 0 "How many times the text has been counted.")

(defun count-text ()
  (clear-entries)
  (dolist (line *text*)
    (dolist (word (split-line line))
      (count-word word)))
  (incf *rounds*))

(defun rate ()
  "Rounds per second, measured for five seconds."
  (let ((before *rounds*))
    (sleep 5)
    (/ (- *rounds* before) 5.0)))

(defun run ()
  (loop (count-text)))

(sb-thread:make-thread #'run :name "counter")
(slynk:create-server :port 4010 :dont-close t)
(format t "~&Counting words. Slynk listens on port 4010.~%")
