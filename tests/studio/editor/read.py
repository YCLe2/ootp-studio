"""Checks tests/studio/live/read_fields.py with made-up records: it must notice every difference."""
import contextlib
import csv
import io
import pathlib
import runpy
import struct
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[3]
TOOL = ROOT / "tests/studio/live/read_fields.py"
tool = runpy.run_path(str(TOOL), run_name="read_fields")
live = tool["live"]
with open(live["CATALOG"], encoding="utf-8", newline="") as file:
    CATALOG = list(csv.DictReader(file))
PLACES = tool["expected"](CATALOG, 6)
ROWS = [row for row in CATALOG if int(row["위치"], 16) in PLACES]
PLAYERS = {11: 7, 12: 7, 13: 1}  # and their positions
OTHER = 14  # plays for another club
WHO = "organization 5 team 5 date 20260408 generation"


def raw(player, number):
    return 20 + (player * 31 + number * 17) % 180


def output(rows=ROWS, protocol=6):
    """What the client prints, as a list to be spoiled."""
    return [f"protocol {protocol}", "status code 1", f"start {WHO} a1", "roster code 1 count 3",
            *(f"player {p} born 19990102" for p in PLAYERS),
            *(f"field {p} 19990102 {position} {PLACES[int(row['위치'], 16)]} {row['위치']} "
              f"{raw(p, ROWS.index(row))}" for p, position in PLAYERS.items() for row in rows),
            f"end {WHO} a1", "fields complete"]


def main():
    with tempfile.TemporaryDirectory() as name:
        folder = pathlib.Path(name)

        def copy(change=lambda player, record: None):
            data = b""
            for player in (*PLAYERS, OTHER):
                record = bytearray(live["RECORD"])
                for number, row in enumerate(ROWS):
                    struct.pack_into(live["TYPES"][row["자료형"]], record, int(row["위치"], 16), raw(player, number))
                struct.pack_into("<hBB", record, tool["BIRTH"], 1999, 2, 1)
                struct.pack_into("<i", record, tool["TEAM"], 5 if player in PLAYERS else 6)
                record[tool["POSITION"]] = PLAYERS.get(player, 7)
                change(player, record)
                data += struct.pack("<i", player) + record
            (folder / "copy").write_bytes(data)

        def export(wrong=None, born="1999-1-2", leave_out=lambda table, player: False, team=5):
            for table in {row["내보내기 표"] for row in CATALOG} - {""} | {"players"}:
                columns = {row["내보내기 열"]: (number, row) for number, row in enumerate(ROWS)
                           if row["내보내기 표"] == table}
                with open(folder / f"{table}.csv", "w", encoding="utf-8", newline="") as out:
                    extra = ["position", "date_of_birth", "bats", "throws", "team_id"] if table == "players" else []
                    writer = csv.writer(out)
                    writer.writerow(["player_id", *extra, *columns])
                    for p, position in PLAYERS.items():
                        if leave_out(table, p):
                            continue
                        shown = [live["FORMULAS"].get(row["대조 방법"], int)(raw(p, number)) + (wrong == (p, number))
                                 for number, row in columns.values()]
                        writer.writerow([p, *([position, born, p % 3 + 1, 1, team] if extra else []), *shown])

        def run(lines, *more, export=True):
            (folder / "values").write_text("\n".join(lines) + "\n")
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                code = tool["main"]([str(folder / "values"), str(folder / "copy"),
                                     *(["--export", str(folder)] if export else ["--no-export", "챌린지 모드"]),
                                     *map(str, more)])
            return code, said.getvalue()

        def refused(why, lines, *more, **options):
            code, said = run(lines, *more, **options)
            assert code == 1 and why in said and "모두 맞음" not in said and "원값만 맞음" not in said, (why, code, said)

        def changed(old, new, count=-1):
            lines = "\n".join(output())
            assert old in lines, old
            return lines.replace(old, new, count).split("\n")

        copy()
        export()
        code, said = run(output())
        assert code == 0 and "판정: 원값과 CSV 모두 맞음" in said and f"{3 * 74}/{3 * 74}" in said, said
        assert subprocess.run([sys.executable, "-I", str(TOOL), str(folder / "values"), str(folder / "copy"),
                               "--export", str(folder)], capture_output=True).returncode == 0
        # Nothing exported is a verdict of its own, and it has to be said beforehand.
        code, said = run(output(), export=False)
        assert code == 3 and "판정: 원값만 맞음. CSV 대조는 하지 않았다: 챌린지 모드" in said and "CSV와 맞음" not in said
        old = [row for row in ROWS if row["필드"].split(" (")[0] not in tool["ADDED_IN_6"]]
        assert len(old) == 53 and run(output(old, 5))[0] == 0
        refused("값이 빠졌거나 남는다", output(old, 6))
        refused("값이 빠졌거나 남는다", output(ROWS, 5))

        # The three cases of work order 013: one value gone, another birth date in some rows
        # of a player before right ones, and an export of nothing but headings.
        first = next(n for n, line in enumerate(output()) if line.startswith("field "))
        for number in range(3 * len(ROWS)):
            lines = output()
            del lines[first + number]
            refused("빠짐 1개", lines)
            refused("빠짐 1개", lines, export=False)
        for old_text, new_text in (("field 11 19990102", "field 11 19990103"), ("field 11 19990102 7", "field 11 19990102 8")):
            refused("행마다 생년월일이나 포지션이 다르다", changed(old_text, new_text, 1))
            refused("기록과 생년월일이나 포지션이 다르다", changed(old_text, new_text))
        export(leave_out=lambda table, player: True)
        refused("대조해야 할 값이 빠졌다: 0/", output())
        export(leave_out=lambda table, player: table == "players_batting" and player == 12)
        refused("대조해야 할 값이 빠졌다", output())
        export(leave_out=lambda table, player: table == "players" and player == 12)
        refused("CSV의 담당 구단 선수와 다르다", output())
        export(team=6)
        refused("CSV의 담당 구단 선수와 다르다", output())
        export()

        # The list of players.
        refused("명단이 잘렸다", changed("count 3", "count 3 (truncated)"))
        refused("선수 수가 맞지 않는다", changed("count 3", "count 4"))
        refused("선수 수가 맞지 않는다", [line for line in output() if "12 born" not in line])
        refused("조회 안 됨 1명", [line for line in output() if not line.startswith("field 12 ")])
        without = [line for line in output() if not line.startswith(("field 12 ", "player 12 "))]
        without[3] = "roster code 1 count 2"
        refused("기록의 담당 구단 선수와 다르다: 조회 안 됨 1명", without, export=False)
        refused("같은 선수가 두 번", changed("player 11 born 19990102", "player 11 born 19990102\nplayer 11 born 19990102"))
        refused("명단과 조회한 값의 생년월일이 다르다", changed("player 11 born 19990102", "player 11 born 19990103"))
        refused("명단이 없거나", [line for line in output() if not line.startswith(("player", "roster"))])

        # Rows that are twice there, of another group or of no known field.
        lines = output()
        refused("같은 값이 두 번 왔다", lines[:first] + [lines[first]] + lines[first:])
        group = lines[first].split()[4]
        refused("분류 번호와 필드 위치가 맞지 않는다",
                changed(f" {group} {ROWS[0]['위치']} ", f" {int(group) % 4 + 1} {ROWS[0]['위치']} ", 1))
        refused("남음 1개", lines[:first] + ["field 11 19990102 7 1 0x200 5"] + lines[first:])
        refused("읽을 수 없는 줄", lines[:first] + ["field 11"] + lines[first:])

        # Which save it was.
        refused("세이브가 바뀌었다", changed(f"end {WHO} a1", f"end {WHO} a2"))
        refused("세이브가 바뀌었다", changed("end organization 5 team 5 date 20260408", "end organization 5 team 5 date 20260409"))
        refused("다 있지 않다", [line for line in output() if not line.startswith("end")])
        refused("다 있지 않다", changed("generation a1", "generation 0"))
        refused("구단 선수와 다르다", changed("team 5", "team 6"), export=False)
        refused("처음이나 끝이 없다", output()[:-1])
        refused("읽을 수 없는 줄", output()[:-1] + ["fields incomplete"])
        refused("프로토콜 버전이 기록되지 않았다", output()[1:], "--protocol", "6")

        # The values themselves.
        for number in range(len(ROWS)):
            row = ROWS[number]
            old_text = f" {row['위치']} {raw(12, number)}"
            lines = [line.replace(old_text, f" {row['위치']} {raw(12, number) + 1}") if line.startswith("field 12 ") else line
                     for line in output()]
            refused(f"기록과 다른 값: {row['분류']} {row['필드']} 1개", lines)
        export(wrong=(11, next(n for n, row in enumerate(ROWS) if row["확인 수준"] == "확인")))
        refused("CSV와 다른 값", output())
        export(born="1999-1-3")
        refused("CSV와 생년월일이나 포지션이 다르다", output())
        export()
        copy(lambda player, record: struct.pack_into("<i", record, tool["TEAM"], 5))
        refused("기록의 담당 구단 선수와 다르다: 조회 안 됨 1명", output(), export=False)
        copy()

        # An earlier run: the same people too, and a new generation only after a reload.
        before = folder / "before"

        def earlier(lines):
            before.write_text("\n".join(lines) + "\n")

        again = changed("generation a1", "generation b2")
        earlier(output())
        assert run(output(), "--earlier", before)[0] == 0
        assert run(again, "--earlier", before, "--reloaded")[0] == 0
        refused("세대가 다르다", again, "--earlier", before)
        refused("세대가 같다", output(), "--earlier", before, "--reloaded")
        for old_text, new_text, why in (("date 20260408", "date 20260409", "구단이나 날짜가 다르다"),
                                        ("11 19990102 7", "11 19990102 8", "선수, 생년월일이나 포지션이 다르다"),
                                        ("11 19990102", "11 19990103", "선수, 생년월일이나 포지션이 다르다"),
                                        ("field 12 ", "field 15 ", "선수, 생년월일이나 포지션이 다르다"),
                                        (output()[first], output()[first] + "0", "값이 다르다")):
            earlier(changed(old_text, new_text))
            refused("앞선 조회와 " + why, output(), "--earlier", before)
        earlier(output()[:first] + output()[first + 1:])
        refused("앞선 조회: 값이 빠졌거나 남는다", output(), "--earlier", before)
    print("editor live reading: every made-up difference noticed")


main()
