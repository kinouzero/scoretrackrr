import base64
import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

from scripts import android_release as release


class AndroidReleaseTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.scratch = Path(tmp.name)

    def test_build_numbers_follow_play_version_code_limits(self):
        for number in ("1", "3", "1000000001", "2100000000"):
            self.assertEqual(release.release_number(number), int(number))
        for value in ("0", "03", "-1", "3.0", "2100000001", "1\n"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                release.release_number(value)

    @patch.object(release, "verify_apk")
    def test_release_checks_one_mobile_apk_and_bundle_with_the_same_engine(self, verify):
        engine = self.scratch / "dist/native/scoretrackrr.js"
        engine.parent.mkdir(parents=True)
        engine.write_bytes(b"score engine")
        outputs = self.scratch / "android/app/build/outputs"
        apk = outputs / "apk/release/app-release-unsigned.apk"
        bundle = outputs / "bundle/release/app-release.aab"
        for file in (apk, bundle):
            file.parent.mkdir(parents=True)
        package = {"appId": "xyz.scoretrackrr.kinou", "version": "0.3.0"}
        for stale in (None, apk, bundle):
            for file, prefix in ((apk, ""), (bundle, "base/")):
                with ZipFile(file, "w") as archive:
                    archive.writestr(prefix + "assets/scoretrackrr.js",
                                     b"old" if file == stale else engine.read_bytes())
            if stale:
                with self.subTest(stale=stale.name), self.assertRaisesRegex(ValueError, "Stale engine"):
                    release.validate(self.scratch, self.scratch, package, 7)
            else:
                hashes = release.validate(self.scratch, self.scratch, package, 7)
                self.assertEqual(hashes, {"scoretrackrr-0.3.0-7-mobile.apk": release.sha256(apk),
                                          "scoretrackrr-0.3.0-7-mobile.aab": release.sha256(bundle)})
                verify.assert_called_once_with(self.scratch, apk, package["appId"], "0.3.0", 7)

    def test_signing_requires_unchanged_files_and_the_right_tag_in_actions(self):
        receipt = self.scratch / "verified.json"
        files = {"app.apk": "original", "app.aab": "bundle"}
        env = {"GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/tags/v0.3.0"}
        with self.assertRaises(ValueError):
            release.check_inputs(receipt, files, "0.3.0", env)
        receipt.write_text(json.dumps(files))
        release.check_inputs(receipt, files, "0.3.0", env)
        release.check_inputs(receipt, files, "0.3.0", {})
        for changes in ({"GITHUB_EVENT_NAME": "pull_request"}, {"GITHUB_REF": "refs/heads/master"},
                        {"GITHUB_REF": "refs/tags/v0.3.1"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                release.check_inputs(receipt, files, "0.3.0", env | changes)
        with self.assertRaises(ValueError):
            release.check_inputs(receipt, files | {"app.apk": "replaced"}, "0.3.0", env)

    @patch.object(release, "run", return_value=b"fixture certificate")
    def test_pins_the_certificate_before_signing_and_keeps_passwords_off_argv(self, run):
        certificate = hashlib.sha256(run.return_value).hexdigest()
        env = {
            "ANDROID_KEYSTORE_BASE64": base64.b64encode(b"fixture store").decode(),
            "ANDROID_KEY_ALIAS": "release",
            "ANDROID_STORE_PASSWORD": "sample store password",
            "ANDROID_SIGNING_CERT_SHA256": certificate,
        }
        store, _, passwords, pin = release.signing_key(env, self.scratch)
        self.assertEqual(store.read_bytes(), b"fixture store")
        self.assertEqual(store.stat().st_mode & 0o777, 0o600)
        self.assertEqual(pin, certificate)
        self.assertEqual(passwords["KEY_PASS"], env["ANDROID_STORE_PASSWORD"])
        self.assertNotIn(env["ANDROID_STORE_PASSWORD"], run.call_args.args)
        for changes in ({"ANDROID_SIGNING_CERT_SHA256": "00" * 32}, {"ANDROID_KEYSTORE_BASE64": "bad!"},
                        {"ANDROID_KEYSTORE_PATH": "other"}, {"ANDROID_KEY_ALIAS": ""}):
            with self.subTest(keys=list(changes)), self.assertRaises(ValueError):
                release.signing_key(env | changes, self.scratch)

    @patch.object(release, "run")
    def test_rejects_wrong_build_debug_package_and_wrong_device(self, run):
        phone = "package: name='xyz.scoretrackrr.kinou' versionCode='3' versionName='0.3.0'"
        def verify():
            release.verify_apk(self.scratch, self.scratch / "app.apk", "xyz.scoretrackrr.kinou", "0.3.0", 3)

        run.return_value = phone.encode()
        verify()
        for bad in (phone.replace("xyz.scoretrackrr.kinou", "wrong.app"), phone.replace("'3'", "'4'"),
                    phone + "\napplication-debuggable",
                    phone + "\nuses-feature: name='android.hardware.type.watch'"):
            run.return_value = bad.encode()
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                verify()

    @patch.object(release, "run")
    def test_verifies_the_installed_apk_signer_on_both_sdk_output_formats(self, run):
        pin = "ab" * 32
        key = (self.scratch / "key", "release", {}, pin)
        def sign():
            release.sign_file(self.scratch, key, self.scratch / "app.apk", self.scratch / "signed.apk")

        line = " certificate SHA-256 digest: "
        for prefix in ("V3.0 Signer:", "Signer #1"):
            run.return_value = (prefix + line + pin).encode()
            sign()
        for invalid in ("", "Signer #1" + line + "00" * 32,
                        "Signer #1" + line + pin + "\nSigner #2" + line + "01" * 32):
            run.return_value = invalid.encode()
            with self.assertRaises(ValueError):
                sign()
