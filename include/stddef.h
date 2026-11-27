/* limitc stddef.h — supports glibc's __need_* protocol */
#if !defined(__need_size_t) && !defined(__need_ptrdiff_t) && !defined(__need_wchar_t) && \
    !defined(__need_NULL) && !defined(__need_wint_t)
#define __LC_STDDEF_ALL 1
#endif

#if defined(__LC_STDDEF_ALL) || defined(__need_size_t)
#ifndef __LC_SIZE_T
#define __LC_SIZE_T
#define _SIZE_T
#define __size_t__
#define __SIZE_T
#define _SIZE_T_DEFINED
#define __size_t
typedef __SIZE_TYPE__ size_t;
#endif
#undef __need_size_t
#endif

#if defined(__LC_STDDEF_ALL) || defined(__need_ptrdiff_t)
#ifndef __LC_PTRDIFF_T
#define __LC_PTRDIFF_T
#define _PTRDIFF_T
typedef __PTRDIFF_TYPE__ ptrdiff_t;
#endif
#undef __need_ptrdiff_t
#endif

#if defined(__LC_STDDEF_ALL) || defined(__need_wchar_t)
#ifndef __LC_WCHAR_T
#define __LC_WCHAR_T
#define _WCHAR_T
#define __WCHAR_T
#define _WCHAR_T_DEFINED
typedef __WCHAR_TYPE__ wchar_t;
#endif
#undef __need_wchar_t
#endif

#if defined(__need_wint_t)
#ifndef __LC_WINT_T
#define __LC_WINT_T
#define _WINT_T 1
typedef __WINT_TYPE__ wint_t;
#endif
#undef __need_wint_t
#endif

#if defined(__LC_STDDEF_ALL) || defined(__need_NULL)
#undef NULL
#define NULL ((void *)0)
#undef __need_NULL
#endif

#ifdef __LC_STDDEF_ALL
#undef __LC_STDDEF_ALL
#ifndef __LC_STDDEF_REST
#define __LC_STDDEF_REST
#define _STDDEF_H 1
#define _STDDEF_H_ 1
#define _ANSI_STDDEF_H 1
typedef struct { long long __ll __attribute__((__aligned__(8))); long double __ld __attribute__((__aligned__(16))); } max_align_t;
#define offsetof(type, member) __builtin_offsetof(type, member)
#endif
#endif
