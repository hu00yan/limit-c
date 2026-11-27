// Verified checker for the packed layouts produced by the field-split pass:
// if it returns true, the layout is `legal` (see spec.mbtp), proved for all
// inputs by `moon prove` (Why3 + z3). The pass computes a layout with its own
// heuristics and only uses it when this checker accepts it.

///|
pub fn layout_ok(
  offs : FixedArray[Int32],
  sizes : FixedArray[Int32],
  aligns : FixedArray[Int32],
  stride : Int32,
) -> Bool where {
  proof_ensure: result => result → legal(offs, sizes, aligns, stride),
} {
  if offs.length() != sizes.length() ||
    sizes.length() != aligns.length() ||
    stride <= 0 ||
    stride > 1073741823 {
    false
  } else {
    let n = offs.length()
    for i = 0; i < n; {
      if offs[i] < 0 ||
        sizes[i] <= 0 ||
        aligns[i] <= 0 ||
        offs[i] > stride ||
        sizes[i] > stride {
        break false
      }
      // Int32 wraps at run time, the proof's integers do not: show that the
      // sums below stay in range, so the unbounded model is faithful.
      proof_assert offs[i] + sizes[i] <= 2147483647
      if offs[i] % aligns[i] != 0 || offs[i] + sizes[i] > stride {
        break false
      }
      let ok = for j = 0; j < i; {
        proof_assert offs[j] + sizes[j] <= 2147483647
        if offs[i] + sizes[i] <= offs[j] || offs[j] + sizes[j] <= offs[i] {
          continue j + 1
        } else {
          break false
        }
      } nobreak {
        true
      } where {
        proof_invariant: 0 <= j,
        proof_invariant: j <= i,
        proof_invariant: stride <= 1073741823,
        proof_invariant: fields_ok(offs, sizes, aligns, stride, i),
        proof_invariant: ∀ b : Int32,
          0 <= b && b < j →
          offs[i] + sizes[i] <= offs[b] || offs[b] + sizes[b] <= offs[i],
        proof_yield: r => {
          r →
          (∀ b : Int32,
            0 <= b && b < i →
            offs[i] + sizes[i] <= offs[b] || offs[b] + sizes[b] <= offs[i])
        },
      }
      if !ok {
        break false
      }
      continue i + 1
    } nobreak {
      true
    } where {
      proof_invariant: 0 <= i,
      proof_invariant: i <= n,
      proof_invariant: n == offs.length(),
      proof_invariant: 0 < stride,
      proof_invariant: stride <= 1073741823,
      proof_invariant: fields_ok(offs, sizes, aligns, stride, i),
      proof_invariant: disjoint_upto(offs, sizes, i),
      proof_yield: r => r → legal(offs, sizes, aligns, stride),
    }
  }
}
