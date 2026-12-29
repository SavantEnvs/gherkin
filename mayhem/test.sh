#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Upstream's acceptance suite (c/Makefile): the CLI and token generator that build.sh produced are run over
# testdata/{good,bad}/*.feature and their output is diffed against the committed golden files.
GHERKIN="$SRC/c/bin/gherkin"
TOKENS="$SRC/c/bin/gherkin_generate_tokens"
for b in "$GHERKIN" "$TOKENS"; do
  [ -x "$b" ] || { echo "missing $b — mayhem/build.sh should have built it" >&2; emit_ctrf "gherkin-acceptance" 0 1 0; exit 1; }
done
command -v jq >/dev/null || { echo "jq is required" >&2; emit_ctrf "gherkin-acceptance" 0 1 0; exit 1; }

passed=0; failed=0
ok()   { passed=$((passed+1)); }
fail() { failed=$((failed+1)); echo "FAIL: $1" >&2; }
norm() { jq --sort-keys --compact-output "." ; }
cmp_json() { # <label> <golden> <actual-file>
  if diff <(jq . "$2") <(norm < "$3" | jq .) >/dev/null 2>&1; then ok; else fail "$1"; fi
}

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$SRC/c"   # golden files record the uri as ../testdata/...
for f in ../testdata/good/*.feature; do
  "$TOKENS" "$f" > "$tmp/out" 2>/dev/null
  if diff -q "$f.tokens" "$tmp/out" >/dev/null; then ok; else fail "tokens $f"; fi
  "$GHERKIN" --no-source --no-pickles "$f" > "$tmp/out" 2>/dev/null;  cmp_json "ast $f" "$f.ast.ndjson" "$tmp/out"
  "$GHERKIN" --no-source --no-ast "$f" > "$tmp/out" 2>/dev/null;      cmp_json "pickles $f" "$f.pickles.ndjson" "$tmp/out"
  "$GHERKIN" --no-ast --no-pickles "$f" > "$tmp/out" 2>/dev/null;     cmp_json "source $f" "$f.source.ndjson" "$tmp/out"
done
for f in ../testdata/bad/*.feature; do
  "$GHERKIN" --no-source --no-pickles "$f" > "$tmp/out" 2>/dev/null;  cmp_json "errors $f" "$f.errors.ndjson" "$tmp/out"
done

emit_ctrf "gherkin-acceptance" "$passed" "$failed" 0
