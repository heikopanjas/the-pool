"""Offline checks for the GitHub release publisher."""

import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import release


SHA = "a" * 40
REPO = "example/the-pool"


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        for platform, extensions in [
            ("Linux-gcc-14-x86_64", ["tar.gz", "deb", "rpm"]),
            ("Linux-clang-18-x86_64", ["tar.gz", "deb", "rpm"]),
            ("Darwin-arm64", ["tar.gz"]),
            ("Windows-AMD64", ["zip"]),
            ("src", ["tar.gz", "zip"]),
        ]:
            for ext in extensions:
                (self.root / f"ThreadPool-1.1.0-{platform}.{ext}").write_bytes(b"package")
        self.releases = []
        self.tags = {}
        self.commands = []

    def gh(self, *args):
        if args[0] == "api":
            if "releases?" in args[1]:
                self.assertIn("--paginate", args)
                self.assertIn("--slurp", args)
                return json.dumps([self.releases[:1], self.releases[1:]])
            tag = args[1].split("/")[-1]
            return json.dumps([{"ref": f"refs/tags/{tag}", "object": {"sha": self.tags[tag]}}]
                              if tag in self.tags else [])
        self.commands.append(args)
        tag = args[2]
        if args[1] == "create":
            self.tags[tag] = args[args.index("--target") + 1]
            self.releases.append(dict(tag_name=tag, prerelease="--prerelease" in args,
                                      draft=False, body=args[args.index("--notes") + 1]))
        elif args[1] == "delete":
            self.assertIn("--cleanup-tag", args)
            del self.tags[tag]
            self.releases = [r for r in self.releases if r["tag_name"] != tag]
        else:
            self.fail(args)
        return tag

    def publish(self, branch, number=42):
        with patch.object(release, "gh", self.gh):
            release.publish(self.root, REPO, branch, SHA, number)

    def test_main_publishes_all_assets_once_at_tested_commit(self):
        self.publish("main")
        self.publish("main", 43)
        self.assertEqual(self.tags, {"v1.1.0": SHA})
        command, = self.commands
        self.assertIn("--latest", command)
        self.assertFalse(self.releases[0]["prerelease"])
        self.assertIn("GIT_TAG v1.1.0", self.releases[0]["body"])
        self.assertTrue(all(str(path) in command for path in self.root.iterdir()))

    def test_existing_tag_cannot_move(self):
        self.tags["v1.1.0"] = "b" * 40
        with self.assertRaises(RuntimeError):
            self.publish("main")
        self.assertFalse(self.commands)

    def test_slow_main_build_does_not_replace_a_newer_latest(self):
        self.releases.append(dict(tag_name="v1.10.0", draft=False, prerelease=False))
        self.publish("main")
        self.assertIn("--latest=false", self.commands[0])

    def test_rolling_feature_isolated_even_for_identical_slugs(self):
        self.publish("feature/cache/size")
        self.publish("feature/cache-size", 43)
        self.publish("feature/cache-size", 44)
        self.publish("feature/cache-size", 44)
        self.publish("feature/cache-size", 40)
        self.assertEqual(set(self.tags), {"v1.1.0-feature.cache-size.42", "v1.1.0-feature.cache-size.44"})
        self.assertIn("--latest=false", self.commands[0])
        self.assertIn("feature/cache/size", self.releases[0]["body"])
        self.assertIn(SHA, self.releases[0]["body"])

    def test_develop_retains_five_across_versions_and_pages(self):
        self.publish("main")
        self.publish("develop", 8)
        self.releases[-1]["tag_name"] = "v1.0.1-develop.8"
        self.tags["v1.0.1-develop.8"] = self.tags.pop("v1.1.0-develop.8")
        for number in [9, 10, 12, 13, 11]:
            self.publish("develop", number)
        self.assertEqual(set(self.tags), {"v1.1.0"} | {f"v1.1.0-develop.{i}" for i in range(9, 14)})

    def test_unmanaged_draft_and_stable_releases_survive(self):
        for number in [1, 2, 3]:
            tag = f"v1.1.0-feature.test.{number}"
            self.tags[tag] = SHA
            self.releases.append(dict(tag_name=tag, prerelease=True, draft=False,
                                      body=release.notes(REPO, "feature/test", SHA, tag)))
        self.releases[0]["body"] = "manual release"
        self.releases[1]["draft"] = True
        self.releases[2]["prerelease"] = False
        self.publish("feature/test")
        self.assertEqual(len(self.commands), 1)

    def test_failed_publication_does_not_prune(self):
        self.publish("feature/cache")

        def fail_create(*args):
            if args[:2] == ("release", "create"):
                raise subprocess.CalledProcessError(1, args)
            return self.gh(*args)

        with patch.object(release, "gh", fail_create):
            with self.assertRaises(subprocess.CalledProcessError):
                release.publish(self.root, REPO, "feature/cache", SHA, 43)
        self.assertEqual(self.tags, {"v1.1.0-feature.cache.42": SHA})

    def test_cleanup_refuses_a_moved_tag(self):
        self.publish("feature/cache")
        self.tags["v1.1.0-feature.cache.42"] = "b" * 40
        with self.assertRaisesRegex(RuntimeError, "changed tag"):
            self.publish("feature/cache", 43)
        self.assertEqual(len(self.tags), 2)
        self.tags["v1.1.0-feature.cache.42"] = SHA
        self.publish("feature/cache", 43)
        self.assertEqual(self.tags, {"v1.1.0-feature.cache.43": SHA})
        self.assertEqual([cmd[1] for cmd in self.commands], ["create", "create", "delete"])

    def test_reject_unsupported_branch_and_incomplete_packages(self):
        with self.assertRaises(ValueError):
            self.publish("fix/test")
        next(self.root.glob("*.rpm")).unlink()
        with self.assertRaises(ValueError):
            self.publish("develop")
        self.assertFalse(self.commands)


if __name__ == "__main__":
    unittest.main(buffer=True)
