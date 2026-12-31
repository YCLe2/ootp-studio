#!/usr/bin/env python3
"""Two runs of train.sh from one save, side by side: free agents, money, strength and the record. Read only.
usage: compare-talks.py <folder with now/data/stove> [<another>] ..."""
import collections, glob, json, sys

def rows(folder, kind):
    out = []
    for path in glob.glob(f'{folder}/now/data/stove/*.{kind}'):
        for text in open(path, encoding='utf-8', errors='replace'):
            try: out.append(json.loads(text))
            except ValueError: print('unreadable line in', path)
    return out

def mean(v): return sum(v) / len(v) if v else float('nan')

def report(folder):
    deals, seasons, r = rows(folder, 'deals'), rows(folder, 'seasons'), collections.OrderedDict()
    by = collections.defaultdict(dict); men = {}
    for s in seasons:
        by[s['season']][s['what']] = s
        if s['what'] == 'men': men[s['season']] = {m[0]: m for m in s['men']}
    ends = [d for d in deals if d['what'] == 'end' and d['offers']]
    raised = {d['talk'] for d in deals if d['what'] == 'raise'}
    codes = collections.Counter((d['code'], d['means']) for d in deals if d['what'] == 'answer')
    for mine, name in ((0, 'FA'), (1, '재계약')):
        e = [d for d in ends if d['mine'] == mine]; won = [d for d in e if d['how'] == 'signed']; again = [d for d in e if d['talk'] in raised]
        r[f'{name} 협상 / 성사'] = f"{len(e)} / {len(won)} ({100 * len(won) / len(e) if e else 0:.0f}%)"
        r[f'{name} 재제안한 협상 / 그중 성사'] = f"{len(again)} / {sum(d['how'] == 'signed' for d in again)}"
        r[f'{name} 재제안 횟수'] = sum(d['what'] == 'raise' and d['mine'] == mine for d in deals)
        r[f'{name} 실패 원인'] = ', '.join(f'{k} {n}' for k, n in collections.Counter(d['why'] for d in e if d['how'] != 'signed').most_common())
    fa = [d for d in ends if d['how'] == 'signed' and not d['mine']]; pairs = []
    for d in fa:   # signed in the autumn: his first season is the next one
        y = d['day'] // 10000 + (d['day'] // 100 % 100 >= 9)
        if y in men and isinstance(d['war'], list) and d['war'][0] is not None: pairs.append((d['war'][0], men[y].get(d['id'], [0] * 5)[4]))
    r['영입 FA 첫해 WAR 예상 → 실제 (평균)'] = f'{mean([a for a, _ in pairs]):.2f} → {mean([b for _, b in pairs]):.2f} ({len(pairs)}명)'
    r['영입 FA 연봉 합계'] = f"${sum(d['last'] * d['years'] for d in fa) / 1e6:.0f}M"
    r['응답 코드'] = ', '.join(f'{c}({m}) {n}' for (c, m), n in codes.most_common())
    inst = [d for d in deals if d['what'] == 'instead']; r['놓친 선수 / 같은 자리 대체 영입'] = f"{len(inst)} / {sum(d['same_place'] > 0 for d in inst)}"
    print(f'\n== {folder}'); [print(f'{k}: {v}') for k, v in r.items()]
    print('시즌  개막예상  출전기준  피타고리안  실제  득점-실점  순위 우승  쓸돈M  연봉M  앞으로 묶인 비율')
    f = lambda v, n=1: '-' if v is None else f'{v:.{n}f}'
    for y in sorted(by):
        o, s, e = (by[y].get(k, {}) for k in ('opening', 'season', 'october')); m = lambda v: None if v is None else v / 1e6
        print(y, f(o.get('wins')), f(s.get('played_wins')), f(s.get('pythagoras')), e.get('won', s.get('won', '-')), f"{s.get('scored', '-')}-{s.get('allowed', '-')}", e.get('place', '-'), e.get('champion', '-'), f(m(o.get('room'))), f(m(o.get('payroll'))), o.get('owed', '-'), sep='  ')
    holds = [s for s in seasons if s['what'] == 'hold']; cause = collections.Counter(); lost = 0
    for h in holds:
        for i, d in enumerate(h['by_cause']): cause[i] += d or 0
        lost += h['lost_war'] or 0
    names = ['부상', 'IL 최소', '재활', '외국인 한도', '복귀 가능했는데 안 함', '내릴 수 없음', '더 낫지 않음']
    print(f'복귀 지연 {len(holds)}건, 날짜 합계:', ', '.join(f'{names[i]} {n:.0f}일' for i, n in sorted(cause.items())), f'· 구단 쪽 이유로 잃은 WAR {lost:.2f}')

for folder in sys.argv[1:]: report(folder.rstrip('/'))
