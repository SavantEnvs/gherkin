/* Full gherkin_cli pipeline: UTF-8 read, parse, AST, compile to pickles, print events. Default dialect "en". */
#include "fuzz_common.h"

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size == 0) return -1;
    fuzz_run(data, size, L"en", 1);
    return 0;
}
