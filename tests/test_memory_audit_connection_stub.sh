#!/usr/bin/env bash
# Test: memory-audit check 12 (index completeness) skips runtime connection
# stubs (connection-<uuid>.md carrying a connection_identity front-matter
# key) — identity records, not curated pages; indexing one routes agents to
# an empty duplicate of the named person page (first seen 2026-12-28).
# A connection-*.md WITHOUT the key, and any other unindexed page, must
# still flag as orphan.
set -u
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export PERSONAL_MEMORY_ROOT="$TMP" MEMORY_AUDIT_TZ="America/Los_Angeles" MEMORY_AUDIT_TRASH_DIR="$TMP/trash"
TODAY="$(TZ=America/Los_Angeles date +%F)"
mkdir -p "$TMP/memory/trace" "$TMP/memory/people"
printf '# MEMORY.md\n\n## Identity\n\n- **Test User**\n' > "$TMP/MEMORY.md"
printf '# %s\n' "$TODAY" > "$TMP/memory/$TODAY.md"
printf -- '- [memory] new |fact| — seed. (src: test, %s)\n' "$TODAY" > "$TMP/memory/trace/trace.md"
printf '# People Index\n\n- Test Person -> ~/memory/people/test-person.md | a person\n' > "$TMP/memory/people/INDEX.md"
printf -- '---\ntitle: Test Person\n---\n# Test Person\n' > "$TMP/memory/people/test-person.md"
printf -- '---\ndisplay_name: "Test Person"\nconnection_identity: "muse-test-123"\nsummary: ""\n---\n\n## Facts\n' \
  > "$TMP/memory/people/connection-00000000-0000-0000-0000-000000000001.md"
fail=0
out="$("$SKILL_DIR/bin/memory-audit" "$TMP" 2>&1)"
echo "$out" | grep -q "orphan page: people/connection-" \
  && { echo "FAIL: connection stub flagged orphan"; echo "$out"; fail=1; }
# A connection-*.md without the identity key is curated and must flag.
printf -- '---\ntitle: Not A Stub\n---\n# Not A Stub\n' > "$TMP/memory/people/connection-notes.md"
out="$("$SKILL_DIR/bin/memory-audit" "$TMP" 2>&1)"
echo "$out" | grep -q "orphan page: people/connection-notes.md" \
  || { echo "FAIL: non-stub connection page not flagged"; echo "$out"; fail=1; }
[ "$fail" -eq 0 ] && echo "PASS: memory-audit connection-stub exemption"
exit "$fail"
