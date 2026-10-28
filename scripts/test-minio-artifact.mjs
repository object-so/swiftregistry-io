import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import https from 'node:https';
import http from 'node:http';

// This creates fixture objects; run only against a disposable MinIO instance.
const endpoint = new URL(process.env.MINIO_ARTIFACT_ENDPOINT);
assert.ok(['http:', 'https:'].includes(endpoint.protocol));
assert.equal(endpoint.pathname, '/');
assert.equal(endpoint.search, '');
assert.equal(endpoint.username, '');
assert.equal(endpoint.password, '');
const transport = endpoint.protocol === 'https:' ? https : http;
const ca = endpoint.protocol === 'https:' ? fs.readFileSync(process.env.MINIO_ARTIFACT_CA_FILE) : undefined;
const agent = new transport.Agent({ keepAlive: true, ca });
const bucket = 'artifact-regression';
const key = `/${bucket}/fixture.zip`;
const bytes = Buffer.from([1, 2, 3]);
const hash = value => crypto.createHash('sha256').update(value).digest('hex');
const hmac = (key, value) => crypto.createHmac('sha256', key).update(value).digest();
const timestamp = date => date.toISOString().replace(/[:-]|\.\d{3}/g, '');
const signingKey = day => hmac(hmac(hmac(hmac('AWS4minioadmin', day), 'us-east-1'), 's3'), 'aws4_request');

function signedHeaders(method, path, body) {
  const date = timestamp(new Date());
  const day = date.slice(0, 8);
  const scope = `${day}/us-east-1/s3/aws4_request`;
  const payload = hash(body);
  const names = 'host;x-amz-content-sha256;x-amz-date';
  const canonical = [method, path, '', `host:${endpoint.host}\nx-amz-content-sha256:${payload}\nx-amz-date:${date}\n`, names, payload].join('\n');
  const signature = hmac(signingKey(day), ['AWS4-HMAC-SHA256', date, scope, hash(canonical)].join('\n')).toString('hex');
  return {
    'x-amz-date': date,
    'x-amz-content-sha256': payload,
    authorization: `AWS4-HMAC-SHA256 Credential=minioadmin/${scope}, SignedHeaders=${names}, Signature=${signature}`,
  };
}

function signedURL(date = new Date()) {
  const time = timestamp(date);
  const scope = `${time.slice(0, 8)}/us-east-1/s3/aws4_request`;
  const values = {
    'X-Amz-Algorithm': 'AWS4-HMAC-SHA256',
    'X-Amz-Credential': `minioadmin/${scope}`,
    'X-Amz-Date': time,
    'X-Amz-Expires': '60',
    'X-Amz-SignedHeaders': 'host',
  };
  const query = Object.keys(values).sort().map(name => `${name}=${encodeURIComponent(values[name])}`).join('&');
  const canonical = ['GET', key, query, `host:${endpoint.host}\n`, 'host', 'UNSIGNED-PAYLOAD'].join('\n');
  const signature = hmac(signingKey(time.slice(0, 8)), ['AWS4-HMAC-SHA256', time, scope, hash(canonical)].join('\n')).toString('hex');
  return `${key}?${query}&X-Amz-Signature=${signature}`;
}

function request(method, path, body = Buffer.alloc(0), headers = {}) {
  return new Promise((resolve, reject) => {
    const req = transport.request(new URL(path, endpoint), {
      method, agent, headers: { ...headers, 'content-length': body.length },
    }, res => {
      const parts = [];
      let size = 0;
      res.on('data', part => {
        size += part.length;
        if (size > 65536) req.destroy(new Error('Fixture response too large'));
        else parts.push(part);
      });
      res.on('error', reject);
      res.on('end', () => resolve({ status: res.statusCode, body: Buffer.concat(parts), headers: res.headers, reused: req.reusedSocket }));
    });
    req.setTimeout(5000, () => req.destroy(new Error('Fixture request timed out')));
    req.on('error', reject);
    req.end(body);
  });
}

try {
  assert.equal((await request('GET', '/minio/health/ready')).status, 200);
  const created = await request('PUT', `/${bucket}`, Buffer.alloc(0), signedHeaders('PUT', `/${bucket}`, Buffer.alloc(0)));
  assert.ok(created.status === 200 || (created.status === 409 && created.body.includes('BucketAlreadyOwnedByYou')));
  assert.equal((await request('PUT', key, bytes, signedHeaders('PUT', key, bytes))).status, 200);
  const download = await request('GET', signedURL());
  assert.equal(download.status, 200);
  assert.deepEqual(download.body, bytes);
  const rejectedPut = await request('PUT', key, bytes, { ...signedHeaders('PUT', key, bytes), 'if-none-match': '*' });
  assert.equal(rejectedPut.status, 412);
  const afterConditionalPut = await request('GET', signedURL());
  assert.equal(afterConditionalPut.status, 200);
  assert.equal(afterConditionalPut.reused, true, 'Conditional rejection must leave the connection reusable');
  assert.deepEqual(afterConditionalPut.body, bytes);
  assert.equal((await request('GET', key)).status, 403);
  const deniedAgain = await request('GET', key);
  assert.equal(deniedAgain.status, 403);
  assert.equal(deniedAgain.reused, true, 'Denial response must leave the connection reusable');
  for (const headers of [{'if-none-match': '*'}, {'if-match': '"not-the-etag"'}, {'if-modified-since': 'Wed, 21 Oct 2099 07:28:00 GMT'}, {'if-unmodified-since': 'Wed, 21 Oct 2015 07:28:00 GMT'}]) {
    for (const path of [key, `/${bucket}/missing.zip`]) {
      const denied = await request('GET', path, Buffer.alloc(0), headers);
      assert.equal(denied.status, 403);
      assert.ok(denied.body.includes('AccessDenied'));
      assert.equal(denied.headers.etag, undefined);
      assert.equal(denied.headers['last-modified'], undefined);
      const after = await request('GET', signedURL());
      assert.equal(after.status, 200);
      assert.equal(after.reused, true);
      assert.deepEqual(after.body, bytes);
    }
  }
  for (const [headers, status] of [
    [{'if-none-match': '*'}, 304],
    [{'if-match': '"not-the-etag"'}, 412],
    [{'if-modified-since': 'Wed, 21 Oct 2099 07:28:00 GMT'}, 304],
    [{'if-unmodified-since': 'Wed, 21 Oct 2015 07:28:00 GMT'}, 412],
  ]) {
    const conditional = await request('GET', signedURL(), Buffer.alloc(0), headers);
    assert.equal(conditional.status, status, 'Authorized conditional GET must still evaluate preconditions');
    const after = await request('GET', signedURL());
    assert.equal(after.status, 200);
    assert.equal(after.reused, true, 'Conditional GET must leave the connection reusable');
    assert.deepEqual(after.body, bytes);
  }
  const tampered = signedURL().replace(/X-Amz-Signature=[a-f0-9]+$/, `X-Amz-Signature=${'0'.repeat(64)}`);
  assert.equal((await request('GET', tampered)).status, 403);
  const expired = await request('GET', signedURL(new Date(Date.now() - 120000)));
  assert.equal(expired.status, 403);
  assert.ok(expired.body.toString().toLowerCase().includes('expired'));
  console.log('MinIO artifact: signed download, conditional PUT/GET reuse, private conditional denial, tampering and expiry passed');
} finally {
  agent.destroy();
}
