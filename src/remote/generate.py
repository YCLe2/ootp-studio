#!/usr/bin/env python3
"""Both ends of the app <-> game link from seam.txt: <out>/seam_client.m (the app) and <out>/seam_server.m (the game)."""
import re, sys, zlib
spec, out = sys.argv[1], sys.argv[2]
fns, text = [], open(spec, encoding='utf-8').read()
for line in text.splitlines():
    line = line.strip()
    if not line or line[0] == '#': continue
    m = re.fullmatch(r'(.*?[ *])(\w+)\((.*)\)', line)
    if not m: sys.exit('seam.txt: ' + line)
    ret, name, params = m[1].strip(), m[2], []
    for p in ([] if m[3] == 'void' else m[3].split(', ')):
        q = re.fullmatch(r'(inout )?(const )?([\w ]+?) ?(\*?)(\w+)(?:\[(\w+)\])?', p)
        if not q: sys.exit('seam.txt: %s in %s' % (p, name))
        params.append(dict(both=bool(q[1]), const=bool(q[2]), type=q[3], ptr=bool(q[4]), name=q[5], count=q[6],
                           text=bool(q[2] and q[3] == 'char' and q[4] and not q[6])))
    fns.append((ret, name, params))

head = '''// Made by src/remote/generate.py from seam.txt: edit that, not this.
#import <Foundation/Foundation.h>
#include "remote/bridge.h"
'''
kinds = sorted({p['type'] for _, _, ps in fns for p in ps} | {r for r, _, _ in fns if '*' not in r and r not in ('void', 'token')})
layout = '%s\nconst uint32_t seam_layout(void) {   // both programs must agree on every structure they exchange\n    uint32_t h = 0x%08xu;\n' % ('', zlib.crc32(text.encode())) + \
    ''.join('    h = (h ^ (uint32_t)sizeof(%s)) * 16777619u;\n' % k for k in kinds) + '    return h;\n}\n'
layout = layout.replace('const uint32_t', 'uint32_t')

def proto(ret, name, ps):
    r = 'uint8_t *' if ret == 'token' else ret + ('' if ret.endswith('*') else ' ')
    return r + name + '(' + (', '.join(('const ' if p['const'] else '') + p['type'] + ' ' + ('*' if p['ptr'] else '') + p['name'] for p in ps) or 'void') + ')'
def size(p): return 'bytes_of(%s, sizeof *%s)' % (p['count'], p['name']) if p['count'] else 'sizeof *' + p['name']

c, s = [head, '#include "remote/client.h"\n', layout], [head, '#include "remote/server.h"\n', layout, 'void seam_serve(Msg *q_, Msg *a_) {\n    switch (msg_u16(q_)) {\n']
for i, (ret, name, ps) in enumerate(fns):
    c.append('%s {\n    Call c_; call_begin(&c_, %d);\n' % (proto(ret, name, ps), i))
    s.append('    case %d: {   // %s\n' % (i, name))
    for p in ps:
        n = p['name']
        if p['text']: c.append('    put_text(&c_.q, %s);\n' % n); s.append('        const char *%s = get_text(q_);\n' % n)
        elif p['ptr']:
            mode = 'SEND' if p['const'] else 'BOTH' if p['both'] else 'BACK'
            c.append('    put_block(&c_.q, %s, %s, %s);\n' % (n, size(p), mode))
            s.append('        size_t %s_n; %s *%s = get_block(q_, &%s_n, %s);\n' % (n, p['type'], n, n, mode))
        else:
            c.append('    put(&c_.q, &%s, sizeof %s);\n' % (n, n)); s.append('        %s %s; get(q_, &%s, sizeof %s);\n' % (p['type'], n, n, n))
    back = [p for p in ps if p['ptr'] and not p['const']]
    args = ', '.join(p['name'] for p in ps)
    c.append('    call_run(&c_);\n' if ret == 'void' and not back else '    bool ok_ = call_run(&c_);\n')
    if ret == 'void': s.append('        if (q_->bad) return;\n        %s(%s);\n' % (name, args))
    elif ret in ('const char *', 'char *'):
        s.append('        if (q_->bad) return;\n        %s r_ = %s(%s); put_text(a_, r_);%s\n' % (ret, name, args, ' free(r_);' if ret == 'char *' else ''))
        c.append('    const char *r_ = ok_ ? get_text(&c_.a) : NULL;\n')
    elif ret == 'token':
        s.append('        if (q_->bad) return;\n        uint64_t r_ = (uintptr_t)%s(%s); put(a_, &r_, sizeof r_);\n' % (name, args))
        c.append('    uint64_t r_ = 0; if (ok_) get(&c_.a, &r_, sizeof r_);\n')
    else:
        s.append('        if (q_->bad) return;\n        %s r_ = %s(%s); put(a_, &r_, sizeof r_);\n' % (ret, name, args))
        c.append('    %s r_; memset(&r_, 0, sizeof r_); if (ok_) get(&c_.a, &r_, sizeof r_);\n' % ret)
    for p in back:
        s.append('        put_back(a_, %s, %s_n);\n' % (p['name'], p['name']))
        c.append('    get_back(&c_.a, %s, %s, ok_, %s);\n' % (p['name'], size(p), 'BOTH' if p['both'] else 'BACK'))
    s.append('        break; }\n')
    if ret == 'const char *': c.append('    const char *k_ = keep_text(r_); call_end(&c_); return k_;\n}\n')
    elif ret == 'char *': c.append('    char *k_ = r_ ? strdup(r_) : NULL; call_end(&c_); return k_;\n}\n')
    elif ret == 'token': c.append('    call_end(&c_); return (uint8_t *)(uintptr_t)r_;\n}\n')
    else: c.append('    call_end(&c_);%s\n}\n' % ('' if ret == 'void' else ' return r_;'))
s.append('    default: q_->bad = true;\n    }\n}\n')
open(out + '/seam_client.m', 'w', encoding='utf-8').write(''.join(c))
open(out + '/seam_server.m', 'w', encoding='utf-8').write(''.join(s))
