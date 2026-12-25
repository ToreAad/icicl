# Common Lisp libraries that nixpkgs does not have, built with SBCL.
#
# To add a library, give it an entry built with sbcl.buildASDFSystem, then add
# it to :depends-on in icicl.asd. It reaches the dev shell, the checks and the
# executable.
{ sbcl, spectacl-src }:
{
  # The Slynk client, used here as a library.
  spectacl = sbcl.buildASDFSystem {
    pname = "spectacl";
    version = "0.1.0";
    src = spectacl-src;
  };
}
