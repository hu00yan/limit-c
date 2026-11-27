/* Thin z3 C-API glue: prove two bit-vector expressions equal.
   Expressions are s-expressions: (op a b) | vK | #N   with
   op in add sub mul and or xor shl lshr ashr. */
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <z3.h>
#include <dlfcn.h>
/* z3 is loaded at runtime (dlopen) so packages using it need no link flags;
   the binary still talks to z3 through its C API (no subprocess). */

#include "moonbit.h"

static __typeof__(&Z3_del_config) p_Z3_del_config;
static __typeof__(&Z3_mk_bv_sort) p_Z3_mk_bv_sort;
static __typeof__(&Z3_mk_bvadd) p_Z3_mk_bvadd;
static __typeof__(&Z3_mk_bvand) p_Z3_mk_bvand;
static __typeof__(&Z3_mk_bvashr) p_Z3_mk_bvashr;
static __typeof__(&Z3_mk_bvlshr) p_Z3_mk_bvlshr;
static __typeof__(&Z3_mk_bvmul) p_Z3_mk_bvmul;
static __typeof__(&Z3_mk_bvor) p_Z3_mk_bvor;
static __typeof__(&Z3_mk_bvshl) p_Z3_mk_bvshl;
static __typeof__(&Z3_mk_bvsub) p_Z3_mk_bvsub;
static __typeof__(&Z3_mk_bvxor) p_Z3_mk_bvxor;
static __typeof__(&Z3_mk_config) p_Z3_mk_config;
static __typeof__(&Z3_mk_const) p_Z3_mk_const;
static __typeof__(&Z3_mk_context) p_Z3_mk_context;
static __typeof__(&Z3_mk_eq) p_Z3_mk_eq;
static __typeof__(&Z3_mk_int64) p_Z3_mk_int64;
static __typeof__(&Z3_mk_not) p_Z3_mk_not;
static __typeof__(&Z3_mk_params) p_Z3_mk_params;
static __typeof__(&Z3_mk_solver) p_Z3_mk_solver;
static __typeof__(&Z3_mk_string_symbol) p_Z3_mk_string_symbol;
static __typeof__(&Z3_params_dec_ref) p_Z3_params_dec_ref;
static __typeof__(&Z3_params_inc_ref) p_Z3_params_inc_ref;
static __typeof__(&Z3_params_set_uint) p_Z3_params_set_uint;
static __typeof__(&Z3_solver_assert) p_Z3_solver_assert;
static __typeof__(&Z3_solver_check) p_Z3_solver_check;
static __typeof__(&Z3_solver_dec_ref) p_Z3_solver_dec_ref;
static __typeof__(&Z3_solver_inc_ref) p_Z3_solver_inc_ref;
static __typeof__(&Z3_solver_set_params) p_Z3_solver_set_params;
static int z3_loaded = 0;
static int load_z3(void) {
  if (z3_loaded) return z3_loaded > 0;
  void *h = dlopen("libz3.so.4", RTLD_NOW | RTLD_LOCAL);
  if (!h) h = dlopen("libz3.so", RTLD_NOW | RTLD_LOCAL);
  if (!h) { z3_loaded = -1; return 0; }
  p_Z3_del_config = (__typeof__(&Z3_del_config))dlsym(h, "Z3_del_config"); if (!p_Z3_del_config) { z3_loaded = -1; return 0; }
  p_Z3_mk_bv_sort = (__typeof__(&Z3_mk_bv_sort))dlsym(h, "Z3_mk_bv_sort"); if (!p_Z3_mk_bv_sort) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvadd = (__typeof__(&Z3_mk_bvadd))dlsym(h, "Z3_mk_bvadd"); if (!p_Z3_mk_bvadd) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvand = (__typeof__(&Z3_mk_bvand))dlsym(h, "Z3_mk_bvand"); if (!p_Z3_mk_bvand) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvashr = (__typeof__(&Z3_mk_bvashr))dlsym(h, "Z3_mk_bvashr"); if (!p_Z3_mk_bvashr) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvlshr = (__typeof__(&Z3_mk_bvlshr))dlsym(h, "Z3_mk_bvlshr"); if (!p_Z3_mk_bvlshr) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvmul = (__typeof__(&Z3_mk_bvmul))dlsym(h, "Z3_mk_bvmul"); if (!p_Z3_mk_bvmul) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvor = (__typeof__(&Z3_mk_bvor))dlsym(h, "Z3_mk_bvor"); if (!p_Z3_mk_bvor) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvshl = (__typeof__(&Z3_mk_bvshl))dlsym(h, "Z3_mk_bvshl"); if (!p_Z3_mk_bvshl) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvsub = (__typeof__(&Z3_mk_bvsub))dlsym(h, "Z3_mk_bvsub"); if (!p_Z3_mk_bvsub) { z3_loaded = -1; return 0; }
  p_Z3_mk_bvxor = (__typeof__(&Z3_mk_bvxor))dlsym(h, "Z3_mk_bvxor"); if (!p_Z3_mk_bvxor) { z3_loaded = -1; return 0; }
  p_Z3_mk_config = (__typeof__(&Z3_mk_config))dlsym(h, "Z3_mk_config"); if (!p_Z3_mk_config) { z3_loaded = -1; return 0; }
  p_Z3_mk_const = (__typeof__(&Z3_mk_const))dlsym(h, "Z3_mk_const"); if (!p_Z3_mk_const) { z3_loaded = -1; return 0; }
  p_Z3_mk_context = (__typeof__(&Z3_mk_context))dlsym(h, "Z3_mk_context"); if (!p_Z3_mk_context) { z3_loaded = -1; return 0; }
  p_Z3_mk_eq = (__typeof__(&Z3_mk_eq))dlsym(h, "Z3_mk_eq"); if (!p_Z3_mk_eq) { z3_loaded = -1; return 0; }
  p_Z3_mk_int64 = (__typeof__(&Z3_mk_int64))dlsym(h, "Z3_mk_int64"); if (!p_Z3_mk_int64) { z3_loaded = -1; return 0; }
  p_Z3_mk_not = (__typeof__(&Z3_mk_not))dlsym(h, "Z3_mk_not"); if (!p_Z3_mk_not) { z3_loaded = -1; return 0; }
  p_Z3_mk_params = (__typeof__(&Z3_mk_params))dlsym(h, "Z3_mk_params"); if (!p_Z3_mk_params) { z3_loaded = -1; return 0; }
  p_Z3_mk_solver = (__typeof__(&Z3_mk_solver))dlsym(h, "Z3_mk_solver"); if (!p_Z3_mk_solver) { z3_loaded = -1; return 0; }
  p_Z3_mk_string_symbol = (__typeof__(&Z3_mk_string_symbol))dlsym(h, "Z3_mk_string_symbol"); if (!p_Z3_mk_string_symbol) { z3_loaded = -1; return 0; }
  p_Z3_params_dec_ref = (__typeof__(&Z3_params_dec_ref))dlsym(h, "Z3_params_dec_ref"); if (!p_Z3_params_dec_ref) { z3_loaded = -1; return 0; }
  p_Z3_params_inc_ref = (__typeof__(&Z3_params_inc_ref))dlsym(h, "Z3_params_inc_ref"); if (!p_Z3_params_inc_ref) { z3_loaded = -1; return 0; }
  p_Z3_params_set_uint = (__typeof__(&Z3_params_set_uint))dlsym(h, "Z3_params_set_uint"); if (!p_Z3_params_set_uint) { z3_loaded = -1; return 0; }
  p_Z3_solver_assert = (__typeof__(&Z3_solver_assert))dlsym(h, "Z3_solver_assert"); if (!p_Z3_solver_assert) { z3_loaded = -1; return 0; }
  p_Z3_solver_check = (__typeof__(&Z3_solver_check))dlsym(h, "Z3_solver_check"); if (!p_Z3_solver_check) { z3_loaded = -1; return 0; }
  p_Z3_solver_dec_ref = (__typeof__(&Z3_solver_dec_ref))dlsym(h, "Z3_solver_dec_ref"); if (!p_Z3_solver_dec_ref) { z3_loaded = -1; return 0; }
  p_Z3_solver_inc_ref = (__typeof__(&Z3_solver_inc_ref))dlsym(h, "Z3_solver_inc_ref"); if (!p_Z3_solver_inc_ref) { z3_loaded = -1; return 0; }
  p_Z3_solver_set_params = (__typeof__(&Z3_solver_set_params))dlsym(h, "Z3_solver_set_params"); if (!p_Z3_solver_set_params) { z3_loaded = -1; return 0; }
  z3_loaded = 1; return 1;
}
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
    if (!strcmp(op, "add")) return p_Z3_mk_bvadd(ctx, a, b);
    if (!strcmp(op, "sub")) return p_Z3_mk_bvsub(ctx, a, b);
    if (!strcmp(op, "mul")) return p_Z3_mk_bvmul(ctx, a, b);
    if (!strcmp(op, "and")) return p_Z3_mk_bvand(ctx, a, b);
    if (!strcmp(op, "or")) return p_Z3_mk_bvor(ctx, a, b);
    if (!strcmp(op, "xor")) return p_Z3_mk_bvxor(ctx, a, b);
    if (!strcmp(op, "shl")) return p_Z3_mk_bvshl(ctx, a, b);
    if (!strcmp(op, "lshr")) return p_Z3_mk_bvlshr(ctx, a, b);
    if (!strcmp(op, "ashr")) return p_Z3_mk_bvashr(ctx, a, b);
    return NULL;
  }
  if (**p == 'v') {
    (*p)++;
    int k = (int)strtol(*p, (char **)p, 10);
    char name[32]; snprintf(name, sizeof name, "v%d", k);
    return p_Z3_mk_const(ctx, p_Z3_mk_string_symbol(ctx, name), s);
  }
  if (**p == '#') {
    (*p)++;
    long long v = strtoll(*p, (char **)p, 10);
    return p_Z3_mk_int64(ctx, v, s);
  }
  return NULL;
}

/* 1 = proved equivalent, 0 = counterexample, -1 = unknown/error */
MOONBIT_FFI_EXPORT int lc_z3_equiv(moonbit_bytes_t ea, moonbit_bytes_t eb, int width, int timeout_ms) {
  if (!load_z3()) return -1;
  if (!ctx) {
    Z3_config cfg = p_Z3_mk_config();
    ctx = p_Z3_mk_context(cfg);
    p_Z3_del_config(cfg);
  }
  Z3_sort s = p_Z3_mk_bv_sort(ctx, (unsigned)width);
  const char *pa = (const char *)ea, *pb = (const char *)eb;
  Z3_ast a = parse(&pa, s, width), b = parse(&pb, s, width);
  if (!a || !b) return -1;
  Z3_solver sol = p_Z3_mk_solver(ctx);
  p_Z3_solver_inc_ref(ctx, sol);
  Z3_params prm = p_Z3_mk_params(ctx);
  p_Z3_params_inc_ref(ctx, prm);
  p_Z3_params_set_uint(ctx, prm, p_Z3_mk_string_symbol(ctx, "timeout"), (unsigned)timeout_ms);
  p_Z3_solver_set_params(ctx, sol, prm);
  p_Z3_solver_assert(ctx, sol, p_Z3_mk_not(ctx, p_Z3_mk_eq(ctx, a, b)));
  Z3_lbool r = p_Z3_solver_check(ctx, sol);
  p_Z3_params_dec_ref(ctx, prm);
  p_Z3_solver_dec_ref(ctx, sol);
  return r == Z3_L_FALSE ? 1 : (r == Z3_L_TRUE ? 0 : -1);
}
