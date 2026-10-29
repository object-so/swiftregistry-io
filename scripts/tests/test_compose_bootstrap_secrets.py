import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import yaml

ROOT=Path(__file__).resolve().parents[2]

FAKE=r'''#!PYTHON
import json,os,sys
from pathlib import Path
root=Path(os.environ['FIXTURE_ROOT']);expected=json.loads((root/'expected.json').read_text());args=sys.argv[1:]
statefile=root/'state.json';state=json.loads(statefile.read_text()) if statefile.exists() else {'events':[],'created':False}
def save():statefile.write_text(json.dumps(state))
secrets=[expected['minio_root_password'],expected['s3_secret_access_key']]
if any(secret and secret in arg for secret in secrets for arg in args):
 state['events'].append({'secret_in_argv':True});save();sys.exit(90)
if any(secret and secret==value for secret in secrets for value in os.environ.values()):
 state['events'].append({'secret_in_env':True});save();sys.exit(91)
mode=os.environ.get('MODE','normal');state['events'].append({'args':args});save()
if args[:2]==['alias','import']:
 if args!=['alias','import','local']:sys.exit(92)
 payload=json.load(sys.stdin)
 if not (payload['accessKey']==expected['minio_root_user'] and payload['secretKey']==expected['minio_root_password']):sys.exit(93)
 directory=Path(os.environ['MC_CONFIG_DIR']);directory.mkdir(mode=0o777,parents=True,exist_ok=True)
 config=directory/'config.json';config.write_text(json.dumps(payload))
 if (directory.stat().st_mode&0o777)!=0o700 or (config.stat().st_mode&0o777)!=0o600:sys.exit(94)
 state['alias_exact']=True;save()
 if mode=='alias-fail':sys.exit(7)
elif args[:4]==['admin','user','add','local']:
 if len(args)!=4:sys.exit(95)
 fields=sys.stdin.read().split('\n')
 if len(fields)!=3 or fields[2]!='' or fields[:2]!=[expected['s3_access_key_id'],expected['s3_secret_access_key']]:sys.exit(96)
 state['user_exact']=True;save()
 if mode=='user-fail':sys.exit(8)
 state['created']=True;save()
elif args[:2]==['ls','local'] and mode=='not-ready':sys.exit(6)
elif args[:3]==['admin','user','list']:
 rows=[{'accessKey':'old-api','policyName':'swiftregistry-api','userStatus':'enabled'}]
 if state['created']:rows.append({'accessKey':expected['s3_access_key_id'],'policyName':'swiftregistry-api','userStatus':'enabled'})
 for row in rows:print(json.dumps(row,separators=(',',':')))
 sys.exit(0)
elif args[:3]==['admin','user','info']:sys.exit(1)
elif args[:3]==['admin','user','disable']:
 state['old_disabled']=True;save()
 if mode=='disable-fail':sys.exit(9)
elif args[:3]==['admin','policy','create']:
 policy=json.loads(Path(args[-1]).read_text())
 actions=[action for statement in policy['Statement'] for action in statement['Action']]
 if any('Delete' in action for action in actions):sys.exit(97)
 state['least_privilege']=True;save()
print('ok')
'''.replace('PYTHON',sys.executable,1)

class Checks(unittest.TestCase):
 def run_source(self,values=None,mode='normal'):
  model=yaml.safe_load((ROOT/'docker-compose.prod.yml').read_text());service=model['services']['minio-init']
  values=values or {'minio_root_user':'fixture-root','minio_root_password':'root internal \\ quote " value',
                     's3_access_key_id':'api.user@example-1','s3_secret_access_key':' edge \\ quote " secret '}
  with tempfile.TemporaryDirectory() as raw:
   root=Path(raw).resolve();root.chmod(0o700);(root/'secrets').mkdir(mode=0o700);(root/'tmp').mkdir(mode=0o700);tools=root/'bin';tools.mkdir()
   expected={name:value.rstrip('\r\n') for name,value in values.items()}
   (root/'expected.json').write_text(json.dumps(expected));(root/'expected.json').chmod(0o600)
   for name,value in values.items():(root/'secrets'/name).write_text(value)
   (tools/'mc').write_text(FAKE);(tools/'mc').chmod(0o700)
   for command in ('cat','tr'): (tools/command).symlink_to(shutil.which(command))
   (tools/'sleep').write_text('#!'+sys.executable+'\n');(tools/'sleep').chmod(0o700)
   source=service['entrypoint'][-1].replace('$$','$').replace('/tmp/',str(root/'tmp')+'/').replace('/run/secrets/',str(root/'secrets')+'/')
   environment={'PATH':str(tools),'FIXTURE_ROOT':str(root),'MODE':mode,'S3_BUCKET_ARTIFACTS':'fixture-artifacts','S3_BUCKET_STATIC':'fixture-static'}
   if 'MC_CONFIG_DIR' in service.get('environment',{}):environment['MC_CONFIG_DIR']=service['environment']['MC_CONFIG_DIR'].replace('/tmp/',str(root/'tmp')+'/')
   result=subprocess.run(['/bin/sh','-c',source],env=environment,capture_output=True,text=True,timeout=10)
   state=json.loads((root/'state.json').read_text()) if (root/'state.json').exists() else {'events':[]}
   # Never put synthetic secret bytes in unittest failure messages.
   leaked=any(secret and secret in result.stdout+result.stderr for secret in expected.values() if secret not in (expected['s3_access_key_id'],expected['minio_root_user']))
   return result.returncode,state,leaked,'MinIO ready:' in result.stdout
 def test_actual_extracted_command_keeps_secrets_out_of_argv_and_preserves_bytes(self):
  code,state,leaked,ready=self.run_source()
  self.assertEqual(code,0);self.assertTrue(ready);self.assertFalse(leaked)
  self.assertTrue(state.get('alias_exact'));self.assertTrue(state.get('user_exact'));self.assertTrue(state.get('old_disabled'));self.assertTrue(state.get('least_privilege'))
  self.assertFalse(any(event.get('secret_in_argv') or event.get('secret_in_env') for event in state['events']))
 def test_crlf_suffix_and_special_api_whitespace_are_preserved(self):
  values={'minio_root_user':'fixture-root\r\n','minio_root_password':'root internal \\ quote " value\r\n',
          's3_access_key_id':'api.user@example-1\r\n','s3_secret_access_key':' edge \\ quote " secret \r\n\n'}
  code,state,leaked,ready=self.run_source(values)
  self.assertEqual(code,0);self.assertTrue(ready);self.assertFalse(leaked)
  self.assertTrue(state.get('alias_exact'));self.assertTrue(state.get('user_exact'))
 def test_invalid_credentials_fail_before_any_mc_command(self):
  default={'minio_root_user':'fixture-root','minio_root_password':'root-secret-supported',
           's3_access_key_id':'api.user@example-1','s3_secret_access_key':'api-secret-supported'}
  variants=[('minio_root_password',' leading-root'),('minio_root_password','root-trailing '),
            ('minio_root_password','\u2009root-secret'),('s3_secret_access_key','embedded\nnewline'),
            ('s3_secret_access_key','embedded\rcarriage'),('s3_secret_access_key','embedded\0nul'),
            ('s3_secret_access_key','x'*2049),('s3_secret_access_key','')]
  for name,value in variants:
   with self.subTest(name=name,case=variants.index((name,value))):
    values=dict(default);values[name]=value;code,state,leaked,ready=self.run_source(values)
    self.assertNotEqual(code,0);self.assertFalse(ready);self.assertFalse(leaked);self.assertEqual(state['events'],[])
 def test_command_failures_never_report_success_or_continue_rotation(self):
  for mode in ('alias-fail','not-ready','user-fail','disable-fail'):
   with self.subTest(mode=mode):
    code,state,leaked,ready=self.run_source(mode=mode)
    self.assertNotEqual(code,0);self.assertFalse(ready);self.assertFalse(leaked)
    arguments=[event.get('args',[]) for event in state['events']]
    if mode in ('alias-fail','not-ready'):
     self.assertFalse(any(args[:1] in (['mb'],['version'],['admin']) for args in arguments))
    if mode=='user-fail':
     self.assertFalse(any(args[:3] in (['admin','policy','attach'],['admin','user','disable']) for args in arguments))

if __name__=='__main__':unittest.main()
