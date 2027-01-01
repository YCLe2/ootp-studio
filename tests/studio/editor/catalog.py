"""Checks src/studio/editor/catalog/fields.csv itself; needs neither the game nor a save.

usage: python3 -I catalog.py [--write]
The columns in EVIDENCE follow from the others by evidence(); --write stores them again.
The catalog lists candidates only: until recovery is proven (E04, E05) and #17 is
closed, no line may allow a write.
"""
import collections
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
EVIDENCE = ("위치 근거", "뜻의 근거", "환산식", "리그 상대평가", "스카우팅 평가", "연관 재계산",
            "편집 가능", "조회")
# The groups that the read-only screen has a tab for.
SCREEN = ("주루", "성격", "타격", "타격 잠재", "투구", "투구 기타", "투구 잠재", "구종", "구종 잠재", "수비")
FIRST_EDITS = (("주루", "스피드"), ("성격", "성실성"))  # plan/02-pipeline/first-edits.txt
METHOD = re.compile(r"없음|같음|역순|일반식|능력치식|(잠재|조합):0x[0-9a-f]{3}")
RECORD = 0x1500


def evidence(row):
    """What is known about a field, each question on its own. No answer stands for another."""
    result, _, why = row["대조 결과"].partition(":")
    exported, edited = row["내보내기 열"] != "", row["게임 편집 범위"] not in ("미확인", "해당 없음")
    derived = row["저장 구분"].startswith("계산값")
    rated = row["분류"] in SCREEN and row["분류"] != "성격"
    method = row["대조 방법"]
    place = "·".join(["내보내기 코드"] * exported + ["게임 편집 화면"] * edited) or "그 밖의 게임 코드"
    meaning = {"값 일치": "내보낸 값과 같음", "식 일치": "환산식까지 일치",
               "순서만 일치": "이름과 순서 일치", "불완전": "미확정: 빈 값이 있음",
               "어긋남": "미확정: 모순", "표본 부족": "미확정: 표본 부족",
               "내보내기에 없음": "추정" if row["확인 수준"] == "추정" else "미확정: 대조할 값 없음"}[result]
    if method in ("같음", "역순"):
        formula = "해당 없음(값 그대로)"
    else:
        formula = f"확인: {method}" if result == "식 일치" else "미확인"
    about = row["연관 값과 부작용"]
    if "찾지 못했다" in about:
        again = "찾지 못함"
    elif "다시 계산" in about or "함께 맞춰야" in about or "함께 바" in about:
        again = "필요"
    else:
        again = "미확인"
    if derived:
        editable = "아니오: 계산값"
    elif (row["분류"], row["필드"]) in FIRST_EDITS:
        editable = "첫 후보, 미승인"
    else:
        editable = "게임 편집 화면만 확인" if edited else "미확인"
    # The raw value may be shown where its place and meaning are certain, and it is no result
    # of a calculation. Whether it can also be converted is another question.
    certain = result in ("값 일치", "식 일치") or result == "순서만 일치" and exported and edited
    if derived:
        read = "안 함: 계산값"
    elif not certain:
        read = "안 함: 뜻 미확정"
    elif row["분류"] not in SCREEN:
        read = "안 함: 화면 없음"
    elif formula == "미확인":
        read = "원값만"
    else:
        read = "원값과 환산값" if formula.startswith("확인") else "원값"
    return dict(zip(EVIDENCE, (
        place, meaning, formula, "화면값에만 적용" if rated else "미확인" if row["분류"] in SCREEN else "해당 없음",
        "원값과 다른 추정치" if rated else "미확인" if row["분류"] in SCREEN else "해당 없음",
        again, editable, read)))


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
        elif any(row.get(key) != value for key, value in evidence(row).items()):
            yield f"{name}: evidence does not follow from the other columns"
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
    if sys.argv[1:] == ["--write"]:
        for row in rows:
            row.update(evidence(row))
        with open(CATALOG, "w", encoding="utf-8", newline="") as file:
            writer = csv.DictWriter(file, rows[0], lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)
    found = list(problems(rows))
    known = len(found)
    good = dict(rows[0], 필드="시험", 위치="0x200")  # a place no field uses
    if len(list(problems(rows + [good]))) != known:
        found.append("a correct line was refused")
    for change in ({"쓰기 허용": "예"}, {"복구 검증": "검증"}, {"위치": "0x14ff"},
                   {"위치": rows[0]["위치"]}, {"확인 수준": "추정"}, {"대조 결과": "모두 일치"}, {"대조 방법": "모름"},
                   {"조회": "원값"}, {"조회": "원값과 환산값"}, {"뜻의 근거": "환산식까지 일치"}, {"환산식": "확인: 능력치식"},
                   {"편집 가능": "예"}, {"검증 빌드": ""}, {"필드": rows[0]["필드"]}):
        if len(list(problems(rows + [dict(good, **change)]))) <= known:
            found.append(f"not noticed: {change}")
    if found:
        sys.exit("\n".join(found))
    # What may be read never rests on the level alone, nor on a formula nobody has verified.
    readable = collections.Counter(row["조회"] for row in rows)
    raw = {row["필드"].split(" (")[0] for row in rows if row["조회"] == "원값만"}
    if raw != {"파워", "갭", "선구안", "BABIP", "제구", "피홈런 억제", "피BABIP"}:
        sys.exit(f"other raw values than were reviewed: {raw}")
    if any(row["조회"].startswith("원값") and (row["저장 구분"].startswith("계산값") or "잠재" in row["필드"])
           for row in rows):
        sys.exit("a calculated value or a potential is read")
    print(f"editor field catalog: {len(rows)} fields, none writable; {dict(readable)}")


main()
