"""Shared base64 decode-rescan core (Gemini F5-A).

Identical bytes in muse-memory, muse-workspace-kit,
muse-leakage-guard, and the guard stub skill; parity tests pin
byte identity + verdicts. Decoded content is never returned.
"""
from __future__ import annotations

import base64
import binascii
import re

# --- Base64 decode-rescan (F5 parity spec) ---------------------------
# Single shared module, identical bytes at lib/b64_rescan.py in
# muse-memory, muse-workspace-kit, muse-leakage-guard, and its
# stub skill (Gemini F5-A); scanners import it, never copy it.
# The shared fixture
# base64-parity.jsonl (identical bytes in all three repos) pins the
# same verdicts. A base64-encoded secret otherwise passes every
# plaintext pattern. Candidates: (a) tokens of >=12 base64 chars,
# (b) split sequences of >=4-char chunks separated by runs of
# spaces/tabs ([ \t]+; plus drop-first/drop-last variants, so a
# label word fused into the sequence cannot blind the scan),
# (c) wrapped blocks of >=2 consecutive pure-base64 lines joined
# (same drop variants for a header/footer word line). Standard and
# URL-safe alphabets,
# padding optional; only canonical encodings (re-encode equals the
# candidate) are rescanned, so prose words and digests decode to
# gibberish that matches nothing and stay clean. Recursion depth
# <= 3 (nested encodings); deeper nesting is a documented residual,
# as are split sequences joined by hyphens, dots, or per-chunk
# quotes (only space/tab runs and newlines join chunks; a quoted
# whole sequence still scans, its inner separators are spaces).
# Bounds: candidate <= 1M chars, <= 10000 candidates and <= 8MB
# decoded per scan, so a hostile payload cannot make the gate hang.
_B64_TOKEN_RE = re.compile(r"[A-Za-z0-9+/_-]{12,}={0,2}")
_B64_LINE_RE = re.compile(r"^[A-Za-z0-9+/_-]{4,}={0,2}$")
_B64_SPLIT_RE = re.compile(r"[A-Za-z0-9+/_-]{4,}={0,2}(?:[ \t]+[A-Za-z0-9+/_-]{4,}={0,2})+")
_B64_MAX_DEPTH = 3
_B64_MAX_CANDIDATE_CHARS = 1_000_000
_B64_MAX_CANDIDATES = 10_000
_B64_MAX_DECODED_BYTES = 8_000_000


def _b64_candidates(text, skip_marker=None):
    seen = {}
    def add(cand):
        if 12 <= len(cand) <= _B64_MAX_CANDIDATE_CHARS:
            seen.setdefault(cand)
    block = []
    def flush_block():
        if len(block) >= 2:
            add("".join(block))
            add("".join(block[1:]))
            add("".join(block[:-1]))
            if len(block) >= 4:
                add("".join(block[1:-1]))
    for line in text.splitlines() + [""]:
        if skip_marker and skip_marker in line:
            flush_block(); block = []
            continue
        stripped = line.strip()
        if _B64_LINE_RE.match(stripped):
            block.append(stripped)
        else:
            flush_block(); block = []
        for cand in _B64_TOKEN_RE.findall(line):
            add(cand)
        for seq in _B64_SPLIT_RE.findall(line):
            chunks = re.split(r"[ \t]+", seq)
            if sum(len(c) for c in chunks) < 12:
                continue
            add("".join(chunks))
            if len(chunks) >= 3:
                add("".join(chunks[1:]))
                add("".join(chunks[:-1]))
            if len(chunks) >= 4:
                add("".join(chunks[1:-1]))
    return list(seen)[:_B64_MAX_CANDIDATES]


def _b64_decode(candidate):
    core = candidate.rstrip("=")
    if len(core) % 4 == 1:
        return None
    padded = core + "=" * (-len(core) % 4)
    try:
        decoded = base64.b64decode(
            padded.translate(str.maketrans("-_", "+/")), validate=True)
    except (binascii.Error, ValueError):
        return None
    if core not in (base64.b64encode(decoded).decode("ascii").rstrip("="),
                    base64.urlsafe_b64encode(decoded).decode("ascii").rstrip("=")):
        return None
    return decoded


def _b64_views(raw):
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = None
    if text is not None and b"\x00" not in raw:
        return [text]
    views = [raw.decode("latin-1"),
             raw.replace(b"\x00", b"").decode("latin-1")]
    for codec in ("utf-32", "utf-16", "utf-32-le", "utf-32-be",
                  "utf-16-le", "utf-16-be"):
        views.append(raw.decode(codec, errors="replace"))
    return views


def _b64_rescan(text, classify, skip_marker=None):
    """Labels from classify(decoded_text) over every base64 candidate
    in text, recursing into decoded content to depth _B64_MAX_DEPTH.
    classify returns an iterable of labels; decoded content itself
    is never returned or printed."""
    labels = set()
    budget = [_B64_MAX_DECODED_BYTES]
    done = set()
    def walk(current, depth):
        if depth > _B64_MAX_DEPTH or budget[0] <= 0:
            return
        for cand in _b64_candidates(current, skip_marker):
            if budget[0] <= 0:
                return
            if cand in done:
                continue
            done.add(cand)
            decoded = _b64_decode(cand)
            if decoded is None:
                continue
            budget[0] -= len(decoded)
            for view in _b64_views(decoded):
                labels.update(classify(view))
                walk(view, depth + 1)
    walk(text, 1)
    return labels


# Public names; underscore aliases keep scanner call sites stable.
candidates = _b64_candidates
decode = _b64_decode
views = _b64_views
rescan = _b64_rescan
