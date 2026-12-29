import base64
import json
import plistlib
import ssl
import subprocess
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest.mock import patch

from scripts import sign_ios


TEAM = "AB12345678"
BUNDLE = "xyz.scoretrackrr.kinou"
PROFILE_ID = "789D1411-BB7E-4F62-B97A-4CC4DC5B95B2"
WIDGET_PROFILE_ID = "789D1411-BB7E-4F62-B97A-4CC4DC5B95B3"
APP_GROUP = "com.apple.security.application-groups"
CERTIFICATE = b"fixture distribution certificate"
IDENTITY_SELECTOR = "ABCD" * 10


class SigningTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.temp = self.root / "runner"
        self.temp.mkdir()
        self.home = self.root / "home"
        self.home.mkdir()
        self.env = {
            "HOME": str(self.home),
            "RUNNER_TEMP": str(self.temp),
            "GITHUB_EVENT_NAME": "push",
            "GITHUB_REF": "refs/tags/v1.2.3",
            "APPLE_TEAM_ID": TEAM,
            "MOBILE_BUILD_NUMBER": "6",
            "APPLE_DISTRIBUTION_P12_BASE64": base64.b64encode(b"fixture p12").decode(),
            "APPLE_DISTRIBUTION_P12_PASSWORD": "fixture",
            "APPLE_APP_STORE_PROFILE_BASE64": base64.b64encode(b"fixture profile").decode(),
            "APPLE_WIDGET_APP_STORE_PROFILE_BASE64": base64.b64encode(b"fixture widget profile").decode(),
        }
        (self.root / "package.json").write_text(json.dumps({"version": "1.2.3", "appId": BUNDLE}))
        self.ci = self.root / "build-ios/ci"
        self.app = self.ci / "Scoretrackrr.xcarchive/Products/Applications/App.app"
        self.app.mkdir(parents=True)
        (self.app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": BUNDLE,
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "UIDeviceFamily": [1, 2],
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "6",
            "NSSupportsLiveActivities": True,
            "ITSAppUsesNonExemptEncryption": False,
        }))
        self.widget = self.app / "PlugIns/ResumeWidget.appex"
        self.widget.mkdir(parents=True)
        (self.widget / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": BUNDLE + ".widget",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "UIDeviceFamily": [1, 2],
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "6",
            "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
        }))
        self.profile = {
            "UUID": PROFILE_ID,
            "TeamIdentifier": [TEAM],
            "ExpirationDate": datetime(2099, 1, 1),
            "DeveloperCertificates": [CERTIFICATE],
            "Entitlements": {
                "application-identifier": f"{TEAM}.{BUNDLE}",
                "com.apple.developer.team-identifier": TEAM,
                "com.apple.developer.icloud-services": "*",
                "com.apple.developer.icloud-container-environment": ["Production", "Development"],
                "com.apple.developer.icloud-container-identifiers": ["iCloud." + BUNDLE],
                "com.apple.developer.ubiquity-container-identifiers": ["iCloud." + BUNDLE],
                "get-task-allow": False,
                "beta-reports-active": True,
            },
        }
        self.widget_profile = {
            **self.profile,
            "UUID": WIDGET_PROFILE_ID,
            "Entitlements": {
                "application-identifier": f"{TEAM}.{BUNDLE}.widget",
                "com.apple.developer.team-identifier": TEAM,
                "get-task-allow": False,
                "beta-reports-active": True,
            },
        }
        self.original = [str(self.home / "login.keychain-db"), str(self.home / "other keychain")]
        self.keychains = self.original.copy()
        self.chain = None
        self.options = None
        self.export_status = 0
        self.import_status = 0
        self.certificates = [CERTIFICATE]
        tools = patch("subprocess.run", side_effect=self.run_tool)
        tools.start()
        self.addCleanup(tools.stop)

    def run_tool(self, command, **kwargs):
        self.assertFalse(any(key.startswith("APPLE_") for key in kwargs["env"]))
        args = list(map(str, command))
        tool = Path(args[0]).name
        output = b""
        status = 0
        if tool == "security":
            if args[1] == "cms":
                data = Path(args[args.index("-i") + 1]).read_bytes()
                output = plistlib.dumps({
                    b"fixture profile": self.profile,
                    b"fixture widget profile": self.widget_profile,
                }[data])
            elif args[1] == "import":
                status = self.import_status
            elif args[1] == "create-keychain":
                self.chain = args[-1]
            elif args[1] == "delete-keychain":
                self.assertEqual(args[-1], self.chain)
                self.chain = None
            elif args[1] == "find-identity":
                output = f'  1) {IDENTITY_SELECTOR} "Apple Distribution: Fixture ({TEAM})"\n'.encode()
            elif args[1] == "find-certificate":
                self.assertEqual(args[-1], self.chain)
                output = "".join(ssl.DER_cert_to_PEM_cert(c) for c in self.certificates).encode()
            elif args[1] == "list-keychains":
                if "-s" in args:
                    self.keychains = args[args.index("-s") + 1:]
                else:
                    output = "".join(f'    "{name}"\n' for name in self.keychains).encode()
        elif tool == "xcodebuild":
            self.assertIn("-exportArchive", args)
            self.assertNotIn("-allowProvisioningUpdates", args)
            self.assertIn(self.chain, self.keychains)
            installed = {path.stem: path.read_bytes() for path in self.home.rglob("*.mobileprovision")}
            self.assertEqual(installed, {
                PROFILE_ID: b"fixture profile",
                WIDGET_PROFILE_ID: b"fixture widget profile",
            })
            options = Path(args[args.index("-exportOptionsPlist") + 1])
            self.options = plistlib.loads(options.read_bytes())
            export = Path(args[args.index("-exportPath") + 1])
            export.mkdir(exist_ok=True, parents=True)
            (export / "App.ipa").write_bytes(b"fixture ipa")
            status = self.export_status
        else:
            self.fail(f"Unexpected tool {tool}")
        return subprocess.CompletedProcess(args, status, stdout=output, stderr=b"")

    def assert_restored(self):
        self.assertIsNone(self.chain)
        self.assertEqual(self.keychains, self.original)
        self.assertEqual(list(self.temp.iterdir()), [])
        self.assertEqual(list(self.home.rglob("*.mobileprovision")), [])

    def test_exports_with_the_matching_identity_and_profile(self):
        sign_ios.sign(self.root, self.env)
        self.assertEqual((self.ci / "export/App.ipa").read_bytes(), b"fixture ipa")
        self.assertEqual(self.options["method"], "app-store-connect")
        self.assertEqual(self.options["destination"], "export")
        self.assertEqual(self.options["teamID"], TEAM)
        self.assertEqual(self.options["iCloudContainerEnvironment"], "Production")
        self.assertEqual(self.options["signingStyle"], "manual")
        self.assertEqual(self.options["signingCertificate"], IDENTITY_SELECTOR)
        self.assertEqual(self.options["provisioningProfiles"], {
            BUNDLE: PROFILE_ID, BUNDLE + ".widget": WIDGET_PROFILE_ID,
        })
        self.assertIs(self.options["manageAppVersionAndBuildNumber"], False)
        self.assertIs(self.options["testFlightInternalTestingOnly"], False)
        self.assert_restored()

    def test_rejects_another_tag_or_build_before_export(self):
        for field, value in (("GITHUB_REF", "refs/tags/v1.2.4"), ("MOBILE_BUILD_NUMBER", "7")):
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                sign_ios.sign(self.root, {**self.env, field: value})
        self.assertIsNone(self.options)

    def test_missing_signing_secrets_fail_before_keychain_access(self):
        for field in ("APPLE_DISTRIBUTION_P12_BASE64", "APPLE_DISTRIBUTION_P12_PASSWORD",
                      "APPLE_APP_STORE_PROFILE_BASE64", "APPLE_WIDGET_APP_STORE_PROFILE_BASE64"):
            with self.subTest(field=field), self.assertRaisesRegex(RuntimeError, field):
                sign_ios.sign(self.root, {**self.env, field: ""})
        subprocess.run.assert_not_called()

    def test_widget_must_belong_to_this_archive_before_keychain_access(self):
        info = self.widget / "Info.plist"
        original = plistlib.loads(info.read_bytes())
        for field in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
                      "UIDeviceFamily", "CFBundleSupportedPlatforms", "NSExtension"):
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                info.write_bytes(plistlib.dumps({**original, field: {} if field == "NSExtension" else "unexpected"}))
                sign_ios.sign(self.root, self.env)
        info.write_bytes(plistlib.dumps(original))
        other = self.widget.with_name("Other.appex")
        other.mkdir()
        with self.assertRaisesRegex(RuntimeError, "ResumeWidget"):
            sign_ios.sign(self.root, self.env)
        other.rmdir()
        self.widget.rename(other)
        with self.assertRaisesRegex(RuntimeError, "ResumeWidget"):
            sign_ios.sign(self.root, self.env)
        subprocess.run.assert_not_called()

    def test_rejects_embedded_watch_before_keychain_access(self):
        path = self.app / "Watch"
        path.mkdir()
        with self.assertRaisesRegex(RuntimeError, "watch"):
            sign_ios.sign(self.root, self.env)
        path.rmdir()
        path.symlink_to(self.root / "missing")
        with self.assertRaisesRegex(RuntimeError, "watch"):
            sign_ios.sign(self.root, self.env)
        subprocess.run.assert_not_called()

    def test_checks_the_primary_app_before_keychain_access(self):
        info = self.app / "Info.plist"
        original = plistlib.loads(info.read_bytes())
        for field, value in {
            "CFBundleIdentifier": BUNDLE + ".other",
            "CFBundleShortVersionString": "1.2.4",
            "CFBundleVersion": "7",
            "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
            "UIDeviceFamily": [1, 2, 4],
            "NSSupportsLiveActivities": False,
            "ITSAppUsesNonExemptEncryption": "false",
        }.items():
            with self.subTest(field=field):
                info.write_bytes(plistlib.dumps({**original, field: value}))
                with self.assertRaisesRegex(RuntimeError, "Archive"):
                    sign_ios.sign(self.root, self.env)
        subprocess.run.assert_not_called()

    def test_allows_existing_profiles_with_an_unused_app_group(self):
        for profile in (self.profile, self.widget_profile):
            profile["Entitlements"][APP_GROUP] = ["group." + BUNDLE]
        sign_ios.sign(self.root, self.env)
        self.assertEqual(self.options["provisioningProfiles"], {
            BUNDLE: PROFILE_ID, BUNDLE + ".widget": WIDGET_PROFILE_ID,
        })
        self.assert_restored()

    def test_requires_separate_app_and_extension_profiles(self):
        with patch.dict(self.widget_profile, {"UUID": PROFILE_ID}):
            with self.assertRaisesRegex(RuntimeError, "separate"):
                sign_ios.sign(self.root, self.env)
        with self.assertRaisesRegex(RuntimeError, "widget"):
            sign_ios.sign(self.root, {
                **self.env, "APPLE_WIDGET_APP_STORE_PROFILE_BASE64": self.env["APPLE_APP_STORE_PROFILE_BASE64"],
            })
        self.assertIsNone(self.options)
        self.assert_restored()

    def test_rejects_import_without_disclosing_the_password(self):
        self.import_status = 1
        with self.assertRaisesRegex(RuntimeError, "import") as caught:
            sign_ios.sign(self.root, self.env)
        self.assertNotIn(self.env["APPLE_DISTRIBUTION_P12_PASSWORD"], str(caught.exception))
        self.assertIsNone(self.options)
        self.assert_restored()

    def test_never_overwrites_or_removes_an_existing_profile(self):
        profiles = self.home / "Library/Developer/Xcode/UserData/Provisioning Profiles"
        profiles.mkdir(parents=True)
        existing = profiles / (PROFILE_ID + ".mobileprovision")
        existing.write_bytes(b"existing profile")
        with self.assertRaises(FileExistsError):
            sign_ios.sign(self.root, self.env)
        self.assertEqual(existing.read_bytes(), b"existing profile")
        self.assertEqual(list(self.home.rglob("*.mobileprovision")), [existing])
        self.assertEqual(self.keychains, self.original)
        self.assertIsNone(self.chain)
        self.assertIsNone(self.options)

    def test_rejects_ineligible_profiles_before_export(self):
        invalid = {
            "ProvisionedDevices": ["fixture device"],
            "ExpirationDate": datetime(2000, 1, 1),
            "Entitlements": {
                **self.profile["Entitlements"],
                "com.apple.developer.icloud-container-identifiers": ["iCloud.other"],
            },
        }
        for field, value in invalid.items():
            with self.subTest(field=field), patch.dict(self.profile, {field: value}):
                with self.assertRaises(RuntimeError):
                    sign_ios.sign(self.root, self.env)
        self.assertIsNone(self.options)
        self.assert_restored()

    def test_rejects_a_profile_for_another_certificate_before_export(self):
        for profile in (self.profile, self.widget_profile):
            with patch.dict(profile, {"DeveloperCertificates": [b"other certificate"]}):
                with self.assertRaisesRegex(RuntimeError, "certificate"):
                    sign_ios.sign(self.root, self.env)
        self.assertIsNone(self.options)
        self.assert_restored()

    def test_rejects_ambiguous_distribution_certificates(self):
        self.certificates.append(b"second certificate")
        with self.assertRaises(RuntimeError):
            sign_ios.sign(self.root, self.env)
        self.assertIsNone(self.options)
        self.assert_restored()

    def test_restores_runner_after_export_failure(self):
        self.export_status = 70
        with self.assertRaises(RuntimeError):
            sign_ios.sign(self.root, self.env)
        self.assertIsNotNone(self.options)
        self.assert_restored()
