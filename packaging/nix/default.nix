# nix-build packaging/nix   (Linux x86_64; wraps the prebuilt release tarball)
{ pkgs ? import <nixpkgs> {} }:
pkgs.stdenv.mkDerivation rec {
  pname = "limitc";
  version = "0.2.0";
  src = pkgs.fetchurl {
    url = "https://github.com/limit-c/limitc/releases/download/v${version}/limitc-${version}-linux-x86_64.tar.gz";
    sha256 = pkgs.lib.fakeSha256; # replace after the first release
  };
  nativeBuildInputs = [ pkgs.autoPatchelfHook pkgs.makeWrapper ];
  installPhase = ''
    mkdir -p $out/bin $out/lib
    cp bin/limitc $out/bin/
    cp -r lib/limitc $out/lib/
    wrapProgram $out/bin/limitc --prefix PATH : ${pkgs.lib.makeBinPath [ pkgs.gcc pkgs.binutils pkgs.mold ]}
  '';
  meta = { platforms = [ "x86_64-linux" ]; description = "limitc optimizing C compiler"; };
}
