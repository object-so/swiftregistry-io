"""Exclusive read-only metadata dispatch; no producer or publication permission changes."""
import ast
import json
import os
from pathlib import Path
import re
import subprocess
import unittest
import yaml
ROOT=Path(__file__).resolve().parents[2]

class MinioPackageInspectionTests(unittest.TestCase):
 def workflow(self):return yaml.load((ROOT/'.github/workflows/minio-artifact.yml').read_text(),Loader=yaml.BaseLoader)
 def selected(self,event='workflow_dispatch',ref='refs/heads/topic',publish=False,inspect=False,fork=False,private=True,repo='object-so/swiftregistry-io',repo_id='1272325479'):
  values={'github.event_name':event,'github.ref':ref,'inputs.publish':publish,'inputs.inspect_package':inspect,
   'github.repository':repo,'github.repository_id':repo_id,'github.event.repository.private':private,
   'github.event.pull_request.head.repo.full_name':'foreign/repo' if fork else repo}
  selected=set()
  for name,job in self.workflow()['jobs'].items():
   expression=job['if'].removeprefix('${{').removesuffix('}}').strip()
   for key in sorted(values,key=len,reverse=True):expression=expression.replace(key,repr(values[key]))
   expression=expression.replace(' == true',' == True')
   expression=re.sub(r'!(?!=)','not ',expression.replace('&&',' and ').replace('||',' or ')).strip()
   tree=ast.parse(expression,mode='eval')
   allowed=(ast.Expression,ast.BoolOp,ast.And,ast.Or,ast.UnaryOp,ast.Not,ast.Compare,ast.Eq,ast.NotEq,ast.Constant)
   self.assertTrue(all(isinstance(node,allowed) for node in ast.walk(tree)))
   if eval(compile(tree,'<guard>','eval'),{'__builtins__':{}},{}):selected.add(name)
  return selected
 def test_exclusive_event_matrix_preserves_defaults_and_wrongref_failure(self):
  main='refs/heads/main'
  self.assertEqual(self.selected(ref=main,inspect=True),{'inspect-package'})
  self.assertEqual(self.selected(ref=main,inspect=True,publish=True),{'inspect-package'})
  self.assertEqual(self.selected(ref=main,inspect=True,private=False),{'inspect-package'})
  self.assertEqual(self.selected(inspect=True),set())
  self.assertEqual(self.selected(ref=main,inspect=True,repo='foreign/repo'),set())
  self.assertEqual(self.selected(ref=main,inspect=True,repo_id='1'),set())
  self.assertEqual(self.selected(event='pull_request',inspect=True,fork=True),set())
  self.assertEqual(self.selected(publish=True),{'publish-preflight'})
  self.assertEqual(self.selected(),{'minio-artifact','publisher-python'})
  self.assertEqual(self.selected(event='push',ref='refs/heads/main'),{'minio-artifact','publisher-python'})
  self.assertEqual(self.selected(publish=True,ref='refs/heads/main'),{'publish-preflight','publisher-python','minio-publish'})
 def test_read_only_pin_and_no_heavy_steps(self):
  workflow=self.workflow();self.assertEqual(workflow['on']['workflow_dispatch']['inputs']['inspect_package']['default'],'false')
  job=workflow['jobs']['inspect-package']
  self.assertEqual(job['runs-on'],{'group': 'Default', 'labels': ['self-hosted','Linux','X64','pr-ci']})
  self.assertEqual(job['timeout-minutes'],'5');self.assertEqual(job['permissions'],{'contents':'read','packages':'read'})
  self.assertEqual(len(job['steps']),1);step=job['steps'][0]
  self.assertEqual(step['uses'],'actions/github-script@3a2844b7e9c422d3c10d287c895573f7108da1b3')
  self.assertEqual(step['with']['retries'],'0');self.assertNotIn('run',step)
 def test_actual_script_one_call_sanitized_shapes_errors_and_both_flags(self):
  script=self.workflow()['jobs']['inspect-package']['steps'][0]['with']['script']
  harness=r'''
const assert=require('node:assert/strict'),kind=process.env.CASE,calls=[],logs=[];
const context={payload:{inputs:{publish:kind==='both'}},repo:{owner:'object-so',repo:'swiftregistry-io'}};
const raw={id:16339864,name:'swiftregistry-io-minio',package_type:'container',owner:{login:'object-so',private_name:'NEVER_LOG'},visibility:'private',repository:{full_name:'object-so/swiftregistry-io',id:1272325479,private_secret:'NEVER_LOG'}};
if(kind==='missing')delete raw.repository;
if(kind==='package-missing'){delete raw.id;delete raw.name;delete raw.package_type;delete raw.owner;}
if(kind==='package-unsafe-id')raw.id=Number.MAX_SAFE_INTEGER+1;
if(kind==='package-wrong'){raw.name='NEVER_LOG';raw.package_type='NEVER_LOG';raw.owner.login='NEVER_LOG';}
if(kind==='wrong')raw.repository={full_name:'foreign/repo',id:1};
const github={async request(route,options){calls.push([route,options]);if(kind==='api-error')throw {status:403,message:'NEVER_LOG',headers:{authorization:'NEVER_LOG'}};return {status:200,data:raw};}};
(async()=>{let error;try{await new (Object.getPrototypeOf(async function(){}).constructor)('github','context','core',SCRIPT)(github,context,{info(value){logs.push(value);}});}catch(e){error=e;}
assert.equal(Boolean(error),['both','api-error'].includes(kind));assert.equal(calls.length,kind==='both'?0:1);
assert.ok(!JSON.stringify(logs).includes('NEVER_LOG'));assert.ok(!String(error).includes('NEVER_LOG'));
if(kind!=='both'){const result=JSON.parse(logs[0]);assert.equal(result.publication_gate_passed,false);assert.equal(result.api_status,kind==='api-error'?403:200);
if(kind!=='api-error'){
assert.equal(result.expected_repository_match,!['missing','wrong'].includes(kind));
assert.equal(result.package_id_present,!['package-missing','package-unsafe-id'].includes(kind));
assert.equal(result.package_id,['package-missing','package-unsafe-id'].includes(kind)?null:16339864);
assert.equal(result.expected_package_name_match,!['package-missing','package-wrong'].includes(kind));
assert.equal(result.package_type,['package-missing','package-wrong'].includes(kind)?'unknown':'container');
assert.equal(result.expected_owner_match,!['package-missing','package-wrong'].includes(kind));
}
assert.ok(Object.keys(result).every(k=>['api_status','visibility','repository_object_present','repository_full_name_present','repository_id_present','expected_repository_match','linked_repository_id','publication_gate_passed','package_id_present','package_id','expected_package_name_match','package_type','expected_owner_match'].includes(k)));}
if(calls.length){assert.equal(calls[0][0],'GET /orgs/{org}/packages/{package_type}/{package_name}');assert.equal(calls[0][1].org,'object-so');assert.equal(calls[0][1].package_name,'swiftregistry-io-minio');}
})().catch(e=>{console.error(e);process.exitCode=1});
'''.replace('SCRIPT',json.dumps(script))
  for case in ('valid','missing','wrong','package-missing','package-unsafe-id','package-wrong','api-error','both'):
   with self.subTest(case=case):
    subprocess.run([os.environ.get('CI_NODE_BINARY','node'),'-e',harness],check=True,timeout=10,env=dict(os.environ,CASE=case))
