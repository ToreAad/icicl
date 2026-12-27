# The icicl executable, built with SBCL from nixpkgs (no Quicklisp or Qlot).
# RACLETTE is the Lisp library, and SDL the path of SDL3, which it opens.
{ lib, stdenv, callPackage, makeWrapper, sbcl, raclette, sdl, spectacl-src }:
let
  extraLisp = callPackage ./lisp-packages.nix { inherit sbcl spectacl-src; };
  glFallback = callPackage ./gl-fallback.nix { };
  lisp = sbcl.withPackages (ps:
    [ raclette ps.cl-ppcre ] ++ lib.filter lib.isDerivation (lib.attrValues extraLisp));
in
stdenv.mkDerivation {
  pname = "icicl";
  version = "0.2.0";

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [ ../icicl.asd ../build.lisp ../src ];
  };

  nativeBuildInputs = [ lisp makeWrapper ];
  dontStrip = true; # stripping breaks the embedded SBCL core

  # Compile where the source is installed, so the window Symbols can show it.
  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    mkdir -p $out/share
    cp -r . $out/share/icicl
    export CL_SOURCE_REGISTRY="$out/share/icicl//"
    sbcl --non-interactive --no-userinit --load build.lisp
    runHook postBuild
  '';

  # raclette opens SDL3 with the window, from RACLETTE_SDL3. Outside NixOS the
  # wrapper points EGL at Mesa: see gl-fallback.nix.
  installPhase = ''
    runHook preInstall
    install -Dm755 icicl $out/libexec/icicl
    makeWrapper $out/libexec/icicl $out/bin/icicl \
      --set-default RACLETTE_SDL3 ${sdl} \
      ${lib.optionalString (glFallback != "") "--run ${lib.escapeShellArg glFallback}"}
    runHook postInstall
  '';

  meta = {
    description = "A live profiler for running SBCL images, built with raclette";
    mainProgram = "icicl";
    license = lib.licenses.mit;
    platforms = sbcl.meta.platforms;
  };
}
