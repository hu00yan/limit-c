# Nim -> C -> limitc. Integer loops, strings, seq/Table (ORC memory management).
import std/[algorithm, sequtils, strutils, tables]
proc collatzLen(n: int): int =
  var n = n
  result = 1
  while n != 1:
    n = (if n mod 2 == 0: n div 2 else: 3 * n + 1)
    inc result
var best, arg = 0
for i in 1 ..< 300000:
  let l = collatzLen(i)
  if l > best: (best, arg) = (l, i)
var keep: seq[string]
var total = 0
for i in 0 ..< 2_000_000:
  let s = "item-" & $i
  total += s.len
  if i mod 250_000 == 0: keep.add s
var t = initCountTable[string]()
for w in "nim generates c and limitc compiles c".split(' '): t.inc(w)
var ws = toSeq(t.keys)
ws.sort()
echo arg, " ", best, " ", total, " ", keep.join(","), " ", ws.join(","), " c=", t["c"]
