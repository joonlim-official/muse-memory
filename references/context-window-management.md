# Context-window management — a personal-memory-system module

Part of the personal memory system skill (root `SKILL.md` §7):
the durable store governs what is kept; this module governs what
memory occupies the live context window and for how long.

Memory is not only what is stored and retrieved; it is also what
occupies the live context window and for how long. Loaded
memory/context that turns out irrelevant to the current scope
should be summarized and taken out of the window. This skill
extends index-first retrieval discipline (read the index, load
1-3 pointed files, curated pages outrank daily logs) from
load-time routing to whole-lifecycle relevance: gate before
load, verdict after load, stub/evict when scope passes.

## Honest bound

An agent generally cannot evict tokens already in the runtime
window; only runtime compaction or succession to a fresh session
drops them. Controllable layers: (1) relevance gate before load,
(2) summarize-and-stub after load so checkpoints/successors carry
a one-line stub + pointer, never the raw block, (3) wasted-token
measurement, (4) a runtime per-block eviction feature (agent
marks blocks evictable, runtime swaps in stub + pointer,
recall-on-demand rehydrates) where the platform supports it.

Measured motivation (one real deployment, token estimates):
fresh sessions started near 84k tokens before any work; one
session grew 84,395 -> 183,397 in a night of mostly mechanical
turns, an estimated 25-40k of it blocks irrelevant after their
turn (full registry listings, repeated memory claim bodies). An
uncapped mechanical handoff turn cost +26,333 tokens; capped,
the same turn type budgets <=8k.

## When to invoke

- Substantive turn start; periodically during long tasks; after
  any huge tool output.
- Any handoff/succession between sessions or chats.
- Context-budget warning bands (example deployment: warn at
  135k, prepare handoff at 175k, hard freeze at 200k against a
  272k compaction trigger; tune to your runtime).
- Scope change mid-task: re-declare scope, re-verdict blocks.

## Procedure

1. **Declare scope** in one line before loading: task, entities,
   time window. No scope, no load.
2. **Relevance gate before load.** Index-pointer first; load only
   scope-matching files/claims. Mechanical turns (status checks,
   handoffs, receipts): smallest useful search (one query, few
   results), small list limits, checkpoint-only resume probes,
   targeted reads instead of full listings. Substantive turns
   keep full search, still scope-gated.
3. **Post-load verdict per block:** `relevant` (keep, use),
   `stub` (summarize, carry stub only), `evict` (irrelevant to
   scope; stub + never re-load/re-quote without a new scope
   match).
4. **Stub format** (one line):
   `STUB <date> <scope>: <one-line summary> -> <source pointer> [sha256:<prefix>]`
5. **Summarize-and-evict.** Checkpoints carry stubs only, never
   raw evicted blocks. At the first warning band, write a rolling
   checkpoint; at the second, finish the atomic step and prepare
   handoff; at the hard band, freeze, checkpoint, and hand off
   to a fresh session that resumes from the checkpoint alone.
   Succession is the eviction mechanism until the runtime
   supports per-block eviction.
6. **Measure.** Record tool outputs per mechanical turn as
   `{tool, chars, relevant, scope}`; report wasted tokens
   (relevant=false share) and eviction candidates, tokens/turn
   against budget. Estimates labeled (e.g. structured chars/2.6).

## Rules

- Dispatched/accepted is not progress; shipped needs evidence.
- Never re-load an evicted block unless scope re-matches; cite
  the stub pointer instead.
- Keep checkpoint discipline at warning bands even with a high
  hard limit; quality degrades before the window fills.

## Adoption: use it every substantive turn

This module is standing procedure for all sessions, not an
occasional cleanup. Turn-start checklist:

1. Declare scope in one line.
2. Check context band; note headroom to the next warning band.
3. Gate every load against scope; smallest useful search first.
4. Verdict blocks as they land; stub/evict immediately, not at
   compaction time.
5. End mechanical turns with a wasted-token audit record.

Validation that it is actually used (numbers, reviewed on a set
cadence, e.g. daily board):
- Wasted est tokens per mechanical turn trending down toward 0;
  capped mechanical turn <=8k est tokens.
- Succession frequency per track per day trending down (example
  baseline: 14 sessions / 7 hard freezes in one day on one track;
  target roughly half after adoption + raised budget).
- Zero re-loads of evicted blocks without a scope re-match;
  checkpoints contain stubs, not raw blocks (spot-check).
- Quality flags in the high-context zone tracked separately;
  efficiency never trades away correctness.
