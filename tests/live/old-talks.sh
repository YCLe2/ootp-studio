#!/bin/bash
# Puts the bargaining of before fa-2 into a copy of the sources (never into the repository's own). usage: old-talks.sh <copy with src/>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "$1"
python3 - "$here/old-talks.c" <<'P'
import sys
def swap(path, pairs):
    s = open(path).read()
    for old, new in pairs:
        assert s.count(old) == 1, (path, old); s = s.replace(old, new)
    open(path, 'w').write(s)
swap('src/planning/season.h', [('#define CLUB_ENGINE "fa-6"', '#define CLUB_ENGINE "fa-1"')])
swap('src/planning/season.c', [('BidStep bid_next(', 'BidStep bid_next_fa2(const BidTerms *, int, BidAnswer, int *, BidDrop *);\nBidStep bid_next_fa2(')])
open('src/planning/season.c', 'a').write(open(sys.argv[1]).read())
swap('src/signings.c', [
    ('b->d.years < LENGTHS ? past_of(b->d.id)->most[b->d.years] : b->last', 'b->last'),
    ('if (why == DROP_NEVER) refuse(b->d.id);', 'refuse(b->d.id);'),
    ('bool wanted = said != ANSWER_NEVER && think_again(b); int n; plan_today(&n); if (said != ANSWER_NEVER && n < 0) continue;', 'bool wanted = true; (void)think_again;')])
P
