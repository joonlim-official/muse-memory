# Passphrase gate — status and mechanics

> Versioned reference copy of the voice-call passphrase gate's mechanics.
> Live scripts run only on the owner's local machine (`~/.mochi/`: `passphrase_common.py`,
> `verify_passphrase.py`, `set_passphrase.py`); cloud entry is
> `~/workspace/bin/check-passphrase` / `set-passphrase`. The scrypt hash
> itself never leaves the local machine and never enters any repo. Keep this file
> in sync with the local-machine scripts when the normalize rule or KDF params change.

## Status: WORKING — re-enrolled and verified end to end (2026-11-27 ~5:00 PM PT)
- Re-enrolled from the owner's spoken phrase on the voice call, using the new
  `set_passphrase.py` (hashes the normalized form).
- Verified all three ways, each candidate passed privately via stdin:
  spoken form → OK; typed no-space form → OK; wrong value → NO.
- Earlier failure (same day ~4:57 PM): the first enrollment hashed a
  different string than the passphrase the owner gave, so the live test failed.
  That hash has been replaced; the old failure is superseded, not current.
- One fix applied during re-enrollment: scrypt n=32768 exceeded OpenSSL's
  default memory cap, so enrollment uses n=16384, r=8, p=1 (still a solid
  cost). The verifier reads params from the JSON, so it follows whatever
  enrollment stored.

## Architecture — built as a system (2026-11-27)
- **One stable interface.** `~/workspace/bin/check-passphrase`: candidate
  on stdin (one line) → `OK` or `NO` on stdout, exit 0/1. Nothing else
  calls the local machine directly; every call site uses this command.
  `~/workspace/bin/set-passphrase` is the matching enrollment entry
  (stdin → `STORED`).
- **One shared implementation.** On the local machine, `~/.mochi/passphrase_common.py`
  holds normalize/derive/verify/enroll; `verify_passphrase.py` and
  `set_passphrase.py` are thin wrappers importing it. A normalization or
  KDF change lands in exactly one place and can never drift between
  enroll and verify (the Nov 27 morning failure was that drift class).
  Verified end to end after the refactor: wrong → NO, spoken → OK,
  typed form → OK (through the cloud wrappers).
- **Swap point for a native solution.** When Meta ships native voice-call
  verification (on-device speaker embedding / platform signal), replace
  the `ssh` line inside `~/workspace/bin/check-passphrase` (and the
  matching line in `set-passphrase`) with a call to that provider,
  keeping the same stdin-in / OK-NO-out contract. No other call site
  changes. A native provider must: take the candidate (or audio/
  embedding) without persisting plaintext, return a per-call verdict,
  and scope verification to the call — the same rules the passphrase
  provider follows. The passphrase provider then becomes the fallback,
  not a second gate.

## Storage (local machine only, nothing in cloud/memory)
- Hash file: `~/.mochi/passphrase.json` (mode 600,
  directory `~/.mochi/` mode 700). Scrypt params + base64 salt + base64
  hash. No plaintext anywhere.
- Verifier: `~/.mochi/verify_passphrase.py` (mode 700).
  Reads candidate from stdin, prints only `OK` or `NO`, exits 0/1.
  Normalizes spoken candidates before comparing: case, whitespace,
  AND punctuation are ignored (2026-11-27 fix: a spoken "sample phrase." was false-rejected on its trailing period, so normalize now strips
  all non-alphanumeric characters), because speech transcription always
  adds spaces, capitalization, and sentence punctuation.
  Enrollment (`set_passphrase.py`) applies the identical normalization,
  so spoken and typed forms verify the same.
- Run from cloud: pipe candidate via stdin through SSH, never on a
  command line (avoids shell history / process lists).
  Fast path (2026-11-27): `~/workspace/bin/check-passphrase` — same
  verifier, but over a multiplexed SSH connection (ControlMaster auto,
  ControlPersist 600s). Measured: first check in a window ~1.36s (opens
  the connection), repeat checks ~0.33–0.39s (was ~1.4s every time).
  Socket: `~/.ssh/cm-<user>@<host>:22`. If a
  check ever errors on the socket, delete `~/.ssh/cm-*` and
  retry.

## Rules (agreed with the owner, 2026-11-27)
- Gates disclosure of sensitive info on voice calls (money figures,
  contact details, kids' whereabouts/schedules). Public info and everyday
  help never trigger it. It only gates disclosure; sends and purchases
  still need their usual approval.
- A correct answer covers that whole call. A wrong answer gets no hints.
  After two wrong tries, stop asking for that call.
- The passphrase value itself is NEVER written in memory, logs, or chat
  beyond the owner's own messages (which they were asked to delete).
