from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts'))
import prepare_client_config as config


class ClientConfigTests(unittest.TestCase):
    def test_host_environment_overrides_prefixed_file_and_excludes_secrets(self):
        result = config.export_public_settings(
            'NEXT_PUBLIC_SUPABASE_URL=https://old.test\nOPEN_AI_KEY=private\n',
            {'SUPABASE_URL': 'https://new.test', 'SUPABASE_ANON_KEY': 'public',
             'OPENAI_API_KEY': 'secret', 'SUPABASE_SERVICE_ROLE_KEY': 'private',
             'COPILOT_API_URL': 'https://worker.test'})
        self.assertIn('SUPABASE_URL=https://new.test', result)
        self.assertIn('COPILOT_API_URL=https://worker.test', result)
        self.assertNotIn('old.test', result)
        self.assertNotIn('private', result)
        self.assertNotIn('secret', result)


if __name__ == '__main__':
    unittest.main()
