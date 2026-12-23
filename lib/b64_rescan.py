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
# (b) split sequences of base64 chunks separated by runs of
# spaces/tabs ([ \t]+; plus drop-first/drop-last variants, so a
# label word fused into the sequence cannot blind the scan),
# (c) wrapped blocks of >=2 consecutive pure-base64 lines
# (same drop variants for a header/footer word line). A chunk is
# >=4 alphabet chars with optional padding, or a 4-char padded
# quantum (XXX= / XX==); a wrapped/split sequence may end in a
# 2-3 char unpadded tail. Standard and URL-safe alphabets,
# padding optional; only canonical encodings (re-encode equals the
# candidate) are rescanned, so prose words and digests decode to
# gibberish that matches nothing and stay clean.
# Independently-encoded chunks (c98178 residual): when a non-final
# segment carries padding or a non-multiple-of-4 length, or the
# segments mix standard/URL-safe alphabets, joining before decode
# either rejects on interior "=" or shifts 6-bit alignment across
# chunk boundaries, so such sequences are also emitted as a
# "\n"-joined multi-segment candidate and decoded per segment
# (each segment canonical) with the bytes concatenated. The
# joined candidate is still emitted whenever no non-final segment
# carries padding, preserving continuous PEM/MIME wraps.
# No-separator concatenation of independently-encoded padded
# chunks (interior "=" runs in one token, incl. key= prefixes and
# hybrid wrapped/split compound chunks) is likewise segment-decoded.
# Recursion depth
# <= 3 (nested encodings); deeper nesting is a documented residual,
# as are split sequences joined by hyphens, dots, or per-chunk
# quotes (only space/tab runs and newlines join chunks; a quoted
# whole sequence still scans, its inner separators are spaces), and
# unpadded 2-3 char interior chunks (independently-encoded 1-2
# byte chunks with padding stripped are indistinguishable from
# short prose words; padded quanta XXX=/XX== and unpadded >=4-char
# interior chunks are covered, as is a 2-3 char unpadded tail).
# Bounds: candidate <= 1M chars, <= 10000 candidates and <= 8MB
# decoded per scan, so a hostile payload cannot make the gate hang.
_B64_PADDED_ATOM_RE = re.compile(
    r"^(?:[A-Za-z0-9+/_-]{4,}={1,2}|[A-Za-z0-9+/_-]{3}={1,2}|[A-Za-z0-9+/_-]{2}={1,2})$")
_B64_CHUNK_RE = re.compile(
    r"^(?:[A-Za-z0-9+/_-]{4,}={0,2}|[A-Za-z0-9+/_-]{3}={1,2}|[A-Za-z0-9+/_-]{2}={1,2})$")
_B64_TAIL_RE = re.compile(r"^[A-Za-z0-9+/_-]{2,3}$")
_B64_TOKEN_RE = re.compile(r"[A-Za-z0-9+/_-]{12,}={0,2}")
_B64_RUN_RE = re.compile(r"[A-Za-z0-9+/_=-]{12,}")
_B64_SPAN_RE = re.compile(r"[A-Za-z0-9+/_=-]+")
_B64_ATOM_SPLIT_RE = re.compile(r"[A-Za-z0-9+/_-]+={0,2}")
_B64_WS_ONLY_RE = re.compile(r"^[ \t]+$")
_B64_MAX_DEPTH = 3
_B64_MAX_CANDIDATE_CHARS = 1_000_000
_B64_MAX_CANDIDATES = 10_000
_B64_MAX_DECODED_BYTES = 8_000_000


def _b64_needs_seg_decode(segs):
    """True when per-segment decode can differ from joined decode:
    a non-final segment with padding or non-multiple-of-4 length,
    or segments mixing standard and URL-safe alphabets."""
    has_std = has_url = False
    for i, seg in enumerate(segs):
        if i < len(segs) - 1 and ("=" in seg or len(seg) % 4 != 0):
            return True
        if "+" in seg or "/" in seg:
            has_std = True
        if "-" in seg or "_" in seg:
            has_url = True
    return has_std and has_url


def _b64_chunk_atoms(tok):
    """Atoms of one chunk token: a plain chunk, or a compound
    no-separator concatenation of padded atoms plus a final chunk
    or 2-3 char tail. None if the token is not chunk-shaped."""
    # Leading "=" runs are boundary noise (=== attached to the
    # following segment); strip them before atomizing.
    tok = tok.lstrip("=")
    if not tok:
        return None
    # An === run at a segment boundary is one extra "=": collapse
    # it to a normal padding run so atoms stay padded quanta.
    tok = re.sub(r"={3,}", "==", tok)
    atoms = _B64_ATOM_SPLIT_RE.findall(tok)
    if not atoms or "".join(atoms) != tok:
        return None
    for atom in atoms[:-1]:
        if not _B64_PADDED_ATOM_RE.fullmatch(atom):
            return None
    if _B64_CHUNK_RE.fullmatch(atoms[-1]):
        return atoms
    if len(atoms) >= 2 and _B64_TAIL_RE.fullmatch(atoms[-1]):
        return atoms
    return None


def _b64_candidates(text, skip_marker=None):
    seen = {}
    def add(cand, b64_len=None):
        n = len(cand) if b64_len is None else b64_len
        if 12 <= n <= _B64_MAX_CANDIDATE_CHARS:
            seen.setdefault(cand)
    def add_segments(segs):
        total = sum(len(s) for s in segs)
        if not 12 <= total <= _B64_MAX_CANDIDATE_CHARS:
            return
        if all("=" not in s for s in segs[:-1]):
            add("".join(segs), total)
        if len(segs) >= 2 and _b64_needs_seg_decode(segs):
            add("\n".join(segs), total)
    def add_variants(segs):
        if len(segs) < 2:
            return
        add_segments(segs)
        add_segments(segs[1:])
        add_segments(segs[:-1])
        if len(segs) >= 4:
            add_segments(segs[1:-1])
    block = []
    def flush_block():
        if len(block) >= 2:
            add_variants([a for grp in block for a in grp])
    for line in text.splitlines() + [""]:
        if skip_marker and skip_marker in line:
            flush_block(); block = []
            continue
        stripped = line.strip()
        if block and stripped and not stripped.strip("="):
            continue  # standalone "=" line: boundary noise
        line_atoms = _b64_chunk_atoms(stripped)
        if line_atoms is not None:
            block.append(line_atoms)
        elif block and _B64_TAIL_RE.fullmatch(stripped):
            # Short unpadded final quantum (or a prose trailer:
            # the drop-last variant still scans the block alone).
            block.append([stripped])
            flush_block(); block = []
        else:
            flush_block(); block = []
        for cand in _B64_TOKEN_RE.findall(line):
            add(cand)
        # No-separator interior-padding tokens (incl. key= prefixes
        # via drop-first, glued trailers via drop-last, === splits).
        for run in _B64_RUN_RE.findall(line):
            run_atoms = []
            for piece in re.split(r"={3,}", run):
                piece = piece.lstrip("=")
                if not piece:
                    continue
                atoms = _B64_ATOM_SPLIT_RE.findall(piece)
                if "".join(atoms) != piece:
                    continue
                if len(piece) >= 12 and "=" in piece.rstrip("=") \
                        and len(atoms) >= 2:
                    add_variants(atoms)
                run_atoms.extend(atoms)
            # Recombine atoms across === boundaries: one extra "="
            # at a segment boundary must not blind the scan.
            if len(run_atoms) >= 2:
                add_variants(run_atoms)
        # Space/tab-split sequences in one linear pass (incl.
        # compound no-separator chunks flattened to atoms).
        run_groups = []
        prev_end = -1
        for match in _B64_SPAN_RE.finditer(line):
            tok = match.group(0)
            if run_groups and not _B64_WS_ONLY_RE.fullmatch(
                    line[prev_end:match.start()]):
                if len(run_groups) >= 2:
                    add_variants([a for grp in run_groups for a in grp])
                run_groups = []
            if run_groups and not tok.strip("="):
                prev_end = match.end()
                continue  # standalone "=" token: boundary noise
            atoms = _b64_chunk_atoms(tok)
            if atoms is not None:
                run_groups.append(atoms)
                prev_end = match.end()
            elif run_groups and _B64_TAIL_RE.fullmatch(tok):
                run_groups.append([tok])
                add_variants([a for grp in run_groups for a in grp])
                run_groups = []
            else:
                if len(run_groups) >= 2:
                    add_variants([a for grp in run_groups for a in grp])
                run_groups = []
                # Recover a leading key=CHUNK at a sequence start.
                if "=" in tok:
                    suffix = re.sub(r"^[A-Za-z0-9+/_-]*=+", "", tok)
                    suffix_atoms = _b64_chunk_atoms(suffix)
                    if suffix_atoms is not None:
                        run_groups = [suffix_atoms]
                        prev_end = match.end()
        if len(run_groups) >= 2:
            add_variants([a for grp in run_groups for a in grp])
    return list(seen)[:_B64_MAX_CANDIDATES]


def _b64_decode_single(candidate):
    core = candidate.rstrip("=")
    if (not core or len(candidate) - len(core) > 2
            or "=" in core or len(core) % 4 == 1):
        return None
    urlsafe = "-" in core or "_" in core
    if urlsafe and ("+" in core or "/" in core):
        return None  # mixed alphabets are never canonical
    padded = core + "=" * (-len(core) % 4)
    try:
        decoded = base64.b64decode(
            padded.translate(str.maketrans("-_", "+/"))
            if urlsafe else padded, validate=True)
    except (binascii.Error, ValueError):
        return None
    encode = base64.urlsafe_b64encode if urlsafe else base64.b64encode
    if core != encode(decoded).decode("ascii").rstrip("="):
        return None
    return decoded


def _b64_decode(candidate):
    if "\n" not in candidate:
        return _b64_decode_single(candidate)
    parts = []
    for seg in candidate.split("\n"):
        decoded = _b64_decode_single(seg)
        if decoded is None:
            return None
        parts.append(decoded)
    return b"".join(parts)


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
