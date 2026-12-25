# icicl

A live profiler for running SBCL images. Give it the port of a program's Slynk
server and press Start: it shows, second by second, where that program spends
its time or allocates. The program needs no changes and keeps running.

The interface is a web page built with [CLOG](https://github.com/rabbibotton/clog).
The name: an icicle graph is a flame graph that grows downward.

- **Profile**: processor time, allocation or elapsed time of another image, or of
  icicl itself, as an icicle graph for each thread and a table of the costliest
  functions. Click a function to zoom in and see its callers and source.
- **This image**: heap, allocation, garbage collections and threads of icicl.
- **Symbols**: every package and definition in icicl, with documentation and
  source.
- **Listener**: evaluates forms in icicl. All open windows share it.
- **Ctrl K** goes to any view, action or definition.

## Running

```shell
nix run .                    # opens http://localhost:8420
nix run . -- --port 9000 --no-browser
nix build                    # ./result/bin/icicl
```

## Developing

```shell
nix develop                  # SBCL with all dependencies, spectacl, clint, just
just dev                     # from source, with Slynk on port 4006
just test                    # unit tests
nix flake check -L           # build, tests, the served page, lint
```

Attach with `M-x sly-connect` (localhost, 4006), redefine a view, and call
`(icicl:refresh)`: every open window draws it. `ICICL_SLYNK_PORT`
selects another port. Lisp libraries missing from nixpkgs go in
`nix/lisp-packages.nix`.

## How profiling works

- `src/target.lisp` uses [spectacl](https://github.com/ToreAad/spectacl) as a library to
  send `src/agent.lisp` to the other image over Slynk, load it there and start it.
- The agent is one thread. It samples with `sb-sprof` (200 times a second),
  merges the stacks into a tree once a second, and sends that to icicl over a
  local socket of its own. Slynk may run on a thread that draws frames, so it is
  used only to start, and to ask where a function's source is.
- Sampling pauses while a second is summarized; the page shows for how long.
- Closing the socket ends the sampling: press Stop, or quit icicl. The package
  `icicl-agent` and `sb-sprof` stay loaded in the other image.
- A target needs SBCL with threads, on this machine. The agent uses internals of
  `sb-sprof` and is tested with SBCL 2.6.9. A target that cannot `require` sb-sprof,
  such as a saved executable, loads icicl's copy, which must be from the same
  SBCL version.
- C code without symbols is shown by library. Unnamed functions compiled at run
  time are shown as "unnamed function".

## How it is put together

CLOG's bundled widgets (`clog-gui`, `clog-web`) are not used. What is used is
its core: a websocket, objects for DOM elements, and events that call Lisp.

- `src/dom.lisp` adds what CLOG leaves out: views as s-expressions with
  closures for handlers, sent only when their HTML changes, one message at a
  time, one event at a time per window.
- `static/app.css` is the whole look. `static/boot.html` loads it before the
  websocket opens, so the page never appears unstyled.
- There are no JavaScript files besides jQuery and CLOG's own; a few one-line
  snippets sit in the Lisp that needs them.

## Security

The listener can run anything as you. The server binds to 127.0.0.1 only, and
`guard` in `src/main.lisp` refuses requests from other sites' pages, which
CLOG does not do by itself. Do not put it behind a public proxy.
