"""Exercise the real inline bootstrap with fixture transport and extraction boundaries."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]


class MinioPythonRuntimeTests(unittest.TestCase):
    def test_download_uses_bounded_curl_transport_not_node_fetch(self):
        workflow=yaml.load((ROOT/'.github/workflows/minio-artifact.yml').read_text(),Loader=yaml.BaseLoader)
        script=next(step['with']['script'] for step in workflow['jobs']['minio-artifact']['steps'] if step.get('name')=='Provide publication Python')
        self.assertNotIn('await fetch(',script)
        self.assertIn('resource.RLIMIT_FSIZE',script)
        self.assertIn('os.execvp',script)
        self.assertIn('performance.now()+120000',script)
        self.assertIn('Math.floor(deadline-performance.now())',script)
        for flag in ['--disable','--proto-redir','--ipv4','--http1.1','--retry']:
            self.assertIn(flag,script)
        self.assertIn("killSignal:'SIGKILL'",script)
        self.assertIn("fs.openSync(archive,'wx',0o600)",script)

    def test_verified_runtime_and_fail_closed_boundaries(self):
        workflow = yaml.load((ROOT / '.github/workflows/minio-artifact.yml').read_text(), Loader=yaml.BaseLoader)
        script = next(s['with']['script'] for s in workflow['jobs']['minio-artifact']['steps']
                      if s.get('name') == 'Provide publication Python')
        harness = r'''
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),crypto=require('node:crypto');
const root=process.env.FIXTURE_ROOT,kind=process.env.CASE,realChild=require('node:child_process');
let temporary=root;
if(kind==='temp-root-symlink'){fs.mkdirSync(path.join(root,'actual'));temporary=path.join(root,'linked');fs.symlinkSync(path.join(root,'actual'),temporary);}
const directory=path.join(temporary,'sr-minio-source-12-1-fixture');
fs.mkdirSync(directory,{mode:0o700});
let owner=directory,downloads=0,extractions=0,probes=0,outputs=[];
if(kind==='owner') {owner=path.join(root,'foreign');fs.mkdirSync(owner);fs.writeFileSync(path.join(owner,'keep'),'preserve');}
if(kind==='owner-symlink') {const target=path.join(root,'foreign');fs.mkdirSync(target);fs.rmdirSync(directory);fs.symlinkSync(target,directory);}
if(kind==='runtime-conflict') {fs.mkdirSync(path.join(directory,'python-runtime'));fs.writeFileSync(path.join(directory,'python-runtime','keep'),'preserve');}
if(kind==='archive-conflict') fs.writeFileSync(path.join(directory,'python-runtime.tar.gz'),'preserve');
const payload=Buffer.from('fixture archive'),digest=crypto.createHash('sha256').update(payload).digest('hex');
// Production pins are asserted independently; replace only constants in this in-memory fixture copy.
const script=SCRIPT.replace('6a79e922e50006b601f29e688407659da1c2b86ebcd4e9c7254cf234be8b89de',kind==='checksum'?'0'.repeat(64):digest).replace('size=67921566','size='+(kind==='size'?payload.length+1:payload.length)).replace('performance.now()+120000',kind==='timeout'?'performance.now()+100':'performance.now()+120000');
const child={execFileSync(command,args,options){
 if(command==='python3' && args[2].includes('resource.RLIMIT_FSIZE')) {
  downloads++;assert.equal(args[0],'-I');assert.equal(args[1],'-c');assert.ok(args[2].includes('os.execvp'));
  assert.equal(args[4],'--disable');assert.equal(args[args.indexOf('--proto')+1],'=https');assert.equal(args[args.indexOf('--proto-redir')+1],'=https');
  for(const flag of ['--ipv4','--http1.1','--fail','--location'])assert.ok(args.includes(flag));
  assert.equal(args[args.indexOf('--retry')+1],'0');assert.equal(options.killSignal,'SIGKILL');
  assert.ok(Number.isInteger(options.timeout)&&options.timeout>0 && options.timeout<=120000);assert.ok(Number(args[args.indexOf('--max-time')+1])<=120);
  assert.equal(options.maxBuffer,4096);assert.equal(options.stdio[0],'ignore');assert.equal(options.stdio[2],'pipe');
  assert.equal(fs.fstatSync(options.stdio[1]).mode&0o777,0o600);
  for(const key of ['GITHUB_TOKEN','MINIO_PUBLISH_TOKEN','PYTHONPATH','LD_LIBRARY_PATH','HOME','CURL_HOME','CURL_CA_BUNDLE'])assert.equal(options.env[key],undefined);
  assert.equal(options.env.HTTPS_PROXY,'http://fixture.invalid:8080');
  if(kind==='unsafe-error')throw Object.assign(new Error('sensitive-proxy-fixture'),{status:'sensitive-proxy-fixture',signal:'sensitive-proxy-fixture',stderr:'sensitive-proxy-fixture'});
  return realChild.execFileSync(process.env.FIXTURE_PYTHON,args,{...options,env:{...options.env,PATH:path.join(root,'bin')+path.delimiter+options.env.PATH}});
 }
 if(command==='tar') {
  extractions++;assert.ok(args.includes('--no-same-owner'));assert.ok(args.includes('--strip-components=1'));
  if(kind==='extract')throw new Error('Fixture extraction failed');
  const runtime=args[args.indexOf('-C')+1],bin=path.join(runtime,'bin');fs.mkdirSync(bin);
  if(kind==='executable-escape') {const external=path.join(root,'outside-python');fs.writeFileSync(external,'fixture');fs.symlinkSync(external,path.join(bin,'python3'));}
  else fs.writeFileSync(path.join(bin,'python3'),'fixture');
  return Buffer.from('');
 }
 probes++;assert.equal(args[0],'-I');assert.ok(args.includes('-c'));assert.ok(args[args.indexOf('-c')+1].includes('https://ghcr.io/v2/'));
 assert.equal(options.env.GITHUB_TOKEN,undefined);assert.equal(options.env.MINIO_PUBLISH_TOKEN,undefined);
 assert.equal(options.env.PYTHONPATH,undefined);assert.equal(options.env.LD_LIBRARY_PATH,undefined);
 assert.equal(options.env.HTTPS_PROXY,'http://fixture.invalid:8080');
 if(kind==='probe')throw new Error('Fixture interpreter or TLS failure');
 return kind==='version'?'3.13.0\n':'3.12.16\n';
}};
const origin=require('node:perf_hooks').performance.now();let monotonicCalls=0;
const monotonic={now(){monotonicCalls++;return origin+(['hash-deadline','wall-clock-backward'].includes(kind)&&monotonicCalls>=5?120001:0);}};
const req=name=>name==='node:child_process'?child:name==='node:perf_hooks'?{performance:monotonic}:require(name);
const proc={platform:'linux',arch:kind==='architecture'?'arm64':'x64',env:{RUNNER_TEMP:temporary,PRODUCER_SOURCE:owner,GITHUB_RUN_ID:'12',GITHUB_RUN_ATTEMPT:'1',PATH:process.env.PATH,GITHUB_TOKEN:'fixture-token',MINIO_PUBLISH_TOKEN:'fixture-token',PYTHONPATH:'/foreign/python',LD_LIBRARY_PATH:'/foreign/library',HTTPS_PROXY:'http://fixture.invalid:8080'}};
let clockCalls=0;const clock=kind==='wall-clock-backward'?{now(){return Date.now()-(++clockCalls)*86400000;}}:kind==='hash-deadline'?{now(){clockCalls++;return Date.now()+(clockCalls>=5?120001:0);}}:Date;
(async()=>{
 let error;
 try {await new (Object.getPrototypeOf(async function(){}).constructor)('require','process','core','Date',script)(req,proc,{info(){},setOutput(k,v){outputs.push([k,v]);}},clock);}catch(e){error=e;}
 assert.equal(Boolean(error),!['valid','temp-root-symlink'].includes(kind),String(error));
 if(['valid','temp-root-symlink'].includes(kind)) {assert.equal(probes,1);assert.equal(outputs.length,1);assert.equal(outputs[0][0],'executable');assert.ok(outputs[0][1].startsWith(fs.realpathSync(directory)+path.sep));assert.ok(!fs.existsSync(path.join(directory,'python-runtime.tar.gz')));}
 else assert.deepEqual(outputs,[]);
 if(['owner','owner-symlink','architecture','runtime-conflict'].includes(kind))assert.equal(downloads,0);
 if(['checksum','size','network','archive-conflict','overrun','timeout','hash-deadline','wall-clock-backward','unsafe-error'].includes(kind)){assert.equal(extractions,0);assert.equal(probes,0);}
 if(kind==='network')assert.match(String(error),/status=22/);
 if(kind==='timeout')assert.match(String(error),/signal=SIGKILL/);
 if(kind==='unsafe-error')assert.match(String(error),/status=unknown, signal=unknown/);
 if(['network','overrun','timeout','unsafe-error'].includes(kind))assert.ok(!String(error).includes('sensitive-proxy-fixture'));
 if(kind==='overrun')assert.ok(fs.statSync(path.join(directory,'python-runtime.tar.gz')).size<=payload.length);
 if(['hash-deadline','wall-clock-backward'].includes(kind))assert.match(String(error),/deadline/);
 if(kind==='executable-escape')assert.equal(probes,0);
 if(kind==='archive-conflict')assert.equal(fs.readFileSync(path.join(directory,'python-runtime.tar.gz'),'utf8'),'preserve');
 if(kind==='runtime-conflict')assert.equal(fs.readFileSync(path.join(directory,'python-runtime','keep'),'utf8'),'preserve');
 if(kind==='owner')assert.equal(fs.readFileSync(path.join(owner,'keep'),'utf8'),'preserve');
})().catch(error=>{console.error(error);process.exitCode=1});
'''.replace('SCRIPT', json.dumps(script))
        cases = ['valid', 'checksum', 'size', 'network', 'extract', 'probe', 'version', 'architecture',
                 'owner', 'owner-symlink', 'temp-root-symlink', 'archive-conflict', 'runtime-conflict', 'executable-escape','overrun','timeout','hash-deadline','wall-clock-backward','unsafe-error']
        for case in cases:
            with self.subTest(case=case), tempfile.TemporaryDirectory() as directory:
                root=Path(directory);(root/'bin').mkdir();(root/'case').write_text(case);(root/'payload').write_bytes(b'fixture archive')
                fake=root/'bin'/'curl'
                fake.write_text('#!'+sys.executable+'\nimport os,sys,time\nfrom pathlib import Path\nr=Path(__file__).resolve().parent.parent\ncase=(r/"case").read_text()\nif case=="network":sys.stderr.write("sensitive-proxy-fixture");sys.exit(22)\nif case=="timeout":time.sleep(2)\npayload=(r/"payload").read_bytes()\nos.write(1,payload)\nif case=="overrun":os.write(1,b"X")\n')
                fake.chmod(0o700)
                result = subprocess.run([os.environ.get('CI_NODE_BINARY', 'node'), '-e', harness],
                                        env=dict(os.environ, FIXTURE_ROOT=directory, CASE=case,FIXTURE_PYTHON=sys.executable),
                                        capture_output=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
