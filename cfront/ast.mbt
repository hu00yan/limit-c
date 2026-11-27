// Typed AST produced by the parser (chibicc-style).

///|
#derive(Eq, Debug)
pub enum NK {
  NNullExpr
  NAdd
  NSub
  NMul
  NDiv
  NNeg
  NMod
  NBitAnd
  NBitOr
  NBitXor
  NShl
  NShr
  NEq
  NNe
  NLt
  NLe
  NAssign
  NCond
  NComma
  NMember
  NAddr
  NDeref
  NNot
  NBitNot
  NLogAnd
  NLogOr
  NReturn
  NIf
  NFor
  NDo
  NSwitch
  NCase
  NBlock
  NGoto
  NGotoExpr
  NLabel
  NLabelVal
  NFuncall
  NExprStmt
  NStmtExpr
  NVar
  NNum
  NCast
  NMemzero
  NAsm
  NBuiltin
  NVlaPtr
}

///|
pub struct Relocation {
  offset : Int32
  label : String
  addend : Int64
}

///|
pub struct AsmOperand {
  constraint : String
  expr : Node
  name : String
}

///|
pub struct Node {
  mut kind : NK
  mut ty : CType?
  tok : Token
  mut lhs : Node?
  mut rhs : Node?
  mut cond : Node?
  mut then_ : Node?
  mut els : Node?
  mut init : Node?
  mut inc : Node?
  mut body : Array[Node]
  mut member : Member?
  mut func_ty : CType?
  mut args : Array[Node]
  mut ret_buffer : Obj?
  mut obj : Obj?
  mut ival : Int64
  mut fval : Double
  mut label : String
  mut unique_label : String
  mut brk_label : String
  mut cont_label : String
  mut case_begin : Int64
  mut case_end : Int64
  mut cases : Array[Node]
  mut default_case : Node?
  mut builtin : String
  mut asm_str : String
  mut asm_outputs : Array[AsmOperand]
  mut asm_inputs : Array[AsmOperand]
  mut asm_clobbers : Array[String]
  mut asm_volatile : Bool
  mut is_switch_case : Bool
}

///|
pub struct Obj {
  mut name : String
  mut ty : CType
  tok : Token
  mut is_local : Bool
  mut align : Int32
  mut llname : String
  mut is_function : Bool
  mut is_definition : Bool
  mut is_static : Bool
  mut is_extern : Bool
  mut is_inline : Bool
  mut is_tentative : Bool
  mut is_tls : Bool
  mut is_weak : Bool
  mut alias_of : String
  mut section : String
  mut is_constructor : Bool
  mut is_destructor : Bool
  mut is_used : Bool
  mut is_noreturn : Bool
  fn_attrs : Array[String]
  mut has_init : Bool
  mut init_data : Bytes
  mut rels : Array[Relocation]
  mut params : Array[Obj]
  mut body : Node?
  mut locals : Array[Obj]
  mut va_area : Obj?
  mut asm_name : String
  mut refs : Array[String]
  mut is_live : Bool
  mut is_root : Bool
  mut is_referenced : Bool
  mut no_alias_params : Bool
  mut is_const_data : Bool
  mut is_gnu_inline_only : Bool
  mut is_restricted : Bool // restricted C (pragma / profile): checked + optimised harder
  mut restricted_from : String // why: "pragma at f.c:3" / "profile"
}

///|
let llname_counter : Ref[Int32] = { val: 0, }

///|
pub fn new_obj(name : String, ty : CType, tok : Token) -> Obj {
  {
    name,
    ty,
    tok,
    is_local: false,
    align: ty.align,
    llname: name,
    is_function: false,
    is_definition: false,
    is_static: false,
    is_extern: false,
    is_inline: false,
    is_tentative: false,
    is_tls: false,
    is_weak: false,
    alias_of: "",
    section: "",
    is_constructor: false,
    is_destructor: false,
    is_used: false,
    is_noreturn: false,
    fn_attrs: [],
    has_init: false,
    init_data: b"",
    rels: [],
    params: [],
    body: None,
    locals: [],
    va_area: None,
    asm_name: "",
    refs: [],
    is_live: false,
    is_root: false,
    is_referenced: false,
    no_alias_params: false,
    is_const_data: false,
    is_restricted: false,
    restricted_from: "",
    is_gnu_inline_only: false,
  }
}

///|
pub fn new_node(kind : NK, tok : Token) -> Node {
  {
    kind,
    ty: None,
    tok,
    lhs: None,
    rhs: None,
    cond: None,
    then_: None,
    els: None,
    init: None,
    inc: None,
    body: [],
    member: None,
    func_ty: None,
    args: [],
    ret_buffer: None,
    obj: None,
    ival: 0L,
    fval: 0.0,
    label: "",
    unique_label: "",
    brk_label: "",
    cont_label: "",
    case_begin: 0L,
    case_end: 0L,
    cases: [],
    default_case: None,
    builtin: "",
    asm_str: "",
    asm_outputs: [],
    asm_inputs: [],
    asm_clobbers: [],
    asm_volatile: false,
    is_switch_case: false,
  }
}

///|
pub fn Node::t(self : Node) -> CType {
  match self.ty {
    Some(t) => t
    None => {
      error_tok(self.tok, "internal: untyped node")
      ty_int()
    }
  }
}

///|
pub fn Node::l(self : Node) -> Node {
  self.lhs.unwrap()
}

///|
pub fn Node::r(self : Node) -> Node {
  self.rhs.unwrap()
}
