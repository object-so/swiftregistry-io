#!/usr/bin/env python3
"""Docker rollback baseline; called only while the deploy transaction owns its lock."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import time

SERVICES = {'server': ('api', 'worker', 'migrate'), 'web': ('web',), 'mc': ('minio-init',),
            'minio': ('minio',), 'postgres': ('postgres',), 'redis': ('redis',), 'caddy': ('caddy',)}
VOLUMES = {'postgres': {'/var/lib/postgresql/data': 'pgdata'}, 'redis': {'/data': 'redisdata'},
           'minio': {'/data': 'miniodata'}, 'caddy': {'/data': 'caddydata', '/config': 'caddyconfig'}}
SECRETS = ('postgres_password', 'minio_root_user', 'minio_root_password', 's3_access_key_id',
           's3_secret_access_key', 'token_hash_pepper', 'database_url', 'toss_secret_key', 'toss_webhook_security_key', 'billing_key_encryption_key')
SECRET_USERS = {'postgres': SECRETS[:1], 'minio': SECRETS[1:3], 'minio-init': SECRETS[1:5],
                'api': SECRETS[3:], 'migrate': SECRETS[3:], 'worker': ('database_url',) + SECRETS[7:]}
PROJECT = 'swiftregistry-prod'
SPOOL_ROLE = 'transfer_spool'
SPOOL_TARGET = '/var/lib/swiftregistry/transfers'
SPOOL_MODES = {'caddy': True, 'worker': False}


def need(condition):
    if not condition:
        raise ValueError('runtime baseline identity or metadata mismatch')


def private(path, mode, contents=True):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        s = os.fstat(fd)
        need(stat.S_ISREG(s.st_mode) and stat.S_IMODE(s.st_mode) == mode
             and s.st_uid in (0, os.getuid()) and s.st_size <= 262144)
        return os.read(fd, 262145) if contents else s.st_size
    finally:
        os.close(fd)


def encoded(value):
    return (json.dumps(value, sort_keys=True, separators=(',', ':')) + '\n').encode()


def override(record):
    services = {s: {'image': record['images'][role], 'pull_policy': 'never'}
                for role, names in SERVICES.items() for s in names}
    services['secrets-init'] = {'image': record['images']['postgres'], 'pull_policy': 'never'}
    return encoded({'services': services, 'volumes': {role: {'name': name, 'external': True}
                                                    for role, name in record['volumes'].items()}})


def main():
    if len(sys.argv) == 4 and sys.argv[1] == 'env-digest':
        path = Path(sys.argv[2])
        need(path.is_absolute() and path.resolve() == path)
        if sys.argv[3] == 'staged':
            for parent in (path.parent, path.parent.parent):
                status = parent.lstat()
                need(stat.S_ISDIR(status.st_mode) and stat.S_IMODE(status.st_mode) == 0o700
                     and status.st_uid in (0, os.getuid()))
        mode = stat.S_IMODE(path.lstat().st_mode)
        need(mode in (0o400, 0o600))
        contents = private(path, mode)
        need(contents)
        print(hashlib.sha256(contents).hexdigest())
        return

    p = argparse.ArgumentParser()
    p.add_argument('operation', choices=('capture', 'verify', 'target', 'cleanup'))
    for name in ('directory', 'lock', 'engine', 'commit'):
        p.add_argument('--' + name, required=True)
    p.add_argument('--sha')
    a = p.parse_args()
    need(re.fullmatch('[0-9a-f]{64}', a.lock) and re.fullmatch('[0-9a-f]{40}', a.commit))
    directory = Path(a.directory)
    ds = directory.lstat()
    need(directory.is_absolute() and directory.resolve() == directory and stat.S_ISDIR(ds.st_mode)
         and stat.S_IMODE(ds.st_mode) == 0o700 and ds.st_uid in (0, os.getuid()))
    base = directory / ('.rollback-baseline-' + a.lock + '.json')
    patch = directory / ('.rollback-baseline-' + a.lock + '.override.json')
    if a.operation == 'capture':
        if any(directory.glob('.rollback-baseline-*')):
            raise SystemExit('unreconciled runtime baseline present; deployment blocked')
        intent = directory / ('.rollback-baseline-' + a.lock + '.intent.json')
        fd = os.open(intent, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        identity = os.fstat(fd)
        def retire_intent():
            current = intent.lstat()
            need((current.st_dev, current.st_ino, current.st_uid) ==
                 (identity.st_dev, identity.st_ino, identity.st_uid)
                 and stat.S_ISREG(current.st_mode) and stat.S_IMODE(current.st_mode) == 0o600)
            intent.unlink()
            need(not os.path.lexists(intent))
        with os.fdopen(fd, 'wb') as output:
            output.write(encoded({'lock': a.lock, 'engine': a.engine, 'commit': a.commit,
                                  'phase': 'capture-pending'}))
            output.flush(); os.fsync(output.fileno())
        directory_fd = os.open(directory, os.O_RDONLY)
        try: os.fsync(directory_fd)
        finally: os.close(directory_fd)
    def perform():
        if a.operation != 'capture':
            raw = private(base, 0o600)
            need(hashlib.sha256(raw).hexdigest() == a.sha)
            record = json.loads(raw)
            need(record['lock'] == a.lock and record['engine'] == a.engine and record['commit'] == a.commit)
            need(private(patch, 0o600) == override(record))
        deadline = time.monotonic() + 120
        binary = os.environ['DOCKER_BIN']
        def call(*args):
            remaining = deadline - time.monotonic()
            need(remaining > 0)
            result = subprocess.run([binary, *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    timeout=min(20, remaining), check=True)
            need(len(result.stdout) <= 2097152)
            return result.stdout.decode().strip()
        context = os.environ.get('DOCKER_CONTEXT')
        endpoint = (call('context', 'inspect', context, '--format', '{{.Endpoints.docker.Host}}') if context
                    else os.environ.get('DOCKER_HOST') or call('context', 'inspect', '--format', '{{.Endpoints.docker.Host}}'))
        need(endpoint.startswith('unix:///') and '\n' not in endpoint)
        def docker(*args):
            return call('--host', endpoint, *args)
        def inspect(kind, identity):
            objects = json.loads(docker(kind, 'inspect', identity))
            need(isinstance(objects, list) and len(objects) == 1)
            return objects[0]
        need(docker('info', '--format', '{{.ID}}') == a.engine)
        lock = inspect('container', 'swiftregistry-prod-deploy-lock')
        need(lock['Id'] == a.lock and lock['State']['Running'] is True)
        if a.operation == 'cleanup':
            need(not os.path.lexists(directory / ('.rollback-baseline-' + a.lock + '.intent.json')))
            patch.unlink(); base.unlink()
            return
        checkpoint_path = directory / '.deployment'
        checkpoint_mode = stat.S_IMODE(checkpoint_path.lstat().st_mode)
        need(checkpoint_mode in (0o400, 0o600))
        checkpoint = private(checkpoint_path, checkpoint_mode)
        checkpoint_digest = hashlib.sha256(checkpoint).hexdigest()
        if a.operation != 'capture':
            need(checkpoint_digest == record['checkpoint_sha256'])
        if a.operation == 'capture':
            lines = checkpoint.decode().splitlines()
            if lines and re.fullmatch(r'env-v1 [A-Za-z0-9_-]{1,128} [0-9a-f]{64}', lines[-1]):
                lines.pop()
            need(len(lines) in (8, 11) and lines[0] == a.commit)
            refs = dict(zip(SECRETS, lines[1:]))
            record = {'commit': a.commit, 'lock': a.lock, 'engine': a.engine,
                      'checkpoint_sha256': checkpoint_digest,
                      'refs': refs, 'images': {}, 'volumes': {}, 'volume_metadata': {}, 'containers': {}}
            spool_mounts = {}
            for role, names in SERVICES.items():
                ids = set()
                for service in names:
                    cids = docker('ps', '-a', '--no-trunc', '-q', '--filter', 'label=com.docker.compose.project=' + PROJECT,
                                  '--filter', 'label=com.docker.compose.service=' + service).splitlines()
                    need(len(cids) == 1 and re.fullmatch('[0-9a-f]{64}', cids[0]))
                    c = inspect('container', cids[0]); labels = c['Config']['Labels']
                    need(c['Id'] == cids[0] and labels['com.docker.compose.project'] == PROJECT
                         and labels['com.docker.compose.service'] == service)
                    if service in ('migrate', 'minio-init'):
                        need(c['State']['Status'] == 'exited' and c['State']['ExitCode'] == 0)
                    else:
                        need(c['State']['Running'] is True)
                    image = c['Image']; need(re.fullmatch('sha256:[0-9a-f]{64}', image))
                    ids.add(image); record['containers'][service] = c['Id']
                    for destination, volume_role in VOLUMES.get(service, {}).items():
                        mounts = [m for m in c['Mounts'] if m['Destination'] == destination]
                        need(len(mounts) == 1 and mounts[0]['Type'] == 'volume')
                        record['volumes'][volume_role] = mounts[0]['Name']
                    if service in SPOOL_MODES:
                        mounts = [m for m in c['Mounts'] if m['Destination'] == SPOOL_TARGET]
                        if mounts:
                            need(len(mounts) == 1 and mounts[0]['Type'] == 'volume'
                                 and mounts[0]['RW'] is SPOOL_MODES[service])
                            spool_mounts[service] = mounts[0]['Name']
                    for secret in SECRET_USERS.get(service, ()):
                        if secret not in refs:
                            continue
                        mounts = [m for m in c['Mounts'] if m['Destination'] == '/run/secrets/' + secret]
                        need(len(mounts) == 1 and mounts[0]['Type'] == 'bind' and mounts[0]['RW'] is False
                             and mounts[0]['Source'] == refs[secret])
                need(len(ids) == 1); record['images'][role] = ids.pop()
            if spool_mounts:
                need(spool_mounts.keys() == SPOOL_MODES.keys() and len(set(spool_mounts.values())) == 1)
                record['volumes'][SPOOL_ROLE] = spool_mounts['caddy']
        for secret, path in record['refs'].items():
            need(re.fullmatch(re.escape(str(directory / secret)) + r'\.[0-9a-f]{16}', path))
            need(bool(private(path, 0o444, contents=False)))
        baseline_roles = {role for targets in VOLUMES.values() for role in targets.values()}
        roles = set(record['volumes'])
        need(roles in (baseline_roles, baseline_roles | {SPOOL_ROLE})
             and len(set(record['volumes'].values())) == len(roles))
        for role, name in record['volumes'].items():
            v = inspect('volume', name)
            need(v['Name'] == name and v['Labels']['com.docker.compose.project'] == PROJECT
                 and v['Labels']['com.docker.compose.volume'] == role)
            metadata = {key: v[key] for key in ('CreatedAt', 'Driver', 'Scope', 'Options')}
            if a.operation == 'capture': record['volume_metadata'][role] = metadata
            else: need(metadata == record['volume_metadata'][role])
        for image in record['images'].values():
            need(inspect('image', image)['Id'] == image)
        if a.operation == 'target':
            raw_config = sys.stdin.buffer.read(2097153)
            need(len(raw_config) <= 2097152)
            config = json.loads(raw_config)
            need(config['name'] == PROJECT)
            for service, targets in VOLUMES.items():
                for destination, role in targets.items():
                    all_mounts = config['services'][service]['volumes']
                    mounts = [m for m in all_mounts if m['target'] == destination]
                    for mount in all_mounts:
                        target = mount['target']
                        need(isinstance(target, str) and target.startswith('/')
                             and all(part not in ('.', '..', '') for part in target.split('/')[1:]))
                        if target != destination:
                            need(not target.startswith(destination + '/') and not destination.startswith(target + '/'))
                    need(len(mounts) == 1 and mounts[0]['type'] == 'volume' and mounts[0]['source'] == role
                         and 'subpath' not in mounts[0].get('volume', {})
                         and config['volumes'][role]['name'] == record['volumes'][role])
            spool_targets = {service: config['services'].get(service, {}).get('volumes', []) for service in SPOOL_MODES}
            if SPOOL_ROLE in roles or any(m['target'] == SPOOL_TARGET for mounts in spool_targets.values() for m in mounts):
                for service, mounts in spool_targets.items():
                    direct = [m for m in mounts if m['target'] == SPOOL_TARGET]
                    need(len(direct) == 1 and direct[0]['type'] == 'volume' and direct[0]['source'] == SPOOL_ROLE
                         and 'subpath' not in direct[0].get('volume', {})
                         and direct[0].get('read_only', False) is (not SPOOL_MODES[service]))
                    for mount in mounts:
                        target = mount['target']
                        if target != SPOOL_TARGET:
                            need(not target.startswith(SPOOL_TARGET + '/') and not SPOOL_TARGET.startswith(target + '/'))
                name = config['volumes'][SPOOL_ROLE]['name']
                need(name == PROJECT + '_' + SPOOL_ROLE and
                     (SPOOL_ROLE not in roles or name == record['volumes'][SPOOL_ROLE]))
        lock = inspect('container', 'swiftregistry-prod-deploy-lock')
        need(lock['Id'] == a.lock and lock['State']['Running'] is True)
        need(docker('info', '--format', '{{.ID}}') == a.engine)
        if a.operation == 'capture':
            # Rebuilding :prod deletes the running image from the containerd store unless another tag holds it.
            for role in ('server', 'web'):
                docker('tag', record['images'][role], 'swiftregistry-' + role + ':rollback')
            made = []
            try:
                for path, data in ((base, encoded(record)), (patch, override(record))):
                    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
                    made.append(path)
                    with os.fdopen(fd, 'wb') as output:
                        output.write(data); output.flush(); os.fsync(output.fileno())
                return hashlib.sha256(encoded(record)).hexdigest()
            except Exception:
                for path in made: path.unlink()
                raise
    try:
        result = perform()
    except Exception:
        if a.operation == 'capture': retire_intent()
        raise
    else:
        if a.operation == 'capture':
            retire_intent()
            print(result)


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        raise SystemExit('runtime baseline capture interrupted; preserve pending ledger')
    except Exception:
        raise SystemExit('runtime baseline verification failed; stack unchanged or rollback withheld')
