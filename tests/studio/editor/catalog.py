"""Checks src/studio/editor/catalog/fields.csv itself; needs neither the game nor a save.

The catalog lists candidates only: until recovery is proven (E04, E05) and #17 is
closed, no line may allow a write.
"""
import csv
import pathlib
import re
import sys

CATALOG = pathlib.Path(__file__).resolve().parents[3] / "src/studio/editor/catalog/fields.csv"
SIZES = {"u8": 1, "s16": 2, "s32": 4}
# The most a comparison result allows; tests/studio/live/fields.py says what each means.
LEVELS = {"값 일치": ("확인",), "식 일치": ("확인",), "순서만 일치": ("부분 확인",),
          "불완전": ("부분 확인",), "어긋남": ("정적 근거만",), "표본 부족": ("정적 근거만",),
          "내보내기에 없음": ("정적 근거만", "추정")}
METHOD = re.compile(r"없음|같음|역순|일반식|능력치식|(잠재|조합):0x[0-9a-f]{3}")
RECORD = 0x1500


def problems(rows):
    used, names = {}, set()
    for number, row in enumerate(rows, 2):
        if None in row or None in row.values():
            yield f"line {number}: wrong number of columns"
            continue
        name = f"line {number} ({row['필드']})"
        if (row["분류"], row["필드"]) in names:
            yield f"{name}: listed twice"
        names.add((row["분류"], row["필드"]))
        if row["쓰기 허용"] != "아니오" or row["복구 검증"] != "미검증":
            yield f"{name}: writing is not approved"
        if row["공개 구분"] not in ("공개", "숨김") or not row["검증 빌드"]:
            yield f"{name}: visibility or build missing"
        if row["확인 수준"] not in LEVELS.get(row["대조 결과"].partition(":")[0], ()):
            yield f"{name}: level does not follow from the comparison"
        if not METHOD.fullmatch(row["대조 방법"]) or \
                (row["대조 방법"] == "없음") != (row["내보내기 열"] == ""):
            yield f"{name}: comparison method"
        if row["자료형"] not in SIZES or not re.fullmatch("0x[0-9a-f]{3}", row["위치"]):
            yield f"{name}: type or place"
            continue
        start, size = int(row["위치"], 16), SIZES[row["자료형"]]
        if start % size or start + size > RECORD:
            yield f"{name}: place out of range or misaligned"
        for byte in range(start, start + size):
            if byte in used:
                yield f"{name}: overlaps {used[byte]}"
                break
            used[byte] = row["필드"]
    for kind in ("공개", "숨김"):
        if not any(r["공개 구분"] == kind and r["확인 수준"] == "확인" and r["저장 구분"] == "원값"
                   for r in rows):
            yield f"no confirmed field: {kind}"


def main():
    with open(CATALOG, encoding="utf-8", newline="") as file:
        rows = list(csv.DictReader(file))
    found = list(problems(rows))
    known = len(found)
    good = dict(rows[0], 필드="시험", 위치="0x200")  # a place no field uses
    if len(list(problems(rows + [good]))) != known:
        found.append("a correct line was refused")
    for change in ({"쓰기 허용": "예"}, {"복구 검증": "검증"}, {"위치": "0x14ff"},
                   {"위치": rows[0]["위치"]}, {"확인 수준": "추정"}, {"대조 결과": "모두 일치"}, {"대조 방법": "모름"},
                   {"검증 빌드": ""}, {"필드": rows[0]["필드"]}):
        if len(list(problems(rows + [dict(good, **change)]))) <= known:
            found.append(f"not noticed: {change}")
    if found:
        sys.exit("\n".join(found))
    print(f"editor field catalog: {len(rows)} fields, none writable")


main()
