"""Run with OpenWrt uci, jsonfilter and BusyBox in PATH on a development machine."""
from pathlib import Path
import os, shutil, tempfile, subprocess

src = Path('iptv.sh').read_text()
uci = shutil.which('uci')
assert uci
with tempfile.TemporaryDirectory() as dirname:
    root = Path(dirname)
    conf = root / 'config'
    conf.mkdir()
    (root / 'changes').mkdir()
    (root / 'model').write_text('GL.iNet GL-MT300N-V2')
    (root / 'glversion').write_text('4.3.31')
    network = """config interface 'wan'
 option device 'eth0.2'
 option proto 'dhcp'
config interface 'lan'
 option device 'br-lan'
config device
 option name 'br-lan'
 option type 'bridge'
 list ports 'eth0.1'
"""
    firewall = """config zone
 option name 'wan'
 option input 'DROP'
 list network 'wan'
"""
    (conf/'network').write_text(network)
    (conf/'firewall').write_text(firewall)
    def mock(name, body):
        f = root / name
        f.write_text('#!/bin/sh\n'+body+'\n')
        f.chmod(0o700)
    mock('uci', f'if [ "$1" = -c ]; then exec {uci} "$@"; fi\nexec {uci} -c {conf} -P {root}/changes "$@"')
    mock('ubus', """printf '{"l3_device":"eth0.1","ipv4-address":[{"address":"%s","mask":24}]}' "$TEST_IP" """)
    mock('id','echo 0')
    mock('fw4','test ! -f "$PWD/fail"')
    mock('network','exit 0')
    mock('firewall','exit 0')
    mock('ip','echo default dev eth0.2')
    mock('sleep','exit 0')
    src = (src.replace('/tmp/sysinfo/model',str(root/'model')).replace('/etc/glversion',str(root/'glversion'))
           .replace('/etc/config/',str(conf)+'/').replace('/etc/init.d/',dirname+'/').replace('/tmp/iptv',dirname+'/iptv'))
    script = root / 'run'
    def run(ip='192.168.6.3', trial=False, ok=True):
        body = 'plan; old=$(mktemp -d); trial; net_pending=0;' if trial else 'plan;'
        script.write_text(src.replace('plan) plan;', 'plan) '+body))
        env = dict(os.environ, TEST_IP=ip, PATH=dirname+':'+os.environ['PATH'], TMPDIR=dirname)
        p = subprocess.run(['busybox','ash',str(script),'plan'],cwd=root,env=env,capture_output=True,text=True,timeout=12)
        assert (p.returncode == 0)==ok, p
        return p.stdout
    def unchanged():
        assert (conf/'network').read_text()==network and (conf/'firewall').read_text()==firewall
    assert '192.168.6.0/24' in run()
    run('203.0.113.9',ok=False)
    unchanged()
    (root/'fail').touch()
    run(trial=True,ok=False)
    unchanged()
    (root/'fail').unlink()
    run(trial=True)
    assert 'eth0.1' in (conf/'network').read_text() and 'list ports' not in (conf/'network').read_text()
    assert '192.168.6.0/24' in (conf/'firewall').read_text()
    run(ok=False)
    print('plan, public IP refusal, rollback, trial and repeat guard passed')
