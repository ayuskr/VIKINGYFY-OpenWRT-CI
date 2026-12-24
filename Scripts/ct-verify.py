from pathlib import Path
import sys, re, hashlib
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
for name in ('geoip','geosite'):
    path=root/f'usr/share/v2ray/{name}.dat'
    data=path.read_bytes()
    assert len(data)>=65536 and data[0]==10, 'Invalid '+name
    if name=='geoip':
        mk=Path('feeds/packages/net/v2ray-geodata/Makefile').read_text()
        digest=re.search(r'define Download/geoip\s.*?HASH:=([0-9a-f]{64})',mk,re.S)[1]
        assert hashlib.sha256(data).hexdigest()==digest, 'GeoIP checksum mismatch'
    # Check protobuf framing of the entire repeated list and each entry's first field.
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
