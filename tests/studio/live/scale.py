"""Checks how 27.6.90 turns stored abilities into shown ones, relative to a league or not.
Isolated game only; nothing in the product uses this.

usage: python3 -I scale.py BEFORE AFTER EXPORT_FOLDER (--league NUMBER | --off) [--scale 20-80 | 1-100]
                           [--left-out COUNT] [--also FILE]
       python3 -I scale.py --test       made-up numbers only
BEFORE and AFTER each name a pair made by fields.c, NAME.copy and NAME.averages, from right
before and right after the game exported EXPORT_FOLDER (import_export/csv). Looked up by hand
on the game's own settings page: NUMBER is the league it shows ratings relative to, --off says
that there is none, and --scale is the scale of all its ratings.
Who may be missing from the export follows from the copy: the game leaves out whoever it has
marked (see LEFT_OUT), in every table alike. COUNT says how many that should be, 0 if not
given, so that a surprise is noticed. FILE names others that one table lacks, each with its
reason: lines of table,player,reason. It holds players of a save, so it stays out of here.
Nothing is fitted: the averages and spreads are the ones the game itself held at that
moment. They differ between saves and days, so there is no constant factor to keep.
Prints counts and the averages only, never a player's values. The last table says how much of
the formula these players went through; agreement says nothing about a part with nobody in it.

Exit status
  0  all agree, and exactly the players who should be missing were left out
  1  something differs although the copies and the export are of one moment: the formula is wrong
  2  nothing can be said: data missing, damaged, repeated, of another league, or nobody compared
  3  all that was compared agrees, but others were left out, or not all who should be
  4  the copies and the export are not of one moment

Read in the code: PLAYER::calculate_view_ratings, its scale_rating, and for home runs
allowed the ground ball tendency applied afterwards. The export leaves these results in the
record's own copy for the screen, where they are not rounded to steps of 5 yet.
"""
import argparse
import collections
import contextlib
import csv
import functools
import io
import math
import pathlib
import re
import runpy
import struct
import sys
import tempfile

FIELDS = runpy.run_path(str(pathlib.Path(__file__).with_name("fields.py")), run_name="fields")
shown_ability, shown_general, single = FIELDS["shown_ability"], FIELDS["shown_general"], FIELDS["single"]

AVERAGES = 0x1d8
# In LEAGUE_AVERAGE_RATINGS: the average, its type, and the spread (a double).
PLACES = {"갭": (0x04, "<i", 0xb8), "파워": (0x08, "<i", 0xc0), "선구안": (0x0c, "<i", 0xc8),
          "삼진 회피": (0x10, "<i", 0xd0), "피홈런 억제": (0x20, "<i", 0xf0), "제구": (0x24, "<i", 0xf8),
          "BABIP": (0xa0, "<h", 0x1b8), "피BABIP": (0xa2, "<h", 0x1c0)}
STORED = (1, 150, 300, 400, 500, 600)
EFFECT = (1.0, 75.0, 375.0, 775.0, 1375.0, 2225.0)
HOMERS = (60.0, 35.0, 20.0, 12.5, 6.0, 2.0)  # the more able, the fewer
GROUND_BALL = 0xc00  # in the player's record
LEFT_OUT = (0x40, 0xb8, 0xdee)  # DB_DUMP_ENGINE::dump_players skips a player if one is set
LARGEST = 0x7fff  # of the game's 16 bits for an ability
SIDES = {"타격": ("", " (우투수 상대)", " (좌투수 상대)"), "투구": ("", " (우타자 상대)", " (좌타자 상대)")}
WANTED = {(group, name + side) for group, names in (
    ("타격", ("갭", "파워", "선구안", "삼진 회피", "BABIP")), ("투구", ("제구", "피홈런 억제", "피BABIP")))
    for name in names for side in SIDES[group]}
# Where the copies for the screen are, by the start of the 14 or 12 bytes they are made from.
SCREEN = {0xa84: 0xa30, 0xa92: 0xa3e, 0xaa0: 0xa4c, 0xb1a: 0xad2, 0xb26: 0xade, 0xb32: 0xaea}
# All that a scale can come to, and its top. Only a setting of the game keeps ratings from passing the top.
SHOWN = {"20-80": ({0.0, *(float(value) for value in range(20, 100, 5))}, 80),
         "1-100": ({float(value) for value in range(126)}, 100)}
OK, DIFFERENT, NOTHING, PARTLY, MOMENT = range(5)


class Unusable(Exception):
    """The data cannot answer the question."""


def whole(value):
    """Towards zero, like the game, but never of something that is no ability."""
    if not (math.isfinite(value) and abs(value) <= LARGEST):
        raise Unusable("계산 결과가 정상 범위를 벗어났다. 원값이나 평균표가 정상이 아니다")
    return int(value)


def over(value, by):
    """A quotient, or nothing if it cannot be one."""
    result = value / by if math.isfinite(by) and by > 0 else math.nan
    if not math.isfinite(result):  # max() and min() would pass over it
        raise Unusable("0이나 정상이 아닌 수로 나누게 된다. 원값이나 평균표가 정상이 아니다")
    return result


def effect(stored, steps=EFFECT):
    """What an ability is worth; straight lines between the steps, in the game's floats."""
    if stored < 2:
        return steps[0]
    for at in range(5):
        if stored < STORED[at + 1] or at == 4:
            part = single((stored - STORED[at]) / (STORED[at + 1] - STORED[at]))
            return (1 - part) * steps[at] + part * steps[at + 1]


def ability(worth):
    """The way back from EFFECT."""
    if worth <= EFFECT[0]:
        return 1
    for at in range(5):
        if worth < EFFECT[at + 1] or at == 4:
            if worth <= EFFECT[at]:
                return STORED[at]
            part = single((worth - EFFECT[at]) / (EFFECT[at + 1] - EFFECT[at]))
            return whole((1 - part) * STORED[at] + single(part * STORED[at + 1]) + 0.5)


def ability_of_homers(homers):
    """The way back from HOMERS. The game measures from the other end, which rounds differently."""
    if homers > HOMERS[0]:
        return 1
    for at in range(5):
        if homers > HOMERS[at + 1] or at == 4:
            if homers >= HOMERS[at]:
                return STORED[at]
            part = single((homers - HOMERS[at + 1]) / (HOMERS[at] - HOMERS[at + 1]))
            return whole((1 - part) * STORED[at + 1] + single(part * STORED[at]) + 0.5)


@functools.lru_cache(maxsize=1 << 18)  # the players share few values
def scaled(stored, average, spread):
    """scale_rating: the middle of two views of how far the ability is from the average."""
    if stored == 0:
        return 0
    if average == 0:
        return stored
    own, usual = effect(stored), effect(average)
    worth = over(own, usual) * 775.0
    lift = (over(775.0, usual) + 1) * 0.5
    root = math.sqrt(lift)
    if not math.isfinite(spread):
        raise Unusable("흩어짐이 정상이 아니다")
    spread = max(float(average // 10), spread)
    width = spread / root if stored > average else spread * root
    if width > 50:
        width = (width + 50) * 0.5
    if usual < own and lift > 1:
        worth /= root
    value = max(1.0, (ability(worth) + width * over(stored - average, spread) + 400.0) * 0.5)
    if value > 500 and value > stored:
        value = (value + max(500, stored)) * 0.5
    return whole(value)


def grounded(value, ground_balls):
    """Ground balls keep the ball in the park: at most a third fewer home runs, or twice as many."""
    homers = effect(value, HOMERS)
    if ground_balls:
        homers = max(0.0, homers / min(max(ground_balls / 54.0, 0.5), 1.5))
    return max(1, ability_of_homers(homers))


def internal(name, stored, ground_balls, average, spread):
    """average None: not relative to a league. Ground balls count even then."""
    value = stored if average is None else scaled(stored, average, spread)
    return grounded(value, ground_balls) if name == "피홈런 억제" else value


def read_averages(lines, league):
    """The averages and spreads of the league the ratings are shown relative to (league None:
    to none), and whether they stop at the top of the scale, None in files made before that
    was noted."""
    words = lines[0].split() if lines else []
    if len(words) not in (4, 6) or words[0::2] != ["relative", "league", "capped"][:len(words) // 2] or \
            not {*words[1::4]} <= {"0", "1"}:
        raise Unusable("평균표 파일이 아니다")
    capped = words[5] == "1" if words[5:] else None
    if league is None:
        if words[1] != "0":
            raise Unusable("리그 상대평가가 꺼져 있지 않다")
        return {name: (None, None) for name in PLACES}, capped
    if words[1] != "1":
        # Also while LEAGUE::calc_averages runs: it switches the setting off and on again.
        raise Unusable("리그 상대평가가 켜져 있지 않다")
    if words[3] != str(league):
        raise Unusable(f"기준 리그가 게임 설정에서 본 {league}이 아니라 {words[3]}이다")
    tables = {}
    for line in lines[1:]:
        cells = line.split()
        if len(cells) != 2 or not re.fullmatch("[0-9]+", cells[0]) or \
                not re.fullmatch(f"[0-9a-f]{{{2 * AVERAGES}}}", cells[1]):
            raise Unusable("평균표가 손상됐다")
        if cells[0] in tables:
            raise Unusable(f"리그 {cells[0]}의 평균표가 두 번 있다")
        tables[cells[0]] = bytes.fromhex(cells[1])
    if words[3] not in tables:
        raise Unusable("기준 리그의 평균표가 없다")
    found = {}
    for name, (at, form, place) in PLACES.items():
        average = struct.unpack_from(form, tables[words[3]], at)[0]
        spread = struct.unpack_from("<d", tables[words[3]], place)[0]
        # Zero is a table that was never filled; the game then leaves the ability as it is.
        if not 1 <= average <= 600 or not (math.isfinite(spread) and 0 < spread <= 600):
            raise Unusable(f"평균표의 값이 정상이 아니다: {name}")
        found[name] = average, spread
    return found, capped


def relative_fields(catalog):
    """The fields of the catalog this is about: exactly the 24 that are expected."""
    rows = [row for row in catalog if (row["분류"], row["필드"]) in WANTED]
    if len(rows) != len(WANTED) or {(row["분류"], row["필드"]) for row in rows} != WANTED:
        raise Unusable("필드 목록에 대조할 24개 필드가 한 번씩 있지 않다")
    if any(row["자료형"] != "s16" or not row["내보내기 표"] or not row["내보내기 열"] for row in rows):
        raise Unusable("필드 목록의 자료형이나 내보내기 열이 다르다")
    return rows


def read_export(path, players, columns):
    """Lines by player and why players were left out. A repeated or unreadable number of a
    player, or a missing column, spoils the whole table."""
    try:
        file = open(path, encoding="utf-8", errors="replace", newline="")
    except OSError:
        raise Unusable(f"{path.name}을 열 수 없다") from None
    lines, shifted = {}, set()
    with file:
        reader = csv.DictReader(file)
        head = reader.fieldnames or []
        lost = [column for column in ("player_id", *columns) if head.count(column) != 1]
        if lost:
            raise Unusable(f"{path.name}에 열이 없거나 두 번 있다: {', '.join(lost)}")
        seen = set()
        for row in reader:
            if not re.fullmatch("[0-9]+", row["player_id"] or ""):
                raise Unusable(f"{path.name}에 선수 번호가 아닌 것이 있다")
            player = int(row["player_id"])
            if player in seen:
                raise Unusable(f"{path.name}에 같은 선수가 두 번 있다")
            seen.add(player)
            if player not in players:
                continue  # retired: the copy holds active players only
            if None in row or None in row.values():
                shifted.add(player)
            else:
                lines[player] = row
    return lines, {"CSV에 없음": len(set(players) - seen), "칸 수가 다름": len(shifted)}


def compare(row, name, players, lines, averages, scale, capped):
    """What became of every player in one field, and who was compared."""
    offset, found, compared = int(row["위치"], 16), collections.Counter(), set()
    start = max(place for place in SCREEN if place <= offset)
    for player, line in lines.items():
        out = FIELDS["number"](line[row["내보내기 열"]])
        if out is None:
            found["빈 값"] += 1
            continue
        if out not in SHOWN[scale][0]:
            found["잘못된 값"] += 1
            continue
        stored = struct.unpack_from("<h", players[player], offset)[0]
        made = internal(name, stored, players[player][GROUND_BALL], *averages[name])
        found["대조"] += 1
        compared.add(player)
        found["척도만"] += shown_ability(stored, scale, capped) != out
        found["다름"] += shown_ability(made, scale, capped) != out
        found["화면용"] += struct.unpack_from("<h", players[player], SCREEN[start] + offset - start)[0] == made
    return found, compared


def ranges(offset, name, players, averages, scale, capped):
    """How many players went through each part of the formula, and how many would be shown
    otherwise if the average were one higher."""
    average, spread = averages[name]
    low = average is not None and effect(average) < 775.0
    found = collections.Counter()
    for record in players.values():
        stored, ground = struct.unpack_from("<h", record, offset)[0], record[GROUND_BALL]
        found["0"] += stored == 0
        found["평균까지"] += 0 < stored <= (average or 0)
        found["500까지"] += (average or 0) < stored <= 500
        found["500 초과"] += stored > 500
        found["낮은 평균"] += low and stored > average
        value = internal(name, stored, ground, average, spread)
        out = shown_ability(value, scale, capped)
        found["평균 +1"] += average is not None and \
            shown_ability(internal(name, stored, ground, average + 1, spread), scale, capped) != out
        found["맨 아래"] += out == shown_ability(1, scale, capped)
        found["상한 위"] += shown_ability(value, scale) > SHOWN[scale][1]
    return found


def left_out(table, looks, also):
    """The players who should be missing from a table: marked in both copies, or named."""
    marked = [{player for player, record in players.items() if any(record[at] for at in LEFT_OUT)}
              for players, *_ in looks]
    return marked[0] & marked[1] | also.get(table, set())


def read_also(path, tables, players):
    """Players named for one table, each with a reason."""
    also = {}
    try:
        lines = pathlib.Path(path).read_text(encoding="utf-8").splitlines() if path else []
    except (OSError, UnicodeDecodeError) as error:
        raise Unusable(f"제외 목록을 읽을 수 없다: {error.__class__.__name__}") from None
    for line in lines:
        cells = [cell.strip() for cell in line.split(",", 2)]
        if len(cells) != 3 or cells[0] not in tables or not re.fullmatch("[0-9]+", cells[1]) or not cells[2]:
            raise Unusable("제외 목록의 줄은 표,선수 번호,이유여야 한다")
        if int(cells[1]) not in players or int(cells[1]) in also.setdefault(cells[0], set()):
            raise Unusable("제외 목록의 선수가 기록에 없거나 두 번 있다")
        also[cells[0]].add(int(cells[1]))
    return also


def moments(rows, catalog, before, after, tables, scale):
    """Signs that the copies and the export are not of one moment. The fields that no league
    has to do with tell this from a wrong formula."""
    players, others = before[0], after[0]
    if before[1:] != after[1:]:
        yield "내보내기 앞뒤의 평균표나 설정이 다르다"
    if set(players) != set(others):
        yield f"내보내기 앞뒤의 선수가 다르다: {len(set(players) ^ set(others))}명"
    places = [int(row["위치"], 16) for row in rows]
    changed = sum(any(players[player][at:at + 2] != others[player][at:at + 2] for at in places) or
                  players[player][GROUND_BALL] != others[player][GROUND_BALL]
                  for player in set(players) & set(others))
    if any(any(record[at] for at in LEFT_OUT) != any(others[player][at] for at in LEFT_OUT)
           for player, record in players.items() if player in others):
        yield "내보내기 앞뒤의 제외 표시가 다르다"
    if changed:
        yield f"내보내기 앞뒤의 원값이 다르다: {changed}명"
    known = [row for row in catalog if row["대조 방법"] == "일반식" and row["내보내기 표"] in tables]
    if {row["내보내기 표"] for row in known} != set(tables):
        raise Unusable("시점을 가릴 필드가 없다")
    wrong = set()
    for row in known:
        form, at = FIELDS["TYPES"][row["자료형"]], int(row["위치"], 16)
        wrong |= {player for player, line in tables[row["내보내기 표"]][0].items()
                  if shown_general(struct.unpack_from(form, others[player], at)[0], scale, after[2])
                  != FIELDS["number"](line[row["내보내기 열"]])}
    if wrong:
        yield f"평균과 상관없는 필드도 CSV와 다르다: {len(wrong)}명"


def study(catalog, before, after, folder, league, count=0, also=None, scale="20-80"):
    """Prints the comparison and returns the exit status. before and after: paths without endings."""
    rows = relative_fields(catalog)
    looks = []
    for name in (before, after):
        try:
            players, repeated = FIELDS["read_copy"](f"{name}.copy")
            averages, capped = read_averages(pathlib.Path(f"{name}.averages").read_text().splitlines(), league)
        except (OSError, UnicodeDecodeError) as error:
            raise Unusable(f"읽을 수 없다: {error.__class__.__name__}") from None
        if repeated or not players:
            raise Unusable(f"복사한 기록에 번호가 겹치거나 선수가 없다: {repeated}")
        looks.append((players, averages, capped))
    players, averages, capped = looks[1]
    tables = {}
    for table in sorted({row["내보내기 표"] for row in rows}):
        columns = [row["내보내기 열"] for row in catalog if row["내보내기 표"] == table and
                   (row in rows or row["대조 방법"] == "일반식")]
        tables[table] = read_export(pathlib.Path(folder) / f"{table}.csv", players, columns)
        lines, why = tables[table]
        print(f"{table}: 기록 {len(players)}명 중 대조 {len(lines)}명",
              *(f"{reason} {count}명" for reason, count in why.items()), sep=" · ")
        if not lines:
            raise Unusable(f"{table}에 대조할 선수가 한 명도 없다 (전체 누락)")
    also = read_also(also, tables, players)
    wanted = {table: left_out(table, looks, also) for table in tables}
    for table, missing in wanted.items():
        print(f"{table}: 빠져야 할 선수 {len(missing)}명 (이유를 적은 {len(also.get(table, ()))}명 포함)")
    marked = left_out("", looks, {})
    if len(marked) != count:
        raise Unusable(f"게임이 빼는 선수가 미리 적은 {count}명이 아니라 {len(marked)}명이다")
    print(f"척도 {scale} · 상대평가", "끔" if league is None else "켬", "· 상한",
          {None: "기록 없음(넘을 수 있다고 본다)", False: "넘을 수 있음", True: "에서 멈춤"}[capped])
    for name, (average, spread) in averages.items() if league is not None else ():
        print(f"{name}: 리그 {league} 평균 {average}, 흩어짐 {spread:.1f}")

    print("필드 | 대조 | 제외 | 빈 값 | 잘못된 값 | 척도만 적용하면 다름 | 리그 평균까지 적용하면 다름 | 화면용 사본과 같음")
    different = invalid = 0
    short = {}
    for row in rows:
        found, compared = compare(row, row["필드"].split(" (")[0], players, tables[row["내보내기 표"]][0],
                                  averages, scale, capped)
        out = set(players) - compared
        print(row["필드"], found["대조"], len(out), found["빈 값"], found["잘못된 값"], found["척도만"], found["다름"],
              found["화면용"], sep=" | ")
        if not found["대조"]:
            raise Unusable(f"{row['필드']}: 대조한 선수가 한 명도 없다 (전체 누락)")
        different += found["다름"]
        invalid += found["잘못된 값"]
        if out != wanted[row["내보내기 표"]]:
            short[row["필드"]] = len(out - wanted[row["내보내기 표"]]), len(wanted[row["내보내기 표"]] - out)
    print(f"대조한 필드 {len(rows)}개")
    print("식의 구간 | 0 | 평균까지 | 500까지 | 500 초과 | 400보다 낮은 평균의 위쪽 | 평균이 1 높으면 표시값이 달라짐 | "
          "척도의 맨 아래 | 척도의 상한을 넘음")
    for row in rows:
        there = {player: players[player] for player in tables[row["내보내기 표"]][0]}
        found = ranges(int(row["위치"], 16), row["필드"].split(" (")[0], there, averages, scale, capped)
        print(row["필드"], *(found[part] for part in ("0", "평균까지", "500까지", "500 초과", "낮은 평균", "평균 +1",
                                                      "맨 아래", "상한 위")), sep=" | ")
    balls = [players[player][GROUND_BALL] for player in tables["players_pitching"][0]]
    print("땅볼 성향 |", *(f"{name} {sum(low <= ball <= high for ball in balls)}명" for name, low, high in (
        ("0", 0, 0), ("1~26(하한)", 1, 26), ("27~81", 27, 81), ("82 이상(상한)", 82, 255))))
    if invalid:
        raise Unusable(f"나올 수 없는 값이 있다: {invalid}개")
    signs = list(moments(rows, catalog, *looks, tables, scale))
    if signs:
        print("판정: 시점 불일치.", *signs)
        return MOMENT
    if different:
        print(f"판정: 식이 맞지 않음. 같은 시점인데 {different}개가 다르다")
        return DIFFERENT
    if short:
        print(f"판정: 일부 누락. 대조한 것은 모두 맞지만 빠질 선수와 다르게 빠진 필드가 {len(short)}개다.",
              f"까닭 없이 빠진 선수는 필드마다 최대 {max(more for more, _ in short.values())}명,",
              f"빠져야 하는데 있는 선수는 최대 {max(less for _, less in short.values())}명")
        return PARTLY
    print("판정: 모두 맞음. 빠진 선수는 빠져야 할 선수와 정확히 같다")
    return OK


def test():
    assert scaled(400, 400, 40.0) == 400 and scaled(0, 410, 40.0) == 0 and scaled(333, 0, 40.0) == 333
    for average in (385, 400, 412, 430):
        values = [scaled(value, average, 40.0) for value in range(1, 601)]
        assert scaled(average, average, 40.0) == 400 and min(values) >= 1
        # Below 400 the formula steps back a little just above the average; elsewhere it never falls.
        drops = [low - high for low, high in zip(values, values[1:]) if high < low]
        assert len(drops) <= (average < 400) and max(drops, default=0) <= 2, average
    # The same stored value is shown lower in a league with a higher average: no factor is fixed.
    assert scaled(420, 390, 40.0) > scaled(420, 410, 40.0) > scaled(420, 430, 40.0)
    # Results of this code, no real player's, when it agreed with the game on every player (12,420, 2026-04-08).
    seen = (1, 120, 260, 385, 395, 412, 455, 520, 590)
    for (average, spread), values in {
            (410, 37.5): (1, 113, 250, 373, 383, 402, 443, 509, 577),
            (390, 50.0): (4, 127, 268, 394, 403, 419, 463, 523, 594),
            (430, 70.0): (21, 119, 245, 356, 364, 381, 421, 479, 542),
            (560, 30.0): (1, 39, 160, 256, 264, 281, 315, 365, 424)}.items():
        assert tuple(scaled(value, average, spread) for value in seen) == values, average
    for value, values in {0: (1, 1, 1, 83, 120), 90: (90, 1, 90, 152, 200), 250: (250, 61, 250, 310, 344),
                          410: (410, 263, 410, 452, 471), 560: (560, 482, 560, 581, 590)}.items():
        assert tuple(grounded(value, ground) for ground in (0, 20, 54, 70, 100)) == values, value
    for step, value in zip(STORED, EFFECT):
        assert effect(step) == value and ability(value) == step
    for step, value in zip(STORED[1:-1], HOMERS[1:-1]):
        assert ability_of_homers(value) == step
    assert all(abs(ability(effect(value)) - value) <= 1 for value in range(1, 601))
    assert grounded(400, 54) == 400 and grounded(400, 80) > 400 > grounded(400, 30)
    assert grounded(0, 0) == 1  # an ability of 0 comes out as the least one, not as none

    for odd in (5e-324, 1e-310, math.nan, math.inf, -math.inf):
        for average in (1, 5, 9):
            for value in (1, 300, 600):
                try:
                    assert 1 <= scaled(value, average, odd) <= LARGEST
                except Unusable:
                    continue
    for wrong in (lambda: scaled(600, 5, 5e-324), lambda: scaled(400, 400, math.nan), lambda: scaled(1, 5, 0.0) and whole(math.nan),
                  lambda: whole(math.inf), lambda: whole(40000.0), lambda: whole(-40000.0),
                  lambda: over(1.0, 0.0), lambda: over(math.nan, 1.0)):
        try:
            wrong()
        except Unusable:
            continue
        raise AssertionError("no refusal")

    test_averages()
    test_study()
    print("relative scale (made-up numbers only): ok")


def table_of(average=410, spread=45.5):
    table = bytearray(AVERAGES)
    for at, form, place in PLACES.values():
        struct.pack_into(form, table, at, average)
        struct.pack_into("<d", table, place, spread)
    return table


def test_averages():
    table = bytearray(AVERAGES)
    for at, value in ((0x04, 411), (0x08, 412), (0x0c, 413), (0x10, 414), (0x14, 1), (0x18, 1), (0x1c, 1),
                      (0x20, 415), (0x24, 416), (0xa0, 417 | 418 << 16)):
        struct.pack_into("<i", table, at, value)
    for at in range(0xb0, AVERAGES, 8):
        struct.pack_into("<d", table, at, at)
    assert read_averages(["relative 1 league 7", "7 " + table.hex()], 7) == ({
        "갭": (411, 0xb8), "파워": (412, 0xc0), "선구안": (413, 0xc8), "삼진 회피": (414, 0xd0),
        "피홈런 억제": (415, 0xf0), "제구": (416, 0xf8), "BABIP": (417, 0x1b8), "피BABIP": (418, 0x1c0)}, None)
    head, other, line = "relative 1 league 7", "3 " + "00" * AVERAGES, "7 " + table_of().hex()
    assert set(read_averages([head, other, line], 7)[0].values()) == {(410, 45.5)}
    for capped in (False, True):
        assert read_averages([f"{head} capped {capped:d}", line], 7)[1] is capped
        assert read_averages([f"relative 0 league 7 capped {capped:d}"], None) == ({name: (None, None) for name in PLACES}, capped)
    for lines in ([head, line], [f"{head} capped 0", line], [], ["relative 2 league 7"]):
        try:
            read_averages(lines, None)
        except Unusable:
            continue
        raise AssertionError(lines)
    wrong = [[], ["player 1"], ["relative 0 league 7", line], [head], [head, other], [head, line[:-2]],
             [head, line + "00"], [head, line, line], [head, line.replace("7 ", "x ", 1)], [head, line[:-1] + "g"],
             [head, line, "3"], ["relative 1 league 3", other, line],
             [head + " capped 2", line], [head + " capped", line], [head + " other 1", line]]
    for average, spread in ((0, 40.0), (-3, 40.0), (601, 40.0), (410, 0.0), (410, -1.0), (410, math.nan),
                            (410, math.inf), (410, 1e9)):
        for name, (at, form, place) in PLACES.items():  # one bad ability is enough
            bad = table_of()
            struct.pack_into(form, bad, at, average)
            struct.pack_into("<d", bad, place, spread)
            wrong.append([head, "7 " + bad.hex()])
    for lines in wrong:
        try:
            read_averages(lines, 7)
        except Unusable:
            continue
        raise AssertionError(lines)


def test_study():
    """The whole comparison with made-up files, whole and spoiled in every way it has to notice."""
    with open(FIELDS["CATALOG"], encoding="utf-8", newline="") as file:
        catalog = list(csv.DictReader(file))
    rows = relative_fields(catalog)
    assert len(rows) == 24 and len({row["필드"].split(" (")[0] for row in rows}) == 8
    known = [row for row in catalog if row["대조 방법"] == "일반식"]
    names = sorted({row["내보내기 표"] for row in rows})
    columns = {name: [row["내보내기 열"] for row in rows + known if row["내보내기 표"] == name] for name in names}
    averages = {name: (410, 45.5) for name in PLACES}
    players, lines = {}, {name: {} for name in names}
    for player in range(1, 600):
        record = bytearray(FIELDS["RECORD"])
        record[GROUND_BALL] = 30 + player % 50
        for row in known:
            struct.pack_into(FIELDS["TYPES"][row["자료형"]], record, int(row["위치"], 16), player % 200)
            if row["내보내기 표"] in names:
                lines[row["내보내기 표"]].setdefault(player, {"player_id": player})[row["내보내기 열"]] = \
                    FIELDS["shown_general"](player % 200)
        for row in rows:
            at, name = int(row["위치"], 16), row["필드"].split(" (")[0]
            struct.pack_into("<h", record, at, player)
            start = max(place for place in SCREEN if place <= at)
            made = internal(name, player, record[GROUND_BALL], *averages[name])
            struct.pack_into("<h", record, SCREEN[start] + at - start, made)
            lines[row["내보내기 표"]][player][row["내보내기 열"]] = shown_ability(made)
        players[player] = record

    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)

        def run(after=players, changed=lambda name, text: text, table=None, late=None, left_out=0, league=7,
                before=players, fields=catalog, also=None, scale="20-80", head="relative 1 league 7", late_head=None):
            for name, people, numbers, first in (("a", before, table or table_of(), head),
                                                  ("b", after, late or table or table_of(), late_head or head)):
                (folder / f"{name}.copy").write_bytes(
                    b"".join(struct.pack("<i", player) + record for player, record in people.items()))
                (folder / f"{name}.averages").write_text(f"{first}\n7 {numbers.hex()}\n")
            for name in names:
                text = io.StringIO()
                writer = csv.DictWriter(text, ["player_id", *columns[name]], lineterminator="\n")
                writer.writeheader()
                writer.writerows(lines[name].values())
                (folder / f"{name}.csv").write_text(changed(name, text.getvalue()))
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                code = judged(fields, folder / "a", folder / "b", folder, league, left_out, also, scale)
            assert ("모두 맞음" in said.getvalue()) == (code == OK), said.getvalue()
            return code, said.getvalue()

        def part(name, change):
            """Changes one table, given and returned as lines."""
            return lambda now, text: "\n".join(change(text.splitlines())) + "\n" if now == name else text

        code, said = run()
        assert code == OK and "대조한 필드 24개" in said, said
        # 599 players worth 1 to 599: 410 up to the average, 90 up to 500 and 99 above it.
        assert said.count(" | 0 | 410 | 90 | 99 | 0 | ") == 24
        low = {name: (390, 45.5) for name in PLACES}
        assert ranges(int(rows[0]["위치"], 16), "갭", players, low, "20-80", False)["낮은 평균"] == 209
        assert all(f"{row['필드']} | 599 | 0 | 0 | 0 | " in said for row in rows) and said.count(" | 0 | 599\n") == 24
        for name in names:
            # Nobody left: no success. Somebody left out: another verdict, unless it was said before.
            for nobody in (lambda now: now[:1], lambda now: []):
                assert run(changed=part(name, nobody))[0] == NOTHING
            assert run(changed=part(name, lambda now: now[:-5]))[0] == PARTLY
            assert run(changed=part(name, lambda now: [now[0], *("9999" + line for line in now[1:])]))[0] == NOTHING
            for wrong in (lambda now: now + now[-1:],                                   # twice
                          lambda now: [now[0], "x" + now[1], *now[2:]],                 # no number
                          lambda now: [now[0].replace("_ratings_", "_", 1), *now[1:]],  # no such column
                          lambda now: [now[0] + "," + now[0].split(",")[1], *(line + ",20" for line in now[1:])]):
                assert run(changed=part(name, wrong))[0] == NOTHING
            assert run(changed=part(name, lambda now: [*now[:-1], now[-1] + ",1"]))[0] == PARTLY
            for cell, wanted in (("", PARTLY), ("x", NOTHING), ("nan", NOTHING), ("inf", NOTHING), ("-20", NOTHING),
                                 ("33", NOTHING), ("100", NOTHING)):
                def spoil(now):
                    cells = now[7].split(",")
                    return [*now[:7], ",".join([cells[0], cell, *cells[2:]]), *now[8:]]
                assert run(changed=part(name, spoil))[0] == wanted, cell
            # One field is empty for everybody: that field was not checked.
            assert run(changed=part(name, lambda now: [now[0], *(
                ",".join([line.split(",")[0], "", *line.split(",")[2:]]) for line in now[1:])]))[0] == NOTHING
            # A wrong value of one player in one field.
            def other(now):
                cells = now[300].split(",")
                return [*now[:300], ",".join([cells[0], str(int(cells[1]) + 5), *cells[2:]]), *now[301:]]
            assert run(changed=part(name, other))[0] == DIFFERENT
            # Fields no league has to do with are wrong too: another moment, not another formula.
            def older(now):
                cells = now[300].split(",")
                return [*now[:300], ",".join([*cells[:-1], str(int(cells[-1]) + 5)]), *now[301:]]
            assert run(changed=part(name, older))[0] == MOMENT
        # Each scale, stopping at its top or not, relative to a league or not: right only as what it is.
        def as_shown(scale, capped, off):
            """The export the game would have made with these settings."""
            def change(name, text):
                out = io.StringIO()
                writer = csv.DictWriter(out, ["player_id", *columns[name]], lineterminator="\n")
                writer.writeheader()
                for player, record in players.items():
                    line = {"player_id": player}
                    for row in rows + known:
                        if row["내보내기 표"] == name:
                            value = struct.unpack_from(FIELDS["TYPES"][row["자료형"]], record, int(row["위치"], 16))[0]
                            ability = row["필드"].split(" (")[0]
                            line[row["내보내기 열"]] = shown_general(value, scale, capped) if row in known else shown_ability(
                                internal(ability, value, record[GROUND_BALL], *((None, None) if off else averages[ability])),
                                scale, capped)
                    writer.writerow(line)
                return out.getvalue()
            return change
        settings = [(scale, capped, off) for scale in SHOWN for capped in (False, True) for off in (False, True)]
        for made in settings:
            for asked in settings:
                if sum(one != other for one, other in zip(made, asked)) > 1:
                    continue  # the nearest are the hardest to tell apart
                code = run(changed=as_shown(*made), head=f"relative {1 - asked[2]} league 7 capped {asked[1]:d}",
                           league=None if asked[2] else 7, scale=asked[0])[0]
                assert (code == OK) == (made == asked), (made, asked, code)
        assert run(head="relative 1 league 7 capped 0", late_head="relative 1 league 7 capped 1")[0] == MOMENT
        both = lambda name, text: "\n".join(text.splitlines()[:-5]) + "\n"
        assert run(changed=both)[0] == PARTLY and run(changed=both, left_out=5)[0] == NOTHING
        # Marked by the game, by any of the three marks: the very same players have to be missing.
        for mark in LEFT_OUT:
            people = {**players}
            for player in range(595, 600):
                people[player] = bytearray(players[player])
                people[player][mark] = 1
            same = {"before": people, "after": people}
            assert run(changed=both, left_out=5, **same)[0] == OK
            for count in (0, 4, 6):
                assert run(changed=both, left_out=count, **same)[0] == NOTHING
            assert run(left_out=5, **same)[0] == PARTLY  # they are there
            first = lambda name, text: "\n".join([text.splitlines()[0], *text.splitlines()[6:]]) + "\n"
            assert run(changed=first, left_out=5, **same)[0] == PARTLY  # as many, but others
            assert run(changed=part(names[0], lambda now: now[:-5]), left_out=5, **same)[0] == PARTLY
            assert run(changed=both, after=people, left_out=0)[0] == MOMENT  # marked in between
        # One player less in each table, but not the same one.
        one = {**players, 599: bytearray(players[599])}
        one[599][LEFT_OUT[-1]] = 1
        def apart(name, text):
            now = text.splitlines()
            return "\n".join([now[0], *now[2:]] if name == names[0] else now[:-1]) + "\n"
        assert run(changed=apart)[0] == PARTLY
        assert run(changed=apart, left_out=1, before=one, after=one)[0] == PARTLY
        # Different players in each table need to be named, with a reason.
        known = folder / "known"
        for text, wanted in ((f"{names[0]},1,made up\n{names[1]},599,made up", OK), (f"{names[0]},1,made up", PARTLY),
                             (f"{names[1]},1,made up\n{names[0]},599,made up", PARTLY),
                             (f"{names[0]},1,", NOTHING), (f"{names[0]},1", NOTHING), ("other,1,made up", NOTHING),
                             (f"{names[0]},x,made up", NOTHING), (f"{names[0]},600,made up", NOTHING),
                             (f"{names[0]},1,a\n{names[0]},1,b", NOTHING)):
            known.write_text(text)
            assert run(changed=apart, also=known)[0] == wanted, text
        assert run(also=folder / "nowhere")[0] == NOTHING

        # Averages that pass as numbers but lead nowhere: no verdict, and no crash.
        for average, spread in ((5, 5e-324), (1, 5e-324), (9, 1e-310)):
            assert run(table=table_of(average, spread))[0] == NOTHING, (average, spread)

        # Another average than the game had; another table, player or ability after the export.
        assert run(table=table_of(420))[0] == DIFFERENT
        assert run(late=table_of(411))[0] == MOMENT
        assert run(before={player: record for player, record in players.items() if player != 9})[0] == MOMENT
        for at in (GROUND_BALL, *(int(row["위치"], 16) for row in rows)):
            record = bytearray(players[9])
            record[at] += 1
            assert run(before={**players, 9: record})[0] == MOMENT, hex(at)
        assert run(league=8)[0] == NOTHING and run(table=table_of(0))[0] == NOTHING
        # The catalog has to hold all 24 fields, each once.
        for number in (catalog.index(row) for row in rows):
            assert run(fields=catalog[:number] + catalog[number + 1:])[0] == NOTHING
        assert run(fields=catalog + rows[:1])[0] == NOTHING
        for name in ("b.copy", "b.averages", f"{names[0]}.csv"):
            run()
            (folder / name).unlink()
            with contextlib.redirect_stdout(io.StringIO()):
                assert judged(catalog, folder / "a", folder / "b", folder, 7, 0) == NOTHING, name
        run()
        (folder / "b.copy").write_bytes((folder / "b.copy").read_bytes()[:-1])
        with contextlib.redirect_stdout(io.StringIO()):
            assert judged(catalog, folder / "a", folder / "b", folder, 7, 0) == NOTHING


def judged(*asked):
    try:
        return study(*asked)
    except Unusable as error:
        print("판정: 검증하지 못함.", error)
    except SystemExit as error:  # fields.py on a copy that is empty or cut short
        print("판정: 검증하지 못함.", error)
    return NOTHING


def main():
    if sys.argv[1:] == ["--test"]:
        return test()
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("before")
    parser.add_argument("after")
    parser.add_argument("folder")
    league = parser.add_mutually_exclusive_group(required=True)
    league.add_argument("--league", type=int)
    league.add_argument("--off", action="store_true")
    parser.add_argument("--scale", choices=[*SHOWN], default="20-80")
    parser.add_argument("--left-out", type=int, default=0)
    parser.add_argument("--also")
    asked = parser.parse_args()
    with open(FIELDS["CATALOG"], encoding="utf-8", newline="") as file:
        catalog = list(csv.DictReader(file))
    return judged(catalog, asked.before, asked.after, asked.folder, asked.league, asked.left_out, asked.also, asked.scale)


if __name__ == "__main__":
    sys.exit(main())
