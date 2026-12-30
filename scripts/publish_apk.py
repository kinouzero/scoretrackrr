"""Complete a signed APK release without replacing an existing asset."""

import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from scripts.android_release import release_number, required, sha256


def release(*args):
    return subprocess.check_output(
        ["gh", "release", *args], stdin=subprocess.DEVNULL, timeout=180,
    )


def publish(directory, tag, build, expected):
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Expected a release tag.")
    name = f"scoretrackrr-{tag[1:]}-{release_number(build)}-mobile.apk"
    apk = directory / name
    if not re.fullmatch("[0-9a-f]{64}", expected) or sha256(apk) != expected:
        raise ValueError("The APK does not match the signing job's digest.")

    assets = {asset["name"] for asset in json.loads(release("view", tag, "--json", "assets"))["assets"]}
    shared = "APK-SHA256SUMS"
    specific = name + ".sha256"
    line = f"{expected}  {name}\n"
    with tempfile.TemporaryDirectory() as scratch:
        def download(asset):
            path = Path(scratch) / asset
            release("download", tag, "--pattern", asset, "--output", path)
            return path

        # Inspect both halves before creating either. A failed earlier upload may have left
        # just the checksum, and the shared filename may belong to a different build.
        if name in assets and sha256(download(name)) != expected:
            raise ValueError("The published APK differs from the signed artifact.")
        checksum = shared
        if shared in assets:
            contents = download(shared).read_text(encoding="utf-8")
            if name not in contents:
                checksum = specific
            elif contents != line:
                raise ValueError("The published APK-SHA256SUMS does not match this APK.")
        if specific in assets:
            if download(specific).read_text(encoding="utf-8") != line:
                raise ValueError("The build-specific checksum does not match this APK.")
            checksum = specific

        if name not in assets:
            release("upload", tag, apk)
        if checksum not in assets:
            path = Path(scratch) / checksum
            path.write_text(line, encoding="utf-8")
            release("upload", tag, path)
    print(f"Release {tag}: {name} and {checksum} available ({expected}).")


if __name__ == "__main__":
    try:
        publish(
            Path(required(os.environ, "RUNNER_TEMP")) / "signed",
            required(os.environ, "GITHUB_REF_NAME"),
            required(os.environ, "GITHUB_RUN_NUMBER"),
            required(os.environ, "ANDROID_APK_SHA256"),
        )
    except (ValueError, KeyError, OSError, subprocess.SubprocessError) as error:
        sys.exit(f"APK publication failed: {error}")
