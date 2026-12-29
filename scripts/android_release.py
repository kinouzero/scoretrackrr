"""Verify the Android release and sign its APK and app bundle outside Gradle."""

import argparse
import base64
import hashlib
import json
import os
import re
import secrets
import ssl
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import BadZipFile, ZipFile

ROOT = Path(__file__).resolve().parents[1]
TOOLS = "37.0.0"


def required(env, name):
    if not env.get(name):
        raise ValueError(f"Missing {name}.")
    return env[name]


def release_number(value):
    if not re.fullmatch(r"[1-9][0-9]{0,9}", value) or int(value) > 2_100_000_000:
        raise ValueError("ANDROID_BUILD_NUMBER must be between 1 and 2100000000.")
    return int(value)


def fingerprint(value):
    digest = value.replace(":", "").strip().lower()
    if not re.fullmatch("[0-9a-f]{64}", digest):
        raise ValueError("Expected a SHA-256 signing certificate fingerprint.")
    return digest


def run(tool, *args, passwords=None):
    # Never pass the CI secret store or raw passwords on the command line.
    env = {k: os.environ[k] for k in ("PATH", "HOME", "JAVA_HOME", "TMPDIR") if k in os.environ}
    env.update({"LC_ALL": "C", **(passwords or {})})
    result = subprocess.run(
        [tool, *args], env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=180,
    )
    if result.returncode:
        raise RuntimeError(f"{Path(tool).name} failed ({result.returncode}). Check the package, key and certificate.")
    return result.stdout


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify_apk(tools, path, app_id, version, number):
    run(tools / "zipalign", "-c", "-P", "16", "4", path)
    info = run(tools / "aapt2", "dump", "badging", path).decode()
    expected = f"package: name='{app_id}' versionCode='{number}' versionName='{version}'"
    if not info.startswith(expected) or "application-debuggable" in info:
        raise ValueError(f"Unexpected package, version or debug build in {path.name}.")
    if "android.hardware.type.watch" in info:
        raise ValueError(f"Wrong Android form factor in {path.name}.")


def artifacts(root, version, number):
    outputs = root / "android/app/build/outputs"
    name = f"scoretrackrr-{version}-{number}-mobile"
    yield outputs / "apk/release/app-release-unsigned.apk", name + ".apk"
    yield outputs / "bundle/release/app-release.aab", name + ".aab"


def validate(root, tools, package, number):
    engine = (root / "dist/native/scoretrackrr.js").read_bytes()
    if not engine:
        raise ValueError("Empty bundled engine.")
    checksums = {}
    for path, name in artifacts(root, package["version"], number):
        if path.suffix == ".apk":
            verify_apk(tools, path, package["appId"], package["version"], number)
        prefix = "base/" if path.suffix == ".aab" else ""
        with ZipFile(path) as archive:
            if archive.read(prefix + "assets/scoretrackrr.js") != engine:
                raise ValueError(f"Stale engine in {name}.")
        checksums[name] = sha256(path)
    return checksums


def signing_key(env, scratch):
    encoded = env.get("ANDROID_KEYSTORE_BASE64")
    if encoded and env.get("ANDROID_KEYSTORE_PATH"):
        raise ValueError("Set only one Android keystore source.")
    if encoded:
        store = scratch / "keystore"
        store.write_bytes(base64.b64decode(encoded.strip(), validate=True))
        store.chmod(0o600)
    else:
        store = Path(required(env, "ANDROID_KEYSTORE_PATH")).expanduser().resolve(strict=True)
        if store.is_relative_to(ROOT):
            raise ValueError("Keep the signing key outside the checkout.")
    password = required(env, "ANDROID_STORE_PASSWORD")
    alias = required(env, "ANDROID_KEY_ALIAS")
    if alias.startswith("-"):
        raise ValueError("Invalid key alias.")
    pin = fingerprint(required(env, "ANDROID_SIGNING_CERT_SHA256"))
    passwords = {"STORE_PASS": password, "KEY_PASS": env.get("ANDROID_KEY_PASSWORD") or password}
    cert = run("keytool", "-exportcert", "-keystore", store, "-alias", alias,
               "-storepass:env", "STORE_PASS", passwords=passwords)
    if hashlib.sha256(cert).hexdigest() != pin:
        raise ValueError("Signing certificate does not match ANDROID_SIGNING_CERT_SHA256.")
    return store, alias, passwords, pin


def sign_file(tools, key, src, dest):
    store, alias, passwords, pin = key
    if src.suffix == ".apk":
        signer = tools / "apksigner"
        run(signer, "sign", "--ks", store, "--ks-key-alias", alias, "--ks-pass", "env:STORE_PASS",
            "--key-pass", "env:KEY_PASS", "--v4-signing-enabled", "false",
            "--out", dest, src, passwords=passwords)
        details = run(signer, "verify", "--print-certs", dest).decode()
        # SDK 37 prints "V3.0 Signer:" where earlier tools used "Signer #1".
        digests = re.findall(r"^.*\bSigner(?: #\d+|:) certificate SHA-256 digest: ([0-9a-f]{64})$", details, re.M)
        if set(digests) != {pin}:
            raise ValueError(f"Unexpected APK certificate in {dest.name}.")
    else:
        store_args = ["-keystore", store, "-storepass:env", "STORE_PASS"]
        run("jarsigner", *store_args, "-keypass:env", "KEY_PASS", "-signedjar", dest, src,
            alias, passwords=passwords)
        run("jarsigner", "-verify", "-strict", *store_args, dest, alias, passwords=passwords)
        pem = run("keytool", "-printcert", "-jarfile", dest, "-rfc").decode()
        leaf = re.search(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", pem, re.S)
        if not leaf or hashlib.sha256(ssl.PEM_cert_to_DER_cert(leaf.group())).hexdigest() != pin:
            raise ValueError(f"Unexpected bundle certificate in {dest.name}.")


def disposable_key(scratch):
    store = scratch / "fixture.p12"
    passwords = {"STORE_PASS": secrets.token_hex(24)}
    run("keytool", "-genkeypair", "-storetype", "PKCS12", "-alias", "fixture", "-keystore",
        store, "-storepass:env", "STORE_PASS", "-dname", "CN=Scoretrackrr CI fixture",
        "-keyalg", "RSA", "-keysize", "2048", "-validity", "30", passwords=passwords)
    cert = run("keytool", "-exportcert", "-keystore", store, "-alias", "fixture",
               "-storepass:env", "STORE_PASS", passwords=passwords)
    return {"ANDROID_KEYSTORE_PATH": str(store), "ANDROID_KEY_ALIAS": "fixture",
            "ANDROID_STORE_PASSWORD": passwords["STORE_PASS"],
            "ANDROID_SIGNING_CERT_SHA256": hashlib.sha256(cert).hexdigest()}


def check_inputs(receipt, hashes, version, env):
    if env.get("GITHUB_ACTIONS") and (
        env.get("GITHUB_EVENT_NAME") != "push" or env.get("GITHUB_REF") != f"refs/tags/v{version}"
    ):
        raise ValueError("Actions signing requires a pushed tag matching the app version.")
    if not receipt.is_file() or hashes != json.loads(receipt.read_text()):
        raise ValueError("Run pnpm mobile:android:release with this build before signing.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["check", "sign"])
    operation = parser.parse_args().operation
    package = json.loads((ROOT / "package.json").read_text())
    version = package["version"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Invalid release version.")
    number = release_number(required(os.environ, "ANDROID_BUILD_NUMBER"))
    tools = Path(required(os.environ, "ANDROID_HOME")) / "build-tools" / TOOLS
    dist = ROOT / "dist/android"
    receipt = dist / "verified.json"
    dist.mkdir(parents=True, exist_ok=True)
    if operation == "check":
        receipt.unlink(missing_ok=True)
        subprocess.run(
            ["./gradlew", f"-PmobileBuildNumber={number}",
             ":app:assembleRelease", "verifyReleaseBundles", ":app:lintRelease"],
            cwd=ROOT / "android", check=True,
            env={k: v for k, v in os.environ.items() if not k.startswith(
                ("ANDROID_KEY", "ANDROID_STORE_", "ANDROID_SIGNING_"))},
        )
    hashes = validate(ROOT, tools, package, number)
    final = dist / f"{version}-{number}"
    if operation == "sign":
        check_inputs(receipt, hashes, version, os.environ)
        if final.exists():
            raise ValueError("Output already exists. Use a new build number.")
    # Keep temporary keystores out of Gradle and the checkout, including on failure.
    with tempfile.TemporaryDirectory() as temp, tempfile.TemporaryDirectory(dir=dist) as staging:
        scratch = Path(temp)
        env = disposable_key(scratch) if operation == "check" else os.environ
        key = signing_key(env, scratch)
        output = Path(staging) / "packages"
        output.mkdir()
        sums = []
        for src, name in artifacts(ROOT, version, number):
            dest = output / name
            sign_file(tools, key, src, dest)
            if sha256(src) != hashes[name]:
                raise ValueError(f"{name} changed during signing.")
            sums.append(f"{sha256(dest)}  {name}\n")
        if operation == "check":
            # A subsequent signing step may only consume the exact files checked above.
            receipt.write_text(json.dumps(hashes))
            print(f"Verified Android {version} ({number}) with a disposable signing key.")
        else:
            (output / "SHA256SUMS").write_text("".join(sums))
            output.rename(final)
            print(f"Signed and verified Android packages in {final}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, RuntimeError, BadZipFile, subprocess.SubprocessError) as error:
        sys.exit(f"Android release failed: {error}")
