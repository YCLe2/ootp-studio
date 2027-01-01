"""Compares src/studio/editor/catalog/fields.csv with a real save. Isolated game only.

usage: python3 -I fields.py COPY EXPORT_FOLDER [--record NAME]
COPY is made by fields.c, EXPORT_FOLDER is the save's import_export/csv, exported by
the game at the same point, with ratings shown from 20 to 80. --record adds the result
to observations.csv under a new NAME, such as the save and the moment; what was seen
before is never replaced. tests/studio/editor/catalog.py --write then judges each field
by all of them. Prints counts and ranges only, never a player's values.

What a result says, and the most a field may be called because of it:
  값 일치       every exported value equals the stored one                  확인
  식 일치       every exported value is what the game's own formula gives   확인
  순서만 일치   one shown value per stored value, never falling as it
                rises; the formula is not verified                          부분 확인
  불완전        as above, but some players had no usable exported value      부분 확인
  어긋남        at least one player contradicts that                        정적 근거만
  표본 부족     too few players differ from the usual value to tell         정적 근거만
"""
import collections
import csv
import math
import pathlib
import re
import struct
import sys

RECORD = 0x1500
CATALOG = pathlib.Path(__file__).resolve().parents[3] / "src/studio/editor/catalog/fields.csv"
OBSERVATIONS = CATALOG.with_name("observations.csv")
TYPES = {"u8": "<B", "s16": "<h", "s32": "<i"}
# Players whose stored value is not the most common one, and players whose stored
# value was seen before: without the second, nothing tests that it is always shown alike.
LEAST_VARIED = 30
LEAST_REPEATED = 30
LEVELS = {"값 일치": "확인", "식 일치": "확인", "순서만 일치": "부분 확인",
          "불완전": "부분 확인", "어긋남": "정적 근거만", "표본 부족": "정적 근거만"}


def rounded(value):
    return int(value + 0.5) if value > 0 else int(value - 0.5) if value < 0 else 0


def single(value):
    """As the game's float, which moves a few values across a step."""
    return struct.unpack("<f", struct.pack("<f", value))[0]


def shown_general(value, scale="20-80", capped=False):
    """UTILITY_FUNCTIONS::get_rating_value. Without the setting that caps it, it does not stop at the top."""
    if value == 0:
        return 0
    low, high, shown = (20, 80, 20 + 5 * rounded((value - 1) / (200 / 12))) if scale == "20-80" else \
        (1, 100, 1 + int((value - 1) / 2))
    return max(low, min(shown, high) if capped else shown)


def shown_ability(value, scale="20-80", capped=False):
    """UTILITY_FUNCTIONS::get_rating_value_new: 600 bent into 250, then the above."""
    if value == 0:
        return 0
    value = min(value, 600)
    for low, high, start, end in ((1, 150, -65, 10), (150, 300, 10, 60), (300, 350, 60, 75),
                                  (350, 400, 75, 100), (400, 500, 100, 200),
                                  (500, 601, 200, 250)):
        if value < high:
            span = 149 if low == 1 else 100 if low == 500 else high - low
            part = single((value - low) / span)
            return shown_general(max(1, rounded(single(end * part) + (1 - part) * start)), scale, capped)
    raise AssertionError(value)


FORMULAS = {"일반식": shown_general, "능력치식": shown_ability}


def read_copy(path):
    """Players by ID, and how many records were left out because their ID repeats."""
    data = pathlib.Path(path).read_bytes()
    size = RECORD + 4
    if not data or len(data) % size:
        sys.exit("the copy is empty or cut short")
    ids = [struct.unpack_from("<i", data, at)[0] for at in range(0, len(data), size)]
    seen = collections.Counter(ids)
    players = {player: data[number * size + 4:(number + 1) * size]
               for number, player in enumerate(ids) if seen[player] == 1}
    return players, len(ids) - len(players)


def read_table(lines, players):
    """Lines by player, and why players of the copy were left out of the comparison."""
    rows, repeated, shifted = {}, set(), set()
    for row in csv.DictReader(lines):
        if not re.fullmatch(r"[0-9]+", row.get("player_id") or ""):
            continue
        player = int(row["player_id"])
        if player not in players:
            continue
        if None in row or None in row.values():  # a comma inside a name shifts the rest
            shifted.add(player)
        elif player in rows:
            repeated.add(player)
        else:
            rows[player] = row
    for player in repeated | shifted:
        rows.pop(player, None)
    left_out = {"칸 밀림": len(shifted), "번호 중복": len(repeated - shifted),
                "CSV에 없음": len(set(players) - set(rows) - repeated - shifted)}
    return rows, left_out


def number(text):
    """The exported number, None when blank, NaN when it is not a number."""
    if text.strip() == "":
        return None
    try:
        value = float(text)
    except ValueError:
        return math.nan
    return value if math.isfinite(value) else math.nan


def falls(shown, direction=1):
    """How many neighbouring stored values are shown in the wrong order."""
    order = sorted(shown)
    return sum(max(direction * out for out in shown[low]) >
               min(direction * out for out in shown[high])
               for low, high in zip(order, order[1:]))


def compare(row, players, table):
    """The catalog's result, sample and range of one field."""
    form = TYPES[row["자료형"]]
    method, _, extra = row["대조 방법"].partition(":")

    def at(player, offset):
        return struct.unpack_from(form, players[player], offset)[0]

    offset = int(row["위치"], 16)
    seen = [at(player, offset) for player in players]
    spread = f"{min(seen)}~{max(seen)}"
    if method == "없음":
        return "내보내기에 없음", "", spread
    groups = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    stored, blank, invalid, unlike, off_formula = collections.Counter(), 0, 0, 0, 0
    formula = FORMULAS["능력치식" if method == "잠재" else method] \
        if method in FORMULAS or method == "잠재" else None
    for player, line in table.items():
        out = number(line[row["내보내기 열"]])
        if out is None:
            blank += 1
            continue
        if math.isnan(out):
            invalid += 1
            continue
        value, group = at(player, offset), 0
        if method == "잠재":  # the export never shows a potential below the present value
            value = max(value, at(player, int(extra, 16)))
        elif method == "조합":  # shown together with a second value: judged where that is equal
            group = players[player][int(extra, 16)]
        stored[value, group] += 1
        groups[group][value][out] += 1
        unlike += value != out
        off_formula += formula is not None and formula(value) != out
    good = sum(stored.values())
    varied = good - max(collections.Counter(
        {value: sum(n for (v, _), n in stored.items() if v == value)
         for value, _ in stored}).values(), default=0)
    repeated = good - len(stored)
    sample = f"정상 {good}·빈 값 {blank}·잘못된 값 {invalid}·값이 다른 {varied}·반복 {repeated}"
    mixed = sum(sum(outs.values()) - max(outs.values())
                for shown in groups.values() for outs in shown.values())
    wrong_order = sum(falls(shown, -1 if method == "역순" else 1) for shown in groups.values())
    if method == "같음":
        contradiction = f"값이 다른 {unlike}명" if unlike else ""
        result = "값 일치"
    else:
        contradiction = f"같은 원값에 다른 표시값 {mixed}명·순서 뒤바뀜 {wrong_order}곳" \
            if mixed or wrong_order else ""
        result = "식 일치" if formula and not off_formula else "순서만 일치"
    if contradiction:
        return f"어긋남: {contradiction}", sample, spread
    if varied < LEAST_VARIED or repeated < LEAST_REPEATED:
        return "표본 부족", sample, spread
    if blank or invalid:
        return f"불완전: {result}", sample, spread
    if result == "순서만 일치":
        result += f": 식과 다른 {off_formula}명" if formula else ": 식을 모름"
    return result, sample, spread


def record(path, name, rows):
    """Adds one observation of every field; an earlier one of that name stays as it is."""
    with open(path, encoding="utf-8", newline="") as file:
        reader = csv.DictReader(file)
        columns = reader.fieldnames
        if not name.strip() or any(line["관찰"] == name for line in reader):
            sys.exit(f"already recorded or no name: {name}")
    with open(path, "a", encoding="utf-8", newline="") as file:
        csv.DictWriter(file, columns, extrasaction="ignore", lineterminator="\n").writerows(
            dict(row, 관찰=name) for row in rows)


def main():
    if len(sys.argv) != 3 and (len(sys.argv) != 5 or sys.argv[3] != "--record"):
        sys.exit(__doc__)
    players, repeated = read_copy(sys.argv[1])
    print(f"복사한 기록 {len(players) + repeated}개, 번호 중복으로 뺀 기록 {repeated}개")
    with open(CATALOG, encoding="utf-8", newline="") as file:
        rows = list(csv.DictReader(file))
    tables = {"": {}}
    for name in sorted({row["내보내기 표"] for row in rows} - {""}):
        path = pathlib.Path(sys.argv[2]) / f"{name}.csv"
        with open(path, encoding="utf-8", errors="replace", newline="") as file:
            tables[name], left_out = read_table(file, players)
        print(name, f"대조 {len(tables[name])}명",
              *(f"{why} {count}명" for why, count in left_out.items()))
    for row in rows:
        row["대조 결과"], row["표본"], row["관찰 범위"] = \
            compare(row, players, tables[row["내보내기 표"]])
        row["확인 수준"] = LEVELS.get(row["대조 결과"].partition(":")[0], row["확인 수준"])
        print(row["분류"], row["필드"], row["위치"], row["확인 수준"], row["대조 결과"],
              row["표본"], sep="\t")
    print(dict(collections.Counter(row["확인 수준"] for row in rows)))
    if sys.argv[3:]:
        record(OBSERVATIONS, sys.argv[4], rows)


if __name__ == "__main__":
    main()
