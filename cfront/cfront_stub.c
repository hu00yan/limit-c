#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "moonbit.h"
MOONBIT_FFI_EXPORT void cf_eprint(moonbit_bytes_t b, int len) { fwrite(b, 1, len, stderr); fflush(stderr); }
MOONBIT_FFI_EXPORT void cf_exit(int code) { fflush(stdout); exit(code); }
MOONBIT_FFI_EXPORT void cf_print(moonbit_bytes_t b, int len) { fwrite(b, 1, len, stdout); }
