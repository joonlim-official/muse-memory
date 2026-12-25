#!/usr/bin/env bash
# Test: memory-audit check 4 retired-open suppression + check 11 term-wise
# containment (2026-12-24 nightly findings).
# - Check 4: an `open` entry named by a later closed entry as
#   "(open YYYY-MM-DD)" under the same bracket tag must NOT flag stale
#   (Moen Flo: opened Nov 23, closed Dec 6, retired Dec 13, re-flagged
#   Dec 24). A same-date open under a different tag, and an unretired
#   stale open, MUST still flag.
# - Check 11: an expected home carrying every query token but not the
#   contiguous phrase ("Oct 3 Navio dinner" for query "Oct 3 dinner")
#   is live; a home missing a token entirely is stale.
set -u

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export PERSONAL_MEMORY_ROOT="$TMP"
export MEMORY_AUDIT_TZ="America/Los_Angeles"
export MEMORY_AUDIT_TRASH_DIR="$TMP/trash"
TODAY="$(TZ=America/Los_Angeles date +%F)"
OLD="$(TZ=America/Los_Angeles date -d '45 days ago' +%F 2>/dev/null || TZ=America/Los_Angeles date -v-45d +%F)"

mkdir -p "$TMP/memory/trace" "$TMP/memory/people" "$TMP/memory/groups" "$TMP/memory/topics"
printf '# MEMORY.md\n\n## Identity\n\n- **Test User** — test@example.com\n' > "$TMP/MEMORY.md"
printf '# %s\n' "$TODAY" > "$TMP/memory/$TODAY.md"
printf '# Person\n\nChecked availability for the Oct 3 Navio dinner (cancelled).\n' > "$TMP/memory/people/person.md"
printf '# Scattered\n\nDoctor recommended light dinners in 2023.\nOct 15 dentist.\n3 tasks left.\nThanksgiving dinner.\n' > "$TMP/memory/people/scattered.md"
cat > "$TMP/queries.jsonl" <<'EOF'
{"id": "q1", "query": "Oct 3 dinner", "expected": ["people/person.md"]}
{"id": "q2", "query": "Oct 3 brunch", "expected": ["people/person.md"]}
{"id": "q3", "query": "Oct 3 dinner", "expected": ["people/scattered.md"]}
EOF
export MEMORY_RETRIEVAL_QUERIES="$TMP/queries.jsonl"

fail=0
cat > "$TMP/memory/trace/trace.md" <<EOF
- [home] closed |fact| — stale open retired — monitor resumed (open $OLD). (src: this run)
- [home] open |fact| — Monitor stopped logging. (src: mail, $OLD)
- [career] open |fact| — Same-date open, different tag, not retired. (src: mail, $OLD)
- [family] open |context| — Genuinely unresolved old question. (src: chat, $OLD)
- [twin] closed |fact| — stale open retired — first twin resolved (open $OLD). (src: this run)
- [twin] open |fact| — First twin thread. (src: mail, $OLD)
- [twin] open |fact| — Second twin thread, still live. (src: mail, $OLD)
EOF
out="$("$SKILL_DIR/bin/memory-audit" "$TMP" 2>&1)"
echo "$out" | grep -q "stale open thread.*\[home\] open" \
  && { echo "FAIL: retired [home] open still flagged"; echo "$out"; fail=1; }
echo "$out" | grep -q "stale open thread.*\[career\] open" \
  || { echo "FAIL: same-date different-tag open not flagged"; echo "$out"; fail=1; }
echo "$out" | grep -q "stale open thread.*\[family\] open" \
  || { echo "FAIL: unretired stale open not flagged"; echo "$out"; fail=1; }
echo "$out" | grep -q "stale v2 expectation \[q1\]" \
  && { echo "FAIL: term-wise live home q1 flagged stale"; echo "$out"; fail=1; }
echo "$out" | grep -q "stale v2 expectation \[q2\]" \
  || { echo "FAIL: token-missing home q2 not flagged stale"; echo "$out"; fail=1; }

n="$(echo "$out" | grep -c "stale open thread.*\[twin\] open")"
[ "$n" -eq 2 ] || { echo "FAIL: sibling guard expected 2 twin flags, got $n"; echo "$out"; fail=1; }
echo "$out" | grep -q "stale v2 expectation \[q3\]" \
  || { echo "FAIL: scattered/substring home q3 not flagged stale"; echo "$out"; fail=1; }

[ "$fail" -eq 0 ] && echo "PASS: retired-open suppression + term-wise check 11"
exit "$fail"
