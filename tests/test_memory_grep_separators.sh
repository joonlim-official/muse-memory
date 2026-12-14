#!/usr/bin/env bash
# Test: memory-grep strips rg context separators ('--') before sorting.
# They sort ahead of every path, so under the default head cap a common
# term's output began with dozens of separator lines and buried the
# matches (found 2026-12-13 nightly evaluation, query "Givens").
set -u

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export PERSONAL_MEMORY_ROOT="$TMP"
unset MEMORY_GREP_MAX_LINES PERSONAL_MEMORY_PROFILE

mkdir -p "$TMP/memory/people" "$TMP/memory/groups" "$TMP/memory/topics" "$TMP/memory/trace"
printf '# MEMORY.md\n' > "$TMP/MEMORY.md"
for i in 1 2 3 4 5; do
  printf '# Person %s\n\n- Needleterm appears here %s.\n- filler\n- filler\n' "$i" "$i" \
    > "$TMP/memory/people/person-$i.md"
done

fail=0
out="$("$SKILL_DIR/bin/memory-grep" Needleterm 2>/dev/null)"
echo "$out" | grep -q '^--$' \
  && { echo "FAIL: separator lines present in output"; echo "$out"; fail=1; }
n="$(echo "$out" | grep -c 'Needleterm appears here')"
[ "$n" -eq 5 ] || { echo "FAIL: expected 5 match lines, got $n"; echo "$out"; fail=1; }
first="$(echo "$out" | head -1)"
case "$first" in
  *person-*) ;;
  *) echo "FAIL: first line is not a match/context line: $first"; fail=1 ;;
esac

[ "$fail" -eq 0 ] && echo "PASS: memory-grep separators stripped"
exit "$fail"
