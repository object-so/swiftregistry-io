import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import https from 'node:https';
import http from 'node:http';

// Disposable fixtures only: the HTTP backend must be named minio:9000.
// MINIO_ARTIFACT_ENDPOINT points at the TLS edge; MINIO_ARTIFACT_CA_FILE is its fixture CA.
// Run regression, upstream-failure with the fixture stopped, or logs with captured JSON on stdin.
const mode = process.argv[2] ?? 'regression';
assert.ok(['regression', 'upstream-failure', 'logs'].includes(mode), 'Unknown fixture mode');
if (mode === 'logs') {
  const raw = fs.readFileSync(0, 'utf8');
  for (const value of ['EDGE_QUERY_CANARY_ACCESS', 'EDGE_QUERY_CANARY_FAILURE', 'EDGE_HEADER_CANARY', 'EDGE_COOKIE_CANARY', 'EDGE_ERROR_HEADER_CANARY', 'EDGE_ERROR_COOKIE_CANARY', 'X-Amz-Signature=', 'X-Amz-Credential=']) {
    assert.ok(!raw.includes(value), 'Capability or credential appeared in fixture logs');
  }
  const requests = raw.split('\n').flatMap(line => {
    try { const entry = JSON.parse(line); return entry.request ? [entry] : []; }
    catch { return []; }
  });
  assert.ok(requests.some(entry => entry.status === 200), 'Successful access log missing');
  assert.ok(requests.some(entry => entry.status === 403), 'Denied access log missing');
  assert.ok(requests.some(entry => entry.status === 404), 'Blocked route log missing');
  assert.ok(requests.some(entry => entry.logger?.startsWith('http.log.error') && [502, 503].includes(entry.status)), 'Proxy failure log missing');
  for (const entry of requests) {
    assert.ok(entry.request.uri.startsWith('/') && !entry.request.uri.includes('?'), 'Path must remain while query is removed');
    const headers = entry.request.headers ?? {};
    assert.ok(!('Authorization' in headers) && !('Cookie' in headers), 'Credential headers must be removed');
  }
  const transfers = requests.filter(entry => entry.transfer_source === 'signed' && [200, 206].includes(entry.status));
  const full = transfers.find(entry => entry.status === 200 && entry.size === 3);
  assert.ok(full && /^[0-9a-f-]{36}$/.test(full.transfer_reference), 'Signed download measurement is missing');
  const partial = transfers.find(entry => entry.status === 206 && entry.size === 2 && entry.transfer_reference === full.transfer_reference);
  assert.ok(partial && partial.transfer_event && full.transfer_event && partial.transfer_event !== full.transfer_event,
    'A repeated URL must record a distinct delivery event with the actual range response size');
  console.log('Edge access/error logs: path retained; capabilities and credential headers absent');
  process.exit(0);
}
let endpoint;
try { endpoint = new URL(process.env.MINIO_ARTIFACT_ENDPOINT); }
catch { throw new Error('Invalid fixture HTTPS origin'); }
assert.ok(endpoint.protocol === 'https:' && endpoint.pathname === '/' && !endpoint.search && !endpoint.hash && !endpoint.username && !endpoint.password, 'Fixture edge must be an HTTPS origin without credentials, path, query or fragment');
const ca = fs.readFileSync(process.env.MINIO_ARTIFACT_CA_FILE);
const agent = new https.Agent({ keepAlive: true, ca });
const internal = new URL('http://minio:9000');
const internalAgent = new http.Agent({keepAlive:true});
const bucket = 'signed-download-fixture';
const key = `/${bucket}/nested/source%20archive%2Bbuild.zip`;
const bytes = Buffer.from([1, 2, 3]);
const hash = value => crypto.createHash('sha256').update(value).digest('hex');
const hmac = (key, value) => crypto.createHmac('sha256', key).update(value).digest();
const timestamp = date => date.toISOString().replace(/[:-]|\.\d{3}/g, '');
const signingKey = day => hmac(hmac(hmac(hmac('AWS4minioadmin', day), 'us-east-1'), 's3'), 'aws4_request');

function signedHeaders(method, path, body, base = endpoint) {
  const date = timestamp(new Date());
  const day = date.slice(0, 8);
  const scope = `${day}/us-east-1/s3/aws4_request`;
  const payload = hash(body);
  const names = 'host;x-amz-content-sha256;x-amz-date';
  const canonical = [method, path, '', `host:${base.host}\nx-amz-content-sha256:${payload}\nx-amz-date:${date}\n`, names, payload].join('\n');
  const signature = hmac(signingKey(day), ['AWS4-HMAC-SHA256', date, scope, hash(canonical)].join('\n')).toString('hex');
  return {
    'x-amz-date': date,
    'x-amz-content-sha256': payload,
    authorization: `AWS4-HMAC-SHA256 Credential=minioadmin/${scope}, SignedHeaders=${names}, Signature=${signature}`,
  };
}

function signedURL(date = new Date(), method = 'GET', transferReference) {
  const time = timestamp(date);
  const scope = `${time.slice(0, 8)}/us-east-1/s3/aws4_request`;
  const values = {
    'X-Amz-Algorithm': 'AWS4-HMAC-SHA256',
    'X-Amz-Credential': `minioadmin/${scope}`,
    'X-Amz-Date': time,
    'X-Amz-Expires': '60',
    'X-Amz-SignedHeaders': 'host',
    'response-cache-control': 'private, no-store',
  };
  if (transferReference) values['sr-transfer-id'] = transferReference;
  const query = Object.keys(values).sort().map(name => `${name}=${encodeURIComponent(values[name])}`).join('&');
  const canonical = [method, key, query, `host:${endpoint.host}\n`, 'host', 'UNSIGNED-PAYLOAD'].join('\n');
  const signature = hmac(signingKey(time.slice(0, 8)), ['AWS4-HMAC-SHA256', time, scope, hash(canonical)].join('\n')).toString('hex');
  return `${key}?${query}&X-Amz-Signature=${signature}`;
}

function request(method, path, body = Buffer.alloc(0), headers = {}, base = endpoint) {
  return new Promise((resolve, reject) => {
    const req = (base.protocol === 'https:' ? https : http).request(new URL(path, base), {
      method, agent: base.protocol === 'https:' ? agent : internalAgent, headers: { ...headers, 'content-length': body.length },
    }, res => {
      const parts = [];
      let size = 0;
      res.on('data', part => {
        size += part.length;
        if (size > 65536) req.destroy(new Error('Fixture response too large'));
        else parts.push(part);
      });
      res.on('error', reject);
      res.on('end', () => resolve({ status: res.statusCode, body: Buffer.concat(parts), reused: req.reusedSocket, headers: res.headers }));
    });
    req.setTimeout(5000, () => req.destroy(new Error('Fixture request timed out')));
    req.on('error', reject);
    req.end(body);
  });
}

try {
  if (mode === 'upstream-failure') {
    const result = await request('GET', key + '?debug_canary=EDGE_QUERY_CANARY_FAILURE', Buffer.alloc(0), {Authorization:'Bearer EDGE_ERROR_HEADER_CANARY',Cookie:'session=EDGE_ERROR_COOKIE_CANARY'});
    assert.ok(result.status === 502 || result.status === 503);
    console.log('Edge upstream failure emitted a response for log inspection');
  } else {
    assert.equal((await request('GET', '/minio/health/ready', Buffer.alloc(0), {}, internal)).status, 200);
    const created = await request('PUT', `/${bucket}`, Buffer.alloc(0), signedHeaders('PUT', `/${bucket}`, Buffer.alloc(0), internal), internal);
    assert.ok(created.status === 200 || (created.status === 409 && created.body.includes('BucketAlreadyOwnedByYou')));
    assert.equal((await request('PUT', key, bytes, signedHeaders('PUT', key, bytes, internal), internal)).status, 200);
    const download = await request('GET', signedURL());
    assert.equal(download.status, 200);
    assert.deepEqual(download.body, bytes);
    assert.equal(download.headers['cache-control'], 'private, no-store');
    assert.equal((await request('HEAD', signedURL(new Date(), 'HEAD'))).status, 200);
    const transferReference = crypto.randomUUID();
    const meteredURL = signedURL(new Date(), 'GET', transferReference);
    const meteredDownload = await request('GET', meteredURL);
    assert.equal(meteredDownload.status, 200);
    assert.deepEqual(meteredDownload.body, bytes);
    const meteredRange = await request('GET', meteredURL, Buffer.alloc(0), { Range: 'bytes=1-2' });
    assert.equal(meteredRange.status, 206);
    assert.equal(meteredRange.headers['content-range'], 'bytes 1-2/3');
    assert.deepEqual(meteredRange.body, bytes.subarray(1));
    for (const altered of [
      meteredURL.replace(transferReference, crypto.randomUUID()),
      meteredURL.replace(`&sr-transfer-id=${transferReference}`, ''),
    ]) {
      assert.notEqual(altered, meteredURL);
      assert.equal((await request('GET', altered)).status, 403, 'The meter reference must be bound to the storage signature');
    }
    assert.equal((await request('GET', key)).status, 403);
    const deniedAgain = await request('GET', key);
    assert.equal(deniedAgain.status, 403);
    assert.equal(deniedAgain.reused, true);
    const tampered = signedURL().replace(/X-Amz-Signature=[a-f0-9]+$/, `X-Amz-Signature=${'0'.repeat(64)}`);
    assert.equal((await request('GET', tampered)).status, 403);
    const expired = await request('GET', signedURL(new Date(Date.now() - 120000)));
    assert.equal(expired.status, 403);
    assert.ok(expired.body.toString().toLowerCase().includes('expired'));
    for (const [method,path] of [['GET',`/${bucket}/`],['GET','/swiftregistry-web/secret.txt'],['GET','/minio/health/ready'],['GET','/api/auth/login'],['PUT',key],['POST',key],['DELETE',key]]) {
      assert.equal((await request(method,path)).status,404,method+' '+path);
    }
    assert.equal((await request('GET', key + '?debug_canary=EDGE_QUERY_CANARY_ACCESS', Buffer.alloc(0), {Authorization:'Bearer EDGE_HEADER_CANARY',Cookie:'session=EDGE_COOKIE_CANARY'})).status,403);
    assert.deepEqual((await request('GET',signedURL())).body,bytes);
    const withToken = await request('GET', signedURL(), Buffer.alloc(0), {Authorization:'Bearer EDGE_REGISTRY_TOKEN'});
    assert.equal(withToken.status, 200, 'Edge must drop a registry token a client forwards across the redirect');
    assert.deepEqual(withToken.body, bytes);
    console.log('Edge: escaped-path signed GET/HEAD, bytes/no-store, denial reuse, tamper/expiry and seven forbidden routes passed');
  }
} finally {
  agent.destroy();
  internalAgent.destroy();
}
