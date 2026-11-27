/* Thin z3 C-API glue: prove two bit-vector expressions equal.
   Expressions are s-expressions: (op a b) | vK | #N   with
   op in add sub mul and or xor shl lshr ashr. */
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <z3.h>
#include "moonbit.h"

static Z3_context ctx = NULL;

static Z3_ast parse(const char **p, Z3_sort s, int width) {
  while (**p == ' ') (*p)++;
  if (**p == '(') {
    (*p)++;
    char op[8]; int i = 0;
    while (**p && **p != ' ' && i < 7) op[i++] = *(*p)++;
    op[i] = 0;
    Z3_ast a = parse(p, s, width);
    Z3_ast b = parse(p, s, width);
    while (**p == ' ') (*p)++;
    if (**p == ')') (*p)++;
    if (!a || !b) return NULL;
    if (!strcmp(op, "add")) return Z3_mk_bvadd(ctx, a, b);
    if (!strcmp(op, "sub")) return Z3_mk_bvsub(ctx, a, b);
    if (!strcmp(op, "mul")) return Z3_mk_bvmul(ctx, a, b);
    if (!strcmp(op, "and")) return Z3_mk_bvand(ctx, a, b);
    if (!strcmp(op, "or")) return Z3_mk_bvor(ctx, a, b);
    if (!strcmp(op, "xor")) return Z3_mk_bvxor(ctx, a, b);
    if (!strcmp(op, "shl")) return Z3_mk_bvshl(ctx, a, b);
    if (!strcmp(op, "lshr")) return Z3_mk_bvlshr(ctx, a, b);
    if (!strcmp(op, "ashr")) return Z3_mk_bvashr(ctx, a, b);
    return NULL;
  }
  if (**p == 'v') {
    (*p)++;
    int k = (int)strtol(*p, (char **)p, 10);
    char name[32]; snprintf(name, sizeof name, "v%d", k);
    return Z3_mk_const(ctx, Z3_mk_string_symbol(ctx, name), s);
  }
  if (**p == '#') {
    (*p)++;
    long long v = strtoll(*p, (char **)p, 10);
    return Z3_mk_int64(ctx, v, s);
  }
  return NULL;
}

/* 1 = proved equivalent, 0 = counterexample, -1 = unknown/error */
MOONBIT_FFI_EXPORT int lc_z3_equiv(moonbit_bytes_t ea, moonbit_bytes_t eb, int width, int timeout_ms) {
  if (!ctx) {
    Z3_config cfg = Z3_mk_config();
    ctx = Z3_mk_context(cfg);
    Z3_del_config(cfg);
  }
  Z3_sort s = Z3_mk_bv_sort(ctx, (unsigned)width);
  const char *pa = (const char *)ea, *pb = (const char *)eb;
  Z3_ast a = parse(&pa, s, width), b = parse(&pb, s, width);
  if (!a || !b) return -1;
  Z3_solver sol = Z3_mk_solver(ctx);
  Z3_solver_inc_ref(ctx, sol);
  Z3_params prm = Z3_mk_params(ctx);
  Z3_params_inc_ref(ctx, prm);
  Z3_params_set_uint(ctx, prm, Z3_mk_string_symbol(ctx, "timeout"), (unsigned)timeout_ms);
  Z3_solver_set_params(ctx, sol, prm);
  Z3_solver_assert(ctx, sol, Z3_mk_not(ctx, Z3_mk_eq(ctx, a, b)));
  Z3_lbool r = Z3_solver_check(ctx, sol);
  Z3_params_dec_ref(ctx, prm);
  Z3_solver_dec_ref(ctx, sol);
  return r == Z3_L_FALSE ? 1 : (r == Z3_L_TRUE ? 0 : -1);
}
