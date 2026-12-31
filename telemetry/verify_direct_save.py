#!/usr/bin/env python3
"""Read-only exact installed x86-64 Mach-O ABI and pointer proof. No game launch."""
import hashlib, mmap, pathlib, struct, sys
base=0x100000000
path=pathlib.Path(sys.argv[1])
with path.open('rb') as f,mmap.mmap(f.fileno(),0,access=mmap.ACCESS_READ) as raw:
    assert hashlib.sha256(raw).hexdigest()=='850bd43e4cc3b6ef88ecde7ab7e2d80e87023bf3485d8beedad97a65654f9ef3'
    assert struct.unpack_from('<II',raw)==(0xfeedfacf,0x01000007)
    off=32;segments=[];uuid=None
    for _ in range(struct.unpack_from('<I',raw,16)[0]):
        cmd,size=struct.unpack_from('<II',raw,off)
        if cmd==0x19:
            _,_,name,vm,vs,fo,fs,maxprot,prot=struct.unpack_from('<II16s4Q2i',raw,off)
            segments.append((vm,vs,fo,fs,prot))
        elif cmd==0x1b:uuid=raw[off+8:off+24]
        off+=size
    assert uuid.hex()=='eabdc945926f3fb59f13626db8fb4eb1'
    def read(a,n,prot=1):
        addr=base+a
        for vm,vs,fo,fs,p in segments:
            if vm<=addr and addr-vm+n<=fs and p&prot==prot:return raw[fo+addr-vm:fo+addr-vm+n]
        raise AssertionError(('range',hex(a),n,prot))
    def rel(addr,size,disp):return addr+size+struct.unpack('<i',read(addr+disp,4,5))[0]
    def exact(addr,h):assert read(addr,len(bytes.fromhex(h)),5)==bytes.fromhex(h),hex(addr)
    def pointer(addr):return struct.unpack('<Q',read(addr,8,3))[0]-base
    # GetEngine returns live GEngine; constructor enters real online event
    # manager constructor, then stores its concrete primary vtable.
    exact(0x54d81d,'488b05');assert rel(0x54d81d,7,3)==0x35cd268
    exact(0x2a2be5,'e9');assert rel(0x2a2be5,5,1)==0x2dd3f0
    exact(0x2dd4fb,'488d05');assert rel(0x2dd4fb,7,3)==0x3078c98
    exact(0x2dd502,'488903')
    # Native exec wrappers dispatch exact virtual methods, including input
    # pointer / ID / out FString / 32-byte delegate pointer signatures.
    wrappers={0x76e6de:0x3f0,0x76e5b5:0x3f8,0x76e42d:0x400,0x76e2ed:0x408}
    for a,slot in wrappers.items():
        exact(a,'ff90'+struct.pack('<I',slot).hex())
    exact(0x76eef9,'4c8bb898030000');exact(0x76ef4a,'488d55c04c89f789de41ffd7')
    exact(0x7712fc,'488b80e8020000');exact(0x77130d,'4c893c244c8d45b04c8d4dc04c89f7ffd0')
    # Concrete manager vtable and original routine signatures.
    slots={0x318:0x2a91d0,0x2e8:0x2a64d0,0x398:0x2a60a0,0x3f0:0x2a9260,0x3f8:0x2a9400,0x400:0x2a9590,0x408:0x2a9c70,0x250:0xb7b6d0}
    for slot,fn in slots.items():
        assert pointer(0x3078c98+slot)==fn
        assert read(fn,12,5)[:4]==b'\x55\x48\x89\xe5'
    # Original EX_DelegateProperty token maps directly to the genuine
    # decoder, which takes FFrame's FName/optional property and writes
    # screen pointer, FName and engine-allocated path string.
    a=0xba1d64
    exact(a,'0f28');src=rel(a,7,3)
    exact(a+7,'0f29');assert rel(a+7,7,3)==0x35f7d40+16*0x43
    assert pointer(src)==0xb73b40
    assert struct.unpack('<Q',read(src+8,8,3))[0]==0
    exact(0xb73b55,'488b4628488b184c8b78084883c01048894628')
    exact(0xb73b9e,'49895e08')
    exact(0xb73bbc,'4d8926498b742450488d7dd031d2e8')
    assert rel(0xb73bca,5,1)==0x12a2d0
    exact(0xb73bcf,'498d4610');exact(0xb73c0b,'49895e10')
    exact(0x12a2d0,'554889e54156534889fb48c7')
    # Original LoadGame copies delegate's object/name and separately
    # allocates/copies class path; caller releases its own temporary string.
    exact(0x2a626f,'498d87080d0000488b0b488b5308498997100d000049898f080d0000')
    exact(0x2a62c0,'e8');assert rel(0x2a62c0,5,1)==0x11dcf10
    exact(0x2a6350,'4863d04801d24c89e7e8')
    assert rel(0x76ef67,5,1)==0x11d3d60
    # Exact read callback success branch uses original script delegate
    # virtual call; ProcessDelegate obtains object's ProcessEvent at +0x248.
    exact(0x2a7078,'ff9050020000')
    exact(0xb7b820,'4c8bb048020000')
    # Native save enumeration data/name coordinates and missing-id result.
    exact(0x2a92b9,'496346704869c8380100004863840b98010000')
    exact(0x2a92d3,'b8ffffffff')
    exact(0x2a94a7,'4869d8b00000004d8d641d20')
    exact(0x2a6161,'4589b78c080000');exact(0x2a6181,'488d4c3e104c8d443e20')
    print('PASS exact retail WOTC Intel revision SHA256 850bd43e..., UUID eabdc945-926f-3fb5-9f13-626db8fb4eb1; constructor, native wrappers/vtable, real delegate decoder, copy/free, exact save enumeration and completion call')
