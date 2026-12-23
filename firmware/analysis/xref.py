import re, sys, collections
BASE=0xa0000000
fw=open('fw_a0000000.bin','rb').read()
dis=open('fw.dis').read().splitlines()
# strings
strs={}
for m in re.finditer(rb'[\t\n\r -~]{4,}\x00', fw):
    strs[BASE+m.start()]=m.group()[:-1].decode('latin1')
# resolve lui+addi/ lui+ld pairs per register, and auipc-annotated '# 0x...'
refs=collections.defaultdict(list)
lui={}
for ln in dis:
    m=re.match(r'\s*([0-9a-f]+):\s+[0-9a-f]+\s+(\S+)\s*(.*)',ln)
    if not m: continue
    pc=int(m.group(1),16); op=m.group(2); args=m.group(3)
    c=re.search(r'# (0x[0-9a-f]+)',args)
    if c: refs[int(c.group(1),16)].append(pc)
    a=[x.strip() for x in args.split('#')[0].split(',')]
    if op in('lui','c.lui') and len(a)==2:
        lui[a[0]]=(int(a[1],16)<<12)&0xffffffff
    elif op=='addi' and len(a)==3 and a[1] in lui:
        v=(lui[a[1]]+int(a[2],0))&0xffffffff
        refs[v].append(pc)
        if a[0]!=a[1]: pass
open('refs.txt','w').write('\n'.join(f'{k:08x} '+' '.join(f'{p:08x}' for p in v) for k,v in sorted(refs.items())))
for addr,s in sorted(strs.items()):
    r=refs.get(addr,[])
    print(f'{addr:08x} [{" ".join(f"{p:x}" for p in r[:6])}] {s[:90]!r}')
