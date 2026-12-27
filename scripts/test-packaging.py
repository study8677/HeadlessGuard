"""Exercise packaging control flow without building, signing or launching an app."""

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
STUB = r"""#!/usr/bin/env bash
set -eu
case "$(basename "$0")" in
    swift)
        if [[ "$*" == *--show-bin-path* ]]; then echo "$PWD/bin"; fi ;;
    plutil)
        case "$2" in
            CFBundleIdentifier) echo io.github.study8677.HeadlessGuard ;;
            CFBundleShortVersionString) echo 0.1.0 ;;
            *) exit 1 ;;
        esac ;;
    uname) echo arm64 ;;
    mv)
        if [[ "${FAIL_PUBLISH:-}" == yes && "$1" == */.headless-guard.*/Headless\ Guard.app ]]; then
            exit 1
        fi
        /bin/mv "$@" ;;
    codesign)
        if [[ "${FAIL_VERIFY:-}" == yes && "$1" == --verify ]]; then exit 1; fi ;;
    iconutil|sips) echo icon > "${!#}" ;;
    ditto)
        if [[ "$1" == -c ]]; then echo archive > "${!#}"; else cp -R "$1" "$2"; fi ;;
    open) echo "$1" > "$OPEN_LOG" ;;
    *) exit 1 ;;
esac
"""


class PackagingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="headless guard ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for folder in ("scripts", "packaging"):
            shutil.copytree(ROOT / folder, self.root / folder)
        shutil.copy2(ROOT / "LICENSE", self.root)
        tools = self.root / "bin"
        tools.mkdir()
        (tools / "HeadlessGuardApp").write_text("new")
        for name in ("swift", "plutil", "uname", "mv", "codesign", "sips", "iconutil", "ditto", "open"):
            tool = tools / name
            tool.write_text(STUB)
            tool.chmod(0o755)
        self.dist = self.root / "dist"
        self.install = self.root / "Apps"
        self.opened = self.root / "opened"
        self.env = dict(os.environ, PATH=f"{tools}:/usr/bin:/bin", OPEN_LOG=str(self.opened),
                        HEADLESS_GUARD_INSTALL_DIR=str(self.install), FAIL_VERIFY="", FAIL_PUBLISH="")

    def script(self, name, *args, expected=0):
        result = subprocess.run(
            [self.root / "scripts" / name, *args], cwd=self.root, env=self.env,
            timeout=20, capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, expected, result.stderr)

    def test_invalid_versions_stop_before_build(self):
        for version in ("", "../bad", "1.0", "0.1.0-beta", "0.1.1"):
            self.script("package-release.sh", version, expected=64)
        self.assertFalse(self.dist.exists())

    def test_archive_and_checksum(self):
        self.script("package-release.sh")
        archive = self.dist / "HeadlessGuard-v0.1.0-macOS-arm64.zip"
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        self.assertEqual((self.dist / "SHA256SUMS.txt").read_text(), f"{digest}  {archive.name}\n")
        self.assertFalse(list(self.dist.glob(".package.*")))

    def test_symlinks_are_refused(self):
        self.dist.symlink_to(self.root, target_is_directory=True)
        self.script("build-app.sh", expected=1)
        self.install.mkdir()
        (self.install / "Headless Guard.app").symlink_to(self.root, target_is_directory=True)
        self.script("install.sh", expected=1)
        self.assertFalse(self.opened.exists())

    def test_failed_verification_keeps_existing_bundle(self):
        self.script("build-app.sh")
        app = self.dist / "Headless Guard.app"
        marker = app / "previous"
        marker.touch()
        self.env["FAIL_VERIFY"] = "yes"
        self.script("build-app.sh", expected=1)
        self.assertTrue(marker.exists())
        self.assertFalse(list(self.dist.glob(".headless-guard.*")))

    def test_failed_publish_rolls_back(self):
        self.script("build-app.sh")
        marker = self.dist / "Headless Guard.app/previous"
        marker.touch()
        self.env["FAIL_PUBLISH"] = "yes"
        self.script("build-app.sh", expected=1)
        self.assertTrue(marker.exists())
        self.assertFalse(list(self.dist.glob(".headless-guard.*")))

    def test_install_replaces_instead_of_merging(self):
        self.script("install.sh")
        app = self.install / "Headless Guard.app"
        (app / "obsolete").touch()
        self.script("install.sh")
        self.assertFalse((app / "obsolete").exists())
        self.assertEqual(self.opened.read_text().strip(), str(app))
        self.assertTrue((app / "Contents/Resources/LICENSE").exists())


if __name__ == "__main__":
    unittest.main()
