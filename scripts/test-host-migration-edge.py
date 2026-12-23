#!/usr/bin/env python3
"""Exercise the prepared Caddy edge against loopback-only synthetic upstreams."""

import argparse
import hashlib
import http.client
import http.server
import importlib.util
import json
import os
from pathlib import Path
import re
import socket
import ssl
import subprocess
import threading
import time


ROOT = Path(__file__).resolve().parents[1]
PORT = 8443
HOSTS = {'PUBLIC_HOST': 'public.fixture.invalid', 'APP_HOST': 'console.fixture.invalid',
         'REGISTRY_HOST': 'registry.fixture.invalid', 'ARTIFACT_HOST': 'artifact.fixture.invalid',
         'REDIRECT_HOSTS': 'www.fixture.invalid', 'LEGACY_APP_HOST': 'app.fixture.invalid',
         'ADMIN_HOST': 'admin.fixture.invalid'}


class LoopbackTLS(http.client.HTTPSConnection):
    def connect(self):
        raw = socket.create_connection(('127.0.0.1', self.port), self.timeout)
        self.sock = self._context.wrap_socket(raw, server_hostname=self.host)


def main():
    if not __debug__:
        raise RuntimeError('Python optimization disables fixture assertions; refusing execution')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--caddy', type=Path, required=True)
    parser.add_argument('--cert', type=Path, required=True)
    parser.add_argument('--key', type=Path, required=True)
    parser.add_argument('--ca', type=Path, required=True)
    args = parser.parse_args()
    assert os.environ.get('HOST_EDGE_SANDBOX') == '1' and os.getuid() != 0
    assert Path.cwd() == Path('/scratch') and Path.home() == Path('/scratch')
    assert not any(k in os.environ for k in ['AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY',
                                           'GITHUB_TOKEN', 'SSH_AUTH_SOCK', 'DOCKER_HOST'])
    spec = importlib.util.spec_from_file_location('owned_tls', ROOT / 'scripts/server-signed-tls.py')
    tls = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tls)
    context = ssl.create_default_context(cafile=str(args.ca))
    events, rows, servers, threads = [], [], [], []

    class Echo(http.server.BaseHTTPRequestHandler):
        def request(self):
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 <= length <= 65536:
                self.send_error(413)
                return
            event = {'backend': self.server.kind, 'method': self.command, 'uri': self.path,
                     'host': self.headers.get('Host'), 'forwardedHost': self.headers.get('X-Forwarded-Host'),
                     'authorization': self.headers.get('Authorization'),
                     'body': self.rfile.read(length).decode('utf-8', errors='replace')}
            events.append(event)
            if self.server.kind == 'api' and self.path == '/api/sso/callback':
                self.send_response(303)
                self.send_header('Location', '/ko/invite#token=fixture-fragment-secret')
                self.send_header('Content-Length', '0')
                self.end_headers()
                return
            data = json.dumps(event).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            if self.command != 'HEAD':
                self.wfile.write(data)

        do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = request

        def log_message(self, *_):
            pass

    def request(host, path, method='GET', body=None, headers=None, plain=False):
        connection = (http.client.HTTPConnection('127.0.0.1', 8081, timeout=5) if plain
                      else LoopbackTLS(host, PORT, timeout=5, context=context))
        values = {'Host': host + ':' + str(8081 if plain else PORT), **(headers or {})}
        try:
            connection.request(method, path, body=body, headers=values)
            response = connection.getresponse()
            payload = response.read(131073)
            assert len(payload) <= 131072
            return response.status, dict(response.getheaders()), payload
        finally:
            connection.close()

    def projected(source):
        for old, new in [('web:3000', '127.0.0.1:3000'), ('api:8080', '127.0.0.1:8080'),
                         ('minio:9000', '127.0.0.1:9000')]:
            source = re.sub(r'(reverse_proxy\s+(?:@\w+\s+)?)' + re.escape(old) + r'(?=\s|$)',
                            lambda match: match.group(1) + new, source)
        return source

    try:
        for kind, port in [('web', 3000), ('api', 8080), ('minio', 9000)]:
            server = http.server.ThreadingHTTPServer(('127.0.0.1', port), Echo)
            server.kind = kind
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            servers.append(server)
            threads.append(thread)
        for profile in ['prepare', 'disabled', 'split', 'operator', 'operator-mismatch']:
            selected_profile = profile if profile in {'prepare', 'disabled'} else 'split'
            directory = Path('/scratch') / profile
            (directory / 'hosts').mkdir(parents=True, mode=0o700)
            source = (ROOT / 'infra/caddy/Caddyfile').read_text()
            config = directory / 'Caddyfile'
            config.write_text(projected(tls.project(source, args.cert, args.key)))
            selected = ROOT / ('infra/caddy/hosts/' + selected_profile + '.caddy')
            extra = selected.read_text()
            if selected_profile == 'split':
                directive = '\ttls ' + json.dumps(str(args.cert)) + ' ' + json.dumps(str(args.key)) + '\n'
                for name in ['LEGACY_APP_HOST', 'ADMIN_HOST']:
                    marker = '{$' + name + '} {\n'
                    assert extra.count(marker) == 1
                    extra = extra.replace(marker, marker + directive, 1)
            if selected_profile == 'prepare':
                marker = '{$CONSOLE_PREPARE_HOST}, {$ADMIN_HOST} {\n'
                assert extra.count(marker) == 1
                extra = extra.replace(marker, marker + '\ttls ' + json.dumps(str(args.cert)) + ' ' + json.dumps(str(args.key)) + '\n', 1)
            (directory / 'hosts' / selected.name).write_text(projected(extra))
            environment = {'PATH': os.environ['PATH'], 'LANG': 'C', 'LC_ALL': 'C',
                           'TMPDIR': '/scratch', 'XDG_DATA_HOME': str(directory / 'data'),
                           'XDG_CONFIG_HOME': str(directory / 'config'),
                           **{key: value + ':' + str(PORT) for key, value in HOSTS.items()},
                           'REDIRECT_HOSTS_HTTP': 'http://www.fixture.invalid:8081',
                           'HOST_MIGRATION_PROFILE': selected_profile, 'ACME_EMAIL': 'fixture@fixture.invalid',
                           'ACME_CA': 'https://acme.fixture.invalid', 'MAX_REQUEST_BODY': '256MB',
                           'S3_BUCKET_ARTIFACTS': 'fixture-artifacts', 'HSTS_MAX_AGE': '604800'}
            environment['CONSOLE_PREPARE_HOST'] = environment['LEGACY_APP_HOST']
            environment['ADMIN_ORIGIN'] = ('https://' + environment['ADMIN_HOST'] if profile == 'operator'
                                           else 'https://' + environment['APP_HOST'] if profile == 'operator-mismatch' else '')
            log = directory / 'caddy.log'
            process = None
            with log.open('wb') as output:
                try:
                    subprocess.run([str(args.caddy), 'validate', '--adapter', 'caddyfile', '--config', str(config)],
                                   env=environment, stdout=output, stderr=subprocess.STDOUT, timeout=15, check=True)
                    process = subprocess.Popen([str(args.caddy), 'run', '--adapter', 'caddyfile', '--config', str(config)],
                                               env=environment, stdout=output, stderr=subprocess.STDOUT,
                                               start_new_session=True)
                    deadline = time.monotonic() + 20
                    while True:
                        assert process.poll() is None, 'owned Caddy exited'
                        try:
                            if request(HOSTS['PUBLIC_HOST'], '/ko')[0] == 200:
                                break
                        except (OSError, ssl.SSLError):
                            pass
                        assert time.monotonic() < deadline, 'owned Caddy readiness deadline'
                        time.sleep(0.1)

                    def check(case, host, path, expected, *, method='GET', body=None,
                              headers=None, backend=None, destination=None, plain=False, no_upstream=False):
                        before = len(events)
                        status, response_headers, payload = request(host, path, method, body, headers, plain)
                        response_headers = {k.lower(): v for k, v in response_headers.items()}
                        assert status == expected, (profile, case, status, expected)
                        if destination is not None:
                            assert response_headers.get('location') == destination, (case, response_headers)
                        elif status >= 400:
                            assert 'location' not in response_headers, case
                        if no_upstream:
                            assert len(events) == before, case
                        event = json.loads(payload) if backend else None
                        if backend:
                            assert event['backend'] == backend and event['host'] == host + ':' + str(PORT), case
                            assert event['method'] == method and event['uri'] == path, case
                            if body is not None:
                                assert event['body'] == body, case
                        rows.append({'id': 'P2-B-EDGE-' + profile + '-' + case, 'status': status,
                                     'passed': True, 'scope': 'TLS edge with synthetic upstreams'})
                        return response_headers, event

                    check('public', HOSTS['PUBLIC_HOST'], '/ko/docs', 200, backend='web')
                    check('console', HOSTS['APP_HOST'], '/ko/login', 200, backend='web')
                    check('console-api-host', HOSTS['APP_HOST'], '/api/auth/csrf', 200, backend='api')
                    check('console-next-health', HOSTS['APP_HOST'], '/api/healthz', 200, backend='web')
                    check('invitation-return-location', HOSTS['APP_HOST'], '/api/sso/callback', 303,
                          destination='/ko/invite#token=fixture-fragment-secret')
                    for plain in [False, True]:
                        suffix = 'http' if plain else 'https'
                        check('alias-get-' + suffix, HOSTS['REDIRECT_HOSTS'], '/ko/docs?q=fixture-query-secret', 301,
                              destination='https://' + environment['PUBLIC_HOST'] + '/ko/docs?q=fixture-query-secret', plain=plain)
                        h, _ = check('alias-post-' + suffix, HOSTS['REDIRECT_HOSTS'], '/ko/docs', 405,
                                     method='POST', body='fixture-body-secret', no_upstream=True, plain=plain)
                        assert h.get('allow') == 'GET, HEAD'
                        check('alias-api-' + suffix, HOSTS['REDIRECT_HOSTS'], '/api/auth/login', 404,
                              method='POST', body='fixture-body-secret', no_upstream=True, plain=plain)
                        check('alias-query-' + suffix, HOSTS['REDIRECT_HOSTS'], '/ko/login?token=fixture-query-secret',
                              400, no_upstream=True, plain=plain)
                    check('registry', HOSTS['REGISTRY_HOST'], '/acme/network/1.0.0?swift-version=6.1', 200, backend='api')
                    check('registry-management', HOSTS['REGISTRY_HOST'], '/api/auth/me', 404, no_upstream=True)
                    for prefix in ('auth', 'tokens', 'orgs', 'integrations', 'status/incidents', 'account',
                                   'sso', 'invitations', 'billing', 'operator', 'signing'):
                        for suffix in ('', '/fixture'):
                            path = '/api/' + prefix + suffix
                            check('registry-management' + path, HOSTS['REGISTRY_HOST'], path, 404, no_upstream=True)
                    check('registry-trusted-exchange', HOSTS['REGISTRY_HOST'], '/api/publish/trusted/fixture/exchange',
                          200, method='POST', backend='api')
                    check('registry-api-scope-edge-only', HOSTS['REGISTRY_HOST'], '/api/client/1.0.0', 200, backend='api')
                    artifact = '/fixture-artifacts/hash.zip?X-Amz-Signature=fixture-query-secret&X-Amz-Expires=60'
                    _, event = check('artifact', HOSTS['ARTIFACT_HOST'], artifact, 200, backend='minio',
                                     headers={'Authorization': 'Bearer fixture-header-secret'})
                    assert event['authorization'] is None
                    check('artifact-post', HOSTS['ARTIFACT_HOST'], artifact, 404, method='POST', no_upstream=True)
                    _, event = check('forwarded-host', HOSTS['APP_HOST'], '/ko/login', 200, backend='web',
                                     headers={'X-Forwarded-Host': 'untrusted.fixture.invalid',
                                              'Cookie': 'swr_session=fixture-header-secret',
                                              'Authorization': 'Bearer fixture-header-secret'})
                    assert event['forwardedHost'] == environment['APP_HOST']
                    if profile == 'prepare':
                        for host in [HOSTS['LEGACY_APP_HOST'], HOSTS['ADMIN_HOST']]:
                            for method, path in [('GET', '/'), ('HEAD', '/ko/login'),
                                                 ('POST', '/api/auth/login')]:
                                headers, _ = check('prepare-' + host + '-' + method, host, path,
                                                   404, method=method, no_upstream=True)
                                assert headers.get('cache-control') == 'no-store'
                    elif profile == 'disabled':
                        # Caddy's unmatched fixture listener is empty; no migration route is installed.
                        check('legacy-unrouted', HOSTS['LEGACY_APP_HOST'], '/ko/login', 200, no_upstream=True)
                        check('admin-unrouted', HOSTS['ADMIN_HOST'], '/ko', 200, no_upstream=True)
                    else:
                        assets = ['/_next/static/chunks/fixture.js', '/_next/static/media/font.woff2',
                                  '/brand/swift-registry-symbol.png', '/favicon.ico',
                                  '/fonts/PretendardStd-Regular.woff2',
                                  '/_next/static/chunks/app/%5Blocale%5D/login.js']
                        for index, asset in enumerate(assets):
                            check('legacy-static-' + str(index), HOSTS['LEGACY_APP_HOST'], asset, 200, backend='web')
                        before = len(events)
                        check('legacy-static-head', HOSTS['LEGACY_APP_HOST'], assets[0], 200, method='HEAD')
                        assert len(events) == before + 1 and events[-1]['backend'] == 'web'
                        for index, unsafe in enumerate(['/_next/static/../../api/auth/me',
                                                        '/_next/static/%2e%2e/%2e%2e/api/auth/me',
                                                        '/_next/static/%252e%252e/api/auth/me',
                                                        '/brand/..\\..\\api/auth/me']):
                            check('legacy-static-unsafe-' + str(index), HOSTS['LEGACY_APP_HOST'], unsafe,
                                  400, no_upstream=True)
                        check('legacy-recovery-ui-edge-only', HOSTS['LEGACY_APP_HOST'], '/ko/invite', 200, backend='web')
                        check('legacy-oidc-edge-only', HOSTS['LEGACY_APP_HOST'], '/api/sso/callback?state=fixture-query-secret&code=fixture-code', 200, backend='api')
                        check('legacy-saml-edge-only', HOSTS['LEGACY_APP_HOST'], '/api/sso/saml/acs', 200,
                              method='POST', body='SAMLResponse=fixture-body-secret&RelayState=fixture-state', backend='api')
                        billing = '/ko/billing/checkout/success?org=00000000-0000-4000-8000-000000000001&authKey=fixture-query-secret&customerKey=fixture-customer'
                        check('legacy-billing-return-edge-only', HOSTS['LEGACY_APP_HOST'], billing, 200, backend='web')
                        billing_api = '/api/orgs/00000000-0000-4000-8000-000000000001/billing/'
                        check('legacy-billing-authorize-edge-only', HOSTS['LEGACY_APP_HOST'], billing_api + 'authorize', 200,
                              method='POST', body='{"authKey":"fixture-body-secret"}', backend='api')
                        h, _ = check('legacy-billing-write-denied', HOSTS['LEGACY_APP_HOST'], billing_api + 'cancel', 409,
                                     method='POST', no_upstream=True)
                        assert h.get('content-type') == 'application/problem+json'
                        check('legacy-new-key-denied', HOSTS['LEGACY_APP_HOST'], '/api/account/passkeys/options', 409,
                              method='POST', no_upstream=True)
                        check('legacy-query-denied', HOSTS['LEGACY_APP_HOST'], '/ko/reset-password?token=fixture-query-secret', 400, no_upstream=True)
                        check('legacy-dashboard', HOSTS['LEGACY_APP_HOST'], '/ko/dashboard?org=00000000-0000-4000-8000-000000000001', 307,
                              destination='https://' + environment['APP_HOST'] + '/ko/dashboard?org=00000000-0000-4000-8000-000000000001')
                        check('legacy-html-write-denied', HOSTS['LEGACY_APP_HOST'], '/ko/dashboard', 409,
                              method='POST', body='fixture-body-secret', no_upstream=True)
                        check('legacy-new-sso-start', HOSTS['LEGACY_APP_HOST'], '/api/sso/acme/start', 307,
                              destination='https://' + environment['APP_HOST'] + '/api/sso/acme/start')
                        for locale in ['en', 'ja']:
                            check('legacy-sso-locale-' + locale, HOSTS['LEGACY_APP_HOST'],
                                  '/api/sso/acme/start?locale=' + locale + '&ignored=discard', 307,
                                  destination='https://' + environment['APP_HOST'] + '/api/sso/acme/start?locale=' + locale)
                        check('legacy-sso-locale-invalid', HOSTS['LEGACY_APP_HOST'], '/api/sso/acme/start?locale=xx', 307,
                              destination='https://' + environment['APP_HOST'] + '/api/sso/acme/start')
                        check('legacy-sso-post-denied', HOSTS['LEGACY_APP_HOST'], '/api/sso/acme/start', 409,
                              method='POST', body='{"returnTo":"/ko/invite#token=fixture-body-secret"}', no_upstream=True)
                        if profile == 'operator':
                            check('admin-root', HOSTS['ADMIN_HOST'], '/', 307, destination='/ko/operator', no_upstream=True)
                            for locale in ['ko', 'en', 'ja']:
                                for page in ['operator', 'operator-login', 'operator-invitation', 'operator-recovery']:
                                    h, _ = check('admin-' + locale + '-' + page, HOSTS['ADMIN_HOST'], '/' + locale + '/' + page, 200, backend='web')
                                    assert h.get('referrer-policy') == 'no-referrer' and h.get('cache-control') == 'no-store', (
                                        profile, h.get('referrer-policy'), h.get('cache-control'))
                                    assert h.get('x-robots-tag') == 'noindex, nofollow'
                            for suffix, method in [('csrf', 'GET'), ('me', 'GET'), ('passkey/options', 'POST'),
                                                   ('passkey', 'POST'), ('invitation/verify', 'POST'),
                                                   ('invitation/complete', 'POST'), ('logout', 'POST'),
                                                   ('action/options', 'POST'), ('action', 'POST')]:
                                check('admin-api-' + suffix.replace('/', '-'), HOSTS['ADMIN_HOST'], '/api/operator/auth/' + suffix,
                                      200, method=method, body='{}' if method == 'POST' else None, backend='api')
                            for route in ['trusted-publishers', 'supply-chain/candidates']:
                                prefix = '/api/operator/auth/' + route + '/'
                                check('admin-' + route, HOSTS['ADMIN_HOST'], prefix + 'abc', 200, backend='api')
                                check('admin-extra-' + route, HOSTS['ADMIN_HOST'], prefix + 'abc/extra', 404, no_upstream=True)
                            for index, asset in enumerate(assets):
                                check('admin-static-' + str(index), HOSTS['ADMIN_HOST'], asset, 200, backend='web')
                            for index, path in enumerate(['/ko', '/ko/dashboard', '/ko/login', '/ko/docs', '/api/healthz',
                                                          '/api/operator/auth/unknown', '/api/orgs', '/_next/image']):
                                check('admin-unrelated-' + str(index), HOSTS['ADMIN_HOST'], path, 404, no_upstream=True)
                            for index, path in enumerate(['/ko/operator-invitation?token=fixture-query-secret',
                                                          '/_next/static/../../api/auth/me', '/brand/..\\..\\api/auth/me']):
                                check('admin-unsafe-' + str(index), HOSTS['ADMIN_HOST'], path, 400, no_upstream=True)
                            check('admin-html-write-denied', HOSTS['ADMIN_HOST'], '/ko/operator', 404, method='POST', no_upstream=True)
                        else:
                            check('admin-closed', HOSTS['ADMIN_HOST'], '/ko', 404, no_upstream=True)
                            check('admin-login-closed', HOSTS['ADMIN_HOST'], '/ko/operator-login', 404, no_upstream=True)
                            check('admin-api-closed', HOSTS['ADMIN_HOST'], '/api/operator/auth/csrf', 404, no_upstream=True)
                        check('admin-user-login-denied', HOSTS['ADMIN_HOST'], '/api/auth/login', 404,
                              method='POST', no_upstream=True)
                finally:
                    tls.stop(process)
            text = log.read_text()
            for marker in ['fixture-query-secret', 'fixture-header-secret', 'fixture-body-secret', 'fixture-fragment-secret']:
                assert marker not in text, ('credential log leak', profile, marker)
    finally:
        for server in servers:
            server.shutdown()
            server.server_close()
        for thread in threads:
            thread.join(timeout=5)
            assert not thread.is_alive()
    assert rows and len({r['id'] for r in rows}) == len(rows)
    print(json.dumps({'scope': 'isolated TLS edge only; fake API/web/minio; no production auth/payment/DNS proof',
                      'caddy': subprocess.check_output([str(args.caddy), 'version'], text=True).strip(),
                      'sourceSHA256': hashlib.sha256((ROOT / 'infra/caddy/Caddyfile').read_bytes()).hexdigest(),
                      'rows': rows, 'passed': len(rows), 'failed': 0, 'ownedChildrenStopped': True}))


if __name__ == '__main__':
    main()
