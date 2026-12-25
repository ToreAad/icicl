{
  description = "icicl: a live profiler for running SBCL images, built with CLOG";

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
  };

  outputs = { self, nixpkgs, spectacl, clint }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      extraLisp = pkgs: pkgs.callPackage ./nix/lisp-packages.nix { spectacl-src = spectacl; };

      # SBCL with everything dev.lisp, test.lisp and build.lisp need.
      devSbcl = pkgs: pkgs.sbcl.withPackages (ps: [ ps.clog ps.slynk ps.fiveam ]
        ++ pkgs.lib.filter pkgs.lib.isDerivation (pkgs.lib.attrValues (extraLisp pkgs)));

      assets = pkgs: pkgs.callPackage ./nix/assets.nix { };
    in
    {
      packages = forAllSystems (pkgs: rec {
        icicl = pkgs.callPackage ./nix/package.nix { spectacl-src = spectacl; };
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
              export ICICL_ASSETS=${assets pkgs}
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

          # The installed executable serves its page and assets, and refuses a
          # websocket from another site.
          serves = pkgs.runCommand "icicl-serves" { nativeBuildInputs = [ pkgs.curl ]; } ''
            export HOME=$TMPDIR
            ${icicl}/bin/icicl --no-browser --port 8421 &
            url=http://localhost:8421
            curl -sf --retry 40 --retry-delay 1 --retry-connrefused $url/ | grep -q app.css
            for path in image symbols listener app.css js/jquery.min.js js/boot.js fonts/IBMPlexSans-Regular.ttf; do
              curl -sf $url/$path -o /dev/null
            done
            status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
            test "$(status -H 'Origin: https://example.com' $url/clog)" = 403
            test "$(status $url/clog)" = 403
            test "$(status -H 'Host: example.com' $url/)" = 403
            kill %1
            touch $out
          '';

          lint = pkgs.runCommand "icicl-lint" { nativeBuildInputs = [ clint.packages.${system}.default ]; } ''
            clint --fail-on error ${self}/src
            touch $out
          '';
        });
    };
}
