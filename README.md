# icicl

A live profiler for running SBCL programs. Give it the port of a program's
Slynk or Swank server, press Start, and see second by second where the program
spends its time or allocates memory. The program needs no changes and keeps
running.

![icicl profiling a program: processor use, a graph of calls, and the costliest functions](docs/images/fast.png)

- **A graph of calls** for each thread, over the last 10 seconds, minute or five
  minutes. An icicle graph is a flame graph that grows downward; hence the name.
- **Processor time, allocation or elapsed time.**
- **From a function to its source:** click one to zoom in and see its callers and
  its definition.
- **Fix it while it runs:** redefine a function in your REPL, and the graph shows
  the difference within seconds.

## Quick start

You need [Nix](https://nixos.org/download/) with
[flakes enabled](https://wiki.nixos.org/wiki/Flakes), on Linux.

1. In the program you want to profile, start a server for icicl to connect to:

   ```lisp
   (slynk:create-server :port 4005 :dont-close t)    ; or swank:create-server
   ```

2. Start icicl. It opens <http://localhost:8420> in your browser.

   ```shell
   nix run github:ToreAad/icicl
   ```

3. Enter the port, 4005, and press **Start**.

No program at hand? [Getting started](docs/getting-started.md) has one with a real
problem, which you find and fix in about ten minutes.

## Documentation

- **[Getting started](docs/getting-started.md)**: find a slow function in a running
  program and fix it.
- **[User guide](docs/guide.md)**: connecting to your own program, reading the graph,
  choosing what to measure, and what to do when something fails.
- **[Development](docs/development.md)**: how icicl works, and how to change it.

## Requirements

- The profiled program must run on SBCL with threads, on the same machine as icicl.
- icicl is developed and tested on x86-64 Linux with SBCL 2.6.9. The flake also
  lists ARM Linux and macOS, but nobody has tried those.
- icicl uses internals of SBCL's profiler, so a much older or newer SBCL may not
  work.

icicl can run any code as you, in itself and in the programs it connects to. It
only accepts connections from your own machine;
[keep it that way](docs/guide.md#security).

## License

[MIT](LICENSE)
