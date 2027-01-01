"""Checks what the read-only Editor gets from a real game. Isolated game only.

usage: python3 -I read_fields.py VALUES COPY (--export FOLDER | --no-export REASON)
                                 [--earlier VALUES [--reloaded]] [--protocol N]
VALUES is the output of "client SOCKET fields", COPY is made by fields.c and FOLDER by the
game, all at the same point. --earlier is an older VALUES of the same day; --reloaded says
that the save was loaded again in between, so that its generation must be another one.
--protocol is for a VALUES written before the client noted it, which is never complete.
Prints counts, never a player's values or name.

What has to be there is worked out here, from the protocol version and the catalog, and not
from what came: every player of the club in COPY, and every field of that version, once and
in its group. Each value is compared with the stored one, which another tool copied out, and
where the catalog knows how the game exports it, with the exported one.

Ends with 0 if both hold, 3 if the raw values hold and the game offered no export to compare
with, and 1 for anything else. An export that was named but lacks anything needed is 1.
"""
import argparse
import collections
import csv
import pathlib
import re
import runpy
import struct
import sys

HERE = pathlib.Path(__file__).resolve().parent
live = runpy.run_path(str(HERE / "fields.py"), run_name="fields")
HANDS = {"1": "우", "2": "좌", "3": "양"}
GROUPS = {"주루": 1, "성격": 1, "타격": 2, "투구": 3, "투구 기타": 3, "수비": 4}
# How many fields each version of the protocol sends, and the abilities that came later.
SENT = {5: 53, 6: 74}
ADDED_IN_6 = ("파워", "갭", "선구안", "BABIP", "제구", "피홈런 억제", "피BABIP")
ROW = re.compile(r"field (-?\d+) (\d+) (-?\d+) (\d+) 0x([0-9a-f]+) (-?\d+)")
WHO = re.compile(r"(start|end) organization (-?\d+) team (-?\d+) date (\d+) generation ([0-9a-f]+)")
OLD_WHO = re.compile(r"organization (-?\d+) team (-?\d+) date (\d+)(?: generation ([0-9a-f]+))?")
# In the record: src/studio/shared/connection/game_host.c
BIRTH, FREE_AGENT, TEAM, DELETED, POSITION = 0x38, 0x41, 0x58, 0xb8, 0xcb0


def expected(rows, protocol):
    """Group of every place that this version sends."""
    if protocol not in SENT:
        sys.exit(f"no list of fields for protocol {protocol}")
    count = SENT[protocol]
    places = {int(row["위치"], 16): GROUPS[row["분류"]] for row in rows
              if row["조회"].startswith("원값") and (protocol > 5 or row["필드"].split(" (")[0] not in ADDED_IN_6)}
    if len(places) != count:
        sys.exit(f"the catalog no longer has the {count} fields of protocol {protocol}")
    return places


def read_run(path, rows, protocol=None):
    """One output of the client, and everything that is wrong with it on its own."""
    run = {"who": {}, "roster": {}, "people": {}, "values": {}, "protocol": None}
    bad, count, code = [], None, None
    lines = pathlib.Path(path).read_text().splitlines()
    for line in lines:
        words = line.split()
        if match := ROW.fullmatch(line):
            player, born, position, group, place, value = match.groups()
            player, place = int(player), int(place, 16)
            run["people"].setdefault(player, set()).add((int(born), int(position)))
            if (player, place) in run["values"]:
                bad.append("같은 값이 두 번 왔다")
            else:
                run["values"][player, place] = int(group), int(value)
        elif match := WHO.fullmatch(line):
            if match[1] in run["who"]:
                bad.append("세이브 표시가 두 번 나왔다")
            run["who"][match[1]] = (*map(int, match.groups()[1:4]), int(match[5], 16))
        elif match := OLD_WHO.fullmatch(line):
            run["who"]["start"] = (*map(int, match.groups()[:3]), int(match[4] or "0", 16))
        elif match := re.fullmatch(r"player (-?\d+) born (\d+)", line):
            if int(match[1]) in run["roster"]:
                bad.append("명단에 같은 선수가 두 번 있다")
            run["roster"][int(match[1])] = int(match[2])
        elif match := re.fullmatch(r"roster code (\d+) count (\d+)( \(truncated\))?", line):
            code, count = int(match[1]), int(match[2])
            if match[3]:
                bad.append("명단이 잘렸다")
        elif match := re.fullmatch(r"protocol (\d+)", line):
            if run["protocol"] is not None:
                bad.append("프로토콜 버전이 두 번 나왔다")
            run["protocol"] = int(match[1])
        elif line not in ("status code 1", "fields complete"):
            bad.append("읽을 수 없는 줄: " + (words[0] if words else "빈 줄"))
    if run["protocol"] is None:
        bad.append("프로토콜 버전이 기록되지 않았다")
        run["protocol"] = protocol
    if lines.count("status code 1") != 1 or lines[-1:] != ["fields complete"]:
        bad.append("처음이나 끝이 없다")
    start, end = run["who"].get("start"), run["who"].get("end")
    if start is None or end is None or 0 in (start[3], end[3]):
        bad.append("시작과 끝의 세이브 표시(구단, 날짜, 세대)가 다 있지 않다")
    elif start != end:
        bad.append("읽는 동안 세이브가 바뀌었다")
    if code != 1 or not run["roster"] or count != len(run["roster"]):
        bad.append("명단이 없거나 선수 수가 맞지 않는다")
    if set(run["people"]) != set(run["roster"]):
        bad.append(f"명단과 조회한 선수가 다르다: 조회 안 됨 {len(set(run['roster']) - set(run['people']))}명, "
                   f"명단에 없음 {len(set(run['people']) - set(run['roster']))}명")
    if any(len(seen) != 1 for seen in run["people"].values()):
        bad.append("한 선수의 행마다 생년월일이나 포지션이 다르다")
    if any(run["roster"].get(player, born) != born
           for player, seen in run["people"].items() for born, _ in seen):
        bad.append("명단과 조회한 값의 생년월일이 다르다")
    run["places"] = places = expected(rows, run["protocol"])
    wanted = {(player, place) for player in run["roster"] or run["people"] for place in places}
    lacking, extra = wanted - set(run["values"]), set(run["values"]) - wanted
    if lacking or extra:
        groups = collections.Counter(places[place] for _, place in lacking)
        bad.append(f"값이 빠졌거나 남는다: 빠짐 {len(lacking)}개 (분류별 {dict(sorted(groups.items()))}), "
                   f"남음 {len(extra)}개")
    if any(places.get(place, group) != group for (_, place), (group, _) in run["values"].items()):
        bad.append("분류 번호와 필드 위치가 맞지 않는다")
    return run, bad


def at(record, form, offset):
    return struct.unpack_from(form, record, offset)[0]


def birth(record):
    year, day, month = struct.unpack_from("<hBB", record, BIRTH)
    return year * 10000 + month * 100 + day


def check_record(run, rows, players):
    """Who is on the club and every value, against the copied records."""
    bad, equal = [], 0
    team = run["who"].get("start", (None, None))[1]
    club = {player for player, record in players.items() if at(record, "<i", TEAM) == team
            and not record[FREE_AGENT] and not record[DELETED]}
    if club != set(run["people"]):
        bad.append(f"기록의 담당 구단 선수와 다르다: 조회 안 됨 {len(club - set(run['people']))}명, "
                   f"구단에 없음 {len(set(run['people']) - club)}명")
    for player, seen in run["people"].items():
        if player in players and seen != {(birth(players[player]), players[player][POSITION])}:
            bad.append("기록과 생년월일이나 포지션이 다르다")
    by_place = {int(row["위치"], 16): row for row in rows}
    unlike = collections.Counter()
    for (player, place), (_, value) in run["values"].items():
        row = by_place.get(place)
        if row and player in players and \
                at(players[player], live["TYPES"][row["자료형"]], place) == value:
            equal += 1
        else:
            unlike[f"{row['분류']} {row['필드']}" if row else hex(place)] += 1
    bad += [f"기록과 다른 값: {name} {count}개" for name, count in unlike.items()]
    return bad, equal


def check_export(run, rows, players, folder):
    """Every comparable value against the export. Anything not found there is an error."""
    bad, equal, hands = [], 0, collections.Counter()
    fields = [row for row in rows if int(row["위치"], 16) in run["places"]
              and row["확인 수준"] == "확인" and row["대조 방법"] in ("같음", *live["FORMULAS"])]
    tables = {}
    for name in sorted({row["내보내기 표"] for row in fields} | {"players"}):
        with open(pathlib.Path(folder) / f"{name}.csv", encoding="utf-8", errors="replace",
                  newline="") as file:
            tables[name], _ = live["read_table"](file, players)
    team = run["who"].get("start", (None, None))[1]
    if {player for player, line in tables["players"].items() if line["team_id"] == str(team)} != \
            set(run["people"]):
        bad.append("CSV의 담당 구단 선수와 다르다")
    for player, seen in run["people"].items():
        line = tables["players"].get(player)
        if line is None:
            continue
        born = [int(part) for part in line["date_of_birth"].split("-")]
        if seen != {(born[0] * 10000 + born[1] * 100 + born[2], int(line["position"]))}:
            bad.append("CSV와 생년월일이나 포지션이 다르다")
        kind = "투수" if line["position"] == "1" else "타자"
        hands[f"{kind} {HANDS.get(line['throws'], '?')}투"] += 1
        hands[f"{kind} {HANDS.get(line['bats'], '?')}타"] += 1
    wanted = len(run["roster"]) * len(fields)
    compared, unlike = 0, collections.Counter()
    for player in run["roster"]:
        for row in fields:
            line = tables[row["내보내기 표"]].get(player)
            value = run["values"].get((player, int(row["위치"], 16)))
            if line is None or value is None:
                continue
            method = row["대조 방법"]
            shown = live["FORMULAS"][method](value[1]) if method in live["FORMULAS"] else value[1]
            compared += 1
            if live["number"](line[row["내보내기 열"]]) == shown:
                equal += 1
            else:
                unlike[f"{row['분류']} {row['필드']}"] += 1
    if compared != wanted or wanted == 0:
        bad.append(f"CSV와 대조해야 할 값이 빠졌다: {compared}/{wanted}")
    bad += [f"CSV와 다른 값: {name} {count}개" for name, count in unlike.items()]
    print("표본", dict(sorted(hands.items())))
    print(f"CSV와 맞음 {equal}/{wanted} (필드 {len(fields)}개. 나머지 "
          f"{len(run['places']) - len(fields)}개는 환산이 확인되지 않아 원값만 대조한다)")
    return bad


def check_earlier(run, earlier, reloaded):
    bad = []
    now, then = (r["who"].get("start") for r in (run, earlier))
    if now is None or then is None or now[:3] != then[:3]:
        bad.append("앞선 조회와 구단이나 날짜가 다르다")
    elif 0 in (now[3], then[3]):
        bad.append("앞선 조회와 세대를 비교할 수 없다")
    elif (now[3] != then[3]) != reloaded:
        bad.append("앞선 조회와 세대가 " + ("같다: 다시 읽은 세이브가 아니다" if reloaded else "다르다"))
    if run["protocol"] != earlier["protocol"]:
        bad.append("앞선 조회와 프로토콜 버전이 다르다")
    if run["people"] != earlier["people"]:
        bad.append("앞선 조회와 선수, 생년월일이나 포지션이 다르다")
    same = sum(earlier["values"].get(key) == value for key, value in run["values"].items())
    print(f"앞선 조회와 같음 {same}/{len(run['values'])}, 앞선 조회 {len(earlier['values'])}개")
    if run["values"] != earlier["values"]:
        bad.append("앞선 조회와 값이 다르다")
    return bad


def main(arguments):
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("values")
    parser.add_argument("copy")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--export")
    source.add_argument("--no-export", metavar="REASON")
    parser.add_argument("--earlier")
    parser.add_argument("--reloaded", action="store_true")
    parser.add_argument("--protocol", type=int)
    given = parser.parse_args(arguments)
    if given.no_export is not None and not given.no_export.strip():
        parser.error("say why there is no export")
    with open(live["CATALOG"], encoding="utf-8", newline="") as file:
        rows = list(csv.DictReader(file))
    players, _ = live["read_copy"](given.copy)
    run, bad = read_run(given.values, rows, given.protocol)
    print(f"프로토콜 {run['protocol']}, 명단 {len(run['roster'])}명, 조회한 선수 {len(run['people'])}명, "
          f"값 {len(run['values'])}/{len(run['roster']) * len(run['places'])}개")
    found, equal = check_record(run, rows, players)
    bad += found
    print(f"기록의 원값과 같음 {equal}/{len(run['values'])}")
    if given.export:
        bad += check_export(run, rows, players, given.export)
    if given.earlier:
        earlier, wrong = read_run(given.earlier, rows, given.protocol)
        bad += [f"앞선 조회: {text}" for text in wrong] + check_earlier(run, earlier, given.reloaded)
    if bad:
        print("판정: 실패", *(f"  {text} ({count}회)" if count > 1 else f"  {text}"
                              for text, count in collections.Counter(bad).items()), sep="\n")
        return 1
    if given.export:
        print("판정: 원값과 CSV 모두 맞음")
        return 0
    print(f"판정: 원값만 맞음. CSV 대조는 하지 않았다: {given.no_export}")
    return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
