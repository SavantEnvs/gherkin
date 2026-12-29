/* Shared by the gherkin harnesses: feed bytes through the library exactly as c/src/gherkin_cli.c does. */
#ifndef FUZZ_COMMON_H_
#define FUZZ_COMMON_H_
#include <locale.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <wchar.h>

#include "ast_builder.h"
#include "compiler.h"
#include "error_event.h"
#include "file_reader.h"
#include "gherkin_document_event.h"
#include "id_generator.h"
#include "incrementing_id_generator.h"
#include "parser.h"
#include "pickle_event.h"
#include "source_event.h"
#include "string_token_scanner.h"
#include "token_matcher.h"

static FILE* fuzz_out;

int LLVMFuzzerInitialize(int* argc, char*** argv) {
    (void)argc;
    (void)argv;
    /* the CLI does the same; a missing locale only changes how wide output is encoded */
    if (!setlocale(LC_ALL, "en_US.UTF-8")) setlocale(LC_ALL, "C.UTF-8");
    fuzz_out = fopen("/dev/null", "w");
    return fuzz_out ? 0 : -1;
}

/* FileReader only takes a path, so stage the input in a temp file and read it with the library's own UTF-8 reader. */
static const wchar_t* fuzz_read_source(const uint8_t* data, size_t size) {
    const char* tmpdir = getenv("TMPDIR");
    char path[4096];
    snprintf(path, sizeof path, "%s/gherkin-fuzz-XXXXXX", tmpdir && *tmpdir ? tmpdir : "/tmp");
    int fd = mkstemp(path);
    if (fd < 0) return NULL;
    size_t off = 0;
    while (off < size) {
        ssize_t n = write(fd, data + off, size - off);
        if (n <= 0) break;
        off += (size_t)n;
    }
    close(fd);
    FileReader* reader = FileReader_new(path);
    const wchar_t* source = FileReader_read(reader);
    FileReader_delete(reader);
    unlink(path);
    return source;
}

static void fuzz_print_errors(Parser* parser, const char* uri) {
    while (Parser_has_more_errors(parser)) {
        Error* error = Parser_next_error(parser);
        ErrorEvent* error_event = ErrorEvent_new(uri, error->location);
        ErrorEvent_transfer_error_text(error_event, error);
        Event_print((Event*)error_event, fuzz_out);
        Event_delete((Event*)error_event);
        Error_delete(error);
    }
}

/* parse (+ optionally compile and print) one source with the given default dialect */
static void fuzz_run(const uint8_t* data, size_t size, const wchar_t* language, int compile) {
    const wchar_t* source = fuzz_read_source(data, size);
    if (!source) return;
    const char* uri = "fuzz.feature";
    SourceEvent* source_event = SourceEvent_new(uri, source);
    TokenMatcher* token_matcher = TokenMatcher_new(language);
    IdGenerator* id_generator = IncrementingIdGenerator_new();
    Builder* builder = AstBuilder_new(id_generator);
    Parser* parser = Parser_new(builder);
    Compiler* compiler = Compiler_new(id_generator);
    Event_print((const Event*)source_event, fuzz_out);
    TokenScanner* token_scanner = StringTokenScanner_new(source_event->source);
    int result = Parser_parse(parser, token_matcher, token_scanner);
    if (result == 0) {
        const GherkinDocumentEvent* doc_event = GherkinDocumentEvent_new(AstBuilder_get_result(builder, uri));
        Event_print((const Event*)doc_event, fuzz_out);
        if (compile) {
            result = Compiler_compile(compiler, doc_event->gherkin_document, source_event->source);
            if (result == 0) {
                while (Compiler_has_more_pickles(compiler)) {
                    const Event* pickle_event = (const Event*)PickleEvent_new(Compiler_next_pickle(compiler));
                    Event_print(pickle_event, fuzz_out);
                    Event_delete(pickle_event);
                }
            }
        }
        Event_delete((const Event*)doc_event);
    } else {
        fuzz_print_errors(parser, uri);
    }
    TokenScanner_delete(token_scanner);
    Event_delete((const Event*)source_event);
    Compiler_delete(compiler);
    Parser_delete(parser);
    AstBuilder_delete(builder);
    id_generator->id_generator_delete(id_generator);
    TokenMatcher_delete(token_matcher);
}
#endif
