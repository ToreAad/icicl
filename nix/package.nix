# The icicl executable, built with SBCL from nixpkgs (no Quicklisp or Qlot).
{ lib, stdenv, callPackage, makeWrapper, sbcl, sqlite, openssl, libffi, spectacl-src }:
let
  extraLisp = callPackage ./lisp-packages.nix { inherit sbcl spectacl-src; };
  assets = callPackage ./assets.nix { };
  lisp = sbcl.withPackages (ps:
    [ ps.clog ] ++ lib.filter lib.isDerivation (lib.attrValues extraLisp));
in
stdenv.mkDerivation {
  pname = "icicl";
  version = "0.2.0";

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [ ../icicl.asd ../build.lisp ../src ../static ];
  };

  nativeBuildInputs = [ lisp makeWrapper ];
  dontStrip = true; # stripping breaks the embedded SBCL core

  # Compile where the source is installed, so the page can show its own source.
  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    mkdir -p $out/share
    cp -r . $out/share/icicl
    export CL_SOURCE_REGISTRY="$out/share/icicl//"
    sbcl --non-interactive --no-userinit --load build.lisp
    runHook postBuild
  '';

  # The saved core reopens libsqlite3, libssl, libcrypto and libffi by soname
  # when it starts, so they must be on LD_LIBRARY_PATH at run time.
  installPhase = ''
    runHook preInstall
    install -Dm755 icicl $out/libexec/icicl
    makeWrapper $out/libexec/icicl $out/bin/icicl \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ sqlite openssl libffi ]} \
      --set-default ICICL_STATIC $out/share/icicl/static \
      --set-default ICICL_ASSETS ${assets}
    runHook postInstall
  '';

  meta = {
    description = "A live profiler for running SBCL images, built with CLOG";
    mainProgram = "icicl";
    license = lib.licenses.mit;
    platforms = sbcl.meta.platforms;
  };
}
