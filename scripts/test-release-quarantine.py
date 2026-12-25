#!/usr/bin/env python3
"""Check what quarantining a release hides and what restoring it brings back, against a real server.

Runs a built swiftregistry binary in production mode with disposable PostgreSQL and Redis containers.
The object store is a stand-in that verifies SigV4 download URLs and their expiry; it is not MinIO.
The shared cache is a stand-in that follows the RFC 9111 storage and reuse rules; it is not Caddy or a CDN.
Quarantine rows are written with SQL, so the operator passkey action and its audit are out of scope.
"""
import argparse
import contextlib
import hashlib
import hmac
import http.client
import http.server
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import urllib.parse
import zipfile
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parents[1]
OWNER_LABEL, RUN_LABEL = 'swiftregistry.owner', 'swiftregistry.run'
KEPT, TARGET = '1.1.0', '1.2.0'
JSON_TYPE = 'application/vnd.swift.registry.v1+json'


def server_tls():
    spec = importlib.util.spec_from_file_location('owned_tls', ROOT / 'scripts/server-signed-tls.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def docker(*args, env=None, timeout=120):
    # A signal must not separate the client from a container that the daemon is still creating.
    blocked = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM, signal.SIGINT, signal.SIGHUP})
    try:
        result = subprocess.run(['docker', *args], env=env, capture_output=True, text=True, timeout=timeout)
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, blocked)
    if result.returncode:
        raise RuntimeError('docker ' + args[0] + ' failed: ' + result.stderr.strip()[-300:])
    return result.stdout.strip()


def owned(run):
    label = f'label={RUN_LABEL}={run}'
    return {'container': docker('ps', '-aq', '--filter', label).split(),
            'volume': docker('volume', 'ls', '-q', '--filter', label).split(),
            'network': docker('network', 'ls', '-q', '--filter', label).split()}


def reclaim(run):
    for kind, names in owned(run).items():
        for name in names:
            # One refused removal must not keep the rest; the query below decides the result.
            with contextlib.suppress(RuntimeError):
                docker(kind, 'rm', *(['--force'] if kind != 'network' else []), name)
    remaining = owned(run)
    if any(remaining.values()):
        raise RuntimeError(f'Owned resources remain: {remaining}')
    return {kind: len(names) for kind, names in remaining.items()}


def presigned_status(target, host, access_key, secret, now):
    """Return 200 only for an untampered SigV4 GET URL inside its lifetime."""
    path, _, raw = target.partition('?')
    query = dict(urllib.parse.parse_qsl(raw, keep_blank_values=True))
    try:
        key, *scope = query['X-Amz-Credential'].split('/')
        issued = datetime.strptime(query['X-Amz-Date'], '%Y%m%dT%H%M%SZ').replace(tzinfo=timezone.utc)
        lifetime, signature = int(query['X-Amz-Expires']), query['X-Amz-Signature']
        if key != access_key or query['X-Amz-SignedHeaders'] != 'host' or len(scope) != 4:
            return 403
    except (KeyError, ValueError):
        return 403
    signed = '&'.join(sorted(part for part in raw.split('&') if not part.startswith('X-Amz-Signature=')))
    canonical = '\n'.join(['GET', path, signed, 'host:' + host, '', 'host', 'UNSIGNED-PAYLOAD'])
    text = '\n'.join(['AWS4-HMAC-SHA256', query['X-Amz-Date'], '/'.join(scope),
                      hashlib.sha256(canonical.encode()).hexdigest()])
    derived = ('AWS4' + secret).encode()
    for item in scope:
        derived = hmac.new(derived, item.encode(), hashlib.sha256).digest()
    expected = hmac.new(derived, text.encode(), hashlib.sha256).hexdigest()
    age = now.timestamp() - issued.timestamp()
    return 200 if hmac.compare_digest(expected, signature) and -5 <= age < lifetime else 403


class ObjectStore(http.server.BaseHTTPRequestHandler):
    """The HTTP listener is the server's internal endpoint; the TLS listener only accepts signed URLs."""
    protocol_version = 'HTTP/1.1'

    def path_in_bucket(self):
        name = urllib.parse.unquote(self.path.partition('?')[0]).removeprefix('/' + self.server.bucket.name + '/')
        return self.server.bucket / hashlib.sha256(name.encode()).hexdigest()

    def answer(self, status, body=b''):
        self.send_response(status)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

    def do_PUT(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', '0')))
        if self.server.public or 'aws-chunked' in self.headers.get('Content-Encoding', ''):
            return self.answer(403)
        self.path_in_bucket().write_bytes(body)
        self.answer(200)

    def do_GET(self):
        if self.server.public:
            status = presigned_status(self.path, self.headers['Host'], self.server.access_key, self.server.secret,
                                      datetime.now(timezone.utc))
            if status != 200:
                return self.answer(status)
        item = self.path_in_bucket()
        self.answer(200, item.read_bytes()) if item.is_file() else self.answer(404)

    do_HEAD = do_GET

    def log_message(self, *_):
        pass


class SharedCache(http.server.BaseHTTPRequestHandler):
    """A shared cache that obeys Cache-Control, Vary and Authorization and reports its decision in X-Cache.

    stored: sent by the origin and kept; bypass: sent by the origin and not kept;
    revalidated: the origin confirmed the copy; hit: the origin was not asked.
    """
    # shortcut: no Expires, heuristic freshness or request Cache-Control, add them when the registry relies on one.
    protocol_version = 'HTTP/1.1'
    CONNECTION_FIELDS = {'connection', 'keep-alive', 'te', 'trailer', 'transfer-encoding', 'upgrade', 'content-length'}

    def do_GET(self):
        entries = self.server.entries.setdefault(self.path, {})
        asked = {name.lower(): ', '.join(self.headers.get_all(name)) for name in self.headers.keys()}
        conditional = asked.keys() & {'range', 'if-none-match', 'if-modified-since'}
        # The stored Vary names select the variant that this request may reuse.
        key = next((item for item in list(entries) if all(asked.get(name) == value for name, value in item)), None)
        copy = None if conditional or key is None else entries[key]
        if copy and time.monotonic() - copy['at'] < copy['lifetime']:
            return self.answer(copy['status'], {**copy['fields'], 'age': str(int(time.monotonic() - copy['at']))},
                               copy['body'], 'hit')

        sent = {name: value for name, value in asked.items() if name not in self.CONNECTION_FIELDS}
        if copy and 'etag' in copy['fields']:
            sent['if-none-match'] = copy['fields']['etag']
        connection = http.client.HTTPConnection('127.0.0.1', self.server.origin, timeout=15)
        self.server.origin_requests += 1
        try:
            connection.request('GET', self.path, headers=sent)
            response = connection.getresponse()
            status, body = response.status, response.read()
            fields = {name.lower(): response.getheader(name) for name, _ in response.getheaders()
                      if name.lower() not in self.CONNECTION_FIELDS}
        except (OSError, http.client.HTTPException):
            return self.answer(504, {}, b'', 'bypass')
        finally:
            connection.close()
        outcome = 'stored'
        if copy and status == 304:
            status, fields, body, outcome = copy['status'], {**copy['fields'], **fields}, copy['body'], 'revalidated'

        control = {name.strip().lower(): value.strip(' "') for name, _, value in
                   (item.partition('=') for item in fields.get('cache-control', '').split(','))}
        vary = sorted({name.strip().lower() for name in fields.get('vary', '').split(',') if name.strip()})
        if (conditional or '*' in vary or control.keys() & {'no-store', 'private'}
                or not control.keys() & {'no-cache', 'max-age', 's-maxage'}
                or 'authorization' in asked and not control.keys() & {'public', 'must-revalidate', 's-maxage'}):
            return self.answer(status, fields, body, 'bypass')
        lifetime = 0 if 'no-cache' in control else int(control.get('s-maxage', control.get('max-age')))
        entries[tuple((name, asked.get(name)) for name in vary)] = {
            'status': status, 'fields': fields, 'body': body, 'at': time.monotonic(), 'lifetime': lifetime}
        self.answer(status, fields, body, outcome)

    def answer(self, status, fields, body, outcome):
        self.send_response_only(status)
        for name, value in {**fields, 'x-cache': outcome}.items():
            self.send_header(name, value)
        if status != 304:
            self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def shared_cache(origin):
    listener = http.server.ThreadingHTTPServer(('127.0.0.1', 0), SharedCache)
    listener.origin, listener.entries, listener.origin_requests = origin, {}, 0
    threading.Thread(target=listener.serve_forever, daemon=True).start()
    return listener


def archive(version):
    output = io.BytesIO()
    with zipfile.ZipFile(output, 'w') as bundle:
        bundle.writestr('example/Package.swift', '// swift-tools-version:5.9\nimport PackageDescription\n'
                        'let package = Package(name: "example", products: [.library(name: "example", targets: ["example"])],\n'
                        '    targets: [.target(name: "example")])\n')
        bundle.writestr('example/Sources/example/Example.swift', f'public let version = "{version}"\n')
    return output.getvalue()


def free_port():
    with socket.socket() as probe:
        probe.bind(('127.0.0.1', 0))
        return probe.getsockname()[1]


class Fixture:
    def __init__(self, args, run, directory, tls):
        self.args, self.run, self.directory, self.tls = args, run, directory, tls
        self.token = 'swr_' + secrets.token_urlsafe(32)
        self.process, self.listeners = None, []

    def start(self):
        labels = ['--label', f'{OWNER_LABEL}={self.args.owner}', '--label', f'{RUN_LABEL}={self.run}']
        name = 'sr-quarantine-' + self.run
        docker('network', 'create', *labels, name)
        docker('volume', 'create', *labels, name)
        password, pepper = secrets.token_hex(16), secrets.token_hex(16)
        self.database = 'quarantine_' + self.run
        docker('run', '-d', '--name', name + '-pg', *labels, '--network', name, '-p', '127.0.0.1::5432',
               '-v', name + ':/var/lib/postgresql/data', '-e', 'POSTGRES_PASSWORD', '-e', 'POSTGRES_DB=' + self.database,
               self.args.postgres_image, env={**os.environ, 'POSTGRES_PASSWORD': password})
        docker('run', '-d', '--name', name + '-redis', *labels, '--network', name, '-p', '127.0.0.1::6379',
               '--tmpfs', '/data', self.args.redis_image)
        self.postgres = name + '-pg'
        ports = [docker('port', name + suffix, port).rsplit(':', 1)[1]
                 for suffix, port in [('-pg', '5432'), ('-redis', '6379')]]
        deadline = time.monotonic() + 60
        while True:
            # The initialization-only server listens on the Unix socket alone.
            with contextlib.suppress(RuntimeError):
                docker('exec', self.postgres, 'pg_isready', '-h', '127.0.0.1', '-U', 'postgres')
                break
            if time.monotonic() > deadline:
                raise RuntimeError('PostgreSQL readiness deadline')
            time.sleep(0.5)

        self.tls.certificates(self.directory)
        access, secret = secrets.token_hex(8), secrets.token_hex(16)
        bucket = self.directory / ('quarantine-' + self.run)
        bucket.mkdir()
        for public in [False, True]:
            listener = http.server.ThreadingHTTPServer(('127.0.0.1', 0), ObjectStore)
            listener.public, listener.bucket, listener.access_key, listener.secret = public, bucket, access, secret
            if public:
                context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
                context.load_cert_chain(self.directory / 'public.crt', self.directory / 'private.key')
                listener.socket = context.wrap_socket(listener.socket, server_side=True)
            threading.Thread(target=listener.serve_forever, daemon=True).start()
            self.listeners.append(listener)
        internal, public = [item.server_address[1] for item in self.listeners]
        self.port = free_port()
        self.environment = {
            'PATH': os.environ['PATH'], 'HOME': str(self.directory), 'TMPDIR': str(self.directory),
            'DATABASE_URL': f'postgres://postgres:{password}@127.0.0.1:{ports[0]}/{self.database}',
            'REDIS_URL': f'redis://127.0.0.1:{ports[1]}', 'TOKEN_HASH_PEPPER': pepper,
            'REGISTRY_BASE_URL': 'https://registry.fixture.invalid', 'REGISTRY_NO_OUTBOUND': 'true',
            'HTTP_PORT': str(self.port), 'S3_ENDPOINT': f'http://127.0.0.1:{internal}',
            'S3_DOWNLOAD_ENDPOINT': f'https://localhost:{public}', 'S3_BUCKET_ARTIFACTS': bucket.name,
            'S3_ACCESS_KEY_ID': access, 'S3_SECRET_ACCESS_KEY': secret}
        self.tls.command([str(self.args.server_binary), 'seed', '--env', 'development'], env=self.environment, timeout=120)
        digest = hashlib.sha256((self.token + pepper).encode()).hexdigest()
        self.sql(f"""
            INSERT INTO tokens (id, organization_id, name, token_hash, scopes, created_at)
            SELECT gen_random_uuid(), id, 'quarantine-fixture', '{digest}', 'package:read,package:publish', now()
            FROM organizations WHERE slug = 'demo';
            INSERT INTO token_package_access (id, organization_id, scope_id, package_id, token_id, permission)
            SELECT gen_random_uuid(), s.organization_id, s.id, p.id, t.id, 'publish'
            FROM packages p JOIN scopes s ON s.id = p.scope_id JOIN tokens t ON t.organization_id = s.organization_id""")
        self.serve()
        self.cache = shared_cache(self.port)
        self.listeners.append(self.cache)
        self.cache_port = self.cache.server_address[1]

    def serve(self):
        with (self.directory / 'server.log').open('ab') as log:
            self.process = subprocess.Popen([str(self.args.server_binary), 'serve', '--env', 'production'],
                                            env=self.environment, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        deadline = time.monotonic() + 30
        while True:
            with contextlib.suppress(OSError):
                if self.request('/healthz')[0] == 200:
                    return
            if self.process.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError('Server did not become ready: ' + (self.directory / 'server.log').read_text()[-1000:])
            time.sleep(0.2)

    def stop(self):
        try:
            self.tls.stop(self.process)
        finally:
            for listener in self.listeners:
                listener.shutdown()
                listener.server_close()

    def sql(self, statement):
        return docker('exec', self.postgres, 'psql', '-U', 'postgres', '-d', self.database, '-v', 'ON_ERROR_STOP=1',
                      '-qAt', '-c', statement)

    def request(self, path, method='GET', body=None, headers=None, token=False, port=None):
        connection = http.client.HTTPConnection('127.0.0.1', port or self.port, timeout=15)
        values = {'Accept': JSON_TYPE, **(headers or {}), **({'Authorization': 'Bearer ' + self.token} if token else {})}
        try:
            connection.request(method, path, body=body, headers=values)
            response = connection.getresponse()
            # Repeated fields such as Vary are joined.
            fields = {key.lower() for key, _ in response.getheaders()}
            return response.status, {key: response.getheader(key) for key in fields}, response.read()
        finally:
            connection.close()

    def through_cache(self, path, token=False):
        """Return the status, cache decision, Cache-Control and origin requests of one read through the shared cache."""
        before = self.cache.origin_requests
        status, headers, body = self.request(path, headers={'Accept': '*/*'}, token=token, port=self.cache_port)
        return [status, headers['x-cache'], headers.get('cache-control'), self.cache.origin_requests - before], headers, body

    def signed(self, location):
        url = urllib.parse.urlsplit(location)
        context = ssl.create_default_context(cafile=str(self.directory / 'ca.crt'))
        connection = http.client.HTTPSConnection(url.hostname, url.port, timeout=15, context=context)
        try:
            connection.request('GET', url.path + '?' + url.query)
            response = connection.getresponse()
            return response.status, response.read()
        finally:
            connection.close()

    def publish(self, version):
        boundary, data = secrets.token_hex(16), archive(version)
        body = (f'--{boundary}\r\nContent-Disposition: form-data; name="source-archive"\r\n'
                'Content-Type: application/zip\r\n\r\n').encode() + data + f'\r\n--{boundary}--\r\n'.encode()
        status, _, response = self.request('/demo/example/' + version, 'PUT', body,
                                           {'Content-Type': 'multipart/form-data; boundary=' + boundary}, token=True)
        if status != 201:
            raise RuntimeError(f'Publish {version} returned {status}: {response[:300]!r}')
        return data

    def visibility(self, value):
        self.sql(f"UPDATE packages SET visibility = '{value}' WHERE name = 'example'")

    def quarantine(self, active):
        release = f"(SELECT id FROM releases WHERE version = '{TARGET}')"
        self.sql(f'INSERT INTO release_quarantines (release_id, created_at) VALUES ({release}, now())' if active
                 else f'DELETE FROM release_quarantines WHERE release_id = {release}')

    def resolve(self, project, cache, requirement=f'from: "{KEPT}"', port=None):
        """Resolve with native SwiftPM and return the selected version, or None when resolution fails."""
        root, state = self.directory / project, self.directory / cache
        source = root / 'Sources/Consumer'
        source.mkdir(parents=True, exist_ok=True)
        (source / 'Consumer.swift').write_text('import example\n')
        (root / 'Package.swift').write_text(
            '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "Consumer",\n'
            f'    dependencies: [.package(id: "demo.example", {requirement})],\n'
            '    targets: [.target(name: "Consumer", dependencies: [.product(name: "example", package: "demo.example")])])\n')
        (state / 'config').mkdir(parents=True, exist_ok=True)
        (state / 'config/registries.json').write_text(json.dumps({
            'version': 1, 'registries': {'demo': {'url': f'http://127.0.0.1:{port or self.port}', 'allowInsecureHTTP': True}},
            'security': {'default': {'signing': {'onUnsigned': 'silentAllow'}}}}))
        result = subprocess.run(
            ['swift', 'package', '--package-path', str(root), '--scratch-path', str(root / '.build'),
             '--cache-path', str(state / 'cache'), '--config-path', str(state / 'config'),
             '--security-path', str(state / 'security'), 'resolve'],
            env={**os.environ, 'GIT_TERMINAL_PROMPT': '0'}, capture_output=True, text=True, timeout=180)
        if result.returncode:
            # Any other failure must not pass for a hidden version.
            if "no versions of 'demo.example' match" not in result.stderr:
                raise RuntimeError('SwiftPM failed for another reason: ' + result.stderr[-500:])
            return None
        pins = json.loads((root / 'Package.resolved').read_text())['pins']
        return next(pin['state']['version'] for pin in pins if pin['identity'] == 'demo.example')


def check(name, actual, expected):
    print(json.dumps({'check': name, 'actual': actual, 'expected': expected, 'passed': actual == expected}), flush=True)
    if actual != expected:
        raise RuntimeError(f'{name}: {actual!r} != {expected!r}')


def anonymous(fixture, phase, versions, etag=None, port=None):
    """Compare every anonymous read of the target and kept releases with the expected visible versions."""
    status, headers, body = fixture.request('/demo/example', port=port)
    listed = sorted(json.loads(body)['releases'])
    check(phase + ' list', [status, [item for item in listed if item != '1.0.0'], headers['cache-control']],
          [200, versions, 'public, no-cache, must-revalidate'])
    check(phase + ' list latest link', f'/{versions[-1]}>; rel="latest-version"' in headers['link'], True)
    for path in ['/search?q=example', '/search/catalog']:
        status, _, body = fixture.request(path, port=port)
        check(phase + ' ' + path, [status, [row['latestVersion'] for row in json.loads(body)['results']]],
              [200, versions[-1:]])
    for version in [KEPT, TARGET]:
        expected = 200 if version in versions else 404
        for suffix in ['', '/Package.swift', '.zip']:
            check(f'{phase} {version}{suffix}', fixture.request(f'/demo/example/{version}{suffix}', headers={
                'Accept': '*/*'}, port=port)[0], expected)
    if etag:
        # A cache that kept the archive has to revalidate it and must not be told that it is still current.
        status, headers, _ = fixture.request(f'/demo/example/{TARGET}.zip', headers={'If-None-Match': etag, 'Accept': '*/*'})
        check(phase + ' cached archive revalidation', status, 200 if TARGET in versions else 404)


def smoke(fixture):
    archives = {version: fixture.publish(version) for version in [KEPT, TARGET]}
    zip_path = f'/demo/example/{TARGET}.zip'
    status, headers, body = fixture.request(zip_path, headers={'Accept': '*/*'})
    check('before archive', [status, body == archives[TARGET], headers['cache-control'], 'authorization' in headers['vary'].lower()],
          [200, True, 'public, no-cache, must-revalidate', True])
    etag = headers['etag']
    anonymous(fixture, 'before', [KEPT, TARGET], etag)
    check('before SwiftPM', fixture.resolve('existing', 'cache-existing'), TARGET)

    revalidate, private = 'public, no-cache, must-revalidate', 'private, no-store'
    anonymous(fixture, 'before shared cache', [KEPT, TARGET], port=fixture.cache_port)
    target_paths = [f'/demo/example/{TARGET}{suffix}' for suffix in ['', '/Package.swift', '.zip']]
    for path in ['/demo/example', '/search?q=example', '/search/catalog', *target_paths]:
        result, headers, _ = fixture.through_cache(path)
        check('before shared cache keeps but asks again ' + path,
              [result, {'accept', 'authorization'} <= set(headers['vary'].lower().split(', '))], [[200, 'stored', revalidate, 1], True])
    check('before shared cache with token', fixture.through_cache(zip_path, token=True)[0], [200, 'bypass', private, 1])
    # The one read that a cache may reuse proves that the cache can serve a copy without the origin.
    check('shared cache availability', [fixture.through_cache('/availability')[0] for _ in range(2)],
          [[200, 'stored', 'public, max-age=60', 1], [200, 'hit', 'public, max-age=60', 0]])
    check('shared cache availability with token', fixture.through_cache('/availability', token=True)[0],
          [200, 'bypass', private, 1])

    fixture.visibility('private')
    status, headers, _ = fixture.request(zip_path, headers={'Accept': '*/*'}, token=True)
    location = headers.get('location', '')
    query = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(location).query))
    lifetime = int(query.get('X-Amz-Expires', '0'))
    check('before signed URL cache override', query.get('response-cache-control'), private)
    expires = datetime.strptime(query['X-Amz-Date'], '%Y%m%dT%H%M%SZ').replace(tzinfo=timezone.utc).timestamp() + lifetime
    check('before private archive', [status, headers['cache-control'], lifetime], [303, 'private, no-store', 60])
    issued = time.monotonic()
    fixture.quarantine(True)
    print('phase quarantined', flush=True)
    check('quarantined private archive', fixture.request(zip_path, headers={'Accept': '*/*'}, token=True)[0], 404)
    status, body = fixture.signed(location)
    left = round(expires - time.time(), 1)
    check('quarantined signed URL issued earlier', [status, body == archives[TARGET]], [200, True])
    print(json.dumps({'measured': 'seconds left on the signed URL after quarantine', 'value': left, 'lifetime': lifetime}), flush=True)
    check('quarantined signed URL seconds left within lifetime', 0 < left <= lifetime, True)
    fixture.visibility('public')

    anonymous(fixture, 'quarantined', [KEPT], etag)
    # The copy from before is still there, so a 404 below comes from asking again and not from an empty cache.
    check('quarantined shared cache still holds the archive',
          [item['body'] == archives[TARGET] for item in fixture.cache.entries[zip_path].values()], [True])
    for path in target_paths:
        # Without the header a cache may keep the 404 for a time of its own and still answer it after the release is restored.
        check('quarantined anonymous 404 ' + path, fixture.request(path, headers={'Accept': '*/*'})[1].get('cache-control'), revalidate)
        check('quarantined shared cache asks again ' + path, fixture.through_cache(path)[0], [404, 'stored', revalidate, 1])
    check('quarantined shared cache with token', fixture.through_cache(zip_path, token=True)[0], [404, 'bypass', private, 1])
    anonymous(fixture, 'quarantined shared cache', [KEPT], port=fixture.cache_port)
    check('quarantined new SwiftPM cache through shared cache',
          fixture.resolve('fresh-shared', 'cache-fresh-shared', port=fixture.cache_port), KEPT)
    copies = [item.read_text() for item in (fixture.directory / 'existing/.build').rglob('Example.swift')]
    check('quarantined existing copy', copies, [f'public let version = "{TARGET}"\n'])
    check('quarantined existing project', fixture.resolve('existing', 'cache-existing'), TARGET)
    check('quarantined new SwiftPM cache', fixture.resolve('fresh', 'cache-fresh'), KEPT)
    check('quarantined exact version with new SwiftPM cache',
          fixture.resolve('exact', 'cache-exact', f'exact: "{TARGET}"'), None)
    check('quarantined exact version with existing SwiftPM cache',
          fixture.resolve('exact-cached', 'cache-existing', f'exact: "{TARGET}"'), None)
    time.sleep(max(0, lifetime + 1 - (time.monotonic() - issued)))
    print(json.dumps({'measured': 'seconds left on the signed URL when it is refused', 'value': round(expires - time.time(), 1)}), flush=True)
    check('quarantined signed URL after expiry', fixture.signed(location)[0], 403)

    fixture.quarantine(False)
    print('phase restored', flush=True)
    anonymous(fixture, 'restored', [KEPT, TARGET], etag)
    for path in target_paths:
        check('restored shared cache ' + path, fixture.through_cache(path)[0], [200, 'stored', revalidate, 1])
    anonymous(fixture, 'restored shared cache', [KEPT, TARGET], port=fixture.cache_port)
    check('restored shared cache archive bytes', fixture.through_cache(zip_path)[2] == archives[TARGET], True)
    check('restored new SwiftPM cache through shared cache',
          fixture.resolve('restored-shared', 'cache-restored-shared', port=fixture.cache_port), TARGET)
    check('restored archive bytes', fixture.request(zip_path, headers={'Accept': '*/*'})[2] == archives[TARGET], True)
    fixture.visibility('private')
    status, headers, _ = fixture.request(zip_path, headers={'Accept': '*/*'}, token=True)
    for token, expected in [(False, [404, 1]), (True, [303, 1]), (False, [404, 1])]:
        code, decision, control, asked = fixture.through_cache(zip_path, token)[0]
        check(f'restored private archive through shared cache, token {token}', [code, asked], expected)
        if token:
            check('restored private archive redirect is not kept', [decision, control], ['bypass', private])
    check('restored private archive', [status, fixture.signed(headers['location'])[0]], [303, 200])
    fixture.visibility('public')
    check('restored new SwiftPM cache', fixture.resolve('restored', 'cache-restored'), TARGET)


def execute(args, body=smoke):
    run = secrets.token_hex(6)
    tls = server_tls()
    os.umask(0o077)
    directory = Path(tempfile.mkdtemp(prefix=f'sr-quarantine-{run}-', dir=args.work_directory)).resolve()
    fixture = Fixture(args, run, directory, tls)
    try:
        print(json.dumps({'run': run, 'directory': str(directory), 'server': tls.command([str(args.server_binary), '--version']).strip(),
                          'swift': re.search(r'Swift version (\S+)', tls.command(['swift', '--version'])).group(1),
                          'postgres': args.postgres_image, 'redis': args.redis_image}), flush=True)
        fixture.start()
        print(json.dumps({'owned': {kind: len(names) for kind, names in owned(run).items()},
                          'database': fixture.database, 'bucket': fixture.environment['S3_BUCKET_ARTIFACTS'], 'serverPID': fixture.process.pid}), flush=True)
        body(fixture)
    finally:
        # A second signal must not leave the rest behind.
        for item in [signal.SIGTERM, signal.SIGINT, signal.SIGHUP]:
            signal.signal(item, signal.SIG_IGN)
        try:
            fixture.stop()
        finally:
            try:
                remaining = reclaim(run)
            finally:
                shutil.rmtree(directory)
        print(json.dumps({'reclaimed': run, 'remaining': remaining, 'directoryExists': directory.exists(),
                          'serverStopped': fixture.process is None or fixture.process.returncode is not None}), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--server-binary', type=Path, required=True)
    parser.add_argument('--postgres-image', default='postgres:16-alpine@sha256:721873c34ceb9f8d8fc265984940dc982404c105f19ad51be9fdc5970a6080ea')
    parser.add_argument('--redis-image', default='redis:7-alpine@sha256:858f009f9709ce576febc734aa78b8f6d624b82571f9ddb6bda4377c833b3499')
    parser.add_argument('--owner', default='release-quarantine')
    parser.add_argument('--work-directory', type=Path)
    args = parser.parse_args()

    def cancelled(number, _):
        raise SystemExit(128 + number)
    for item in [signal.SIGTERM, signal.SIGINT, signal.SIGHUP]:
        signal.signal(item, cancelled)
    execute(args)
    print('Release quarantine smoke passed', flush=True)


if __name__ == '__main__':
    main()
