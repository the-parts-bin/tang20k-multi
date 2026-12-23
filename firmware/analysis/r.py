import sys,re
lo,hi=int(sys.argv[1],16),int(sys.argv[2],16)
for ln in open('fw.dis'):
    m=re.match(r'\s*([0-9a-f]+):\s+[0-9a-f]+\s+(.*)',ln)
    if m and lo<=int(m.group(1),16)<hi: print(m.group(1)[3:]+' '+m.group(2).replace('\t',' '))
