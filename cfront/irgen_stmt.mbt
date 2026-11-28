// Statements, functions and module assembly.

///|
fn IRGen::stmt(self : IRGen, n : Node) -> Unit {
  self.at(n.tok)
  match n.kind {
    NIf => {
      let c = self.cond(n.cond.unwrap())
      let lt = self.fresh_label("if.then")
      let le = self.fresh_label("if.else")
      let lend = self.fresh_label("if.end")
      match n.els {
        Some(e) => {
          self.emit_term("br i1 \{c}, label %\{lt}, label %\{le}")
          self.label(lt)
          self.stmt(n.then_.unwrap())
          self.br(lend)
          self.label(le)
          self.stmt(e)
          self.br(lend)
        }
        None => {
          self.emit_term("br i1 \{c}, label %\{lt}, label %\{lend}")
          self.label(lt)
          self.stmt(n.then_.unwrap())
          self.br(lend)
        }
      }
      self.label(lend)
    }
    NFor => {
      match n.init {
        Some(i) => self.stmt(i)
        None => ()
      }
      let lcond = self.fresh_label("for.cond")
      let lbody = self.fresh_label("for.body")
      self.br(lcond)
      self.label(lcond)
      match n.cond {
        Some(c) => {
          let v = self.cond(c)
          self.emit_term("br i1 \{v}, label %\{lbody}, label %\{n.brk_label}")
        }
        None => self.br(lbody)
      }
      self.label(lbody)
      self.stmt(n.then_.unwrap())
      self.label(n.cont_label)
      match n.inc {
        Some(e) => {
          let _ = self.expr(e)
          ()
        }
        None => ()
      }
      self.br(lcond)
      self.label(n.brk_label)
    }
    NDo => {
      let lbody = self.fresh_label("do.body")
      self.br(lbody)
      self.label(lbody)
      self.stmt(n.then_.unwrap())
      self.label(n.cont_label)
      let v = self.cond(n.cond.unwrap())
      self.emit_term("br i1 \{v}, label %\{lbody}, label %\{n.brk_label}")
      self.label(n.brk_label)
    }
    NSwitch => {
      let c = n.cond.unwrap()
      let ct = c.t()
      let v = self.expr(c)
      let ty = ct.llty()
      let bits = ct.bits()
      let dflt = match n.default_case {
        Some(d) => d.label
        None => n.brk_label
      }
      // Like clang: ranges of fewer than 64 values become switch entries;
      // longer ones become one `(v - b) <=u (e - b)` test each, reached from
      // the switch's default edge. The parser rejects overlapping cases, so
      // every value has at most one destination and the order is free.
      let uns = ct.is_unsigned
      let entries = []
      let long_ranges : Array[(Int64, Int64, String)] = []
      for cs in n.cases {
        let b = trunc_signed(cs.case_begin, bits)
        let e = trunc_signed(cs.case_end, bits)
        if case_range_empty(b, e, bits, uns) {
          continue
        }
        let span = case_range_span(b, e, bits)
        if span >= 64UL {
          long_ranges.push((b, e, cs.label))
        } else {
          let mut x = b
          for _ in 0UL..<=span {
            entries.push("\{ty} \{trunc_signed(x, bits)}, label %\{cs.label}")
            x += 1L
          }
        }
      }
      let sw_dflt = if long_ranges.is_empty() {
        dflt
      } else {
        self.fresh_label("sw.ranges")
      }
      self.emit_term(
        "switch \{ty} \{v}, label %\{sw_dflt} [ \{entries.join(" ")} ]",
      )
      if !long_ranges.is_empty() {
        self.label(sw_dflt)
        for i, r in long_ranges {
          let (b, e, target) = r
          let d = self.fresh()
          self.emit("\{d} = sub \{ty} \{v}, \{b}")
          let c = self.fresh()
          self.emit("\{c} = icmp ule \{ty} \{d}, \{trunc_signed(e - b, bits)}")
          let nxt = if i + 1 == long_ranges.length() {
            dflt
          } else {
            self.fresh_label("sw.ranges")
          }
          self.emit_term("br i1 \{c}, label %\{target}, label %\{nxt}")
          if nxt != dflt {
            self.label(nxt)
          }
        }
      }
      self.stmt(n.then_.unwrap())
      self.label(n.brk_label)
    }
    NCase => {
      self.label(n.label)
      self.stmt(n.l())
    }
    NBlock =>
      for s in n.body {
        self.stmt(s)
      }
    NGoto => self.br(n.unique_label)
    NGotoExpr => {
      let v = self.expr(n.l())
      self.emit_term("indirectbr ptr \{v}, [@@IBR@@]")
    }
    NLabel => {
      self.label(n.unique_label)
      self.stmt(n.l())
    }
    NReturn => self.gen_return(n.lhs)
    NExprStmt => {
      let _ = self.expr(n.l())
      ()
    }
    NAsm => self.asm_stmt(n)
    _ => {
      let _ = self.expr(n)
      ()
    }
  }
}

///|
fn IRGen::gen_return(self : IRGen, e : Node?) -> Unit {
  let f = self.cur_fn.unwrap()
  let rt = f.ty.ret()
  let lw = lower_sig(f.ty, [])
  match e {
    None => {
      if lw.ret_ty == "void" {
        self.emit_term("ret void")
      } else {
        self.emit_term("ret \{lw.ret_ty} zeroinitializer")
      }
      return
    }
    Some(x) => {
      let v = self.expr(x)
      match lw.ret_class {
        AIgnore => self.emit_term("ret void")
        ADirect => {
          let v2 = self.cast_val(v, x.t(), rt)
          self.emit_term("ret \{rt.llty()} \{v2}")
        }
        AMemory => {
          self.memcpy(self.sret, v, rt.size, rt.align)
          self.emit_term("ret void")
        }
        AAgg(lt, irsz, _) => {
          let r = self.load_agg(v, rt, lt, irsz)
          self.emit_term("ret \{lt} \{r}")
        }
        AIndirect => self.emit_term("ret void")
        ACoerce(parts) => {
          let vals = self.load_parts(v, parts, rt.size, rt.align.min(8))
          if parts.length() == 1 {
            self.emit_term("ret \{parts[0]} \{vals[0]}")
          } else {
            let sty = coerce_struct_ty(parts)
            let a = self.fresh()
            self.emit(
              "\{a} = insertvalue \{sty} poison, \{parts[0]} \{vals[0]}, 0",
            )
            let b = self.fresh()
            self.emit(
              "\{b} = insertvalue \{sty} \{a}, \{parts[1]} \{vals[1]}, 1",
            )
            self.emit_term("ret \{sty} \{b}")
          }
        }
      }
    }
  }
}

///|
fn IRGen::function(self : IRGen, f : Obj) -> Unit {
  self.fb = StringBuilder()
  self.allocas = StringBuilder()
  self.tmp = 0
  self.terminated = false
  self.cur_fn = Some(f)
  self.cur_block = "body"
  self.label_addr_taken = []
  for lv in label_vals {
    if lv.0 == f.llname {
      self.label_addr_taken.push(lv.1.unique_label)
    }
  }
  self.local_names.clear()
  self.sret = ""
  let fty = f.ty
  let lw = lower_sig(fty, fty.params)
  let ps = []
  self.cur_sp = -1
  if self.opts.debug_lines {
    // the definition's body token: f.tok may come from an earlier declaration
    let dt = match f.body {
      Some(b) => b.tok
      None => f.tok
    }
    let dt = match dt.origin {
      Some(o) => o
      None => dt
    }
    let file = self.dbg_file(dt.file.name)
    let line = dt.line.max(1)
    let lnk = if f.is_static { "DISPFlagLocalToUnit | " } else { "" }
    self.cur_sp = self.new_md(
      "distinct !DISubprogram(name: \"\{llvm_string_escape(f.name)}\", scope: !\{file}, file: !\{file}, line: \{line}, type: !3, scopeLine: \{line}, spFlags: \{lnk}DISPFlagDefinition | DISPFlagOptimized, unit: !1)",
    )
    self.cur_fn_file = dt.file.idx
    self.cur_line = line
  }
  let prologue = StringBuilder()
  if lw.sret {
    self.sret = "%sret"
    ps.push(
      "ptr noalias sret([\{fty.ret().size} x i8]) align \{fty.ret().align.max(8)} %sret",
    )
  }
  // allocas for all locals
  let params_set : Map[String, Bool] = {}
  for p in f.params {
    params_set[p.llname] = true
  }
  for v in f.locals {
    let n = self.lname(v)
    let t = v.ty
    let al = v.align.max(t.align).max(1)
    if t.kind == TVLA {
      self.allocas.write_string("  \{n} = alloca ptr, align 8\n")
    } else if t.is_aggregate() || t.kind == TFunc || t.kind == TVoid {
      self.allocas.write_string(
        "  \{n} = alloca [\{t.size.max(1)} x i8], align \{al}\n",
      )
    } else {
      self.allocas.write_string("  \{n} = alloca \{t.llty()}, align \{al}\n")
    }
  }
  self.soa_params.clear()
  self.soa_slots.clear()
  if self.opts.soa_structs.length() > 0 &&
    !self.opts.soa_disabled_fns.contains(f.llname) {
    let (sps, diags) = soa_check(f, self.opts.soa_structs)
    if diags.length() == 0 {
      for sp in sps {
        self.soa_params[sp.llname] = sp
      }
    }
  }
  for i, p in f.params {
    let (t, c) = lw.params[i]
    let slot = self.lname(p)
    if self.soa_params.contains(p.llname) {
      for k, m in p.ty.elem().members {
        let fs = "%soa.\{i}.\{k}"
        ps.push("ptr noalias %a\{i}.f\{k}")
        self.allocas.write_string("  \{fs} = alloca ptr, align 8\n")
        prologue.write_string("  store ptr %a\{i}.f\{k}, ptr \{fs}, align 8\n")
        self.soa_slots[p.llname + "/" + m.name] = fs
      }
      continue
    }
    match c {
      ADirect => {
        let restrict = t.kind == TPtr &&
          (t.is_restrict || self.opts.implicit_restrict || f.is_restricted)
        let na = if restrict { " noalias" } else { "" }
        ps.push("\{t.llty()}\{ext_attr(t)}\{na} %a\{i}")
        prologue.write_string(
          "  store \{t.llty()} %a\{i}, ptr \{slot}, align \{t.align.max(1)}\n",
        )
      }
      ACoerce(parts) =>
        for k, pt in parts {
          ps.push("\{pt} %a\{i}.\{k}")
          prologue.write_string(
            "  %a\{i}.\{k}.p = getelementptr inbounds i8, ptr \{slot}, i64 \{k * 8}\n",
          )
          prologue.write_string(
            "  store \{pt} %a\{i}.\{k}, ptr %a\{i}.\{k}.p, align 1\n",
          )
        }
      AMemory => {
        ps.push("ptr byval([\{t.size} x i8]) align \{t.align.max(8)} %a\{i}")
        self.local_names[p.llname] = "%a\{i}"
      }
      AIndirect => {
        ps.push("ptr %a\{i}")
        self.local_names[p.llname] = "%a\{i}"
      }
      AAgg(lt, irsz, attr) => {
        ps.push("\{lt}\{attr} %a\{i}")
        if irsz <= t.size {
          prologue.write_string(
            "  store \{lt} %a\{i}, ptr \{slot}, align \{t.align.max(1)}\n",
          )
        } else {
          // the IR value is wider than the object: spill, then copy its bytes
          self.allocas.write_string(
            "  %a\{i}.c = alloca [\{irsz} x i8], align 16\n",
          )
          prologue.write_string(
            "  store \{lt} %a\{i}, ptr %a\{i}.c, align 16\n",
          )
          self.intrinsic(
            "llvm.memcpy.p0.p0.i64", "declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)",
          )
          prologue.write_string(
            "  call void @llvm.memcpy.p0.p0.i64(ptr \{slot}, ptr %a\{i}.c, i64 \{t.size}, i1 false)\n",
          )
        }
      }
      AIgnore => ps.push("\{t.llty()} %a\{i}")
    }
  }
  if fty.is_variadic {
    ps.push("...")
  }
  self.stmt(f.body.unwrap())
  if !self.terminated {
    if f.name == "main" && lw.ret_ty == "i32" {
      self.emit_term("ret i32 0")
    } else if lw.ret_ty == "void" {
      self.emit_term("ret void")
    } else {
      self.emit_term("ret \{lw.ret_ty} zeroinitializer")
    }
  }
  let linkage = if f.is_gnu_inline_only {
    "available_externally "
  } else if f.is_static {
    "internal "
  } else if f.is_weak {
    "weak "
  } else {
    ""
  }
  let ra = if lw.ret_class == ADirect { ext_attr(fty.ret()) } else { "" }
  let mut attrs = "#0"
  if f.is_noreturn {
    attrs = attrs + " noreturn"
  }
  let noinl = f.fn_attrs.contains("noinline")
  for a in f.fn_attrs {
    if a != "alwaysinline" || !noinl {
      attrs = attrs + " " + a
    }
  }
  if f.is_inline && !noinl && !f.fn_attrs.contains("alwaysinline") {
    attrs = attrs + " inlinehint"
  }
  let sec = if f.section != "" { " section \"\{f.section}\"" } else { "" }
  let sec = if self.cur_sp >= 0 { sec + " !dbg !\{self.cur_sp}" } else { sec }
  self.cur_sp = -1
  let mut body = self.fb.to_string()
  if body.contains("@@IBR@@") {
    let ls = []
    let seen : Map[String, Bool] = {}
    for l in self.label_addr_taken {
      if !seen.contains(l) {
        seen[l] = true
        ls.push("label %\{l}")
      }
    }
    body = body.replace_all(old="@@IBR@@", new=ls.join(", "))
  }
  self.out.write_string(
    "define \{linkage}\{ra} \{lw.ret_ty} @\{quote_name(f.llname)}(\{ps.join(", ")}) \{attrs}\{sec} {\n",
  )
  self.out.write_string("entry:\n")
  self.out.write_string(self.allocas.to_string())
  self.out.write_string(prologue.to_string())
  self.out.write_string("  br label %body\nbody:\n")
  self.out.write_string(body)
  self.out.write_string("}\n\n")
  self.cur_fn = None
}

///|
/// Generate a textual LLVM module for a parsed translation unit.
pub fn gen_module(
  globals : Array[Obj],
  toplevel_asm : Array[String],
  opts : GenOptions,
) -> String {
  let g = IRGen::new(opts)
  if keep_alive.val {
    keep_irgens.push(g)
    keep_globals.push(globals)
  }
  // Merge duplicates (the parser already merges redeclarations; be safe).
  let objs : Array[Obj] = []
  let seen : Map[String, Int32] = {}
  for o in globals {
    match seen.get(o.llname) {
      Some(i) => {
        let prev = objs[i]
        if !prev.is_definition && o.is_definition {
          objs[i] = o
        } else if prev.is_function && prev.body is None && o.body is Some(_) {
          objs[i] = o
        }
      }
      None => {
        seen[o.llname] = objs.length()
        objs.push(o)
      }
    }
  }
  for o in objs {
    g.by_llname[o.llname] = o
  }
  // relocation targets must be declared even if only referenced from data
  for o in objs {
    for r in o.rels {
      match g.by_llname.get(r.label) {
        Some(t) => g.mutable_refs[t.llname] = t
        None => ()
      }
    }
  }
  if opts.const_globals {
    // only internal globals: another TU (C or C++) may write an exported one
    for o in never_written_globals(objs) {
      if o.is_static {
        g.const_set[o.llname] = true
      }
    }
  }
  g.any_restricted = objs.iter().any(o => o.is_function && o.is_restricted)
  if opts.field_split {
    g.gsoa = gsoa_candidates(objs, field_split=true)
  } else if g.any_restricted && opts.restricted_soa {
    g.gsoa = gsoa_candidates(objs)
  }
  g.out.write_string("; ModuleID = '\{opts.module_name}'\n")
  g.out.write_string("target datalayout = \"\{target_datalayout()}\"\n")
  g.out.write_string("target triple = \"\{target_triple()}\"\n\n")
  for a in toplevel_asm {
    g.out.write_string("module asm \"\{llvm_string_escape(a)}\"\n")
  }
  // functions first (so that references are known), then data
  let fn_out = StringBuilder()
  let used = []
  for o in objs {
    if o.is_function && o.body is Some(_) && o.alias_of == "" {
      g.defined[o.llname] = true
    } else if !o.is_function && o.is_definition {
      g.defined[o.llname] = true
    }
  }
  let saved = g.out.to_string()
  g.out.reset()
  // Internal (static) functions are emitted only when something emitted
  // references them, like clang's deferred emission; LLVM's GlobalDCE would
  // delete the others anyway, so the program is unchanged, but unused
  // `static inline` header functions no longer cost irgen, IR parsing,
  // verification and early optimisation. References are taken from irgen's
  // own record (`mutable_refs`, filled by every `@name` it prints), so the
  // set is complete by construction.
  let alias_targets : Map[String, Bool] = {}
  for o in objs {
    if o.alias_of != "" {
      alias_targets[o.alias_of] = true
    }
  }
  let emitted_fns : Map[String, Bool] = {}
  let emit_fn = fn(o : Obj) {
    emitted_fns[o.llname] = true
    g.function(o)
    if o.is_constructor {
      g.ctors.push(o.llname)
    }
    if o.is_destructor {
      g.dtors.push(o.llname)
    }
    if o.is_used {
      used.push(o.llname)
    }
  }
  let deferrable = fn(o : Obj) {
    o.is_static &&
    !o.is_used &&
    !o.is_constructor &&
    !o.is_destructor &&
    !alias_targets.contains(o.llname) &&
    !alias_targets.contains(o.name)
  }
  for o in objs {
    if o.is_function && o.body is Some(_) && o.alias_of == "" && !deferrable(o) {
      emit_fn(o)
    }
  }
  let emit_referenced = fn() {
    let mut changed = true
    while changed {
      changed = false
      for o in objs {
        if o.is_function &&
          o.body is Some(_) &&
          o.alias_of == "" &&
          !emitted_fns.contains(o.llname) &&
          g.mutable_refs.contains(o.llname) {
          emit_fn(o)
          changed = true
        }
      }
    }
  }
  emit_referenced()
  fn_out.write_string(g.out.to_string())
  g.out.reset()
  g.out.write_string(saved)
  // data
  let emitted_vars : Map[String, Bool] = {}
  for o in objs {
    if o.is_function {
      continue
    }
    if !o.is_definition && !g.mutable_refs.contains(o.llname) {
      continue
    }
    emitted_vars[o.llname] = true
    if g.gsoa.get(o.llname) is Some(c) {
      g.emit_gsoa(c)
    } else if o.alias_of != "" ||
      o.is_definition ||
      g.mutable_refs.contains(o.llname) {
      g.emit_global(o)
    }
    if o.is_used && o.is_static {
      used.push(o.llname)
    }
  }
  // static functions referenced only from data (function-pointer tables,
  // `&&label` initializers), then the external variables they use
  let data_text = g.out.to_string()
  g.out.reset()
  emit_referenced()
  fn_out.write_string(g.out.to_string())
  g.out.reset()
  g.out.write_string(data_text)
  for o in objs {
    if !o.is_function &&
      !emitted_vars.contains(o.llname) &&
      g.mutable_refs.contains(o.llname) {
      emitted_vars[o.llname] = true
      g.emit_global(o)
    }
  }
  // function aliases
  for o in objs {
    if o.is_function && o.alias_of != "" {
      g.out.write_string(
        "@\{quote_name(o.llname)} = alias i8, ptr @\{quote_name(o.alias_of)}\n",
      )
      g.defined[o.llname] = true
    }
  }
  g.out.write_string("\n")
  g.out.write_string(fn_out.to_string())
  // declarations for referenced but undefined functions
  let declared : Map[String, Bool] = {}
  for o in objs {
    if o.is_function &&
      !g.defined.contains(o.llname) &&
      g.mutable_refs.contains(o.llname) {
      let wk = if o.is_weak { "extern_weak " } else { "" }
      g.out.write_string("declare \{wk}\{g.fn_decl_sig(o)} #0\n")
      declared[o.llname] = true
    }
  }
  for name, decl in g.intrinsics {
    if !declared.contains(name) && !g.defined.contains(name) {
      g.out.write_string(decl + "\n")
    }
  }
  g.ub_emit_globals()
  if g.ctors.length() > 0 {
    let es = g.ctors.map(c => {
      "{ i32, ptr, ptr } { i32 65535, ptr @\{quote_name(c)}, ptr null }"
    })
    g.out.write_string(
      "@llvm.global_ctors = appending global [\{es.length()} x { i32, ptr, ptr }] [\{es.join(", ")}]\n",
    )
  }
  if g.dtors.length() > 0 {
    let es = g.dtors.map(c => {
      "{ i32, ptr, ptr } { i32 65535, ptr @\{quote_name(c)}, ptr null }"
    })
    g.out.write_string(
      "@llvm.global_dtors = appending global [\{es.length()} x { i32, ptr, ptr }] [\{es.join(", ")}]\n",
    )
  }
  if used.length() > 0 {
    let es = used.map(u => "ptr @\{quote_name(u)}")
    g.out.write_string(
      "@llvm.used = appending global [\{es.length()} x ptr] [\{es.join(", ")}], section \"llvm.metadata\"\n",
    )
  }
  g.out.write_string(
    "\nattributes #0 = { nounwind uwtable \"frame-pointer\"=\"none\" }\nattributes #1 = { returns_twice }\n",
  )
  if opts.strict_aliasing || g.any_restricted {
    g.out.write_string(
      (
        #|
        #|!20 = !{!"Simple C/C++ TBAA"}
        #|!21 = !{!"omnipotent char", !20, i64 0}
        #|!22 = !{!"short", !21, i64 0}
        #|!23 = !{!"int", !21, i64 0}
        #|!24 = !{!"long", !21, i64 0}
        #|!25 = !{!"float", !21, i64 0}
        #|!26 = !{!"double", !21, i64 0}
        #|!27 = !{!"long double", !21, i64 0}
        #|!28 = !{!"any pointer", !21, i64 0}
        #|!30 = !{!21, !21, i64 0}
        #|!31 = !{!22, !22, i64 0}
        #|!32 = !{!23, !23, i64 0}
        #|!33 = !{!24, !24, i64 0}
        #|!34 = !{!25, !25, i64 0}
        #|!35 = !{!26, !26, i64 0}
        #|!36 = !{!27, !27, i64 0}
        #|!37 = !{!28, !28, i64 0}
        #|
      ),
    )
  }
  if opts.debug_lines {
    let f = g.dbg_file(opts.module_name)
    g.out.write_string(
      "\n!llvm.dbg.cu = !{!1}\n!llvm.module.flags = !{!4, !5}\n",
    )
    g.out.write_string(
      "!1 = distinct !DICompileUnit(language: DW_LANG_C11, file: !\{f}, producer: \"limitc\", isOptimized: true, runtimeVersion: 0, emissionKind: FullDebug)\n",
    )
    g.out.write_string("!2 = !{}\n!3 = !DISubroutineType(types: !2)\n")
    g.out.write_string(
      "!4 = !{i32 7, !\"Dwarf Version\", i32 5}\n!5 = !{i32 2, !\"Debug Info Version\", i32 3}\n",
    )
    g.out.write_string(g.md.to_string())
  }
  g.out.to_string()
}

///|
/// Emit an internal array of structs as one array per scalar leaf.
fn IRGen::emit_gsoa(self : IRGen, c : GSoa) -> Unit {
  let o = c.obj
  let zero = !o.has_init || o.init_data.length() == 0 || all_zero(o.init_data)
  for grp in c.groups {
    let (sfx, stride, parts) = grp
    let total = stride * c.n
    let init = if zero {
      "zeroinitializer"
    } else {
      let b : Array[Byte] = Array::make(total, b'\x00')
      for i in 0..<c.n {
        for p in parts {
          let (src, dst, sz) = p
          for k in 0..<sz {
            let si = i * c.stride + src + k
            if si < o.init_data.length() {
              b[i * stride + dst + k] = o.init_data[si]
            }
          }
        }
      }
      escape_bytes(Bytes::from_array(b), 0, total)
    }
    let name = "@" + quote_name(o.llname + sfx)
    self.out.write_string(
      "\{name} = internal global [\{total} x i8] \{init}, align 64\n",
    )
  }
}

///|
let keep_irgens : Array[IRGen] = []

///|
let keep_globals : Array[Array[Obj]] = []
