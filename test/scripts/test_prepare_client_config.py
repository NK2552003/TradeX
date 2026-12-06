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

    def test_exports_public_push_and_firebase_keys_but_excludes_server_push_secrets(self):
        result = config.export_public_settings(
            '',
            {
                'WEB_PUSH_PUBLIC_KEY': 'vapid-pub-123',
                'FIREBASE_API_KEY': 'fb-public-api',
                'FIREBASE_APP_ID': '1:123:android:abc',
                'FIREBASE_IOS_APP_ID': '1:123:ios:def',
                'FIREBASE_MESSAGING_SENDER_ID': '123456',
                'FIREBASE_PROJECT_ID': 'alphajournal-prod',
                'FIREBASE_IOS_BUNDLE_ID': 'com.nk2552003.alphajournal',
                # Server secrets MUST NEVER leak into client.env
                'WEB_PUSH_PRIVATE_KEY': 'top-secret-vapid-priv',
                'FIREBASE_SERVICE_ACCOUNT': '{"private_key":"secret"}',
                'PUSH_DISPATCH_SECRET': 'dispatch-bearer-secret',
            },
        )
        self.assertIn('WEB_PUSH_PUBLIC_KEY=vapid-pub-123', result)
        self.assertIn('FIREBASE_PROJECT_ID=alphajournal-prod', result)
        self.assertIn('FIREBASE_IOS_APP_ID=1:123:ios:def', result)
        self.assertNotIn('top-secret-vapid-priv', result)
        self.assertNotIn('FIREBASE_SERVICE_ACCOUNT', result)
        self.assertNotIn('PUSH_DISPATCH_SECRET', result)


if __name__ == '__main__':
    unittest.main()
