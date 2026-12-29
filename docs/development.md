# Development

How icicl works, and how to change it. To use it, see the [user guide](guide.md).

## Working on it

```shell
nix develop              # SBCL with all dependencies, spectacl, clint, just
just dev                 # run from source, with Slynk on port 4006
just test                # unit tests
just lint                # clint on src/
nix flake check -L       # all of it: build, tests, the window, lint
```

`just dev` opens icicl. Connect your editor to it with `M-x sly-connect`, localhost, 4006.
`ICICL_SLYNK_PORT` selects another port. Redefine something and move the mouse over the window:
the next frame uses it. `(icicl:stop)` closes the window and `(icicl:start)` opens it again.

You can profile icicl with itself, or run a second one with `nix run .` and enter 4006 there.

To try a change in raclette before it is pushed, point the flake at your copy:

```shell
nix develop --override-input raclette path:$HOME/src/raclette
```

To add a Lisp library, add it to `:depends-on` in `icicl.asd`. If nixpkgs has it, also add it
to the lists of packages in `flake.nix` and `nix/package.nix`; if not, define it in
`nix/lisp-packages.nix`.

## Bringing changes to those who installed it

Whoever upgrades gets the latest commit on `main`, with the versions in its `flake.lock`. So a
new raclette, or SBCL, reaches them only when the lock is updated here:

```shell
nix flake update raclette    # or without a name, for everything
nix flake check -L
```

Then commit `flake.lock` and push. `icicl --version` prints the `:version` in `icicl.asd`; change
it, and the one in `nix/package.nix`, when there is something worth telling apart.

## From a running program to the window

```
  the program                                icicl
 ┌───────────────────┐   Slynk: install,   ┌──────────────────┐
 │ Slynk or Swank    │ ◄── start, where ── │ target.lisp      │
 │                   │                     │   │              │  raclette
 │ icicl collector ──┼── a batch a second ─┼─► profile.lisp ──┼──────────► window
 │  (agent.lisp)     │   own local socket  │   view-profile   │
 └───────────────────┘                     └──────────────────┘
```

1. **Install.** `target.lisp` sends the text of `agent.lisp` to the program over Slynk, using
   [spectacl](https://github.com/ToreAad/spectacl) as a library. The program compiles it on a
   new thread.
2. **Start.** icicl opens a local port and calls `icicl-agent:start` with its number and a
   random key. The agent's thread connects back and sends the key first.
3. **Collect.** Each second the agent stops `sb-sprof`, merges the stacks it sampled into a
   tree of `(name self . children)`, sends it, and starts sampling again.
4. **Show.** `profile.lisp` keeps the last 300 batches, merges those in the chosen range, and
   ranks the functions. `view-profile.lisp` draws the result.
5. **Stop.** icicl closes the socket. The agent notices when it next sends, and ends.

Three decisions that are not obvious from the code:

- **Samples do not travel over Slynk.** Some programs serve Slynk on the thread that draws
  their frames. When icicl polled over Slynk, the allocation profile of such a program
  showed mostly the polling.
- **The agent finds code by name as well as by `sb-sprof`'s own search.** In SBCL 2.6.9 that
  search misses some recently compiled code, just what you want to see after redefining a
  function. Walking the heap ourselves made a program hang, so the agent goes through
  packages and methods instead.
- **Allocation is charged to the innermost Lisp function**, not to SBCL's allocator, which is
  otherwise at the bottom of every stack.

A saved profile is a list, as text; `archive.lisp` begins with its form. When you change what a
batch contains, change `*archive-version*` too, so that older files are refused with a reason.
A file may come from anybody, so it is read with a readtable of its own, which knows lists,
strings, numbers and keywords and refuses `#`, `'`, `` ` `` and `,`. Write nothing that needs
them.

The agent uses internal functions of `sb-sprof` (`extract-traces`,
`call-with-each-profile-buffer` and others). If a new SBCL breaks icicl, look there first;
the test `a-slynk-server-can-be-profiled` should fail.

## The files

| File | Contents |
| --- | --- |
| `src/agent.lisp` | Runs in the profiled program. May use only CL, SBCL and its contributions. |
| `src/target.lisp` | Talking to that program: installing, asking, receiving. |
| `src/profile.lisp` | Batches, trees and rankings. |
| `src/view-profile.lisp` | The windows Profile, Calls, Functions and Function. |
| `src/archive.lisp` | Profiles in files: writing, reading and checking them. |
| `src/view-archive.lisp` | The dialogs for saving and opening. |
| `src/widgets.lisp` | What the windows share: the look, lists, source code, and `wake` and `cached`. |
| `src/source.lisp` | Finding, reading and coloring source code. |
| `src/image.lisp`, `src/chart.lisp` | Measurements of icicl itself, and the charts. |
| `src/view-image.lisp`, `view-symbols.lisp`, `view-listener.lisp`, `palette.lisp` | The other windows, and Ctrl K. |
| `src/app.lisp` | The frame: menus, the dock, and all the windows. |
| `src/main.lisp` | Starting and stopping. |
| `nix/gl-fallback.nix` | From raclette: finds a graphics driver outside NixOS. |
| `examples/wordcount.lisp` | The program in [Getting started](getting-started.md). |

## The interface

The interface is made with [raclette](https://github.com/ToreAad/raclette), in immediate mode: in
every frame, `frame` in `src/app.lisp` calls functions that draw all there is and say what was
clicked. What is shown is in ordinary variables, such as `*range*` and `*function*`; there are no
callbacks and nothing to keep in step. Raclette's guide to
[user interfaces](https://github.com/ToreAad/raclette/blob/master/docs/ui.md) explains the widgets.

```lisp
(when (ui:button "Greet") (print :hello))
```

- **The window rests while nothing happens.** After changing something on another thread, call
  `(wake)`, which has it drawn again.
- **A frame may not take long.** `(cached (name key...) body)` computes something again only when a
  key has changed. What waits for the program being profiled runs on a thread of its own, as in
  `frame-listing`.
- **An error in a frame** does not end the executable: it is shown, and icicl goes on. In the
  development image it goes to the debugger, where the restart `retry-frame` tries again.

To add a window, write a function that calls `ui:window`, and call it in `windows` in
`src/app.lisp`.

The tests draw the interface without a screen and click in it: see the end of
`tests/tests.lisp`.
