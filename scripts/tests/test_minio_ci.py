"""Exercise MinIO cleanup failure reporting without Docker or network."""
from pathlib import Path
import subprocess
import tempfile
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]

class MinioCITests(unittest.TestCase):
    def test_runtime_identity_rejects_root_or_unverified_daemon(self):
        import os
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        marker = '# Require non-root image defaults and effective daemon credentials.'
        self.assertIn(marker, script)
        start = script.index(marker)
        checks = script[start:script.index('\n}', start) + 3] + '\nverify_minio_identity\n'
        stub = '''
set -euo pipefail
prefix=fixture
docker() {
  case "$1" in
    image) printf '%s\\n' "$MOCK_IMAGE_USER" ;;
    exec) printf '%s\\n' "$MOCK_PROC_UIDS" ;;
    *) return 64 ;;
  esac
}
'''
        for image_user, process_uids, passed in [
            ('10001:10001', '10001 10001 10001 10001', True),
            ('0:0', '0 0 0 0', False),
            ('10001:10001', '0 0 0 0', False),
            ('10001:10001', '10001 0 10001 10001', False),
            ('10001:10001', '10001 10001 0 10001', False),
            ('10001:10001', '', False),
        ]:
            with self.subTest(image_user=image_user, process_uids=process_uids):
                env = dict(os.environ, MOCK_IMAGE_USER=image_user, MOCK_PROC_UIDS=process_uids)
                result = subprocess.run(['bash', '-c', stub + checks], env=env, capture_output=True)
                self.assertEqual(result.returncode == 0, passed, result.stderr)

    def test_default_startup_is_bounded_and_does_not_override_the_image_command(self):
        import shlex
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        create = next(line for line in script.splitlines() if line.startswith('docker create ') and '--network none' in line)
        arguments = shlex.split(create)
        self.assertEqual(arguments[-1], '$prefix:candidate')
        self.assertNotIn('--certs-dir', arguments)
        self.assertNotIn('-v', arguments)
        self.assertIn('default_deadline=$((SECONDS + 30))', script)
        self.assertLess(script.index(create), script.index('openssl req'))
        self.assertEqual(script.count('\nverify_minio_identity\n'), 2)

    def test_certificate_ownership_capability_is_limited_to_its_helper(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        privileged = [line for line in script.splitlines() if '--cap-add' in line]
        self.assertEqual(len(privileged), 1)
        self.assertEqual(script.count('--cap-add'), 1)
        self.assertNotIn('--privileged', script)
        self.assertIn('--name "$prefix-helper-2"', privileged[0])
        self.assertIn('--cap-drop ALL --cap-add CHOWN --security-opt no-new-privileges', privileged[0])
        self.assertIn('chown 10001:10001 /certs/private.key /certs/public.crt', script)
        self.assertNotIn('chmod 644 /certs/private.key', script)

    def test_cleanup_surfaces_owned_resource_removal_failure(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        cleanup = script[script.index('cleanup() {'):script.index('trap cleanup EXIT')]
        with tempfile.TemporaryDirectory() as directory:
            for failed in [False, True]:
                with self.subTest(removal_failed=failed):
                    setup = 'made_consumer=true; made_minio=false; made_scanner=false; made_network=false; made_certs=false; made_scan=false; made_image=false; made_builder=false; prefix=fixture; context=' + directory + '/owned; mkdir "$context"; '
                    docker = 'docker() { return ' + ('1' if failed else '0') + '; }; '
                    result = subprocess.run(['bash', '-c', setup + docker + cleanup + '\ncleanup'], capture_output=True)
                    self.assertEqual(result.returncode != 0, failed, result.stderr)

    def test_scanner_command_has_a_finite_deadline(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        command = script[script.index('trivy image --input /tmp/image.tar'):script.index('docker cp "$prefix-scanner:/tmp/report.json"')]
        self.assertIn('--timeout 5m', command)
        self.assertIn('--db-repository mirror.gcr.io/aquasec/trivy-db:2', command)

    def test_logs_owned_scanner_database_evidence_before_the_scan_exit_gate(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        marker = 'echo "MinIO Trivy scanner and database evidence"'
        self.assertIn(marker, script)
        start = script.index(marker)
        gate = script.index('scan_status="$(docker exec')
        self.assertLess(start, gate)
        evidence = script[start:gate]
        self.assertIn('test -f /tmp/cache/db/metadata.json', evidence)
        self.assertIn('trivy --cache-dir /tmp/cache version --format json', evidence)

        for exit_status, expected in [(0, '"VulnerabilityDB"'), (1, 'MinIO Trivy database evidence unavailable')]:
            with self.subTest(exit_status=exit_status):
                fixture = f"""
set -euo pipefail
prefix=fixture
docker() {{
  [[ "$1" == exec && "$2" == fixture-scanner && "$3" == /bin/sh && "$4" == -c ]] || return 64
  if (( {exit_status} )); then return 1; fi
  printf '%s\\n' '{{"Version":"0.75.0","VulnerabilityDB":{{"Version":2}}}}'
}}
"""
                result = subprocess.run(['bash', '-c', fixture + evidence], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(expected, result.stdout)

    def test_build_has_an_owned_cache_and_an_always_cleanup(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        self.assertNotIn('docker build "', script)
        self.assertIn('docker buildx build --builder "$prefix-builder" --load', script)
        self.assertIn('docker buildx create --name "$prefix-builder"', script)
        cleanup = next(s for s in job['steps'] if s.get('name') == 'Reclaim current attempt resources')
        self.assertEqual(cleanup['if'], 'always()')
        self.assertIn('remaining', cleanup['with']['script'])

    def test_cleanup_preserves_active_and_other_attempts(self):
        import os
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s for s in job['steps'] if s.get('name') == 'Reclaim current attempt resources')['with']['script']
        harness = r"""
const assert = require('node:assert/strict');
const removed = [];
const containers = new Map(['1','2','3'].map(run => ['id'+run,{Name:'/sr-minio-'+run+'-1-consumer',Config:{Labels:{'io.swiftregistry.minio-ci':'object-so/swiftregistry-io','io.swiftregistry.minio-ci.run':run,'io.swiftregistry.minio-ci.attempt':'1'}}}]));
const builders = new Set(['1','2','3'].map(run=>'sr-minio-'+run+'-1-builder'));
const child = {execFileSync(command,args) {
 assert.equal(command,'docker');
 if (args[0]==='buildx') {
  if(args[1]==='ls') return [...builders].map(Name=>JSON.stringify({Name,Nodes:[]})).join('\n');
  assert.equal(args[1],'rm'); const name=args.at(-1); builders.delete(name); removed.push(name); return '';
 }
 if(args[1]==='inspect') return JSON.stringify([containers.get(args[2])]);
 if(args[1]==='rm') { const id=args.at(-1); containers.delete(id); removed.push(id); return ''; }
 if(args[0]==='ps') {
  const run=args.find(x=>x.startsWith('label=io.swiftregistry.minio-ci.run='))?.split('=').at(-1);
  return [...containers.keys()].filter(id=>!run||id==='id'+run).join('\n');
 }
 return '';
}};
const context={repo:{owner:'object-so',repo:'swiftregistry-io'}};
const github={rest:{actions:{async getWorkflowRunAttempt({run_id,attempt_number}){if(process.env.API_FAIL==='true') throw new Error('API unavailable'); return {data:{id:run_id,run_attempt:attempt_number,status:run_id===3?'in_progress':'completed'}};}}}};
const localRequire = name => name==='node:child_process'?child:require(name);
(async()=>{ let error; try { await new (Object.getPrototypeOf(async function(){}).constructor)('require','context','github', SCRIPT)(localRequire,context,github); } catch(e) {error=e;}
 if(process.env.API_FAIL==='true' && process.env.RECLAIM_CURRENT==='false') { assert.ok(error); assert.deepEqual(removed,[]); return; }
 if(error) throw error;
 const expected=process.env.RECLAIM_CURRENT==='true'?['id1','sr-minio-1-1-builder']:['id2','sr-minio-2-1-builder'];
 assert.deepEqual(removed.sort(),expected.sort()); assert.ok(containers.has('id3')); assert.ok(builders.has('sr-minio-3-1-builder'));
})().catch(e=>{console.error(e);process.exitCode=1});
"""
        import json
        harness = harness.replace('SCRIPT', json.dumps(script))
        with tempfile.TemporaryDirectory() as directory:
            for current, api_fail in [('true','false'), ('false','false'), ('true','true'), ('false','true')]:
                with self.subTest(current=current, api_fail=api_fail):
                    env = dict(os.environ, API_FAIL=api_fail, RECLAIM_CURRENT=current, GITHUB_REPOSITORY='object-so/swiftregistry-io', GITHUB_RUN_ID='1', GITHUB_RUN_ATTEMPT='1', RUNNER_TEMP=directory)
                    result = subprocess.run([os.environ.get('CI_NODE_BINARY', 'node'), '-e', harness],env=env,capture_output=True)
                    self.assertEqual(result.returncode, 0, result.stderr)

    def test_owned_workspace_is_removed_without_node_on_path(self):
        import json
        import os
        import shutil
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        step = next(s for s in job['steps'] if s.get('name') == 'Remove owned consumer workspace')
        self.assertIn("steps.consumer-checkout.outcome == 'success'", step['if'])
        node = os.environ.get('CI_NODE_BINARY') or shutil.which('node')
        self.assertTrue(node, 'A bundled or local Node runtime is required; do not skip')
        node = subprocess.check_output([node, '-p', 'process.execPath'], text=True).strip()
        with tempfile.TemporaryDirectory() as directory:
            parent = Path(directory)
            workspace = parent / 'swiftregistry-io'
            workspace.mkdir()
            (workspace / '.git').mkdir()
            (workspace / 'source').write_text('fixture')
            foreign = parent / 'preserve'
            foreign.write_text('user')
            script = "const context={repo:{repo:'swiftregistry-io'}};\n" + step['with']['script']
            env = dict(os.environ, PATH=str(parent), GITHUB_WORKSPACE=str(workspace), CI_NODE_BINARY=node)
            result = subprocess.run([env['CI_NODE_BINARY'], '-e', script],env=env,capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(list(workspace.iterdir()), [])
            self.assertEqual(foreign.read_text(), 'user')

    def test_file_reading_helpers_use_checkout_owner_identity(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        for number in [1, 4, 5, 6]:
            line = next(line for line in script.splitlines() if '--name "$prefix-helper-' + str(number) + '"' in line)
            self.assertIn('--user "$(id -u):$(id -g)"', line)
        self.assertIn('chmod 644 /certs/public.crt', script)
        self.assertNotIn('chmod 644 /certs/private.key', script)

    def test_scan_starts_before_consumer_without_extending_job_timeout(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        self.assertEqual(job['timeout-minutes'], '40')
        self.assertIn('docker exec -d "$prefix-scanner"', script)
        self.assertIn('swift test --jobs 4 --package-path /work --force-resolved-versions', script)
        self.assertIn('docker exec -e GIT_CONFIG_GLOBAL=/tmp/swiftpm-pinned.gitconfig -e GIT_CONFIG_NOSYSTEM=1 -e GIT_ALLOW_PROTOCOL=file', script)
        self.assertLess(script.index('swift package --package-path /work --force-resolved-versions resolve'), script.index('docker exec -d "$prefix-scanner"'))
        self.assertIn('test "$(docker exec "$prefix-consumer" sha256sum /work/Package.resolved)" = "$resolved_lock"', script)
        self.assertLess(script.index('docker exec -d "$prefix-scanner"'), script.index('"$prefix-consumer" swift test --jobs 4'))
        self.assertLess(script.index('docker create "${labels[@]}" --cpus "$resolve_cpus" --memory 2g --memory-swap 4g'),script.index('docker buildx build'))
        self.assertLess(script.index('docker buildx rm --force "$prefix-builder"',script.index('made_image=true')),script.index('docker update --cpus 4'))

    def test_scan_join_rejects_failure_invalid_exit_and_missing_completion(self):
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s['run'] for s in job['steps'] if s.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        join = script[script.index('scan_deadline=$((scan_started + 330))'):script.index('docker cp "$prefix-scanner:/tmp/report.json"')]
        stub = r"""
set -euo pipefail
prefix=fixture
scan_started=-400
docker() {
 case "$*" in
  *"test -f /tmp/scan.exit") [[ "$CASE" != missing ]] ;;
  *"cat /tmp/scan.exit") printf '%s' "$SCAN_EXIT" ;;
  *"cat /tmp/scan.log") printf 'fixture scanner output\n' ;;
  *) return 90 ;;
 esac
}
sleep() { echo 'Unexpected unbounded wait' >&2; exit 91; }
"""
        import os
        for case, status, expected in [('ready','0',0), ('ready','1',1), ('ready','invalid',1), ('missing','0',1)]:
            with self.subTest(case=case, status=status):
                env = dict(os.environ, CASE=case, SCAN_EXIT=status)
                result = subprocess.run(['bash','-c',stub + join],env=env,capture_output=True,timeout=5)
                self.assertEqual(result.returncode, expected, result.stderr)

    def test_current_cleanup_handles_removal_races_with_a_finite_wait(self):
        import json
        import os
        job = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script = next(s for s in job['steps'] if s.get('name') == 'Reclaim current attempt resources')['with']['script']
        harness = r"""
const assert=require('node:assert/strict');
let exists=true, inspections=0, waits=0, removals=0;
const resource={Name:'/sr-minio-1-1-consumer',Config:{Labels:{'io.swiftregistry.minio-ci':'object-so/swiftregistry-io','io.swiftregistry.minio-ci.run':'1','io.swiftregistry.minio-ci.attempt':'1'}}};
function failure(stderr) { return Object.assign(new Error(stderr),{status:1,stderr}); }
const child={execFileSync(_,args) {
 if(args[0]==='buildx') return '';
 if(args[0]==='ps') return exists?'owned':'';
 if(args[1]==='ls') return '';
 if(args[1]==='inspect') {
  inspections++;
  if(process.env.MODE==='disappeared'||(process.env.MODE==='busy'&&inspections>3)) exists=false;
  if(!exists) throw failure('Error response from daemon: No such container: owned');
  return JSON.stringify([resource]);
 }
 if(args[1]==='rm') {
  removals++;
  throw failure(process.env.MODE==='denied'?'permission denied':'removal of container owned is already in progress');
 }
 throw new Error('Unexpected Docker command');
}};
const localRequire=name=>name==='node:child_process'?child:require(name);
(async()=>{
 let error;
 try { await new (Object.getPrototypeOf(async function(){}).constructor)('require','context','github','setTimeout',SCRIPT)(localRequire,{repo:{owner:'object-so',repo:'swiftregistry-io'}},{},fn=>{waits++;fn();}); }
 catch(e) {error=e;}
 if(process.env.MODE==='stuck') {assert.ok(error);assert.match(error.message,/deadline/i);assert.equal(waits,30);}
 else if(process.env.MODE==='denied') {assert.ok(error);assert.match(error.message,/permission denied/);assert.equal(waits,0);}
 else {if(error)throw error;assert.equal(exists,false);assert.ok(waits<=30);}
 assert.ok(removals<=1);
})().catch(e=>{console.error(e);process.exitCode=1});
""".replace('SCRIPT', json.dumps(script))
        with tempfile.TemporaryDirectory() as directory:
            for mode in ['busy', 'disappeared', 'stuck', 'denied']:
                with self.subTest(mode=mode):
                    env=dict(os.environ,MODE=mode,RECLAIM_CURRENT='true',GITHUB_RUN_ID='1',GITHUB_RUN_ATTEMPT='1',RUNNER_TEMP=directory)
                    result=subprocess.run([os.environ.get('CI_NODE_BINARY','node'),'-e',harness],env=env,capture_output=True,timeout=5)
                    self.assertEqual(result.returncode,0,result.stderr)

    def test_resolver_overlaps_go_without_weakening_linux_test_discovery(self):
        job=yaml.load((ROOT/'.github/workflows/minio-artifact.yml').read_text(),Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script=next(step['run'] for step in job['steps'] if step.get('name')=='Build, TLS protocol regression and vulnerability inventory')
        self.assertNotIn('--disable-index-store',script)
        self.assertLess(script.index('docker exec -d "$prefix-consumer"'),script.index('docker buildx build'))
        self.assertIn('--cpus "$resolve_cpus" --memory 2g --memory-swap 4g',script)
        self.assertIn('timeout --kill-after=5s 600s bash /tmp/resolve-pinned-swiftpm.sh',script)
        self.assertIn('git -C "$mirror" -c credential.helper= fetch --quiet --depth=1 --no-tags',script)
        self.assertIn('export GIT_ALLOW_PROTOCOL=file',script)
        self.assertIn('exec swift package --package-path /work --force-resolved-versions resolve',script)
        self.assertIn('docker update --cpus 4 --memory 6g --memory-swap 12g "$prefix-consumer"',script)
        self.assertLess(script.index('resolve_status='),script.index('docker update --cpus 4'))
        cleanup=script[script.index('cleanup() {'):script.index('trap cleanup EXIT')]
        self.assertLess(cleanup.index('docker rm -f "$prefix-consumer"'),cleanup.index('rm -f "${context:?}"/*'))
        self.assertEqual(job['timeout-minutes'],'40')

    def test_overlap_cpu_budget_balances_resolver_and_builder_within_host(self):
        import os
        job=yaml.load((ROOT/'.github/workflows/minio-artifact.yml').read_text(),Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script=next(step['run'] for step in job['steps'] if step.get('name')=='Build, TLS protocol regression and vulnerability inventory')
        budget=script[script.index('cpu_count="$(nproc)"'):script.index('docker create "${labels[@]}" --cpus "$resolve_cpus" --memory 2g --memory-swap 4g')]
        for cores,expected in [('3',(2,100000)),('4',(2,200000)),('8',(4,400000)),('16',(4,1200000)),('0',None),('invalid',None),('2',None)]:
            with self.subTest(cores=cores):
                stub='set -euo pipefail\nnproc() { printf %s "$CORES"; }\n'
                result=subprocess.run(['bash','-c',stub+budget+'printf "%s %s\\n" "$resolve_cpus" "$build_cpu_quota"'],env=dict(os.environ,CORES=cores),capture_output=True)
                if expected is None:self.assertNotEqual(result.returncode,0)
                else:
                    self.assertEqual(result.returncode,0,result.stderr)
                    resolver,quota=map(int,result.stdout.split())
                    self.assertEqual((resolver,quota),expected)
                    self.assertGreaterEqual(resolver,2)
                    self.assertLessEqual(resolver,4)
                    self.assertLessEqual(quota+resolver*100000,int(cores)*100000)
                    self.assertLessEqual(quota,int(cores)*75000)
        self.assertIn('for metric in /sys/fs/cgroup/cpu.stat /sys/fs/cgroup/cpu.max /sys/fs/cgroup/memory.events /sys/fs/cgroup/memory.peak /sys/fs/cgroup/memory.swap.current; do',script)
        self.assertIn('head -c 2048 "$metric"',script)

    def test_dependency_pin_helper_writes_stdout_outside_node_script(self):
        workflow = ROOT / '.github/workflows/minio-artifact.yml'
        job = yaml.load(workflow.read_text(), Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        run = next(step['run'] for step in job['steps'] if step.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        end = run.index('docker network create')
        start = run.rindex('docker run --rm', 0, end)
        helper = run[start:end]
        stub = r"""
set -euo pipefail
labels=()
prefix=fixture
NODE_IMAGE=fixture
context="$PWD"
GITHUB_WORKSPACE="$PWD"
docker() {
  while [[ $1 != -e ]]; do shift; done
  shift
  [[ $# == 1 && $1 == $'\n  const assert='* ]] || return 65
  printf '%s\n' 'fixture-pin'
}
"""
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(['bash', '-c', stub + helper], cwd=directory, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')
            self.assertEqual((Path(directory) / 'dependency-pins').read_text(), 'fixture-pin\n')

    def test_dependency_resolution_preserves_the_pinned_lockfile(self):
        import os
        import shlex
        job=yaml.load((ROOT/'.github/workflows/minio-artifact.yml').read_text(),Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script=next(step['run'] for step in job['steps'] if step.get('name')=='Build, TLS protocol regression and vulnerability inventory')
        pre=script[script.index('resolved_lock="$('):script.index('resolve_started=$SECONDS')]
        launch=script[script.index('docker exec -d "$prefix-consumer"'):script.index('if docker buildx inspect "$prefix-builder"')]
        worker=shlex.split(launch)[-3]
        join=script[script.index('resolve_deadline=$((resolve_started + 600))'):script.index("# Verify the image's unmodified default command")]
        stub=r'''
set -euo pipefail
prefix=fixture
resolve_started=-1000
resolve_cpus=4
worker_prefix='timeout() { test "$1 $2 $3" = "--kill-after=5s 600s bash" && test "$4" = /tmp/resolve-pinned-swiftpm.sh || return 90; if [ "$MODE" != empty_log ]; then printf "resolved dependencies\n"; fi; [ "$MODE" != failure ] || return 7; }; '
docker() {
 case "$*" in
  *"sha256sum /work/Package.resolved")
   if [ -f "$STATE/resolve.exit" ] && [ "$MODE" = changed ]; then printf changed; else printf pinned; fi ;;
  *"/bin/sh -ec"*) [ "$MODE" != copy_failure ] || return 8 ;;
  *"exec -d"*)
   if [ "$MODE" != missing ] && [ "$MODE" != oom ]; then
    bash -c "$worker_prefix$WORKER" _ 4 || :
    if [ "$MODE" = missing_log ]; then rm "$STATE/resolve.log"; fi
   fi
   return 0 ;;
  *"test -f /tmp/resolve.exit")
   if [ "$MODE" = oom ]; then return 1; fi
   test -f "$STATE/resolve.exit" ;;
  *"test -f /tmp/resolve.log") test -f "$STATE/resolve.log" ;;
  *"cat /tmp/resolve.log") cat "$STATE/resolve.log" ;;
  *"cat /tmp/resolve.exit")
   if [ "$MODE" = invalid ]; then printf invalid; elif [ "$MODE" = timeout ]; then printf 124; else cat "$STATE/resolve.exit"; fi ;;
  *".State.Running"*) printf true ;;
  *".State.OOMKilled"*) printf '%s' "$OOM" ;;
  *"update --cpus 4 --memory 6g --memory-swap 12g"*) touch "$STATE/restored" ;;
  *) return 90 ;;
 esac
}
sleep() { echo 'Unexpected unbounded wait' >&2; exit 91; }
'''
        for mode,expected in [('same',0),('changed',1),('failure',1),('copy_failure',8),('missing',1),('invalid',1),('empty_log',0),('timeout',1),('missing_log',1),('oom',1),('completed_oom',1)]:
            with self.subTest(mode=mode),tempfile.TemporaryDirectory() as directory:
                actual_worker=worker.replace('/tmp/resolve.',directory+'/resolve.')
                env=dict(os.environ,MODE=mode,STATE=directory,WORKER=actual_worker,OOM='true' if mode=='completed_oom' else 'false')
                result=subprocess.run(['bash','-c',stub+pre+launch+join],env=env,capture_output=True,timeout=5)
                self.assertEqual(result.returncode,expected,result.stderr)
                if mode=='timeout':self.assertIn(b'Dependency resolver exit: 124',result.stdout)
                self.assertEqual((Path(directory)/'restored').exists(),expected==0)
                if mode in ['same','failure']:
                    self.assertEqual((Path(directory)/'resolve.exit').read_text().strip(),'7' if mode=='failure' else '0')
                    self.assertFalse((Path(directory)/'resolve.exit.tmp').exists())

    def test_go_failure_reclaims_detached_consumer_before_workspace(self):
        job=yaml.load((ROOT/'.github/workflows/minio-artifact.yml').read_text(),Loader=yaml.BaseLoader)['jobs']['minio-artifact']
        script=next(step['run'] for step in job['steps'] if step.get('name')=='Build, TLS protocol regression and vulnerability inventory')
        cleanup=script[script.index('cleanup() {'):script.index('trap cleanup EXIT')]
        with tempfile.TemporaryDirectory() as directory:
            context=Path(directory)/'context';context.mkdir();(context/'source').write_text('owned')
            import os
            stub=r'''
set -euo pipefail
prefix=fixture
made_consumer=true; made_minio=false; made_scanner=false; made_network=false; made_certs=false; made_scan=false; made_image=false; made_builder=false
docker() {
 case "$*" in
  "buildx build"*) return 17 ;;
  "rm -f fixture-consumer") test -f "$context/source"; printf 'consumer-removed\n' > "$ORDER" ;;
  *) return 90 ;;
 esac
}
'''
            env=dict(os.environ,context=str(context),ORDER=str(Path(directory)/'order'))
            result=subprocess.run(['bash','-c',stub+cleanup+'\ntrap cleanup EXIT\ndocker buildx build fixture\necho unexpected-success\n'],env=env,capture_output=True)
            self.assertEqual(result.returncode,17,result.stderr)
            self.assertNotIn(b'unexpected-success',result.stdout)
            self.assertEqual((Path(directory)/'order').read_text(),'consumer-removed\n')
            self.assertFalse(context.exists())
