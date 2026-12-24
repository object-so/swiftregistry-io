#!/usr/bin/env python3
"""MinIO·Caddy non-root volume transition. Dry-run unless --execute; runs under the deploy lock."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tarfile

PROJECT = 'swiftregistry-prod'
LOCK_NAME = PROJECT + '-deploy-lock'
BACKUP_LOCK = PROJECT + '-backup-lock'
ROLES = ('miniodata', 'caddydata', 'caddyconfig')
# Public edge first, MinIO last: nothing can reach a writer once its upstream is gone.
WRITERS = ('caddy', 'web', 'api', 'worker', 'minio')
TARGET = 10001
INTERNAL_PREFIX = './.minio.sys'
CONVERTING = 'converting'
RESTORING = 'restoring'
COMMITTED = 'committed'
UNRESTORED = '.nonroot-converted-unrestored'
SURVEY = ('kb="$(du -sk /v | cut -f1)"; total="$(find /v -print0 | tr -cd "\\000" | wc -c)"; '
          'root="$(find /v -user 0 -group 0 -print0 | tr -cd "\\000" | wc -c)"; '
          f'conv="$(find /v -user {TARGET} -group {TARGET} -print0 | tr -cd "\\000" | wc -c)"; '
          'echo "$kb $total $root $conv"')
ARCHIVE = 'tar -cf - -C /v .'
# Children first, root last: a root-owned top directory proves an interrupted conversion.
CONVERT = f'find /v -mindepth 1 -exec chown -h {TARGET}:{TARGET} {{}} + && chown {TARGET}:{TARGET} /v'
WRITE_PROBE = 'touch /v/.nonroot-write-probe && rm /v/.nonroot-write-probe'
EXTRACT = ('find /v -mindepth 1 -delete && umask 0 && tar -xf - --numeric-owner -C /v '
           '&& chown {uid}:{gid} /v && chmod {mode:o} /v')


class WritesAfterSnapshot(Exception):
    pass


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sync_directory(path):
    directory = os.open(path, os.O_RDONLY)
    os.fsync(directory)
    os.close(directory)


def durable_marker(path):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    os.fsync(fd)
    os.close(fd)
    sync_directory(path.parent)


def file_sha256(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as source:
        while chunk := source.read(1048576):
            digest.update(chunk)
    return digest.hexdigest()


def member_name(raw):
    name = raw.rstrip('/') or '.'
    return name if name == '.' or name.startswith('./') else './' + name


def snapshot_prefix_sha256(path, name, length):
    with open(path, 'rb') as handle, tarfile.open(fileobj=handle, mode='r|') as archive:
        for member in archive:
            if member_name(member.name) == name and member.isreg():
                digest, source, left = hashlib.sha256(), archive.extractfile(member), length
                while left and (chunk := source.read(min(left, 1048576))):
                    digest.update(chunk)
                    left -= len(chunk)
                return digest.hexdigest()
    return None


def manifest_of(handle):
    entries = {}
    with tarfile.open(fileobj=handle, mode='r|') as archive:
        for member in archive:
            entry = {'type': member.type.decode(), 'uid': member.uid, 'gid': member.gid, 'mode': member.mode,
                     'size': member.size, 'link': member.linkname}
            if member.isreg():
                digest = hashlib.sha256()
                source = archive.extractfile(member)
                while chunk := source.read(1048576):
                    digest.update(chunk)
                entry['sha256'] = digest.hexdigest()
            entries[member_name(member.name)] = entry
    need('.' in entries, 'archive has no root entry')
    return entries


def business(entries):
    """Object files only: uid/gid changed on purpose, .minio.sys is the server's own and minio-init may add empty buckets."""
    return {name: {key: value for key, value in entry.items() if key not in ('uid', 'gid')}
            for name, entry in entries.items()
            if entry['type'] != tarfile.DIRTYPE.decode() and not name.startswith(INTERNAL_PREFIX + '/')}


class Docker:
    def __init__(self):
        self.binary = os.environ.get('DOCKER_BIN', 'docker')
        self.host = None
        context = os.environ.get('DOCKER_CONTEXT')
        self.host = (self.text('context', 'inspect', context, '--format', '{{.Endpoints.docker.Host}}') if context
                     else os.environ.get('DOCKER_HOST')
                     or self.text('context', 'inspect', '--format', '{{.Endpoints.docker.Host}}'))
        need(self.host.startswith('unix:///') and '\n' not in self.host, 'Docker endpoint must be a local unix socket')
        self.helpers = 0

    def command(self, *args):
        return [self.binary, *(('--host', self.host) if self.host else ()), *args]

    def text(self, *args):
        result = subprocess.run(self.command(*args), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=120)
        need(result.returncode == 0, 'docker ' + args[0] + ' failed')
        return result.stdout.decode().strip()

    def inspect(self, kind, name):
        objects = json.loads(self.text(kind, 'inspect', name))
        need(isinstance(objects, list) and len(objects) == 1, 'ambiguous ' + kind)
        return objects[0]

    def exists(self, name):
        return subprocess.run(self.command('container', 'inspect', name), stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, timeout=120).returncode == 0

    def service(self, name):
        ids = self.text('ps', '-a', '--no-trunc', '-q', '--filter', 'label=com.docker.compose.project=' + PROJECT,
                        '--filter', 'label=com.docker.compose.service=' + name).splitlines()
        need(len(ids) <= 1, 'ambiguous service container')
        return ids[0] if ids else None

    def helper_args(self, role, script, image, user, caps, read_only, stdin=False):
        self.helpers += 1
        name = f'{PROJECT}-nonroot-{os.getpid()}-{self.helpers}'
        args = ['run', *(('-i',) if stdin else ()), '--rm', '--pull', 'never', '--name', name, '--network', 'none', '--read-only',
                '--log-driver', 'none', '--security-opt', 'no-new-privileges', '--cap-drop', 'ALL', '--user', user]
        for cap in caps:
            args += ['--cap-add', cap]
        args += ['-v', f'{PROJECT}_{role}:/v' + (':ro' if read_only else ''), '--entrypoint', 'sh', image, '-c', script]
        return name, self.command(*args)

    def remove(self, name):
        subprocess.run(self.command('rm', '-f', name), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)

    def helper(self, role, script, image, user='0:0', caps=('DAC_READ_SEARCH',), read_only=True, **kwargs):
        # shortcut: no wall-clock limit because archive time scales with volume size; the lock's 6h expiry is the bound.
        name, command = self.helper_args(role, script, image, user, caps, read_only, 'stdin' in kwargs)
        try:
            return subprocess.run(command, stderr=subprocess.DEVNULL, **kwargs)
        finally:
            self.remove(name)

    def manifest(self, role, image):
        name, command = self.helper_args(role, ARCHIVE, image, '0:0', ('DAC_READ_SEARCH',), True)
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            manifest = manifest_of(process.stdout)
            process.stdout.read()
        finally:
            process.stdout.close()
            code = process.wait()
            self.remove(name)
        need(code == 0, 'volume read failed')
        return manifest


class Transition:
    def __init__(self, args):
        self.args = args
        self.docker = Docker()
        if args.engine:
            need(self.docker.text('info', '--format', '{{.ID}}') == args.engine, 'Docker engine changed')
        self.parent = Path(args.snapshot_dir)
        self.lock = args.lock
        self.owned_lock = False

    def image(self):
        # The stack's own PostgreSQL image is already the wrapper's tool image; nothing new is pulled.
        cid = self.docker.service('postgres')
        need(cid, 'postgres container not found for the helper image')
        return self.docker.inspect('container', cid)['Image']

    def check_parent(self):
        status = self.parent.lstat()
        need(self.parent.is_absolute() and self.parent.resolve() == self.parent and stat.S_ISDIR(status.st_mode)
             and stat.S_IMODE(status.st_mode) == 0o700 and status.st_uid in (0, os.getuid()),
             'snapshot directory must be an absolute, real 0700 directory owned by root or the runner')

    def check_secrets(self):
        path = Path(self.args.secrets_dir)
        need(path.is_absolute(), 'secrets directory must be absolute')
        status = path.lstat()
        need(path.resolve() == path and stat.S_ISDIR(status.st_mode) and stat.S_IMODE(status.st_mode) == 0o700
             and status.st_uid in (0, os.getuid()) and os.path.lexists(path / '.deployment'),
             'secrets directory must be a real 0700 directory owned by root or the runner and hold .deployment')

    def check_lock(self):
        lock = self.docker.inspect('container', LOCK_NAME)
        need(lock['Id'] == self.lock and lock['State']['Running'] is True, 'deploy lock ownership lost')

    def survey(self, image):
        report = {}
        for role in ROLES:
            name = f'{PROJECT}_{role}'
            volume = self.docker.inspect('volume', name)
            need(volume['Name'] == name and volume['Labels']['com.docker.compose.project'] == PROJECT
                 and volume['Labels']['com.docker.compose.volume'] == role, 'volume identity mismatch')
            result = self.docker.helper(role, SURVEY, image, stdout=subprocess.PIPE)
            need(result.returncode == 0, 'volume survey failed')
            kb, total, root, converted = map(int, result.stdout.decode().split())
            state = 'empty' if total == 1 else 'root' if root == total else 'converted' if converted == total else 'mixed'
            report[role] = {'kilobytes': kb, 'entries': total, 'state': state}
        return report

    def plan(self, image):
        self.check_parent()
        volumes = self.survey(image)
        margin = int(os.environ.get('SNAPSHOT_MIN_FREE_BYTES', 1 << 30))
        required = sum(v['kilobytes'] for v in volumes.values()) * 1024 * 11 // 10 + margin
        status = os.statvfs(self.parent)
        free = status.f_bavail * status.f_frsize
        return {'mode': 'dry-run', 'volumes': volumes, 'required_bytes': required, 'free_bytes': free,
                'ready': free >= required and all(v['state'] in ('root', 'empty') for v in volumes.values())}

    def stop_writers(self):
        for service in WRITERS:
            cid = self.docker.service(service)
            if cid and self.docker.inspect('container', cid)['State']['Running']:
                self.check_lock()
                self.docker.text('stop', '-t', '60', cid)
                need(self.docker.inspect('container', cid)['State']['Running'] is False, 'writer did not stop')
        for role in ROLES:
            need(not self.docker.text('ps', '-q', '--filter', f'volume={PROJECT}_{role}'),
                 'another running container still mounts a transition volume')

    def snapshot(self, run_dir, role, image):
        path = run_dir / (role + '.tar')
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'wb') as output:
            need(self.docker.helper(role, ARCHIVE, image, stdout=output).returncode == 0, 'snapshot archive failed')
            output.flush()
            os.fsync(output.fileno())
        with open(path, 'rb') as source:
            manifest = manifest_of(source)
        need(self.docker.manifest(role, image) == manifest, 'snapshot differs from the volume')
        record_path = run_dir / (role + '.manifest.json')
        fd = os.open(record_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'w') as output:
            json.dump({'tar_sha256': file_sha256(path), 'entries': manifest}, output, sort_keys=True)
            output.flush()
            os.fsync(output.fileno())
        path.chmod(0o400)
        record_path.chmod(0o400)
        return manifest

    def transition(self):
        image = self.image()
        self.check_lock()
        need(self.plan(image)['ready'], 'volumes or free space are not ready for transition')
        need(not self.docker.exists(BACKUP_LOCK), 'backup or GC lock is present')
        run_dir = self.parent / self.lock
        run_dir.mkdir(mode=0o700)
        self.stop_writers()
        # Writers are stopped now, so this is the state the snapshot captures.
        need(self.plan(image)['ready'], 'volumes or free space changed while stopping writers')
        before = {role: self.snapshot(run_dir, role, image) for role in ROLES}
        # Without this marker restore knows the volumes are untouched and an incomplete snapshot is harmless.
        durable_marker(run_dir / CONVERTING)
        for role in ROLES:
            self.check_lock()
            result = self.docker.helper(role, CONVERT, image, caps=('CHOWN', 'DAC_READ_SEARCH'), read_only=False,
                                        stdout=subprocess.DEVNULL)
            need(result.returncode == 0, 'ownership conversion failed')
            after = self.docker.manifest(role, image)
            need(set(after) == set(before[role]), 'conversion changed the entry set')
            for name, entry in after.items():
                need(entry == dict(before[role][name], uid=TARGET, gid=TARGET),
                     'conversion changed content or mode, or left an old owner')
            probe = self.docker.helper(role, WRITE_PROBE, image, user=f'{TARGET}:{TARGET}', caps=(), read_only=False,
                                       stdout=subprocess.DEVNULL)
            need(probe.returncode == 0, 'target UID cannot write the volume')
        return {'mode': 'execute', 'operation': 'transition', 'snapshot': str(run_dir),
                'entries': {role: len(before[role]) for role in ROLES}}

    def restore(self):
        run_dir = self.parent / (self.args.run_id or self.lock)
        # After checkpoint the snapshot predates accepted writes and must never come back.
        need(not (run_dir / COMMITTED).exists(), 'transition is committed; restoring its snapshot is refused')
        if not (run_dir / CONVERTING).exists():
            return {'mode': 'execute', 'operation': 'restore', 'skipped': 'volumes were not converted'}
        status = run_dir.lstat()
        need(stat.S_ISDIR(status.st_mode) and stat.S_IMODE(status.st_mode) == 0o700, 'snapshot run directory is unsafe')
        image = self.image()
        self.check_lock()
        need(not self.docker.exists(BACKUP_LOCK), 'backup or GC lock is present')
        records = {}
        for role in ROLES:
            record = json.loads((run_dir / (role + '.manifest.json')).read_text())
            need(file_sha256(run_dir / (role + '.tar')) == record['tar_sha256'], 'snapshot archive hash mismatch')
            records[role] = record['entries']
        # Restoring over uploaded objects would orphan their PostgreSQL rows; only forward repair is safe.
        def refuse(message):
            marker = Path(self.args.secrets_dir) / UNRESTORED
            fd = os.open(marker, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
            with os.fdopen(fd, 'w') as output:
                output.write(run_dir.name + '\n')
                output.flush()
                os.fsync(output.fileno())
            sync_directory(marker.parent)
            raise WritesAfterSnapshot(message)
        def compare():
            return business(self.docker.manifest('miniodata', image)), business(records['miniodata'])
        stopped = 'stack stopped, restart it with the documented forward repair'
        if (run_dir / RESTORING).exists():
            # An interrupted extraction leaves a subset of the snapshot and at most one file cut short, because tar
            # writes members in sequence. Anything else arrived after the marker, so resuming would delete it.
            self.stop_writers()
            current, recorded = compare()
            extra = sorted(name for name in current if name not in recorded)
            missing = [name for name in recorded if name not in current]
            truncated, conflicting = [], list(extra)
            for name in sorted(name for name in current if name in recorded and current[name] != recorded[name]):
                now, then = current[name], recorded[name]
                prefix = (now['type'] == then['type'] and 'sha256' in then and now['size'] <= then['size']
                          and snapshot_prefix_sha256(run_dir / 'miniodata.tar', name, now['size']) == now['sha256'])
                (truncated if prefix else conflicting).append(name)
            if conflicting or len(truncated) > 1:
                refuse('interrupted restore not resumed, an earlier attempt may have deleted objects and the stack is stopped; '
                       f'missing={len(missing)} conflicting={len(conflicting)}; forward repair is forbidden while files are missing; '
                       'truncated: ' + (' '.join(truncated) or 'none') + '; conflicting: ' + ' '.join(conflicting[:20]))
        else:
            # Compare live first so a refusal keeps the stack serving, then again once writers are really stopped.
            for stack in ('stack still serving', stopped):
                current, recorded = compare()
                changed = sorted(name for name in current.keys() | recorded.keys() if current.get(name) != recorded.get(name))
                if changed:
                    refuse('business writes arrived after the snapshot; automatic restore refused, restore deleted nothing: '
                           f'{stack}; {len(changed)} object files differ, first: ' + ' '.join(changed[:5]))
                if stack != stopped:
                    self.stop_writers()
        for role in ROLES:
            self.check_lock()
            # Last step before the first deletion: a stale marker must not outlive a comparison that never ran.
            durable_marker(run_dir / RESTORING)
            root = records[role]['.']
            script = EXTRACT.format(uid=root['uid'], gid=root['gid'], mode=root['mode'])
            with open(run_dir / (role + '.tar'), 'rb') as source:
                result = self.docker.helper(role, script, image, caps=('CHOWN', 'DAC_OVERRIDE', 'FOWNER'),
                                            read_only=False, stdin=source, stdout=subprocess.DEVNULL)
            need(result.returncode == 0, 'snapshot extraction failed')
            need(self.docker.manifest(role, image) == records[role], 'restored volume differs from the snapshot')
        (run_dir / RESTORING).unlink()
        return {'mode': 'execute', 'operation': 'restore', 'snapshot': str(run_dir)}

    def merge(self):
        """Repair an interrupted restore that was refused: bring back absent and cut-short files, keep later writes."""
        run_dir = self.parent / (self.args.run_id or self.lock)
        need(not (run_dir / COMMITTED).exists() and (run_dir / RESTORING).exists(), 'merge needs a pending interrupted restore')
        image = self.image()
        self.check_lock()
        need(not self.docker.exists(BACKUP_LOCK), 'backup or GC lock is present')
        self.stop_writers()
        counts = {}
        for role in ROLES:
            self.check_lock()
            tar_path = run_dir / (role + '.tar')
            record = json.loads((run_dir / (role + '.manifest.json')).read_text())
            need(file_sha256(tar_path) == record['tar_sha256'], 'snapshot archive hash mismatch')
            current = self.docker.manifest(role, image)
            wanted = set()
            for name, then in record['entries'].items():
                now = current.get(name)
                if now is None or (now['type'] == then['type'] and 'sha256' in then and now['size'] < then['size']
                                   and snapshot_prefix_sha256(tar_path, name, now['size']) == now['sha256']):
                    wanted.add(name)
            name, command = self.docker.helper_args(role, 'umask 0 && tar -xf - --numeric-owner -C /v', image, '0:0',
                                                    ('CHOWN', 'DAC_OVERRIDE', 'FOWNER'), False, True)
            process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            try:
                with open(tar_path, 'rb') as handle, tarfile.open(fileobj=handle, mode='r|') as source, \
                        tarfile.open(fileobj=process.stdin, mode='w|', format=tarfile.GNU_FORMAT) as target:
                    for member in source:
                        if member_name(member.name) in wanted:
                            target.addfile(member, source.extractfile(member) if member.isreg() else None)
            finally:
                process.stdin.close()
                code = process.wait()
                self.docker.remove(name)
            need(code == 0, 'merge extraction failed')
            result = self.docker.helper(role, CONVERT, image, caps=('CHOWN', 'DAC_READ_SEARCH'), read_only=False,
                                        stdout=subprocess.DEVNULL)
            need(result.returncode == 0, 'ownership conversion failed')
            after = self.docker.manifest(role, image)
            need(all(name in after for name in record['entries']) and all(e['uid'] == TARGET == e['gid'] for e in after.values()),
                 'merged volume is incomplete')
            need(all(after[name] == dict(record['entries'][name], uid=TARGET, gid=TARGET) for name in wanted),
                 'a merged entry differs from the snapshot')
            counts[role] = len(wanted)
        self.check_lock()
        (run_dir / RESTORING).unlink()
        return {'mode': 'execute', 'operation': 'merge', 'snapshot': str(run_dir), 'restored_entries': counts}

    def commit(self):
        run_dir = self.parent / (self.args.run_id or self.lock)
        self.check_lock()
        need((run_dir / CONVERTING).exists(), 'no converted transition to commit')
        need(not (run_dir / RESTORING).exists(), 'an interrupted restore is pending (restoring marker); finish or repair it first')
        durable_marker(run_dir / COMMITTED)
        return {'mode': 'execute', 'operation': 'commit', 'snapshot': str(run_dir)}

    def acquire(self):
        self.lock = self.docker.text('run', '-d', '--rm', '--pull', 'never', '--name', LOCK_NAME, '--network', 'none',
                                     '--entrypoint', 'sleep', self.image(), '21600')
        self.owned_lock = True

    def release(self):
        if self.owned_lock:
            self.docker.text('rm', '-f', self.lock)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('operation', choices=('plan', 'transition', 'restore', 'merge', 'commit'))
    parser.add_argument('--snapshot-dir', required=True)
    parser.add_argument('--execute', action='store_true')
    parser.add_argument('--lock', help='held deploy lock ID; omitted means acquire it for this run')
    parser.add_argument('--engine')
    parser.add_argument('--secrets-dir', help='directory for the converted-unrestored marker; required by restore --execute')
    parser.add_argument('--run-id', help='snapshot run to restore; defaults to --lock')
    args = parser.parse_args()
    for value in (args.lock, args.run_id):
        need(value is None or re.fullmatch('[0-9a-f]{64}', value), 'lock and run IDs are full container IDs')
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    # deploy-prod.sh ignores HUP during rollback; taking it back would stop a restore halfway.
    if signal.getsignal(signal.SIGHUP) != signal.SIG_IGN:
        signal.signal(signal.SIGHUP, lambda *_: sys.exit(143))
    work = Transition(args)
    if args.operation == 'plan' or not args.execute:
        report = work.plan(work.image())
        print(json.dumps(report, sort_keys=True))
        return 1 if args.operation == 'plan' and not report['ready'] else 0
    need(args.operation != 'restore' or args.secrets_dir, 'restore --execute needs --secrets-dir')
    if args.operation == 'restore':
        work.check_secrets()
    need(args.operation == 'transition' or args.lock or args.run_id, 'restore, merge and commit need --run-id when they acquire the lock')
    if not args.lock:
        work.acquire()
    try:
        print(json.dumps(getattr(work, args.operation)(), sort_keys=True))
    finally:
        work.release()
    return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except WritesAfterSnapshot as error:
        print(error, file=sys.stderr)
        raise SystemExit(3)
    except (ValueError, OSError, KeyError, subprocess.SubprocessError, tarfile.TarError) as error:
        print('nonroot transition failed: ' + str(error), file=sys.stderr)
        raise SystemExit(1)
