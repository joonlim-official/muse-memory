#!/usr/bin/env python3
"""Characterization tests for lib/context_graph/graph.py.

Pin current behavior (ranking, fallback, merge semantics, hop/limit
handling) before the Slice B refactor splits query_context. Synthetic
data only. Verified green against unmodified code.
"""

import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT / "lib") not in sys.path:
    sys.path.insert(0, str(REPO_ROOT / "lib"))

from context_graph import ContextGraph  # noqa: E402


def _chain(g: ContextGraph) -> None:
    """topic:a - person:b - place:c - topic:d (linear chain)."""
    g.upsert_node("topic:a", "topic", "Alpha")
    g.upsert_node("person:b", "person", "Bee")
    g.upsert_node("place:c", "place", "Cee")
    g.upsert_node("topic:d", "topic", "Dee")
    g.upsert_edge("topic:a", "person:b", "INVOLVES")
    g.upsert_edge("person:b", "place:c", "AT_PLACE")
    g.upsert_edge("place:c", "topic:d", "TOUCHES")


class TestValidation(unittest.TestCase):
    def test_bad_node_type_and_relation_raise(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                with self.assertRaises(ValueError):
                    g.upsert_node("x:1", "bogus", "Title")
                g.upsert_node("topic:a", "topic", "Alpha")
                g.upsert_node("topic:b", "topic", "Beta")
                with self.assertRaises(ValueError):
                    g.upsert_edge("topic:a", "topic:b", "BOGUS")

    def test_secret_payload_refused(self) -> None:
        secret = "sk-" + "a" * 24
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                with self.assertRaises(ValueError):
                    g.upsert_node("topic:a", "topic", "Alpha", summary=secret)


class TestMergeSemantics(unittest.TestCase):
    def test_empty_fields_do_not_overwrite(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node("topic:a", "topic", "Alpha", summary="first summary",
                              aliases="al", timestamp="2026-01-01")
                # Empty summary/aliases/timestamp keep the stored values;
                # title always updates.
                g.upsert_node("topic:a", "topic", "Alpha Renamed")
                ctx = g.query_context("topic:a")
                entry = ctx["by_type"]["topic"][0]
                self.assertEqual(entry["title"], "Alpha Renamed")
                self.assertEqual(entry["summary"], "first summary")
                self.assertEqual(entry["timestamp"], "2026-01-01")
                # Non-empty summary replaces.
                g.upsert_node("topic:a", "topic", "Alpha Renamed", summary="second")
                ctx = g.query_context("topic:a")
                self.assertEqual(ctx["by_type"]["topic"][0]["summary"], "second")

    def test_partial_reingest_keeps_searchability(self) -> None:
        # Fresh-eye review 2026-12-14: the FTS row was rewritten from
        # incoming (empty) values, so a partial re-ingest preserved the
        # stored summary but erased it from search.
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node("topic:a", "topic", "Alpha",
                              summary="gardening soil", aliases="al")
                g.upsert_node("topic:a", "topic", "Alpha Renamed")
                for query in ("gardening", "al"):
                    ctx = g.query_context(query, semantic_fallback=False)
                    self.assertEqual([a["id"] for a in ctx["anchors"]], ["topic:a"], query)

    def test_edge_weight_keeps_max(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node("topic:a", "topic", "Alpha")
                g.upsert_node("topic:b", "topic", "Beta")
                g.upsert_edge("topic:a", "topic:b", "RELATED_TO", weight=2.0)
                g.upsert_edge("topic:a", "topic:b", "RELATED_TO", weight=0.5)
                row = g.conn.execute(
                    "SELECT weight FROM edges WHERE src_id='topic:a'").fetchone()
                self.assertEqual(row[0], 2.0)
                self.assertEqual(g.stats()["edges"], 1)


class TestQueryContext(unittest.TestCase):
    def test_exact_slug_and_title_match(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                _chain(g)
                ctx = g.query_context("a")
                self.assertEqual(ctx["anchors"][0]["id"], "topic:a")
                self.assertEqual(ctx["anchors"][0]["matched_by"], "exact")
                ctx = g.query_context("Alpha")
                self.assertEqual(ctx["anchors"][0]["matched_by"], "exact")

    def test_fts_fallback_and_no_match_shape(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node("topic:a", "topic", "Alpha",
                              summary="gardening tools and soil preparation")
                ctx = g.query_context("gardening soil", semantic_fallback=False)
                self.assertEqual(ctx["anchors"][0]["matched_by"], "fts5")
                ctx = g.query_context("zzzzqqqq", semantic_fallback=False)
                self.assertEqual(ctx["anchors"], [])
                self.assertEqual(ctx["by_type"], {})
                self.assertEqual(ctx["total_connected"], 0)

    def test_hops_reach_and_clamp(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                _chain(g)
                self.assertEqual(g.query_context("topic:a", hops=1)["total_connected"], 2)
                self.assertEqual(g.query_context("topic:a", hops=2)["total_connected"], 3)
                self.assertEqual(g.query_context("topic:a", hops=3)["total_connected"], 4)
                # hops above 3 clamps to 3; hops=0 behaves as 1.
                self.assertEqual(g.query_context("topic:a", hops=99)["total_connected"], 4)
                self.assertEqual(g.query_context("topic:a", hops=0)["total_connected"], 2)
                ctx = g.query_context("topic:a", hops=3)
                hops_by_id = {e["id"]: e["hop"]
                              for items in ctx["by_type"].values() for e in items}
                self.assertEqual(hops_by_id,
                                 {"topic:a": 0, "person:b": 1, "place:c": 2, "topic:d": 3})

    def test_limit_truncates_per_type_and_sort_order(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node("topic:hub", "topic", "Hub")
                for i, ts in enumerate(["2026-03-01", "2026-01-01", ""]):
                    g.upsert_node(f"event:e{i}", "event", f"Event {i}", timestamp=ts)
                    g.upsert_edge("topic:hub", f"event:e{i}", "TOUCHES")
                ctx = g.query_context("topic:hub", hops=1)
                titles = [e["title"] for e in ctx["by_type"]["event"]]
                # Same hop: timestamp ascending, empty timestamp last.
                self.assertEqual(titles, ["Event 1", "Event 0", "Event 2"])
                ctx = g.query_context("topic:hub", hops=1, limit=2)
                self.assertEqual(len(ctx["by_type"]["event"]), 2)
                # total_connected counts visited, not the truncated view.
                self.assertEqual(ctx["total_connected"], 4)

    def test_semantic_threshold(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node("topic:a", "topic", "Alpha",
                              summary="gardening tools and soil preparation")
                g.embed_all_nodes(backend="local")
                ctx = g.query_context("gardeningg", semantic_fallback=True, min_sim=0.99)
                self.assertEqual(ctx["anchors"], [])


class TestIngest(unittest.TestCase):
    def test_ingest_event_autolinks_and_validation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                with self.assertRaises(ValueError):
                    g.ingest_event({"node_type": "topic", "title": "Nope"})
                with self.assertRaises(ValueError):
                    g.ingest_event({"node_type": "email", "title": "  "})
                res = g.ingest_event({
                    "node_type": "email", "title": "Hello there",
                    "timestamp": "2026-02-03T10:00:00Z",
                    "topics": ["Gardening"], "people": ["Sam Example"],
                    "places": ["Community Hall"],
                })
                self.assertEqual(res["edges"], 4)  # day + topic + person + place
                stats = g.stats()
                self.assertEqual(stats["nodes"], 5)
                self.assertEqual(stats["edges_by_relation"],
                                 {"ON_DAY": 1, "TOUCHES": 1, "INVOLVES": 1, "AT_PLACE": 1})

    def test_ingest_timeline_skips_malformed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                res = g.ingest_timeline({
                    "places": ["not-a-dict", {"id": "hall", "name": "Community Hall"}],
                    "days": [{"summary": "no date"},
                             {"date": "2026-02-03", "places": ["hall", "new-place"],
                              "topics": ["gardening"]}],
                })
                # 1 named place + 1 day + auto-created place + auto-created topic.
                self.assertEqual(res["nodes"], 4)
                self.assertEqual(res["edges"], 3)

    def test_ingest_memory_tree_skips_index_and_secret(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            topics = root / "memory" / "topics"
            topics.mkdir(parents=True)
            (topics / "INDEX.md").write_text("# Index\n", encoding="utf-8")
            (topics / "gardening.md").write_text(
                "---\ntitle: Gardening\naliases: soil, compost\n---\n"
                "# Gardening\n\nSee `topics/missing-page.md` for more.\n",
                encoding="utf-8")
            secret = "sk-" + "b" * 24
            (topics / "leaky.md").write_text(f"# Leaky\n\n{secret}\n", encoding="utf-8")
            with ContextGraph(root / "g.db") as g:
                res = g.ingest_memory_tree(root)
                self.assertEqual(res, {"nodes": 1, "edges": 0})  # dangling link: no edge
                ctx = g.query_context("compost", semantic_fallback=False)
                self.assertEqual(ctx["anchors"][0]["id"], "topic:gardening")


class TestStats(unittest.TestCase):
    def test_stats_shape(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                _chain(g)
                stats = g.stats()
                self.assertEqual(stats["nodes"], 4)
                self.assertEqual(stats["edges"], 3)
                self.assertEqual(stats["nodes_by_type"],
                                 {"topic": 2, "person": 1, "place": 1})


if __name__ == "__main__":
    unittest.main()
