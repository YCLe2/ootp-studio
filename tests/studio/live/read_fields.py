"""Checks what the read-only Editor gets from a real game. Isolated game only.

usage: python3 -I read_fields.py VALUES COPY EXPORT_FOLDER [EARLIER]
VALUES is the output of "client SOCKET fields", COPY is made by fields.c and EXPORT_FOLDER
by the game, all at the same point. EARLIER is an older VALUES of the same day, such as from
before the save was written and the game started again. Prints counts, never a player's
values or name. Ends with 1 if anything differs.

Each value is compared with the stored one, which another tool copied out, and where the
catalog knows how the game exports it, with the exported one.
"""
import collections
import csv
import pathlib
import runpy
import struct
import sys

HERE = pathlib.Path(__file__).resolve().parent
live = runpy.run_path(str(HERE / "fields.py"), run_name="fields")
HANDS = {"1": "우", "2": "좌", "3": "양"}


def read_values(path):
    """(player, place) to value, the players, and whether all of it came."""
    lines = pathlib.Path(path).read_text().splitlines()
    values, people = {}, {}
    for line in lines:
        if line.startswith("field "):
            player, born, position, _, place, value = line.split()[1:]
            key = int(player), int(place, 16)
            if key in values:
                sys.exit("a value came twice")
            values[key] = int(value)
            people[int(player)] = born, int(position)
    return values, people, lines[-1:] == ["fields complete"]


def check(values, rows, players, tables):
    """Per field: how many equal the record, and how many were compared with the export."""
    by_place = {int(row["위치"], 16): row for row in rows}
    result = collections.defaultdict(collections.Counter)
    for (player, place), value in values.items():
        row = by_place[place]
        name = f"{row['분류']} {row['필드']}"
        count = result[name]
        count["all"] += 1
        stored = struct.unpack_from(live["TYPES"][row["자료형"]], players[player], place)[0] \
            if player in players else None
        count["record"] += value == stored
        line = tables[row["내보내기 표"]].get(player)
        method = row["대조 방법"]
        if line is None or method not in ("같음", *live["FORMULAS"]) or row["확인 수준"] != "확인":
            continue
        shown = live["FORMULAS"][method](value) if method in live["FORMULAS"] else value
        count["compared"] += 1
        count["export"] += live["number"](line[row["내보내기 열"]]) == shown
    return result


def main():
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    values, people, complete = read_values(sys.argv[1])
    players, _ = live["read_copy"](sys.argv[2])
    with open(live["CATALOG"], encoding="utf-8", newline="") as file:
        rows = list(csv.DictReader(file))
    tables = {"": {}}
    for name in sorted({row["내보내기 표"] for row in rows} - {""} | {"players"}):
        with open(pathlib.Path(sys.argv[3]) / f"{name}.csv", encoding="utf-8", errors="replace",
                  newline="") as file:
            tables[name], _ = live["read_table"](file, players)
    bad = [] if complete and values else ["the values are not complete"]
    hands = collections.Counter()
    for player, (born, position) in people.items():
        line = tables["players"].get(player)
        if line is None:
            hands["CSV에 없음"] += 1
            continue
        hands[("투수 " if position == 1 else "타자 ") + HANDS.get(line["throws"], "?") + "투"] += 1
        hands[("투수 " if position == 1 else "타자 ") + HANDS.get(line["bats"], "?") + "타"] += 1
        if "".join(f"{int(part):02d}" for part in line["date_of_birth"].split("-")) != born or \
                int(line["position"]) != position:
            bad.append("a birth date or position differs from the export")
    print(f"선수 {len(people)}명, 값 {len(values)}개", dict(sorted(hands.items())))
    total = collections.Counter()
    for name, count in check(values, rows, players, tables).items():
        total.update(count)
        if count["record"] != count["all"] or count["export"] != count["compared"]:
            bad.append(f"{name}: {dict(count)}")
    print(f"저장된 원값과 같음 {total['record']}/{total['all']}, "
          f"내보낸 값과 맞음 {total['export']}/{total['compared']}")
    if len(sys.argv) == 5:
        earlier, _, whole = read_values(sys.argv[4])
        same = sum(earlier.get(key) == value for key, value in values.items())
        print(f"앞선 조회와 같음 {same}/{len(values)}, 앞선 조회 {len(earlier)}개")
        if not whole or same != len(values) or len(earlier) != len(values):
            bad.append("not the same as before")
    print(*(bad or ["모두 맞음"]), sep="\n")
    sys.exit(bool(bad))


main()
