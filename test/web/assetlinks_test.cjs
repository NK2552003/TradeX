const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');

const statementPath = 'web/.well-known/assetlinks.json';
const statement = JSON.parse(fs.readFileSync(statementPath, 'utf8'));
const headers = fs.readFileSync('web/_headers', 'utf8');

test('Digital Asset Links statement matches the Android package and three signing keys', () => {
  assert.equal(statement.length, 1);
  assert.deepEqual(statement[0].relation, [
    'delegate_permission/common.handle_all_urls',
    'delegate_permission/common.get_login_creds',
  ]);
  assert.equal(statement[0].target.namespace, 'android_app');
  assert.equal(statement[0].target.package_name, 'com.nk2552003.alphajournal');
  assert.deepEqual(statement[0].target.sha256_cert_fingerprints, [
    'EC:A1:90:CF:A3:63:8A:9F:B1:66:6B:30:D3:08:F4:EE:D2:8C:91:6A:79:87:89:AD:F0:3D:8B:09:B6:2D:5A:FA',
    '5E:83:BC:56:97:AB:35:AA:4E:A1:63:8C:62:35:EB:A2:68:33:A9:3E:70:B9:C3:BB:40:9E:DC:51:35:9A:77:41',
    'FE:B5:8F:90:F4:00:D1:4D:DE:08:3E:70:D9:26:BB:13:DD:01:CC:81:80:78:F3:98:5D:31:0A:96:75:81:0E:30',
  ]);
});

test('Cloudflare Pages serves the statement as JSON with a short public cache', () => {
  assert.match(headers, /^\/\\\.well-known\/assetlinks\\\.json\n  Content-Type: application\/json; charset=utf-8\n  Cache-Control: public, max-age=300$/m);
});
