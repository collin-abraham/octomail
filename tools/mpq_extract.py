# Usage: python3 -I mpq_extract.py <dir containing mpyq.py> <out_dir> <archive.mpq>...  (mpyq 0.2.5 from PyPI; this adds encrypted-file support)
import sys, os, struct, zlib, bz2
sys.path.insert(0, sys.argv[1]); out=sys.argv[2]
import mpyq
F_COMPRESS=0x200; F_IMPLODE=0x100; F_ENCRYPTED=0x10000; F_FIX_KEY=0x20000; F_SINGLE=0x1000000; F_EXISTS=0x80000000
def decompress(data):
    t=data[0]
    if t==0: return data[1:]
    if t==2: return zlib.decompress(data[1:], 15)
    if t==16: return bz2.decompress(data[1:])
    raise RuntimeError('unsupported compression 0x%02x' % t)
def dec(self, data, key):
    n=len(data)//4*4
    return self._decrypt(data[:n], key) + data[n:]
def read_file_enc(self, filename):
    if isinstance(filename,str): filename=filename.encode()
    he=self.get_hash_table_entry(filename)
    if he is None: return None
    block=self.block_table[he.block_table_index]
    if block.size==0 or not (block.flags & F_EXISTS): return None
    if block.flags & F_IMPLODE: raise RuntimeError('pkware implode not supported')
    self.file.seek(block.offset+self.header['offset']); data=self.file.read(block.archived_size)
    key=None
    if block.flags & F_ENCRYPTED:
        key=self._hash(filename.split(b'\\')[-1].decode(), 'TABLE')
        if block.flags & F_FIX_KEY: key=((key+block.offset)^block.size)&0xFFFFFFFF
    ss=512<<self.header['sector_size_shift']
    if block.flags & F_SINGLE:
        c=dec(self,data,key) if key is not None else data
        if (block.flags & F_COMPRESS) and block.size>block.archived_size: c=decompress(c)
        return c[:block.size]
    nsec=(block.size+ss-1)//ss
    offs=data[:4*(nsec+1)]
    if key is not None: offs=self._decrypt(offs,(key-1)&0xFFFFFFFF)
    pos=struct.unpack('<%dI'%(nsec+1), offs)
    o=b''
    for i in range(nsec):
        c=data[pos[i]:pos[i+1]]
        if key is not None: c=dec(self,c,(key+i)&0xFFFFFFFF)
        expected=min(ss, block.size-len(o))
        if (block.flags & F_COMPRESS) and len(c)<expected: c=decompress(c)
        o+=c
    return o[:block.size]
for p in sys.argv[3:]:
    f=os.path.basename(p)
    try:
        a=mpyq.MPQArchive(p, listfile=False)
        lf=read_file_enc(a, b'(listfile)'); files=lf.splitlines() if lf else []
        hits=[x for x in files if x.lower().startswith(b'interface\\framexml\\') and (b'mail' in x.lower() or x.lower().endswith(b'framexml.toc'))]
        print(f, 'files=%d'%len(files), 'hits:', [h.decode(errors='replace') for h in hits])
        open(os.path.join(out, f+'__listfile.txt'),'wb').write(lf or b'')
        for h in hits:
            try:
                d=read_file_enc(a,h); name=f+'__'+h.decode().split('\\')[-1]
                open(os.path.join(out,name),'wb').write(d or b''); print('   extracted', name, len(d or b''))
            except Exception as e: print('   extract ERR', h, type(e).__name__, str(e)[:120])
    except Exception as e:
        print(f, 'ERR', type(e).__name__, str(e)[:160])
