# muse-memory

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Give your AI assistant a memory that compounds.**

Plain markdown files, a strict routing discipline, and an append-only temporal trace. Every fact has exactly one home, every change cites its source, and history is superseded — never deleted. Your assistant remembers what matters, and can always show how it knows.

Chat transcripts are a junk drawer. Vector stores are a black box. This is the third path: memory as files you own — readable with `grep`, correctable with an editor, auditable end to end.

## Key use cases

**Recall with provenance.** "What did we decide about the home gym?" — "You ruled out the garage in March; the decision landed on the spare room, superseding the garage plan on 2026-03-14 (source: the planning thread)." No invented confidence. The answer carries its evidence. *(Synthetic example.)*

**Plans change without losing history.** A trip moves from April to October. The April plan is marked superseded, with a pointer to the new one — never silently overwritten. The assistant never quotes the dead plan, and "didn't we say April?" has a complete answer in the trace. Contradictions stay visible, and resolvable.

**Stale items expire on their own.** Entries carry `valid_until` dates. The scheduled audit expires what has passed and closes the thread. Nobody has to remember to clean up.

**Secrets are stopped at the write.** `memory-guard` scans every write before it lands: matched secret patterns hard-block — an API key pasted into chat never reaches a file — and financial figures flag for human review, never silently kept, never auto-deleted.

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

Three disciplines keep it honest:

- **Write** — the default is *not* to write. A write must be durable (matter in 30+ days), sourced, and single-homed. `memory-guard` scans every write: secrets hard-block; figures flag for review.
- **Read** — index first, at most 1–3 pages, nothing surfaced rather than noise. Facts older than ~90 days are re-verified or labeled stale.
- **Quality** — a scheduled audit (`bin/memory-audit`) runs expiry, surfaces stale threads, and checks duplication drift. Mechanical fixes apply automatically; judgment calls go to the human.

## Privacy architecture

Memory lives on the user's machine; this repo ships only the system and blank templates. Outbound sends through shimmed messaging CLIs pass the egress gate (`bin/egress-gate` over the `bin/memory-egress-check` detector, enforced by the PATH shims in `bin/shims/`) — secrets block (exit 1); figures and contact details require explicit approval (exit 2); base64-encoded payloads (inline, split, wrapped, nested to depth 3) are decoded and rescanned with the same tiers, so encoding does not evade the gate — and the brief gate (`bin/brief-gate`) applies the same check to subagent briefs before they are spawned. Unshimmed tools and browser sessions remain outside shim coverage. The companion skill [muse-leakage-guard](https://github.com/joonlim-official/muse-leakage-guard) red-teams these controls: a protection nobody re-tests is a protection nobody has.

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

- **Notion two-way sync** (`bin/memory-notion-sync`) — Notion hosts an editable page tree; markdown stays canonical; simultaneous edits become preserved conflicts, never overwrites. Stdlib-only Python, fully tested against a fake transport.
- **Context-window management** (`references/context-window-management.md`, SKILL.md §7) — relevance-scoped memory loading and summarize-and-evict for the live context window: declare scope, gate loads, verdict blocks relevant/stub/evict, measure wasted tokens. Memory governs what occupies the window, not only what is stored.
- **Feed personalization** — grounds the assistant's feed prompt in the durable profile and interests, so every post states concretely why it matters to the user. Playbook: `references/feed-personalization.md`.

## Layout

```text
SKILL.md       the system — setup, read/write discipline, operating rules
references/    layout & routing · trace conventions · privacy · cron templates · notion sync
assets/        starter templates for every page type (blank — no personal data)
bin/           init-memory · memory-grep · memory-guard · memory-egress-check ·
               egress-gate · brief-gate · memory-audit · memory-retrieval-test ·
               memory-notion-sync · memory-graph · memory-trace-rotate · shims/
```

## License

[MIT](LICENSE) — use it, fork it, teach your assistant with it.
