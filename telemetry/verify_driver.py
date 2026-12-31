#!/usr/bin/env python3
"""Verify only source-backed pointer and function ranges in the installed local executable."""
import hashlib,pathlib,struct,sys
raw=pathlib.Path(sys.argv[1]).read_bytes()
assert hashlib.sha256(raw).hexdigest()=="850bd43e4cc3b6ef88ecde7ab7e2d80e87023bf3485d8beedad97a65654f9ef3"
count=struct.unpack_from('<I',raw,16)[0]; off=32; segments=[]
for _ in range(count):
    cmd,size=struct.unpack_from('<II',raw,off)
    if cmd==0x19:
        _,_,name,vm,vsize,fileoff,filesize,maxprot,initprot=struct.unpack_from('<II16s4Q2i',raw,off)
        segments.append((vm,vsize,fileoff,filesize,initprot))
    off+=size

def read(addr,n,prot):
    for vm,vsize,fo,fs,p in segments:
        if vm<=addr and addr-vm+n<=fs and p&prot==prot:return raw[fo+addr-vm:fo+addr-vm+n]
    raise ValueError('Unsupported driver memory range')
base=0x100000000
for slot,fn in [(0x3115a80,0xed4520),(0x331f680,0x7d7c60),(0x331fa70,0x7d7c60),(0x332e6d8,0x7d7c60),(0x332ed68,0x7d7c60),(0x331f690,0x7d7cd0),(0x331fa80,0x7d7cd0),(0x332e6f0,0x7d7cd0),(0x332ed80,0x7d7cd0),(0x33186b0,0x76ee10),(0x3322170,0x76ee10),(0x33186a0,0x76eda0),(0x3322158,0x76eda0)]:
    assert struct.unpack('<Q',read(base+slot,8,3))[0]==base+fn
    if slot!=0x3115a80:assert struct.unpack('<Q',read(base+slot+8,8,3))[0]==0
for v in [0xed4520,0x126ad0,0x11d3d60,0x8d0c30,0xffac40,0xd4cd40,0x4e1fa0,0x107de0]:
    assert len(read(base+v,12,5))==12
for v,n in [(0x3594b00,8),(0x35f0458,4),(0x35d5ad4,4),(0x34d7aec,4),(0x35d5ad0,4)]:assert any(vm<=base+v and base+v-vm+n<=vs and p&1 for vm,vs,fo,fs,p in segments)
print('PASS: exact supported Intel executable, thirteen driver slots, adjustors, function and observer ranges; original read-only')

# Source-backed original normal exit and tick, not the AppKit termination path.
assert struct.unpack("<Q",read(base+0x3177860,8,3))[0]==base+0xd44f80
assert read(base+0x7ea80e,12,5)==bytes.fromhex("488d05a3cd9802488d481048")
assert read(base+0x533d5f,6,5)==bytes.fromhex("ff9098020000")
assert read(base+0x5c8124,6,5)==bytes.fromhex("ff9098020000")
assert read(base+0x76c9d6,5,5)==bytes.fromhex("e8a5045e00")
assert read(base+0x11e983,7,5)==bytes.fromhex("31ffe826150901")
assert read(base+0x11afeb0,12,5)==bytes.fromhex("554889e5535085ff7531488d")
assert read(base+0x11afede,6,5)==bytes.fromhex("c70301000000")
print("PASS: UXComEngine constructor, frame Tick slot and ABI, original loading-movie predicate, non-forced EXIT/QUIT call and returned exit flag")
