import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import publish_beta as beta


PRIMARY = "staspopov/projector-grid-releases"
SANDBOX = "bvs0tkin/dl-grid-releases"


class BetaTests(unittest.TestCase):
    def test_numeric_suffix(self):
        self.assertEqual(beta.next_beta("1.4.5", []), 1)
        self.assertEqual(beta.next_beta("1.4.5", [
            "v1.4.5-beta.9", "v1.4.5-beta.2", "v1.4.6-beta.20",
            "v1.4.5-beta.3-rc", "v1.4.5-beta.x",
        ]), 10)

    def test_rejects_invalid_or_stable(self):
        for version in ("1.4.4", "1.04.5", "1.4", "1.4.5\n", "1.4.5;echo", "1.4.65536"):
            with self.assertRaises(ValueError):
                beta.next_beta(version, [])
        for stable in ("v1.4.5", "1.4.5"):
            with self.assertRaises(ValueError):
                beta.next_beta("1.4.5", [stable])

    def test_build_number_limit(self):
        self.assertEqual(beta.next_beta("1.4.6", ["v1.4.5-beta.65535"]), 1)
        self.assertEqual(beta.next_beta("1.4.5", ["v1.4.5-beta.65534"]), 65535)
        with self.assertRaises(ValueError):
            beta.next_beta("1.4.5", ["v1.4.5-beta.65535"])

    @patch("http.client.HTTPSConnection")
    def test_wrong_target_or_branch(self, connection):
        for target, branch in [(None, "main"), ("", "main"), ("owner/repo", "main"),
                               (PRIMARY + " ", "main"), (PRIMARY.upper(), "main"),
                               (PRIMARY, "topic")]:
            with self.subTest(target=target, branch=branch), patch.dict(os.environ, {
                "GITHUB_REF": "refs/heads/" + branch, "VERSION": "1.4.5",
                "DRY_RUN": "true",
            }), patch("sys.argv", ["publish_beta.py", "plan"]):
                os.environ.pop("RELEASE_REPOSITORY", None)
                if target is not None:
                    os.environ["RELEASE_REPOSITORY"] = target
                with self.assertRaises(ValueError):
                    beta.main()
        connection.assert_not_called()

    @patch("http.client.HTTPSConnection")
    def test_repository_paths_and_independent_numbers(self, connection):
        client = connection.return_value
        response = client.getresponse.return_value
        response.status = 200
        for repo, last in [(PRIMARY, 9), (SANDBOX, 2)]:
            with self.subTest(repo=repo), patch.dict(os.environ, {
                "RELEASE_REPOSITORY": repo, "DRY_RUN": "true", "RELEASE_TOKEN": "fixture",
            }):
                response.read.return_value = ('[{"name":"v1.4.5-beta.%d"}]' % last).encode()
                self.assertEqual(beta.next_beta("1.4.5", beta.tags()), last + 1)
                connection.assert_called_with("api.github.com", timeout=120)
                method, path, _, headers = client.request.call_args.args
                self.assertEqual((method, path), ("GET", f"/repos/{repo}/tags?per_page=100&page=1"))
                self.assertNotIn("Authorization", headers)

                os.environ["DRY_RUN"] = "false"
                upload = "/releases/4/assets?name=setup.exe"
                beta.api(upload, "POST", b"setup")
                connection.assert_called_with("uploads.github.com", timeout=120)
                method, path, data, headers = client.request.call_args.args
                self.assertEqual((method, path, data), ("POST", f"/repos/{repo}{upload}", b"setup"))
                self.assertEqual(headers["Authorization"], "Bearer fixture")

    @patch.object(beta, "api")
    def test_pagination(self, api):
        api.side_effect = [[{"name": "other"}] * 100, [{"name": "v1.4.5-beta.10"}]]
        self.assertEqual(beta.next_beta("1.4.5", beta.tags()), 11)
        api.assert_called_with("/tags?per_page=100&page=2")

    @patch.object(beta, "api")
    def test_plan_is_read_only(self, api):
        api.side_effect = [[{"name": "main"}], []]
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {
            "RELEASE_REPOSITORY": PRIMARY, "GITHUB_REF": "refs/heads/main",
            "VERSION": "1.4.5", "RUNNER_TEMP": tmp, "GITHUB_SHA": "a" * 40,
            "COMMENT": "$(echo sample)", "RELEASE_TOKEN": "fixture",
            "GITHUB_OUTPUT": str(Path(tmp, "output")), "DRY_RUN": "true",
        }), patch("sys.argv", ["publish_beta.py", "plan"]):
            beta.main()
            self.assertEqual(Path(tmp, "output").read_text(), "number=1\n")
            body = Path(tmp, "beta-notes.md").read_text(encoding="utf-8")
            self.assertIn("$(echo sample)", body)
            self.assertIn("a" * 40, body)
            self.assertNotIn("## [1.4.4]", body)
            self.assertTrue(all(len(c.args) == 1 for c in api.call_args_list))
            with patch("sys.argv", ["publish_beta.py", "publish"]), self.assertRaises(ValueError):
                beta.main()

    @patch("http.client.HTTPSConnection")
    @patch.dict(os.environ, {"RELEASE_REPOSITORY": PRIMARY})
    def test_anonymous_requests(self, connection):
        response = connection.return_value.getresponse.return_value
        response.status = 200
        response.read.return_value = b"[]"
        for secret in ("", "configured"):
            with patch.dict(os.environ, {"DRY_RUN": "true", "RELEASE_TOKEN": secret}):
                self.assertEqual(list(beta.tags()), [])
                method, _, _, headers = connection.return_value.request.call_args.args
                self.assertEqual(method, "GET")
                self.assertNotIn("Authorization", headers)
                with self.assertRaises(RuntimeError):
                    beta.api("/releases", "POST", {})
        response.status = 429
        with patch.dict(os.environ, {"DRY_RUN": "true"}), self.assertRaisesRegex(RuntimeError, "rate limit"):
            list(beta.tags())

    @patch.object(beta, "api", return_value=[])
    def test_empty_target(self, api):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {
            "RELEASE_REPOSITORY": PRIMARY, "GITHUB_REF": "refs/heads/main",
            "VERSION": "1.4.5", "RUNNER_TEMP": tmp, "GITHUB_SHA": "a" * 40,
            "GITHUB_OUTPUT": str(Path(tmp, "output")), "DRY_RUN": "true",
        }), patch("sys.argv", ["publish_beta.py", "plan"]):
            os.environ.pop("RELEASE_TOKEN", None)
            beta.main()
            self.assertEqual(Path(tmp, "output").read_text(), "number=1\n")
            os.environ["DRY_RUN"] = "false"
            with self.assertRaisesRegex(ValueError, "RELEASE_TOKEN"):
                beta.main()
            os.environ["RELEASE_TOKEN"] = "fixture"
            with self.assertRaisesRegex(ValueError, "README"):
                beta.main()
            self.assertTrue(all(len(c.args) == 1 for c in api.call_args_list))

    @patch.dict(os.environ, {"RELEASE_REPOSITORY": SANDBOX})
    def test_artifact(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            installer = root / "test.exe"
            installer.write_bytes(b"setup")
            (root / "beta-notes.md").write_text("notes")
            digest = hashlib.sha256(b"setup").hexdigest()
            beta.stage_artifact(installer, root, digest, "abc", root / "summary")
            self.assertIn(SANDBOX, (root / "summary").read_text())
            files = root / "beta-artifact"
            self.assertEqual(sorted(p.name for p in files.iterdir()),
                             ["SHA256SUMS.txt", "beta-notes.md", "test.exe"])
            self.assertEqual((files / "SHA256SUMS.txt").read_text(), digest + "  test.exe\n")

    @patch.object(beta, "api")
    def test_collision_stops_before_writing(self, api):
        api.return_value = [{"name": "v1.4.5-beta.1"}]
        with self.assertRaises(ValueError):
            beta.publish("1.4.5", 1, "", None)
        api.assert_called_once_with("/tags?per_page=100&page=1")

    @patch.object(beta, "api")
    def test_upload_transaction(self, api):
        digest = hashlib.sha256(b"setup").hexdigest()
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {"INSTALLER_SHA256": digest}):
            file = Path(tmp, "ProjectorControl_Setup_1.4.5-beta.1.exe")
            file.write_bytes(b"setup")
            start = [[], [{"sha": "target"}], {}, {"id": 4}]
            api.side_effect = start + [RuntimeError("upload failed")]
            with self.assertRaises(RuntimeError):
                beta.publish("1.4.5", 1, "notes", file)
            self.assertTrue(api.call_args_list[3].args[2]["draft"])
            self.assertEqual(api.call_count, 5)
            asset = {"id": 11, "state": "uploaded", "name": file.name, "size": 5, "digest": "sha256:" + digest}
            api.side_effect = start + [asset, [asset], [{"name": "v1.4.5-beta.1"}], {"html_url": "fixture"}]
            beta.publish("1.4.5", 1, "notes", file)
            api.assert_called_with("/releases/4", "PATCH", {
                "draft": False, "prerelease": True, "make_latest": "false"})
