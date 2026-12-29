/* Parser only (no compiler): error recovery, ErrorList and line handling; errors are drained and printed. */
#include "fuzz_common.h"

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size == 0) return -1;
    fuzz_run(data, size, L"en", 0);
    return 0;
}
