from pathlib import Path
import sys, re, hashlib, subprocess, tempfile, os
root=Path(sys.argv[1])
repo=(root/'etc/apk/repositories.d/distfeeds.list').read_text().splitlines()
active=[v.strip() for v in repo if v.strip() and not v.lstrip().startswith('#')]
assert active, 'No active repositories'
for url in active:
    assert not re.search(r'/(istore|pon_drivers|pon_userspace)/',url)
    if '/packages/' in url and '/targets/' not in url:
        assert '/packages/aarch64_cortex-a53/' in url, 'Wrong APK architecture'
    if '/targets/' in url:
        assert '/targets/airoha/an7581/' in url and '/kmods/' not in url, 'Unexpected target or unverified ABI feed'
    if url.startswith('https://'):
        result=subprocess.run(['curl','--proto','=https','--proto-redir','=https','-sIL','--max-time','15','-o','/dev/null','-w','%{http_code}',url],capture_output=True,text=True)
        print('APK index',url.split('/')[-2],result.stdout)
        if result.stdout=='404': raise RuntimeError('APK index HTTP 404: '+url.split('/')[-2])
        if result.stdout!='200': print('::warning::Could not confirm remote index availability')
for name in ('geoip','geosite'):
    path=root/f'usr/share/v2ray/{name}.dat'
    data=path.read_bytes()
    assert len(data)>=65536 and data[0]==10, 'Invalid '+name
    if name=='geoip':
        mk=Path('feeds/packages/net/v2ray-geodata/Makefile').read_text()
        digest=re.search(r'define Download/geoip\s.*?HASH:=([0-9a-f]{64})',mk,re.S)[1]
        assert hashlib.sha256(data).hexdigest()==digest, 'GeoIP checksum mismatch'
    def varint(i):
        n=0
        for shift in range(0,70,7):
            byte=data[i]; i+=1; n|=(byte&127)<<shift
            if byte<128: return n,i
        raise ValueError('Invalid varint')
    i=0; tags=set()
    while i<len(data):
        tag,i=varint(i); assert tag==10
        size,i=varint(i); end=i+size; assert i<end<=len(data)
        field,i=varint(i); assert field==10
        length,i=varint(i); assert 0<length<=end-i
        tags.add(data[i:i+length].decode().lower()); i=end
    assert {'private','cn'} <= tags, 'Missing required '+name+' tags'
    print(name,len(tags),'sets verified')

# Exercise the installed script with synthetic LAN state. No real device data or services.
with tempfile.TemporaryDirectory() as tmp:
    d=Path(tmp)
    script=(root/'usr/libexec/honk-ct-lan').read_text()
    script=re.sub(r'^\. /.*$', '', script, flags=re.M)
    script=script.replace('/etc/honk/',tmp+'/').replace('/var/run/',tmp+'/').replace('/usr/bin/honk-core','validate_fixture')
    stub='''
uci() { case "$3" in *.enabled|*.system_managed|*.initialized) echo 1 ;; *.lan_network) echo lan ;; *.listen_port) echo 9527 ;; *) return 1 ;; esac; }
network_flush_cache() { :; }
network_get_ipaddr() { addr=192.0.2.2; }
network_get_device() { dev=br-lan; }
ip() { echo '1: br-lan inet 192.0.2.2/24'; }
config_owner() { echo file; }
logger() { :; }
validate_fixture() { test "$VALID" = yes; }
'''
    test=d/'test.sh'; test.write_text(stub+script)
    cfg=d/'config.dae'; stamp=d/'.ct-lan-endpoint'
    old='192.0.2.1:9527'; new='192.0.2.2:9527'
    text="global {\n    lan_interface: br-lan\n}\nexperimental {\n    native_api {\n        listen: '"+old+"'\n        password_auth: true\n    }\n}\n# honk:local-direct-begin\n    dip(192.0.2.1, 198.51.100.1) -> direct(must)\n# honk:local-direct-end\n# unchanged "+old+"\n"
    cfg.write_text(text)
    def run(valid):
        return subprocess.run(['sh',str(test),'prepare'],env=dict(os.environ,VALID=valid)).returncode
    assert run('no')!=0 and cfg.read_text()==text and not stamp.exists()
    assert run('yes')==0 and cfg.read_text()==text.replace(old,new,1) and stamp.read_text().strip()==new
    assert run('yes')==0 and cfg.read_text()==text.replace(old,new,1)
    manual=text.replace(old,'192.0.2.9:9527',1); cfg.write_text(manual)
    assert run('yes')==0 and cfg.read_text()==manual
    print('LAN rebind, repeat start, rollback and manual override checks passed')
