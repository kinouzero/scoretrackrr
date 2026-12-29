"""Export the staged iOS archive on a disposable macOS runner without cloud signing."""

import base64
import binascii
import json
import os
import plistlib
import re
import secrets
import shlex
import ssl
import subprocess
import sys
import tempfile
from contextlib import ExitStack
from datetime import datetime, timezone
from pathlib import Path


def required(env, name):
    if not env.get(name):
        raise RuntimeError(f"Set {name} in the testflight environment.")
    return env[name]


def decoded(env, name):
    try:
        return base64.b64decode("".join(required(env, name).split()), validate=True)
    except (ValueError, binascii.Error):
        raise RuntimeError(f"Invalid base64 in {name}.") from None


def check_archive(root, env, archive):
    package = json.loads((root / "package.json").read_text())
    version, bundle = package["version"], package["appId"]
    build = required(env, "MOBILE_BUILD_NUMBER")
    if (
        env.get("GITHUB_EVENT_NAME") != "push"
        or env.get("GITHUB_REF") != f"refs/tags/v{version}"
        or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
    ):
        raise RuntimeError("Signing requires a pushed stable tag matching package.json.")
    app = archive / "Products/Applications/App.app"
    watch = app / "Watch"
    if app.is_symlink() or watch.exists() or watch.is_symlink():
        raise RuntimeError("Expected an iPhone and iPad app with no embedded watch app.")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if (
        not re.fullmatch(r"[1-9][0-9]*", build)
        or info.get("CFBundleVersion") != build
        or info.get("CFBundleIdentifier") != bundle
        or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]
        or info.get("UIDeviceFamily") != [1, 2]
        or info.get("NSSupportsLiveActivities") is not True
        or info.get("CFBundleShortVersionString") != version
        or info.get("ITSAppUsesNonExemptEncryption") is not False
    ):
        raise RuntimeError("Archive does not match the requested app, version, build or export declaration.")
    widget = app / "PlugIns/ResumeWidget.appex"
    if widget.parent.is_symlink() or widget.is_symlink() or list(widget.parent.glob("*.appex")) != [widget]:
        raise RuntimeError("Expected the embedded ResumeWidget extension.")
    extension = plistlib.loads((widget / "Info.plist").read_bytes())
    if (
        extension.get("CFBundleIdentifier") != bundle + ".widget"
        or extension.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]
        or extension.get("UIDeviceFamily") != [1, 2]
        or extension.get("CFBundleVersion") != build
        or extension.get("CFBundleShortVersionString") != version
        or extension.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension"
    ):
        raise RuntimeError("Live Activities extension does not match the requested app, version or build.")
    return bundle


def check_profile(profile, team, bundle, app):
    ent = profile.get("Entitlements", {})
    expires = profile.get("ExpirationDate")
    if (
        profile.get("TeamIdentifier") != [team]
        or ent.get("com.apple.developer.team-identifier") != team
        or ent.get("application-identifier") != f"{team}.{bundle}"
        or ent.get("get-task-allow") is not False
        or ent.get("beta-reports-active") is not True
        or "ProvisionedDevices" in profile
        or profile.get("ProvisionsAllDevices")
        or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", profile.get("UUID", ""))
    ):
        raise RuntimeError(f"Expected an App Store Connect profile for {bundle} and this team.")
    if not isinstance(expires, datetime) or expires.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
        raise RuntimeError(f"Renew the expired App Store Connect profile for {bundle}.")
    if bundle != app:
        return
    for key, value in {
        "icloud-container-identifiers": f"iCloud.{bundle}",
        "ubiquity-container-identifiers": f"iCloud.{bundle}",
        "icloud-services": "CloudDocuments",
        "icloud-container-environment": "Production",
    }.items():
        allowed = ent.get(f"com.apple.developer.{key}")
        if allowed != "*" and (not isinstance(allowed, list) or value not in allowed):
            raise RuntimeError(f"Profile does not authorize {key} for production iCloud Documents.")


def sign(root, env):
    team = required(env, "APPLE_TEAM_ID")
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise RuntimeError("Invalid Apple Developer team ID.")
    out = root / "build-ios/ci"
    archive = out / "Scoretrackrr.xcarchive"
    bundle = check_archive(root, env, archive)
    export = out / "export"
    if export.exists():
        raise RuntimeError("Refusing to overwrite an existing export directory.")
    password = required(env, "APPLE_DISTRIBUTION_P12_PASSWORD")
    identity = decoded(env, "APPLE_DISTRIBUTION_P12_BASE64")
    profile_data = {
        bundle + ".widget": decoded(env, "APPLE_WIDGET_APP_STORE_PROFILE_BASE64"),
        bundle: decoded(env, "APPLE_APP_STORE_PROFILE_BASE64"),
    }
    # Keep the credentials and the rest of the workflow environment out of child processes.
    allowed = ("HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "DEVELOPER_DIR")
    child_env = {k: env[k] for k in allowed if k in env}
    child_env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"

    def security(action, *args):
        # CalledProcessError would disclose passwords in its command line.
        result = subprocess.run(
            ["/usr/bin/security", action, *args], env=child_env,
            stdin=subprocess.DEVNULL, capture_output=True,
        )
        if result.returncode:
            raise RuntimeError(f"macOS security {action} failed. Check the distribution identity and profile.")
        return result.stdout

    with tempfile.TemporaryDirectory(dir=env.get("RUNNER_TEMP")) as directory, ExitStack() as cleanup:
        temp = Path(directory)
        profiles = {}
        mobile = temp / "input.mobileprovision"
        for identifier, data in profile_data.items():
            mobile.write_bytes(data)
            profile = plistlib.loads(security("cms", "-D", "-i", str(mobile)))
            check_profile(profile, team, identifier, bundle)
            profiles[identifier] = profile
        if len({profile["UUID"].lower() for profile in profiles.values()}) != len(profiles):
            raise RuntimeError("The app and Live Activities extension require separate provisioning profiles.")

        p12 = temp / "distribution.p12"
        p12.write_bytes(identity)
        chain = str(temp / "signing.keychain-db")
        key = secrets.token_hex(32)
        original = shlex.split(security("list-keychains", "-d", "user").decode())
        security("create-keychain", "-p", key, chain)
        cleanup.callback(security, "delete-keychain", chain)
        cleanup.callback(security, "list-keychains", "-d", "user", "-s", *original)
        security("set-keychain-settings", "-lut", "1800", chain)
        security("unlock-keychain", "-p", key, chain)
        security(
            "import", str(p12), "-k", chain, "-P", password,
            "-T", "/usr/bin/codesign", "-T", "/usr/bin/security",
        )
        p12.unlink()
        security("set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", key, chain)
        security("list-keychains", "-d", "user", "-s", chain, *original)
        identities = security("find-identity", "-v", "-p", "codesigning", chain).decode()
        valid = re.findall(r'\b([A-F0-9]{40}) "Apple Distribution:', identities)
        if len(valid) != 1:
            raise RuntimeError("Expected one valid Apple Distribution identity in the temporary keychain.")
        # Match the complete certificate. Only Xcode needs the identity selector from macOS.
        pem = security("find-certificate", "-a", "-c", "Apple Distribution:", "-p", chain).decode()
        if pem.count("-----BEGIN CERTIFICATE-----") != 1:
            raise RuntimeError("Expected one distribution certificate.")
        certificate = ssl.PEM_cert_to_DER_cert(pem.strip())
        for identifier, profile in profiles.items():
            certificates = profile.get("DeveloperCertificates")
            if not isinstance(certificates, list) or certificate not in certificates:
                raise RuntimeError(f"The distribution certificate does not match the profile for {identifier}.")

        directory = Path(env["HOME"]) / "Library/Developer/Xcode/UserData/Provisioning Profiles"
        directory.mkdir(parents=True, exist_ok=True)
        for identifier, profile in profiles.items():
            installed = directory / (profile["UUID"] + ".mobileprovision")
            with installed.open("xb") as file:
                cleanup.callback(installed.unlink)
                file.write(profile_data[identifier])
        # Xcode signs nested code first, then seals it in the parent signature.
        options = temp / "ExportOptions.plist"
        options.write_bytes(plistlib.dumps({
            "teamID": team, "method": "app-store-connect", "destination": "export",
            "signingStyle": "manual", "signingCertificate": valid[0],
            "provisioningProfiles": {key: profile["UUID"] for key, profile in profiles.items()},
            "iCloudContainerEnvironment": "Production",
            "manageAppVersionAndBuildNumber": False, "testFlightInternalTestingOnly": False,
        }))
        result = subprocess.run([
            "/usr/bin/xcodebuild", "-exportArchive", "-archivePath", str(archive),
            "-exportPath", str(export), "-exportOptionsPlist", str(options),
        ], env=child_env, stdin=subprocess.DEVNULL)
        if result.returncode or len(list(export.glob("*.ipa"))) != 1:
            raise RuntimeError("Xcode failed to export a single App Store IPA.")


if __name__ == "__main__":
    try:
        sign(Path(__file__).resolve().parents[1], os.environ)
    except (RuntimeError, OSError, plistlib.InvalidFileException) as error:
        sys.exit(str(error))
