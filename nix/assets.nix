# Files the page needs that others made: jQuery as CLOG ships it, and IBM Plex.
{ runCommand, sbcl, ibm-plex }:
runCommand "icicl-assets" { } ''
  mkdir -p $out/js $out/fonts
  cp ${sbcl.pkgs.clog}/static-files/js/jquery.min.js $out/js/
  cp ${ibm-plex}/share/fonts/truetype/IBMPlexSans-{Regular,Medium,SemiBold}.ttf \
     ${ibm-plex}/share/fonts/truetype/IBMPlexMono-{Regular,Medium}.ttf $out/fonts/
''
