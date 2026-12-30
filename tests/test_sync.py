import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


script = Path(__file__).resolve().parents[1] / "scripts/sync-upstreams.py"
spec = importlib.util.spec_from_file_location("sync", script)
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


class SyncTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "upstream.json"
        old = {repo: {"sha": "a" * 40} for repo in sync.REFERENCES}
        old[sync.BASE] = {"sha": "a" * 40, "tag": "v1"}
        self.path.write_text(json.dumps(old))

    def test_review_and_repeat(self):
        responses = {f"repos/{repo}/commits/HEAD": {"sha": "a" * 40} for repo in sync.REFERENCES}
        responses["repos/ublue-os/bazzite/commits/HEAD"] = {"sha": "b" * 40}
        responses[f"repos/{sync.BASE}/releases?per_page=100"] = [
            [{"draft": True}, {"draft": False, "published_at": "2026-01-01", "tag_name": "v1"}],
            [{"draft": False, "published_at": "2026-02-01", "prerelease": True, "tag_name": "rc/2"}],
        ]
        responses[f"repos/{sync.BASE}/commits/refs%2Ftags%2Frc%2F2"] = {"sha": "c" * 40}
        with patch.object(sync, "api", side_effect=lambda endpoint, *args: responses[endpoint]):
            body = sync.sync(self.path)
            self.assertIn(f"ublue-os/bazzite/compare/{'a'*40}...{'b'*40}", body)
            self.assertIn(f"{sync.BASE}/compare/{'a'*40}...{'c'*40}", body)
            self.assertNotIn("CachyOS", body)
            pins = json.loads(self.path.read_text())
            self.assertEqual(pins[sync.BASE], {"sha": "c" * 40, "tag": "rc/2"})
            self.assertEqual(sync.sync(self.path), "")

    def test_published_images_cannot_downgrade_source(self):
        pins = json.loads(self.path.read_text())
        pins[sync.BASE]["tag"] = "v0.1.1000"
        self.path.write_text(json.dumps(pins))
        with patch.object(sync, "commit", return_value="a" * 40), patch.object(
            sync, "release", return_value={"tag": "v0.1.999", "sha": "b" * 40}
        ):
            self.assertEqual(sync.sync(self.path), "")

    def test_invalid_commit_preserves_file(self):
        before = self.path.read_bytes()
        with patch.object(sync, "api", side_effect=[{"sha": "b" * 40}, {"sha": "main"}]):
            with self.assertRaises(ValueError):
                sync.sync(self.path)
        self.assertEqual(self.path.read_bytes(), before)
