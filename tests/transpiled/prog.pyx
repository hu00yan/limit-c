# cython: language_level=3
# Cython -> C (embedded CPython main) -> limitc.
cdef long collatz_len(long n) nogil:
    cdef long c = 1
    while n != 1:
        n = n // 2 if n % 2 == 0 else 3 * n + 1
        c += 1
    return c

def main():
    cdef long best = 0, arg = 0, i, l
    for i in range(1, 300000):
        l = collatz_len(i)
        if l > best:
            best, arg = l, i
    total = sum(len(f"item-{i}") for i in range(200000))
    words = sorted({"cython": 1, "limitc": 2, "c": 3}.items())
    print(arg, best, total, words)

main()
