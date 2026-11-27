// A small TFLite interpreter in pure MoonBit: FlatBuffer reader plus the ops
// used by the MLGO inlining policy (inlining-Oz-v1.2): BUCKETIZE, CAST, MUL,
// SQRT, RESHAPE, CONCATENATION, FULLY_CONNECTED, MINIMUM, MAXIMUM, ARG_MAX.

///|
#derive(Debug)
pub suberror TFLiteError {
  TFLiteError(String)
}

///|
struct FB {
  b : Bytes
}

///|
fn FB::u8(self : FB, p : Int32) -> Int32 {
  self.b[p].to_int()
}

///|
fn FB::u16(self : FB, p : Int32) -> Int32 {
  self.u8(p) | (self.u8(p + 1) << 8)
}

///|
fn FB::i32(self : FB, p : Int32) -> Int32 {
  self.u8(p) |
  (self.u8(p + 1) << 8) |
  (self.u8(p + 2) << 16) |
  (self.u8(p + 3) << 24)
}

///|
fn FB::i64(self : FB, p : Int32) -> Int64 {
  let lo = self.i32(p).to_int64() & 0xFFFF_FFFFL
  let hi = self.i32(p + 4).to_int64()
  lo | (hi << 32)
}

///|
fn FB::f32(self : FB, p : Int32) -> Double {
  Float::reinterpret_from_int(self.i32(p)).to_double()
}

///|
/// Position of field `f` of the table at `t`, or -1.
fn FB::field(self : FB, t : Int32, f : Int32) -> Int32 {
  let vt = t - self.i32(t)
  let vsize = self.u16(vt)
  let off = 4 + 2 * f
  if off >= vsize {
    return -1
  }
  let o = self.u16(vt + off)
  if o == 0 {
    -1
  } else {
    t + o
  }
}

///|
fn FB::deref(self : FB, p : Int32) -> Int32 {
  p + self.i32(p)
}

///|
fn FB::table(self : FB, t : Int32, f : Int32) -> Int32 {
  let p = self.field(t, f)
  if p < 0 {
    -1
  } else {
    self.deref(p)
  }
}

///|
/// (start of elements, length) of a vector field, or (-1, 0).
fn FB::vector(self : FB, t : Int32, f : Int32) -> (Int32, Int32) {
  let p = self.field(t, f)
  if p < 0 {
    return (-1, 0)
  }
  let v = self.deref(p)
  (v + 4, self.i32(v))
}

///|
fn FB::string(self : FB, t : Int32, f : Int32) -> String {
  let (s, n) = self.vector(t, f)
  let sb = StringBuilder()
  for i in 0..<n {
    sb.write_char(Int32::unsafe_to_char(self.u8(s + i)))
  }
  sb.to_string()
}

///|
fn FB::int_field(self : FB, t : Int32, f : Int32, default : Int32) -> Int32 {
  let p = self.field(t, f)
  if p < 0 {
    default
  } else {
    self.i32(p)
  }
}

///|
fn FB::byte_field(self : FB, t : Int32, f : Int32, default : Int32) -> Int32 {
  let p = self.field(t, f)
  if p < 0 {
    default
  } else {
    self.u8(p)
  }
}

///|
fn FB::int_vector(self : FB, t : Int32, f : Int32) -> Array[Int32] {
  let (s, n) = self.vector(t, f)
  let out = []
  for i in 0..<n {
    out.push(self.i32(s + 4 * i))
  }
  out
}

///|
pub struct Tensor {
  name : String
  mut shape : Array[Int32]
  ttype : Int32 // 0 f32, 2 i32, 4 i64, 6 bool, 9 i8
  mut data : Array[Double]
  is_const : Bool
}

///|
struct Op {
  code : Int32
  inputs : Array[Int32]
  outputs : Array[Int32]
  opts : Int32 // table position of builtin options, or -1
}

///|
pub struct Model {
  fb : FB
  tensors : Array[Tensor]
  ops : Array[Op]
  inputs : Array[Int32]
  outputs : Array[Int32]
}

///|
fn numel(shape : Array[Int32]) -> Int32 {
  let mut n = 1
  for d in shape {
    n *= d.max(0)
  }
  n
}

///|
pub fn Model::load(bytes : Bytes) -> Model raise TFLiteError {
  let fb = { b: bytes, }
  let root = fb.deref(0)
  let (oc_s, oc_n) = fb.vector(root, 1)
  let codes = []
  for i in 0..<oc_n {
    let t = fb.deref(oc_s + 4 * i)
    let dep = fb.byte_field(t, 0, 0)
    let bc = fb.int_field(t, 3, 0)
    codes.push(if bc > dep { bc } else { dep })
  }
  let (sg_s, sg_n) = fb.vector(root, 2)
  if sg_n < 1 {
    raise TFLiteError("no subgraph")
  }
  let sg = fb.deref(sg_s)
  let (buf_s, _) = fb.vector(root, 4)
  let (t_s, t_n) = fb.vector(sg, 0)
  let tensors = []
  for i in 0..<t_n {
    let t = fb.deref(t_s + 4 * i)
    let shape = fb.int_vector(t, 0)
    let ttype = fb.byte_field(t, 1, 0)
    let bidx = fb.int_field(t, 2, 0)
    let name = fb.string(t, 3)
    let data = []
    let mut is_const = false
    if bidx > 0 {
      let bt = fb.deref(buf_s + 4 * bidx)
      let (d_s, d_n) = fb.vector(bt, 0)
      if d_n > 0 {
        is_const = true
        match ttype {
          0 =>
            for k in 0..<(d_n / 4) {
              data.push(fb.f32(d_s + 4 * k))
            }
          2 =>
            for k in 0..<(d_n / 4) {
              data.push(fb.i32(d_s + 4 * k).to_double())
            }
          4 =>
            for k in 0..<(d_n / 8) {
              data.push(fb.i64(d_s + 8 * k).to_double())
            }
          6 | 3 =>
            for k in 0..<d_n {
              data.push(fb.u8(d_s + k).to_double())
            }
          9 =>
            for k in 0..<d_n {
              let v = fb.u8(d_s + k)
              data.push((if v >= 128 { v - 256 } else { v }).to_double())
            }
          _ =>
            raise TFLiteError(
              "tensor \{name}: unsupported constant type \{ttype}",
            )
        }
      }
    }
    tensors.push({ name, shape, ttype, data, is_const, })
  }
  let (o_s, o_n) = fb.vector(sg, 3)
  let ops = []
  for i in 0..<o_n {
    let t = fb.deref(o_s + 4 * i)
    let ci = fb.int_field(t, 0, 0)
    ops.push({
      code: codes[ci],
      inputs: fb.int_vector(t, 1),
      outputs: fb.int_vector(t, 2),
      opts: fb.table(t, 4),
    })
  }
  {
    fb,
    tensors,
    ops,
    inputs: fb.int_vector(sg, 1),
    outputs: fb.int_vector(sg, 2),
  }
}

///|
fn broadcast(
  a : Tensor,
  b : Tensor,
  f : (Double, Double) -> Double,
) -> (Array[Int32], Array[Double]) {
  let ra = a.shape.length()
  let rb = b.shape.length()
  let r = ra.max(rb)
  let shape = []
  for i in 0..<r {
    let da = if i - (r - ra) >= 0 { a.shape[i - (r - ra)] } else { 1 }
    let db = if i - (r - rb) >= 0 { b.shape[i - (r - rb)] } else { 1 }
    shape.push(da.max(db))
  }
  let n = numel(shape)
  let out = Array::make(n, 0.0)
  let idx = Array::make(r, 0)
  for k in 0..<n {
    // decompose k
    let mut rem = k
    for i in 0..<r {
      let j = r - 1 - i
      idx[j] = rem % shape[j]
      rem = rem / shape[j]
    }
    let mut ia = 0
    for i in 0..<ra {
      let d = a.shape[i]
      let x = if d == 1 { 0 } else { idx[i + (r - ra)] }
      ia = ia * d + x
    }
    let mut ib = 0
    for i in 0..<rb {
      let d = b.shape[i]
      let x = if d == 1 { 0 } else { idx[i + (r - rb)] }
      ib = ib * d + x
    }
    let av = if a.data.length() == 1 { a.data[0] } else { a.data[ia] }
    let bv = if b.data.length() == 1 { b.data[0] } else { b.data[ib] }
    out[k] = f(av, bv)
  }
  (shape, out)
}

///|
fn activation(v : Double, act : Int32) -> Double {
  match act {
    1 => if v < 0.0 { 0.0 } else { v }
    2 => v.max(-1.0).min(1.0)
    3 => v.max(0.0).min(6.0)
    _ => v
  }
}

///|
fn trunc_type(v : Double, ttype : Int32) -> Double {
  match ttype {
    0 => Float::from_double(v).to_double()
    2 | 4 | 9 | 3 => v.to_int64().to_double()
    6 => if v != 0.0 { 1.0 } else { 0.0 }
    _ => v
  }
}

///|
/// Run the graph. `feed` maps input tensor index -> scalar value.
pub fn Model::invoke(
  self : Model,
  feed : Map[Int32, Double],
) -> Unit raise TFLiteError {
  for i in self.inputs {
    let t = self.tensors[i]
    let n = numel(t.shape).max(1)
    t.data = Array::make(n, trunc_type(feed.get(i).unwrap_or(0.0), t.ttype))
  }
  let fb = self.fb
  for op in self.ops {
    let ins = op.inputs.map(i => {
      if i >= 0 {
        Some(self.tensors[i])
      } else {
        None
      }
    })
    let out = self.tensors[op.outputs[0]]
    let x = ins[0].unwrap()
    match op.code {
      147 => {
        // BUCKETIZE: boundaries in options field 0
        let (bs, bn) = fb.vector(op.opts, 0)
        let bounds = []
        for k in 0..<bn {
          bounds.push(fb.f32(bs + 4 * k))
        }
        out.shape = x.shape.copy()
        out.data = x.data.map(v => {
          let mut c = 0
          for bnd in bounds {
            if bnd <= v {
              c += 1
            }
          }
          c.to_double()
        })
      }
      53 => {
        out.shape = x.shape.copy()
        out.data = x.data.map(v => trunc_type(v, out.ttype))
      }
      18 | 55 | 57 => {
        let y = ins[1].unwrap()
        let f = match op.code {
          18 => (a : Double, b : Double) => a * b
          55 => (a : Double, b : Double) => a.max(b)
          _ => (a : Double, b : Double) => a.min(b)
        }
        let (sh, d) = broadcast(x, y, f)
        let act = if op.code == 18 && op.opts >= 0 {
          fb.byte_field(op.opts, 0, 0)
        } else {
          0
        }
        out.shape = sh
        out.data = d.map(v => trunc_type(activation(v, act), out.ttype))
      }
      75 => {
        out.shape = x.shape.copy()
        out.data = x.data.map(v => trunc_type(v.sqrt(), out.ttype))
      }
      22 => {
        let mut shape = if ins.length() > 1 &&
          ins[1] is Some(s) &&
          s.data.length() > 0 {
          s.data.map(v => v.to_int())
        } else if op.opts >= 0 {
          fb.int_vector(op.opts, 0)
        } else {
          out.shape.copy()
        }
        let total = x.data.length()
        let mut known = 1
        let mut neg = -1
        for i, d in shape {
          if d < 0 {
            neg = i
          } else {
            known *= d
          }
        }
        if neg >= 0 {
          shape = shape.copy()
          shape[neg] = total / known.max(1)
        }
        out.shape = shape
        out.data = x.data.copy()
      }
      2 => {
        let r = x.shape.length()
        let mut axis = if op.opts >= 0 {
          fb.int_field(op.opts, 0, 0)
        } else {
          0
        }
        if axis < 0 {
          axis += r
        }
        let parts = ins.map(t => t.unwrap())
        let mut outer = 1
        for i in 0..<axis {
          outer *= x.shape[i]
        }
        let sh = x.shape.copy()
        let mut cat = 0
        for p in parts {
          cat += p.shape[axis]
        }
        sh[axis] = cat
        let data = []
        for o in 0..<outer {
          for p in parts {
            let mut inner = 1
            for i in axis..<p.shape.length() {
              inner *= p.shape[i]
            }
            for k in 0..<inner {
              data.push(p.data[o * inner + k])
            }
          }
        }
        out.shape = sh
        out.data = data
      }
      9 => {
        let w = ins[1].unwrap()
        let nout = w.shape[0]
        let nin = w.shape[1]
        let batch = x.data.length() / nin
        let act = if op.opts >= 0 { fb.byte_field(op.opts, 0, 0) } else { 0 }
        let data = Array::make(batch * nout, 0.0)
        for bi in 0..<batch {
          for o in 0..<nout {
            let mut s = match ins.get(2) {
              Some(Some(bias)) => bias.data[o]
              _ => 0.0
            }
            for k in 0..<nin {
              s += x.data[bi * nin + k] * w.data[o * nin + k]
            }
            data[bi * nout + o] = Float::from_double(activation(s, act)).to_double()
          }
        }
        out.shape = [batch, nout]
        out.data = data
      }
      56 => {
        let ax = ins[1].unwrap().data[0].to_int()
        let r = x.shape.length()
        let axis = if ax < 0 { ax + r } else { ax }
        let mut outer = 1
        for i in 0..<axis {
          outer *= x.shape[i]
        }
        let n = x.shape[axis]
        let mut inner = 1
        for i in (axis + 1)..<r {
          inner *= x.shape[i]
        }
        let data = []
        for o in 0..<outer {
          for k in 0..<inner {
            let mut best = 0
            for j in 1..<n {
              if x.data[(o * n + j) * inner + k] >
                x.data[(o * n + best) * inner + k] {
                best = j
              }
            }
            data.push(best.to_double())
          }
        }
        let sh = []
        for i in 0..<r {
          if i != axis {
            sh.push(x.shape[i])
          }
        }
        out.shape = sh
        out.data = data
      }
      _ => raise TFLiteError("unsupported TFLite builtin op \{op.code}")
    }
  }
}

///|
pub fn Model::input_index(self : Model, name : String) -> Int32? {
  for i in self.inputs {
    let n = self.tensors[i].name
    if n == name || n == "action_" + name + ":0" || n == name + ":0" {
      return Some(i)
    }
  }
  None
}

///|
pub fn Model::output_value(self : Model) -> Double {
  let t = self.tensors[self.outputs[0]]
  if t.data.length() == 0 {
    0.0
  } else {
    t.data[0]
  }
}
