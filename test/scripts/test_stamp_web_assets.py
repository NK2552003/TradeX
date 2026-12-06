import sys
import tempfile
import unittest
from pathlib import Path

RELEASE_SCRIPTS = Path(__file__).resolve().parents[2] / "scripts" / "release"
sys.path.insert(0, str(RELEASE_SCRIPTS))

import stamp_web_assets  # noqa: E402


SAMPLE_HTML = """<!DOCTYPE html>
<html>
<head>
  <meta name="theme-color" content="#0D0C0B">
  <link rel="preload" as="script" href="flutter_bootstrap.js">
  <script src="nav_transition.js"></script>
  <script src="app_update.js"></script>
  <script src="https://www.gstatic.com/external.js"></script>
</head>
<body>
  <script src="app_install.js"></script>
  <script src="adsense.js"></script>
  <script src="keyboard_viewport.js"></script>
  <script src="push_notifications.js"></script>
  <script src="razorpay_checkout.js"></script>
  <script src="flutter_bootstrap.js" async></script>
</body>
</html>
"""


class StampWebAssetsTest(unittest.TestCase):
    def test_stamps_meta_and_local_scripts_idempotently(self):
        once = stamp_web_assets.stamp_index_html(SAMPLE_HTML, "1.0.0-beta.4+5-fd7ac2b")
        self.assertIn(
            '<meta name="aj-build-id" content="1.0.0-beta.4-5-fd7ac2b">',
            once,
        )
        for name in stamp_web_assets.STAMPED_SCRIPTS:
            self.assertIn(f'{name}?v=1.0.0-beta.4-5-fd7ac2b"', once)
        # External scripts stay untouched.
        self.assertIn('src="https://www.gstatic.com/external.js"', once)

        # Re-stamping replaces prior token rather than duplicating ?v=.
        twice = stamp_web_assets.stamp_index_html(once, "1.0.0-beta.5+6-99aabbcc")
        self.assertEqual(twice.count('name="aj-build-id"'), 1)
        self.assertIn(
            '<meta name="aj-build-id" content="1.0.0-beta.5-6-99aabbcc">',
            twice,
        )
        self.assertNotIn("1.0.0-beta.4-5-fd7ac2b", twice)
        self.assertNotIn("?v=1.0.0-beta.5-6-99aabbcc?v=", twice)

    def test_stamp_web_dir_updates_index_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            web_dir = Path(tmp)
            index = web_dir / "index.html"
            index.write_text(SAMPLE_HTML, encoding="utf-8")
            build_id = stamp_web_assets.stamp_web_dir(web_dir, build_id="2.0.0+10")
            self.assertEqual(build_id, "2.0.0-10")
            self.assertIn('href="flutter_bootstrap.js?v=2.0.0-10"', index.read_text())


if __name__ == "__main__":
    unittest.main()
