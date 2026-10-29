#!/usr/bin/env python3
"""Single-host, isolated GC identity. Never provision IAM or activate a schedule."""
import argparse
import calendar
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid
from urllib.parse import urlsplit


class Failure(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Failure(message)


def private_secret(path):
    """No symlinks, foreign owners, shared permissions, hard links or line encoding."""
    path = Path(path).absolute()
    for ancestor in [path, *path.parents]:
        info = ancestor.lstat()
        require(not stat.S_ISLNK(info.st_mode), 'secret symlinks are forbidden')
        if ancestor != path:
            require(info.st_uid in {0, os.getuid()}, 'foreign secret ancestor')
            require(not info.st_mode & 0o022 or (info.st_uid == 0 and info.st_mode & stat.S_ISVTX),
                    'writable secret ancestor')
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and
                not info.st_mode & 0o077 and info.st_nlink == 1, 'secret must be an owned private regular file')
        data = os.read(fd, 2049)
        require(0 < len(data) == info.st_size <= 2048 and not any(c < 32 or c == 127 for c in data),
                'secret must be nonempty, bounded UTF-8 without control bytes or newlines')
        after = os.fstat(fd)
        require((info.st_dev, info.st_ino, info.st_mtime_ns, info.st_ctime_ns, info.st_size) ==
                (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns, after.st_size), 'secret changed while reading')
        return data.decode('utf-8'), (info.st_dev, info.st_ino, info.st_mtime_ns)
    finally:
        os.close(fd)


class Collector:
    def __init__(self, age):
        self.age = age
        self.endpoint = None
        self.engine = None
        self.temp = None
        self.lock = None
        self.lock_verified = False
        self.collector = None
        self.lock_attempted = False
        self.collector_attempted = False
        self.completed = False
        self.token = uuid.uuid4().hex
        print("GC run=" + self.token, file=sys.stderr, flush=True)
        self.name = 'swiftregistry-gc-' + self.token
        self.label = 'io.swiftregistry.gc-owner=' + self.token
        self.deadline = time.monotonic() + 1800
        self.api = self.image = self.lock_name = None
        self.clean_env = {k: os.environ[k] for k in ('PATH', 'HOME', 'LANG', 'LC_ALL', 'DOCKER_CONFIG') if k in os.environ}
        # Credentials are never inherited by Docker, except through our private envfile.
        self.clean_env.pop('DOCKER_AUTH_CONFIG', None)

    def docker(self, *args, timeout=20, check=True, stream=False, input=None):
        command = ['docker']
        if self.endpoint:
            command += ['--host', self.endpoint]
        remaining = min(timeout, self.deadline - time.monotonic())
        require(remaining > 0, 'GC deadline exceeded')
        result = subprocess.run([*command, *args], env=self.clean_env, timeout=remaining, input=input,
                                stdout=None if stream else subprocess.PIPE,
                                stderr=None if stream else subprocess.PIPE, text=True, encoding='utf-8')
        if check:
            require(result.returncode == 0, 'Docker ' + args[0] + ' failed')
        return result

    def inspect(self, identity):
        return json.loads(self.docker('inspect', identity).stdout)[0]

    def same_engine(self):
        require(self.docker('info', '--format', '{{.ID}}').stdout.strip() == self.engine,
                'Docker engine changed; refusing mutation')

    def owned(self, identity, name, image):
        data = self.inspect(identity)
        require(data['Id'] == identity and data['Name'].lstrip('/') == name and
                data['Config']['Image'] == image and data['Image'] == image and
                data['Config'].get('Labels', {}).get('io.swiftregistry.gc-owner') == self.token,
                'resource ownership mismatch')
        return data

    @staticmethod
    def binding(api, destination):
        require(destination and destination.startswith('/'), 'required file binding is absent')
        matches = [m for m in api['Mounts'] if m['Destination'] == destination]
        require(len(matches) == 1 and matches[0]['Type'] == 'bind' and not matches[0]['RW'],
                'expected one read-only file bind')
        source = Path(matches[0]['Source'])
        require(source.is_absolute() and source.is_file() and not source.is_symlink() and
                ',' not in str(source) and '\n' not in str(source), 'unsafe host file binding')
        return str(source)

    @staticmethod
    def started_nanoseconds(value):
        match = re.fullmatch(r'(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d{1,9}))?Z', value)
        require(match is not None, 'API start timestamp is unavailable')
        seconds = calendar.timegm(time.strptime(match[1], '%Y-%m-%dT%H:%M:%S'))
        return seconds * 1_000_000_000 + int((match[2] or '').ljust(9, '0'))

    def mounted_file_identity(self, container, path):
        # GNU stat is part of the exact deployed image's coreutils contract.
        # Only metadata is read; a missing/incompatible stat fails before GC.
        value = self.docker('exec', container, '/usr/bin/timeout', '--kill-after=1s', '5s',
                            '/usr/bin/stat', '-Lc', '%d:%i:%Y:%y', '--', path, timeout=8).stdout.strip()
        match = re.fullmatch(r'(\d+):(\d+):(-?\d+):\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.(\d{9}) [+-]\d{4}', value)
        require(match is not None, 'DB file metadata is unavailable')
        return int(match[1]), int(match[2]), int(match[3]) * 1_000_000_000 + int(match[4])

    def prepare(self):
        access, _ = private_secret(os.environ['GC_ACCESS_KEY_ID_FILE'])
        secret, _ = private_secret(os.environ['GC_SECRET_ACCESS_KEY_FILE'])
        context = os.environ.get('DOCKER_CONTEXT')
        host = os.environ.get('DOCKER_HOST')
        # Match Docker CLI precedence (and backup-prod.sh) before sanitizing the
        # subsequent commands. Never silently replace an explicit remote target.
        if context:
            require(not context.startswith('-') and not any(ord(c) < 32 for c in context), 'invalid Docker context')
            self.endpoint = self.docker('context', 'inspect', '--format', '{{.Endpoints.docker.Host}}', context).stdout.strip()
        elif host:
            self.endpoint = host
        else:
            self.endpoint = self.docker('context', 'inspect', '--format', '{{.Endpoints.docker.Host}}').stdout.strip()
        require(self.endpoint.startswith('unix:///') and len(self.endpoint) > len('unix:///') and
                not any(ord(c) < 32 or ord(c) == 127 for c in self.endpoint),
                'only a local Unix Docker daemon is supported')
        self.engine = self.docker('info', '--format', '{{.ID}}').stdout.strip()
        require(bool(self.engine), 'missing Docker engine identity')
        project = os.environ.get('BACKUP_COMPOSE_PROJECT', 'swiftregistry-prod')
        require(bool(re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_.-]*', project)), 'invalid compose project')
        self.lock_name = project + '-backup-lock'
        ids = self.docker('ps', '--no-trunc', '-q', '--filter', 'label=com.docker.compose.project=' + project,
                          '--filter', 'label=com.docker.compose.service=api').stdout.split()
        require(len(ids) == 1, 'expected exactly one running API container')
        self.api = ids[0]
        api = self.inspect(self.api)
        require(api['Id'] == self.api and api['State']['Running'], 'API identity/state changed')
        self.image = api['Image']
        require(bool(re.fullmatch(r'sha256:[0-9a-f]{64}', self.image)), 'API image ID is not exact')
        image_data = json.loads(self.docker('image', 'inspect', self.image).stdout)[0]
        require(image_data['Id'] == self.image and not image_data['Config'].get('Volumes'),
                'collector image must have no implicit volumes')
        values = dict(item.split('=', 1) for item in api['Config']['Env'] if '=' in item)
        db_source = self.binding(api, values.get('DATABASE_URL_FILE'))
        api_access = values.get('S3_ACCESS_KEY_ID')
        api_access_revision = None
        if values.get('S3_ACCESS_KEY_ID_FILE'):
            # Public key ID may be an immutable 0444 revision, unlike private GC files.
            fd = os.open(self.binding(api, values['S3_ACCESS_KEY_ID_FILE']), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            try:
                info = os.fstat(fd)
                require(stat.S_ISREG(info.st_mode) and info.st_uid in {0, os.getuid()} and
                        not info.st_mode & 0o022 and info.st_nlink == 1, 'API key ID revision is unsafe')
                data = os.read(fd, 2049)
                require(0 < len(data) == info.st_size <= 2048, 'API key ID revision is empty or oversized')
                after = os.fstat(fd)
                require((info.st_dev, info.st_ino, info.st_mtime_ns, info.st_ctime_ns, info.st_size) ==
                        (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns, after.st_size), 'API key ID changed while reading')
                api_access = data.decode('utf-8').rstrip('\r\n')
                require(api_access and not any(ord(c) < 32 or ord(c) == 127 for c in api_access), 'API key ID has control bytes')
                api_access_revision = (info.st_dev, info.st_ino, info.st_mtime_ns)
            finally:
                os.close(fd)
            require(api_access_revision == self.mounted_file_identity(self.api, values['S3_ACCESS_KEY_ID_FILE']),
                    'API key ID host revision differs from actual API binding')
            require(api_access_revision[2] <= self.started_nanoseconds(api['State']['StartedAt']),
                    'API key ID changed after API startup; immutable revision required')
        require(api_access and access != api_access, 'dedicated GC identity must differ from API access key')
        metadata = {key: values[key] for key in ('S3_ENDPOINT', 'S3_REGION', 'S3_BUCKET_ARTIFACTS', 'S3_FORCE_PATH_STYLE') if key in values}
        require(metadata.get('S3_BUCKET_ARTIFACTS'), 'artifact bucket is absent')
        if not metadata.get('S3_REGION'):
            metadata['S3_REGION'] = values.get('AWS_REGION') or values.get('AWS_DEFAULT_REGION') or 'us-east-1'
        require(all(not any(ord(c) < 32 or ord(c) == 127 for c in value) for value in metadata.values()),
                'invalid S3 metadata')
        if metadata.get('S3_ENDPOINT'):
            endpoint = urlsplit(metadata['S3_ENDPOINT'])
            require(endpoint.scheme in {'http', 'https'} and endpoint.hostname and
                    not endpoint.username and not endpoint.password and not endpoint.query and not endpoint.fragment,
                    'S3 endpoint must not contain credentials or query data')
        # Preserve the deployed image's file-reading UID; never copy DB contents or unrelated mounts.
        user = api['Config'].get('User') or '0:0'
        require(bool(re.fullmatch(r'[a-zA-Z0-9_.-]+(?::[a-zA-Z0-9_.-]+)?', user)), 'unsafe API user')
        self.temp = Path(tempfile.mkdtemp(prefix='swiftregistry-gc-'))
        self.temp.chmod(0o700)
        envfile = self.temp / 'collector.env'
        entries = {**metadata, 'DATABASE_URL_FILE': '/run/secrets/gc-database-url',
                   'S3_ACCESS_KEY_ID_FILE': '/tmp/gc-credentials/access-key',
                   'S3_SECRET_ACCESS_KEY_FILE': '/tmp/gc-credentials/secret-key',
                   'SWIFTREGISTRY_ENV': 'production', 'HOME': '/tmp'}
        with os.fdopen(os.open(envfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'w', encoding='utf-8') as handle:
            handle.write(''.join(key + '=' + value + '\n' for key, value in entries.items()))
        self.same_engine()
        # Read-only capability probe is still bounded to five seconds inside the deployed API.
        self.docker('exec', self.api, '/usr/bin/timeout', '--kill-after=1s', '5s',
                    '/app/RegistryWorker', 'gc', '--help', timeout=8)
        uid = self.docker('exec', self.api, '/usr/bin/timeout', '--kill-after=1s', '5s', '/usr/bin/id', '-u', timeout=8).stdout.strip()
        require(uid.isdecimal() and int(uid) > 0, 'deployed file-reading user must be non-root')
        self.same_engine()
        self.lock_attempted = True
        self.lock = self.docker('run', '-d', '--rm', '--pull', 'never', '--name', self.lock_name,
                                '--label', self.label, '--network', 'none', '--read-only', '--cap-drop', 'ALL',
                                '--security-opt', 'no-new-privileges', '--cpus', '0.1', '--memory', '32m',
                                '--pids-limit', '16', '--entrypoint', '/bin/sh', self.image,
                                '-c', 'while :; do sleep 3600; done').stdout.strip()
        self.owned(self.lock, self.lock_name, self.image)
        self.lock_verified = True
        print("GC owned_lock=" + self.lock + " run=" + self.token, file=sys.stderr, flush=True)
        # Fail closed if deployment changed while preflight/lock acquisition ran.
        current = self.inspect(self.api)
        require(current['State']['Running'] and current['Image'] == self.image and current['Mounts'] == api['Mounts'],
                'API deployment changed during preflight')
        self.same_engine()
        self.collector_attempted = True
        self.collector = self.docker('create', '--pull', 'never', '--name', self.name, '--label', self.label,
                                     '--network', 'container:' + self.api, '--read-only', '--cap-drop', 'ALL',
                                     '--security-opt', 'no-new-privileges', '--user', user, '--cpus', '1',
                                     '--memory', '512m', '--pids-limit', '64', '--tmpfs', '/tmp:rw,nosuid,nodev,noexec,size=64m',
                                     '--log-driver', 'none', '--env-file', str(envfile),
                                     '--mount', 'type=bind,src=' + db_source + ',dst=/run/secrets/gc-database-url,readonly',
                                     '--entrypoint', '/bin/sh', self.image, '-ec',
                                     'while :; do sleep 3600; done').stdout.strip()
        data = self.owned(self.collector, self.name, self.image)
        require(not any(m['Type'] == 'volume' for m in data['Mounts']), 'unexpected anonymous volume')
        self.same_engine()
        self.docker('start', self.collector)
        data = self.owned(self.collector, self.name, self.image)
        require(data['State']['Running'] and not data['State']['OOMKilled'], 'isolated collector is not running')
        # Docker Config.Env contains only file paths. Secret bytes cross stdin into
        # this container's private tmpfs, never argv, host envfile or Docker metadata.
        self.docker('exec', '-i', self.collector, '/bin/sh', '-ec',
                    'umask 077; mkdir -m 700 /tmp/gc-credentials; cat > /tmp/gc-credentials/access-key; chmod 600 /tmp/gc-credentials/access-key',
                    input=access)
        self.docker('exec', '-i', self.collector, '/bin/sh', '-ec',
                    'umask 077; cat > /tmp/gc-credentials/secret-key; chmod 600 /tmp/gc-credentials/secret-key',
                    input=secret)
        self.same_engine()
        self.owned(self.collector, self.name, self.image)
        current = self.inspect(self.api)
        require(current['State']['Running'] and current['State']['StartedAt'] == api['State']['StartedAt'],
                'API restarted during GC preparation')
        if api_access_revision is not None:
            require(api_access_revision == self.mounted_file_identity(self.api, values['S3_ACCESS_KEY_ID_FILE']),
                    'API key ID binding changed during GC preparation')
        api_file = self.mounted_file_identity(self.api, values['DATABASE_URL_FILE'])
        collector_file = self.mounted_file_identity(self.collector, '/run/secrets/gc-database-url')
        require(api_file == collector_file, 'API and collector DB file bindings differ')
        require(api_file[2] <= self.started_nanoseconds(current['State']['StartedAt']),
                'DB file changed after API startup; immutable secret revision required')
        result = self.docker('exec', self.collector, '/app/RegistryWorker', 'gc',
                             '--minimum-age-hours', self.age, '--writers-fenced',
                             timeout=1800, check=False, stream=True)
        data = self.owned(self.collector, self.name, self.image)
        require(result.returncode == 0 and data['State']['Running'] and
                not data['State']['OOMKilled'], 'GC failed or completion is unknown')
        self.completed = True

    def cleanup(self):
        # A fresh bounded cleanup budget does not assert remote DELETE quiescence.
        self.deadline = time.monotonic() + 90
        errors = []
        for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
            signal.signal(sig, signal.SIG_IGN)
        # Remove secret-bearing host files even when the Docker daemon is unavailable.
        if self.temp is not None:
            try:
                shutil.rmtree(self.temp)
                require(not self.temp.exists(), 'private files remain')
            except Exception:
                errors.append('private envfile cleanup failed')
        try:
            if self.collector_attempted:
                unknown_create = self.collector is None
                observed = False
                reconcile_deadline = min(self.deadline - 20, time.monotonic() + 30)
                while True:
                    self.same_engine()
                    ids = self.docker('ps', '-a', '--no-trunc', '-q', '--filter', 'label=' + self.label).stdout.split()
                    for identity in ids:
                        data = self.inspect(identity)
                        if data['Name'].lstrip('/') != self.name:
                            continue  # Preserve the backup/GC lock on failure.
                        require(not self.collector or identity == self.collector, 'collector ID changed')
                        self.owned(identity, self.name, self.image)
                        observed = True
                        self.collector = identity
                        self.docker('rm', '-f', '-v', identity)
                    remaining = self.docker('ps', '-a', '--no-trunc', '-q', '--filter', 'label=' + self.label,
                                            '--filter', 'name=^/' + self.name + '$').stdout.strip()
                    if not remaining and (observed or not unknown_create):
                        break
                    require(time.monotonic() < reconcile_deadline,
                            'collector cleanup indeterminate run=' + self.token + ' name=' + self.name)
                    # An empty inventory is not proof that an in-flight create ended.
                    time.sleep(1)
        except Failure as error:
            errors.append(str(error))
        except Exception:
            errors.append('collector cleanup unverified run=' + self.token + ' name=' + self.name)
        # A lost run response never authorizes deleting someone else's pre-existing backup lock.
        if self.lock_attempted and not self.lock:
            try:
                ids = self.docker('ps', '-a', '--no-trunc', '-q', '--filter', 'label=' + self.label).stdout.split()
                for identity in ids:
                    if self.inspect(identity)['Name'].lstrip('/') == self.lock_name:
                        self.owned(identity, self.lock_name, self.image)
                        self.lock = identity
                        self.lock_verified = True
                        print("GC owned_lock=" + self.lock + " run=" + self.token, file=sys.stderr, flush=True)
                if not self.lock:
                    errors.append('lock acquisition indeterminate run=' + self.token + ' name=' + self.lock_name)
            except Exception:
                errors.append('lock acquisition indeterminate run=' + self.token + ' name=' + self.lock_name)
        if self.lock:
            if self.completed and not errors:
                try:
                    self.same_engine()
                    self.owned(self.lock, self.lock_name, self.image)
                    self.docker('rm', '-f', '-v', self.lock)
                    require(not self.docker('ps', '-a', '--no-trunc', '-q', '--filter', 'id=' + self.lock).stdout.strip(),
                            'lock remains')
                except Exception:
                    errors.append('lock release failed')
            else:
                if self.lock_verified:
                    print('GC failed or completion is unknown: retaining lock ' + self.lock + ' run=' + self.token + '; do not retry before verified recovery.', file=sys.stderr)
                else:
                    print('GC lock ownership unverified run=' + self.token + '; inspect acquisition outcome before recovery.', file=sys.stderr)
        require(not errors, '; '.join(errors))


def main():
    parser = argparse.ArgumentParser(allow_abbrev=False)
    require(sys.argv[1:].count('--minimum-age-hours') == 1 and not any(arg.startswith('--minimum-age-hours=') for arg in sys.argv[1:]),
            'minimum age is required exactly once as a separate argument')
    parser.add_argument('--minimum-age-hours', required=True)
    parser.add_argument('--writers-fenced', action='store_true', required=True)
    args = parser.parse_args()
    require(bool(re.fullmatch(r'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)', args.minimum_age_hours)), 'minimum age must be positive decimal hours')
    age = float(args.minimum_age_hours)
    require(age > 0 and math.isfinite(age * 3600), 'minimum age must be positive finite hours')
    require(os.environ.get('GC_ACCESS_KEY_ID_FILE') and os.environ.get('GC_SECRET_ACCESS_KEY_FILE'),
            'GC_ACCESS_KEY_ID_FILE and GC_SECRET_ACCESS_KEY_FILE are required; API-exec fallback is forbidden')
    instance = Collector(args.minimum_age_hours)
    def cancelled(number, frame):
        raise SystemExit(128 + number)
    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, cancelled)
    try:
        instance.prepare()
    finally:
        instance.cleanup()


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        # Never print Docker stderr, inspected configuration, paths or credential values.
        print('ERROR: ' + (str(error) if isinstance(error, Failure) else type(error).__name__), file=sys.stderr)
        sys.exit(1)
