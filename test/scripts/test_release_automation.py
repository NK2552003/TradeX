"""Regression tests for AlphaJournal release versioning, checksums, changelog, and packaging metadata."""

import json
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT / "scripts" / "release"))

import generate_app_update_manifest as manifest_gen
import generate_changelog as changelog_gen
import generate_checksums as checksums_gen
import version_manager as vm


class VersionManagerTests(unittest.TestCase):
    def test_parses_beta_and_formats_all_platform_versions(self):
        ver = vm.AppVersion.parse("1.0.0-beta+1")
        self.assertEqual(ver.semver, "1.0.0-beta")
        self.assertEqual(ver.core, "1.0.0")
        self.assertEqual(ver.build_number, 1)
        self.assertEqual(ver.tag, "v1.0.0-beta")
        self.assertEqual(ver.channel, "beta")
        self.assertTrue(ver.is_prerelease)
        self.assertEqual(ver.windows_numeric_version, "1.0.0.1")
        self.assertEqual(ver.deb_version, "1.0.0~beta-1")
        self.assertEqual(ver.rpm_version, "1.0.0")
        self.assertEqual(ver.rpm_release, "0.1.beta")

    def test_bumps_prerelease_and_promotes_to_stable(self):
        v1 = vm.AppVersion.parse("1.0.0-beta+1")
        v2 = v1.bump("prerelease", preid="beta")
        self.assertEqual(v2.pubspec_version, "1.0.0-beta.1+2")
        v3 = v2.bump("prerelease", preid="beta")
        self.assertEqual(v3.pubspec_version, "1.0.0-beta.2+3")
        rc1 = v3.bump("prerelease", preid="rc")
        self.assertEqual(rc1.pubspec_version, "1.0.0-rc.1+4")
        stable = rc1.bump("promote-stable")
        self.assertEqual(stable.pubspec_version, "1.0.0+5")
        self.assertFalse(stable.is_prerelease)
        self.assertEqual(stable.channel, "stable")
        self.assertEqual(stable.deb_version, "1.0.0-5")
        self.assertEqual(stable.rpm_release, "5")
        next_beta = stable.bump("prerelease", preid="beta")
        self.assertEqual(next_beta.pubspec_version, "1.0.1-beta.1+6")

    def test_semver_ordering(self):
        ordered = [
            "1.0.0-alpha+1",
            "1.0.0-beta+1",
            "1.0.0-beta.1+2",
            "1.0.0-beta.2+3",
            "1.0.0-rc.1+4",
            "1.0.0+5",
            "1.0.1+6",
        ]
        parsed = [vm.AppVersion.parse(x) for x in ordered]
        self.assertEqual(
            [v.pubspec_version for v in sorted(parsed, key=lambda item: item.sort_key)],
            ordered,
        )

    def test_write_and_read_pubspec_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            pubspec = Path(tmp) / "pubspec.yaml"
            pubspec.write_text("name: alphajournal\nversion: 1.0.0+1\n", encoding="utf-8")
            target = vm.AppVersion.parse("1.0.0-beta+1")
            vm.write_pubspec_app_version(target, pubspec)
            self.assertEqual(
                vm.read_pubspec_app_version(pubspec).pubspec_version, "1.0.0-beta+1"
            )


class ChecksumsAndArtifactsTests(unittest.TestCase):
    def test_classifies_all_target_platforms_and_writes_checksums(self):
        sample_files = [
            "AlphaJournal-1.0.0-beta-macos-arm64.dmg",
            "AlphaJournal-1.0.0-beta-macos-arm64.zip",
            "AlphaJournal-1.0.0-beta-windows-x64-setup.exe",
            "AlphaJournal-1.0.0-beta-windows-x64-portable.zip",
            "AlphaJournal-1.0.0-beta-windows-x64.msix",
            "AlphaJournal-1.0.0-beta-linux-x64.AppImage",
            "AlphaJournal-1.0.0-beta-linux-x64.deb",
            "AlphaJournal-1.0.0-beta-linux-x64.rpm",
            "AlphaJournal-1.0.0-beta-linux-x64.tar.gz",
            "AlphaJournal-1.0.0-beta-android-universal.apk",
            "AlphaJournal-1.0.0-beta-android-arm64-v8a.apk",
            "AlphaJournal-1.0.0-beta-android-armeabi-v7a.apk",
            "AlphaJournal-1.0.0-beta-android-x86_64.apk",
            "AlphaJournal-1.0.0-beta-android.aab",
            "AlphaJournal-1.0.0-beta-ios-unsigned.ipa",
            "AlphaJournal-1.0.0-beta-web.tar.gz",
            "AlphaJournal-1.0.0-beta-web.zip",
        ]
        ver = vm.AppVersion.parse("1.0.0-beta+1")
        with tempfile.TemporaryDirectory() as tmp:
            dist = Path(tmp)
            for name in sample_files:
                (dist / name).write_bytes(f"payload:{name}".encode("utf-8"))

            meta = checksums_gen.collect_artifacts(
                dist,
                version=ver,
                unsigned_platforms={"macos", "windows", "linux", "android", "ios"},
            )
            sums_path, json_path = checksums_gen.write_checksum_outputs(dist, meta)

            self.assertEqual(len(meta["artifacts"]), len(sample_files))
            by_name = {item["filename"]: item for item in meta["artifacts"]}
            self.assertEqual(by_name["AlphaJournal-1.0.0-beta-macos-arm64.dmg"]["platform"], "macos")
            self.assertTrue(by_name["AlphaJournal-1.0.0-beta-macos-arm64.dmg"]["primary"])
            self.assertFalse(by_name["AlphaJournal-1.0.0-beta-macos-arm64.dmg"]["signed"])
            self.assertEqual(by_name["AlphaJournal-1.0.0-beta-windows-x64-setup.exe"]["format"], "exe")
            self.assertTrue(by_name["AlphaJournal-1.0.0-beta-windows-x64-setup.exe"]["primary"])
            self.assertEqual(by_name["AlphaJournal-1.0.0-beta-linux-x64.AppImage"]["format"], "appimage")
            self.assertTrue(by_name["AlphaJournal-1.0.0-beta-linux-x64.AppImage"]["primary"])
            self.assertEqual(by_name["AlphaJournal-1.0.0-beta-android-universal.apk"]["arch"], "universal")
            self.assertTrue(by_name["AlphaJournal-1.0.0-beta-android-universal.apk"]["primary"])
            self.assertEqual(by_name["AlphaJournal-1.0.0-beta-android.aab"]["format"], "aab")
            self.assertEqual(by_name["AlphaJournal-1.0.0-beta-ios-unsigned.ipa"]["platform"], "ios")

            lines = sums_path.read_text(encoding="utf-8").strip().splitlines()
            self.assertEqual(len(lines), len(sample_files))
            for line in lines:
                digest, fname = line.split("  ", 1)
                self.assertEqual(len(digest), 64)
                self.assertIn(fname, by_name)

            # Verify manifest generation from artifacts JSON stays well below 64 KiB
            manifest_out = dist / "app-update.json"
            manifest = manifest_gen.generate_manifest(
                platforms=manifest_gen.PLATFORMS,
                reset_minimum=True,
                tag="v1.0.0-beta",
                artifacts_json=json_path,
                changelog_path=ROOT / "CHANGELOG.md",
                output_path=manifest_out,
            )
            self.assertLess(manifest_out.stat().st_size, 64 * 1024)
            self.assertEqual(
                manifest["platforms"]["macos"]["update_url"],
                "https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-macos-arm64.dmg",
            )
            self.assertEqual(
                manifest["platforms"]["windows"]["update_url"],
                "https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-windows-x64-setup.exe",
            )
            self.assertEqual(
                manifest["platforms"]["linux"]["update_url"],
                "https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-linux-x64.AppImage",
            )
            self.assertEqual(
                manifest["platforms"]["android"]["update_url"],
                "https://play.google.com/store/apps/details?id=com.nk2552003.alphajournal",
            )
            self.assertEqual(
                manifest["platforms"]["web"]["update_url"],
                "https://app.alphajournal.in",
            )


class ChangelogAndPackagingTests(unittest.TestCase):
    def test_promote_changelog_and_render_release_notes(self):
        sample = (
            "# Changelog\n\n"
            "## [Unreleased]\n\n"
            "### Added\n\n"
            "- Multi-platform CI/CD release pipeline.\n\n"
            "## Release entry template\n\n"
            "template body\n"
        )
        ver = vm.AppVersion.parse("1.0.0-beta+1")
        promoted = changelog_gen.promote_changelog(
            sample, version=ver, release_date="2026-12-02"
        )
        self.assertIn("## [Unreleased]", promoted)
        self.assertIn("## [1.0.0-beta] - 2026-12-02", promoted)
        self.assertIn(
            "[1.0.0-beta]: https://github.com/NK2552003/TradeX/releases/tag/v1.0.0-beta",
            promoted,
        )
        # Idempotent if run twice
        self.assertEqual(
            changelog_gen.promote_changelog(promoted, version=ver, release_date="2026-12-02"),
            promoted,
        )

        notes = changelog_gen.render_release_notes(
            version=ver,
            changelog_text=promoted,
            artifacts_meta={
                "artifacts": [
                    {
                        "filename": "AlphaJournal-1.0.0-beta-macos-arm64.dmg",
                        "platform": "macos",
                        "format": "dmg",
                        "arch": "arm64",
                        "size_human": "24.00 MB",
                        "signed": False,
                        "primary": True,
                        "url": "https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-macos-arm64.dmg",
                    },
                    {
                        "filename": "AlphaJournal-1.0.0-beta-windows-x64-setup.exe",
                        "platform": "windows",
                        "format": "exe",
                        "arch": "x64",
                        "size_human": "18.50 MB",
                        "signed": False,
                        "primary": True,
                        "url": "https://github.com/NK2552003/TradeX/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-windows-x64-setup.exe",
                    },
                ]
            },
            commit_sha="abcdef1234567890",
        )
        self.assertIn("AlphaJournal v1.0.0-beta", notes)
        self.assertIn("beta pre-release", notes)
        self.assertIn("Multi-platform CI/CD release pipeline.", notes)
        self.assertIn("AlphaJournal-1.0.0-beta-macos-arm64.dmg", notes)
        self.assertIn("xattr -cr /Applications/AlphaJournal.app", notes)
        self.assertIn("SHA256SUMS.txt", notes)
        # Platforms without attached binaries must not be hardcoded into install notes
        self.assertNotIn("sudo apt install", notes)

    def test_release_notes_cli_accepts_repo_after_subcommand_and_handles_partial_builds(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            artifacts_path = root / "release-artifacts.json"
            out_path = root / "RELEASE_NOTES.md"
            artifacts_path.write_text(
                json.dumps(
                    {
                        "artifacts": [
                            {
                                "filename": "AlphaJournal-1.0.0-beta-windows-x64-setup.exe",
                                "platform": "windows",
                                "format": "exe",
                                "arch": "x64",
                                "size_human": "20.00 MB",
                                "signed": True,
                                "primary": True,
                                "url": "https://github.com/ExampleOrg/App/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-windows-x64-setup.exe",
                            },
                            {
                                "filename": "AlphaJournal-1.0.0-beta-android-universal.apk",
                                "platform": "android",
                                "format": "apk",
                                "arch": "universal",
                                "size_human": "32.00 MB",
                                "signed": True,
                                "primary": True,
                                "url": "https://github.com/ExampleOrg/App/releases/download/v1.0.0-beta/AlphaJournal-1.0.0-beta-android-universal.apk",
                            },
                        ]
                    }
                ),
                encoding="utf-8",
            )
            rc = changelog_gen.main(
                [
                    "release-notes",
                    "--changelog",
                    str(ROOT / "CHANGELOG.md"),
                    "--tag",
                    "v1.0.0-beta",
                    "--repo",
                    "ExampleOrg/App",
                    "--artifacts-json",
                    str(artifacts_path),
                    "--commit-sha",
                    "1234567890abcdef",
                    "--platform-status",
                    "macos=failure",
                    "--platform-status",
                    "windows=success",
                    "--platform-status",
                    "android=success",
                    "--out",
                    str(out_path),
                ]
            )
            self.assertEqual(rc, 0)
            rendered = out_path.read_text(encoding="utf-8")
            self.assertIn("https://github.com/ExampleOrg/App/releases/download/v1.0.0-beta/SHA256SUMS.txt", rendered)
            self.assertIn("Windows, Android", rendered)
            self.assertIn("Platforms Not Attached in This Run", rendered)
            self.assertIn("**macOS:** build `failure`", rendered)
            self.assertNotIn("xattr -cr", rendered)
            self.assertNotIn("Unsigned / Ad-hoc", rendered)
            self.assertIn("Release Highlights & Changelog", rendered)

    def test_secret_redaction_strips_tokens(self):
        leaked = "fixed token=supersecret123 and key sk-live1234567890"
        sanitized = changelog_gen.sanitize_public_text(leaked)
        self.assertNotIn("supersecret123", sanitized)
        self.assertNotIn("sk-live1234567890", sanitized)

    def test_packaging_templates_are_valid_and_branded_alphajournal(self):
        iss = (ROOT / "packaging" / "windows" / "alphajournal.iss").read_text(encoding="utf-8")
        self.assertIn('AppName "AlphaJournal"', iss)
        self.assertIn("Software\\Classes\\alphajournal", iss)
        self.assertNotIn("TradeX.exe", iss)

        appx_template = (
            ROOT / "packaging" / "windows" / "AppxManifest.xml.template"
        ).read_text(encoding="utf-8")
        rendered = appx_template.replace("__WINDOWS_NUMERIC_VERSION__", "1.0.0.1").replace(
            "__APP_VERSION__", "1.0.0-beta"
        )
        ET.fromstring(rendered)

        metainfo = (
            ROOT / "packaging" / "linux" / "com.nk2552003.alphajournal.metainfo.xml"
        ).read_text(encoding="utf-8")
        ET.fromstring(metainfo)

        desktop = (
            ROOT / "packaging" / "linux" / "com.nk2552003.alphajournal.desktop"
        ).read_text(encoding="utf-8")
        self.assertIn("Name=AlphaJournal", desktop)
        self.assertIn("x-scheme-handler/alphajournal;", desktop)

    def test_manifest_generation_is_idempotent_when_semantic_fields_match(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "app-update.json"
            first = manifest_gen.generate_manifest(
                platforms=manifest_gen.PLATFORMS,
                tag="v1.0.0-beta.2",
                changelog_path=ROOT / "CHANGELOG.md",
                output_path=out,
            )
            # Backdate generated_at to prove unchanged re-runs preserve it
            first["generated_at"] = "2026-01-01T00:00:00+00:00"
            out.write_text(json.dumps(first, indent=2) + "\n", encoding="utf-8")

            second = manifest_gen.generate_manifest(
                platforms=manifest_gen.PLATFORMS,
                tag="v1.0.0-beta.2",
                changelog_path=ROOT / "CHANGELOG.md",
                output_path=out,
            )
            self.assertEqual(second["generated_at"], "2026-01-01T00:00:00+00:00")

            # Changing a semantic field refreshes generated_at
            third = manifest_gen.generate_manifest(
                platforms=manifest_gen.PLATFORMS,
                tag="v1.0.0-beta.3",
                changelog_path=ROOT / "CHANGELOG.md",
                output_path=out,
            )
            self.assertNotEqual(third["generated_at"], "2026-01-01T00:00:00+00:00")

    def test_tag_release_workflow_handles_protected_main_with_pr_fallback(self):
        workflow = (ROOT / ".github" / "workflows" / "tag-release.yml").read_text(
            encoding="utf-8"
        )
        self.assertIn("pull-requests: write", workflow)
        self.assertIn("should_release: ${{ steps.publish-tag.outputs.ready == 'true' }}", workflow)
        self.assertIn('RELEASE_BRANCH="chore/release-${TAG}"', workflow)
        self.assertIn("gh pr create", workflow)


if __name__ == "__main__":
    unittest.main()
