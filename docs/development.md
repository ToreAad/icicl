# Development

How icicl works, and how to change it. To use it, see the [user guide](guide.md).

## Working on it

```shell
nix develop              # SBCL with all dependencies, spectacl, clint, just
just dev                 # run from source, with Slynk on port 4006
just test                # unit tests
just lint                # clint on src/
nix flake check -L       # all of it: build, tests, the served page, lint
```

`just dev` starts icicl at <http://localhost:8420>. Connect your editor to it with
`M-x sly-connect`, localhost, 4006. Redefine something, then call `(icicl:refresh)`: every
open window is drawn again. `ICICL_SLYNK_PORT` selects another port.

You can profile icicl with itself, or run a second one with `nix run . -- --port 9000` and
enter 4006 there.

To add a Lisp library, add it to `:depends-on` in `icicl.asd`. If nixpkgs has it, also add it
to the lists of packages in `flake.nix` and `nix/package.nix`; if not, define it in
`nix/lisp-packages.nix`.

## From a running program to the page

```
  the program                                icicl                      browser
 ┌───────────────────┐   Slynk: install,   ┌──────────────────┐        ┌───────┐
 │ Slynk or Swank    │ ◄── start, where ── │ target.lisp      │        │       │
 │                   │                     │   │              │  CLOG  │       │
 │ icicl collector ──┼── a batch a second ─┼─► profile.lisp ──┼──────► │       │
 │  (agent.lisp)     │   own local socket  │   view-profile   │        │       │
 └───────────────────┘                     └──────────────────┘        └───────┘
```

1. **Install.** `target.lisp` sends the text of `agent.lisp` to the program over Slynk, using
   [spectacl](https://github.com/ToreAad/spectacl) as a library. The program compiles it on a
   new thread.
2. **Start.** icicl opens a local port and calls `icicl-agent:start` with its number and a
   random key. The agent's thread connects back and sends the key first.
3. **Collect.** Each second the agent stops `sb-sprof`, merges the stacks it sampled into a
   tree of `(name self . children)`, sends it, and starts sampling again.
4. **Show.** `profile.lisp` keeps the last 300 batches, merges those in the chosen range, and
   ranks the functions. `view-profile.lisp` draws the result in every window.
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

The agent uses internal functions of `sb-sprof` (`extract-traces`,
`call-with-each-profile-buffer` and others). If a new SBCL breaks icicl, look there first;
the test `a-slynk-server-can-be-profiled` should fail.

## The files

| File | Contents |
| --- | --- |
| `src/agent.lisp` | Runs in the profiled program. May use only CL, SBCL and its contributions. |
| `src/target.lisp` | Talking to that program: installing, asking, receiving. |
| `src/profile.lisp` | Batches, trees and rankings. |
| `src/view-profile.lisp` | The Profile page. |
| `src/dom.lisp` | HTML as s-expressions, and events. |
| `src/app.lisp` | Windows, addresses, and the frame around a page. |
| `src/source.lisp` | Finding, reading and coloring source code. |
| `src/image.lisp`, `src/chart.lisp` | Measurements of icicl itself, and the charts. |
| `src/view-image.lisp`, `view-symbols.lisp`, `view-listener.lisp`, `palette.lisp` | The other pages, and Ctrl K. |
| `src/main.lisp` | Starting, stopping, options, and refusing foreign requests. |
| `static/app.css` | The whole look, light and dark. |
| `examples/wordcount.lisp` | The program in [Getting started](getting-started.md). |

## The interface

icicl uses the core of [CLOG](https://github.com/rabbibotton/clog): a websocket, objects for
elements of the page, and events that call Lisp. It does not use CLOG's widgets
(`clog-gui`, `clog-web`).

`src/dom.lisp` adds a small layer on top. A page is made of s-expressions, and handlers are
closures in them:

```lisp
(render "greeting"
        `(:button :on-click ,(lambda () (show-toast "Hello")) "Greet"))
```

- `render` replaces the contents of the element with that id, but only if its HTML has changed.
- `(state :key default)` is a value kept for each window.
- CLOG runs every event on a new thread. icicl lets each window handle one at a time. A handler
  that wants to change *all* windows uses `broadcast`.

To add a page, write a function that renders into `"view"` and add it to `*views*` in
`src/app.lisp`. The only JavaScript is jQuery, CLOG's own, and a few one-line snippets in the
Lisp that needs them.
