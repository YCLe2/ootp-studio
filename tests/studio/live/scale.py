"""Checks how 27.6.90 turns stored abilities into shown ones when they are shown relative
to a league. Isolated game only; nothing in the product uses this.

usage: python3 -I scale.py COPY AVERAGES EXPORT_FOLDER
       python3 -I scale.py --test       made-up numbers only
COPY and AVERAGES are made by fields.c in one go, EXPORT_FOLDER is the save's
import_export/csv, exported by the game at the same point on the 20 to 80 scale.
Nothing is fitted: the averages and spreads are the ones the game itself held at that
moment. They differ between saves and days, so there is no constant factor to keep.
Prints counts and the averages only, never a player's values.

Read in the code: PLAYER::calculate_view_ratings, its scale_rating, and for home runs
allowed the ground ball tendency applied afterwards.
"""
import collections
import csv
import math
import pathlib
import runpy
import struct
import sys

FIELDS = runpy.run_path(str(pathlib.Path(__file__).with_name("fields.py")), run_name="fields")
shown_ability, single = FIELDS["shown_ability"], FIELDS["single"]

AVERAGES = 0x1d8
# In LEAGUE_AVERAGE_RATINGS: the average, its type, and the spread (a double).
PLACES = {"갭": (0x04, "<i", 0xb8), "파워": (0x08, "<i", 0xc0), "선구안": (0x0c, "<i", 0xc8),
          "삼진 회피": (0x10, "<i", 0xd0), "피홈런 억제": (0x20, "<i", 0xf0), "제구": (0x24, "<i", 0xf8),
          "BABIP": (0xa0, "<h", 0x1b8), "피BABIP": (0xa2, "<h", 0x1c0)}
STORED = (1, 150, 300, 400, 500, 600)
EFFECT = (1.0, 75.0, 375.0, 775.0, 1375.0, 2225.0)
HOMERS = (60.0, 35.0, 20.0, 12.5, 6.0, 2.0)  # the more able, the fewer
GROUND_BALL = 0xc00  # in the player's record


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
            return int((1 - part) * STORED[at] + single(part * STORED[at + 1]) + 0.5)


def ability_of_homers(homers):
    """The way back from HOMERS. The game measures from the other end, which rounds differently."""
    if homers > HOMERS[0]:
        return 1
    for at in range(5):
        if homers > HOMERS[at + 1] or at == 4:
            if homers >= HOMERS[at]:
                return STORED[at]
            part = single((homers - HOMERS[at + 1]) / (HOMERS[at] - HOMERS[at + 1]))
            return int((1 - part) * STORED[at + 1] + single(part * STORED[at]) + 0.5)


def scaled(stored, average, spread):
    """scale_rating: the middle of two views of how far the ability is from the average."""
    if stored == 0:
        return 0
    if average == 0:
        return stored
    own, usual = effect(stored), effect(average)
    worth = own / usual * 775.0
    lift = (775.0 / usual + 1) * 0.5
    root = math.sqrt(lift)
    spread = max(float(average // 10), spread)
    width = spread / root if stored > average else spread * root
    if width > 50:
        width = (width + 50) * 0.5
    if usual < own and lift > 1:
        worth /= root
    value = max(1.0, (ability(worth) + width * ((stored - average) / spread) + 400.0) * 0.5)
    if value > 500 and value > stored:
        value = (value + max(500, stored)) * 0.5
    return int(value)


def grounded(value, ground_balls):
    """Ground balls keep the ball in the park: at most a third fewer home runs, or twice as many."""
    homers = effect(value, HOMERS)
    if ground_balls:
        homers = max(0.0, homers / min(max(ground_balls / 54.0, 0.5), 1.5))
    return max(1, ability_of_homers(homers))


def shown(name, stored, ground_balls, average, spread):
    value = scaled(stored, average, spread)
    return shown_ability(grounded(value, ground_balls) if name == "피홈런 억제" else value)


def read_averages(lines):
    """Whether the game shows ratings relative to a league, and that league's averages and spreads."""
    words = lines[0].split()
    if len(words) != 4 or words[0] != "relative" or words[2] != "league":
        sys.exit("not a file of averages")
    if words[1] != "1":
        sys.exit("ratings are not shown relative to a league: nothing to check")
    found = [line.split()[1] for line in lines[1:] if line.split()[0] == words[3]]
    if len(found) != 1 or len(found[0]) != 2 * AVERAGES:
        sys.exit("the averages of that league are missing")
    table = bytes.fromhex(found[0])
    return {name: (struct.unpack_from(form, table, at)[0], struct.unpack_from("<d", table, spread)[0])
            for name, (at, form, spread) in PLACES.items()}


def check(rows, players, tables, averages):
    """(field, players, wrong if only the scale is applied, wrong with the league's averages)"""
    for row in rows:
        name = row["필드"].split(" (")[0]
        if row["분류"] not in ("타격", "투구") or name not in PLACES:
            continue
        offset, seen = int(row["위치"], 16), collections.Counter()
        for player, line in tables[row["내보내기 표"]].items():
            out = FIELDS["number"](line[row["내보내기 열"]])
            seen[struct.unpack_from("<h", players[player], offset)[0], players[player][GROUND_BALL], out] += 1
        yield (row["필드"], sum(seen.values()),
               sum(n for (stored, _, out), n in seen.items() if shown_ability(stored) != out),
               sum(n for (stored, ground, out), n in seen.items()
                   if shown(name, stored, ground, *averages[name]) != out))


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

    table = bytearray(AVERAGES)
    for at, value in ((0x04, 411), (0x08, 412), (0x0c, 413), (0x10, 414), (0x14, 1), (0x18, 1), (0x1c, 1),
                      (0x20, 415), (0x24, 416), (0xa0, 417 | 418 << 16)):
        struct.pack_into("<i", table, at, value)
    for at in range(0xb0, AVERAGES, 8):
        struct.pack_into("<d", table, at, at)
    assert read_averages(["relative 1 league 7", "7 " + table.hex()]) == {
        "갭": (411, 0xb8), "파워": (412, 0xc0), "선구안": (413, 0xc8), "삼진 회피": (414, 0xd0),
        "피홈런 억제": (415, 0xf0), "제구": (416, 0xf8), "BABIP": (417, 0x1b8), "피BABIP": (418, 0x1c0)}
    for name, (at, form, spread) in PLACES.items():
        struct.pack_into(form, table, at, 410)
        struct.pack_into("<d", table, spread, 45.5)
    good = ["relative 1 league 7", "3 " + "00" * AVERAGES, "7 " + table.hex()]
    averages = read_averages(good)
    assert set(averages.values()) == {(410, 45.5)}
    for bad in (["relative 0 league 7", good[2]], good[:2], [good[0], good[2][:-2]], ["player 1"], [*good, good[2]]):
        try:
            read_averages(bad)
        except SystemExit:
            continue
        raise AssertionError(bad[0])

    with open(FIELDS["CATALOG"], encoding="utf-8", newline="") as file:
        rows = [row for row in csv.DictReader(file) if row["필드"].split(" (")[0] in PLACES and row["분류"] in ("타격", "투구")]
    assert len({row["필드"].split(" (")[0] for row in rows}) == len(PLACES)
    players, tables = {}, {row["내보내기 표"]: {} for row in rows}
    for player in range(1, 600):
        record = bytearray(FIELDS["RECORD"])
        record[GROUND_BALL] = 30 + player % 50
        players[player] = record
        for row in rows:
            struct.pack_into("<h", record, int(row["위치"], 16), player)
            name = row["필드"].split(" (")[0]
            tables[row["내보내기 표"]].setdefault(player, {})[row["내보내기 열"]] = \
                str(shown(name, player, record[GROUND_BALL], *averages[name]))
    result = list(check(rows, players, tables, averages))
    assert len(result) == len(rows) and all(wrong == 0 < plain for _, _, plain, wrong in result)
    moved = {name: (average + 10, spread) for name, (average, spread) in averages.items()}
    assert all(wrong > 0 for *_, wrong in check(rows, players, tables, moved))
    print("relative scale (made-up numbers only): ok")


def main():
    if sys.argv[1:] == ["--test"]:
        return test()
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    players, _ = FIELDS["read_copy"](sys.argv[1])
    averages = read_averages(pathlib.Path(sys.argv[2]).read_text().splitlines())
    with open(FIELDS["CATALOG"], encoding="utf-8", newline="") as file:
        rows = list(csv.DictReader(file))
    tables = {}
    for name in ("players_batting", "players_pitching"):
        with open(pathlib.Path(sys.argv[3]) / f"{name}.csv", encoding="utf-8", errors="replace", newline="") as file:
            tables[name], left_out = FIELDS["read_table"](file, players)
        print(name, f"대조 {len(tables[name])}명", *(f"{why} {count}명" for why, count in left_out.items()))
    for name, (average, spread) in averages.items():
        print(f"{name}: 리그 평균 {average}, 흩어짐 {spread:.1f}")
    print("필드 | 대조 | 척도만 적용하면 다름 | 리그 평균까지 적용하면 다름")
    wrong = 0
    for name, count, plain, off in check(rows, players, tables, averages):
        print(name, count, plain, off, sep=" | ")
        wrong += off
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
