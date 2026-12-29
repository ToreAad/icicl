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
- **Save a profile** and open it later, or on another machine.
- **Fix it while it runs:** redefine a function in your REPL, and the graph shows
  the difference within seconds.

## Quick start

You need [Nix](https://nixos.org/download/) with
[flakes enabled](https://wiki.nixos.org/wiki/Flakes), on Linux with a desktop.

1. In the program you want to profile, start a server for icicl to connect to:

   ```lisp
   (slynk:create-server :port 4005 :dont-close t)    ; or swank:create-server
   ```

2. Start icicl, here without installing it. The first time, Nix downloads and builds
   what it needs, which can take several minutes. Then a window opens.

   ```shell
   nix run github:ToreAad/icicl
   ```

3. Enter the port, 4005, and press **Start**.

No program at hand? [Getting started](docs/getting-started.md) has one with a real
problem, which you find and fix in about ten minutes.

## Install

```shell
nix profile add github:ToreAad/icicl
```

Now `icicl` in a terminal starts it. (Before Nix had `add`, it was called `install`.) It takes
2.3 GB with all it depends on, less what Nix already has on your machine.

The programs you profile need none of this, only a Slynk or Swank server.

<details>
<summary>On NixOS, in your system's flake</summary>

Add the input, and pass `inputs` to your modules with `specialArgs = { inherit inputs; };`:

```nix
inputs.icicl.url = "github:ToreAad/icicl";
```

Then, in a module:

```nix
{ inputs, pkgs, ... }: {
  environment.systemPackages = [
    inputs.icicl.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
```

</details>

## Upgrade

```shell
nix profile upgrade --refresh icicl
```

This installs the latest commit on `main`. Close and start icicl to use it. `--refresh` has Nix
ask GitHub again, rather than trust what it heard within the last hour.

| To | Run |
| --- | --- |
| See which commit you have | `nix profile list` |
| Go back, if the new one is worse | `nix profile rollback` |
| Uninstall | `nix profile remove icicl` |
| Upgrade in a NixOS flake | `nix flake update icicl`, then `sudo nixos-rebuild switch --flake .` |

`nix profile rollback` undoes the latest change to your profile, whichever package it was to.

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

A Slynk server lets whoever connects run any code as you. Keep it
[on your own machine](docs/guide.md#security).

The window is drawn by [raclette](https://github.com/ToreAad/raclette).

## License

[MIT](LICENSE)
