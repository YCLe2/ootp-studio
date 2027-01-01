"""Regression tests of tests/studio/live/fields.py with made-up players. No game or save."""
import importlib.util
import io
import pathlib
import struct
import tempfile

PATH = pathlib.Path(__file__).resolve().parents[1] / "live/fields.py"
spec = importlib.util.spec_from_file_location("fields", PATH)
fields = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fields)


def record(value, other=0):
    data = bytearray(fields.RECORD)
    struct.pack_into("<h", data, 0x100, value)
    struct.pack_into("<h", data, 0x102, other)
    return bytes(data)


def result(pairs, method="같음", other=()):
    """pairs: stored value and exported text, one player each."""
    others = list(other) or [0] * len(pairs)
    players = {n: record(value, others[n]) for n, (value, _) in enumerate(pairs)}
    text = "player_id,x\n" + "".join(f"{n},{out}\n" for n, (_, out) in enumerate(pairs))
    table, _ = fields.read_table(io.StringIO(text), players)
    row = {"자료형": "s16", "위치": "0x100", "내보내기 열": "x", "대조 방법": method}
    return fields.compare(row, players, table)[:2]


def tag(*args, **more):
    return result(*args, **more)[0].partition(":")[0]


SAME = [(n % 40, n % 40) for n in range(200)]

# A blank is not zero, and neither is text that is no number.
assert tag(SAME) == "값 일치"
found, sample = result([(0, "")] * 100 + SAME)
assert found == "불완전: 값 일치" and "정상 200·빈 값 100·잘못된 값 0" in sample
assert tag([(0, "")] * 200) == "표본 부족"
assert "정상 0·빈 값 200" in result([(0, "")] * 200)[1]
for text in ("x", "nan", "inf"):
    found, sample = result(SAME + [(0, text)])
    assert found == "불완전: 값 일치" and "잘못된 값 1" in sample, text
assert tag(SAME + [(3, 4)]) == "어긋남"
assert tag(SAME + [(3, 4), (0, "")]) == "어긋남"

# An observation is added; one of the same name is never replaced.
with tempfile.TemporaryDirectory() as folder:
    path = pathlib.Path(folder) / "seen.csv"
    path.write_text("관찰,필드,대조 결과\n첫째,가,값 일치\n", encoding="utf-8")
    fields.record(path, "둘째", [{"필드": "가", "대조 결과": "어긋남", "위치": "0x1"}])
    both = path.read_text(encoding="utf-8")
    assert both == "관찰,필드,대조 결과\n첫째,가,값 일치\n둘째,가,어긋남\n"
    for name in ("첫째", "둘째", " "):
        try:
            fields.record(path, name, [{"필드": "가", "대조 결과": "식 일치"}])
        except SystemExit:
            pass
        else:
            raise AssertionError(name)
    assert path.read_text(encoding="utf-8") == both

# The same shown value each time is not enough: the order must hold as well.
assert tag([(n % 3, (10, 30, 20)[n % 3]) for n in range(200)], "능력치식") == "어긋남"
assert result([(n % 3, (10, 20, 20)[n % 3]) for n in range(200)], "능력치식")[0] == \
    "순서만 일치: 식과 다른 67명"
assert tag([(5, 20)] * 100 + [(5, 25)] + [(9, 30)] * 100, "능력치식") == "어긋남"
assert tag([(n % 3, (30, 20, 20)[n % 3]) for n in range(200)], "역순") == "순서만 일치"
assert tag([(n % 3, (10, 20, 30)[n % 3]) for n in range(200)], "역순") == "어긋남"

# The game's own formula, with several stored values sharing a shown one.
general = [(n, fields.shown_general(n)) for n in range(256)]
assert tag(general * 2, "일반식") == "식 일치"
assert tag(general * 2 + [(1, 25)], "일반식") == "어긋남"
assert [fields.shown_general(n) for n in (0, 1, 9, 10, 100, 200, 240)] == \
    [0, 20, 20, 25, 50, 80, 90]
ability = [fields.shown_ability(n) for n in range(601)]
assert ability == sorted(ability) and ability[0] == 0 and ability[1] == ability[150] - 5 == 20
assert fields.shown_ability(700) == ability[600]
# Only right with the game's single precision.
assert [ability[n] for n in (351, 385, 519, 553, 585)] == [45, 50, 85, 90, 90]

# Few players off the usual value, or none seen twice, prove little.
assert tag([(0, 0)] * 500 + [(n, n) for n in range(1, 30)]) == "표본 부족"
assert tag([(0, 0)] * 500 + [(n, n) for n in range(1, 31)]) == "값 일치"
assert tag([(n, n) for n in range(200)]) == "표본 부족"
assert tag([(7, 7)] * 500) == "표본 부족"

# A potential is shown as the present value when that is higher.
low = [(n % 100, fields.shown_ability(max(n % 100, 90))) for n in range(400)]
assert tag(low, "잠재:0x102", other=[90] * 400) == "식 일치"
assert tag(low, "능력치식") != "식 일치"

# A value shown together with another one is judged where the other is equal.
mixed = [(n % 20, n % 20 + 50 * (n % 2)) for n in range(400)]
assert tag(mixed, "조합:0x102", other=[n % 2 for n in range(400)]) == "순서만 일치"
mixed = [(n // 2 % 20, n // 2 % 20 + 50 * (n % 2)) for n in range(400)]
assert tag(mixed, "조합:0x102", other=[n % 2 for n in range(400)]) == "순서만 일치"
assert tag(mixed, "조합:0x102") == "어긋남"

# A repeated ID never replaces a line; every player left out is counted.
players = {n: record(n) for n in range(1, 6)}
table, left_out = fields.read_table(io.StringIO(
    "player_id,name,x\n1,a,1\n2,b,2\n2,b,9\n3,c,d,3\n4,e,4\n9,f,9\nx,g,1\n"), players)
assert sorted(table) == [1, 4]
assert left_out == {"칸 밀림": 1, "번호 중복": 1, "CSV에 없음": 1}
with tempfile.TemporaryDirectory() as folder:
    path = pathlib.Path(folder) / "copy"
    path.write_bytes(b"".join(struct.pack("<i", n) + record(n) for n in (1, 2, 2, 3)))
    players, repeated = fields.read_copy(path)
    assert sorted(players) == [1, 3] and repeated == 2

print("editor field comparison: ok")
