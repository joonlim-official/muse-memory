#!/usr/bin/env python3
"""Unit and integration tests for muse-memory Holistic Personal Context Graph DB."""

import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT / "lib") not in sys.path:
    sys.path.insert(0, str(REPO_ROOT / "lib"))

from context_graph import ContextGraph  # noqa: E402


class TestContextGraph(unittest.TestCase):
    def test_holistic_eight_source_topic_assembly(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            db = root / "context_graph.db"
            mem = root / "memory"
            (mem / "topics").mkdir(parents=True)
            (mem / "people").mkdir(parents=True)
            (mem / "locations").mkdir(parents=True)

            (mem / "topics/soccer.md").write_text(
                "---\ntitle: Youth Soccer\naliases: NSFC, Northside\n---\n# Youth Soccer\n\nSee `people/alex.md` and `locations/northside-field.md`.\n",
                encoding="utf-8",
            )
            (mem / "people/alex.md").write_text("# Alex\n\nPlays NSFC soccer.\n", encoding="utf-8")
            (mem / "locations/northside-field.md").write_text("# Northside Field\n\nCamp venue.\n", encoding="utf-8")

            with ContextGraph(db) as g:
                # 1. Agent memory
                m_res = g.ingest_memory_tree(root)
                self.assertEqual(m_res["nodes"], 3)
                self.assertEqual(m_res["edges"], 2)

                # 2. Geo / Google Maps Timeline
                tl_res = g.ingest_timeline({
                    "places": [{"id": "northside-field", "name": "Northside Field", "tier": "Occasional"}],
                    "days": [{"date": "2026-11-27", "summary": "Northside camp day 1", "places": ["northside-field"], "topics": ["soccer"]}],
                })
                self.assertGreaterEqual(tl_res["edges"], 2)

                # 3-7. Voice note (Plaud), Email, Chat, Purchase (Shop), Photo context
                signals = [
                    {"node_type": "voice_note", "title": "Voice-note debrief after camp", "summary": "Coach feedback on first touch.", "timestamp": "2026-11-27T12:30:00Z", "topics": ["soccer"], "people": ["alex"], "places": ["northside-field"]},
                    {"node_type": "email", "title": "Northside camp confirmation", "summary": "Schedule 9am-12pm Fri-Sun.", "timestamp": "2026-11-20T09:00:00Z", "topics": ["soccer"]},
                    {"node_type": "chat", "title": "WhatsApp carpool with coach", "summary": "Drop-off at east gate.", "timestamp": "2026-11-26T18:00:00Z", "topics": ["soccer"], "places": ["northside-field"]},
                    {"node_type": "purchase", "title": "Turf cleats", "summary": "Shop order delivered, size 5Y.", "timestamp": "2026-11-18T14:00:00Z", "topics": ["soccer"], "people": ["alex"]},
                    {"node_type": "photo_event", "title": "Northside scrimmage photos", "summary": "18 action shots uploaded.", "timestamp": "2026-11-27T13:00:00Z", "topics": ["soccer"], "places": ["northside-field"]},
                ]
                for sig in signals:
                    g.ingest_event(sig)

                # Holistic query on topic "soccer" (or alias "NSFC") connects ALL 8 signal types
                ctx = g.query_context("NSFC", hops=2)
                by_type = ctx["by_type"]
                for expected_type in ("topic", "person", "place", "day", "voice_note", "email", "chat", "purchase", "photo_event"):
                    self.assertIn(expected_type, by_type, f"Missing {expected_type} in holistic topic context")

                # Re-ingestion is idempotent
                before = g.stats()["nodes"]
                g.ingest_memory_tree(root)
                self.assertEqual(g.stats()["nodes"], before)

                # FTS5 reserved keywords (NOT / OR / NEAR) must never crash query_context
                safe_res = g.query_context("not or near soccer")
                self.assertGreaterEqual(safe_res["total_connected"], 1)

    def test_refuses_secret_or_private_balance(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                with self.assertRaises(ValueError):
                    g.ingest_event({
                        "node_type": "purchase",
                        "title": "Bad record",
                        "summary": "My checking balance is $125,000.00",  # leakage-check:ignore-line
                    })

    def test_semantic_embedding_fallback_and_cache(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with ContextGraph(Path(tmp) / "g.db") as g:
                g.upsert_node(
                    "topic:soccer",
                    "topic",
                    "Youth Soccer",
                    summary="Footwork drills, turf cleats, scrimmages, and weekend tournaments.",
                )
                first = g.embed_all_nodes(backend="local")
                self.assertEqual(first["embedded"], 1)
                self.assertEqual(first["skipped"], 0)
                # Second call skips unchanged node (content-hash cache)
                second = g.embed_all_nodes(backend="local")
                self.assertEqual(second["embedded"], 0)
                self.assertEqual(second["skipped"], 1)

                # Fuzzy/morphological query ("tournamentship" misses exact FTS5, hits char-trigram semantic fallback)
                ctx = g.query_context("tournamentship", semantic_fallback=True, min_sim=0.15)
                self.assertEqual(len(ctx["anchors"]), 1)
                self.assertEqual(ctx["anchors"][0]["id"], "topic:soccer")
                self.assertEqual(ctx["anchors"][0]["matched_by"], "semantic")


if __name__ == "__main__":
    unittest.main()
