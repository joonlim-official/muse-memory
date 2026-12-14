# Architecture

muse-memory is a personal memory system for AI assistants, built as plain
markdown files plus a small set of deterministic tools. This document
describes how the pieces fit. [SKILL.md](SKILL.md) is the operating
manual; `references/` holds the detailed conventions.

## Why files

The memory lives on the user's own machine as markdown, not in a vendor's
database. That buys three properties no hosted memory offers:

- **Portable across agents.** Any assistant that reads markdown and runs
  shell commands can operate the store — different accounts, different
  agent systems, same memory.
- **Auditable.** Every fact is a line in a file. `grep` finds it, an
  editor fixes it, git versions it. There is no opaque embedding index
  standing between the user and what the assistant believes.
- **Correctable.** When the assistant is wrong, the fix is editing the
  page that owns the fact — and the trace records the correction.

The trade is deliberate: retrieval is index-first reading of a few pages,
not vector search over everything. The store is organized so that is
enough.

## The store

Memory is organized by **entity**, not by date. One page per person,
group, topic, place, meeting, activity, or interest accumulates over
time; each directory carries an `INDEX.md` that maps names and aliases
to pages. `MEMORY.md` is a thin router — identity plus pointers, never a
second copy of facts that live on entity pages. Daily logs hold
day-to-day detail that did not earn a curated home. `trace/` is an
append-only temporal log: what changed, when, why, and the source.
Superseded facts are marked and pointed at their replacement, never
silently overwritten or deleted.

Three disciplines keep the store honest:

- **Write** — the default is not to write. A write must be durable
  (still matters in 30+ days), sourced, and routed to the single file
  that owns it (the single-home rule: every fact lives exactly once).
  Nothing enters memory without the user's approval.
- **Read** — index first, then at most 1–3 pages per turn. Exact
  identifiers go through `bin/memory-grep`; concepts through semantic
  search over the files where the host provides it. Facts older than
  ~90 days are re-verified or labeled stale before they are quoted.
- **Quality** — `bin/memory-audit` runs on a schedule: guard scan,
  trace format, expiry of `valid_until` entries, stale open threads,
  duplication drift, daily-log dating. It is deterministic and
  read-only except for one auto-heal (merging a UTC-misfiled daily log
  into the correct day, recoverably). Judgment calls surface to the
  human; mechanical fixes apply themselves.

A nightly evaluation loop classifies findings as instance problems (fix
the data) or system problems (fix the skill), so the disciplines improve
instead of accumulating hand-fixes. Scheduling templates are in
`references/cron-templates.md`; the loops themselves are run by the
host agent, not by code in this repo.

## Privacy layer

The repo ships the system and blank templates only — never memory
content. Two gates guard the boundary:

- **Write side:** the write discipline runs `bin/memory-guard` before
  content lands; secret-shaped patterns hard-block and financial
  figures flag for human review. This is agent discipline plus a
  scheduled audit re-scan, not a filesystem hook: a write that bypasses
  the agent bypasses the guard. Nothing is silently kept, nothing
  auto-deleted.
- **Send side:** outbound messages through shimmed CLIs (`bin/shims/`
  on `PATH`) pass `bin/egress-gate` over the `bin/memory-egress-check`
  detector. Exit 1 blocks (secrets, ID-shaped numbers); exit 2 requires
  explicit human approval (figures, contact details, denylisted terms);
  exit 0 sends; exit 3 means the content could not be scanned (missing,
  unreadable, unsupported path, usage error) — not a verdict, and never
  approvable: approval overrides review-tier content only, never an
  unscanned file or a block. `bin/brief-gate` applies the same detector
  to subagent task briefs before they are spawned. That catches gated
  patterns in a brief; it cannot judge whether pattern-free context is
  relevant to the task, so need-to-know scoping remains the brief
  author's discipline and the gate is the pattern backstop, not a
  relevance filter. Gate decisions are appended to an audit log, one
  line per decision; usage errors exit before logging, and a log-write
  failure does not change the verdict. Each of those audit-log
  properties is pinned by a synthetic assert in the egress suite.

Coverage is exactly what it says: shimmed tools are gated; unshimmed
tools and browser sessions are outside shim coverage. The companion
[muse-leakage-guard](https://github.com/joonlim-official/muse-leakage-guard)
red-teams these controls with synthetic payloads.

## Optional components

Both are optional and neither changes the canonical store. Two
components in this repo can talk to a cloud service — Notion sync and
the context graph's cloud embedding backend — each scoped below; the
core store and tools make no network calls.

**Notion two-way sync** (`bin/memory-notion-sync`, `lib/notion_sync/`).
Notion hosts an editable page tree mirroring the markdown; markdown
stays canonical. Reconciliation is three-way (base snapshot vs local vs
remote): one-sided changes propagate, simultaneous edits become
preserved conflicts that overwrite neither side, and a page deleted in
Notion never deletes the local file. It talks to Notion's cloud API
only when the user enables it with their own credentials. The engine
is tested against an in-memory fake transport (69 tests); the real API
transport implements the same interface but is not exercised by the
test suite.

**Personal Context Graph** (`bin/memory-graph`, `lib/context_graph/`).
A local SQLite + FTS5 graph that can assemble context across signal
streams — timeline places, memory pages, voice notes, email, chat,
purchases, photo events, calendar events — into one queryable index.
Embeddings are cached by content hash. Backend selection defaults to
`auto`: a zero-dependency local hashed vector, switching to the cloud
embedding API automatically when `GEMINI_API_KEY` is present in the
environment — so on a machine where that key is exported for other
tools, embedding and semantic query send node text to the cloud unless
`--backend local` is passed explicitly. Honest scope: the graph is
covered by synthetic tests (eight-source assembly, secret refusal,
merge/hop/limit semantics, semantic fallback with the local backend).
The `memory-graph` CLI itself and the cloud embedding backend have no
test coverage, and this repo contains no evidence about any particular
live deployment's freshness. Treat it as a designed, unit-tested
component, not a proven production pipeline.

## Locality, scoped

The core system is local: plain files, `bash` + `git` + Python 3
standard library, no third-party packages, no network. Optional paths leave the machine: Notion sync (above, explicit
opt-in); whichever cloud model the host agent itself runs on — the
memory files are read into that model's context when the assistant
answers, which is true of any assistant memory; and the context
graph's cloud embedding backend, which `auto` selection enables
whenever `GEMINI_API_KEY` is in the environment (above). Nothing else
phones home; the tools make no network calls.

## Validation

The test suite is the contract. As of 2026-12-14 it runs 92 checks,
all passing, in about five seconds, with no credentials, no network,
and no live store — every suite builds fixtures in temp directories:

| Suite | Checks | Covers |
|---|---:|---|
| `tests/test_notion_sync.py` | 69 | three-way reconciliation, conflicts, rollback, markdown round-trip, guard-error fail-closed (fake transport) |
| `tests/test_context_graph.py` + `test_context_graph_characterization.py` | 17 | graph assembly, merge/hop/limit semantics, secret refusal, semantic fallback |
| 6 shell suites (`tests/test_*.sh`) | 6 | audit heal/router/stale-open, trace rotation, places index, egress gate exit codes 0/1/2/3 |

The egress characterization suite pins the gate contract on synthetic
payloads — clean, blocked, review-tier, empty, malformed, and
no-trailing-newline inputs; invalid-UTF-8 bytes combined with the
allowlist/public-pattern filters under a pinned UTF-8 locale;
process-substitution/FIFO/stdin paths; that approval never overrides
a block or an unscannable path; the audit-log properties above; and
the brief-gate contract, including its relevance limit. `bin/memory-retrieval-test` separately scores keyword retrieval
against expected homes; semantic retrieval quality is evaluated
qualitatively by the operating agent, not by a test here.

What the suite does **not** prove, stated plainly: the real Notion API
transport, the `memory-graph` CLI, the cloud embedding backend, the
shims' argument parsing (the suite pins the detector, wrapper, guard,
and brief-gate, not the shims' flag handling), and end-to-end behavior
on any specific user's live store. Running the
notion-sync suite needs `pytest`; the shipped code is stdlib-only. Those are
deployment properties, verified in operation or not at all.
