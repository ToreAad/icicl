# icicl recipes. `just run` needs only Nix; the others run inside
# `nix develop`, which provides SBCL with every dependency.

set positional-arguments

default:
    @just --list

# Open icicl in the browser, e.g. just run --port 9000
run *args:
    nix run . -- "$@"

# Start the development image from source with Slynk (ICICL_SLYNK_PORT, default 4006)
dev:
    nix develop -c sbcl --load dev.lisp

# Run the FiveAM unit tests
test:
    nix develop -c sbcl --noinform --non-interactive --no-userinit --load test.lisp

# Run clint on src/
lint:
    nix develop -c clint --fail-on error src

# Build ./result/bin/icicl
build:
    nix build

# Run every Nix check (build, tests, a served page, lint)
check:
    nix flake check -L
