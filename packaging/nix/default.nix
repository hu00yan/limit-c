# nix-build packaging/nix   (Linux x86_64 / aarch64; wraps the prebuilt release tarball)
{ pkgs ? import <nixpkgs> {} }:
pkgs.stdenv.mkDerivation rec {
  pname = "limitc";
  version = "0.1.2";
  arch = if pkgs.stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64";
  src = pkgs.fetchurl {
    url = "https://github.com/hu00yan/limit-c/releases/download/v${version}/limitc-${version}-linux-${arch}.tar.gz";
    sha256 = pkgs.lib.fakeSha256; # replace after the first release
  };
  # Links against nixpkgs' LLVM 19 (no bundled LLVM); compiler-rt from llvmPackages_19.
  nativeBuildInputs = [ pkgs.autoPatchelfHook pkgs.makeWrapper ];
  buildInputs = [ pkgs.llvmPackages_19.libllvm pkgs.stdenv.cc.cc.lib ];
  installPhase = ''
    mkdir -p $out/bin $out/share
    cp bin/limitc $out/bin/
    cp -r share/limitc $out/share/
    wrapProgram $out/bin/limitc \
      --set LIMITC_RT ${pkgs.llvmPackages_19.compiler-rt}/lib/linux \
      --set LIMITC_LLVM_BIN ${pkgs.llvmPackages_19.llvm}/bin \
      --prefix PATH : ${pkgs.lib.makeBinPath [ pkgs.gcc pkgs.binutils ]}
  '';
  meta = { platforms = [ "x86_64-linux" "aarch64-linux" ]; description = "limitc optimizing C compiler"; };
}
