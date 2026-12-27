{
  description = "icicl: a live profiler for running SBCL images, built with raclette";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Tools for working on a live image and on Lisp source.
    spectacl = {
      url = "github:ToreAad/spectacl";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    clint = {
      url = "github:ToreAad/clint";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The window and the widgets in it.
    raclette = {
      url = "github:ToreAad/raclette";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.spectacl.follows = "spectacl";
      inputs.clint.follows = "clint";
    };
  };

  outputs = { self, nixpkgs, spectacl, clint, raclette }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      extraLisp = pkgs: pkgs.callPackage ./nix/lisp-packages.nix { spectacl-src = spectacl; };

      # raclette for that SBCL, and SDL3, the library it opens windows with.
      racletteLisp = pkgs: raclette.packages.${pkgs.stdenv.hostPlatform.system}.raclette;
      sdl = pkgs: "${nixpkgs.lib.getLib pkgs.sdl3}/lib/${if pkgs.stdenv.hostPlatform.isDarwin then "libSDL3.0.dylib" else "libSDL3.so.0"}";

      # SBCL with everything dev.lisp, test.lisp and build.lisp need.
      devSbcl = pkgs: pkgs.sbcl.withPackages (ps: [ (racletteLisp pkgs) ps.cl-ppcre ps.slynk ps.fiveam ]
        ++ pkgs.lib.filter pkgs.lib.isDerivation (pkgs.lib.attrValues (extraLisp pkgs)));
    in
    {
      packages = forAllSystems (pkgs: rec {
        icicl = pkgs.callPackage ./nix/package.nix {
          spectacl-src = spectacl;
          raclette = racletteLisp pkgs;
          sdl = sdl pkgs;
        };
        default = icicl;
      });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/icicl";
        };
      });

      devShells = forAllSystems (pkgs:
        let system = pkgs.stdenv.hostPlatform.system; in {
          default = pkgs.mkShell {
            packages = [
              (devSbcl pkgs)
              pkgs.just
              spectacl.packages.${system}.default
              clint.packages.${system}.default
            ];
            shellHook = ''
              export CL_SOURCE_REGISTRY="$PWD//"
              export RACLETTE_SDL3=${sdl pkgs}
              ${pkgs.callPackage ./nix/gl-fallback.nix { }}
            '';
          };
        });

      checks = forAllSystems (pkgs:
        let
          system = pkgs.stdenv.hostPlatform.system;
          icicl = self.packages.${system}.default;
        in {
          build = icicl;

          tests = pkgs.runCommand "icicl-tests" { nativeBuildInputs = [ (devSbcl pkgs) ]; } ''
            export HOME=$TMPDIR
            cp -r ${self} src && chmod -R u+w src && cd src
            export CL_SOURCE_REGISTRY="$PWD//"
            sbcl --noinform --non-interactive --no-userinit --load test.lisp
            touch $out
          '';

          lint = pkgs.runCommand "icicl-lint" { nativeBuildInputs = [ clint.packages.${system}.default ]; } ''
            clint --fail-on error ${self}/src
            touch $out
          '';
        } // nixpkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          # The installed executable opens its window and draws, without a screen
          # or a graphics card, until it is interrupted.
          window = pkgs.runCommand "icicl-window" {
            SDL_VIDEODRIVER = "offscreen";
            SDL_AUDIODRIVER = "dummy";
            LIBGL_ALWAYS_SOFTWARE = "1";
            __EGL_VENDOR_LIBRARY_FILENAMES = "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json";
          } ''
            export HOME=$TMPDIR
            ${icicl}/bin/icicl --version | grep -q '^icicl '
            status=0
            timeout --signal=INT --kill-after=20 5 ${icicl}/bin/icicl || status=$?
            test $status = 124 # it was still open when the time was up
            touch $out
          '';
        });
    };
}
