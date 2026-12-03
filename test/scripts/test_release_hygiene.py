"""Regression tests for AlphaJournal release hygiene auditing and production config sanitization."""

from __future__ import annotations

import io
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
sys.path.insert(0, str(ROOT / "scripts" / "release"))

import prepare_client_config as client_config
import verify_release_hygiene as hygiene


class ReleaseHygieneTests(unittest.TestCase):
    def test_clean_web_dir_and_release_archives_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            web_dir = root / "web"
            (web_dir / "assets" / "assets" / "config").mkdir(parents=True)
            (web_dir / "index.html").write_text("<!doctype html><html></html>", encoding="utf-8")
            (web_dir / "main.dart.js").write_text("console.error('ok');", encoding="utf-8")
            (web_dir / "assets" / "assets" / "config" / "client.env").write_text(
                "ENVIRONMENT=production\n"
                "SUPABASE_URL=https://example.supabase.co\n"
                "SUPABASE_ANON_KEY=public-anon-key\n"
                "RAZORPAY_KEY_ID=rzp_live_abc123\n",
                encoding="utf-8",
            )

            zip_path = root / "AlphaJournal-1.0.0-web.zip"
            with zipfile.ZipFile(zip_path, "w") as zf:
                zf.writestr("index.html", "<html></html>")
                zf.writestr("main.dart.js", "(function(){})();")
                zf.writestr(
                    "assets/assets/config/client.env",
                    "ENVIRONMENT=production\nSUPABASE_URL=https://example.supabase.co\n",
                )

            tar_path = root / "AlphaJournal-1.0.0-web.tar.gz"
            with tarfile.open(tar_path, "w:gz") as tf:
                payload = b"(function(){})();"
                info = tarfile.TarInfo("main.dart.js")
                info.size = len(payload)
                tf.addfile(info, io.BytesIO(payload))

            self.assertEqual(
                hygiene.main(["--require-production", str(web_dir), str(zip_path), str(tar_path)]),
                0,
            )

    def test_rejects_loose_debug_info_source_maps_and_mapping_files(self):
        bad_files = [
            "main.dart.js.map",
            "main.dart.js.deps",
            "app.android-arm64.symbols",
            "AlphaJournal.pdb",
            "AlphaJournal.exp",
            "AlphaJournal.ilk",
            "AlphaJournal.debug",
            "mapping.txt",
            ".env",
            "key.properties",
            "upload-keystore.jks",
            ".DS_Store",
            "AlphaJournal-1.0.0-android-symbols.tar.gz",
            "AlphaJournal.app.dSYM/Contents/Info.plist",
        ]
        for rel in bad_files:
            with self.subTest(rel=rel), tempfile.TemporaryDirectory() as tmp:
                path = Path(tmp) / rel
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("dummy", encoding="utf-8")
                violations, _ = hygiene.inspect_target(Path(tmp))
                self.assertTrue(violations, f"Expected violation for {rel}")

    def test_rejects_debug_artifacts_hidden_inside_zip_and_tar_archives(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad_zip = root / "AlphaJournal-1.0.0-windows-x64-portable.zip"
            with zipfile.ZipFile(bad_zip, "w") as zf:
                zf.writestr("AlphaJournal.exe", b"MZ")
                zf.writestr("AlphaJournal.pdb", b"PDB")
                zf.writestr("__MACOSX/._AlphaJournal", b"junk")

            violations, _ = hygiene.inspect_target(bad_zip)
            self.assertTrue(any(".pdb" in v for v in violations))
            self.assertTrue(any("__MACOSX" in v for v in violations))

            bad_tar = root / "AlphaJournal-1.0.0-web.tar.gz"
            with tarfile.open(bad_tar, "w:gz") as tf:
                js_body = b"function a(){}\n//# sourceMappingURL=main.dart.js.map\n"
                info = tarfile.TarInfo("main.dart.js")
                info.size = len(js_body)
                tf.addfile(info, io.BytesIO(js_body))

            tar_violations, _ = hygiene.inspect_target(bad_tar)
            self.assertTrue(any("sourceMappingURL" in v for v in tar_violations))

    def test_aab_allows_play_store_symbol_table_only_and_rejects_proguard_map_and_apk_symbols(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            clean_aab = root / "AlphaJournal-1.0.0-android.aab"
            with zipfile.ZipFile(clean_aab, "w") as zf:
                zf.writestr("BundleConfig.pb", b"cfg")
                zf.writestr(
                    "BUNDLE-METADATA/com.android.tools.build.debugsymbols/arm64-v8a/libapp.so.sym",
                    b"symtab",
                )
            aab_violations, _ = hygiene.inspect_target(clean_aab)
            self.assertEqual(aab_violations, [])

            leaky_aab = root / "AlphaJournal-1.0.0-leaky-android.aab"
            with zipfile.ZipFile(leaky_aab, "w") as zf:
                zf.writestr(
                    "BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map",
                    b"a -> b",
                )
            leaky_violations, _ = hygiene.inspect_target(leaky_aab)
            self.assertTrue(any("proguard.map" in v for v in leaky_violations))

            leaky_apk = root / "AlphaJournal-1.0.0-android-universal.apk"
            with zipfile.ZipFile(leaky_apk, "w") as zf:
                zf.writestr("lib/arm64-v8a/libapp.so.sym", b"symtab")
            apk_violations, _ = hygiene.inspect_target(leaky_apk)
            self.assertTrue(any(".so.sym" in v for v in apk_violations))

    def test_rejects_server_secrets_and_production_test_keys_in_client_env(self):
        secret_env = (
            "ENVIRONMENT=production\n"
            "OPEN_AI_KEY=sk-secret-value\n"
            "SUPABASE_SERVICE_ROLE_KEY=eyJ-service\n"
        )
        violations = hygiene.check_client_env_content(
            secret_env, "client.env", require_production=True
        )
        self.assertTrue(any("OPEN_AI_KEY" in v for v in violations))
        self.assertTrue(any("SUPABASE_SERVICE_ROLE_KEY" in v for v in violations))
        # Ensure raw secret values are never echoed into diagnostic output
        for v in violations:
            self.assertNotIn("sk-secret-value", v)
            self.assertNotIn("eyJ-service", v)

        test_key_env = (
            "ENVIRONMENT=production\n"
            "REVENUECAT_TEST_API_KEY=test_rc_key\n"
            "RAZORPAY_TEST_KEY_ID=rzp_test_123\n"
            "RAZORPAY_KEY_ID=rzp_test_456\n"
            "ADSENSE_PREVIEW=true\n"
        )
        prod_violations = hygiene.check_client_env_content(
            test_key_env, "client.env", require_production=True
        )
        self.assertEqual(len(prod_violations), 4)

    def test_prepare_client_config_strips_test_keys_in_production(self):
        source = (
            "SUPABASE_URL=https://example.supabase.co\n"
            "REVENUECAT_TEST_API_KEY=test_rc_123\n"
            "RAZORPAY_TEST_KEY_ID=rzp_test_local\n"
            "RAZORPAY_KEY_ID=rzp_test_override_me\n"
            "OPEN_AI_KEY=sk-never-bundle\n"
        )
        prod_out = client_config.export_public_settings(
            source,
            {"ENVIRONMENT": "production", "RAZORPAY_KEY_ID": "rzp_live_prod123"},
        )
        self.assertIn("ENVIRONMENT=production", prod_out)
        self.assertIn("RAZORPAY_KEY_ID=rzp_live_prod123", prod_out)
        self.assertNotIn("REVENUECAT_TEST_API_KEY", prod_out)
        self.assertNotIn("RAZORPAY_TEST_KEY_ID", prod_out)
        self.assertNotIn("rzp_test_", prod_out)
        self.assertNotIn("OPEN_AI_KEY", prod_out)

        prod_fallback = client_config.export_public_settings(
            source,
            {"ENVIRONMENT": "production"},
        )
        self.assertNotIn("RAZORPAY_KEY_ID=rzp_test_", prod_fallback)

        # Development builds retain test keys for local sandbox testing
        dev_out = client_config.export_public_settings(
            source,
            {"ENVIRONMENT": "development"},
        )
        self.assertIn("REVENUECAT_TEST_API_KEY=test_rc_123", dev_out)
        self.assertIn("RAZORPAY_TEST_KEY_ID=rzp_test_local", dev_out)

    def test_scrub_web_removes_flutter_wasm_symbols_and_midfile_sourcemap_comments(self):
        with tempfile.TemporaryDirectory() as tmp:
            web_dir = Path(tmp) / "web"
            (web_dir / "canvaskit").mkdir(parents=True)
            (web_dir / ".last_build_id").write_text("abc123", encoding="utf-8")
            (web_dir / "canvaskit" / "canvaskit.js.symbols").write_text("sym", encoding="utf-8")
            (web_dir / "main.dart.js.map").write_text("{}", encoding="utf-8")
            (web_dir / "flutter_bootstrap.js").write_text(
                "var a = 1;\n//# sourceMappingURL=flutter.js.map\n" + ("x" * 20000) + "\n",
                encoding="utf-8",
            )

            # Before scrubbing, mid-file sourceMappingURL and .symbols must fail
            before_violations, _ = hygiene.inspect_target(web_dir)
            self.assertTrue(any("sourceMappingURL" in v for v in before_violations))
            self.assertTrue(any(".symbols" in v for v in before_violations))
            self.assertTrue(any(".last_build_id" in v for v in before_violations))

            # --scrub-web cleans and passes cleanly
            rc = hygiene.main(["--scrub-web", str(web_dir)])
            self.assertEqual(rc, 0)
            self.assertFalse((web_dir / ".last_build_id").exists())
            self.assertFalse((web_dir / "canvaskit" / "canvaskit.js.symbols").exists())
            self.assertFalse((web_dir / "main.dart.js.map").exists())
            self.assertNotIn(
                "sourceMappingURL",
                (web_dir / "flutter_bootstrap.js").read_text(encoding="utf-8"),
            )


if __name__ == "__main__":
    unittest.main()
