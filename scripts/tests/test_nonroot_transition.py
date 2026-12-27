"""Non-root volume transition contract; Docker is a fixture double, native proof is on sachiel."""

import io
import json
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'scripts/deploy-nonroot-transition.py'
H1 = 'ghcr.io/object-so/swiftregistry-io-minio@sha256:105460c93ed1ad6e6f474342bf62cffd14e1f39dbb0aa0289a7db251b812c1f6'
LOCK = 'f' * 64
PROJECT = 'swiftregistry-prod'
ROLES = ('miniodata', 'caddydata', 'caddyconfig')
SERVICES = ('caddy', 'web', 'api', 'worker', 'minio', 'postgres')

FAKE = r'''#!PY
import io, json, os, pathlib, signal, sys, tarfile
state_path = pathlib.Path(os.environ['FAKE_STATE'])
state = json.loads(state_path.read_text())
args = sys.argv[1:]
if args[:1] == ['--host']: args = args[2:]
state['calls'].append(args)
def done(out='', code=0):
    state_path.write_text(json.dumps(state))
    if out: sys.stdout.write(out + '\n')
    sys.exit(code)
def scoped(name): return name.removeprefix('swiftregistry-prod_')
if args[:2] == ['context', 'inspect']: done('unix:///fixture/docker.sock')
if args[:1] == ['info']: done('fixture-engine')
if args[:1] == ['ps']:
    if any(a.startswith('volume=') or a.startswith('label=') is False and a.startswith('volume') for a in args):
        volume = [a.split('=', 1)[1] for a in args if a.startswith('volume=')][0]
        extra = state.get('foreign_mounter')
        running = [s for s, role in (('minio', 'miniodata'), ('caddy', 'caddydata'), ('caddy', 'caddyconfig'))
                   if scoped(volume) == role and state['running'].get(s)]
        done('\n'.join(running + ([extra] if extra else [])))
    selected = [a.rsplit('=', 1)[1] for a in args if 'com.docker.compose.service=' in a]
    done(selected[0] + '-cid' if selected else '')
if args[:2] == ['container', 'inspect']:
    target = args[-1]
    if target == 'swiftregistry-prod-deploy-lock':
        if not state.get('lock_id'): done('[]', 1)
        done(json.dumps([{'Id': state['lock_id'], 'State': {'Running': True}}]))
    if target == 'swiftregistry-prod-backup-lock':
        done('[]', 0 if state.get('backup_lock') else 1)
    service = target.removesuffix('-cid')
    done(json.dumps([{'Id': target, 'Image': 'sha256:' + 'a' * 64, 'State': {'Running': state['running'].get(service, False)}}]))
if args[:2] == ['volume', 'inspect']:
    role = scoped(args[-1])
    done(json.dumps([{'Name': args[-1], 'Labels': {'com.docker.compose.project': 'swiftregistry-prod', 'com.docker.compose.volume': role}}]))
if args[:1] == ['stop']:
    if state.get('hup_on_stop'): os.kill(os.getppid(), signal.SIGHUP)
    state['running'][args[-1].removesuffix('-cid')] = False
    if state.get('write_during_stop') and args[-1] == 'minio-cid':
        state['volumes']['miniodata']['./bucket/late.meta'] = {'type': 'file', 'uid': 10001, 'gid': 10001, 'mode': 0o644, 'data': 'l'}
    done()
if args[:1] == ['rm']:
    if args[-1] == state.get('lock_id'): state['lock_id'] = None
    done()
if args[0] != 'run': done(code=91)
if '--entrypoint' in args and 'sleep' in args:
    state['lock_id'] = 'e' * 64
    done('e' * 64)
script = args[-1]
mount = [args[i + 1] for i, a in enumerate(args) if a == '-v'][0]
role = scoped(mount.split(':')[0])
volume = state['volumes'][role]
state.setdefault('helpers', []).append([role, script.split()[0], mount.endswith(':ro'), args[args.index('--user') + 1]])
def entries():
    return sorted(volume)
if script.startswith('kb='):
    total = len(volume)
    root = sum(1 for e in volume.values() if e['uid'] == 0 and e['gid'] == 0)
    conv = sum(1 for e in volume.values() if e['uid'] == 10001 and e['gid'] == 10001)
    done(f"{state.get('kb', 4)} {total} {root} {conv}")
if script.startswith('tar -cf'):
    if state.get('tar_fail') == role: done(code=1)
    stream = io.BytesIO()
    with tarfile.open(fileobj=stream, mode='w') as tar:
        for name in entries():
            e = volume[name]
            info = tarfile.TarInfo(name)
            info.uid, info.gid, info.mode = e['uid'], e['gid'], e['mode']
            if e['type'] == 'dir':
                info.type = tarfile.DIRTYPE; tar.addfile(info)
            elif e['type'] == 'link':
                info.type = tarfile.SYMTYPE; info.linkname = e['data']; tar.addfile(info)
            else:
                data = e['data'].encode(); info.size = len(data); tar.addfile(info, io.BytesIO(data))
    state_path.write_text(json.dumps(state))
    sys.stdout.buffer.write(stream.getvalue()); sys.exit(0)
if script.startswith('find /v -mindepth 1 -exec chown'):
    if state.get('chown_fail') == role: done(code=1)
    for name, e in volume.items():
        e['uid'], e['gid'] = 10001, 10001
        if state.get('chown_skips') == name: e['uid'] = 0
    done()
if script.startswith('touch'):
    done(code=1 if state.get('write_probe_fail') == role else 0)
if script.startswith('umask 0 && tar -xf -'):
    if state.get('merge_lose_lock') == role: state['lock_id'] = 'd' * 64
    with tarfile.open(fileobj=io.BytesIO(sys.stdin.buffer.read()), mode='r:') as tar:
        for info in tar:
            kind = 'dir' if info.isdir() else 'link' if info.issym() else 'file'
            data = info.linkname if info.issym() else tar.extractfile(info).read().decode() if info.isreg() else ''
            volume[info.name] = {'type': kind, 'uid': info.uid, 'gid': info.gid, 'mode': info.mode, 'data': data}
            if state.get('merge_corrupt') == info.name: volume[info.name]['mode'] = 0o600 if info.mode != 0o600 else 0o644
    done()
if script.startswith('find /v -mindepth 1 -delete'):
    if state.get('restore_fail') == role or '-i' not in args: done(code=1)
    if state.get('restore_abort') == role:
        root_entry = volume['.']; volume.clear(); volume['.'] = root_entry; state['restore_abort'] = None; done(code=1)
    volume.clear()
    with tarfile.open(fileobj=io.BytesIO(sys.stdin.buffer.read()), mode='r:') as tar:
        for info in tar:
            kind = 'dir' if info.isdir() else 'link' if info.issym() else 'file'
            data = info.linkname if info.issym() else tar.extractfile(info).read().decode() if info.isreg() else ''
            volume[info.name] = {'type': kind, 'uid': info.uid, 'gid': info.gid, 'mode': info.mode, 'data': data}
    done()
done(code=92)
'''


def seed():
    def d(mode=0o755): return {'type': 'dir', 'uid': 0, 'gid': 0, 'mode': mode, 'data': ''}
    def f(data, mode=0o644): return {'type': 'file', 'uid': 0, 'gid': 0, 'mode': mode, 'data': data}
    return {
        'miniodata': {'.': d(0o700), './.minio.sys': d(), './.minio.sys/iam': f('iam'), './bucket': d(), './bucket/xl.meta': f('object')},
        'caddydata': {'.': d(), './caddy': d(0o700), './caddy/site.key': f('fixture-key-material', 0o600),
                      './caddy/link': {'type': 'link', 'uid': 0, 'gid': 0, 'mode': 0o777, 'data': 'site.key'}},
        'caddyconfig': {'.': d(), './autosave.json': f('{}', 0o600)},
    }


class Fixture:
    def __init__(self, directory, **overrides):
        self.root = Path(directory).resolve()
        self.parent = self.root / 'snapshots'
        self.parent.mkdir(mode=0o700)
        self.secrets = self.root / 'secrets'
        self.secrets.mkdir(mode=0o700)
        (self.secrets / '.deployment').write_text('fixture\n')
        self.state_path = self.root / 'state.json'
        self.docker = self.root / 'docker'
        self.docker.write_text(FAKE.replace('#!PY', '#!' + sys.executable))
        self.docker.chmod(0o755)
        state = {'calls': [], 'lock_id': LOCK, 'volumes': seed(), 'running': {s: True for s in SERVICES}}
        state.update(overrides)
        self.state_path.write_text(json.dumps(state))

    @property
    def state(self):
        return json.loads(self.state_path.read_text())

    def edit(self, **changes):
        state = self.state
        state.update(changes)
        self.state_path.write_text(json.dumps(state))

    def run(self, *args, lock=LOCK, secrets=None, hup=signal.SIG_DFL):
        command = [sys.executable, '-I', str(SCRIPT), *args, '--snapshot-dir', str(self.parent), '--engine', 'fixture-engine',
                   '--secrets-dir', str(secrets or self.secrets)]
        if lock: command += ['--lock', lock]
        return subprocess.run(command, text=True, capture_output=True, preexec_fn=lambda: signal.signal(signal.SIGHUP, hup),
                              env={'PATH': os.environ['PATH'], 'DOCKER_BIN': str(self.docker), 'FAKE_STATE': str(self.state_path),
                                   'DOCKER_HOST': 'unix:///fixture/docker.sock', 'SNAPSHOT_MIN_FREE_BYTES': '0'})

    def mutations(self):
        return [c for c in self.state['calls'] if c[0] == 'stop' or (c[0] == 'rm' and 'nonroot' not in c[-1])
                or (c[0] == 'run' and not c[-1].startswith('kb='))]


class TransitionTests(unittest.TestCase):
    def fixture(self, **overrides):
        directory = tempfile.TemporaryDirectory(prefix='nonroot-')
        self.addCleanup(directory.cleanup)
        return Fixture(directory.name, **overrides)

    def test_default_is_read_only_dry_run(self):
        fx = self.fixture()
        for command in (('plan',), ('transition',), ('restore',)):
            result = fx.run(*command)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)['mode'], 'dry-run')
        self.assertEqual(fx.mutations(), [])
        self.assertEqual(fx.state['volumes'], seed())
        self.assertEqual(list(fx.parent.iterdir()), [])
        self.assertTrue(all(h[2] for h in fx.state['helpers']), 'survey must mount read-only')

    def test_snapshot_is_private_then_owner_changes_with_bytes_and_modes_preserved(self):
        fx = self.fixture()
        result = fx.run('transition', '--execute')
        self.assertEqual(result.returncode, 0, result.stderr)
        run_dir = fx.parent / LOCK
        self.assertEqual(run_dir.stat().st_mode & 0o777, 0o700)
        for role in ROLES:
            self.assertEqual((run_dir / (role + '.tar')).stat().st_mode & 0o777, 0o400)
            self.assertEqual((run_dir / (role + '.manifest.json')).stat().st_mode & 0o777, 0o400)
        after, before = fx.state['volumes'], seed()
        for role in ROLES:
            self.assertEqual(set(after[role]), set(before[role]))
            for name, entry in after[role].items():
                self.assertEqual((entry['uid'], entry['gid']), (10001, 10001))
                self.assertEqual((entry['mode'], entry['data']), (before[role][name]['mode'], before[role][name]['data']))
        with tarfile.open(run_dir / 'caddydata.tar') as tar:
            self.assertEqual(tar.getmember('./caddy/site.key').uid, 0)
        self.assertNotIn('fixture-key-material', result.stdout + result.stderr)

    def test_writers_stop_before_snapshot_and_stay_stopped(self):
        fx = self.fixture()
        self.assertEqual(fx.run('transition', '--execute').returncode, 0)
        calls = fx.state['calls']
        stops = [c[-1] for c in calls if c[0] == 'stop']
        self.assertEqual(stops, [s + '-cid' for s in ('caddy', 'web', 'api', 'worker', 'minio')])
        first_tar = next(i for i, c in enumerate(calls) if c[0] == 'run' and c[-1].startswith('tar -cf'))
        last_stop = max(i for i, c in enumerate(calls) if c[0] == 'stop')
        self.assertLess(last_stop, first_tar)
        self.assertTrue(fx.state['running']['postgres'])
        self.assertFalse(fx.state['running']['minio'])

    def test_refusals_change_nothing(self):
        cases = {'foreign mounter': {'foreign_mounter': 'x'}, 'backup or gc lock': {'backup_lock': True}, 'lost lock': {'lock_id': 'd' * 64}}
        for name, overrides in cases.items():
            with self.subTest(name):
                fx = self.fixture(**overrides)
                self.assertNotEqual(fx.run('transition', '--execute').returncode, 0)
                self.assertEqual(fx.state['volumes'], seed())
                self.assertFalse(any(c[0] == 'run' and c[-1].startswith('find /v -mindepth 1 -exec') for c in fx.state['calls']))

    def test_refuses_mixed_and_converted_volumes(self):
        for uid in (10001, 1000):
            volumes = seed(); volumes['caddydata']['./caddy/site.key']['uid'] = uid
            fx = self.fixture(volumes=volumes)
            self.assertNotEqual(fx.run('transition', '--execute').returncode, 0)
            self.assertEqual(fx.state['volumes'], volumes)
        converted = seed()
        for volume in converted.values():
            for entry in volume.values(): entry['uid'] = entry['gid'] = 10001
        self.assertNotEqual(self.fixture(volumes=converted).run('transition', '--execute').returncode, 0)

    def test_empty_volume_is_prepared(self):
        volumes = seed(); volumes['caddydata'] = {'.': {'type': 'dir', 'uid': 0, 'gid': 0, 'mode': 0o755, 'data': ''}}
        fx = self.fixture(volumes=volumes)
        self.assertEqual(fx.run('transition', '--execute').returncode, 0)
        self.assertEqual(fx.state['volumes']['caddydata']['.']['uid'], 10001)

    def test_refuses_unsafe_snapshot_parent_and_low_space(self):
        fx = self.fixture()
        fx.parent.chmod(0o755)
        self.assertNotEqual(fx.run('transition', '--execute').returncode, 0)
        fx.parent.chmod(0o700)
        fx.edit(kb=2 ** 50)
        result = fx.run('plan')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(json.loads(result.stdout)['ready'])
        self.assertNotEqual(fx.run('transition', '--execute').returncode, 0)
        self.assertEqual(fx.state['volumes'], seed())

    def test_verification_failures_exit_nonzero_and_restore_returns_exact_metadata(self):
        for overrides in ({'chown_skips': './caddy/site.key'}, {'chown_fail': 'caddydata'}, {'write_probe_fail': 'miniodata'}):
            with self.subTest(overrides):
                fx = self.fixture(**overrides)
                self.assertNotEqual(fx.run('transition', '--execute').returncode, 0)
                restored = fx.run('restore', '--execute')
                self.assertEqual(restored.returncode, 0, restored.stderr)
                self.assertEqual(fx.state['volumes'], seed())

    def test_failure_before_conversion_needs_no_restore(self):
        for overrides in ({'tar_fail': 'caddydata'}, {'kb': 2 ** 50}):
            with self.subTest(overrides):
                fx = self.fixture(**overrides)
                self.assertNotEqual(fx.run('transition', '--execute').returncode, 0)
                result = fx.run('restore', '--execute')
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout)['skipped'], 'volumes were not converted')
                self.assertFalse(any(c[0] == 'run' and c[-1].startswith('find /v -mindepth 1 -delete') for c in fx.state['calls']))
                self.assertEqual(fx.state['volumes'], seed())

    def test_restore_stops_new_stack_first_and_snapshot_stays_after_restore(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        state = fx.state
        state['running'].update(minio=True, caddy=True, api=True)
        fx.state_path.write_text(json.dumps(state))
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(fx.state['running']['minio'])
        self.assertEqual(fx.state['volumes'], seed())
        self.assertTrue((fx.parent / LOCK / 'miniodata.tar').exists())

    def test_restore_keeps_an_inherited_hangup_ignore(self):
        for hup, code in ((signal.SIG_IGN, 0), (signal.SIG_DFL, 143)):
            with self.subTest(hup=hup):
                fx = self.fixture()
                fx.run('transition', '--execute')
                state = fx.state
                state['running'].update(minio=True, caddy=True)
                fx.edit(running=state['running'], hup_on_stop=True)
                result = fx.run('restore', '--execute', hup=hup)
                self.assertEqual(result.returncode, code, result.stderr)
                if code == 0: self.assertEqual(fx.state['volumes'], seed())

    def test_restore_refuses_when_business_writes_arrived_after_snapshot(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        state = fx.state
        state['volumes']['miniodata']['./bucket/new.meta'] = {'type': 'file', 'uid': 10001, 'gid': 10001, 'mode': 0o644, 'data': 'n'}
        state['running'].update(minio=True, caddy=True, api=True)
        fx.state_path.write_text(json.dumps(state))
        expected = fx.state['volumes']
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 3)
        self.assertIn('./bucket/new.meta', result.stderr)
        self.assertTrue(fx.state['running']['minio'], 'a refused restore must not stop the serving stack')
        self.assertEqual(fx.state['volumes'], expected)
        self.assertFalse(any(c[0] == 'run' and c[-1].startswith('find /v -mindepth 1 -delete') for c in fx.state['calls']))

    def test_restore_allows_internal_and_tls_state_changes(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        state = fx.state
        state['volumes']['miniodata']['./.minio.sys/iam']['data'] = 'rotated'
        state['volumes']['caddydata']['./caddy/renewed'] = {'type': 'file', 'uid': 10001, 'gid': 10001, 'mode': 0o600, 'data': 'c'}
        fx.state_path.write_text(json.dumps(state))
        self.assertEqual(fx.run('restore', '--execute').returncode, 0)
        self.assertEqual(fx.state['volumes'], seed())

    def test_interrupted_restore_resumes_without_business_write_refusal(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        fx.edit(restore_abort='miniodata')
        self.assertEqual(fx.run('restore', '--execute').returncode, 1)
        self.assertEqual(list(fx.state['volumes']['miniodata']), ['.'])
        self.assertTrue((fx.parent / LOCK / 'restoring').exists())
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(fx.state['volumes'], seed())
        self.assertFalse((fx.parent / LOCK / 'restoring').exists())

    def interrupted(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        fx.edit(restore_abort='miniodata')
        fx.run('restore', '--execute')
        return fx

    def put(self, fx, name, data):
        state = fx.state
        state['volumes']['miniodata'][name] = {'type': 'file', 'uid': 0, 'gid': 0, 'mode': 0o644, 'data': data}
        fx.state_path.write_text(json.dumps(state))

    def test_stale_restoring_marker_with_new_object_refuses(self):
        fx = self.interrupted()
        self.put(fx, './bucket/new.meta', 'after marker')
        expected = fx.state['volumes']
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 3, result.stderr)
        self.assertEqual(fx.state['volumes'], expected)
        self.assertTrue((fx.secrets / '.nonroot-converted-unrestored').exists())

    def test_resume_refusal_reports_missing_and_does_not_claim_nothing_deleted(self):
        fx = self.interrupted()
        self.put(fx, './bucket/new.meta', 'after marker')
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 3)
        self.assertNotIn('deleted nothing', result.stderr)
        self.assertIn('missing=1', result.stderr)  # ./bucket/xl.meta; .minio.sys is not compared
        self.assertIn('forward repair is forbidden', result.stderr)

    def test_resume_refusal_names_truncated_file(self):
        fx = self.interrupted()
        self.put(fx, './bucket/xl.meta', 'obj')
        self.put(fx, './bucket/new.meta', 'after marker')
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 3)
        self.assertIn('truncated: ./bucket/xl.meta', result.stderr)

    def test_merge_restores_missing_and_truncated_but_keeps_conflicts(self):
        fx = self.interrupted()
        self.put(fx, './bucket/new.meta', 'after marker')
        fx.edit(restore_abort=None)
        state = fx.state
        state['volumes']['caddydata']['./caddy/site.key']['data'] = 'fixture'  # prefix of the key
        state['volumes']['caddyconfig']['./autosave.json']['data'] = 'other'   # later state, kept
        fx.state_path.write_text(json.dumps(state))
        result = fx.run('merge', '--execute')
        self.assertEqual(result.returncode, 0, result.stderr)
        volumes = fx.state['volumes']
        self.assertEqual(volumes['miniodata']['./bucket/xl.meta']['data'], 'object')
        self.assertEqual(volumes['miniodata']['./bucket/new.meta']['data'], 'after marker')
        self.assertEqual(volumes['caddydata']['./caddy/site.key']['data'], 'fixture-key-material')
        self.assertEqual(volumes['caddyconfig']['./autosave.json']['data'], 'other')
        self.assertTrue(all(e['uid'] == 10001 for v in volumes.values() for e in v.values()))
        self.assertFalse((fx.parent / LOCK / 'restoring').exists())
        self.assertEqual(fx.run('commit', '--execute').returncode, 0)

    def test_merge_keeps_marker_when_restored_entry_differs(self):
        fx = self.interrupted()
        fx.edit(merge_corrupt='./bucket/xl.meta')
        self.assertNotEqual(fx.run('merge', '--execute').returncode, 0)
        self.assertTrue((fx.parent / LOCK / 'restoring').exists())

    def test_merge_checks_lock_for_each_volume_and_before_clearing_marker(self):
        for role, touched in (('miniodata', False), ('caddyconfig', True)):
            with self.subTest(role):
                fx = self.interrupted()
                fx.edit(merge_lose_lock=role)
                self.assertNotEqual(fx.run('merge', '--execute').returncode, 0)
                self.assertTrue((fx.parent / LOCK / 'restoring').exists())
                self.assertEqual(any(c[0] == 'run' and c[-1].startswith('umask 0 && tar') and 'swiftregistry-prod_caddydata:/v' in c for c in fx.state['calls']), touched)

    def test_merge_with_nothing_missing_only_aligns_owner_and_clears_marker(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        (fx.parent / LOCK / 'restoring').write_text('')
        self.put(fx, './bucket/new.meta', 'later')
        result = fx.run('merge', '--execute')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)['restored_entries'], {r: 0 for r in ROLES})
        self.assertEqual(fx.state['volumes']['miniodata']['./bucket/new.meta']['uid'], 10001)
        self.assertFalse((fx.parent / LOCK / 'restoring').exists())

    def test_merge_needs_a_pending_restore(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        self.assertEqual(fx.run('merge', '--execute').returncode, 1)

    def test_commit_refused_while_restoring(self):
        fx = self.interrupted()
        result = fx.run('commit', '--execute')
        self.assertEqual(result.returncode, 1)
        self.assertIn('restoring', result.stderr)
        self.assertFalse((fx.parent / LOCK / 'committed').exists())

    def test_restore_validates_secrets_dir_before_touching_anything(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        link = fx.root / 'link'; link.symlink_to(fx.secrets)
        loose = fx.root / 'loose'
        loose.mkdir()
        # A restrictive umask would turn mkdir(mode=0o755) into a valid 0700 fixture.
        loose.chmod(0o755)
        self.assertEqual(stat.S_IMODE(loose.stat().st_mode), 0o755)
        (loose / '.deployment').write_text('x')
        empty = fx.root / 'empty'; empty.mkdir(mode=0o700)
        converted = fx.state['volumes']; before = len(fx.state['calls'])
        for bad in (link, loose, empty, 'relative'):
            with self.subTest(bad):
                result = fx.run('restore', '--execute', secrets=bad)
                self.assertEqual(result.returncode, 1)
                self.assertIn('secrets directory', result.stderr)
        self.assertFalse([c for c in fx.state['calls'][before:] if c[0] in ('stop', 'run')])
        self.assertEqual(fx.state['volumes'], converted)

    def test_resume_accepts_truncated_prefix_but_refuses_overwrite(self):
        fx = self.interrupted()
        self.put(fx, './bucket/xl.meta', 'obj')   # strict prefix of 'object': interrupted extraction
        self.assertEqual(fx.run('restore', '--execute').returncode, 0)
        self.assertEqual(fx.state['volumes'], seed())
        fx = self.interrupted()
        self.put(fx, './bucket/xl.meta', 'overwritten-by-writer')
        self.assertEqual(fx.run('restore', '--execute').returncode, 3)

    def test_resume_refuses_more_than_one_differing_file(self):
        fx = self.interrupted()
        self.put(fx, './bucket/xl.meta', 'obj')
        state = fx.state
        state['volumes']['miniodata']['./other'] = {'type': 'file', 'uid': 0, 'gid': 0, 'mode': 0o644, 'data': ''}
        fx.state_path.write_text(json.dumps(state))
        self.assertEqual(fx.run('restore', '--execute').returncode, 3)

    def test_marker_is_written_only_right_before_deletion(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        state = fx.state
        state['volumes']['miniodata']['./bucket/new.meta'] = {'type': 'file', 'uid': 0, 'gid': 0, 'mode': 0o644, 'data': 'n'}
        fx.state_path.write_text(json.dumps(state))
        self.assertEqual(fx.run('restore', '--execute').returncode, 3)
        self.assertFalse((fx.parent / LOCK / 'restoring').exists())

    def test_manual_refusal_records_marker_and_restore_requires_secrets_dir(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        fx.edit(lock_id=None)
        self.put(fx, './bucket/new.meta', 'n')
        result = fx.run('restore', '--execute', '--run-id', LOCK, lock=None)
        self.assertEqual(result.returncode, 3)
        self.assertEqual((fx.secrets / '.nonroot-converted-unrestored').read_text().strip(), LOCK)
        command = [sys.executable, '-I', str(SCRIPT), 'restore', '--execute', '--snapshot-dir', str(fx.parent), '--run-id', LOCK]
        missing = subprocess.run(command, text=True, capture_output=True, env={'PATH': os.environ['PATH'], 'DOCKER_BIN': str(fx.docker),
                                 'FAKE_STATE': str(fx.state_path), 'DOCKER_HOST': 'unix:///fixture/docker.sock'})
        self.assertEqual(missing.returncode, 1)
        self.assertIn('secrets-dir', missing.stderr)

    def test_standalone_commit_marks_original_run(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        fx.edit(lock_id=None)
        self.assertEqual(fx.run('commit', '--execute', '--run-id', LOCK, lock=None).returncode, 0)
        self.assertTrue((fx.parent / LOCK / 'committed').exists())

    def test_refusal_says_whether_stack_is_serving_or_stopped(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        state = fx.state
        state['volumes']['miniodata']['./bucket/new.meta'] = {'type': 'file', 'uid': 10001, 'gid': 10001, 'mode': 0o644, 'data': 'n'}
        state['running'].update(minio=True)
        fx.state_path.write_text(json.dumps(state))
        first = fx.run('restore', '--execute')
        self.assertEqual(first.returncode, 3)
        self.assertIn('stack still serving', first.stderr)
        self.assertNotIn('stack stopped', first.stderr)
        # A write that lands while writers stop is seen only by the second comparison.
        fx.edit(write_during_stop=True)
        volumes = fx.state['volumes']; del volumes['miniodata']['./bucket/new.meta']
        fx.edit(volumes=volumes)
        second = fx.run('restore', '--execute')
        self.assertEqual(second.returncode, 3)
        self.assertIn('stack stopped', second.stderr)

    def test_committed_transition_refuses_restore(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        self.assertEqual(fx.run('commit', '--execute').returncode, 0)
        self.assertTrue((fx.parent / LOCK / 'committed').exists())
        converted = fx.state['volumes']
        result = fx.run('restore', '--execute')
        self.assertEqual(result.returncode, 1)
        self.assertIn('committed', result.stderr)
        self.assertEqual(fx.state['volumes'], converted)

    def test_restore_ignores_bucket_directories_created_by_init(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        state = fx.state
        state['volumes']['miniodata']['./swiftregistry-web'] = {'type': 'dir', 'uid': 10001, 'gid': 10001, 'mode': 0o755, 'data': ''}
        fx.state_path.write_text(json.dumps(state))
        self.assertEqual(fx.run('restore', '--execute').returncode, 0)
        self.assertEqual(fx.state['volumes'], seed())

    def test_restore_refuses_tampered_snapshot(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        tar = fx.parent / LOCK / 'caddydata.tar'
        tar.chmod(0o600); tar.write_bytes(tar.read_bytes() + b'\0'); tar.chmod(0o400)
        converted = fx.state['volumes']
        self.assertNotEqual(fx.run('restore', '--execute').returncode, 0)
        self.assertEqual(fx.state['volumes'], converted)

    def test_standalone_restore_acquires_and_releases_deploy_lock(self):
        fx = self.fixture()
        fx.run('transition', '--execute')
        fx.edit(lock_id=None)
        result = fx.run('restore', '--execute', '--run-id', LOCK, lock=None)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIsNone(fx.state['lock_id'])
        self.assertEqual(fx.state['volumes'], seed())


class ComposeContractTests(unittest.TestCase):
    model = yaml.safe_load((ROOT / 'docker-compose.prod.yml').read_text())

    def test_minio_pins_h1_and_refuses_unconverted_volume(self):
        service = self.model['services']['minio']
        self.assertEqual(service['image'], H1)
        script = service['entrypoint'][2]
        self.assertIn('find /data', script)
        self.assertLess(script.index('find /data'), script.index('exec minio'))

    def test_fresh_caddy_volume_is_prepared_only_when_it_holds_no_files(self):
        service = self.model['services']['caddy-volume-init']
        self.assertEqual(service['image'], self.model['services']['caddy']['image'])
        self.assertEqual(service['cap_drop'], ['ALL'])
        self.assertEqual(service['network_mode'], 'none')
        self.assertEqual(self.model['services']['caddy']['depends_on']['caddy-volume-init']['condition'], 'service_completed_successfully')
        script = service['entrypoint'][2]
        self.assertIn('find /data /config ! -type d', script)
        self.assertIn('find /data /config -exec chown', script)
        self.assertNotIn('for dir', script)

    def test_caddy_runs_non_root_with_port_binding_and_guard(self):
        service = self.model['services']['caddy']
        self.assertEqual(service['user'], '10001:10001')
        self.assertEqual(service['cap_drop'], ['ALL'])
        self.assertEqual(service['cap_add'], ['NET_BIND_SERVICE'])
        self.assertEqual(service['sysctls'], {'net.ipv4.ip_unprivileged_port_start': '80'})
        self.assertIn('no-new-privileges:true', service['security_opt'])
        script = service['entrypoint'][2]
        self.assertIn('find /data /config', script)
        self.assertIn('exec "$$@"', script)
        self.assertEqual(service['command'][:2], ['caddy', 'run'])


class DeployBundleTests(unittest.TestCase):
    def test_controller_installs_transition_helper(self):
        self.assertIn('deploy-nonroot-transition.py', (ROOT / 'scripts/install-deploy-controller.py').read_text())

    def test_operating_procedure_is_documented(self):
        text = (ROOT / 'docs/operations/pipeline-tiers.md').read_text()
        self.assertIn('NONROOT_TRANSITION_SNAPSHOT_DIR', text)
        self.assertTrue(re.search(r'업무 쓰기', text))
        for phrase in ('전진 복구 절차', '.nonroot-converted-unrestored', '.rollback-baseline-<lock ID>', 'commit --execute', '--secrets-dir', 'merge --execute', '혼합 상태', 'PostgreSQL', 'missing=0', '<controller>/scripts/deploy-nonroot-transition.py restore'):
            self.assertIn(phrase, text)


if __name__ == '__main__':
    unittest.main()
