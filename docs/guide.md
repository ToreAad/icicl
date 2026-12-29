# User guide

- [Starting icicl](#starting-icicl)
- [Connecting to your program](#connecting-to-your-program)
- [Reading a profile](#reading-a-profile)
- [Choosing what to measure](#choosing-what-to-measure)
- [Saving and opening profiles](#saving-and-opening-profiles)
- [What it does to your program](#what-it-does-to-your-program)
- [The window](#the-window)
- [The other windows](#the-other-windows)
- [When something goes wrong](#when-something-goes-wrong)
- [Security](#security)

If you have not used icicl before, begin with [Getting started](getting-started.md).

## Starting icicl

```shell
nix run github:ToreAad/icicl
```

Or just `icicl`, if you have [installed it](../README.md#install). The README also says how to
[upgrade](../README.md#upgrade).

icicl opens a window, so it needs a desktop, and a graphics driver with OpenGL 3.3. On other
systems than NixOS it uses Mesa, which has drivers for Intel and AMD; NVIDIA's own driver needs
[nixGL](https://github.com/nix-community/nixGL).

Closing the window, or Ctrl C in the terminal, stops icicl, and with it any profiling.
`icicl --version` prints the version, and `icicl FILE` opens a
[saved profile](#saving-and-opening-profiles).

## Connecting to your program

icicl needs a port where your program runs Slynk, the server of
[SLY](https://github.com/joaotavora/sly), or Swank, the server of
[SLIME](https://github.com/slime/slime). Both work, in the field called **Slynk port**.

### From the REPL, with or without an editor

Evaluate one of these in your program:

```lisp
(require :asdf)
(asdf:load-system "slynk")                       ; if it is not loaded
(slynk:create-server :port 4005 :dont-close t)
```

```lisp
(require :asdf)
(asdf:load-system "swank")
(swank:create-server :port 4005 :dont-close t)
```

With Quicklisp, load them with `(ql:quickload :slynk)` or `(ql:quickload :swank)`.
`:dont-close t` keeps the port open after the first connection; icicl makes several.

If you started your Lisp with `M-x sly` or `M-x slime`, the server is already loaded, but
the port your editor uses may be closed to others. Open a second one with
`create-server` as above. If 4005 is taken, choose another number.

### In a program that you start or ship

Put the same call where your program starts. It opens a door through which any
program on the machine can run code in yours, so make it something you turn on, for
example with an environment variable:

```lisp
(let ((port (uiop:getenvp "MY_APP_SLYNK_PORT")))
  (when port
    (slynk:create-server :port (parse-integer port) :dont-close t)))
```

An executable made with `save-lisp-and-die` works if Slynk or Swank was loaded when it
was saved. icicl also needs SBCL's contribution `sb-sprof`, which such a program often
cannot find. icicl then loads its own copy into the program, and that works only
if both use the same version of SBCL. To avoid the question, put
`(require :sb-sprof)` in your build.

### On another machine

icicl and the program must be on the same machine, since the samples come over a local
connection and the source is read from local files. icicl's window opens there too.

## Reading a profile

A profile is made of samples. Many times a second, SBCL notes the stack of a running
thread: which function it is in, and who called it. icicl gathers these for a second at a
time and adds them up.

### The figures under Profile

| Figure | Meaning |
| --- | --- |
| Processor use | Percent of one core. More than 100% means several threads are busy at once. |
| Samples | How many samples the graph and the functions are based on. |
| Unsampled | Pause in sampling each second, while the samples are added up. The program runs on, but what it does then is not seen. |

The chart beside them covers the last two minutes, whatever range you choose for the
graph. Point at a bar to see its value.

**Look at the number of samples before you trust a percentage.** At 2,000 samples, a
function shown at 5% really is close to 5%. At 30 samples, it may have been a
single stack. If your program is mostly idle, choose **1 min** or **5 min** to gather more.

### Calls: the graph

- **Down is deeper.** Under **All threads** is a row of threads, and under each thread
  its functions. A box was called by the box above it.
- **Width is the share of samples** in a function and everything it calls.
- **Left to right is not time.** Boxes are in alphabetical order, so they stay put
  while the profile is updated.
- **Color strength** is how much of a box's share is spent in the function itself.
- **Green** is your program and its libraries; **gray** is SBCL and C.

Point at a box for its full name and numbers. Click it to zoom in; click a box above
it, or **All threads**, to zoom out. Names are shown without their package, and boxes too
narrow for a name have none. The functions SBCL uses to start a thread are left out.

### Functions: the table

**Itself** is the share spent in the function's own code: this is where the work happens.
**With callees** also counts everything it calls: this shows which part of
your program asked for the work. Click a heading to sort by it. A good way in is to start
with the largest **Itself**, then follow **Called by** up to code of your own.

Click a function to see its callers and its source under **Function**.

### Surprises in Lisp profiles

- **A caller is missing.** When a function ends by calling another, SBCL can let the second
  take its place on the stack, so the first is not there to be seen. Compiling with
  `(declaim (optimize (debug 3)))` keeps them, at some cost in speed.
- **A function never appears.** It may be compiled into its callers: local functions,
  functions declared `inline`, and accessors often are.
- **Names like `(lambda (x) :in draw)`** are functions without a name of their own, here one
  inside `draw`. `(flet body :in draw)` is a local function; `(fast-method area (circle))`
  is a method.
- **`C code in libSDL3.so.0`** is all the time in a C library whose functions have no names to show.
- **`unnamed function`** is code that was compiled while the program ran, such as a form
  you evaluated, and that no longer can be named.

## Choosing what to measure

| Choice | A sample is taken | Use it when |
| --- | --- | --- |
| **CPU time** | For every 1/200 second of processor time used | The program is busy, and you want it faster. Begin here. |
| **Allocation** | When a thread has used up its current stretch of memory | It collects garbage too often, or pauses. |
| **Elapsed time** | Every 1/200 second, for every thread, busy or not | It is slow without being busy: it waits for files, the network, locks or `sleep`. |

To change, press **Stop**, choose, and press **Start** again. This begins a new
profile.

**Allocation** counts samples, not bytes. Whoever allocates most is sampled most, which is
what you need to find it, but do not read the numbers as sizes.

**Elapsed time** shows every thread, and most threads in most programs are waiting for
something. Click the thread you care about to see it alone.

## Saving and opening profiles

**Save...**, or Ctrl S, writes the profile to a file. You can save while icicl is sampling, or
after **Stop**. The file has the last five minutes at most, which is all that icicl keeps,
whatever range is chosen. It is suggested to put it in `~/.local/share/icicl`, or below
`$XDG_DATA_HOME` if that is set. If you quit while a long profile is being written, icicl ends
when it is in its file.

To open one, do any of these:

- Press **Open...**, or Ctrl O, and choose from those saved there, or write the path of another.
- Drop the file on the window, while no dialog is open in it.
- Start icicl with it: `icicl FILE`.

The profile that is opened takes the place of the one shown, and ends its sampling; save that
first if you want to keep it. The program need not be running, nor be on this machine.

**Sources are saved only for functions you have clicked**, since icicl asks the program for one
when you do. Click those that matter before you save. Remember that their code is then in the
file, if you give it to others.

## What it does to your program

The first time, icicl loads two things into your program: `sb-sprof`, SBCL's own profiler,
and a package called `icicl-agent`. While profiling, a thread called `icicl collector`
gathers the samples and sends them to icicl. When you stop, the thread ends; the packages
stay until the program does. No function of yours is changed.

The cost is small but not zero. In a game that draws 30 frames a second, profiling
dropped no frames, though the slowest frames were some milliseconds slower. Slynk is
used only when you press Start and when you click a function for its source, so a
program that serves Slynk on its main thread is not disturbed in between.

- Closing icicl stops profiling, as **Stop** does.
- icicl profiles one program at a time.
- Do not use `sb-sprof` yourself in the program meanwhile. There is only one
  profiler in each Lisp, and you would disturb each other.

## The window

Drag a window inside icicl by its title or tab to dock it elsewhere, and drag the lines between
them to share the room differently. **View > Dock as at first** puts them back. **View** also
has a light and a dark look.

Tab goes from one thing to the next, and **Ctrl K** goes to any window, action or definition by
name. Ctrl Q quits.

## The other windows

icicl is itself a running Lisp program. The other windows, under **View**, show icicl, **not**
the program you profile. (To profile icicl, choose **icicl itself** beside the port.)

- **This image**: memory, garbage collections and threads.
- **Symbols**: every package and definition, with documentation, source, callers and
  machine code. Click a name in the source to go to it.
- **Listener**: evaluates forms. Enter evaluates, and ↑ and ↓ recall earlier input. Click the
  arrow beside a result to look into it; numbers and strings in it can be changed there.

## When something goes wrong

| What you see | What to do |
| --- | --- |
| Nothing answers on port N | Check the number, and that the program called `create-server` with `:dont-close t`. |
| The profiler could not load there | The rest of the message says why. In a saved executable, the usual reason is another version of SBCL than icicl's; put `(require :sb-sprof)` in its build. |
| The profiler was started there, but does not connect back | The program must be on the same machine as icicl, and not in a container or sandbox with a network of its own. |
| The program has ended or no longer answers | It stopped or crashed. The last samples are still shown. |
| It never gets past "Connecting", or times out | Slynk may be served by a thread that is busy. icicl can start only when that thread gets round to it. |
| Slynk prints `close-connection: end of file` in your program | Nothing is wrong. icicl asked something and hung up. |
| Few samples, or none | The program is idle. Try **Elapsed time**, or a longer range. |
| Its source is not known, or not on this machine | The function was typed at a REPL rather than loaded from a file, or the file has been moved. Load it from its file. C functions have no source here. |
| Its source was not saved with the profile | The profile is from a file, and nobody had clicked that function when it was saved. |
| The source shown is not the right function | The file was edited after it was loaded. Load it again. |
| icicl could not start | The rest of the message says why. Usually there is no desktop to open a window on, or no graphics driver: see [Starting icicl](#starting-icicl). |
| Something went wrong | icicl met an error of its own. **Go on** draws the window again; please report the message. |

If your problem is not here, please
[open an issue](https://github.com/ToreAad/icicl/issues) with your version of SBCL and the
message you got.

## Security

A Slynk or Swank server lets whoever connects run any code as you. Therefore:

- The samples travel over a local connection, protected by a key made for each profile.
- Slynk asks for no password. Do not put it on a network.
- On a machine shared with others, their programs can also connect to its port.

icicl itself listens for nothing but the samples.
