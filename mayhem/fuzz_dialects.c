/* Same pipeline, but the first input byte picks the matcher's default dialect (localized keywords);
   a "# language: xx" header in the rest of the input still switches dialect mid-parse. */
#include "fuzz_common.h"

static const wchar_t* const kLanguages[] = {L"en", L"fr", L"de", L"ru", L"ja", L"zh-CN", L"ar", L"he",
                                            L"ko", L"pt", L"es", L"en-pirate", L"tlh", L"sr-Latn", L"ro", L"el"};

int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 2) return -1;
    const wchar_t* language = kLanguages[data[0] % (sizeof kLanguages / sizeof kLanguages[0])];
    fuzz_run(data + 1, size - 1, language, 1);
    return 0;
}
