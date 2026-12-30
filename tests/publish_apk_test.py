import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts import publish_apk


class PublishApkTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name)
        self.apk = "scoretrackrr-0.3.0-42-mobile.apk"
        self.generic = "APK-SHA256SUMS"
        self.specific = self.apk + ".sha256"
        self.data = b"signed mobile apk"
        path = self.directory / self.apk
        path.write_bytes(self.data)
        self.digest = publish_apk.sha256(path)
        self.line = f"{self.digest}  {self.apk}\n".encode()
        self.assets = {}
        self.uploads = []
        fixture = patch.object(publish_apk, "release", self.release)
        fixture.start()
        self.addCleanup(fixture.stop)

    def release(self, action, tag, *args):
        self.assertEqual(tag, "v0.3.0")
        if action == "view":
            self.assertEqual(args, ("--json", "assets"))
            return json.dumps({"assets": [{"name": name} for name in self.assets]})
        if action == "download":
            pattern, name, output, path = args
            self.assertEqual((pattern, output), ("--pattern", "--output"))
            path.write_bytes(self.assets[name])
            return
        self.assertEqual(action, "upload")
        path, = args
        self.assertNotIn(path.name, self.assets)
        self.assets[path.name] = path.read_bytes()
        self.uploads.append(path.name)

    def publish(self):
        publish_apk.publish(self.directory, "v0.3.0", "42", self.digest)

    def test_completes_an_interrupted_upload_in_either_order_and_retries_without_changes(self):
        pair = {self.apk: self.data, self.generic: self.line}
        for existing in ({}, {self.apk: self.data}, {self.generic: self.line}, pair):
            with self.subTest(existing=list(existing)):
                self.assets = existing.copy()
                self.uploads.clear()
                self.publish()
                self.publish()
                self.assertEqual(self.assets, pair)
                self.assertEqual(self.uploads, [name for name in pair if name not in existing])

    def test_keeps_earlier_builds_and_recognizes_their_separate_checksums(self):
        previous = "scoretrackrr-0.3.0-41-mobile.apk"
        old = {previous: b"old", self.generic: f"{'a' * 64}  {previous}\n".encode()}
        self.assets = old.copy()
        self.publish()
        del self.assets[self.specific]
        self.publish()
        self.assertEqual(self.assets, old | {self.apk: self.data, self.specific: self.line})
        self.assertEqual(self.uploads, [self.apk, self.specific, self.specific])

    def test_rejects_mismatches_before_uploading_anything(self):
        for asset in (self.apk, self.generic, self.specific):
            with self.subTest(asset=asset), self.assertRaises(ValueError):
                self.assets = {asset: self.line.replace(self.digest.encode(), b"b" * 64)}
                self.publish()
        self.assets.clear()
        (self.directory / self.apk).write_bytes(b"changed after signing")
        with self.assertRaises(ValueError):
            self.publish()
        self.assertEqual(self.uploads, [])
