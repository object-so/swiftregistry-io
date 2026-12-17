"""Publication permissions must stay separate from PR validation."""
from pathlib import Path
import ast
import json
import os
import re
import subprocess
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]


class MinioPublicationTests(unittest.TestCase):
    def workflow(self):
        return yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)

    def test_publication_has_a_separate_main_only_write_job(self):
        workflow = self.workflow()
        publish = workflow['jobs'].get('minio-publish')
        self.assertIsNotNone(publish, 'No workflow-scoped publication path exists')
        self.assertEqual(publish['permissions']['packages'], 'write')
        self.assertIn("github.event_name == 'workflow_dispatch'", publish['if'])
        self.assertIn("github.ref == 'refs/heads/main'", publish['if'])
        self.assertIn('inputs.publish', publish['if'])
        self.assertEqual(publish['needs'], ['publish-preflight', 'publisher-python'])
        self.assertEqual(publish['runs-on'], {'group': 'Default', 'labels': ['self-hosted', 'Linux', 'X64', 'pr-ci', 'tabris']})
        self.assertEqual(workflow['jobs']['minio-artifact']['runs-on'], publish['runs-on'])
        self.assertNotEqual(workflow.get('permissions', {}).get('packages'), 'write')
        self.assertNotEqual(workflow['jobs']['minio-artifact'].get('permissions', {}).get('packages'), 'write')

    def test_artifact_validation_has_no_publication_setup_dependency(self):
        self.assertIsNone(self.workflow()['jobs']['minio-artifact'].get('needs'))

    def test_destination_check_precedes_native_and_failure_stops_followup(self):
        jobs = self.workflow()['jobs'];steps = jobs['minio-publish']['steps']
        check = next(step for step in steps if step.get('name') == 'Require publication implementation')
        names = [step.get('name') for step in steps]
        self.assertLess(names.index('Provide publication Python'), names.index(check['name']))
        self.assertLess(names.index(check['name']), names.index('Build, TLS protocol regression and vulnerability inventory'))
        self.assertEqual(check['if'], "env.PUBLISH_MINIO_IMAGE == 'true'")
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory);runtime = root / 'python';producer = root / 'producer';producer.mkdir()
            (producer / 'publish-minio-image.py').write_text('fixture')
            runtime.write_text('#!/bin/sh\ncase "$*" in *--check-destination) exit 17;; *) exit 0;; esac\n');runtime.chmod(0o700)
            sentinel = root / 'native-started'
            script = check['run'] + '\nprintf native > "$SENTINEL"\n'
            result = subprocess.run(['/bin/bash', '-c', script], env=dict(os.environ,
                MINIO_PYTHON=str(runtime), PRODUCER_SOURCE=str(producer), SENTINEL=str(sentinel)),
                capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 17);self.assertFalse(sentinel.exists())

    def test_invalid_publication_ref_fails_in_metadata_preflight(self):
        workflow = self.workflow()
        preflight = workflow['jobs'].get('publish-preflight')
        self.assertIsNotNone(preflight, 'Invalid dispatch must not become an all-skipped success')
        self.assertEqual(preflight['runs-on'], {'group': 'Default', 'labels': ['self-hosted', 'Linux', 'X64', 'pr-ci']})
        self.assertNotEqual(preflight.get('permissions', {}).get('packages'), 'write')
        self.assertLessEqual(int(preflight['timeout-minutes']), 5)
        self.assertFalse(any('checkout@' in step.get('uses', '') for step in preflight['steps']))
        self.assertFalse(any('docker' in step.get('run', '') for step in preflight['steps']))
        self.assertTrue(any('refs/heads/main' in step.get('with', {}).get('script', '') for step in preflight['steps']))

    def test_event_permissions_do_not_assign_publication_to_prs_or_old_refs(self):
        jobs = self.workflow()['jobs']
        cases = [
            ('pull_request', 'refs/pull/1/merge', False, False, {'minio-artifact', 'publisher-python'}),
            ('pull_request', 'refs/pull/1/merge', True, False, {'minio-artifact', 'publisher-python'}),
            ('pull_request', 'refs/pull/1/merge', True, True, set()),
            ('push', 'refs/heads/main', False, False, {'minio-artifact', 'publisher-python'}),
            ('workflow_dispatch', 'refs/heads/main', False, False, {'minio-artifact', 'publisher-python'}),
            ('workflow_dispatch', 'refs/heads/old', True, False, {'publish-preflight'}),
            ('workflow_dispatch', 'refs/heads/main', True, False, {'publish-preflight', 'publisher-python', 'minio-publish'}),
        ]
        for event, ref, publish, fork, expected in cases:
            with self.subTest(event=event, ref=ref, publish=publish, fork=fork):
                values = {'github.event_name': event, 'github.ref': ref, 'inputs.publish': publish,
                          'inputs.inspect_package': False, 'github.repository_id': '1272325479',
                          'github.repository': 'object-so/swiftregistry-io',
                          'github.event.pull_request.head.repo.full_name': 'foreign/repo' if fork else 'object-so/swiftregistry-io'}
                selected = set()
                for name, job in jobs.items():
                    expression = job['if'].removeprefix('${{').removesuffix('}}').strip()
                    for key in sorted(values, key=len, reverse=True):
                        expression = expression.replace(key, repr(values[key]))
                    expression = expression.replace(' == true', ' == True')
                    expression = re.sub(r'!(?!=)', 'not ', expression.replace('&&', ' and ').replace('||', ' or ')).strip()
                    tree = ast.parse(expression, mode='eval')
                    allowed = (ast.Expression, ast.BoolOp, ast.And, ast.Or, ast.UnaryOp, ast.Not,
                               ast.Compare, ast.Eq, ast.NotEq, ast.Constant)
                    self.assertTrue(all(isinstance(node, allowed) for node in ast.walk(tree)))
                    if eval(compile(tree, '<workflow guard>', 'eval'), {'__builtins__': {}}, {}):
                        selected.add(name)
                self.assertEqual(selected, expected)

    def test_preflight_checks_real_main_ci_evidence_and_rejects_incomplete_results(self):
        script = self.workflow()['jobs']['publish-preflight']['steps'][0]['with']['script']
        harness = r'''
const assert=require('node:assert/strict');
const kind=process.env.CASE, sha='a'.repeat(40), calls=[];
const context={eventName:'workflow_dispatch',ref:kind==='wrong-ref'?'refs/heads/old':'refs/heads/main',sha,repo:{owner:'object-so',repo:'swiftregistry-io'}};
const github={rest:{git:{async getRef(){calls.push('ref');return {data:{object:{sha:kind==='old-main'?'b'.repeat(40):sha}}};}}},async request(route){
 calls.push(route);
 if(route.endsWith('/actions/runs'))return {data:{workflow_runs:[{id:42,run_attempt:1,path:'.github/workflows/ci.yml',event:'push',head_branch:'main',head_sha:sha,status:'completed',conclusion:kind==='failed-ci'?'failure':'success'}]}};
 assert.ok(route.endsWith('/jobs'));
 return {data:{total_count:kind==='incomplete-jobs'?2:1,jobs:[{name:kind==='missing-gate'?'other':'ci-success',status:kind==='running-job'?'in_progress':'completed',conclusion:'success'}]}};
}};
(async()=>{let error;try{await new (Object.getPrototypeOf(async function(){}).constructor)('github','context','core',SCRIPT)(github,context,{info(){}});}catch(e){error=e;}
assert.equal(Boolean(error),kind!=='valid');if(kind==='wrong-ref')assert.deepEqual(calls,[]);
})().catch(e=>{console.error(e);process.exitCode=1});
'''.replace('SCRIPT', json.dumps(script))
        for case in ['valid', 'wrong-ref', 'old-main', 'failed-ci', 'missing-gate', 'incomplete-jobs', 'running-job']:
            with self.subTest(case=case):
                result = subprocess.run([os.environ.get('CI_NODE_BINARY', 'node'), '-e', harness],
                                        env=dict(os.environ, CASE=case), capture_output=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_publication_implementation_is_bound_to_the_validated_candidate(self):
        self.assertTrue((ROOT / 'scripts/publish-minio-image.py').is_file(),
                        'Publication helper is not implemented; permission checks are not publication proof')
        steps = self.workflow()['jobs']['minio-artifact']['steps']
        script = next(step['run'] for step in steps
                      if step.get('name') == 'Build, TLS protocol regression and vulnerability inventory')
        call = "LD_LIBRARY_PATH='' \"$MINIO_PYTHON\" -I \"$PRODUCER_SOURCE/publish-minio-image.py\" \"$prefix:candidate\""
        self.assertIn(call, script)
        self.assertLess(script.index('MinIO artifact: OS25/Go252 HIGH+CRITICAL0'), script.index(call))

    def test_publication_has_pinned_python_before_host_helper(self):
        steps = self.workflow()['jobs']['minio-publish']['steps']
        runtime = next(step for step in steps if step.get('name') == 'Provide publication Python')
        self.assertEqual(runtime['uses'], 'actions/github-script@3a2844b7e9c422d3c10d287c895573f7108da1b3')
        self.assertIn("github.job == 'publisher-python'", runtime['if'])
        script = runtime['with']['script']
        self.assertIn('6a79e922e50006b601f29e688407659da1c2b86ebcd4e9c7254cf234be8b89de', script)
        self.assertIn('cpython-3.12.16%2B20261026-x86_64-unknown-linux-gnu-install_only.tar.gz', script)
        self.assertIn('67921566', script)
        self.assertIn("'-I'", script)
        self.assertNotIn('RUNNER_TOOL_CACHE', script)
        self.assertNotIn('core.addPath', script)
        check = next(step for step in steps if step.get('name') == 'Require publication implementation')
        self.assertLess(steps.index(runtime), steps.index(check))

    def test_both_eligible_x64_cpus_verify_runtime_without_write_permission(self):
        job = self.workflow()['jobs']['publisher-python']
        self.assertEqual(job['strategy']['matrix']['runner'], ['sachiel', 'tabris'])
        self.assertEqual(job['runs-on']['labels'][:4], ['self-hosted', 'Linux', 'X64', 'pr-ci'])
        self.assertNotEqual(job.get('permissions', {}).get('packages'), 'write')
        self.assertLessEqual(int(job['timeout-minutes']), 5)
        self.assertTrue(any(s.get('name') == 'Require Python runtime proof' for s in job['steps']))
        self.assertTrue(any(s.get('if') == 'always()' for s in job['steps']))

    def test_probe_reclaims_completed_attempts_before_allocating_source(self):
        import tempfile
        job = self.workflow()['jobs']['publisher-python']
        self.assertEqual(job['permissions']['actions'], 'read')
        step = job['steps'][0]
        self.assertEqual(step['name'], 'Reclaim completed Python probe directories')
        harness = r"""
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const names=['sr-minio-source-2-1.doneABC','sr-minio-source-3-1.liveABC','sr-minio-source-4-1.selfABC','unrelated'];
for(const name of names)fs.mkdirSync(path.join(process.env.RUNNER_TEMP,name));
const context={repo:{owner:'object-so',repo:'swiftregistry-io'}};
const github={rest:{actions:{async getWorkflowRunAttempt({run_id,attempt_number}){
 return {data:{id:run_id,run_attempt:attempt_number,status:run_id===2?'completed':'in_progress'}};
}}}};
(async()=>{
 await new (Object.getPrototypeOf(async function(){}).constructor)('require','context','github',process.env.SCRIPT)(require,context,github);
 assert(!fs.existsSync(path.join(process.env.RUNNER_TEMP,names[0])));
 for(const name of names.slice(1))assert(fs.existsSync(path.join(process.env.RUNNER_TEMP,name)));
})().catch(e=>{console.error(e);process.exit(1)});
"""
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run([os.environ.get('CI_NODE_BINARY', 'node'), '-e', harness], capture_output=True, text=True,
                                    env=dict(os.environ, RUNNER_TEMP=directory, GITHUB_RUN_ID='4',
                                             GITHUB_RUN_ATTEMPT='1', SCRIPT=step['with']['script']))
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_interrupted_publication_removes_only_owned_aliases_and_credentials(self):
        import tempfile
        script = next(step for step in self.workflow()['jobs']['minio-artifact']['steps']
                      if step.get('name') == 'Reclaim current attempt resources')['with']['script']
        harness = r'''
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const owner='io.swiftregistry.minio-ci', producer='c'.repeat(40), removed=[];
const labels=run=>({[owner]:'object-so/swiftregistry-io',[owner+'.run']:run,[owner+'.attempt']:'1',[owner+'.producer']:producer});
const publication='ghcr.io/object-so/swiftregistry-io-minio:producer-'+producer;
const images=new Map([['owned',{Config:{Labels:labels('2')},RepoTags:['sr-minio-2-1:candidate',publication]}],['foreign',{Config:{Labels:labels('3')},RepoTags:['sr-minio-3-1:candidate','foreign/project:keep']}]]);
const ownedDir=path.join(process.env.RUNNER_TEMP,'sr-minio-source-2-1.authABC'), activeDir=path.join(process.env.RUNNER_TEMP,'sr-minio-source-3-1.activeABC');
fs.mkdirSync(ownedDir);fs.mkdirSync(activeDir);fs.writeFileSync(path.join(ownedDir,'config.json'),'fake credential');
const child={execFileSync(command,args){assert.equal(command,'docker');
 if(args[0]==='buildx')return '';
 if(args[0]==='image'&&args[1]==='ls')return [...images.keys()].join('\n');
 if(args[1]==='inspect'){
  const found=images.get(args[2])??[...images.values()].find(i=>i.RepoTags.includes(args[2]));
  if(!found)throw Object.assign(new Error('missing'),{status:1,stderr:'No such image'});
  return JSON.stringify([found]);
 }
 if(args[0]==='image'&&args[1]==='rm'){
  if(process.env.FAIL_REMOVE==='true')throw Object.assign(new Error('failed'),{status:1,stderr:'removal failed'});
  const [id,value]=[...images].find(([,v])=>v.RepoTags.includes(args.at(-1)));value.RepoTags=value.RepoTags.filter(t=>t!==args.at(-1));removed.push(args.at(-1));if(!value.RepoTags.length)images.delete(id);return '';
 }
 return '';
}};
const context={repo:{owner:'object-so',repo:'swiftregistry-io'}},github={rest:{actions:{async getWorkflowRunAttempt({run_id,attempt_number}){return {data:{id:run_id,run_attempt:attempt_number,status:run_id===3?'in_progress':'completed'}};}}}};
const localRequire=name=>name==='node:child_process'?child:require(name);
(async()=>{let error;try{await new (Object.getPrototypeOf(async function(){}).constructor)('require','context','github',SCRIPT)(localRequire,context,github);}catch(e){error=e;}
 assert.equal(Boolean(error),process.env.FAIL_REMOVE==='true');
 assert.ok(images.has('foreign'));assert.ok(fs.existsSync(activeDir));assert.ok(!fs.existsSync(ownedDir),'Owned credentials remain after Docker failure');
 if(!error){assert.ok(!images.has('owned'));assert.deepEqual(removed.sort(),['sr-minio-2-1:candidate',publication].sort());}
})().catch(e=>{console.error(e);process.exitCode=1});
'''.replace('SCRIPT', json.dumps(script))
        for failure in ['false', 'true']:
            with self.subTest(removal_failure=failure), tempfile.TemporaryDirectory() as directory:
                env = dict(os.environ, RUNNER_TEMP=directory, GITHUB_RUN_ID='1', GITHUB_RUN_ATTEMPT='1',
                           GITHUB_REPOSITORY='object-so/swiftregistry-io', RECLAIM_CURRENT='false', FAIL_REMOVE=failure)
                result = subprocess.run([os.environ.get('CI_NODE_BINARY', 'node'), '-e', harness],
                                        env=env, capture_output=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)
