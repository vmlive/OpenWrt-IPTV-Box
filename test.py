import base64
import os,subprocess as sp,tempfile,pathlib
P=pathlib.Path
src=P('iptv.sh').read_text()
with tempfile.TemporaryDirectory() as root:
 os.chdir(root)
 os.environ['PATH']=root+':'+os.environ['PATH']
 def script(n,s):
  P(n).write_text('#!/bin/sh\n'+s);P(n).chmod(0o755)
 for n in ['id','stty','sleep','rtp2httpd','svc','pidof','uci']:
  script(n,{'id':'echo 0','pidof':'test ! -e fail','uci':'[ "$1" = changes ] || echo rtp2httpd.main=rtp2httpd'}.get(n,'exit 0'))
 script('jsonfilter',"""case "$4" in
 '@.tree[*].path') jq -r '.tree[].path' "$2";;
 '@.tree[@.path='*) jq -r '.tree[0].sha' "$2";;
 *) jq -r "${4#@}" "$2";; esac""")
 script('curl',"""#!/usr/bin/python3
import json,sys,base64,hashlib,urllib.parse
from pathlib import Path
args=sys.argv; u=urllib.parse.unquote(args[-1])
f=Path('bundle')
def sha():
 b=f.read_bytes();return hashlib.sha1(b'blob '+str(len(b)).encode()+bytes([0])+b).hexdigest()
if 'PUT' in args:
 assert u.endswith('/广东--电信--默认.iptv')
 f.write_bytes(base64.b64decode(json.loads(Path(args[-2][1:]).read_text())['content']))
 d={'content':{'sha':sha()}}
elif '/blobs/' in u:d={'sha':sha(),'content':base64.encodebytes(f.read_bytes()).decode()}
elif '/trees/main' in u:d={'truncated':False,'tree':[{'path':'profiles','sha':'treeid'}] if f.exists() else []}
elif '/trees/' in u:d={'truncated':False,'tree':[{'path':'广东--电信--默认.iptv','sha':sha()}] if f.exists() else []}
else:d={'private':True,'default_branch':'main'}
Path(args[args.index('-o')+1]).write_text(json.dumps(d))
""".replace('#!/usr/bin/python3','exec python3 - "$@" <<\'END\'')+'END\n')
 if os.getenv('OPENWRT_JSONFILTER'):
  P('jsonfilter').unlink()
 P('run').write_text(src.replace('/etc/config/rtp2httpd',root+'/cfg').replace('/etc/init.d/rtp2httpd',root+'/svc').replace('/etc/rtp2httpd-local.m3u',root+'/playlist').replace('/tmp/iptv',root+'/iptv'))
 def run(mode,inputs,ok=True):
  r=sp.run(['sh','run',mode,'abc/def'],input=inputs,text=True,capture_output=True)
  print(r.stdout,r.stderr);assert (r.returncode==0)==ok
 legacy="config rtp2httpd 'main'\n option mcast-rejoin-interval '30'\n"
 P('cfg').write_text(legacy)
 run('verify','')
 assert P('cfg').read_text()==legacy
 P('cfg').write_text(legacy+" option mcast_rejoin_interval '10'\n")
 run('verify','',False)
 P('cfg').write_text('file://'+root+'/playlist');P('playlist').write_text('M3U')
 run('backup','广东\n1\n\ntoken\ny\n')
 P('cfg').write_text('old');P('playlist').write_text('old')
 run('restore','token\n1\n1\n1\nn\n')
 assert P('cfg').read_text()=='old'
 run('check-restore','token\n1\n1\n1\n')
 assert P('cfg').read_text()==P('playlist').read_text()=='old'
 P('fail').touch()
 run('restore','token\n1\n1\n1\ny\n',False)
 assert P('cfg').read_text()==P('playlist').read_text()=='old'
 P('fail').unlink()
 run('restore','token\n1\n1\n1\ny\n')
 assert P('playlist').read_text()=='M3U' and P('cfg').read_text().startswith('file:')
 for trailing in ['','\n','\n\n']:
  cfg="config main 'main'\n\toption external_m3u 'https://example.test/中文?a=b&k=abc'"+trailing
  P('cfg').write_text(cfg)
  run('backup','广东\n1\n\ntoken\ny\n')
  assert base64.b64decode(P('bundle').read_bytes())==cfg.encode()
  P('cfg').write_text('old')
  run('restore','token\n1\n1\n1\ny\n')
  assert P('cfg').read_text()==cfg
 script('uci',"""case "$*" in
 '-q get wireless.mt7628.type') echo mtk;;
 '-q get network.iptv.device') exit 1;;
 'changes wireless') exit 0;;
 *show*) echo rtp2httpd.main=main;;
 *) echo "$*" >> actions;; esac""")
 script('wifi','echo "$*" >> actions')
 script('ubus','echo "{}"')
 script('jsonfilter','echo true')
 P('cfg').write_text("option external_m3u 'https://example.test/SECRET'\noption upstream_interface 'eth0.1'\n")
 output=sp.check_output(['sh','run','diagnose'],text=True)
 assert 'SECRET' not in output and 'eth0.1' in output
 run('wifi-off','n\n')
 assert not P('actions').exists()
 for mode,value in [('wifi-off',1),('wifi-on',0)]:
  run(mode,'y\n')
  assert P('actions').read_text().endswith(f'set wireless.mt7628.disabled={value}\ncommit wireless\nreload\n')
 script('uci',"""case "$3" in
 network.wan.device) echo eth0.2;;
 network.wwan.device) echo eth0.1;;
 *1?.name|*.src) echo wan;;
 *.input) echo DROP;;
 *2?.name|*forwarding*.dest) echo iptv;;
 *.network) echo wwan;;
 *.proto) echo tcp;;
 *.dest_port) echo 5140;;
 *.target) echo ACCEPT;;
 esac""")
 script('jsonfilter','case "$2" in *mask) echo 23;; *) echo "$IP";; esac')
 fw=P(__file__).resolve().parent/'firewall.sh'
 for ip,expected in [('192.168.3.12','192.168.2.0/23'),('172.16.0.7','172.16.0.0/23'),('203.0.113.9',None)]:
  os.environ['IP']=ip
  res=sp.run(['sh',str(fw)],capture_output=True,text=True)
  assert (expected in res.stdout and res.returncode==0) if expected else res.returncode!=0,res
