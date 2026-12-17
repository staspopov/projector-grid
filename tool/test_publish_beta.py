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
            "GITHUB_RUN_ATTEMPT": "1", "GITHUB_OUTPUT": str(Path(tmp, "output")), "DRY_RUN": "true",
        }), patch("sys.argv", ["publish_beta.py", "plan"]):
            beta.main()
            self.assertIn("number=1", Path(tmp, "output").read_text().splitlines())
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
            "GITHUB_RUN_ATTEMPT": "1", "GITHUB_OUTPUT": str(Path(tmp, "output")), "DRY_RUN": "true",
        }), patch("sys.argv", ["publish_beta.py", "plan"]):
            os.environ.pop("RELEASE_TOKEN", None)
            beta.main()
            self.assertIn("number=1", Path(tmp, "output").read_text().splitlines())
            os.environ["DRY_RUN"] = "false"
            with self.assertRaisesRegex(ValueError, "README"):
                beta.main()
            self.assertTrue(all(len(c.args) == 1 for c in api.call_args_list))


class BundleTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.inputs = self.root / "inputs"
        self.sha = "a" * 40
        self.label = "1.4.5-beta.2"
        self.tag = "v" + self.label
        self.body = "Notes " + self.sha
        self.plan = dict(target=PRIMARY, version="1.4.5", number=2, sha=self.sha,
                         attempt="1", notes=beta.digest(self.body.encode()))
        env = patch.dict(os.environ, dict(
            RELEASE_REPOSITORY=PRIMARY, GITHUB_REF="refs/heads/main", GITHUB_SHA=self.sha,
            GITHUB_RUN_ATTEMPT="1", VERSION="1.4.5", EXPECTED_SOURCE_SHA=self.sha,
            EXPECTED_TAG=self.tag, RELEASE_TOKEN="fixture", DRY_RUN="false"))
        env.start()
        self.addCleanup(env.stop)
        self.reports = {}
        for key, name in {"notes": beta.NOTES, **beta.names(self.label)}.items():
            folder = self.inputs / key
            folder.mkdir(parents=True)
            data = (self.body if key == "notes" else key).encode()
            (folder / name).write_bytes(data)
            if key != "notes":
                self.reports[key] = beta.metadata(self.plan, key, name, data)
        self.assets, _ = beta.assemble(self.plan, self.inputs, self.reports)
        self.uploaded = []
        self.failure = ""
        self.existing = ["v1.4.5-beta.1"]
        self.draft = dict(body=self.body, id=5, draft=True, prerelease=True, tag_name=self.tag, html_url="fixture")
        mock_api = patch.object(beta, "api", side_effect=self.request)
        self.api = mock_api.start()
        self.addCleanup(mock_api.stop)

    def request(self, path, method="GET", data=None):
        if path.startswith("/tags?"):
            return [{"name": t} for t in self.existing]
        if path.startswith("/commits?"):
            return [{"sha": "destination"}]
        if path == "/git/refs":
            self.assertEqual(data, {"ref": "refs/tags/" + self.tag, "sha": "destination"})
            self.existing.append(self.tag)
            return {}
        if path == "/releases":
            self.assertTrue(data["draft"] and data["prerelease"])
            self.assertEqual(data["body"], self.body)
            return self.draft
        if path.startswith("/releases/5/assets?name="):
            name = path.split("=")[1]
            self.assertEqual(data, self.assets[name])
            index = len(self.uploaded) + 1
            if self.failure == str(index):
                raise RuntimeError("Upload failed")
            asset = dict(id=index, name=name, size=len(data), state="uploaded",
                         digest="sha256:" + beta.digest(data))
            self.uploaded.append(asset)
            return dict(asset, digest="bad") if self.failure == "digest" else asset
        if path == "/releases/5/assets?per_page=100":
            if self.failure == "extra":
                return self.uploaded + [{}]
            if self.failure == "replaced":
                self.uploaded[0]["id"] = 99
            return self.uploaded
        if path == "/git/ref/tags/" + self.tag:
            return {"object": {"sha": "destination"}}
        if path == "/releases/5":
            if method == "PATCH":
                self.assertEqual(data, dict(draft=False, prerelease=True, make_latest="false"))
                self.draft.update(data)
                if self.failure == "timeout":
                    raise RuntimeError("Unknown response")
            return self.draft
        self.fail(path)

    def writes(self):
        return [c.args[1] for c in self.api.call_args_list if len(c.args) > 1]

    def test_dry_run(self):
        os.environ.pop("RELEASE_TOKEN")
        os.environ["DRY_RUN"] = "true"
        for n in (2, 3):
            self.assertEqual(beta.next_beta("1.4.5", beta.tags()), n)
            self.existing.append(f"v1.4.5-beta.{n}")
            self.assertEqual(beta.validate(dict(self.plan, number=n)), f"1.4.5-beta.{n}")
        assets, body = beta.assemble(self.plan, self.inputs, self.reports)
        folder = self.root / "bundle"
        beta.stage(self.plan, assets, body, folder)
        self.assertEqual(len(list(folder.iterdir())), 4)
        self.assertEqual(assets[beta.SUMS], (
            f"{beta.digest(b'windows')}  ProjectorControl_Setup_1.4.5-beta.2.exe\n"
            f"{beta.digest(b'macos')}  ProjectorControl_1.4.5-beta.2_macos-arm64.dmg\n").encode())
        (folder / beta.SUMS).write_bytes(b"bad")
        with self.assertRaises(ValueError):
            beta.verify_bundle(self.plan, folder, assets, body)
        self.assertEqual(self.writes(), [])

    def test_bad_inputs(self):
        for field in ("sha", "label", "platform", "size", "attempt", "sha256"):
            with self.subTest(field=field), self.assertRaises(ValueError):
                beta.assemble(self.plan, self.inputs, dict(
                    self.reports, windows=dict(self.reports["windows"], **{field: "wrong"})))
        folder = self.inputs / "macos"
        dmg = next(folder.iterdir())
        for data in (b"", b"other"):
            dmg.write_bytes(data)
            with self.assertRaises(ValueError):
                beta.assemble(self.plan, self.inputs, self.reports)
        dmg.write_bytes(b"macos")
        (folder / "extra").write_bytes(b"macos")
        with self.assertRaises(ValueError):
            beta.assemble(self.plan, self.inputs, self.reports)
        (folder / "extra").unlink()
        dmg.unlink()
        with self.assertRaises(ValueError):
            beta.assemble(self.plan, self.inputs, self.reports)
        self.api.assert_not_called()

    def test_block_before_tag(self):
        for key in ("EXPECTED_TAG", "EXPECTED_SOURCE_SHA", "RELEASE_TOKEN", "GITHUB_REF",
                    "RELEASE_REPOSITORY", "GITHUB_RUN_ATTEMPT"):
            with patch.dict(os.environ, {key: ""}), self.assertRaises(ValueError):
                beta.publish(self.plan, self.assets, self.body)
        self.api.assert_not_called()
        for tag in ("v1.4.5", self.tag):
            self.existing = [tag]
            with self.assertRaises(ValueError):
                beta.publish(self.plan, self.assets, self.body)
        self.assertEqual(self.writes(), [])

    def test_publish(self):
        self.assertEqual(beta.publish(self.plan, self.assets, self.body), "fixture")
        self.assertEqual(self.writes(), ["POST"] * 5 + ["PATCH"])
        self.assertEqual([a["name"] for a in self.uploaded], list(self.assets))

    def test_uncertain_patch(self):
        self.failure = "timeout"
        self.test_publish()
        self.api.assert_called_with("/releases/5")

    def test_leave_draft(self):
        for failure in ("2", "3", "digest", "extra", "replaced"):
            self.api.reset_mock()
            self.failure = failure
            self.existing = ["v1.4.5-beta.1"]
            self.uploaded.clear()
            with self.subTest(failure=failure), self.assertRaises(RuntimeError):
                beta.publish(self.plan, self.assets, self.body)
            self.assertTrue(self.draft["draft"])
            self.assertEqual(set(self.writes()), {"POST"})
