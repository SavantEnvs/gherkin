#!/usr/bin/env bash
#
# mayhem/build.sh — build the gherkin C library with sanitizers + the three libFuzzer harnesses,
# and (separately, with the project's normal flags) the CLI + token generator that mayhem/test.sh runs.
# Runs in the commit image as `mayhem` in /mayhem. Needs no network, safe to re-run.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
# Upstream's item_queue.c calls Token_delete & co. through a `void (*)(Item*)` pointer (a benign, deliberate
# type-erased callback). UBSan's `function` check aborts on that for every parse that frees a token, so only
# that one check is relaxed; ASan and the rest of UBSan stay on and halting.
[ -z "$SANITIZER_FLAGS" ] || SANITIZER_FLAGS="$SANITIZER_FLAGS -fno-sanitize=function"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# 1) Test-suite build: upstream's own Makefile, normal flags (not the fuzz sanitizers), into c/bin.
#    Generated sources (parser.c, dialect.c, rule_type.h) are committed upstream, so nothing is generated.
(
  unset CFLAGS LDFLAGS
  make -C c/src -j"$MAYHEM_JOBS" CC="$CC" CFLAGS="-Wall -Werror -g -fPIC $COVERAGE_FLAGS" LDFLAGS="$COVERAGE_FLAGS" \
    ../bin/gherkin ../bin/gherkin_generate_tokens
)

# 2) Fuzz build: the whole library (everything but the two CLI mains) with the sanitizers, out of tree.
OUT="$SRC/c/build/fuzz"
mkdir -p "$OUT/obj"
objs=()
for f in "$SRC"/c/src/*.c; do
  b=$(basename "$f" .c)
  case "$b" in gherkin_cli|gherkin_generate_tokens|token_formatter_builder) continue ;; esac
  o="$OUT/obj/$b.o"
  objs+=("$o")
  if [ ! -f "$o" ] || [ "$f" -nt "$o" ]; then
    $CC $SANITIZER_FLAGS $DEBUG_FLAGS -c -I"$SRC/c/include" -I"$SRC/c/src" "$f" -o "$o" &
    while [ "$(jobs -r | wc -l)" -ge "$MAYHEM_JOBS" ]; do wait -n; done
  fi
done
wait
rm -f "$OUT/libgherkin-fuzz.a"
ar cr "$OUT/libgherkin-fuzz.a" "${objs[@]}"

# LeakSanitizer off at build time (docs/rules/c.md)
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$OUT/lsan_off.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/standalone_main.o"

# 3) Harnesses: libFuzzer binary + run-once standalone reproducer each.
for t in fuzz_pipeline fuzz_dialects fuzz_parse_errors; do
  $CC $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE -I"$SRC/c/include" -I"$SRC/mayhem" \
      "$SRC/mayhem/$t.c" "$OUT/libgherkin-fuzz.a" "$OUT/lsan_off.o" -lm -o "/mayhem/$t"
  $CC $SANITIZER_FLAGS $DEBUG_FLAGS -I"$SRC/c/include" -I"$SRC/mayhem" \
      "$SRC/mayhem/$t.c" "$OUT/standalone_main.o" "$OUT/libgherkin-fuzz.a" "$OUT/lsan_off.o" -lm -lstdc++ -o "/mayhem/$t-standalone"
done
