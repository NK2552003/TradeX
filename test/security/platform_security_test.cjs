const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const root = process.cwd();
const read = (relativePath) =>
  fs.readFileSync(path.join(root, relativePath), 'utf8');

test('native identity and AlphaJournal callbacks are consistent', () => {
  const constants = read('lib/core/config/app_constants.dart');
  assert.match(read('pubspec.yaml'), /^name: alphajournal$/m);
  assert.match(read('lib/app.dart'), /class AlphaJournalApp extends StatefulWidget/);
  assert.match(constants, /https:\/\/app\.alphajournal\.in\/auth\/callback/);
  assert.match(constants, /alphajournal:\/\/auth\/callback/);
  assert.match(
    constants,
    /https:\/\/app\.alphajournal\.in\/auth\/forgot-password/,
  );

  for (const file of [
    'lib/features/auth/presentation/pages/login_page.dart',
    'lib/features/auth/presentation/pages/signup_page.dart',
    'lib/features/auth/data/services/google_direct_oauth_service.dart',
    'lib/features/auth/data/services/supabase_auth_backend_service.dart',
    'lib/features/auth/data/repositories/supabase_auth_otp_repository.dart',
    'lib/features/settings/data/repositories/profile_settings_repository.dart',
  ]) {
    assert.doesNotMatch(read(file), /alphajournal:\/\/auth\/callback/);
  }
  assert.doesNotMatch(
    read('scripts/prepare_client_config.py'),
    /GOOGLE_CLIENT_SECRET/,
  );
  assert.equal(
    fs.existsSync(path.join(root, 'web/icons/google-oauth-logo-120.png')),
    true,
  );

  assert.match(read('supabase/config.toml'), /alphajournal:\/\/auth\/callback/);
  assert.doesNotMatch(read('supabase/config.toml'), /tradex:\/\//);

  const androidBuild = read('android/app/build.gradle.kts');
  assert.match(androidBuild, /applicationId = "com\.nk2552003\.alphajournal"/);
  assert.match(androidBuild, /namespace = "com\.nk2552003\.alphajournal"/);
  assert.match(
    read('ios/Runner.xcodeproj/project.pbxproj'),
    /PRODUCT_BUNDLE_IDENTIFIER = com\.nk2552003\.alphajournal;/,
  );
  assert.match(
    read('web/manifest.json'),
    /"id": "com\.nk2552003\.alphajournal"/,
  );
  assert.match(
    read('macos/Runner/Configs/AppInfo.xcconfig'),
    /PRODUCT_NAME = AlphaJournal/,
  );
  assert.match(read('windows/runner/main.cpp'), /L"AlphaJournal"/);
  assert.match(read('linux/runner/my_application.cc'), /"AlphaJournal"/);
  assert.equal(
    fs.existsSync(
      path.join(
        root,
        'android/app/src/main/kotlin/com/nk2552003/alphajournal/MainActivity.kt',
      ),
    ),
    true,
  );
});

test('mobile transports explicitly reject cleartext traffic', () => {
  const manifest = read('android/app/src/main/AndroidManifest.xml');
  assert.match(manifest, /android:usesCleartextTraffic="false"/);
  assert.match(manifest, /android:networkSecurityConfig="@xml\/network_security_config"/);
  assert.equal(
    (manifest.match(/<intent-filter android:autoVerify="true">/g) || []).length,
    6,
  );
  assert.match(
    read('android/app/src/main/res/xml/network_security_config.xml'),
    /cleartextTrafficPermitted="false"/,
  );

  const plist = read('ios/Runner/Info.plist');
  assert.match(plist, /<key>NSAppTransportSecurity<\/key>/);
  assert.match(plist, /<key>NSAllowsArbitraryLoads<\/key>\s*<false\/>/);
});

test('web deployment declares transport and content security headers', () => {
  const headers = read('web/_headers');
  assert.match(headers, /Strict-Transport-Security:/);
  assert.match(headers, /Content-Security-Policy:/);
  assert.match(headers, /frame-ancestors 'none'/);
  assert.match(headers, /object-src 'none'/);
  assert.match(headers, /script-src[^;]*https:\/\/www\.gstatic\.com/);
  assert.match(headers, /connect-src[^;]*https:\/\/www\.gstatic\.com/);
});

test('authenticated Edge Functions do not publish wildcard CORS', () => {
  const files = [
    'supabase/functions/admin-delete-user/index.ts',
    'supabase/functions/ai-chat/index.ts',
    'supabase/functions/ai-gateway/index.ts',
    'supabase/functions/ai-voice/index.ts',
    'supabase/functions/ai-voice/voice.ts',
    'supabase/functions/create-business-checkout/index.ts',
    'supabase/functions/note-ai-refactor/index.ts',
  ];
  for (const file of files) {
    assert.doesNotMatch(
      read(file),
      /Access-Control-Allow-Origin['"]?\s*:\s*['"]\*['"]/,
      file,
    );
  }
  assert.match(read('supabase/functions/_shared/cors.ts'), /PRODUCTION_ORIGINS/);
});

test('database migration removes implicit SECURITY DEFINER execution', () => {
  const migration = read(
    'supabase/migrations/20261119030000_security_hardening.sql',
  );
  assert.match(migration, /REVOKE CREATE ON SCHEMA public FROM PUBLIC/);
  assert.match(
    migration,
    /ALTER DEFAULT PRIVILEGES IN SCHEMA public[\s\S]*REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC/,
  );
  assert.match(migration, /public\.public_document\(text,\s*uuid\)/);
  assert.match(migration, /public\.is_admin_caller\(\)/);
});

test('Git ignore policy keeps build inputs and excludes local secrets', () => {
  const rootIgnore = read('.gitignore');
  const androidIgnore = read('android/.gitignore');
  const wrapperProperties = read(
    'android/gradle/wrapper/gradle-wrapper.properties',
  );

  assert.match(rootIgnore, /^\.env\.\*$/m);
  assert.match(rootIgnore, /^!\.env\.example$/m);
  assert.match(rootIgnore, /^assets\/config\/client\.env$/m);
  assert.match(rootIgnore, /^node_modules\/$/m);
  assert.match(rootIgnore, /^supabase\/\.temp\/$/m);
  assert.doesNotMatch(rootIgnore, /^!\.github\/\*\*$/m);
  assert.doesNotMatch(rootIgnore, /^!lib\/.*\*\*$/m);
  assert.doesNotMatch(rootIgnore, /android\/gradlew(?:\.bat)?$/m);
  assert.doesNotMatch(rootIgnore, /android\/.*gradle-wrapper\.jar$/m);
  assert.doesNotMatch(androidIgnore, /^\/gradlew(?:\.bat)?$/m);
  assert.doesNotMatch(androidIgnore, /^gradle-wrapper\.jar$/m);
  assert.match(
    wrapperProperties,
    /^distributionSha256Sum=[a-f0-9]{64}$/m,
  );
  assert.match(
    wrapperProperties,
    /distributionSha256Sum=b84e04fa845fecba48551f425957641074fcc00a88a84d2aae5808743b35fc85/,
  );
  for (const file of [
    'android/gradlew',
    'android/gradlew.bat',
    'android/gradle/wrapper/gradle-wrapper.jar',
  ]) {
    assert.equal(fs.existsSync(path.join(root, file)), true, file);
  }
  const wrapperHash = crypto
    .createHash('sha256')
    .update(
      fs.readFileSync(
        path.join(root, 'android/gradle/wrapper/gradle-wrapper.jar'),
      ),
    )
    .digest('hex');
  assert.equal(
    wrapperHash,
    '16caeaf66d57a0d1d2087fef6a97efa62de8da69afa5b908f40db35afc4342da',
  );
});

test('E2EE private keys are never persisted to cross-subdomain cookies', () => {
  const pmService = read('lib/core/security/private_message_service.dart');
  assert.doesNotMatch(pmService, /setFlag\(\s*_handoffKeyCookie/);
  assert.doesNotMatch(pmService, /setFlag\(\s*_handoffDataCookie/);
  assert.match(pmService, /removeFlag\(_handoffDataCookie\)/);
  assert.match(pmService, /removeFlag\(_handoffKeyCookie\)/);
});

test('Edge Functions enforce JWT auth, paid market entitlements, AI voice quota, server test-mode gate, and constant-time secrets', () => {
  const configToml = read('supabase/config.toml');
  assert.match(
    configToml,
    /\[functions\.market-quote-proxy\]\s*\nverify_jwt\s*=\s*true/,
  );

  const marketProxy = read('supabase/functions/market-quote-proxy/index.ts');
  assert.match(marketProxy, /authenticateMarketCaller/);
  assert.match(marketProxy, /get_my_admin_access/);
  assert.match(marketProxy, /FREE_PREVIEW_SYMBOLS/);
  assert.match(marketProxy, /checkRateLimit/);

  const aiVoice = read('supabase/functions/ai-voice/index.ts');
  assert.match(aiVoice, /reserve_ai_request/);
  assert.match(aiVoice, /finish_ai_request/);

  const checkout = read('supabase/functions/create-business-checkout/index.ts');
  assert.match(checkout, /isTestCheckoutAllowedByServerEnv/);

  const rcWebhook = read('supabase/functions/revenuecat-webhook/index.ts');
  assert.match(rcWebhook, /timingSafeEqualString/);

  const pushDispatch = read('supabase/functions/push-dispatch/index.ts');
  assert.match(pushDispatch, /timingSafeEqualString/);

  const aiChat = read('supabase/functions/ai-chat/index.ts');
  assert.match(aiChat, /ALLOWED_PERSONAS/);
  assert.doesNotMatch(aiChat, /adminClient\.from\('trader_notes'\)/);
  assert.doesNotMatch(aiChat, /adminClient\.from\('strategies'\)/);

  const headers = read('web/_headers');
  assert.doesNotMatch(headers, /connect-src[^;]*\shttps:\s/);
  assert.doesNotMatch(headers, /connect-src[^;]*\swss:\s/);
});

test('comprehensive security migration closes critical and high database bypasses', () => {
  const migration = read(
    'supabase/migrations/20261203010000_comprehensive_security_hardening.sql',
  );
  assert.match(migration, /REVOKE SELECT ON public\.profiles FROM PUBLIC, anon, authenticated/);
  assert.match(migration, /public\.verify_my_admin_clearance\(p_admin_key text\)/);
  assert.match(migration, /REVOKE INSERT ON public\.notifications FROM PUBLIC, anon, authenticated/);
  assert.match(migration, /DROP POLICY IF EXISTS ai_insights_public_read ON public\.ai_insights/);
  assert.match(migration, /CREATE POLICY organization_members_insert/);
  assert.match(migration, /tradex_private\.effective_tier\(effective_user_id\)/);
  assert.match(migration, /OLD\.moderation_status = 'rejected'/);
  assert.match(migration, /REVOKE INSERT, UPDATE, DELETE ON public\.user_device_sessions/);
  assert.match(migration, /WHERE id = 'avatars'/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.approve_affiliate_application[\s\S]*?IF NOT tradex_private\.is_admin\(\)/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.review_affiliate_application[\s\S]*?IF NOT tradex_private\.is_admin\(\)/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION private\.provision_profile_for_user/);
  assert.doesNotMatch(migration, /\(v_meta->>'terms_accepted_at'\)::timestamptz/);
});

test('release builds silence debug logs, strip debug info/maps, and enforce CI hygiene gates', () => {
  const mainDart = read('lib/main.dart');
  assert.match(mainDart, /if \(kReleaseMode\)\s*\{\s*debugPrint = \(String\? message, \{int\? wrapWidth\}\) \{\};/);
  assert.match(mainDart, /FlutterError\.onError = \(FlutterErrorDetails details\) \{\s*if \(kReleaseMode\) \{\s*return;\s*\}/);
  assert.match(mainDart, /debugPaintBaselinesEnabled = false;/);
  assert.match(mainDart, /debugPaintSizeEnabled = false;/);
  assert.match(mainDart, /debugPaintPointersEnabled = false;/);
  assert.match(mainDart, /debugRepaintRainbowEnabled = false;/);

  // Ensure no unguarded raw print() calls exist anywhere in lib/
  const walkDartFiles = (dir) => {
    const out = [];
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        out.push(...walkDartFiles(full));
      } else if (entry.isFile() && entry.name.endsWith('.dart')) {
        out.push(full);
      }
    }
    return out;
  };
  for (const dartFile of walkDartFiles(path.join(root, 'lib'))) {
    const src = fs.readFileSync(dartFile, 'utf8');
    assert.doesNotMatch(
      src,
      /(?<![A-Za-z0-9_.])print\s*\(/,
      `Unexpected raw print() in ${path.relative(root, dartFile)}`,
    );
  }

  const envConfig = read('lib/core/config/env_config.dart');
  assert.match(envConfig, /revenueCatTestApiKey\s*=>\s*kReleaseMode \? ''/);
  assert.match(envConfig, /razorpayTestKeyId\s*=>\s*kReleaseMode \? ''/);
  assert.match(envConfig, /kReleaseMode && liveOrConfigured\.startsWith\('rzp_test_'\)/);

  const androidBuild = read('android/app/build.gradle.kts');
  assert.match(androidBuild, /isDebuggable = false/);
  assert.match(androidBuild, /isMinifyEnabled = true/);
  assert.match(androidBuild, /isShrinkResources = true/);
  assert.match(androidBuild, /includeInApk = false/);
  assert.match(androidBuild, /includeInBundle = false/);
  assert.match(androidBuild, /vcsInfo\s*\{\s*include = false/);
  assert.match(androidBuild, /BUNDLE-METADATA\/com\.android\.tools\.build\.obfuscation\//);

  const proguard = read('android/app/proguard-rules.pro');
  assert.match(proguard, /-dontwarn com\.google\.android\.play\.core\.\*\*/);
  assert.match(proguard, /-assumenosideeffects class android\.util\.Log/);
  assert.match(proguard, /public static int d\(\.\.\.\);/);
  assert.match(proguard, /public static int v\(\.\.\.\);/);

  for (const xcconfig of [
    'macos/Runner/Configs/Release.xcconfig',
    'ios/Flutter/Release.xcconfig',
  ]) {
    const content = read(xcconfig);
    assert.match(content, /DEBUG_INFORMATION_FORMAT = dwarf-with-dsym/, xcconfig);
    assert.match(content, /DEPLOYMENT_POSTPROCESSING = YES/, xcconfig);
    assert.match(content, /STRIP_INSTALLED_PRODUCT = YES/, xcconfig);
    assert.match(content, /COPY_PHASE_STRIP = YES/, xcconfig);
  }

  const webScript = read('scripts/release/package_web.sh');
  assert.match(webScript, /--no-source-maps/);
  assert.match(webScript, /--tree-shake-icons/);
  assert.match(webScript, /verify_release_hygiene\.py --scrub-web/);
  assert.match(webScript, /verify_release_hygiene\.py/);

  const hygieneScript = read('scripts/release/verify_release_hygiene.py');
  assert.match(hygieneScript, /sourceMappingURL/);
  assert.match(hygieneScript, /\.symbols/);
  assert.match(hygieneScript, /\.pdb/);
  assert.match(hygieneScript, /\.dsym/);

  for (const nativeScript of [
    'scripts/release/package_android.sh',
    'scripts/release/package_macos.sh',
    'scripts/release/package_ios.sh',
    'scripts/release/package_linux.sh',
  ]) {
    const content = read(nativeScript);
    assert.match(content, /--obfuscate/, nativeScript);
    assert.match(content, /--split-debug-info/, nativeScript);
    assert.match(content, /--no-obfuscate is forbidden in CI release builds/, nativeScript);
    assert.match(content, /verify_release_hygiene\.py/, nativeScript);
  }

  const androidScript = read('scripts/release/package_android.sh');
  assert.match(androidScript, /mapping\.txt/);

  const winScript = read('scripts/release/package_windows.ps1');
  assert.match(winScript, /--obfuscate/);
  assert.match(winScript, /--split-debug-info=/);
  assert.match(winScript, /-NoObfuscate is forbidden in CI release builds/);
  assert.match(winScript, /native-pdb/);
  assert.match(winScript, /verify_release_hygiene\.py/);

  const inno = read('packaging/windows/alphajournal.iss');
  assert.match(inno, /Excludes:\s*"\*\.pdb/);

  const releaseWorkflow = read('.github/workflows/release.yml');
  assert.match(releaseWorkflow, /verify_release_hygiene\.py --require-production dist/);
  assert.match(releaseWorkflow, /verify_release_hygiene\.py --require-production build\/web/);
  assert.match(releaseWorkflow, /ALLOW_DEBUG_SIGNED_RELEASE:\s*\$\{\{\s*steps\.android-signing\.outputs\.allow_debug_fallback\s*\}\}/);
  assert.match(releaseWorkflow, /IS_PRERELEASE:\s*\$\{\{\s*needs\.prepare\.outputs\.is_prerelease\s*\}\}/);

  const copilotWorkflow = read('.github/workflows/copilot.yml');
  assert.match(copilotWorkflow, /flutter build web --release --no-source-maps/);
  assert.match(
    copilotWorkflow,
    /verify_release_hygiene\.py --scrub-web --require-production build\/web/,
  );
});
