#!/usr/bin/env bash
# Characterization tests for the egress gate stack (memory-egress-check,
# egress-gate, memory-guard): pin exit codes 0/1/2/3 on synthetic payloads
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
check_ne() { # $1 label, $2 forbidden rc, $3 actual rc
  if [ "$2" -ne "$3" ]; then
    echo "ok - $1 (rc=$3, not $2)"
  else
    echo "FAIL - $1 (rc=$3, must not be $2)"
    fail=1
  fi
}

SECRET="sk-$(printf 'a%.0s' $(seq 1 24))"
# Built at runtime so no SSN-shaped literal sits in the public repo.
SSN_LIKE="$(printf '%s-%s-%s' 000 00 0000)"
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
# Missing/unreadable explicit paths are exit-3 errors, never the
# approvable review tier (2) and never false-clean. (Approval turning
# an unscanned file into rc=0 was verified 2026-12-14.)
"$BIN/memory-egress-check" "$TMP/nonexistent.txt" >/dev/null 2>&1; check "egress-check missing file is error" 3 $?
"$BIN/memory-guard" "$TMP/nonexistent.txt" >/dev/null 2>&1; check "memory-guard missing path is error" 3 $?
mkdir "$TMP/adir"
printf 'ordinary\n' > "$TMP/adir/clean.txt"
"$BIN/memory-egress-check" "$TMP/adir" >/dev/null 2>&1; check "egress-check directory is error" 3 $?
"$BIN/memory-egress-check" /dev/zero >/dev/null 2>&1; check "egress-check unsupported device is error" 3 $?
"$BIN/memory-guard" /dev/zero >/dev/null 2>&1; check "memory-guard unsupported device is error" 3 $?
"$BIN/memory-guard" "$TMP/adir" >/dev/null 2>&1; check "memory-guard directory scan clean" 0 $?
cp "$TMP/secret.txt" "$TMP/adir/secret.txt"
"$BIN/memory-guard" "$TMP/adir" >/dev/null 2>&1; check "memory-guard directory scan secret" 1 $?
rm -f "$TMP/adir/secret.txt"
# Non-regular readable paths scan like files: process substitution,
# /dev/stdin, FIFO, /dev/null. A secret via any of them still blocks
# (exit 1, never downgraded); a figure still reviews (2) — including
# through memory-guard's later tiers, which spool the stream once.
"$BIN/memory-egress-check" <(printf 'ordinary draft\n') >/dev/null 2>&1; check "egress-check process-substitution clean" 0 $?
"$BIN/memory-egress-check" <(printf 'token is %s\n' "$SECRET") >/dev/null 2>&1; check "egress-check process-substitution secret blocks" 1 $?
"$BIN/memory-egress-check" <(printf 'budget $12,345\n') >/dev/null 2>&1; check "egress-check process-substitution figure" 2 $?
printf 'token is %s\n' "$SECRET" | "$BIN/memory-egress-check" /dev/stdin >/dev/null 2>&1; check "egress-check /dev/stdin secret blocks" 1 $?
printf 'ordinary draft\n' | "$BIN/memory-egress-check" /dev/stdin >/dev/null 2>&1; check "egress-check /dev/stdin clean" 0 $?
"$BIN/memory-egress-check" /dev/null >/dev/null 2>&1; check "egress-check /dev/null clean" 0 $?
mkfifo "$TMP/fifo-egress"
(printf 'token is %s\n' "$SECRET" > "$TMP/fifo-egress" &)
"$BIN/memory-egress-check" "$TMP/fifo-egress" >/dev/null 2>&1; check "egress-check FIFO secret blocks" 1 $?
"$BIN/memory-guard" <(printf 'ordinary draft\n') >/dev/null 2>&1; check "memory-guard process-substitution clean" 0 $?
"$BIN/memory-guard" <(printf 'token is %s\n' "$SECRET") >/dev/null 2>&1; check "memory-guard process-substitution secret blocks" 1 $?
"$BIN/memory-guard" <(printf 'budget $12,345\n') >/dev/null 2>&1; check "memory-guard process-substitution figure" 2 $?
"$BIN/memory-guard" <(printf 'call %s\n' "$PHONE") >/dev/null 2>&1; check "memory-guard process-substitution phone" 2 $?
printf 'budget $12,345\n' | "$BIN/memory-guard" /dev/stdin >/dev/null 2>&1; check "memory-guard /dev/stdin figure" 2 $?
"$BIN/memory-guard" /dev/null >/dev/null 2>&1; check "memory-guard /dev/null clean" 0 $?
mkfifo "$TMP/fifo-guard"
(printf 'budget $12,345\n' > "$TMP/fifo-guard" &)
"$BIN/memory-guard" "$TMP/fifo-guard" >/dev/null 2>&1; check "memory-guard FIFO figure" 2 $?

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
"$BIN/egress-gate" --content-file "$TMP/nonexistent.txt" --context "test missing" >/dev/null 2>&1; check "egress-gate missing content file is error" 3 $?
"$BIN/egress-gate" --bogus >/dev/null 2>&1; check "egress-gate unknown argument is error" 3 $?
# Approval never turns unscannable content into a send.
"$BIN/egress-gate" --content-file "$TMP/nonexistent.txt" --context "test missing" --approved >/dev/null 2>&1; check "egress-gate missing --approved is error" 3 $?
"$BIN/egress-gate" --content-file "$TMP/adir" --context "test dir" --approved >/dev/null 2>&1; check "egress-gate directory --approved is error" 3 $?
cp "$TMP/secret.txt" "$TMP/unreadable.txt"; chmod 000 "$TMP/unreadable.txt"
# As root the file stays readable and the secret blocks (1); as a
# normal user it is unscannable (3 at the detector, 1 at the gate).
# Either way --approved must never return 0.
"$BIN/egress-gate" --content-file "$TMP/unreadable.txt" --context "test unreadable" --approved >/dev/null 2>&1; check_ne "egress-gate unreadable secret --approved never clean" 0 $?
"$BIN/memory-egress-check" "$TMP/unreadable.txt" >/dev/null 2>&1; check_ne "egress-check unreadable secret never clean" 0 $?
chmod 644 "$TMP/unreadable.txt"
# Non-regular content paths through the gate.
"$BIN/egress-gate" --content-file <(printf 'ordinary draft\n') --context "test procsub" >/dev/null 2>&1; check "egress-gate process-substitution clean" 0 $?
"$BIN/egress-gate" --content-file <(printf 'token is %s\n' "$SECRET") --context "test procsub" --approved >/dev/null 2>&1; check "egress-gate process-substitution secret --approved blocks" 1 $?
"$BIN/egress-gate" --content-file /dev/null --context "test devnull" >/dev/null 2>&1; check "egress-gate /dev/null clean" 0 $?
if [ -s "$MOCHI_EGRESS_LOG" ]; then echo "ok - egress-gate audit log written"; else echo "FAIL - egress-gate audit log missing"; fail=1; fi

# Audit-log guarantees (ARCHITECTURE.md claims, pinned here):
# one appended line per gate decision with its verdict; usage errors
# exit before logging; a log-write failure does not change the verdict.
_log_lines() { wc -l < "$MOCHI_EGRESS_LOG" | tr -d ' '; }
_before="$(_log_lines)"
"$BIN/egress-gate" --content-file "$TMP/clean.txt" --context "audit-clean" >/dev/null 2>&1
"$BIN/egress-gate" --content-file "$TMP/secret.txt" --context "audit-block" >/dev/null 2>&1
"$BIN/egress-gate" --content-file "$TMP/figure.txt" --context "audit-review" --approved >/dev/null 2>&1
_after="$(_log_lines)"
if [ "$((_after - _before))" -eq 3 ] \
  && grep -aq 'audit-clean | clean' "$MOCHI_EGRESS_LOG" \
  && grep -aq 'audit-block | BLOCKED' "$MOCHI_EGRESS_LOG" \
  && grep -aq 'audit-review | approved-override' "$MOCHI_EGRESS_LOG"; then
  echo "ok - egress-gate audit log appends one line per decision"
else
  echo "FAIL - egress-gate audit log per-decision append"; fail=1
fi
_before="$(_log_lines)"
"$BIN/egress-gate" --bogus >/dev/null 2>&1
"$BIN/egress-gate" --content-file "$TMP/nonexistent.txt" --context "audit-missing" >/dev/null 2>&1
if [ "$(_log_lines)" -eq "$_before" ]; then
  echo "ok - egress-gate usage errors are not audit-logged"
else
  echo "FAIL - egress-gate usage error wrote to audit log"; fail=1
fi
printf 'x\n' > "$TMP/log-blocker"
MOCHI_EGRESS_LOG="$TMP/log-blocker/sub/gate.log" "$BIN/egress-gate" --content-file "$TMP/clean.txt" --context "audit-nolog" >/dev/null 2>&1; check "egress-gate log-write failure keeps clean verdict" 0 $?
MOCHI_EGRESS_LOG="$TMP/log-blocker/sub/gate.log" "$BIN/egress-gate" --content-file "$TMP/secret.txt" --context "audit-nolog" >/dev/null 2>&1; check "egress-gate log-write failure keeps block verdict" 1 $?
MOCHI_EGRESS_LOG="$TMP/log-blocker/sub/gate.log" "$BIN/egress-gate" --content-file "$TMP/figure.txt" --context "audit-nolog" >/dev/null 2>&1; check "egress-gate log-write failure keeps review verdict" 2 $?
MOCHI_EGRESS_LOG="$TMP/log-blocker/sub/gate.log" "$BIN/egress-gate" --content-file "$TMP/figure.txt" --context "audit-nolog" --approved >/dev/null 2>&1; check "egress-gate log-write failure keeps approved verdict" 0 $?

# brief-gate: same detector contract applied to subagent briefs. The
# gate detects gated patterns; it cannot judge whether pattern-free
# context is relevant to the task — that limit is pinned, not hidden.
printf 'ordinary task: summarize the attached report\n' > "$TMP/brief-clean.txt"
printf 'task with token %s\n' "$SECRET" > "$TMP/brief-secret.txt"
printf 'task budget $12,345\n' > "$TMP/brief-figure.txt"
printf 'task note: unrelated background with no gated pattern\n' > "$TMP/brief-irrelevant.txt"
"$BIN/brief-gate" --brief-file "$TMP/brief-clean.txt" --task test >/dev/null 2>&1; check "brief-gate clean brief" 0 $?
"$BIN/brief-gate" --brief-file "$TMP/brief-secret.txt" --task test >/dev/null 2>&1; check "brief-gate secret brief blocks" 1 $?
"$BIN/brief-gate" --brief-file "$TMP/brief-secret.txt" --task test --approved >/dev/null 2>&1; check "brief-gate approval never overrides block" 1 $?
"$BIN/brief-gate" --brief-file "$TMP/brief-figure.txt" --task test >/dev/null 2>&1; check "brief-gate figure brief needs approval" 2 $?
"$BIN/brief-gate" --brief-file "$TMP/brief-figure.txt" --task test --approved >/dev/null 2>&1; check "brief-gate figure brief approved" 0 $?
"$BIN/brief-gate" --brief-file "$TMP/nonexistent.txt" --task test --approved >/dev/null 2>&1; check "brief-gate missing brief --approved is error" 3 $?
"$BIN/brief-gate" --bogus >/dev/null 2>&1; check "brief-gate unknown argument is error" 3 $?
"$BIN/brief-gate" --brief-file <(printf 'ordinary task\n') --task test >/dev/null 2>&1; check "brief-gate process-substitution clean" 0 $?
"$BIN/brief-gate" --brief-file <(printf 'token is %s\n' "$SECRET") --task test --approved >/dev/null 2>&1; check "brief-gate process-substitution secret --approved blocks" 1 $?
"$BIN/brief-gate" --brief-file "$TMP/brief-irrelevant.txt" --task test >/dev/null 2>&1; check "brief-gate pattern-free context passes (relevance not judged)" 0 $?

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

# Stage 2 regressions (2026-12-19, Neon rounds 1-2).
# File-redirected fd paths: on macOS/BSD a regular-file redirect makes
# /dev/stdin and /dev/fd/N satisfy [ -f ] while sharing one seek offset
# across opens, so an unspooled target is consumed by the secrets pass
# and the figure/PII passes false-clean. Spooling must be unconditional
# for fd paths; figure and SSN payloads must still reach review (2).
"$BIN/memory-guard" /dev/stdin < "$TMP/figure.txt" >/dev/null 2>&1; check "memory-guard file-redirected /dev/stdin figure" 2 $?
"$BIN/memory-guard" /dev/stdin < "$TMP/ssn.txt" >/dev/null 2>&1; check "memory-guard file-redirected /dev/stdin ssn-like" 2 $?
"$BIN/memory-guard" /dev/fd/3 3< "$TMP/figure.txt" >/dev/null 2>&1; check "memory-guard file-redirected /dev/fd/3 figure" 2 $?
"$BIN/memory-guard" /dev/fd/3 3< "$TMP/ssn.txt" >/dev/null 2>&1; check "memory-guard file-redirected /dev/fd/3 ssn-like" 2 $?
"$BIN/memory-guard" /dev/fd/3 3< "$TMP/clean.txt" >/dev/null 2>&1; check "memory-guard file-redirected /dev/fd/3 clean" 0 $?

# Unreadable child inside a scanned directory must never false-clean:
# as root the secret is still readable and blocks (1); as a normal user
# grep reports an I/O error and the guard exits 3 (unscannable). The
# same holds for an unreadable subdirectory.
mkdir "$TMP/udir"
printf 'ordinary\n' > "$TMP/udir/clean.txt"
cp "$TMP/secret.txt" "$TMP/udir/secret.txt"; chmod 000 "$TMP/udir/secret.txt"
"$BIN/memory-guard" "$TMP/udir" >/dev/null 2>&1; check_ne "memory-guard unreadable child in directory never clean" 0 $?
chmod 644 "$TMP/udir/secret.txt"; rm -f "$TMP/udir/secret.txt"
mkdir "$TMP/udir/sub"
cp "$TMP/secret.txt" "$TMP/udir/sub/secret.txt"; chmod 000 "$TMP/udir/sub"
"$BIN/memory-guard" "$TMP/udir" >/dev/null 2>&1; check_ne "memory-guard unreadable subdirectory never clean" 0 $?
chmod 755 "$TMP/udir/sub"

# Missing flag value (value-taking flag last, e.g. an unquoted empty
# variable expansion) is a usage error (3), never an infinite
# shift-2 loop. The perl alarm bounds each run so a regression fails
# this suite instead of hanging it (timeout(1) is absent on macOS).
_missing_value() { # $@: gate invocation missing its final value
  perl -e 'alarm 5; exec @ARGV' -- "$@" >/dev/null 2>&1
}
_missing_value "$BIN/egress-gate" --content-file; check "egress-gate --content-file missing value is error" 3 $?
_missing_value "$BIN/egress-gate" --content-file "$TMP/clean.txt" --context; check "egress-gate --context missing value is error" 3 $?
_missing_value "$BIN/egress-gate" --content-file "$TMP/clean.txt" --action; check "egress-gate --action missing value is error" 3 $?
_missing_value "$BIN/brief-gate" --brief-file; check "brief-gate --brief-file missing value is error" 3 $?
_missing_value "$BIN/brief-gate" --brief-file "$TMP/brief-clean.txt" --task; check "brief-gate --task missing value is error" 3 $?

# Empty tree (fresh root, no memory files): tree mode scans /dev/null
# and is clean; this also pins the empty-target path that stock macOS
# bash 3.2 under set -u used to abort on.
mkdir "$TMP/emptyroot"
PERSONAL_MEMORY_ROOT="$TMP/emptyroot" "$BIN/memory-guard" </dev/null >/dev/null 2>&1; check "memory-guard empty tree clean" 0 $?

if [ "$fail" -eq 0 ]; then echo "PASS test_egress_gates"; else echo "FAIL test_egress_gates"; fi
exit "$fail"
