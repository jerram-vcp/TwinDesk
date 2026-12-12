"""Offline check of architecture, deployment targets, ad-hoc signatures and resources."""
import sys, zipfile, plistlib, struct, hashlib
from pathlib import Path
def digest(b): return hashlib.sha256(b).digest()
for role, cpu, os in [('Host',0x100000c,0xe0000),('Receiver',0x1000007,0xa0f00)]:
    z = zipfile.ZipFile(Path(sys.argv[1])/('TwinDesk-'+role+'.zip'))
    assert z.testzip() is None
    prefix='TwinDesk '+role+'.app/Contents/'
    info=z.read(prefix+'Info.plist')
    plist=plistlib.loads(info)
    assert plist.get('LSUIElement') is True
    assert set(plist['NSBonjourServices'])=={'_twpair._tcp','_twreceive._tcp'}
    if role=='Host':
        assert plist['CFBundleURLTypes'][0]['CFBundleURLSchemes']==['twindesk-host']
        assert plist['TDReceiverPackage']['TwinDesk-Receiver.zip']==(Path(sys.argv[1])/'TwinDesk-Receiver.zip').read_bytes()
    exe=prefix+'MacOS/'+plist['CFBundleExecutable']
    assert z.getinfo(exe).external_attr>>16 & 0o111 == 0o111
    binary=z.read(exe)
    magic,arch,_,type_,commands=struct.unpack_from('<5I',binary)
    assert (magic,arch,type_) == (0xfeedfacf,cpu,2)
    offset=32
    sig=None
    found_target=False
    for i in range(commands):
        cmd,n=struct.unpack_from('<II',binary,offset)
        if cmd==0x32:
            platform,minimum=struct.unpack_from('<II',binary,offset+8)
            assert minimum==os and platform==1
            found_target=True
        if cmd==0x1d:
            limit,size=struct.unpack_from('<II',binary,offset+8)
            sig=binary[limit:limit+size]
        offset+=n
    assert sig and found_target
    kind,length,count=struct.unpack_from('>III',sig)
    assert kind==0xfade0cc0 and length<=len(sig)
    blobs={}
    for i in range(count):
        slot,off=struct.unpack_from('>II',sig,12+8*i)
        length=struct.unpack_from('>I',sig,off+4)[0]
        blobs[slot]=sig[off:off+length]
    cd=blobs[0]
    flags,off,ident,special,num,signed=struct.unpack_from('>6I',cd,12)
    assert flags&2 and cd[ident:].split(b'\0')[0].decode()==plist['CFBundleIdentifier']
    assert signed==limit and cd[36:38]==bytes([32,2])
    page=1<<cd[39]
    assert num==(signed+page-1)//page
    for i in range(num):
        assert digest(binary[i*page:min(signed,(i+1)*page)])==cd[off+i*32:off+i*32+32]
    res=z.read(prefix+'_CodeSignature/CodeResources')
    for slot,payload in [(1,info),(2,blobs[2]),(3,res)]:
        assert digest(payload)==cd[off-slot*32:off-slot*32+32]
    for filename,record in plistlib.loads(res)['files2'].items():
        assert digest(z.read(prefix+filename))==record['hash2']
    print(role, 'OK:', num, 'signed pages, Info.plist, requirements and all resources')
