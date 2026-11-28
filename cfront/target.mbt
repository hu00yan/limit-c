// Target description used by the C front end: the data model is LP64 on
// every supported target; what differs is the procedure call standard
// (x86-64 SysV vs AAPCS64), plain char signedness, long double, wchar_t and
// the predefined macros. One compile is for one target, so it is global.

///|
#derive(Eq, Debug)
pub(all) enum Arch {
  X86_64
  AArch64
}

///|
let target_arch : Ref[Arch] = { val: X86_64, }

///|
/// Plain `char` is unsigned (AAPCS64) unless -fsigned-char; signed on x86-64
/// unless -funsigned-char. None = the target's default.
let char_unsigned_override : Ref[Bool?] = { val: None, }

///|
/// Select the target for the following preprocess/parse/irgen calls.
pub fn set_target(arch : Arch, char_unsigned? : Bool) -> Unit {
  target_arch.val = arch
  char_unsigned_override.val = char_unsigned
}

///|
pub fn current_arch() -> Arch {
  target_arch.val
}

///|
fn is_a64() -> Bool {
  target_arch.val == AArch64
}

///|
fn plain_char_unsigned() -> Bool {
  match char_unsigned_override.val {
    Some(b) => b
    None => is_a64()
  }
}

///|
/// Type of plain `char` (distinct signedness per target).
pub fn ty_plain_char() -> CType {
  if plain_char_unsigned() {
    ty_uchar()
  } else {
    ty_char()
  }
}

///|
/// wchar_t: int on x86-64, unsigned int on AArch64.
fn ty_wchar() -> CType {
  if is_a64() {
    ty_uint()
  } else {
    ty_int()
  }
}

///|
pub fn target_triple() -> String {
  match target_arch.val {
    X86_64 => "x86_64-pc-linux-gnu"
    AArch64 => "aarch64-unknown-linux-gnu"
  }
}

///|
pub fn target_datalayout() -> String {
  match target_arch.val {
    X86_64 =>
      "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
    AArch64 => "e-m:e-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"
  }
}
