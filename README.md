# muse-memory

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Give your AI assistant a memory that compounds.**

Plain markdown files, a strict routing discipline, and an append-only temporal trace. Every fact has exactly one home, every change cites its source, and history is superseded — never deleted. Your assistant remembers what matters, and can always show how it knows.

Chat transcripts are a junk drawer. Vector stores are a black box. This is the third path: memory as files you own — readable with `grep`, correctable with an editor, auditable end to end.

## Key use cases

**Recall with provenance.** "What did we decide about the home gym?" — "You ruled out the garage in March; the decision landed on the spare room, superseding the garage plan on 2026-03-14 (source: the planning thread)." No invented confidence. The answer carries its evidence. *(Synthetic example.)*

**Plans change without losing history.** A trip moves from April to October. The April plan is marked superseded, with a pointer to the new one — never silently overwritten. The assistant never quotes the dead plan, and "didn't we say April?" has a complete answer in the trace. Contradictions stay visible, and resolvable.

**Stale items expire on their own.** Entries carry `valid_until` dates. The scheduled audit expires what has passed and closes the thread. Nobody has to remember to clean up.

**Secrets are stopped at the write.** The write discipline runs `memory-guard` before content lands: matched secret patterns hard-block and financial figures flag for human review, never silently kept, never auto-deleted. This is a discipline the operating agent follows (backed by the scheduled audit re-scanning the tree), not a filesystem hook — a write that bypasses the agent bypasses the guard.

## Architecture

```text
  collect                     organize                      recall
┌─────────┐   route by kind  ┌───────────────────┐  index-first  ┌─────────┐
│ daily   │ ───────────────▶ │ MEMORY.md (router) │ ────────────▶ │ answer  │
│ job +   │   trace every    │ people/  groups/   │  ≤3 pages     │ with    │
│ watcher │   change         │ topics/  locations/│  verify stale │ source  │
└─────────┘                  │ meetings/  …       │               └─────────┘
                             │ trace/ (append-only)│
                             └───────────────────┘
```

Memory is organized by **entity**, not by date — one page per person, group, topic, place, meeting, activity, or interest, accumulating over time. Each directory's index is the map; retrieval loads only the 1–3 pages in play.

| Store | Holds |
|---|---|
| `MEMORY.md` | Curated long-term facts — only what lasts |
| `personalization.md` | Distilled habits and patterns |
| `people/` · `groups/` | One page per person / community |
| `topics/` · `interests/` | Tracked subjects; interests earn a page only with repeated evidence |
| `locations/` · `meetings/` · `activities/` | Places; significant meetings; solo memos and recordings |
| `trace/` | Append-only temporal log — what changed, when, why, sourced |
| Daily logs | Day-to-day detail that did not make the curated cut |

Full design, including what is proven and what is not: [ARCHITECTURE.md](ARCHITECTURE.md).

Three disciplines keep it honest:

- **Write** — the default is *not* to write. A write must be durable (matter in 30+ days), sourced, and single-homed. the write path runs `memory-guard` first: secrets hard-block; figures flag for review.
- **Read** — index first, at most 1–3 pages, nothing surfaced rather than noise. Facts older than ~90 days are re-verified or labeled stale.
- **Quality** — a scheduled audit (`bin/memory-audit`) runs expiry, surfaces stale threads, and checks duplication drift. Mechanical fixes apply automatically; judgment calls go to the human.

## Privacy architecture

Memory lives on the user's machine; this repo ships only the system and blank templates. Outbound sends through shimmed messaging CLIs pass the egress gate (`bin/egress-gate` over the `bin/memory-egress-check` detector, enforced by the PATH shims in `bin/shims/`) — secrets block (exit 1); figures and contact details require explicit approval (exit 2); unscannable content is an error, never approvable (exit 3) — and the brief gate (`bin/brief-gate`) applies the same pattern check to subagent briefs before they are spawned (it catches gated patterns; judging whether pattern-free context belongs in a brief remains the author's call). Unshimmed tools and browser sessions remain outside shim coverage. The companion skill [muse-leakage-guard](https://github.com/joonlim-official/muse-leakage-guard) red-teams these controls: a protection nobody re-tests is a protection nobody has.

## Self-improvement

A nightly evaluation classifies every finding as an *instance* problem (fix the data) or a *system* problem (fix the skill). System fixes are patched, re-validated, and reported. The loop closes when a night goes clean because the system improved — not because symptoms were hand-fixed again.

## Quickstart

```bash
git clone https://github.com/joonlim-official/muse-memory.git
cd muse-memory
./bin/init-memory   # create the skeleton — never overwrites existing files
```

Fill in `MEMORY.md` and `personalization.md`, then schedule the daily collect job and the nightly evaluation (templates in `references/cron-templates.md`). Requirements: `bash`, `git`, `python3` (stdlib only); `ripgrep` optional. The conventions are plain text — any agent that reads markdown and runs shell commands can operate them.

## Optional components

- **Notion two-way sync** (`bin/memory-notion-sync`) — Notion hosts an editable page tree; markdown stays canonical; simultaneous edits become preserved conflicts, never overwrites. Stdlib-only Python; the reconciliation engine is tested against a fake transport (69 tests) — the real API transport shares the interface but is not exercised by the suite. Talks to Notion's cloud API only when enabled with the user's own credentials.
- **Personal Context Graph** (`bin/memory-graph`) — a local SQLite + FTS5 index that can assemble context across signal streams (timeline, memory pages, voice notes, mail, chat, purchases, photo events, calendar). Covered by synthetic tests with the local embedding backend; the CLI and the cloud embedding backend are untested, and no live-deployment freshness is claimed. Backend selection defaults to `auto`: local unless `GEMINI_API_KEY` is in the environment, in which case embedding sends node text to the cloud API — pass `--backend local` to keep it on the machine. Scope stated plainly in [ARCHITECTURE.md](ARCHITECTURE.md).
- **Feed personalization** — grounds the assistant's feed prompt in the durable profile and interests, so every post states concretely why it matters to the user. Playbook: `references/feed-personalization.md`.

## Measured

As of 2026-12-14: ~6,100 lines across `bin/` + `lib/`, Python 3 standard library only, zero third-party dependencies in the shipped code (the notion-sync test suite additionally needs `pytest` to run). The test suite runs **92 checks, all passing, in about five seconds** — 69 notion-sync reconciliation tests, 17 context-graph tests, 6 shell suites (audit, trace rotation, places index, egress gate exit codes) — with no credentials, no network, and no live store; every suite builds fixtures in temp directories. What the suite does not prove is listed in [ARCHITECTURE.md](ARCHITECTURE.md#validation).

## Layout

```text
SKILL.md         the system — setup, read/write discipline, operating rules
ARCHITECTURE.md  how the pieces fit; proven vs unproven, stated plainly
references/      layout & routing · trace conventions · privacy · cron templates · notion sync
assets/          starter templates for every page type (blank — no personal data)
bin/             init-memory · memory-grep · memory-guard · memory-egress-check ·
                 egress-gate · brief-gate · memory-audit · memory-retrieval-test ·
                 memory-notion-sync · memory-graph · memory-trace-rotate · shims/
lib/             notion_sync/ (reconciliation engine) · context_graph/ (SQLite graph)
tests/           92 checks; temp-dir fixtures only, no credentials or network
```

## License

[MIT](LICENSE) — use it, fork it, teach your assistant with it.
