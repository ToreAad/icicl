# Getting started

In this guide you connect icicl to a program that is too slow, find out why, and
fix it without stopping it. It takes about ten minutes.

You need [Nix](https://nixos.org/download/) with
[flakes enabled](https://wiki.nixos.org/wiki/Flakes), on Linux with a desktop. Nix fetches SBCL
and everything else. You should be able to read simple Common Lisp.

## 1. Start the program

Get the repository, which contains the example:

```shell
git clone https://github.com/ToreAad/icicl
cd icicl
nix develop -c sbcl --load examples/wordcount.lisp
```

The first time, Nix downloads and builds the dependencies, which can take several
minutes. Some warnings from libraries scroll past; then you see:

```
Counting words. Slynk listens on port 4010.
*
```

[The program](../examples/wordcount.lisp) counts how often each word occurs in a
text of 10,000 words, again and again, on a thread of its own. The `*` is SBCL's
prompt, and you can type there while the program works. Ask how many times a
second it gets through the text:

```lisp
(wordcount::rate)
```

After five seconds it answers. Your number depends on your machine:

```
3.4
```

Three rounds a second, for only 10,000 words. Let's see what it is doing.

The one thing that makes this program ready for icicl is this line at its end:

```lisp
(slynk:create-server :port 4010 :dont-close t)
```

[Slynk](https://github.com/joaotavora/sly) is the server that the SLY editor mode uses
to talk to a running Lisp. icicl uses the same door.

## 2. Connect icicl

Leave the program running. In a second terminal, in the same directory:

```shell
nix run .
```

A window opens. Enter `4010` as the **Slynk port** and press **Start**. After a few
seconds the first measurements appear, and new ones arrive every second:

![The profile of the slow program](images/slow.png)

In the first terminal, Slynk now prints lines such as `slynk:close-connection: end of
file`. They only say that icicl asked something and hung up. The program is fine, and the
prompt still works, though it may have scrolled away: press Enter and type on.

## 3. Read the graph

icicl looks at the program 200 times a second and notes which function is running
and who called it. The graph in **Calls** adds up those samples:

- **Each box is a function**, and the boxes below it are the functions it called.
  Read downward: `run` called `count-text`, which called `count-word`.
- **Width is time.** `find` fills almost the whole width, so nearly all the time
  goes to `find` and what it calls.
- **Strong color means the function itself is busy**, rather than waiting for the
  ones below it. Green boxes belong to the program and its libraries, gray boxes to
  SBCL and C.

The table under **Functions** says the same in numbers. `string=*`, which compares two
strings, takes 59% of the time **itself**. `find` takes 24% itself, but 94% **with
callees**, that is, including the comparisons it asks for. Yours will be a little
different, and change from second to second.

So this program spends its life comparing strings on behalf of `find`. That is
SBCL's own function, and surely not at fault. Who keeps calling it?

## 4. Follow it to the source

Click `find` in the graph. The graph zooms in, and **Function**, at the lower right,
shows who called it. (Below that is SBCL's own source for `find`, if it is on your
machine. You can ignore it.) Click **count-word** after "Called by":

![count-word, with its source](images/count-word.png)

`count-word` looks up the word's entry with `find-entry`. Here is that function, from
`examples/wordcount.lisp`:

```lisp
(defun find-entry (word)
  (find word *entries* :key #'entry-word :test #'string=))
```

There is the problem. `*entries*` is a list, and `find` walks along it, comparing
strings, until it meets the right word. The text has almost 3,000 different words,
so a lookup can take thousands of comparisons, and there are 10,000 lookups in each
round.

> **Why is `find-entry` not in the graph between `count-word` and `find`?** Calling
> `find` is the last thing it does, so SBCL lets `find` take over its place on the
> stack. This is called a *tail call*, and it is common in Lisp profiles: when a caller
> seems to be missing, look for a function that ends with the call.

## 5. Fix it while it runs

A hash table finds a word without walking past the others. Go back to the first
terminal, where the program is still running, and paste this at the `*` prompt, then
press Enter:

```lisp
(in-package :wordcount)

(defvar *index* (make-hash-table :test 'equal))

(defun clear-entries ()
  (clrhash *index*))

(defun find-entry (word)
  (gethash word *index*))

(defun add-entry (word)
  (setf (gethash word *index*) (make-entry :word word)))
```

SBCL warns that you are redefining three functions, which is what you want. The
program uses the new ones from its next call.

Now look at icicl. Click **All threads** at the top of the graph to zoom out, and
wait ten seconds for the old samples to leave the graph:

![The profile after the fix](images/fast.png)

The wall of `find` is gone. Looking up words (`gethash/equal`) is now one job among
several, and splitting lines into words, which was too small to see before, takes
about 40% of the time.

The program still uses 100% of a core. That is right: it always works as fast as it
can, so the profile shows how its time is *divided*, not how much it gets done. For
that, ask the program again:

```lisp
(rate)
```

```
657.8
```

From 3 rounds a second to more than 600, and it never stopped.

Click `find-entry` in the table now, and icicl says that its source is not known, because
you typed it at the prompt. In your own program, change the file and load it again
(`C-c C-l` in SLY and SLIME). Then icicl finds the source, and you keep the fix.

## 6. See what allocates

If you wanted to go on, memory would be the next thing to look at. Press **Stop**,
choose **Allocation** in place of **CPU time**, and press **Start**. Now width means
memory allocated instead of time. Over 80% is under `split-line`, which copies every
word out of its line with `subseq`.

## 7. Clean up

Close icicl's window, which also ends the profiling. End the program with:

```lisp
(sb-ext:exit :abort t)
```

## Next

- To keep icicl, [install it](../README.md#install). Then `icicl` starts it from any
  directory.
- Your own program needs only a Slynk or Swank server. The
  [user guide](guide.md#connecting-to-your-program) shows how to start one, also if
  you use SLY or SLIME.
- [Choosing what to measure](guide.md#choosing-what-to-measure) explains when
  processor time is the wrong thing to look at.
