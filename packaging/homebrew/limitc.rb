# Homebrew formula (Linux x86_64 only for now).
# macOS / Apple Silicon is NOT supported yet: the cfront IR generator lowers
# calls with the x86-64 SysV ABI and the driver emits ELF + glibc link lines.
# An M1 port needs AArch64 AAPCS/Darwin ABI lowering, a Mach-O link line
# (ld64, -syslibroot $(xcrun --show-sdk-path)) and an arm64 build against llvm@19.
class Limitc < Formula
  desc "Optimizing C compiler: MoonBit frontend on LLVM 19, PGO/BOLT/sanitizers"
  homepage "https://github.com/hu00yan/limit-c"
  version "0.1.0"
  license "Apache-2.0"

  depends_on :linux
  depends_on arch: :x86_64

  # Prebuilt binary, dynamically linked against llvm@19's libLLVM.
  url "https://github.com/hu00yan/limit-c/releases/download/v0.1.0/limitc-0.1.0-linux-x86_64.tar.gz"
  sha256 "REPLACE_WITH_RELEASE_SHA256"

  head do
    url "https://github.com/hu00yan/limit-c.git", branch: "main"
  end

  depends_on "llvm@19" # libLLVM.so.19.1, compiler-rt, llvm-symbolizer, llvm-bolt

  def install
    if build.head?
      ENV["LLVM_CONFIG"] = Formula["llvm@19"].opt_bin/"llvm-config"
      system "scripts/build-release.sh" # requires `moon` (MoonBit) on PATH
      cd Dir["release-out/limitc-*-linux-x86_64"].first do
        bin.install "bin/limitc"
        (share/"limitc").install Dir["share/limitc/*"]
      end
    else
      bin.install "bin/limitc"
      (share/"limitc").install Dir["share/limitc/*"]
    end
  end

  test do
    (testpath/"t.c").write <<~C
      #include <stdio.h>
      int main(void) { printf("%d\\n", 6 * 7); return 0; }
    C
    system bin/"limitc", "-O2", "t.c", "-o", "t"
    assert_equal "42\n", shell_output("./t")
    assert_match "limitc #{version}", shell_output("#{bin}/limitc --version")
  end
end
