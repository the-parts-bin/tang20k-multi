import re,collections
dis=open('fw.dis').read().splitlines()
ins=[]
for ln in dis:
    m=re.match(r'\s*([0-9a-f]+):\s+([0-9a-f]+)\s+(\S+)\s*(.*)',ln)
    if m: ins.append((int(m.group(1),16),m.group(3),m.group(4)))
calls=collections.defaultdict(set); targets=set()
for pc,op,a in ins:
    if op in('jal',) :
        t=re.search(r'(?:^|,)\s*(0x[0-9a-f]+|[0-9a-f]{8})',a)
        mm=re.findall(r'(?:0x)?([0-9a-f]{8})',a)
        if mm: t=int(mm[-1],16); targets.add(t); calls[pc].add(t)
import json
json.dump(sorted(targets),open('func_targets.json','w'))
lo,hi=[int(x,16) for x in __import__('sys').argv[1:3]]
for t in sorted(targets):
    if lo<=t<hi:
        callers=[hex(pc) for pc,ts in calls.items() if t in ts]
        print(hex(t),'callers:',len(callers),' '.join(callers[:8]))
