"""Base64 decode-rescan parity (F5) — shared across muse-memory,
muse-workspace-kit, and muse-leakage-guard.

The fixture (base64-parity.jsonl, identical bytes in all three
repos; synthetic values only) pins the same verdicts for the three
scanners: muse-memory's memory-egress-check (rc 1=block, 2=review,
0=clean), sync-kit's scan gate (hit for block/review, no hit for
clean — its rule set has no block/review split), and
leakage-guard's stub detector (same rc tiers as muse-memory).
Rule sets differ outside the intersection (card is a muse-only
block; email/address are kit-only hits) and such payloads are
excluded from the fixture by design.

Calibration cases were authored with the spec; holdout cases were
authored after the extraction spec froze and were not used to tune
it. nested4_ssn_cap expects clean: decode depth cap is 3;
split_*_residual cases expect clean: hyphen/dot/per-chunk-
quoted separators do not join split chunks (documented
residual), while tab/double-space separators do.

F5-A1/A2: extraction/decode core is one shared lib/b64_rescan.py,
identical bytes in muse-memory, kit, leakage-guard + stub;
every scanner imports it and carries no copied core — including
live + stub memory-guard and stub build/build-blockset.sh.

Cross-repo parity: when sibling checkouts are present (env
BASE64_PARITY_SIBLINGS=path1:path2, or the default sibling layout),
their fixture bytes must equal this repo's and their verdicts must
match. Standalone (CI) runs assert this repo's scanner only.

Run: python3 -m unittest discover -s tests -p test_base64_parity.py
(leakage-guard: -s test)
"""
from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURE_CANDIDATES = [
    ROOT / "tests" / "fixtures" / "base64-parity.jsonl",
    ROOT / "test" / "fixtures" / "base64-parity.jsonl",
]
RC_WANT = {"block": 1, "review": 2, "clean": 0}


def load_cases(fixture: Path) -> list[dict]:
    cases = []
    for line in fixture.read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            cases.append(json.loads(line))
    return cases


def fixture_in(root: Path) -> Path | None:
    for rel in ("tests/fixtures/base64-parity.jsonl",
                "test/fixtures/base64-parity.jsonl"):
        if (root / rel).is_file():
            return root / rel
    return None


def repo_kind(root: Path) -> str | None:
    if (root / "bin" / "sync-kit.py").is_file():
        return "kit"
    if (root / "bin" / "adversarial-corpus.txt").is_file():
        return "leakage-guard"
    if (root / "bin" / "memory-egress-check").is_file():
        return "muse-memory"
    return None


def verdicts(root: Path, cases: list[dict]) -> dict[str, str]:
    """name -> block|review|clean (kit: hit|clean)."""
    kind = repo_kind(root)
    out: dict[str, str] = {}
    if kind == "kit":
        spec = importlib.util.spec_from_file_location(
            "sync_kit_parity", root / "bin" / "sync-kit.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        for case in cases:
            hits = module.scan_sanitized(case["content"], Path("parity.md"))
            out[case["name"]] = "hit" if hits else "clean"
        return out
    if kind == "muse-memory":
        gate = root / "bin" / "memory-egress-check"
        env = dict(os.environ, PERSONAL_MEMORY_ROOT="/nonexistent-f5-root")
    elif kind == "leakage-guard":
        gate = root / "test" / "stub-memory-skill" / "bin" / "memory-egress-check"
        env = dict(os.environ, MEMORY_PUBLIC_PATTERNS="/dev/null")
    else:
        raise AssertionError(f"unrecognized repo root: {root}")
    for case in cases:
        with tempfile.NamedTemporaryFile(
                "w", delete=False, encoding="utf-8") as fh:
            fh.write(case["content"])
            name = fh.name
        try:
            rc = subprocess.run([str(gate), name], capture_output=True,
                                text=True, env=env, timeout=30).returncode
        finally:
            os.unlink(name)
        out[case["name"]] = {1: "block", 2: "review", 0: "clean"}.get(
            rc, f"rc={rc}")
    return out


def guard_verdicts(root: Path, cases: list[dict]) -> dict[str, str] | None:
    """memory-guard verdicts (live muse-memory / stub leakage-guard)."""
    kind = repo_kind(root)
    if kind == "muse-memory":
        gate = root / "bin" / "memory-guard"
    elif kind == "leakage-guard":
        gate = root / "test" / "stub-memory-skill" / "bin" / "memory-guard"
    else:
        return None
    env = dict(os.environ, PERSONAL_MEMORY_ROOT="/nonexistent-f5-root",
               MEMORY_FIGURE_ALLOWLIST="/dev/null",
               MEMORY_PUBLIC_PATTERNS="/dev/null")
    out: dict[str, str] = {}
    for case in cases:
        with tempfile.NamedTemporaryFile(
                "w", delete=False, encoding="utf-8") as fh:
            fh.write(case["content"]); name = fh.name
        try:
            rc = subprocess.run([str(gate), name], capture_output=True,
                                text=True, env=env, timeout=30).returncode
        finally:
            os.unlink(name)
        out[case["name"]] = {1: "block", 2: "review", 0: "clean"}.get(rc, f"rc={rc}")
    return out


def assert_want(test: unittest.TestCase, kind: str,
                got: dict[str, str], cases: list[dict]) -> None:
    for case in cases:
        want = case["want"]
        if kind == "kit":
            want = "clean" if want == "clean" else "hit"
        test.assertEqual(
            got[case["name"]], want,
            f"{kind} {case['name']} ({case['set']}): want {want}")


def sibling_roots() -> list[Path]:
    env = os.environ.get("BASE64_PARITY_SIBLINGS", "")
    roots = [Path(p) for p in env.split(":") if p]
    if not roots:
        roots = [base / name
                 for base in (ROOT.parent, ROOT.parent.parent)
                 for name in ("muse-memory", "muse-workspace-kit",
                              "muse-leakage-guard",
                              "skills/muse-leakage-guard")]
    seen, out = set(), []
    for r in roots:
        if r.resolve() == ROOT.resolve() or r.resolve() in seen:
            continue
        seen.add(r.resolve())
        if repo_kind(r) is not None and fixture_in(r) is not None:
            out.append(r)
    return out


class TestBase64Parity(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.fixture = next((p for p in FIXTURE_CANDIDATES if p.is_file()), None)
        assert cls.fixture is not None, "base64-parity.jsonl fixture missing"
        cls.cases = load_cases(cls.fixture)
        assert len(cls.cases) >= 25, "parity fixture shrank — restore cases"
        assert {c["set"] for c in cls.cases} == {"calibration", "holdout"}

    def test_own_scanner_verdicts(self) -> None:
        assert_want(self, repo_kind(ROOT), verdicts(ROOT, self.cases),
                    self.cases)

    def test_memory_guard_b64_wired(self) -> None:
        # F5-A1: live + stub memory-guard decode-rescan. Guard tiers
        # differ from egress on SSN/card (live review, stub block),
        # so pin: clean stays clean, every non-clean fixture flags,
        # and secret/figure/phone subsets match exact tiers.
        for root in [ROOT, *sibling_roots()]:
            got = guard_verdicts(root, self.cases)
            if got is None:
                continue
            with self.subTest(root=str(root)):
                for case in self.cases:
                    if case["want"] == "clean":
                        self.assertEqual(got[case["name"]], "clean", case["name"])
                    else:
                        self.assertNotEqual(got[case["name"]], "clean", case["name"])
                for name, want in (("b64_secret", "block"),
                                   ("wrapped_secret", "block"),
                                   ("b64_phone", "review"),
                                   ("b64_balance", "review"),
                                   ("b64_prose", "clean")):
                    self.assertEqual(got[name], want, name)

    def test_shared_lib_single_home(self) -> None:
        # Own lib present; scanner imports, never copies, the core.
        lib = ROOT / "lib" / "b64_rescan.py"
        self.assertTrue(lib.is_file(), "lib/b64_rescan.py missing")
        # Every adapter imports the shared core; none copies it.
        # Includes memory-guard (live + stub) and build-blockset.sh.
        adapters = []
        for root in [ROOT, *sibling_roots()]:
            for rel in ("bin/sync-kit.py", "bin/memory-egress-check",
                        "bin/memory-guard",
                        "test/stub-memory-skill/bin/memory-egress-check",
                        "test/stub-memory-skill/bin/memory-guard",
                        "test/stub-memory-skill/build/build-blockset.sh"):
                cand = root / rel
                if cand.is_file():
                    adapters.append(cand)
        self.assertTrue(adapters)
        for scanner in adapters:
            with self.subTest(scanner=str(scanner)):
                text = scanner.read_text(encoding="utf-8")
                self.assertIn("from b64_rescan import", text)
                self.assertNotIn("def _b64_candidates", text)
                self.assertNotIn("_B64_TOKEN_RE = ", text)
                self.assertNotIn("def _b64_decode", text)
        for root in sibling_roots():
            for cand in (root / "lib" / "b64_rescan.py",
                         root / "test" / "stub-memory-skill" / "lib"
                         / "b64_rescan.py"):
                if cand.is_file():
                    self.assertEqual(cand.read_bytes(), lib.read_bytes(),
                                     f"lib bytes differ: {cand}")

    def test_cross_repo_parity(self) -> None:
        siblings = sibling_roots()
        if not siblings:
            self.skipTest("no sibling checkouts present (standalone run)")
        own_bytes = self.fixture.read_bytes()
        for root in siblings:
            with self.subTest(sibling=str(root)):
                self.assertEqual(
                    fixture_in(root).read_bytes(), own_bytes,
                    f"fixture bytes differ in {root} — re-sync the "
                    "shared base64-parity.jsonl")
                assert_want(self, repo_kind(root),
                            verdicts(root, self.cases), self.cases)


if __name__ == "__main__":
    unittest.main()
