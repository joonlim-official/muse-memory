# Agentic improvement — the loop that keeps this system honest

This skill improves itself. The loop below is not a one-off exercise; it
is part of the system, run by the nightly evaluation job, and it covers
**both** the memory system and the leakage-protection layer.

## The loop

```
audit → measure → find gaps → patch → re-validate → commit/push → report
```

Each iteration runs the full validation before claiming anything is
done. A partial check is not a validation.

## Dimensions

Every iteration scores the system on five dimensions:

1. **Correctness** — do the gates return the right verdict on known
   inputs? Measured by the adversarial corpus
   (`muse-leakage-guard/bin/adversarial-corpus.txt`, run with
   `bin/adversarial-run`): every payload must produce its expected
   `rc`. A mismatch is a finding, not an opinion.
2. **Adversarial rigor** — can the detectors be evaded? Each iteration
   extends the corpus with new evasion shapes: new secret formats, new
   obfuscations, new false-positive traps from real usage. The corpus
   only grows; cases are never deleted to make the numbers look good.
3. **Coverage** — does every row in the attack-surface catalog
   (`muse-leakage-guard/references/attack-surface.md`) have a
   corresponding test in `bin/leakage-audit` and an expectation in
   `references/test-matrix.md`? A scenario without a test is an
   unexamined scenario.
4. **Performance** — how fast are the gates? Time
   `memory-egress-check` on a representative payload; a gate that is
   too slow gets routed around, which is a security failure with extra
   steps. Regressions get fixed, not excused.
5. **UX** — can the human actually read the output? Audit reports and
   HTML pages are checked on a phone-width viewport: collapsed cards
   with one-line verdicts, details one tap away, expected-vs-actual
   shown side by side. If the auditor can't understand it at a glance,
   the validation didn't happen.

## Instance problems vs. system problems

For each finding, ask which one it is:

- **Instance problem** (one bad entry, one missed expiry, one
  over-gated literal) → fix the instance, add a trace entry, move on.
- **System problem** (the same class of finding repeats, or a whole
  category of payload evades detection) → the system is wrong, not the
  data. Patch the skill: tighten a pattern, add a corpus case, close a
  coverage gap. Then re-run the **full** validation loop, commit, push,
  and report what changed with the validation result.

The loop closes when a cycle goes clean because the system got better,
not because symptoms were hand-fixed again.

## Authority

Standing rule: system mechanics auto-evolve — apply the patch, run the
full validation loop, commit + push, then report the change with the
validation result. Judgment calls on genuinely private data (personal
amounts, personal contact info, credentials) still reach the human
auditor before action; public information never needs permission.

## What "done" means

An iteration is done when, in order:

1. `bash -n` passes on every changed script.
2. `bin/leakage-audit` is CLEAN (exit 0).
3. `bin/adversarial-run` is 100% (exit 0).
4. New/changed behavior is covered by a test or corpus case.
5. Docs updated (attack-surface, test-matrix, README, or this file).
6. Changes committed and pushed to the skill repos — with the push VERIFIED:
   `git fetch` then `git rev-list --count origin/main..HEAD` must be 0.
   A rejected or partial push is a finding, never a done: prior runs
   claimed "commit + push" while 15 leak-guard commits sat unpushed since
   2026-09-17 (token lacked `workflow` scope for workflow-file changes).
   Surface the remote's exact error to the auditor with remediation.
7. The human got a concise report: what changed, the validation
   result, and whether anything needs their judgment.

## Eval framework v2 (2026-09-23) — hardened joints

The loop above keeps its shape. v2 hardens four joints, specified fully in
`~/workspace/goals/daily-memory-refresh/files/eval-framework-v2.md`:

1. **Measure-first.** Every iteration records metrics to the trajectory
   *before* patching (baseline) and *after* (delta). The trajectory write
   is part of "done," same status as tests. A patch without a recorded
   delta is not done.
2. **Quantified decision rules.** Instance vs. system keeps the 2+
   recurrence rule; any regression-rule trip (MRR drop > 0.05 WoW, two
   consecutive WoW declines, abstention < 1.0, dev/holdout gap > 0.1) is
   automatically a system finding. Patch acceptance = full validation +
   holdout no-regression + trajectory delta recorded + all five Level 1
   numbers reported.
3. **Anti-Goodhart.** Mechanism-only patches (no query-specific fixes);
   holdout blindness (the patching loop never sees holdout queries);
   every patch reports all five Level 1 numbers, not just the improved
   one; every patch names its target metric — zero delta after 2 weeks
   means revert or re-examine.
4. **Falsification criteria.** Provisional bars (confirmed 2026-09-23,
   revisit later): routing MRR < 0.7 for 4 weeks despite mechanism
   patches, coverage < 0.5 for 4 weeks, abstention < 1.0 for 2 weeks.
   Hitting one escalates to Joon as an *architecture* question, never a
   silent patch.
5. **Loop self-audit (monthly).** Review every patch's measured delta.
   Zero-delta patches get reverted or re-examined, verdict recorded.
   Threshold constants are recalibrated against observed performance
   after the 4-week baseline — they are calibrated, not fixed.

The auditor's Sunday report becomes three trajectory numbers (MRR trend,
abstention, coverage) plus hygiene counts, replacing clean/dirty.
Semantic spot-checks use a fixed rubric with recorded verdicts.

## History

- 2026-12-24 (night): twelfth iteration — memory-audit false positives
  in checks 4 and 11. Check 4 re-flagged the Moen Flo open entry
  (2026-11-23) 18 days after it closed and was retired, because the
  original `open` entry flags forever once past 30 days. Fix: a later
  closed/superseded entry with the explicit cue "retired ... (open
  YYYY-MM-DD)" under the same bracket tag suppresses it — only when
  exactly one open carries that tag+date (sibling guard). Check 11
  flagged m05 "Oct 3 dinner" stale after a page rewrite changed the
  wording to "Oct 3 Navio dinner" — same fact, same home, contiguous
  phrase broken. Fix: term-wise fallback requiring every query token
  on one line at word boundaries (scattered tokens and substrings like
  "oct" in "doctor" still flag; regex-shaped queries skip the
  fallback). Neon Stage 2 review (agy, stateless) returned CHANGES
  with three High false-negative findings on the first cut; all folded
  before commit. New regression test
  tests/test_memory_audit_retired_open_and_termwise.sh (fails on HEAD,
  passes patched). Validation: bash -n clean; shell tests 7/7;
  leakage-audit CLEAN 114/114 (5 skipped); adversarial-run 74/74;
  real-tree re-audit: check 4 back to the three carried threads,
  check 11 clean (53/53 live homes). Retrieval metrics unchanged
  (audit-only change; Sunday trajectory will confirm).

- 2026-12-23 (night): eleventh iteration — c98178 segment-decode port
  gap. The day's c98178 work landed in muse-leakage-guard (PR #1:
  interior-padding base64 segment decode, corpus 64→74, parity
  fixture +30 cases) but the live gate here still carried the F5
  145-line `lib/b64_rescan.py`, so the nightly adversarial-run opened
  64/74 — all 10 misses were the new split/no-separator
  interior-pad SSN shapes passing rc=0. Fix: byte-identical port of
  `lib/b64_rescan.py` and `tests/fixtures/base64-parity.jsonl` from
  muse-leakage-guard (the parity contract: identical bytes in every
  repo). Validation: py_compile + bash -n clean; base64 parity tests
  OK (4 tests); leakage-audit CLEAN 114/114 (5 skipped);
  adversarial-run 74/74 (block 43/43, review 11/11, clean 20/20);
  memory-audit unchanged (check-1 classified figure set, check-4
  three carried stale threads); gate latency p50 91.5ms, unchanged
  from Dec 22 (the ~2x rise vs mid-December's ~43ms dates to the F5
  decode-rescan landing, not this port).

- 2026-12-13 (night): tenth iteration — memory-grep separator burial.
  The Sunday semantic spot-check ran `memory-grep Givens` at the default
  80-line cap and got separator lines first: rg context separators
  ('--') sort ahead of every path, so a common term's capped output
  buried its matches under dozens of '--' lines (the suite never saw it
  — it sets MEMORY_GREP_MAX_LINES=100000 and parses paths). Fix:
  run_group strips '^--$' lines before sorting (context lines carry
  path prefixes, so no content line can match). New regression test
  tests/test_memory_grep_separators.sh. Validation: bash -n clean;
  test PASS; leakage-audit CLEAN 114/114 (5 skipped); adversarial-run
  40/40; v2 suite unchanged (HIT@3 0.896, MRR 0.813, abstention 1.000 —
  UX fix, zero metric delta, recorded as such). Committed 0a8eec0,
  pushed, 0 unpushed in both checkouts.

- 2026-11-28 (night): ninth iteration — no-trailing-newline stdin
  false-clean in BOTH gates. The nightly gate-latency probe piped a
  figure draft without a trailing newline and got rc=0; bisection showed
  `memory-egress-check` returns clean on ANY no-newline piped draft
  (figure and secret shapes alike) because `read -r` fails at EOF
  without a newline while still assigning the partial line, so the probe
  treated it as "no data" and fell through to `INPUT=""`. `memory-guard`
  had the same shape: a no-newline draft fell through to the tree scan
  instead of being scanned itself, so on a clean tree it also returned
  rc=0. Production callers were unaffected in practice (the egress-gate
  shim passes a file; adversarial-run passes a file), but the documented
  no-args stdin interface was a false-clean hole for any ad-hoc caller
  piping a draft. Fix: both probes now accept a non-empty first line as
  data (`|| [ -n "$_firstline" ]`); an idle pipe still yields an empty
  first line, so the no-data fallback is unchanged. New regression tests
  in `leakage-audit` (`stdin_payload`, 5 cases — figure/clean/secret on
  egress-check, figure/clean on guard against a clean scratch tree).
  Validation: bash -n clean on all three changed scripts; leakage-audit
  CLEAN 114/114 (5 skipped, was 109 — the 5 new tests, which fail 3/5
  against the HEAD originals, verified via a temp
  PERSONAL_MEMORY_SKILL target); adversarial-run 40/40; skill shell
  tests 5/5; memory-audit re-run shows only the two known flags
  (check-1 figure set now including the new DWR/INV-3491 figures,
  check-4 will-executor thread); gate latency p50 40.1ms / p95 46.0ms
  on the real scan path (rc=2), no regression vs Nov 27's 39.0/42.1.
  The fix went into both checkouts of the repo (`skills/` live gates +
  `custom-skills/` eval copy) before commit, since the two trees had
  drifted apart as working copies of the same HEAD.

- 2026-11-27 (night): eighth iteration — NOPASSWD sudoers-keyword false
  positive in `SECRET_RE`. The Mac mini scoped-sudoers install (Joon,
  Nov 27 ~1:02 PM PT: `joonhyunglim ALL=(ALL) NOPASSWD: /usr/bin/killall
  syspolicyd`, one exact command) was recorded in the daily log, and the
  nightly `memory-audit` aborted at check 1: the unanchored
  `passwd["' ]*[:=]` branch matches "NOPASSWD:" (case-insensitive grep),
  so a legitimate config keyword read as a credential assignment and
  exit 2 skipped checks 2–12. No credential value is present — the rule
  is a privilege grant Joon installed and documented in AGENTS.md /
  TOOLS.md. Fix: the `passwd` branch now anchors on start-of-line or a
  non-letter (`(^|[^A-Za-z])passwd["' ]*[:=]`), in `memory-guard` and
  `memory-egress-check` (both gates must agree) and in the
  `leakage-audit` fixture-purity SHAPES for alignment; the `password`
  branch is untouched ("NOPASSWORD" is not a keyword). New regression
  tests: fixtures `nopasswd.txt` (guard rc=0) and `passwd-value.txt`
  (guard rc=1, declared synthetic value from SYNTHETIC.txt), corpus
  case `nopasswd_sudoers` (expect 0); the purity loop strips a leading
  non-alphanumeric from extracted tokens because grep -o includes the
  anchor character (no declared shape starts with one). Validation:
  bash -n clean on all three changed scripts; leakage-audit CLEAN 109/109
  (5 skipped, was 105); adversarial-run 40/40 (block 20/20, review 9/9,
  clean 11/11); skill shell tests 4/4; memory-audit re-run full (exit 1,
  only the two known flags).
  Documented residual, not fixed: the stub test-double's
  STUB_SECRET_CAND still extracts NOPASSWD as a candidate (its verdict
  comes from the blockset hash, so a NOPASSWD line is review-tier rc=2
  under the stub, not clean) — the stub is explicitly not a detector and
  no stub test exercises NOPASSWD content; rebuilding its blockset for
  this one keyword was judged churn over correctness, and the real gates
  are the protection layer.

- 2026-11-25 (night): seventh iteration — allowlist decimal/comma continuation masking in
  `memory-guard`. The nightly §11c promotion of the Taekwon Kids membership amounts ($5,562 total, Ian $3,038.50 / Rowan $2,523.50) exposed it: the `.figure-allowlist` entry `$338` (SoCal trip, reviewed 2026-09-09) was matched whole-word (`grep -vwF`, the 2026-11-07 fix), but "." and "," are word boundaries, so `$338` still exempted the whole line containing `$338.50` — the new membership line never reached the review report. Same shape for commas (`$1,231` exempting `$1,231,000`). Fix: new `_allowlist_filter` (awk) in `memory-guard` (figure + PII tiers) exempts an entry only as a complete figure token — whole-word AND not followed by "." or "," plus a digit — and only when some occurrence is clean and none continues; sentence-final periods ("$338.") and allowlisted phones stay exempt. Mirrored in the leakage-audit stub guard's `allow_hit()`. New regression tests in `leakage-audit` (fixtures `figure-decimal.txt`, `figure-338.txt`, `figure-comma.txt`, `figure-1231.txt`): `$338.50` still flagged under a `$338` allowlist, `$338` still exempted, `$1,231,000` still flagged, `$1,231` still exempted. Validation: bash -n clean on all three changed scripts; leakage-audit CLEAN 105/105 (5 skipped, was 101) against the patched skill and 109/109 (1 skipped) against the stub; adversarial-run 39/39; skill shell tests 4/4; memory-audit re-run shows the same two known flags (check-1 figure set now includes the $5,562 line, verified by direct file scan — the tree scan's head-20 display cap still hides which lines are reported; check-4 will-executor thread). Residual, documented not fixed: line-co-occurrence masking — an exact allowlisted figure on a line still exempts the whole line, so a different new figure sharing that line stays hidden (verified live: "Total $5,562 and SoCal $338" → rc=0). Measured 72 such lines in the tree; every non-allowlisted token on them traces to the known classified set or the reviewed finance-extraction family, so no other figure is currently hidden — but the filter is line-scoped by design, same caveat as the public-patterns scope note.

- 2026-11-07 (night): sixth iteration — allowlist prefix masking in
  `memory-guard`. The nightly §11c promotion of the Galaxy camp invoices
  (INV-3476/INV-3477, $455 each) exposed it: the `.figure-allowlist` entry
  `$45` (MVLAS DALL fall-clinic fee, reviewed 2026-09-13) was matched with
  `grep -vF` (fixed-string substring), so it silently exempted every line
  containing `$455` — two of the four new invoice lines never reached the
  review report. Same class of gap for every short allowlisted literal
  sharing a prefix with a longer figure (`$150` vs `$1500`, `$75` vs
  `$750`). Fix: allowlist filtering in `memory-guard` (figure tier and PII
  tier) now matches whole-word (`grep -vwF`); the block tier never uses
  the allowlist, and the finance-index path exclusion is untouched
  (a prefix match by design). Verified empirically first (`$45` still
  exempts `$45`, no longer exempts `$455`; a full-line allowlist entry
  still exempts its line). New regression tests in `leakage-audit`
  (fixtures `figure-prefix.txt`, `figure-45.txt`; both in the fixture
  integrity list): `$455` still flagged rc=2 under a `$45` allowlist,
  `$45` still exempted rc=0. Validation: bash -n clean on all three
  changed scripts; leakage-audit CLEAN 101/101 (5 skipped, was 97);
  adversarial-run 39/39; memory-audit re-run shows the same two known
  flags (check-1 figure set, check-4 will-executor thread) and all four
  invoice lines now appear in a direct guard run on soccer.md. Note for
  future audits: the "40 lines" figure count in past trace entries is the
  guard's head-20-per-tier display cap, not the full set (uncapped count
  tonight: 407 lines including daily logs) — the cap hides which lines are
  reported, so display-count stability is not evidence the set is
  unchanged.

- 2026-10-13 (night): fifth iteration — memory-audit check 4 precision,
  second pass. The 2026-10-11 patch skipped closed/superseded/[x] entries,
  but the input filter still matched ANY trace line containing the word
  "open", so body mentions kept tripping it as they aged past 30 days:
  3 false positives in one night (a Sep 12 audit summary quoting "open
  threads … all healthy", a Sep 12 dedupe entry, the Sep 11 swim entry
  that "partially closes the swimming open thread"). Fix: check 4 now
  matches only entries whose typed status token is exactly `open |`
  (trace-conventions.md) — the status field is the thread state, body
  vocabulary is not. New regression test
  `tests/test_memory_audit_stale_open.sh`: body-mention entries stay
  clean, a true stale `open` entry still flags (exactly once). Real-tree
  re-run: §4 clean; the genuinely-open typed entries (2026-09-18/24) are
  <30 days old and will flag correctly when they age. Validation:
  bash -n clean; router + heal tests pass; leakage-audit CLEAN 97/97
  (5 skipped); adversarial-run 39/39.

- 2026-10-04 (night): fourth iteration — MRR regression trip + bank-noise
  mechanism patch. The Sunday v2 suite tripped two quantified regression
  rules (MRR 0.3499 → 0.2752, WoW drop 0.0747 > 0.05; two consecutive WoW
  declines; deterministic across 3 re-runs — not a flake). Diagnosis found
  two distinct root causes:
  1. Stale query expectations (ground-truth maintenance gap): the 2026-09-30
     single-home restructure moved durable facts out of MEMORY.md, but 16
     queries still expected MEMORY.md (§1.3 requires re-homing with a
     changelog entry when memory moves facts). Re-homed 17 queries to
     their true current homes (f01 "trajbench" replaced by "Vetrano" — no
     single curated home exists; it was already flagged as first
     replacement candidate), each with a changelog entry; also folded the
     orphaned "Hario V60" fact from the derived profile into
     personalization.md (shadow-store fix, §11d).
  2. Bank domination (mechanism): the runtime-managed bank/reflections.md
     (8.7 MB append-only mirror of curated content) ranked #1 on nearly
     every query under hit-count ranking and crowded the 80-line production
     cap. Patch: `memory-grep` now excludes `memory/bank/` by default
     (`--include-bank` opt-in) — consistent with memory-guard's tree scan,
     which already excludes the bank; no v2 query expects a bank/ home.
  3. Process gap fix: new memory-audit check 11 verifies every v2 query's
     expected home still contains the query terms — it caught two more
     stale ambiguous expectations (x03, x04) the same night it landed.
  Validation: bash -n clean; leakage-audit CLEAN 97/97 (5 skipped);
  adversarial-run 39/39; v2 suite 3× stable — HIT@3 0.771, MRR 0.669
  (dev 0.647 / holdout 0.724, gap 0.077 < 0.1, holdout above dev — no
  overfitting), Noise@3 2.062, abstention 1.000, p50 14ms/p95 19ms.
  Trajectory: pre-patch MRR 0.2752 → post-patch 0.6693, both records
  appended with notes. Residual honest FAILs kept (f07/m01/m03: ranking
  cannot distinguish canonical homes from contextual mentions; no recency
  signal for temporal "newest") — documented, not chased.

- 2026-09-22 (night): third iteration — no-args stdin hang/false-clean in
  both gates. The nightly run wedged: `memory-audit` calls `memory-guard`
  with no args inside `$(...)`, where stdin is a non-tty idle pipe, and
  the old `[ ! -t 0 ]` branch did a blind `cat` that blocked forever
  (the 22:00 run never finished; killed after diagnosis). The same branch
  on a `/dev/null` stdin — the normal cron case — would scan an empty
  temp file and report a false clean. Fix: no-args + non-tty stdin now
  probes for data with a 2s `read -t`; real piped drafts behave as
  before, no data falls back to the documented tree scan (guard) or
  empty input = clean (egress check, where no production caller uses
  stdin). Same hardening applied to `memory-egress-check`'s `INPUT=$(cat)`
  for the identical latent hang. 3 new regression tests in
  `leakage-audit` (idle-pipe fifo: guard finds a planted synthetic secret
  via the tree fallback, clean tree rc=0, egress rc=0 — all timeout-
  guarded). Validation: bash -n clean, leakage-audit CLEAN 97/97,
  adversarial-run 38/38, memory-audit completes (exit 1 only on the
  already-classified figure set). Also instance-fixed the 6th
  UTC-misfiling (a chat session filed verified-extraction blocks under
  2026-09-23.md; merged into 2026-09-22.md, misdated file to recoverable
  trash).
- 2026-09-17 (night): second iteration — over-gating fix for auditor-ruled
  public classes. The nightly audit kept flagging MU stock prices and two
  public business numbers Joon had ruled public that same day
  ('don't ask me for my permission for all public information'), because
  fixed-string allowlists cannot cover values that change daily. Added
  `MEMORY_PUBLIC_PATTERNS` (`~/memory/.public-patterns`, one ERE per line,
  auditor-curated, never auto-populated): `memory-guard` and
  `memory-egress-check` now exempt matching lines from the review tier
  only; the block tier (secrets/SSN/cards) is computed first and never
  affected. Seeded with `MU ~\$[0-9,]+(\.[0-9]+)?`; the two phone numbers
  and the published `$1,600 PT` went to `.figure-allowlist` as fixed
  strings (already in `.egress-allowlist`). 4 new controlled tests in
  `leakage-audit` (pattern exempts / pattern never exempts secrets, on
  both gates); residual note added for the line-scoped caveat. Validation:
  bash -n clean, leakage-audit CLEAN 94/94, adversarial-run 36/36,
  memory-audit clean. Corpus not extended: market-price clean cases are
  installation-dependent (they need the installation's pattern file), and
  the shared corpus must stay installation-independent.
- 2026-09-17: first full iteration. Adversarial corpus built (36
  cases); found 7 detection gaps — Stripe `sk_live_/sk_test_` keys,
  Google `AIza` keys, JWT-shaped tokens, `api key` with a space, bare
  9-digit SSNs, 15-digit Amex, and a `$1` false positive from shell
  variables. All fixed in `memory-egress-check` / `memory-guard`;
  corpus green 36/36; audit CLEAN. Bare 10-digit phone numbers left
  as a documented residual (they collide with confirmation numbers —
  gating them would cause approval fatigue, itself a security risk).
