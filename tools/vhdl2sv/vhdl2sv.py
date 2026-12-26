#!/usr/bin/env python3
"""VHDL (synthesisable subset) -> readable SystemVerilog, comments kept.
   vhdl2sv.py OUTDIR file.vhd...   (files in dependency order; '-x name' suppresses output of a file)"""
import re, sys, os
from collections import namedtuple

SVKW = set("""always assign automatic begin bit break byte case class const context continue cover default
design disable do edge else end endcase enum event export extends final for force forever fork function generate genvar
if iff import initial inout input inside int integer interface join local localparam logic longint module new null
output package packed parameter posedge priority program property protected pure rand ref reg release repeat return
sequence shortint signed small large solve static string struct super supply0 supply1 table tagged task this time
type typedef union unique unsigned var virtual void wait wand while wire with within wor""".split())
warns = []
def warn(line, msg): warns.append(f"{CUR}:{line}: {msg}")
CUR = ''

# ---------------------------------------------------------------- lexer
T = namedtuple('T', 'k v line')
TOK = re.compile(r'''(?P<ws>\s+)|(?P<com>--[^\n]*)|(?P<bits>[xXbB]"[0-9a-fA-F_\-]*")|(?P<str>"(?:[^"\n]|"")*")
 |(?P<num>\d+\#[0-9a-fA-F]+\#|\d[\d_]*(?:\.\d+)?)|(?P<id>[A-Za-z]\w*)|(?P<op><=|=>|:=|/=|>=|\*\*|<>|[-+*/&|()<>=:;,.'])''', re.X)
def lex(src):
    toks, coms, i, line = [], [], 0, 1
    code_lines = set()
    while i < len(src):
        c = src[i]
        if c == "'" and i+2 < len(src) and src[i+2] == "'" and not (toks and (toks[-1].k == 'id' or toks[-1].v == ')') and src[i+1] == '('):
            toks.append(T('char', src[i+1], line)); code_lines.add(line); i += 3; continue
        m = TOK.match(src, i)
        if not m: raise SyntaxError(f"{CUR}:{line}: bad char {src[i:i+10]!r}")
        k, v = m.lastgroup, m.group()
        if k == 'com': coms.append([line, v[2:].rstrip(), line in code_lines])
        elif k != 'ws': toks.append(T(k, v, line)); code_lines.add(line)
        line += v.count('\n'); i = m.end()
    toks.append(T('eof', '', line+1))
    return toks, coms

# ---------------------------------------------------------------- types
class Ty:
    def __init__(s, k, **a): s.k = k; s.sgn = False; s.name = None; s.__dict__.update(a)
BIT, BOOL = Ty('bit'), Ty('bool')
INT = Ty('int', lo=None, hi=None)
STR = Ty('str')
def vec(w, sgn=False): return Ty('vec', hi=E(str(w-1), INT, 100, w-1) if isinstance(w, int) else w, lo=E('0', INT, 100, 0), down=True, sgn=sgn, w=w if isinstance(w, int) else None)
class E:                       # an emitted expression
    def __init__(s, t, ty, p=100, val=None, bits=None): s.t = t; s.ty = ty; s.p = p; s.val = val; s.bits = bits
def par(e, p): return e.t if e.p >= p else '(' + e.t + ')'
def width(ty):
    if ty.k == 'bit' or ty.k == 'bool': return 1
    if ty.k == 'vec': return ty.w
    if ty.k == 'int' and ty.hi is not None and ty.lo is not None and ty.lo >= 0: return max(1, ty.hi.bit_length())
    if ty.k == 'enum': return max(1, (len(ty.lits)-1).bit_length())
    if ty.k == 'arr':
        n = ty.hi.val, ty.lo.val
        w = width(ty.el)
        return None if None in n or w is None else (abs(n[0]-n[1])+1)*w
    if ty.k == 'rec':
        ws = [width(f[1]) for f in ty.fields]
        return None if None in ws else sum(ws)
    return None
def rng(ty):
    if ty.k == 'vec':
        return f"[{ty.hi.t}:{ty.lo.t}]"
def decl(ty, name, packed=False, port=False):
    """'logic [7:0] name [0:3]'"""
    if ty.k in ('bit', 'bool'): return f"logic {name}"
    if ty.k == 'vec': return f"logic {'signed ' if ty.sgn else ''}{rng(ty)} {name}"
    if ty.k == 'int':
        w = width(ty)
        if w is None: return f"int {name}"
        return f"logic [{w-1}:0] {name}" if w > 1 else f"logic {name}"
    if ty.k == 'enum': return f"{ty.name} {name}"
    if ty.k == 'rec': return f"{ty.name} {name}"
    if ty.k == 'arr':
        d = f"[{ty.hi.t}:{ty.lo.t}]" if ty.down else f"[{ty.lo.t}:{ty.hi.t}]"
        if packed:
            s = decl(ty.el, '\0', True)
            base, rest = s.split('\0')
            m = re.match(r'(logic(?: signed)?) ?(.*)$', base.strip())
            if m: return f"{m[1]} {d}{m[2]} {name}{rest}"
            return f"{base.strip()} {d} {name}"
        return decl(ty.el, name + f" {d}")
    raise Exception(ty.k)

class Scope:
    def __init__(s, up=None): s.d = {}; s.up = up
    def get(s, n):
        n = n.lower(); c = s
        while c:
            if n in c.d: return c.d[n]
            c = c.up
    def put(s, n, sym): s.d[n.lower()] = sym
class Sym:
    def __init__(s, kind, name, ty=None, **a): s.kind = kind; s.name = name; s.ty = ty; s.val = None; s.target = None; s.__dict__.update(a)
def svname(n): return n + '_' if n in SVKW else n

ENT, PKG = {}, {}

# ---------------------------------------------------------------- parser
class P:
    def __init__(s, toks): s.t = toks; s.i = 0
    def pk(s, o=0): return s.t[min(s.i+o, len(s.t)-1)]
    def v(s, o=0): return s.pk(o).v.lower() if s.pk(o).k in ('id', 'op') else s.pk(o).k
    def nx(s): s.i += 1; return s.t[s.i-1]
    def at(s, *v): return s.v() in v
    def ac(s, *v):
        if s.v() in v: return s.nx()
    def ex(s, *v):
        if s.v() not in v: raise SyntaxError(f"{CUR}:{s.pk().line}: expected {v}, got {s.pk().v!r}")
        return s.nx()
    def id(s):
        t = s.nx()
        if t.k != 'id': raise SyntaxError(f"{CUR}:{t.line}: expected id, got {t.v!r}")
        return t.v
    # expressions
    def expr(s):
        l = s.rel()
        while s.at('and', 'or', 'xor', 'nand', 'nor', 'xnor'):
            o = s.nx(); l = ('bin', o.v.lower(), l, s.rel(), o.line)
        return l
    def rel(s):
        l = s.sh()
        if s.at('=', '/=', '<', '<=', '>', '>='):
            o = s.nx(); l = ('bin', o.v, l, s.sh(), o.line)
        return l
    def sh(s):
        l = s.add()
        if s.at('sll', 'srl', 'sla', 'sra', 'rol', 'ror'):
            o = s.nx(); l = ('bin', o.v.lower(), l, s.add(), o.line)
        return l
    def add(s):
        if s.at('-', '+'):
            o = s.nx(); l = ('un', o.v, s.mul(), o.line)
        else: l = s.mul()
        while s.at('+', '-', '&'):
            o = s.nx(); l = ('bin', o.v, l, s.mul(), o.line)
        return l
    def mul(s):
        l = s.fac()
        while s.at('*', '/', 'mod', 'rem'):
            o = s.nx(); l = ('bin', o.v.lower(), l, s.fac(), o.line)
        return l
    def fac(s):
        if s.at('not', 'abs'):
            o = s.nx(); return ('un', o.v.lower(), s.fac(), o.line)
        l = s.prim()
        if s.at('**'):
            o = s.nx(); l = ('bin', '**', l, s.prim(), o.line)
        return l
    def rngx(s):
        """expr or range"""
        a = s.expr()
        if s.at('downto', 'to'):
            d = s.nx().v.lower(); return ('range', a, d, s.expr())
        return a
    def prim(s):
        t = s.pk()
        if t.k == 'num':
            s.nx()
            if '#' in t.v: b, d = t.v.rstrip('#').split('#'); return ('int', int(d, int(b)), t.v)
            return ('int', int(t.v.replace('_', '')), t.v)
        if t.k == 'char': s.nx(); return ('char', t.v)
        if t.k == 'bits': s.nx(); return ('bits', t.v[2:-1].replace('_', ''), t.v[0].lower(), t.line)
        if t.k == 'str': s.nx(); return ('str', t.v[1:-1], t.line)
        if t.v == '(':
            s.nx(); items = []; named = False
            while True:
                a = s.rngx()
                ch = [a]
                while s.ac('|'): ch.append(s.rngx())
                if s.ac('=>'): items.append((ch, s.expr())); named = True
                else: items.append((None, a))
                if not s.ac(','): break
            s.ex(')')
            e = items[0][1] if len(items) == 1 and not named else ('agg', items, t.line)
            return s.post(e if e[0] == 'agg' else ('par', e))
        if t.k == 'id':
            s.nx()
            if t.v.lower() == 'others': return ('others',)
            return s.post(('id', t.v, t.line))
        raise SyntaxError(f"{CUR}:{t.line}: expression, got {t.v!r}")
    def post(s, e):
        while True:
            if s.at('(') and e[0] in ('id', 'call', 'fld', 'attr'):
                ln = s.nx().line; a = []
                while True:
                    x = s.rngx()
                    if s.ac('=>'): x = ('named', x, s.expr())
                    a.append(x)
                    if not s.ac(','): break
                s.ex(')'); e = ('call', e, a, ln)
            elif s.at('.'): s.nx(); e = ('fld', e, s.id())
            elif s.at("'"):
                s.nx()
                if s.at('('): e = s.prim(); continue
                e = ('attr', e, s.id().lower())
            else: return e
    # statements
    def seq(s, *stop):
        r = []
        while not s.at(*stop): r.append(s.stmt())
        return r
    def stmt(s):
        l0 = s.pk().line
        if s.pk().k == 'id' and s.v(1) == ':' and s.v(2) in ('for', 'while', 'loop', 'if', 'case'): s.nx(); s.nx()
        def mk(k, **a): return dict(k=k, l0=l0, l1=s.t[s.i-1].line, **a)
        if s.ac('if'):
            br = [(s.expr(), None, l0)]; s.ex('then'); br[0] = (br[0][0], s.seq('elsif', 'else', 'end'), l0, s.pk().line); els = None; el = None
            while True:
                ln = s.pk().line
                if s.ac('elsif'):
                    c = s.expr(); s.ex('then'); b = s.seq('elsif', 'else', 'end'); br.append((c, b, ln, s.pk().line))
                elif s.ac('else'): el = ln; els = s.seq('end')
                else: break
            le = s.ex('end').line; s.ex('if'); s.ac(*[s.v()]) if not s.at(';') else None; s.ex(';')
            return mk('if', br=br, els=els, el=el, le=le)
        if s.ac('case'):
            e = s.expr(); s.ex('is'); alts = []
            while s.at('when'):
                ln = s.nx().line; ch = [s.rngx()]
                while s.ac('|'): ch.append(s.rngx())
                la = s.ex('=>').line; b = s.seq('when', 'end'); alts.append((ch, b, ln, la))
            le = s.ex('end').line; s.ex('case'); s.ex(';')
            return mk('case', e=e, alts=alts, le=le)
        if s.ac('null'): s.ex(';'); return mk('null')
        if s.ac('for'):
            v = s.id(); s.ex('in'); r = s.rngx(); s.ex('loop'); b = s.seq('end'); le = s.nx().line; s.ex('loop')
            if not s.at(';'): s.nx()
            s.ex(';'); return mk('for', v=v, r=r, b=b, le=le)
        if s.at('exit', 'next', 'return'):
            k = s.nx().v.lower(); c = None; e = None
            if k == 'return': e = None if s.at(';') else s.expr()
            elif s.ac('when'): c = s.expr()
            s.ex(';'); return mk(k, c=c, e=e)
        if s.at('assert', 'report', 'wait'):
            warn(l0, 'dropped ' + s.v())
            while not s.at(';'): s.nx()
            s.nx(); return mk('null')
        t = s.prim()
        if s.at('<=', ':='):
            o = s.nx().v; w = s.wave(); s.ex(';')
            return mk('asg', t=t, op=o, w=w)
        s.ex(';'); return mk('call', e=t)
    def wave(s):
        """[(expr, cond|None)...]"""
        r = []
        while True:
            e = s.expr()
            if s.ac('after'): s.expr(); s.nx() if s.pk().k == 'id' else None
            if s.ac('when'):
                c = s.expr(); r.append((e, c))
                if s.ac('else'): continue
                return r
            r.append((e, None)); return r
    # declarations
    def subtype(s):
        n = s.id()
        while s.ac('.'): n = s.id()
        a = None
        if s.at('range'): s.nx(); a = ('irange', s.rngx())
        elif s.at('('):
            s.nx(); a = ('idx', [s.rngx()])
            while s.ac(','): a[1].append(s.rngx())
            s.ex(')')
            if s.at('('): s.nx(); a = ('idx2', a[1], s.rngx()); s.ex(')')
        return (n, a)
    def iface(s):
        """( a, b : in type := x; ... )"""
        r = []; s.ex('(')
        while not s.at(')'):
            l0 = s.pk().line; k = s.ac('signal', 'constant', 'variable'); ns = [s.id()]
            while s.ac(','): ns.append(s.id())
            s.ex(':'); d = s.ac('in', 'out', 'inout', 'buffer'); ty = s.subtype(); df = s.expr() if s.ac(':=') else None
            r.append((ns, d.v.lower() if d else 'in', ty, df, l0, s.t[s.i-1].line))
            if not s.ac(';'): break
        s.ex(')'); return r
    def decls(s, *stop):
        r = []
        while not s.at(*stop):
            l0 = s.pk().line
            def mk(k, **a): r.append(dict(k=k, l0=l0, l1=s.t[s.i-1].line, **a))
            if s.at('signal', 'constant', 'variable', 'shared', 'file'):
                k = s.nx().v.lower()
                if k == 'shared': k = s.nx().v.lower()
                ns = [s.id()]
                while s.ac(','): ns.append(s.id())
                s.ex(':'); ty = s.subtype(); iv = s.expr() if s.ac(':=') else None; s.ex(';')
                mk(k, ns=ns, ty=ty, iv=iv)
            elif s.ac('type'):
                n = s.id(); s.ex('is')
                if s.ac('('):
                    ll = [s.pk().line]; ls = [s.id()]
                    while s.ac(','): ll.append(s.pk().line); ls.append(s.id())
                    s.ex(')'); s.ex(';'); mk('enum', n=n, ls=ls, ll=ll)
                elif s.ac('array'):
                    s.ex('('); ix = [s.rngx() if s.v(1) != 'range' else (s.nx(), s.nx(), s.nx())[0]]
                    while s.ac(','): ix.append(s.rngx())
                    s.ex(')'); s.ex('of'); el = s.subtype(); s.ex(';'); mk('array', n=n, ix=ix, el=el)
                elif s.ac('record'):
                    fs = []
                    while not s.at('end'):
                        fl = s.pk().line; ns = [s.id()]
                        while s.ac(','): ns.append(s.id())
                        s.ex(':'); ty = s.subtype(); s.ex(';'); fs.append((ns, ty, fl))
                    s.nx(); s.ex('record')
                    if not s.at(';'): s.nx()
                    s.ex(';'); mk('record', n=n, fs=fs)
                else: raise SyntaxError(f"{CUR}:{l0}: type {n}")
            elif s.ac('subtype'): n = s.id(); s.ex('is'); ty = s.subtype(); s.ex(';'); mk('subtype', n=n, ty=ty)
            elif s.ac('alias'): n = s.id(); s.ex(':'); ty = s.subtype(); s.ex('is'); e = s.expr(); s.ex(';'); mk('alias', n=n, ty=ty, e=e)
            elif s.ac('attribute'):
                while not s.at(';'): s.nx()
                s.nx()
            elif s.ac('component'):
                n = s.id(); s.ac('is'); g = p = []
                if s.ac('generic'): g = s.iface(); s.ex(';')
                if s.ac('port'): p = s.iface(); s.ex(';')
                s.ex('end'); s.ex('component')
                if not s.at(';'): s.nx()
                s.ex(';'); COMP.setdefault(n.lower(), dict(name=n, g=g, p=p))
            elif s.at('function', 'procedure', 'pure', 'impure'):
                if s.at('pure', 'impure'): s.nx()
                k = s.nx().v.lower(); n = s.id(); ps = s.iface() if s.at('(') else []
                rt = None
                if k == 'function': s.ex('return'); rt = s.subtype()
                if s.ac(';'): continue
                s.ex('is'); ds = s.decls('begin'); s.nx(); b = s.seq('end'); s.nx(); s.ac('function', 'procedure')
                if not s.at(';'): s.nx()
                s.ex(';'); mk('func', n=n, ps=ps, rt=rt, ds=ds, b=b)
            elif s.ac('use'):
                while not s.at(';'): s.nx()
                s.nx()
            else: raise SyntaxError(f"{CUR}:{l0}: declaration {s.pk().v!r}")
        return r
    def conc(s, *stop):
        r = []
        while not s.at(*stop):
            l0 = s.pk().line; lab = None
            if s.v(1) == ':': lab = s.id(); s.nx()
            def mk(k, **a): r.append(dict(k=k, lab=lab, l0=l0, l1=s.t[s.i-1].line, **a))
            if s.at('process'):
                s.nx(); sl = None
                if s.ac('('):
                    d = 1
                    while d: d += {'(': 1, ')': -1}.get(s.nx().v, 0)
                s.ac('is'); ds = s.decls('begin'); lb = s.nx().line; b = s.seq('end'); le = s.nx().line; s.ex('process')
                if not s.at(';'): s.nx()
                s.ex(';'); mk('process', ds=ds, b=b, lb=lb, le=le)
            elif s.at('for'):
                s.nx(); v = s.id(); s.ex('in'); rg = s.rngx(); s.ex('generate'); s.ac('begin'); b = s.conc('end'); le = s.nx().line; s.ex('generate')
                if not s.at(';'): s.nx()
                s.ex(';'); mk('forgen', v=v, r=rg, b=b, le=le)
            elif s.at('if'):
                s.nx(); c = s.expr(); s.ex('generate'); s.ac('begin'); b = s.conc('end', 'else'); els = None
                if s.ac('else'): s.ex('generate'); els = s.conc('end')
                le = s.nx().line; s.ex('generate')
                if not s.at(';'): s.nx()
                s.ex(';'); mk('ifgen', c=c, b=b, els=els, le=le)
            elif s.ac('with'):
                e = s.expr(); s.ex('select'); t = s.prim(); s.ex('<='); alts = []
                while True:
                    ln = s.pk().line; x = s.expr(); s.ex('when'); ch = [s.rngx()]
                    while s.ac('|'): ch.append(s.rngx())
                    alts.append((ch, x, ln))
                    if not s.ac(','): break
                s.ex(';'); mk('with', e=e, t=t, alts=alts)
            elif s.at('assert'):
                while not s.at(';'): s.nx()
                s.nx()
            elif lab and (s.at('entity', 'component') or s.v(1) in ('port', 'generic', '.')):
                s.ac('entity', 'component'); n = s.id()
                while s.ac('.'): n = s.id()
                if s.ac('('): s.id(); s.ex(')')
                g = p = []
                if s.ac('generic'): s.ex('map'); g = s.amap()
                if s.ac('port'): s.ex('map'); p = s.amap()
                s.ex(';'); mk('inst', n=n, g=g, p=p)
            else:
                t = s.prim(); s.ex('<='); w = s.wave(); s.ex(';'); mk('asg', t=t, op='<=', w=w)
        return r
    def amap(s):
        s.ex('('); r = []
        while not s.at(')'):
            ln = s.pk().line; a = s.expr(); b = None
            if s.ac('=>'): b = s.expr()
            r.append((a if b is not None else None, b if b is not None else a, ln))
            if not s.ac(','): break
        s.ex(')'); return r

COMP = {}
# ---------------------------------------------------------------- emitter
class Em:
    def __init__(s, coms):
        s.out = []; s.coms = coms; s.ci = 0; s.ind = 0; s.sc = Scope(); s.lastsrc = None; s.targets = {}; s.uses = set(); s.lv = False; s.expandalias = False
    # output with comments
    def flush(s, line):
        while s.ci < len(s.coms) and s.coms[s.ci][0] < line:
            l, t, tr = s.coms[s.ci]; s.ci += 1
            if tr and s.out and s.lastline == l and '//' not in s.out[-1]: s.out[-1] += '  //' + t
            else: s.blank(l); s.out.append(('\t'*s.ind + '//' + t).rstrip()); s.lastline = l
    lastline = None
    def blank(s, l):
        if s.lastline is not None and l - s.lastline > 1 and s.out and s.out[-1] != '' and s.srcblank(l): s.out.append('')
    def srcblank(s, l): return l-2 < len(s.src) and l >= 2 and not s.src[l-2].strip()
    def wrap(s, x):
        """break long lines at || && & | ,"""
        if len(x) < 130 or '\n' in x or x.startswith('//'): return x
        r = []; cur = ''
        for q in re.split(r'(?<= \|\|) |(?<= &&) |(?<=,) |(?<= \|) |(?<= \^) ', x):
            if cur and len(cur) + len(q) > 110: r.append(cur); cur = q
            else: cur = cur + ' ' + q if cur else q
        return '\n\t'.join(r + [cur])
    def w(s, txt, l0=None, l1=None):
        txt = s.wrap(txt)
        if l0: s.flush(l0); s.blank(l0)
        for x in txt.split('\n'): s.out.append('\t'*s.ind + x if x else '')
        if l1 or l0:
            s.lastline = l1 or l0
            # trailing comment on that line
            if s.ci < len(s.coms) and s.coms[s.ci][0] == s.lastline and s.coms[s.ci][2]:
                s.out[-1] += '  //' + s.coms[s.ci][1]; s.ci += 1
    # ---- types
    def ty(s, st, line=0):
        n, a = st; l = n.lower()
        if l in ('std_logic', 'std_ulogic', 'bit'): return BIT
        if l == 'boolean': return BOOL
        if l == 'string': return STR
        if l in ('std_logic_vector', 'std_ulogic_vector', 'unsigned', 'signed', 'bit_vector'):
            if a is None: return Ty('vec', hi=None, lo=None, down=True, w=None, sgn=l == 'signed')
            r = a[1][0]
            if r[0] == 'attr':
                b = s.e(r[1]).ty; r = None; hi, lo, d = b.hi, b.lo, b.down
            else: hi, lo, d = s.e(r[1]), s.e(r[3]), r[2] == 'downto'
            v = abs(hi.val-lo.val)+1 if hi.val is not None and lo.val is not None else None
            return Ty('vec', hi=hi, lo=lo, down=d, w=v, sgn=l == 'signed')
        if l in ('integer', 'natural', 'positive'):
            if a and a[0] == 'irange': return Ty('int', lo=s.e(a[1][1]).val, hi=s.e(a[1][3]).val)
            return INT
        y = s.sc.get(n)
        if not y or y.kind != 'type': raise Exception(f"{CUR}:{line}: unknown type {n}")
        if a and a[0] == 'idx' and y.ty.k == 'arr':
            r = a[1][0]; t = Ty('arr', lo=s.e(r[1]), hi=s.e(r[3]), down=False, el=y.ty.el)
            if r[2] == 'downto': t.lo, t.hi, t.down = t.hi, t.lo, True
            return t
        return y.ty
    # ---- expressions
    def lit(s, v, ty):
        w = width(ty)
        if ty.k == 'vec' and w is None and ty.hi is not None and v >= 0:
            return f"'0" if v == 0 else str(v)
        if w is None or v < 0 or v.bit_length() > w: return str(v)
        return f"{w}'{'s' if ty.sgn else ''}d{v}"
    def bits(s, b):
        if set(b) <= {'0', '1'}:
            if len(b) > 8 and set(b) == {'0'}: return f"{len(b)}'d0"
            return f"{len(b)}'b{b}" if len(b) <= 4 else f"{len(b)}'b" + re.sub(r'(?<=.)(?=(.{4})+$)', '_', b)
        if set(b) <= {'-', 'X', 'x'}: return f"{len(b)}'bx" if len(b) > 1 else "1'bx"
        return f"{len(b)}'b" + b.replace('-', 'x').replace('Z', 'z')
    def bitsE(s, b): return E(s.bits(b), vec(len(b)), 100, None, b)
    def sized(s, e, ty):
        """int expression as an operand of width ty"""
        if e.ty.k != 'int': return e
        if e.val is not None: return E(s.lit(e.val, ty), ty, 100, e.val)
        w = width(ty)
        ws = str(w) if w is not None else s.wtext(ty)
        return E(f"{ws}'({e.t})" if re.fullmatch(r'\w+', ws) else f"({ws})'({e.t})", ty, 100)
    def wtext(s, ty):
        w = width(ty)
        if w is not None: return str(w)
        if ty.lo.val == 0:
            m = re.fullmatch(r'(.*\S)\s*-\s*1', ty.hi.t)
            if m and '(' not in m[1]: return m[1].strip()
            return ty.hi.t + '+1'
        return f"{ty.hi.t}-{ty.lo.t}+1"
    def boolish(s, e):
        return e
    def cond(s, a): return s.e(a, BOOL)
    def e(s, a, h=None):
        k = a[0]
        if k == 'par':
            x = s.e(a[1], h); return x
        if k == 'int': return E(str(a[1]), INT, 100, a[1])
        if k == 'char':
            c = a[1]; return E({'0': "1'b0", '1': "1'b1", '-': "1'bx", 'Z': "1'bz", 'X': "1'bx"}[c], BIT, 100, None, c)
        if k == 'bits':
            if a[2] == 'x':
                w = len(a[1])*4
                if '-' in a[1]: return E(f"{w}'bx", vec(w))
                return E(f"{w}'h{a[1]}", vec(w), 100, None, bin(int(a[1], 16))[2:].zfill(w) if a[1] else '')
            return s.bitsE(a[1])
        if k == 'str':
            if h is STR or not re.fullmatch(r'[01XZ_\-]+', a[1]): return E('"'+a[1]+'"', STR)
            return s.bitsE(a[1].replace('_', ''))
        if k == 'id':
            y = s.sc.get(a[1])
            if not y:
                if a[1].lower() == 'true': return E("1'b1", BOOL)
                if a[1].lower() == 'false': return E("1'b0", BOOL)
                if a[1].lower() == 'open': return E('', BIT)
                raise Exception(f"{CUR}:{a[2]}: unknown name {a[1]}")
            if y.kind == 'alias':
                if s.lv: return s.e(y.expr)
                return E(y.name, y.ty)
            if y.kind == 'func': return E(y.name + '()', y.ty)
            s.reads.add(y.name) if not s.lv else None
            return E(y.name, y.ty, 100, y.val)
        if k == 'fld':
            if a[1][0] == 'id':
                y = s.sc.get(a[1][1])
                if y and y.kind == 'constant' and getattr(y, 'fv', None):
                    v = y.fv.get(a[2].lower())
                    if v and v.val is not None: return E(str(v.val), INT, 100, v.val)
            b = s.e(a[1])
            for n, t in b.ty.fields:
                if n.lower() == a[2].lower(): return E(f"{b.t}.{n}", t)
            raise Exception(f"{CUR}: field {a[2]} of {b.t}")
        if k == 'attr': return s.attr(a)
        if k == 'agg': return s.agg(a, h)
        if k == 'un': return s.un(a, h)
        if k == 'bin': return s.bin(a, h)
        if k == 'call': return s.call(a, h)
        raise Exception(f"{CUR}: expr {a}")
    def attr(s, a):
        n = a[2]; b = s.e(a[1]); t = b.ty
        if t.k not in ('vec', 'arr'): raise Exception(f"{CUR}: attr {a}")
        if n == 'length': return E(s.wtext(t) if t.k == 'vec' else f"{t.hi.val-t.lo.val+1}", INT, 60, t.w if t.k == 'vec' else t.hi.val-t.lo.val+1)
        if n in ('high', 'left') and t.k == 'vec': return E(t.hi.t, INT, 60, t.hi.val)
        if n in ('low', 'right') and t.k == 'vec': return E(t.lo.t, INT, 60, t.lo.val)
        if n == 'high': return t.hi
        if n == 'low': return t.lo
        raise Exception(f"{CUR}: attr {n}")
    def agg(s, a, h):
        it = a[1]; ln = a[2]
        def isoth(c): return c and len(c) == 1 and c[0][0] == 'others'
        if h is None:
            # (7 downto 0 => x)
            if len(it) == 1 and it[0][0] and it[0][0][0][0] == 'range':
                r = it[0][0][0]; hi, lo = s.e(r[1]), s.e(r[3]); x = s.e(it[0][1])
                if hi.val is not None and lo.val is not None: n = abs(hi.val-lo.val)+1; return E(f"{{{n}{{{x.t}}}}}", vec(n))
                lo_ = '' if lo.val == 0 else '-'+par(lo, 71)
                return E(f"{{({hi.t}{lo_}+1){{{x.t}}}}}", Ty('vec', hi=hi, lo=lo, down=True, w=None))
            if all(c is None for c, x in it):
                xs = [s.e(x) for c, x in it]
                if all(width(x.ty) is not None for x in xs): return E('{' + ', '.join(x.t for x in xs) + '}', vec(sum(width(x.ty) for x in xs)))
            raise Exception(f"{CUR}:{ln}: aggregate without type")
        if h.k == 'vec' or (h.k in ('arr', 'rec') and s.inpacked(h)):
            if len(it) == 1 and isoth(it[0][0]):
                x = s.e(it[0][1], h.el if h.k == 'arr' else None)
                if x.t in ("'0", "'1"): return E(x.t, h)
                if x.bits in ('0', '1'): return E("'" + x.bits, h, 100, None, x.bits*h.w if h.k == 'vec' and h.w else None)
                if x.bits == '-': return E("'x", h)
                if h.k == 'vec': return E(f"{{{par(E(s.wtext(h),INT,100 if width(h) is not None else 60),100)}{{{x.t}}}}}", h)
            if h.k == 'vec' and h.w and h.lo.val is not None:
                bs = {}; oth = None
                pos = h.hi.val if h.down else h.lo.val
                for c, x in it:
                    x = s.e(x)
                    if isoth(c): oth = x; continue
                    for q in (c or [None]):
                        if q is None: bs[pos] = x; pos += -1 if h.down else 1
                        elif q[0] == 'range':
                            p, r = s.e(q[1]).val, s.e(q[3]).val
                            for i in range(min(p, r), max(p, r)+1): bs[i] = x
                        else: bs[s.e(q).val] = x
                idx = list(range(max(h.hi.val, h.lo.val), min(h.hi.val, h.lo.val)-1, -1))
                if not h.down: idx.reverse()
                xs = [bs.get(i, oth) for i in idx]
                if all(x.bits for x in xs): return s.bitsE(''.join(x.bits for x in xs))
                return E('{' + ', '.join(x.t for x in xs) + '}', h)
        if h.k == 'rec':
            r = []; i = 0; m = {}; oth = None
            for c, x in it:
                if isoth(c): oth = x; continue
                for q in (c or [None]):
                    if q is None: m[h.fields[i][0].lower()] = x; i += 1
                    else: m[q[1].lower()] = x
            for n, t in h.fields: r.append(s.fit(s.e(m.get(n.lower(), oth), t), t).t)
            if all(re.fullmatch(r"'0|\d+'[bdh]0+", x) for x in r): return E("'0", h)
            x = E("'{" + ', '.join(r) + '}', h); x.fv = {n.lower(): s.e(m.get(n.lower(), oth), t) for n, t in h.fields}; return x
        if h.k == 'arr':
            m = {}; oth = None; i = h.lo.val if not h.down else h.hi.val
            for c, x in it:
                if isoth(c): oth = s.fit(s.e(x, h.el), h.el); continue
                if c is None: m[i] = s.fit(s.e(x, h.el), h.el); i += -1 if h.down else 1
                else:
                    for q in c:
                        if q[0] == 'range':
                            p, r = s.e(q[1]).val, s.e(q[3]).val
                            for j in range(min(p, r), max(p, r)+1): m[j] = s.fit(s.e(x, h.el), h.el)
                        else: m[s.e(q).val] = s.fit(s.e(x, h.el), h.el)
            if not m: return E("'{default: " + oth.t + "}", h)
            idx = range(h.lo.val, h.hi.val+1)
            if h.down: idx = reversed(idx)
            xs = [m.get(i, oth).t for i in idx]
            if h.el.k not in ('bit', 'vec') or sum(map(len, xs)) > 90:
                per = 1 if len(xs[0]) > 24 else 8
                rows = [', '.join(xs[i:i+per]) for i in range(0, len(xs), per)]
                return E("'{\n\t" + ',\n\t'.join(rows) + "}", h)
            return E("'{" + ', '.join(xs) + '}', h)
        raise Exception(f"{CUR}:{ln}: aggregate for {h.k}")
    packedtypes = set()
    def inpacked(s, t): return getattr(t, 'packed', False)
    def un(s, a, h):
        o = a[1]; x = s.e(a[2], h)
        if o == 'not':
            if x.ty.k == 'bool': return E('!' + par(x, 90), BOOL, 90)
            return E('~' + par(x, 90), x.ty, 90)
        if o == '-':
            if x.val is not None: return E(str(-x.val), INT, 90, -x.val)
            return E('-' + par(x, 90), x.ty, 90)
        if o == '+': return x
        raise Exception(f"{CUR}:{a[3]}: unary {o}")
    def bin(s, a, h):
        o, ln = a[1], a[4]
        if o in ('and', 'or', 'xor', 'nand', 'nor', 'xnor'):
            l, r = s.e(a[2], h), s.e(a[3], h)
            if l.ty.k == 'bool' or r.ty.k == 'bool':
                sy, p = {'and': ('&&', 35), 'or': ('||', 30), 'xor': ('!=', 55), 'nand': ('&&', 35), 'nor': ('||', 30)}[o]
                t = f"{par(l, p if l.p != 30 or p == 30 else 31)} {sy} {par(r, p)}"
                if o == 'or':
                    t = f"{s.pand(l)} || {s.pand(r)}"
                return E(t, BOOL, p) if o[0] != 'n' else E(f"!({t})", BOOL, 90)
            if width(l.ty) != width(r.ty) and None not in (width(l.ty), width(r.ty)): warn(ln, f"widths {width(l.ty)} {o} {width(r.ty)}")
            sy, p = {'and': ('&', 50), 'nand': ('&', 50), 'or': ('|', 40), 'nor': ('|', 40), 'xor': ('^', 45), 'xnor': ('^', 45)}[o]
            f = lambda x: x.t if x.p > p and (x.p >= 90 or x.p < 30) or x.p == p else '(' + x.t + ')' if x.p < 90 else x.t
            t = f"{f(l)} {sy} {f(r)}"
            ty = l.ty if l.ty.k != 'int' else r.ty
            ty = Ty('vec', hi=ty.hi, lo=ty.lo, down=ty.down, w=ty.w, sgn=False) if ty.k == 'vec' else ty
            return E(t, ty, p) if o not in ('nand', 'nor', 'xnor') else E(f"~({t})", ty, 90)
        if o in ('=', '/=', '<', '<=', '>', '>='):
            l, r = a[2], a[3]
            l = s.e(l) if l[0] != 'agg' else None
            r = s.e(r, l.ty if l else None)
            if l is None: l = s.e(a[2], r.ty)
            if o in ('=', '/=') and r.ty.k == 'bit' and l.ty.k == 'bit' and r.bits in ('0', '1'):
                pos = (r.bits == '1') == (o == '=')
                return E(l.t, BOOL, l.p) if pos else E('!' + par(l, 90), BOOL, 90)
            if r.ty.k == 'bool' and r.t in ("1'b1", "1'b0"):
                return l if (r.t == "1'b1") == (o == '=') else E('!' + par(l, 90), BOOL, 90)
            sy = {'=': '==', '/=': '!='}.get(o, o); p = 55 if o in ('=', '/=') else 60
            if l.ty.k == 'int' and r.ty.k != 'int': l = s.sized(l, r.ty)
            if r.ty.k == 'int' and l.ty.k != 'int': r = s.sized(r, l.ty)
            wl, wr = width(l.ty), width(r.ty)
            if o in ('=', '/=') and l.ty.k == 'vec' and r.ty.k == 'vec' and None not in (wl, wr) and wl != wr: warn(ln, f"comparing widths {wl} {wr}")
            if l.ty.k == 'int' and '-' in l.t+r.t and o not in ('=', '/='): warn(ln, f"int compare with minus: {l.t} {sy} {r.t}")
            f = lambda x: x.t if x.p >= 65 else '(' + x.t + ')'
            return E(f"{f(l)} {sy} {f(r)}", BOOL, p)
        if o == '&':
            parts = []
            def fl(x):
                if x[0] == 'bin' and x[1] == '&': fl(x[2]); fl(x[3])
                else: parts.append(s.e(x))
            fl(a)
            if any(p.ty.k == 'str' for p in parts): return E('{' + ', '.join(p.t for p in parts) + '}', STR)
            ws = [width(p.ty) for p in parts]
            if all(p.bits for p in parts): return s.bitsE(''.join(p.bits for p in parts))
            sg = any(p.ty.sgn for p in parts)
            w = sum(ws) if None not in ws else None
            ty = vec(w) if w is not None else Ty('vec', hi=E('+'.join(s.wtext(p.ty) if p.ty.k == 'vec' else '1' for p in parts)+'-1', INT, 70), lo=E('0', INT, 100, 0), down=True, w=None)
            t = '{' + ', '.join(p.t for p in parts) + '}'
            if sg: ty.sgn = True; t = f"$signed({t})"
            return E(t, ty)
        if o in ('sll', 'srl', 'sla', 'sra'):
            l, r = s.e(a[2]), s.e(a[3]); sy = '<<' if o in ('sll', 'sla') else '>>>' if l.ty.sgn else '>>'
            return E(f"{par(l, 65)} {sy} {par(r, 66)}", l.ty, 65)
        if o in ('+', '-', '*', '/', 'mod', 'rem', '**'):
            l, r = s.e(a[2]), s.e(a[3])
            p = {'+': 70, '-': 70, '*': 80, '/': 80, 'mod': 80, 'rem': 80, '**': 85}[o]
            if l.ty.k == 'int' and r.ty.k == 'int':
                v = None
                if l.val is not None and r.val is not None:
                    v = {'+': lambda x, y: x+y, '-': lambda x, y: x-y, '*': lambda x, y: x*y, '/': lambda x, y: x//y if y else None, 'mod': lambda x, y: x % y if y else None, 'rem': lambda x, y: x % y if y else None, '**': lambda x, y: x**y}[o](l.val, r.val)
                if v is not None and re.fullmatch(r'[\d\s+*()/-]*', l.t + r.t): return E(str(v), INT, 100 if v >= 0 else 90, v)
                if l.val is None and r.val is None and not re.search(r"(?<![\w'])\d+\b(?!')", l.t + ' ' + r.t) and not s.isint(l) and not s.isint(r): l = E(f"32'({l.t})", INT)
                if o == '**' and l.val == 2: return E(f"1 << {par(r, 66)}", INT, 65, v)
                sy = {'mod': '%', 'rem': '%'}.get(o, o)
                hi = None
                return E(f"{par(l, p)} {sy} {par(r, p+1)}", INT, p, v)
            ty = l.ty if l.ty.k == 'vec' else r.ty
            if ty.k == 'bit': raise Exception(f"{CUR}:{ln}: bit arithmetic")
            sg = (l.ty.sgn or l.ty.k != 'vec') and (r.ty.sgn or r.ty.k != 'vec')
            wl, wr = width(l.ty) if l.ty.k == 'vec' else None, width(r.ty) if r.ty.k == 'vec' else None
            if o == '*':
                if l.ty.k == 'vec' and r.ty.k == 'vec': w = wl + wr
                else: w = 2*(wl or wr)
                c = lambda x: E(f"{w}'({x.t})", x.ty) if x.ty.k == 'vec' else s.sized(x, vec(w, sg))
                return E(f"{c(l).t} * {c(r).t}", vec(w, sg), p)
            if l.ty.k == 'vec' and r.ty.k == 'vec' and None not in (wl, wr) and wl != wr: ty = l.ty if wl > wr else r.ty
            ty = vec(ty.w, sg) if ty.w is not None else Ty('vec', hi=ty.hi, lo=ty.lo, down=True, w=None, sgn=sg)
            l, r = s.sized(l, ty), s.sized(r, ty)
            return E(f"{par(l, p)} {o} {par(r, p+1)}", ty, p)
        raise Exception(f"{CUR}:{ln}: op {o}")
    def pand(s, x): return x.t if x.p != 35 else '(' + x.t + ')'
    def isint(s, e):
        y = s.sc.get(e.t) if re.fullmatch(r'\w+', e.t) else None
        return bool(y and y.ty.k == 'int' and width(y.ty) is None) or e.t.startswith("32'(")
    CONV = {'std_logic_vector', 'unsigned', 'signed', 'std_ulogic_vector', 'to_stdlogicvector', 'to_bitvector', 'to_x01', 'to_unsigned', 'to_signed', 'conv_std_logic_vector', 'conv_unsigned', 'resize', 'to_integer', 'conv_integer', 'rising_edge', 'falling_edge', 'shift_left', 'shift_right', 'integer', 'natural', 'to_01', 'ext', 'sxt', 'is_x', 'std_logic', 'rotate_left', 'rotate_right', 'and_reduce', 'or_reduce', 'xor_reduce'}
    def call(s, a, h):
        b, args, ln = a[1], a[2], a[3]
        if b[0] == 'id':
            n = b[1].lower(); y = s.sc.get(n)
            if n in s.CONV and not (y and y.kind != 'type'): return s.conv(n, args, h, ln)
            if y and y.kind == 'func':
                r = []
                for i, x in enumerate(args):
                    if x[0] == 'named': i = [q[0].lower() for q in y.params].index(x[1][1].lower()); x = x[2]
                    r.append((i, s.fit(s.e(x, y.params[i][1]), y.params[i][1]).t))
                return E(f"{y.name}({', '.join(t for i, t in sorted(r))})", y.ty)
            if y and y.kind == 'type': return s.e(args[0], h)
        x = s.e(b); t = x.ty
        for q in args:
            if t.k not in ('vec', 'arr'): raise Exception(f"{CUR}:{ln}: index into {x.t} ({t.k})")
            if q[0] == 'attr' and q[2] == 'range':
                bt = s.e(q[1]).ty; q = ('range', ('E', bt.hi), 'downto', ('E', bt.lo))
                hi, lo, d = bt.hi, bt.lo, bt.down
            elif q[0] == 'range': 
                sl, s.lv = s.lv, False
                hi, lo, d = s.e(q[1]), s.e(q[3]), q[2] == 'downto'
                s.lv = sl
            if q[0] == 'range':
                if t.k == 'arr': raise Exception(f"{CUR}:{ln}: array slice")
                if hi.val is not None and lo.val is not None:
                    w = abs(hi.val-lo.val)+1
                    ty = vec(w, t.sgn)
                    tx = f"{x.t}[{hi.t}:{lo.t}]"
                else:
                    w = s.symw(hi.t, lo.t) if d else None
                    if w is None:
                        ty = Ty('vec', hi=E(f"{hi.t}-{par(lo,71)}", INT, 70), lo=E('0', INT, 100, 0), down=True, w=None, sgn=t.sgn); tx = f"{x.t}[{hi.t}:{lo.t}]"
                    else: ty = vec(w, t.sgn); tx = f"{x.t}[{lo.t} +: {w}]"
                if not t.down and d: warn(ln, f"direction of slice {tx}")
                x = E(tx if not t.sgn or s.lv else f"$signed({tx})", ty)
            else:
                sl, s.lv = s.lv, False
                i = s.e(q); s.lv = sl
                if i.val is not None and not re.fullmatch(r'\w+', i.t): i = E(str(i.val), INT)
                ty = BIT if t.k == 'vec' else t.el
                x = E(f"{x.t}[{i.t}]", ty)
            t = x.ty
        return x
    def symw(s, hi, lo):
        """constant width of [hi:lo]?"""
        ids = set(re.findall(r'[A-Za-z_]\w*', hi + ' ' + lo)); r = set()
        if not re.fullmatch(r"[\w\s+*()-]*", hi+lo): return None
        for k in (3, 7, 11):
            env = {n: k*(j+2)+j for j, n in enumerate(sorted(ids))}
            try: r.add(eval(hi, {}, env) - eval(lo, {}, env) + 1)
            except Exception: return None
        return r.pop() if len(r) == 1 else None
    def conv(s, n, args, h, ln):
        if n in ('unsigned', 'signed', 'std_logic_vector', 'std_ulogic_vector', 'to_stdlogicvector', 'to_01', 'to_bitvector', 'to_x01'):
            x = s.e(args[0], h)
            if x.ty.k == 'bit': return x
            sg = n == 'signed'
            if x.ty.k != 'vec': return x
            ty = Ty('vec', hi=x.ty.hi, lo=x.ty.lo, down=x.ty.down, w=x.ty.w, sgn=sg)
            if sg and not x.ty.sgn: return E(f"$signed({x.t})", ty)
            if x.ty.sgn and not sg and not re.fullmatch(r'\$signed\([^()]*\)', x.t) and not s.lv: return E(f"$unsigned({x.t})" if not re.fullmatch(r'\w+', x.t) else x.t, ty)
            if x.ty.sgn and not sg:
                m = re.fullmatch(r'\$signed\(([^()]*)\)', x.t); return E(m[1], ty) if m else E(f"$unsigned({x.t})" if not re.fullmatch(r'\w+', x.t) and not s.lv else x.t, ty)
            return E(x.t, ty, x.p, x.val, x.bits)
        if n in ('to_integer', 'conv_integer'):
            x = s.e(args[0])
            w = width(x.ty)
            return E(x.t, Ty('int', lo=0 if not x.ty.sgn else None, hi=(1 << w)-1 if w else None), x.p, int(x.bits, 2) if x.bits and set(x.bits) <= {'0', '1'} else None)
        if n in ('to_unsigned', 'to_signed', 'conv_std_logic_vector', 'conv_unsigned', 'resize', 'ext', 'sxt'):
            x = s.e(args[0]); w = s.e(args[1]); sg = n == 'to_signed' or (n == 'resize' and x.ty.sgn)
            ty = vec(w.val, sg) if w.val is not None else Ty('vec', hi=E(w.t + '-1', INT, 70), lo=E('0', INT, 100, 0), down=True, w=None, sgn=sg)
            if x.val is not None and x.ty.k == 'int' and w.val: return E(s.lit(x.val, ty), ty, 100, x.val)
            if n == 'sxt' and not x.ty.sgn: x = E(f"$signed({x.t})", x.ty)
            if width(x.ty) == w.val and w.val is not None and x.ty.k == 'vec': return E(x.t, ty, x.p)
            if sg and n == 'resize' and w.val is not None and w.val < (width(x.ty) or 0): warn(ln, 'signed resize to fewer bits')
            ws = str(w.val) if w.val is not None and re.fullmatch(r'\d+', w.t) else w.t
            return E(f"{ws}'({x.t})" if re.fullmatch(r'\w+', ws) else f"({ws})'({x.t})", ty)
        if n in ('shift_left', 'shift_right'):
            x = s.e(args[0]); r = s.e(args[1])
            o = '<<' if n == 'shift_left' else '>>>' if x.ty.sgn else '>>'
            return E(f"{par(x, 65)} {o} {par(r, 66)}", x.ty, 65)
        if n in ('integer', 'natural'): return s.e(args[0])
        if n in ('and_reduce', 'or_reduce', 'xor_reduce'):
            x = s.e(args[0]); return E({'a': '&', 'o': '|', 'x': '^'}[n[0]] + par(x, 90), BIT, 90)
        if n == 'is_x': return E("1'b0", BOOL)
        raise Exception(f"{CUR}:{ln}: function {n}")
    def fit(s, e, ty):
        """expression e assigned to ty"""
        if ty.k == 'vec' and e.ty.k == 'int': return s.sized(e, ty)
        if ty.k == 'int' and e.ty.k == 'int' and e.val is None and width(ty) is not None and e.p < 100: return E(f"{width(ty)}'({e.t})", ty)
        if ty.k == 'int' and e.ty.k == 'int' and e.val is not None and width(ty) is not None: return E(s.lit(e.val, ty), ty)
        if ty.k == 'vec' and e.ty.k == 'vec' and ty.w and e.ty.w and ty.w != e.ty.w and e.t not in ("'0", "'1"): warn(0, f"assign {e.ty.w} bits to {ty.w}: {e.t[:60]}")
        return e
    # ---- statements
    def tgt(s, t):
        s.lv = True; r = s.e(t); s.lv = False; return r
    def wave(s, t, w):
        """text of [(e,c)...]"""
        if len(w) == 1 and w[0][1] is None: return s.fit(s.e(w[0][0], t.ty), t.ty).t
        if len(w) == 2 and w[1][1] is None and t.ty.k == 'bit':
            a, b = s.e(w[0][0]), s.e(w[1][0])
            if a.bits == '1' and b.bits == '0': return s.cond(w[0][1]).t
            if a.bits == '0' and b.bits == '1':
                c = s.cond(w[0][1])
                m = re.fullmatch(r'!(\w+)', c.t)
                return m[1] if m else '!' + par(c, 90)
        r = []
        for e, c in w:
            x = s.fit(s.e(e, t.ty), t.ty)
            if c is None: r.append(par(x, 21)); break
            r.append(f"{par(s.cond(c), 21)} ? {par(x, 21)} :")
        else: warn(0, f"no else: {t.t}"); r.append(t.t)
        if len(r) == 2 and len(r[0]+r[1]) < 90: return ' '.join(r)
        return '\n\t' + '\n\t'.join(r)
    def body(s, b, ff, single_ok=True):
        for x in b: s.st(x, ff)
    def st(s, x, ff):
        k, l0, l1 = x['k'], x['l0'], x['l1']
        if k == 'null': s.flush(l0+1); return
        if k == 'asg':
            t = s.tgt(x['t']); y = s.root(x['t'])
            op = '<=' if ff and x['op'] == '<=' else '='
            if not ff and y: s.asgn.append(y)
            s.w(f"{t.t} {op} {s.wave(t, x['w'])};", l0, l1); return
        if k == 'if' and s.cond(x['br'][0][0]).t == "1'b0" and x['els'] is None and len(x['br']) == 1: s.lastline = l1; return
        if k == 'if':
            for i, b in enumerate(x['br']):
                c = s.cond(b[0]).t
                s.w(f"{'if' if i == 0 else 'end else if'} ({c}) begin", b[2], b[2]); s.ind += 1; s.body(b[1], ff); s.flush(b[3]); s.ind -= 1
            if x['els'] is not None and (x['els']): s.w("end else begin", x['el'], x['el']); s.ind += 1; s.body(x['els'], ff); s.flush(x['le']); s.ind -= 1
            s.flush(x['le']); s.w('end', x['le'], l1); return
        if k == 'case':
            e = s.e(x['e']); s.w(f"case ({e.t})", l0, l0); s.ind += 1
            s.alts(x['alts'], e, lambda a: a[1], ff); s.flush(x['le']); s.ind -= 1; s.w('endcase', x['le'], l1); return
        if k == 'for':
            r = x['r']
            if r[0] == 'attr': t = s.e(r[1]).ty; a, b, d = t.lo, t.hi, 'to'
            elif r[0] == 'range': a, b, d = s.e(r[1]), s.e(r[3]), r[2]
            sc = s.sc; s.sc = Scope(sc); v = svname(x['v']); s.sc.put(x['v'], Sym('var', v, INT))
            s.w(f"for (int {v} = {a.t}; {v} {'<=' if d == 'to' else '>='} {b.t}; {v}{'++' if d == 'to' else '--'}) begin", l0, l0)
            s.ind += 1; s.body(x['b'], ff); s.flush(x['le']); s.ind -= 1; s.w('end', x['le'], l1); s.sc = sc; return
        if k in ('exit', 'next'):
            t = 'break;' if k == 'exit' else 'continue;'
            s.w(f"if ({s.cond(x['c']).t}) {t}" if x['c'] else t, l0, l1); return
        if k == 'return': s.w(f"return {s.fit(s.e(x['e'], s.rt), s.rt).t};", l0, l1); return
        if k == 'call':
            e = x['e']; warn(l0, f"procedure call {e[1]}"); s.w(f"{s.e(e).t};", l0, l1); return
        raise Exception(k)
    def label(s, ch, e):
        r = []
        for c in ch:
            if c[0] == 'range': warn(0, 'case range'); a, b = s.e(c[1]).val, s.e(c[3]).val; r += [s.sized(E(str(i), INT, 100, i), e.ty).t for i in range(min(a, b), max(a, b)+1)]
            else: r.append(s.sized(s.e(c, e.ty), e.ty).t if e.ty.k != 'int' else s.fit(s.e(c), e.ty).t)
        return ', '.join(r)
    def alts(s, alts, e, f, ff):
        for a in alts:
            oth = a[0][0][0] == 'others'; lab = 'default' if oth else s.label(a[0], e)
            b = [q for q in f(a) if q['k'] != 'null']
            if not b:
                s.w(f"{lab}: ;", a[2], a[3]); s.body(f(a), ff)
            elif len(b) == 1 and len(f(a)) == 1 and b[0]['k'] == 'asg' and b[0]['l0'] == a[2] == b[0]['l1']:
                q = b[0]; t = s.tgt(q['t']); y = s.root(q['t'])
                if not ff and y: s.asgn.append(y)
                s.w(f"{lab}: {t.t} {'<=' if ff and q['op'] == '<=' else '='} {s.wave(t, q['w'])};", a[2], q['l1'])
            else:
                s.w(f"{lab}: begin", a[2], a[3]); s.ind += 1; s.body(f(a), ff); s.ind -= 1; s.out.append('\t'*s.ind + 'end')
    def root(s, t):
        while t[0] in ('call', 'fld', 'par', 'attr'): t = t[1]
        return s.sc.get(t[1]).name if t[0] == 'id' else None
    # ---- processes
    def clk(s, c):
        """condition -> (edge, clkname, rest) or None"""
        cj = []
        def fl(x):
            while x[0] == 'par': x = x[1]
            if x[0] == 'bin' and x[1] == 'and': fl(x[2]); fl(x[3])
            else: cj.append(x)
        fl(c); edge = clk = None; rest = []
        for x in cj:
            if x[0] == 'call' and x[1][0] == 'id' and x[1][1].lower() in ('rising_edge', 'falling_edge'):
                edge = 'posedge' if x[1][1].lower()[0] == 'r' else 'negedge'; clk = x[2][0]
            elif x[0] == 'attr' and x[2] == 'event': clk = x[1]
            else: rest.append(x)
        if clk is None: return None
        if edge is None:
            for x in list(rest):
                if x[0] == 'bin' and x[1] == '=' and x[2][0] == 'id' and x[2][1].lower() == clk[1].lower():
                    edge = 'posedge' if x[3][1] == '1' else 'negedge'; rest.remove(x)
        r = None
        for x in rest: r = x if r is None else ('bin', 'and', r, x, 0)
        return edge, s.e(clk).t, r
    def hasclk(s, x):
        if x['k'] == 'if':
            return any(s.clk(b[0]) for b in x['br']) or any(s.hasclk(q) for b in x['br'] for q in b[1]) or any(s.hasclk(q) for q in x['els'] or [])
        if x['k'] == 'case': return any(s.hasclk(q) for a in x['alts'] for q in a[1])
        return False
    def persist(s, d, comb):
        """the combinational half only reads the variable"""
        r = set(); s.drivers([dict(k='process', b=comb)], r)
        ok = not any(q.lower() in r for q in d['ns'])
        if ok: s.sc.up and None
        return ok
    def process(s, p, n):
        sc = s.sc; s.sc = Scope(sc)
        lab = p['lab'] or None
        vs = [d for d in p['ds']]
        clocked = [x for x in p['b'] if s.hasclk(x)]; comb = [x for x in p['b'] if not s.hasclk(x) and x['k'] != 'null']
        
        name = svname(lab) if lab else (f"p{n}" if vs else None)
        def ids(b):
            r = set()
            def go(x):
                if isinstance(x, tuple) and len(x) > 1 and x[0] == 'id': r.add(x[1].lower())
                if isinstance(x, (tuple, list)): [go(q) for q in x]
                elif isinstance(x, dict): [go(q) for q in x.values()]
            go(b); return r
        uc, uf = ids(comb), ids(clocked)
        hoist = [d for d in vs if d['k'] == 'variable' and clocked and (d['iv'] is not None or any(q.lower() in uc and q.lower() in uf for q in d['ns']) and s.persist(d, comb))]
        for d in hoist: s.decls([dict(d, k='signal')], 'proc')
        vs = [d for d in vs if d not in hoist]
        uc, uf = ids(comb), ids(clocked)
        if clocked and comb:
            sh = [q for d in vs if d['k'] == 'variable' for q in d['ns'] if q.lower() in uc and q.lower() in uf]
            if sh: warn(p['l0'], f"variables shared by both halves: {sh}")
            s.usedby = lambda d, ff: d['k'] != 'variable' or any(q.lower() in (uf if ff else uc) for q in d['ns'])
        else: s.usedby = lambda d, ff: True
        def emit(kind, blk, ff, first):
            s.reads = set(); s.asgn = []
            nm = name if first or not name else name + '_comb'
            s.w(f"{kind} begin{' : ' + nm if nm else ''}", p['l0'] if first else None); s.ind += 1
            s.decls([d if first else dict(d, l0=0, l1=0) for d in vs if s.usedby(d, ff)], 'var', ff)
            s.flush(p['lb']) if first else None
            blk(); s.flush(p['le']); s.ind -= 1; s.out.append('\t'*s.ind + 'end'); s.lastline = p['l1']
            if not ff:
                bad = set(s.asgn) & s.reads - {svname(d2) for d in vs for d2 in d.get('ns', [])}
                if bad: warn(p['l0'], f"comb process reads what it assigns: {bad}")
        first = True
        if clocked:
            sens = None; bodies = []
            for x in clocked:
                if x['k'] != 'if': raise Exception(f"{CUR}:{x['l0']}: clock inside {x['k']}")
                c = [s.clk(b[0]) for b in x['br']]
                if c[0]:
                    if len(x['br']) > 1 or x['els'] : warn(x['l0'], 'else after clock')
                    sn = f"@({c[0][0]} {c[0][1]})"; bodies.append((x, c[0][2], None))
                elif len(c) == 2 and c[1]:
                    r = x['br'][0][0]
                    while r[0] == 'par': r = r[1]
                    pol = r[3][1]; rn = s.e(r[2]).t
                    sn = f"@({c[1][0]} {c[1][1]} or {'posedge' if pol == '1' else 'negedge'} {rn})"; bodies.append((x, c[1][2], r))
                else: raise Exception(f"{CUR}:{x['l0']}: clock structure")
                if sens and sens != sn: raise Exception(f"{CUR}:{x['l0']}: two clocks in a process")
                sens = sn
            def blk():
                for x, rest, r in bodies:
                    if r is None:
                        if rest: s.w(f"if ({s.cond(rest).t}) begin", x['l0'], x['l0']); s.ind += 1
                        else: s.flush(x['l0']); s.lastline = x['l0']
                        s.body(x['br'][0][1], True); s.flush(x['le'])
                        if rest: s.ind -= 1; s.w('end', x['le'], x['l1'])
                        s.lastline = x['l1']
                    else:
                        b0, b1 = x['br']
                        s.w(f"if ({s.cond(r).t}) begin", b0[2], b0[2]); s.ind += 1; s.body(b0[1], True); s.flush(b1[2]); s.ind -= 1
                        s.w(f"end else if ({s.cond(rest).t}) begin" if rest else 'end else begin', b1[2], b1[2]); s.ind += 1; s.body(b1[1], True); s.flush(x['le']); s.ind -= 1
                        s.w('end', x['le'], x['l1'])
            emit(f"always_ff {sens}", blk, True, True); first = False
        if comb: emit('always_comb', lambda: s.body(comb, False), False, first)
        s.sc = sc
    # ---- declarations
    def decls(s, ds, ctx, ff=False):
        for d in ds:
            k, l0, l1 = d['k'], d['l0'], d['l1']
            if k in ('signal', 'variable', 'constant'):
                ty = s.ty(d['ty'], l0)
                for n in d['ns']:
                    v = svname(n); val = None; iv = None; fv = None
                    if d['iv'] is not None and not (ctx == 'arch' and k == 'signal' and v in s.combdriven):
                        x = s.fit(s.e(d['iv'], ty if ty.k not in ('str',) else STR), ty); iv = x.t; val = x.val; fv = getattr(x, 'fv', None)
                        if k == 'constant' and ty.k == 'vec' and ty.w is None and x.ty.k == 'vec': ty = x.ty
                        if k == 'constant' and ty.k == 'arr' and x.t.startswith("'{"): pass
                    y = Sym(k, v, ty, val=val if k == 'constant' else None); y.fv = fv; s.sc.put(n, y)
                    if k == 'constant':
                        t = decl(ty, v)
                        if ty.k == 'int': t = f"int {v}"
                        s.w(f"localparam {t} = {iv};", l0, l1)
                    elif ctx == 'var':
                        if iv and ff: warn(l0, f"variable {v} has an initial value {iv}")
                        s.w(f"{decl(ty, v)};", l0, l1)
                    else: s.w(f"{decl(ty, v)}{' = ' + iv if iv else ''};", l0, l1)
            elif k == 'enum':
                ty = Ty('enum', lits=d['ls'], name=svname(d['n'])); s.sc.put(d['n'], Sym('type', ty.name, ty))
                for i, l in enumerate(d['ls']): s.sc.put(l, Sym('enum', svname(l), ty))
                w = width(ty); r = ''
                if len(set(d['ll'])) == len(d['ls']) and any(l0 < c[0] < l1 for c in s.coms):
                    s.w(f"typedef enum logic{f' [{w-1}:0]' if w > 1 else ''} {{", l0, l0); s.ind += 1
                    for i, (l, q) in enumerate(zip(d['ls'], d['ll'])): s.w(svname(l) + (',' if i < len(d['ls'])-1 else ''), q, q)
                    s.flush(l1); s.ind -= 1; s.w(f"}} {ty.name};", l1, l1); continue
                for l in d['ls']: r += ('' if not r else ', ' if len(r.split('\n')[-1]) + len(l) < 80 else ',\n\t') + svname(l)
                s.w(f"typedef enum logic{f' [{w-1}:0]' if w > 1 else ''} {{\n\t{r}\n}} {ty.name};", l0, l1)
            elif k == 'array':
                r = d['ix'][0]; el = s.ty(d['el'], l0)
                if isinstance(r, T): ty = Ty('arr', lo=None, hi=None, down=False, el=el)
                else:
                    a, b = s.e(r[1]), s.e(r[3])
                    ty = Ty('arr', lo=a, hi=b, down=False, el=el) if r[2] == 'to' else Ty('arr', lo=b, hi=a, down=True, el=el)
                ty.name = d['n']; s.sc.put(d['n'], Sym('type', d['n'], ty)); s.flush(l1+1)
            elif k == 'record':
                fs = []; lines = []
                for ns, t, fl in d['fs']:
                    t = s.ty(t, fl)
                    if t.k == 'arr': t = Ty('arr', lo=t.lo, hi=t.hi, down=t.down, el=t.el, packed=True)
                    for n in ns: fs.append((svname(n), t)); lines.append((decl(t, svname(n), True) + ';', fl))
                ty = Ty('rec', fields=fs, name=svname(d['n'])); s.sc.put(d['n'], Sym('type', ty.name, ty))
                s.w('typedef struct packed {', l0, l0); s.ind += 1
                for t, fl in lines: s.w(t, fl, fl)
                s.ind -= 1; s.w(f"}} {ty.name};", l1, l1)
            elif k == 'subtype': s.sc.put(d['n'], Sym('type', d['n'], s.ty(d['ty'], l0))); s.flush(l1+1)
            elif k == 'alias':
                ty = s.ty(d['ty'], l0); s.sc.put(d['n'], Sym('alias', svname(d['n']), ty, expr=d['e']))
                s.reads = set()
                s.w(f"{decl(ty, svname(d['n']))};\nassign {svname(d['n'])} = {s.e(d['e']).t};", l0, l1)
            elif k == 'func':
                rt = s.ty(d['rt'], l0) if d['rt'] else None; ps = []
                sc = s.sc; s.sc = Scope(sc); io = []
                for ns, dr, t, df, a, b in d['ps']:
                    t = s.ty(t, a)
                    if t.k == 'vec' and t.hi is None: warn(l0, f"unconstrained parameter {ns}"); t = vec(8)
                    for n in ns: ps.append((n, t)); s.sc.put(n, Sym('var', svname(n), t)); io.append(f"{'input' if dr == 'in' else 'output'} {decl(t, svname(n))}")
                s.rt = rt; f = Sym('func', svname(d['n']), rt, params=ps); s.sc.put(d['n'], f)
                r = decl(rt, '\0').replace(' \0', '') if rt else 'void'
                s.w(f"function automatic {r} {svname(d['n'])}({', '.join(io)});", l0); s.lastline = d['l0']; s.ind += 1
                s.reads = set(); s.asgn = []
                s.decls(d['ds'], 'var'); s.body(d['b'], False); s.flush(l1); s.ind -= 1; s.w('endfunction', l1, l1)
                s.sc = sc; s.sc.put(d['n'], f)
    # ---- concurrent
    def concs(s, b, top=True):
        for i, x in enumerate(b):
            k, l0, l1 = x['k'], x['l0'], x['l1']; s.reads = set()
            if k == 'asg' and len(x['w']) == 1 and x['w'][0][1] is not None and s.clk(x['w'][0][1]):
                c = s.clk(x['w'][0][1]); t = s.tgt(x['t']); s.w(f"always_ff @({c[0]} {c[1]}) {'if (' + s.cond(c[2]).t + ') ' if c[2] else ''}{t.t} <= {s.wave(t, [(x['w'][0][0], None)])};", l0, l1)
            elif k == 'asg':
                t = s.tgt(x['t']); s.w(f"assign {t.t} = {s.wave(t, x['w'])};", l0, l1)
            elif k == 'process': s.pn += 1; s.process(x, s.pn)
            elif k == 'with':
                e = s.e(x['e']); t = s.tgt(x['t']); s.w("always_comb", l0); s.ind += 1; s.w(f"case ({e.t})"); s.ind += 1; s.lastline = l0
                full = x['alts'][-1][0][0][0] == 'others'
                for a in x['alts']:
                    lb = 'default' if a[0][0][0] == 'others' else s.label(a[0], e)
                    s.w(f"{lb}: {t.t} = {s.fit(s.e(a[1], t.ty), t.ty).t};", a[2], a[2])
                if not full and sum(len(a[0]) for a in x['alts']) < 2 ** (width(e.ty) or 0): s.w(f"default: {t.t} = 'x;")
                s.ind -= 1; s.w('endcase'); s.ind -= 1; s.lastline = l1
            elif k == 'forgen':
                r = x['r']; a, c, d = s.e(r[1]), s.e(r[3]), r[2]; v = svname(x['v'])
                sc = s.sc; s.sc = Scope(sc); s.sc.put(x['v'], Sym('gen', v, INT))
                s.w(f"for (genvar {v} = {a.t}; {v} {'<=' if d == 'to' else '>='} {c.t}; {v}{'++' if d == 'to' else '--'}) begin : {svname(x['lab'])}", l0, l0)
                s.ind += 1; s.concs(x['b']); s.flush(x['le']); s.ind -= 1; s.w('end', x['le'], l1); s.sc = sc
            elif k == 'ifgen':
                s.w(f"if ({s.cond(x['c']).t}) begin : {svname(x['lab'])}", l0, l0); s.ind += 1; s.concs(x['b']); s.ind -= 1
                if x['els']: s.w(f"end else begin : {svname(x['lab'])}_else"); s.ind += 1; s.concs(x['els']); s.ind -= 1
                s.flush(x['le']); s.w('end', x['le'], l1)
            elif k == 'inst': s.inst(x)
    def inst(s, x):
        n = x['n'].lower(); en = ENT.get(n) or COMP.get(n); l0 = x['l0']
        if not en: warn(l0, f"unknown entity {x['n']}"); en = None
        def flat(ifc): return [(a, d, df) for ns, d, t, df, _, _ in ifc for a in ns]
        def mp(items, ifc, isgen):
            ports = flat(ifc) if ifc is not None else []; r = []; seen = set()
            for i, (f, a, ln) in enumerate(items):
                if f is None: f = ports[i][0]
                else:
                    if f[0] == 'call' and f[1][0] == 'id' and f[1][1].lower() in s.CONV: f = f[2][0]
                    if f[0] != 'id': warn(ln, f"partial association {f}"); f = ('id', s.tgt0(f), 0)
                    f = f[1]
                pn = next((q[0] for q in ports if q[0].lower() == f.lower()), f); seen.add(pn.lower())
                od = next((q[1] for q in ports if q[0].lower() == f.lower()), 'in')
                e = s.e(a, STR if isgen and a[0] == 'str' and not re.fullmatch('[01]+', a[1]) else BIT) if a[0] != 'agg' else s.e(a, vec(1))
                if od != 'in' and not re.fullmatch(r'[\w.\[\]: +*-]*', e.t): warn(ln, f"output {pn} connected to {e.t}")
                r.append((svname(pn), e.t, ln))
            for q, d, df in ports:
                if q.lower() not in seen and not isgen:
                    if d == 'in' and df is not None:
                        sc = s.sc; r.append((svname(q), s.e(df, BIT if df[0] != 'agg' else vec(1)).t, None))
                    else:
                        r.append((svname(q), '', None))
                        if d == 'in': warn(l0, f"input {q} of {x['n']} not connected")
            return r
        g = mp(x['g'], en and en['g'], True); p = mp(x['p'], en and en['p'], False)
        nm = en['name'] if en else x['n']; lab = svname(x['lab'])
        s.w(f"{nm} " + (f"#({', '.join(f'.{a}({b})' for a, b, _ in g)}) " if g else '') + f"{lab} (", l0, l0); s.ind += 1
        wd = max([len(a) for a, _, _ in p] or [0])
        for i, (a, b, ln) in enumerate(p):
            s.w(f".{a.ljust(wd)}({b}){',' if i < len(p)-1 else ''}", ln, ln)
        s.flush(x['l1']); s.ind -= 1; s.w(');', x['l1'], x['l1'])
    def tgt0(s, f):
        while f[0] != 'id': f = f[1]
        return f[1]
    # ---- what is driven combinationally
    def drivers(s, b, r):
        def tg(t):
            while t[0] in ('call', 'fld', 'par'): t = t[1]
            return t[1].lower()
        def walk(b, f):
            for x in b:
                if x['k'] == 'asg': f(tg(x['t']))
                elif x['k'] == 'if':
                    for q in x['br']: walk(q[1], f)
                    walk(x['els'] or [], f)
                elif x['k'] == 'case':
                    for q in x['alts']: walk(q[1], f)
                elif x['k'] == 'for': walk(x['b'], f)
        for x in b:
            if x['k'] == 'asg' and x['w'][0][1] is not None and x['w'][0][1][0] == 'call' and 'edge' in str(x['w'][0][1][1]): continue
            if x['k'] in ('asg', 'with'): r.add(tg(x['t']))
            elif x['k'] == 'process': walk([q for q in x['b'] if not s.hasclk(q)], r.add)
            elif x['k'] in ('forgen', 'ifgen'): s.drivers(x['b'], r); s.drivers(x.get('els') or [], r)
            elif x['k'] == 'inst':
                en = ENT.get(x['n'].lower()) or COMP.get(x['n'].lower())
                if en:
                    ps = [(a, d) for ns, d, *_ in en['p'] for a in ns]
                    for i, (f, a, ln) in enumerate(x['p']):
                        if f is None: d = ps[i][1]
                        else:
                            while f[0] != 'id': f = f[2][0] if f[0] == 'call' and f[1][0] == 'id' and f[1][1].lower() in s.CONV else f[1]
                            d = next((q[1] for q in ps if q[0].lower() == f[1].lower()), 'in')
                        if d != 'in' and a[0] in ('id', 'call', 'fld') and not (a[0] == 'id' and a[1].lower() == 'open'): r.add(tg(a))
        return r
    reads = set(); asgn = []; combdriven = set(); pn = 0

def convert(path, outdir, show):
    global CUR; CUR = os.path.basename(path)
    src = open(path, encoding='latin-1').read().replace('\r', '')
    toks, coms = lex(src); p = P(toks); em = Em(coms); em.src = src.split('\n')
    pk = []
    em.w('`default_nettype none' if False else '', None) if False else None
    imports = []
    while p.pk().k != 'eof':
        l0 = p.pk().line
        if p.ac('library'):
            while not p.at(';'): p.nx()
            p.nx(); continue
        if p.ac('use'):
            ns = []
            while not p.at(';'): ns.append(p.nx().v)
            p.nx()
            if len(ns) >= 3 and ns[2].lower() in PKG: imports.append(ns[2].lower())
            continue
        if p.ac('entity'):
            n = p.id(); p.ex('is'); g = po = []; lp = l0
            if p.ac('generic'): g = p.iface(); p.ex(';')
            if p.ac('port'): po = p.iface(); p.ex(';')
            lc = p.pk().line
            p.decls('end')
            p.ex('end'); p.ac('entity')
            if not p.at(';'): p.nx()
            p.ex(';'); ENT[n.lower()] = dict(name=svname(n), g=g, p=po, l0=l0, lc=lc, imp=imports, l1=p.t[p.i-1].line); imports = []; continue
        if p.ac('architecture'):
            p.id(); p.ex('of'); n = p.id(); p.ex('is'); en = ENT[n.lower()]
            ds = p.decls('begin'); p.nx(); b = p.conc('end'); le = p.nx().line; p.ac('architecture')
            if not p.at(';'): p.nx()
            p.ex(';')
            em.sc = Scope(em.sc)
            for i in dict.fromkeys(en['imp'] + imports): em.sc.d.update(PKG[i].d)
            em.flush(en['l0']); em.lastline = en['l0']
            if len(em.out) and em.out[-1] != '': em.out.append('')
            im = [i for i in dict.fromkeys(en['imp'] + imports)]
            em.w(f"module {en['name']}" + ''.join(f"\n\timport {PKG[i].name}::*;" for i in im) + ((' ' if not im else '\n') + '#(' if en['g'] else (' (' if not im else '\n(')))
            em.ind += 1
            if en['g']:
                its = [(nm, t, df, a, c) for ns, d, t, df, a, c in en['g'] for nm in ns]
                for i, (nm, t, df, a, c) in enumerate(its):
                    ty = em.ty(t); v = em.e(df, ty) if df else None
                    em.sc.put(nm, Sym('generic', svname(nm), ty))
                    d_ = f"int {svname(nm)}" if ty.k == 'int' else svname(nm) if ty.k == 'str' else decl(ty, svname(nm))
                    em.w(f"parameter {d_}{' = ' + v.t if v else ''}{',' if i < len(its)-1 else ''}", a, c)
                em.ind -= 1; em.w(') ('); em.ind += 1
            its = [(nm, d, t, a, c) for ns, d, t, df, a, c in en['p'] for nm in ns]
            for i, (nm, d, t, a, c) in enumerate(its):
                ty = em.ty(t, a); em.sc.put(nm, Sym('port', svname(nm), ty))
                if d == 'inout': warn(a, f"inout {nm}")
                em.w(f"{ {'in':'input ','out':'output','buffer':'output','inout':'inout '}[d]} {decl(ty, svname(nm))}{',' if i < len(its)-1 else ''}", a, c)
            em.flush(en['lc']); em.ind -= 1; em.w(');'); em.lastline = en['l1']
            save = em.sc; em.sc = Scope(save)
            for d in ds:
                if d['k'] == 'signal':
                    for q in d['ns']: em.sc.put(q, Sym('signal', q, BIT))
            em.combdriven = {svname(q) for d in ds if d['k'] == 'signal' for q in d['ns'] if q.lower() in em.drivers(b, set())} if len(ds) else set()
            em.sc = save
            em.pn = 0; em.decls(ds, 'arch'); em.concs(b); em.flush(le)
            em.w('endmodule', le); em.lastline = le
            em.sc = Scope(); imports = []; continue
        if p.at('package'):
            p.nx(); body = bool(p.ac('body')); n = p.id(); p.ex('is')
            if not body:
                q0 = p.i; ds = p.decls('end'); le = p.nx().line; p.ac('package')
                if not p.at(';'): p.nx()
                p.ex(';'); pk = [n, ds, l0, le]
                # is there a body in this file with functions?
                m = re.search(r'package\s+body', src, re.I)
                em.sc = Scope()
                for i in imports: em.sc.d.update(PKG[i].d)
                em.flush(l0); nm = svname(n) + ('_pkg' if not n.lower().endswith('pkg') and not n.lower().endswith('pack') else '')
                em.w(f"package {nm};", l0, l0); em.ind += 1
                for i in dict.fromkeys(imports): em.w(f"import {PKG[i].name}::*;")
                sc = em.sc; sc.name = nm; em.decls(ds, 'pkg'); PKG[n.lower()] = sc
                if not m: em.flush(le); em.ind -= 1; em.w('endpackage', le)
            else:
                ds = p.decls('end'); le = p.nx().line; p.ac('package'); p.ac('body')
                if not p.at(';'): p.nx()
                p.ex(';'); em.sc = PKG[n.lower()]; em.decls(ds, 'pkg'); em.flush(le); em.ind -= 1; em.w('endpackage', le)
            imports = []; continue
        raise SyntaxError(f"{CUR}:{l0}: {p.pk().v!r}")
    em.flush(10**9)
    if show:
        t = '\n'.join(em.out); t = re.sub(r'\n{3,}', '\n\n', t).strip('\n') + '\n'
        open(os.path.join(outdir, os.path.splitext(os.path.basename(path))[0].lower() + '.sv'), 'w').write(t)

if __name__ == '__main__':
    out = sys.argv[1]; os.makedirs(out, exist_ok=True); show = True
    for f in sys.argv[2:]:
        if f == '-x': show = False; continue
        convert(f, out, show); show = True
    for w in warns: print('note', w)
