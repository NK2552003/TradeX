const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const indexHtml = fs.readFileSync('web/index.html', 'utf8');
const bootstrapJs = fs.readFileSync('web/flutter_bootstrap.js', 'utf8');

function extractOAuthHeadScript(html) {
  const matches = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
  const target = matches.find((m) =>
    m[1].includes('__ajConsumeOAuthCallbackHref'),
  );
  assert.ok(target, 'Expected OAuth capture head script in web/index.html');
  return target[1];
}

const oauthHeadScript = extractOAuthHeadScript(indexHtml);

function runHeadScript(href) {
  const parsed = new URL(href);
  const replaced = [];
  const win = {
    location: {
      href: parsed.href,
      hash: parsed.hash,
      pathname: parsed.pathname,
      search: parsed.search,
    },
    history: {
      replaceState(_state, _title, nextUrl) {
        replaced.push(nextUrl);
      },
    },
  };
  vm.runInNewContext(oauthHeadScript, {
    window: win,
    URL,
    URLSearchParams,
  });
  return { win, replaced };
}

test('captures direct Google OIDC #id_token href before routing and consumes it only once', () => {
  const callbackHref =
    'https://app.alphajournal.in/auth/callback#state=csrf_123&id_token=jwt.payload.sig&token_type=Bearer';
  const { win, replaced } = runHeadScript(callbackHref);

  assert.equal(win.__ajNativeAuthHandoff, undefined);
  assert.equal(replaced.length, 0);
  assert.equal(win.__ajConsumeOAuthCallbackHref(), callbackHref);
  // Single-use: subsequent calls must never retain or leak the raw token href.
  assert.equal(win.__ajConsumeOAuthCallbackHref(), null);
});

test('hands native app_return=1 PKCE callbacks back via alphajournal:// and strips untrusted query params', () => {
  const callbackHref =
    'https://app.alphajournal.in/auth/callback?app_return=1&code=pkce_code_99&state=st_1&evil=javascript:alert(1)';
  const { win, replaced } = runHeadScript(callbackHref);

  assert.equal(win.__ajNativeAuthHandoff, true);
  assert.deepEqual(replaced, ['/auth/callback?app_return=1']);
  const nativeUrl = win.__ajGetNativeReturnUrl();
  assert.equal(
    nativeUrl,
    'alphajournal://auth/callback?code=pkce_code_99&state=st_1',
  );
  assert.doesNotMatch(nativeUrl, /evil|javascript/i);
});

test('hands native connected-account settings_security callbacks back to the native app', () => {
  const callbackHref =
    'https://app.alphajournal.in/settings_security?app_return=1&code=link_code_42';
  const { win, replaced } = runHeadScript(callbackHref);

  assert.equal(win.__ajNativeAuthHandoff, true);
  assert.deepEqual(replaced, ['/settings_security?app_return=1']);
  assert.equal(
    win.__ajGetNativeReturnUrl(),
    'alphajournal://settings_security?code=link_code_42',
  );
});

test('flutter_bootstrap.js skips booting Flutter Web during native app auth handoff', () => {
  assert.match(
    bootstrapJs,
    /if\s*\(\s*window\.__ajNativeAuthHandoff\s*===\s*true\s*\)\s*\{\s*return;\s*\}/,
  );
});
