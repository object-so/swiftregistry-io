"""Execute the workflow's real inline wrapper; synthetic local failures never reach Docker."""
import json,os,re,subprocess,sys,tempfile,unittest
from pathlib import Path
import yaml
ROOT=Path(__file__).resolve().parents[2]
class DiagnosticsTests(unittest.TestCase):
 def wrapper(self):
  workflow=yaml.load((ROOT/'.github/workflows/helm-image-proof.yml').read_text(),Loader=yaml.BaseLoader)
  step=next(s for s in workflow['jobs']['image']['steps'] if s.get('name','').startswith('Build actual'))
  match=re.search(r"<<'IMAGE_DIAGNOSTICS'\n(.*?)\nIMAGE_DIAGNOSTICS",step['run'],re.S)
  return match.group(1) if match else None
 def fixture(self,raw,helper=None):
  base=Path(raw).resolve();parent=base/'swiftregistry-io';workspace=parent/'swiftregistry-io';workspace.mkdir(parents=True)
  (workspace/'scripts').mkdir();(workspace/'scripts/helm-image-build.py').write_bytes(helper if helper is not None else (ROOT/'scripts/helm-image-build.py').read_bytes())
  state=parent/'.helm-image-proof-state';state.mkdir(mode=0o700);owned=state/'helm-image-proof-42-1-fixture';owned.mkdir(mode=0o700);(owned/'outputs').mkdir(mode=0o700)
  marker=owned/'owner.json';marker.write_text(json.dumps({'repository':'object-so/swiftregistry-io','run':'42','attempt':'1','source':'invalid'}));marker.chmod(0o600)
  env=dict(os.environ,OWNED_ROOT=str(owned),GITHUB_WORKSPACE=str(workspace),GITHUB_REPOSITORY='object-so/swiftregistry-io',GITHUB_RUN_ID='42',GITHUB_RUN_ATTEMPT='1',SOURCE_SHA='invalid')
  return workspace,owned,env
 def invoke(self,workspace,owned,env,mode='build'):
  wrapper=self.wrapper()
  if wrapper is None:
   if mode=='report':return subprocess.CompletedProcess([],0,b'',b'')
   return subprocess.run([sys.executable,'-I',str(workspace/'scripts/helm-image-build.py'),'--execute','--repository',str(workspace),'--source-sha','invalid','--public-ca',str(owned/'test.crt'),'--output-parent',str(owned/'outputs')],capture_output=True,env=env,timeout=10)
  return subprocess.run([sys.executable,'-I','-c',wrapper],capture_output=True,env=dict(env,IMAGE_DIAGNOSTICS_MODE=mode),timeout=10)
 def test_invalid_sha_original_cause_survives_systemexit_context(self):
  with tempfile.TemporaryDirectory() as raw:
   workspace,owned,env=self.fixture(raw)
   result=self.invoke(workspace,owned,env);self.assertEqual(result.returncode,1)
   report=self.invoke(workspace,owned,env,'report');self.assertEqual(report.returncode,0)
   self.assertIn(b'exact Git SHA required',report.stdout)
   self.assertIn(b'"type": "Rejected"',report.stdout);self.assertIn(b'"function": "execute"',report.stdout)
 def test_secret_stderr_and_exception_text_never_reach_job_log_exit_preserved(self):
  helper=b'import os,sys\nprint(os.environ["TEST_SECRET"],file=sys.stderr)\ntry:raise RuntimeError(os.environ["TEST_SECRET"])\nexcept RuntimeError:raise SystemExit(17)\n'
  with tempfile.TemporaryDirectory() as raw:
   workspace,owned,env=self.fixture(raw,helper);env['TEST_SECRET']='TOKEN_COOKIE_PRIVATE_KEY_https://user:password@example.invalid/?sig=secret'
   result=self.invoke(workspace,owned,env);self.assertEqual(result.returncode,17)
   report=self.invoke(workspace,owned,env,'report');self.assertEqual(report.returncode,0)
   self.assertNotIn(env['TEST_SECRET'].encode(),result.stdout+result.stderr+report.stdout+report.stderr)
   self.assertIn(b'RuntimeError',report.stdout)
 def test_safe_bounded_ledger_and_zero_exit_status(self):
  for code in ('None','0'):
   with self.subTest(code=code),tempfile.TemporaryDirectory() as raw:
    workspace,owned,env=self.fixture(raw,('raise SystemExit('+code+')\n').encode())
    self.assertEqual(self.invoke(workspace,owned,env).returncode,0)
  with tempfile.TemporaryDirectory() as raw:
   workspace,owned,env=self.fixture(raw);env['SOURCE_SHA']='a'*40
   marker=owned/'owner.json';value=json.loads(marker.read_text());value.update(source='a'*40,engine='engine');marker.write_text(json.dumps(value))
   directory=owned/'outputs'/('helm450-image-'+'b'*32);directory.mkdir(mode=0o700)
   ledger=directory/'ledger.json';ledger.write_text(json.dumps({'run':'b'*32,'source_sha':'a'*40,'engine_id':'engine','passed':False,'cleanup_complete':True,'cleanup_errors':['PRIVATE_TOKEN_DO_NOT_PRINT'],'extra':'DO_NOT_PRINT','creation':{'container':{'attempted':True,'confirmed':False,'secret':'DO_NOT_PRINT'}}}));ledger.chmod(0o600)
   stderr=owned/'build.stderr';stderr.write_text('PRIVATE_TOKEN_DO_NOT_PRINT\n'+'x'*70000);stderr.chmod(0o600)
   result=self.invoke(workspace,owned,env,'report');self.assertEqual(result.returncode,0)
   report=json.loads(result.stdout);self.assertEqual(report['stderr']['sample_bytes'],65536);self.assertTrue(report['stderr']['sample_truncated'])
   self.assertEqual(report['ledger'][0]['cleanup_error_count'],1);self.assertNotIn(b'DO_NOT_PRINT',result.stdout)
 def test_foreign_root_and_symlink_diagnostics_rejected(self):
  with tempfile.TemporaryDirectory() as raw:
   workspace,owned,env=self.fixture(raw)
   env['OWNED_ROOT']=str(Path(raw).resolve())
   result=self.invoke(workspace,owned,env,'report');self.assertNotEqual(result.returncode,0)
  with tempfile.TemporaryDirectory() as raw:
   workspace,owned,env=self.fixture(raw);outside=Path(raw)/'outside';outside.write_text('DO_NOT_READ')
   (owned/'build.stderr').symlink_to(outside)
   result=self.invoke(workspace,owned,env,'report');self.assertNotEqual(result.returncode,0);self.assertNotIn(b'DO_NOT_READ',result.stdout+result.stderr)
