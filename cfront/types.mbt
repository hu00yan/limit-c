// C type representation (chibicc-style, LP64: x86-64 SysV and AArch64).

///|
#derive(Eq, Debug)
pub enum TyKind {
  TVoid
  TBool
  TChar
  TShort
  TInt
  TLong
  TInt128
  TFloat
  TDouble
  TLDouble
  TEnum
  TPtr
  TFunc
  TArray
  TVLA
  TStruct
  TUnion
}

///|
pub struct Member {
  mut ty : CType
  mut name : String
  mut offset : Int32
  mut align : Int32
  mut is_bitfield : Bool
  mut bit_offset : Int32
  mut bit_width : Int32
}

///|
pub struct CType {
  mut kind : TyKind
  mut size : Int32
  mut align : Int32
  mut is_unsigned : Bool
  mut is_const : Bool
  mut is_volatile : Bool
  mut is_restrict : Bool
  mut origin : CType?
  mut base : CType?
  mut array_len : Int32
  mut vla_len : Node?
  mut vla_size : Obj?
  mut members : Array[Member]
  mut is_flexible : Bool
  mut is_packed : Bool
  mut tag : String
  mut uid : Int32
  mut return_ty : CType?
  mut params : Array[CType]
  mut param_names : Array[String]
  mut is_variadic : Bool
  mut has_proto : Bool
}

///|
let ty_uid : Ref[Int32] = { val: 0, }

///|
pub fn new_type(kind : TyKind, size : Int32, align : Int32) -> CType {
  ty_uid.val += 1
  {
    kind,
    size,
    align,
    is_unsigned: false,
    is_const: false,
    is_volatile: false,
    is_restrict: false,
    origin: None,
    base: None,
    array_len: 0,
    vla_len: None,
    vla_size: None,
    members: [],
    is_flexible: false,
    is_packed: false,
    tag: "",
    uid: ty_uid.val,
    return_ty: None,
    params: [],
    param_names: [],
    is_variadic: false,
    has_proto: true,
  }
}

///|
pub fn CType::copy(self : CType) -> CType {
  ty_uid.val += 1
  let c = { ..self, origin: Some(self), uid: ty_uid.val, }
  if (self.kind == TStruct || self.kind == TUnion) && self.size < 0 {
    incomplete_copies.push(c)
  }
  c
}

///|
/// Qualified copies (e.g. `const struct S`) taken while S was incomplete;
/// completed together with S.
let incomplete_copies : Array[CType] = []

///|
fn complete_copies_of(t : CType) -> Unit {
  for c in incomplete_copies {
    if c.size >= 0 {
      continue
    }
    let mut o = c.origin
    while o is Some(x) {
      if physical_equal(x, t) {
        c.kind = t.kind
        c.size = t.size
        c.align = t.align
        c.members = t.members
        c.is_flexible = t.is_flexible
        c.is_packed = t.is_packed
        break
      }
      o = x.origin
    }
  }
}

///|
pub fn ty_void() -> CType {
  new_type(TVoid, 1, 1)
}

///|
pub fn ty_bool() -> CType {
  new_type(TBool, 1, 1)
}

///|
pub fn ty_char() -> CType {
  new_type(TChar, 1, 1)
}

///|
pub fn ty_short() -> CType {
  new_type(TShort, 2, 2)
}

///|
pub fn ty_int() -> CType {
  new_type(TInt, 4, 4)
}

///|
pub fn ty_long() -> CType {
  new_type(TLong, 8, 8)
}

///|
pub fn ty_uchar() -> CType {
  let t = new_type(TChar, 1, 1)
  t.is_unsigned = true
  t
}

///|
pub fn ty_ushort() -> CType {
  let t = new_type(TShort, 2, 2)
  t.is_unsigned = true
  t
}

///|
pub fn ty_uint() -> CType {
  let t = new_type(TInt, 4, 4)
  t.is_unsigned = true
  t
}

///|
pub fn ty_ulong() -> CType {
  let t = new_type(TLong, 8, 8)
  t.is_unsigned = true
  t
}

///|
pub fn ty_float() -> CType {
  new_type(TFloat, 4, 4)
}

///|
pub fn ty_double() -> CType {
  new_type(TDouble, 8, 8)
}

///|
pub fn ty_ldouble() -> CType {
  new_type(TLDouble, 16, 16)
}

///|
pub fn ty_enum() -> CType {
  new_type(TEnum, 4, 4)
}

///|
pub fn ty_struct() -> CType {
  new_type(TStruct, 0, 1)
}

///|
pub fn pointer_to(base : CType) -> CType {
  let t = new_type(TPtr, 8, 8)
  t.base = Some(base)
  t.is_unsigned = true
  t
}

///|
pub fn array_of(base : CType, len : Int32) -> CType {
  let t = new_type(TArray, base.size * len, base.align)
  t.base = Some(base)
  t.array_len = len
  t
}

///|
pub fn vla_of(base : CType, len : Node) -> CType {
  let t = new_type(TVLA, 8, 8)
  t.base = Some(base)
  t.vla_len = Some(len)
  t
}

///|
pub fn func_type(ret : CType) -> CType {
  let t = new_type(TFunc, 1, 1)
  t.return_ty = Some(ret)
  t
}

///|
pub fn CType::is_integer(self : CType) -> Bool {
  match self.kind {
    TBool | TChar | TShort | TInt | TLong | TInt128 | TEnum => true
    _ => false
  }
}

///|
pub fn CType::is_flonum(self : CType) -> Bool {
  match self.kind {
    TFloat | TDouble | TLDouble => true
    _ => false
  }
}

///|
pub fn CType::is_numeric(self : CType) -> Bool {
  self.is_integer() || self.is_flonum()
}

///|
pub fn CType::is_scalar(self : CType) -> Bool {
  self.is_numeric() || self.kind == TPtr
}

///|
pub fn CType::is_aggregate(self : CType) -> Bool {
  match self.kind {
    TStruct | TUnion | TArray => true
    _ => false
  }
}

///|
pub fn CType::is_ptr_like(self : CType) -> Bool {
  match self.kind {
    TPtr | TArray | TVLA => true
    _ => false
  }
}

///|
pub fn CType::elem(self : CType) -> CType {
  match self.base {
    Some(b) => b
    None => ty_char()
  }
}

///|
pub fn CType::ret(self : CType) -> CType {
  match self.return_ty {
    Some(r) => r
    None => ty_int()
  }
}

///|
pub fn is_compatible(t1 : CType, t2 : CType) -> Bool {
  if physical_equal(t1, t2) {
    return true
  }
  match t1.origin {
    Some(o) => return is_compatible(o, t2)
    None => ()
  }
  match t2.origin {
    Some(o) => return is_compatible(t1, o)
    None => ()
  }
  if t1.kind != t2.kind {
    return false
  }
  match t1.kind {
    TChar | TShort | TInt | TLong | TInt128 => t1.is_unsigned == t2.is_unsigned
    TFloat | TDouble | TLDouble | TVoid | TBool => true
    TPtr => is_compatible(t1.elem(), t2.elem())
    TFunc => {
      if !is_compatible(t1.ret(), t2.ret()) {
        return false
      }
      if t1.is_variadic != t2.is_variadic {
        return false
      }
      if t1.params.length() != t2.params.length() {
        return false
      }
      for i in 0..<t1.params.length() {
        if !is_compatible(t1.params[i], t2.params[i]) {
          return false
        }
      }
      true
    }
    TArray => {
      if !is_compatible(t1.elem(), t2.elem()) {
        return false
      }
      t1.array_len < 0 || t2.array_len < 0 || t1.array_len == t2.array_len
    }
    _ => false
  }
}

///|
/// LLVM IR type used for a scalar value of this C type.
pub fn CType::llty(self : CType) -> String {
  match self.kind {
    TVoid => "void"
    TBool | TChar => "i8"
    TShort => "i16"
    TInt | TEnum => "i32"
    TLong => "i64"
    TInt128 => "i128"
    TFloat => "float"
    TDouble => "double"
    TLDouble => if is_a64() { "fp128" } else { "x86_fp80" }
    TPtr | TFunc | TVLA => "ptr"
    TArray => "[\{self.array_len.max(0)} x \{self.elem().llmem()}]"
    TStruct | TUnion => "[\{self.size.max(0)} x i8]"
  }
}

///|
/// LLVM type used for memory of this C type.
pub fn CType::llmem(self : CType) -> String {
  match self.kind {
    TFunc => "i8"
    TVoid => "i8"
    _ => self.llty()
  }
}

///|
pub fn CType::bits(self : CType) -> Int32 {
  match self.kind {
    TBool | TChar => 8
    TShort => 16
    TInt | TEnum => 32
    TLong | TPtr => 64
    TInt128 => 128
    _ => self.size * 8
  }
}
