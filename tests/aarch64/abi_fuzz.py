#!/usr/bin/env python3
"""Randomised C ABI test generator (in the spirit of GCC's struct-layout-1).

Writes three files into OUTDIR:
  types.h   random struct/union types and prototypes
  callee.c  functions that receive arguments (named and variadic), check
            every field against the expected constants, and return values;
            plus va_list consumers called from the other file
  caller.c  main(): calls every callee with constants and checks returns;
            also prints sizeof/alignof/offsetof of every type

Compile callee.c with one compiler and caller.c with another, link, run:
every mismatch prints a FAIL line; success ends with "ABI OK <n>". The
layout lines must also be identical between the two compilers.

usage: abi_fuzz.py SEED NTESTS OUTDIR
"""
import os
import random
import sys

INT_TYPES = [  # name, bits, signed
    ("char", 8, None), ("signed char", 8, True), ("unsigned char", 8, False),
    ("short", 16, True), ("unsigned short", 16, False),
    ("int", 32, True), ("unsigned int", 32, False),
    ("long", 64, True), ("unsigned long", 64, False),
    ("long long", 64, True), ("unsigned long long", 64, False),
    ("__int128", 128, True), ("unsigned __int128", 128, False),
]
FP_TYPES = ["float", "double", "long double"]
BITFIELD_TYPES = [("int", 32, True), ("unsigned int", 32, False),
                  ("unsigned char", 8, False), ("short", 16, True),
                  ("unsigned long", 64, False)]


class Ty:
    """kind: int | fp | ptr | struct | union | array"""

    def __init__(self, kind, name, **kw):
        self.kind, self.name = kind, name
        self.__dict__.update(kw)


R = random.Random()


def scalar_ty():
    r = R.random()
    if r < 0.45:
        n, b, s = R.choice(INT_TYPES)
        return Ty("int", n, bits=b, signed=s)
    if r < 0.9:
        return Ty("fp", R.choice(FP_TYPES))
    return Ty("ptr", "void *")


class Gen:
    def __init__(self):
        self.decls = []
        self.nstruct = 0

    def new_tag(self):
        self.nstruct += 1
        return "s%d" % self.nstruct

    def struct_ty(self, depth=0, shape=None):
        shape = shape or R.choice(["mixed", "mixed", "hfa", "hfa", "chars",
                                   "ints", "int128", "bitfield", "union"])
        tag = self.new_tag()
        fields = []  # (decl, Ty or None for unnamed bitfield, name, width)
        is_union = shape == "union"
        if shape == "hfa":
            base = R.choice(FP_TYPES)
            n = R.choice([1, 2, 3, 4, 4, 5])
            left = n
            i = 0
            while left > 0:
                c = R.random()
                if c < 0.25 and left >= 2 and depth < 2:
                    k = R.randint(2, left)
                    fields.append(("f%d" % i, Ty("array", base, elem=Ty("fp", base), n=k)))
                    left -= k
                elif c < 0.4 and left >= 2 and depth < 2:
                    k = R.randint(1, min(left, 2))
                    inner = self.hfa_struct(base, k, depth + 1)
                    fields.append(("f%d" % i, inner))
                    left -= k
                else:
                    fields.append(("f%d" % i, Ty("fp", base)))
                    left -= 1
                i += 1
        elif shape == "chars":
            for i in range(R.randint(1, 17)):
                n, b, s = R.choice(INT_TYPES[:3])
                fields.append(("f%d" % i, Ty("int", n, bits=b, signed=s)))
        elif shape == "ints":
            for i in range(R.randint(1, 5)):
                n, b, s = R.choice(INT_TYPES[:11])
                fields.append(("f%d" % i, Ty("int", n, bits=b, signed=s)))
        elif shape == "int128":
            fields.append(("f0", Ty("int", "__int128", bits=128, signed=True)))
            if R.random() < 0.3:
                fields.append(("f1", Ty("int", "char", bits=8, signed=None)))
        elif shape == "bitfield":
            i = 0
            for _ in range(R.randint(1, 6)):
                n, b, s = R.choice(BITFIELD_TYPES)
                if R.random() < 0.15:
                    fields.append((None, Ty("bf", n, bits=b, signed=s, width=0)))
                    continue
                if R.random() < 0.1:
                    fields.append((None, Ty("bf", n, bits=b, signed=s, width=R.randint(1, b))))
                    continue
                w = R.randint(1, b)
                fields.append(("f%d" % i, Ty("bf", n, bits=b, signed=s, width=w)))
                i += 1
            if R.random() < 0.5:
                fields.append(("f%d" % i, scalar_ty()))
            if not any(f[0] for f in fields):
                fields.append(("f%d" % i, Ty("int", "int", bits=32, signed=True)))
        else:  # mixed / union
            for i in range(R.randint(1, 6 if not is_union else 3)):
                c = R.random()
                if c < 0.15 and depth < 2:
                    fields.append(("f%d" % i, self.struct_ty(depth + 1)))
                elif c < 0.3:
                    e = scalar_ty()
                    fields.append(("f%d" % i, Ty("array", e.name, elem=e, n=R.randint(1, 4))))
                else:
                    fields.append(("f%d" % i, scalar_ty()))
        kw = "union" if is_union else "struct"
        body = []
        for name, t in fields:
            body.append("  " + self.field_decl(name, t) + ";")
        self.decls.append("%s %s {\n%s\n};" % (kw, tag, "\n".join(body)))
        return Ty("union" if is_union else "struct", "%s %s" % (kw, tag), fields=fields)

    def hfa_struct(self, base, n, depth):
        tag = self.new_tag()
        fields = [("g%d" % i, Ty("fp", base)) for i in range(n)]
        self.decls.append("struct %s {\n%s\n};" % (
            tag, "\n".join("  %s %s;" % (base, f[0]) for f in fields)))
        return Ty("struct", "struct " + tag, fields=fields)

    @staticmethod
    def field_decl(name, t):
        if t.kind == "bf":
            return "%s %s : %d" % (t.name, name or "", t.width)
        if t.kind == "array":
            return "%s %s[%d]" % (t.elem.name, name, t.n)
        return "%s %s" % (t.name, name)


def int_lit(t, v):
    if t.bits == 128:
        hi, lo = (v >> 64) & (2**64 - 1), v & (2**64 - 1)
        return "((%s)(((unsigned __int128)0x%xULL << 64) | 0x%xULL))" % (t.name, hi, lo)
    return "((%s)0x%xULL)" % (t.name, v & (2**64 - 1))


def rand_int(t):
    if t.kind == "bf":
        w = t.width
        if t.signed:
            return R.randint(-(1 << (w - 1)), (1 << (w - 1)) - 1)
        return R.randint(0, (1 << w) - 1)
    return R.getrandbits(t.bits)


def leaves(t, path):
    """(path, Ty) of every checkable leaf; unions: first member only."""
    if t.kind in ("int", "fp", "ptr", "bf"):
        return [(path, t)]
    if t.kind == "array":
        out = []
        for i in range(t.n):
            out += leaves(t.elem, "%s[%d]" % (path, i))
        return out
    out = []
    for name, f in t.fields:
        if name is None:
            continue
        out += leaves(f, "%s.%s" % (path, name))
        if t.kind == "union":
            break
    return out


def value_lit(t):
    if t.kind in ("int", "bf"):
        v = rand_int(t)
        if t.kind == "bf":
            return "(%d)" % v if t.signed else "(%dU)" % v
        return int_lit(t, v)
    if t.kind == "fp":
        v = R.randint(-4000, 4000) / 8.0
        suf = {"float": "f", "double": "", "long double": "L"}[t.name]
        return "(%r%s)" % (v, suf)
    if t.kind == "ptr":
        return "((void *)0x%xUL)" % (R.getrandbits(47) & ~7)
    raise ValueError(t.kind)


def promoted(t):
    """Type to name in va_arg for a value of type t passed variadically."""
    if t.kind == "int" and t.bits < 32:
        return Ty("int", "int", bits=32, signed=True)
    if t.kind == "fp" and t.name == "float":
        return Ty("fp", "double")
    return t


def main():
    seed, ntests, outdir = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
    R.seed(seed)
    g = Gen()
    tys = []
    for _ in range(max(8, ntests // 2)):
        tys.append(g.struct_ty())
    callee, caller, protos = [], [], []
    checks_main = []

    def arg_ty():
        return R.choice(tys) if R.random() < 0.55 else scalar_ty()

    for ti in range(ntests):
        variadic = R.random() < 0.35
        nargs = R.randint(1, 14)
        args = [arg_ty() for _ in range(nargs)]
        if variadic:
            args = [promoted(a) for a in args]
        rr = R.random()
        ret = None if rr < 0.2 else (R.choice(tys) if rr < 0.7 else scalar_ty())
        rname = "void" if ret is None else ret.name
        fname = "t%d" % ti
        # expected values of every argument leaf
        arg_vals = []
        for a in args:
            arg_vals.append([(p, lt, value_lit(lt)) for p, lt in leaves(a, "")])
        ret_vals = [(p, lt, value_lit(lt)) for p, lt in leaves(ret, "")] if ret else []
        use_vlist = variadic and R.random() < 0.5
        if variadic:
            protos.append("%s %s(int n, ...);" % (rname, fname))
            if use_vlist:
                protos.append("void v%s(va_list ap);" % fname)
        else:
            protos.append("%s %s(%s);" % (rname, fname, ", ".join(
                "%s a%d" % (a.name, i) for i, a in enumerate(args))))

        def check_lines(var, vals, ai):
            ls = []
            for p, lt, lit in vals:
                ls.append("  if (!(%s%s == %s)) fail(%d, %d, \"%s\");" % (var, p, lit, ti, ai, p or "<value>"))
            return ls

        body = []
        if variadic:
            reads = []
            for i, a in enumerate(args):
                reads.append("  { %s x = va_arg(ap, %s);" % (a.name, a.name))
                reads += ["  " + l for l in check_lines("x", arg_vals[i], i)]
                reads.append("  }")
            if use_vlist:
                # the va_list is consumed in the other translation unit
                caller.append("void v%s(va_list ap) {\n%s\n}" % (fname, "\n".join(reads)))
                body.append("  va_list ap; va_start(ap, n);")
                body.append("  if (n != %d) fail(%d, -1, \"n\");" % (nargs, ti))
                body.append("  v%s(ap);" % fname)
                body.append("  va_end(ap);")
            else:
                body.append("  va_list ap; va_start(ap, n);")
                body.append("  if (n != %d) fail(%d, -1, \"n\");" % (nargs, ti))
                body += reads
                body.append("  va_end(ap);")
        else:
            for i, a in enumerate(args):
                body += check_lines("a%d" % i, arg_vals[i], i)
        if ret is not None:
            body.append("  %s r; memset(&r, 0, sizeof r);" % ret.name)
            for p, lt, lit in ret_vals:
                body.append("  r%s = %s;" % (p, lit))
            body.append("  return r;")
        if variadic:
            sig = "%s %s(int n, ...)" % (rname, fname)
        else:
            sig = "%s %s(%s)" % (rname, fname, ", ".join("%s a%d" % (a.name, i) for i, a in enumerate(args)))
        callee.append(sig + " {\n" + "\n".join(body) + "\n}")
        # caller
        cl = ["static void call_%s(void) {" % fname]
        for i, a in enumerate(args):
            cl.append("  %s a%d; memset(&a%d, 0, sizeof a%d);" % (a.name, i, i, i))
            for p, lt, lit in arg_vals[i]:
                cl.append("  a%d%s = %s;" % (i, p, lit))
        argl = ", ".join("a%d" % i for i in range(nargs))
        callexpr = "%s(%s%s)" % (fname, ("%d, " % nargs) if variadic else "", argl)
        if ret is None:
            cl.append("  %s;" % callexpr)
        else:
            cl.append("  %s r = %s;" % (ret.name, callexpr))
            for p, lt, lit in ret_vals:
                cl.append("  if (!(r%s == %s)) fail(%d, 99, \"ret%s\");" % (p, lit, ti, p))
        cl.append("}")
        caller.append("\n".join(cl))
        checks_main.append("  call_%s();" % fname)

    head = ["#include <stdarg.h>", "#include <string.h>", "#include <stdio.h>",
            "#include <stddef.h>", "void fail(int t, int a, const char *what);"]
    os.makedirs(outdir, exist_ok=True)
    with open(os.path.join(outdir, "types.h"), "w") as f:
        f.write("\n".join(head + g.decls + protos) + "\n")
    with open(os.path.join(outdir, "callee.c"), "w") as f:
        f.write('#include "types.h"\n' + "\n\n".join(callee) + "\n")
    lay = []
    for t in tys:
        nm = t.name
        offs = " ".join("%%zu" for n, _ in t.fields if n and _.kind != "bf")
        args = ", ".join("offsetof(%s, %s)" % (nm, n) for n, ft in t.fields if n and ft.kind != "bf")
        lay.append('  printf("layout %s %%zu %%zu %s\\n", sizeof(%s), _Alignof(%s)%s);' % (
            nm.replace(" ", "_"), offs, nm, nm, (", " + args) if args else ""))
    with open(os.path.join(outdir, "caller.c"), "w") as f:
        f.write('#include "types.h"\nstatic int nfail;\n'
                'void fail(int t, int a, const char *what) { nfail++; printf("FAIL t%d arg %d %s\\n", t, a, what); }\n'
                + "\n\n".join(caller) + "\n"
                "int main(void) {\n" + "\n".join(lay) + "\n" + "\n".join(checks_main) +
                '\n  if (nfail == 0) printf("ABI OK %d\\n", ' + str(ntests) + ');\n  return nfail != 0;\n}\n')


main()
