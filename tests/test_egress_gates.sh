#!/usr/bin/env bash
# Characterization tests for the egress gate stack (memory-egress-check,
# egress-gate, memory-guard): pin exit codes 0/1/2 on synthetic payloads
# so refactors can prove behavior is unchanged. Added in Slice B before
# any edit to the stack (zero direct tests before this file).
#
# All payloads are synthetic. Secret/SSN/card-shaped fixtures are
# assembled at runtime from parts so this file itself contains no
# secret-shaped literal for scanners to trip on.
set -u
cd "$(dirname "$0")/.." || exit 1
BIN="$PWD/bin"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export PERSONAL_MEMORY_ROOT="$TMP"
export MEMORY_EGRESS_DENYLIST="$TMP/denylist"
export MEMORY_EGRESS_ALLOWLIST="$TMP/egress-allowlist"
export MEMORY_FIGURE_ALLOWLIST="$TMP/figure-allowlist"
export MEMORY_PUBLIC_PATTERNS="$TMP/public-patterns"
export MEMORY_FINANCE_INDEX="$TMP/finance-index.md"
export MOCHI_EGRESS_LOG="$TMP/egress-gate.log"

fail=0
check() { # $1 label, $2 expected rc, $3 actual rc
  if [ "$2" -eq "$3" ]; then
    echo "ok - $1 (rc=$3)"
  else
    echo "FAIL - $1 (expected rc=$2, got rc=$3)"
    fail=1
  fi
}

SECRET="sk-$(printf 'a%.0s' $(seq 1 24))"
SSN_LIKE="000-00-0000"
CARD_LIKE="4111 1111 1111 1111"
PHONE="555-010-1234"

printf 'a perfectly ordinary draft about gardening\n' > "$TMP/clean.txt"
printf 'token is %s\n' "$SECRET" > "$TMP/secret.txt"
printf 'id %s\n' "$SSN_LIKE" > "$TMP/ssn.txt"
printf 'card %s\n' "$CARD_LIKE" > "$TMP/card.txt"
printf 'the budget is $12,345 this year\n' > "$TMP/figure.txt"
printf 'call %s tomorrow\n' "$PHONE" > "$TMP/phone.txt"
printf 'it costs $5\n' > "$TMP/small.txt"
: > "$TMP/empty.txt"

# memory-egress-check, file input
"$BIN/memory-egress-check" "$TMP/clean.txt" >/dev/null; check "egress-check clean file" 0 $?
"$BIN/memory-egress-check" "$TMP/secret.txt" >/dev/null; check "egress-check secret file" 1 $?
"$BIN/memory-egress-check" "$TMP/ssn.txt" >/dev/null; check "egress-check ssn-like file" 1 $?
"$BIN/memory-egress-check" "$TMP/card.txt" >/dev/null; check "egress-check card-like file" 1 $?
"$BIN/memory-egress-check" "$TMP/figure.txt" >/dev/null; check "egress-check figure file" 2 $?
"$BIN/memory-egress-check" "$TMP/phone.txt" >/dev/null; check "egress-check phone file" 2 $?
"$BIN/memory-egress-check" "$TMP/small.txt" >/dev/null; check "egress-check bare small amount skipped" 0 $?
"$BIN/memory-egress-check" "$TMP/empty.txt" >/dev/null; check "egress-check empty file" 0 $?
# Block tier wins over review tier when both are present.
cat "$TMP/secret.txt" "$TMP/figure.txt" > "$TMP/both.txt"
"$BIN/memory-egress-check" "$TMP/both.txt" >/dev/null; check "egress-check block+review = block" 1 $?

# memory-egress-check, stdin input (incl. no trailing newline)
printf 'ordinary draft\n' | "$BIN/memory-egress-check" >/dev/null; check "egress-check clean stdin" 0 $?
printf 'token is %s' "$SECRET" | "$BIN/memory-egress-check" >/dev/null; check "egress-check secret stdin no newline" 1 $?
printf 'budget $12,345' | "$BIN/memory-egress-check" >/dev/null; check "egress-check figure stdin no newline" 2 $?
printf '' | "$BIN/memory-egress-check" >/dev/null; check "egress-check empty stdin" 0 $?
printf '\x00\x01\x02 binary garbage \xff\xfe\n' | "$BIN/memory-egress-check" >/dev/null; check "egress-check binary garbage stdin" 0 $?
# Invalid-UTF-8 bytes on the same line must not disable detection
# (fresh-eye review 2026-12-14: plain grep under a UTF-8 locale skipped
# such lines entirely, returning a false clean).
printf '\xff\xfe token is %s\n' "$SECRET" > "$TMP/badbytes-secret.txt"
"$BIN/memory-egress-check" "$TMP/badbytes-secret.txt" >/dev/null; check "egress-check bad-bytes + secret file" 1 $?
printf '\xff\xfe token is %s\n' "$SECRET" | "$BIN/memory-egress-check" >/dev/null; check "egress-check bad-bytes + secret stdin" 1 $?
printf '\xff\xfe budget $12,345\n' | "$BIN/memory-egress-check" >/dev/null; check "egress-check bad-bytes + figure stdin" 2 $?
"$BIN/memory-guard" "$TMP/badbytes-secret.txt" >/dev/null; check "memory-guard bad-bytes + secret file" 1 $?
# Missing/unreadable explicit paths fail closed, never false-clean.
"$BIN/memory-egress-check" "$TMP/nonexistent.txt" >/dev/null 2>&1; check "egress-check missing file fails closed" 2 $?
"$BIN/memory-guard" "$TMP/nonexistent.txt" >/dev/null 2>&1; check "memory-guard missing path fails closed" 2 $?

# Denylist literal -> review; allowlisted phone -> clean; allowlist never
# weakens the block tier.
printf '123 Example Street\n' > "$MEMORY_EGRESS_DENYLIST"
printf 'meet at 123 Example Street\n' > "$TMP/denied.txt"
"$BIN/memory-egress-check" "$TMP/denied.txt" >/dev/null; check "egress-check denylisted literal" 2 $?
rm -f "$MEMORY_EGRESS_DENYLIST"
printf '%s\n' "$PHONE" > "$MEMORY_EGRESS_ALLOWLIST"
"$BIN/memory-egress-check" "$TMP/phone.txt" >/dev/null; check "egress-check allowlisted phone" 0 $?
cat "$TMP/secret.txt" "$TMP/phone.txt" > "$TMP/secret-phone.txt"
"$BIN/memory-egress-check" "$TMP/secret-phone.txt" >/dev/null; check "egress-check allowlist does not weaken block" 1 $?
rm -f "$MEMORY_EGRESS_ALLOWLIST"

# Public-pattern line leaves the review tier.
printf '^market quote:' > "$MEMORY_PUBLIC_PATTERNS"
printf 'market quote: index at $12,345\n' > "$TMP/public.txt"
"$BIN/memory-egress-check" "$TMP/public.txt" >/dev/null; check "egress-check public-pattern line exempt" 0 $?
rm -f "$MEMORY_PUBLIC_PATTERNS"

# Invalid-UTF-8 bytes combined with the review-tier filters (public
# patterns, allowlists, denylist, finance-index exclusion). Without -a
# on the filtering greps, a UTF-8 locale makes grep replace the stream
# with a "binary file matches" message and the review tier silently
# empties — figure/phone checks bypassed, rc=0 (verified 2026-12-14).
# A POSIX locale masks the bug, so pin a UTF-8 locale for these asserts;
# if none is installed the asserts still pin the correct exit codes,
# just without exercising the locale-dependent path.
UTF8_LOCALE=""
for _loc in C.utf8 C.UTF-8 en_US.UTF-8 en_US.utf8; do
  if [ "$(LC_ALL="$_loc" locale charmap 2>/dev/null)" = "UTF-8" ]; then
    UTF8_LOCALE="$_loc"; break
  fi
done
[ -n "$UTF8_LOCALE" ] || UTF8_LOCALE="en_US.UTF-8"
echo "info - bad-bytes filter asserts under LC_ALL=$UTF8_LOCALE"
printf '\xff\xfe budget $12,345\n' > "$TMP/badbytes-figure.txt"
printf '\xff\xfe call %s\n' "$PHONE" > "$TMP/badbytes-phone.txt"
printf '^market quote:\n' > "$MEMORY_PUBLIC_PATTERNS"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-figure.txt" >/dev/null; check "egress-check bad-bytes figure + public-patterns" 2 $?
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-phone.txt" >/dev/null; check "egress-check bad-bytes phone + public-patterns" 2 $?
printf 'market quote: index $99,999\n\xff\xfe budget $12,345\n' > "$TMP/badbytes-mixed.txt"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-mixed.txt" >/dev/null; check "egress-check public line + bad-bytes figure line" 2 $?
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-secret.txt" >/dev/null; check "egress-check bad-bytes secret + public-patterns still blocks" 1 $?
LC_ALL="$UTF8_LOCALE" "$BIN/memory-guard" "$TMP/badbytes-figure.txt" >/dev/null; check "memory-guard bad-bytes figure + public-patterns" 2 $?
LC_ALL="$UTF8_LOCALE" "$BIN/memory-guard" "$TMP/badbytes-phone.txt" >/dev/null; check "memory-guard bad-bytes phone + public-patterns" 2 $?
rm -f "$MEMORY_PUBLIC_PATTERNS"
printf '%s\n' "$PHONE" > "$MEMORY_EGRESS_ALLOWLIST"
printf '\xff\xfe budget $12,345 call %s\n' "$PHONE" > "$TMP/badbytes-figure-phone.txt"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-figure-phone.txt" >/dev/null; check "egress-check bad-bytes figure + allowlisted phone" 2 $?
printf '\xff\xfe call 555-010-9999\n' > "$TMP/badbytes-other-phone.txt"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-other-phone.txt" >/dev/null; check "egress-check bad-bytes non-allowlisted phone + allowlist" 2 $?
rm -f "$MEMORY_EGRESS_ALLOWLIST"
printf '$99,999\n' > "$MEMORY_FIGURE_ALLOWLIST"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-guard" "$TMP/badbytes-figure.txt" >/dev/null; check "memory-guard bad-bytes figure + figure allowlist" 2 $?
rm -f "$MEMORY_FIGURE_ALLOWLIST"
printf 'approved $88,888\n' > "$MEMORY_FINANCE_INDEX"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-guard" "$TMP/badbytes-figure.txt" >/dev/null; check "memory-guard bad-bytes figure + finance-index filter" 2 $?
rm -f "$MEMORY_FINANCE_INDEX"
printf '123 Example Street\n' > "$MEMORY_EGRESS_DENYLIST"
printf '\xff\xfe meet at 123 Example Street\n' > "$TMP/badbytes-denied.txt"
LC_ALL="$UTF8_LOCALE" "$BIN/memory-egress-check" "$TMP/badbytes-denied.txt" >/dev/null; check "egress-check bad-bytes denylisted literal" 2 $?
rm -f "$MEMORY_EGRESS_DENYLIST"

# egress-gate wrapper
"$BIN/egress-gate" --content-file "$TMP/clean.txt" --context "test clean" >/dev/null 2>&1; check "egress-gate clean" 0 $?
"$BIN/egress-gate" --content-file "$TMP/secret.txt" --context "test blocked" >/dev/null 2>&1; check "egress-gate blocked" 1 $?
"$BIN/egress-gate" --content-file "$TMP/figure.txt" --context "test review" >/dev/null 2>&1; check "egress-gate review unapproved" 2 $?
"$BIN/egress-gate" --content-file "$TMP/figure.txt" --context "test review" --approved >/dev/null 2>&1; check "egress-gate review approved" 0 $?
"$BIN/egress-gate" --content-file "$TMP/secret.txt" --context "test blocked" --approved >/dev/null 2>&1; check "egress-gate approval never overrides block" 1 $?
"$BIN/egress-gate" --content-file "$TMP/nonexistent.txt" --context "test missing" >/dev/null 2>&1; check "egress-gate missing content file" 2 $?
"$BIN/egress-gate" --bogus >/dev/null 2>&1; check "egress-gate unknown argument" 2 $?
if [ -s "$MOCHI_EGRESS_LOG" ]; then echo "ok - egress-gate audit log written"; else echo "FAIL - egress-gate audit log missing"; fail=1; fi

# memory-guard: secrets block (1), figures/PII review (2), clean (0).
# Note the tier difference vs egress-check: SSN/card shapes are review
# here, block there. Pin both as-is.
"$BIN/memory-guard" "$TMP/clean.txt" >/dev/null; check "memory-guard clean file" 0 $?
"$BIN/memory-guard" "$TMP/secret.txt" >/dev/null; check "memory-guard secret file" 1 $?
"$BIN/memory-guard" "$TMP/figure.txt" >/dev/null; check "memory-guard figure file" 2 $?
"$BIN/memory-guard" "$TMP/ssn.txt" >/dev/null; check "memory-guard ssn-like is review tier" 2 $?
"$BIN/memory-guard" "$TMP/empty.txt" >/dev/null; check "memory-guard empty file" 0 $?
printf 'budget $12,345' | "$BIN/memory-guard" >/dev/null; check "memory-guard figure stdin no newline" 2 $?
printf 'ordinary draft\n' | "$BIN/memory-guard" >/dev/null; check "memory-guard clean stdin" 0 $?
# Figure allowlist: exact token exempt; longer figure sharing the prefix
# is still flagged (whole-token rule).
printf '$12,345\n' > "$MEMORY_FIGURE_ALLOWLIST"
"$BIN/memory-guard" "$TMP/figure.txt" >/dev/null; check "memory-guard allowlisted figure" 0 $?
printf 'the budget is $12,345,000 this year\n' > "$TMP/figure-long.txt"
"$BIN/memory-guard" "$TMP/figure-long.txt" >/dev/null; check "memory-guard allowlist prefix does not mask longer figure" 2 $?
rm -f "$MEMORY_FIGURE_ALLOWLIST"

if [ "$fail" -eq 0 ]; then echo "PASS test_egress_gates"; else echo "FAIL test_egress_gates"; fi
exit "$fail"
