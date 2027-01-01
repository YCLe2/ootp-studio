"""Checks tests/studio/live/read_fields.py with made-up records: it must notice every difference."""
import csv
import pathlib
import runpy
import struct
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[3]
live = runpy.run_path(str(ROOT / "tests/studio/live/fields.py"), run_name="fields")
with open(live["CATALOG"], encoding="utf-8", newline="") as file:
    ROWS = [row for row in csv.DictReader(file) if row["확인 수준"] == "확인"
            and row["대조 방법"] in ("같음", "일반식", "능력치식") and row["분류"] in ("주루", "성격", "타격")]
PLAYERS = (11, 12, 13)


def raw(player, number):
    return 20 + (player * 31 + number * 17) % 180


def write(folder, values, skip=(), head=("fields complete",)):
    lines = [f"field {p} 19990102 {1 if p == 13 else 7} 1 {row['위치']} {values(p, n)}"
             for p in PLAYERS for n, row in enumerate(ROWS) if (p, n) not in skip]
    path = folder / "values"
    path.write_text("\n".join([*lines, *head]) + "\n")
    return path


def main():
    with tempfile.TemporaryDirectory() as name:
        folder = pathlib.Path(name)
        copy = b""
        for player in PLAYERS:
            record = bytearray(live["RECORD"])
            for number, row in enumerate(ROWS):
                struct.pack_into(live["TYPES"][row["자료형"]], record, int(row["위치"], 16), raw(player, number))
            copy += struct.pack("<i", player) + record
        (folder / "copy").write_bytes(copy)
        with open(live["CATALOG"], encoding="utf-8", newline="") as file:
            tables = {row["내보내기 표"] for row in csv.DictReader(file)} - {""}

        def export(wrong=None, born="1999-1-2"):
            for table in tables | {"players"}:
                columns = {row["내보내기 열"]: (number, row) for number, row in enumerate(ROWS)
                           if row["내보내기 표"] == table}
                with open(folder / f"{table}.csv", "w", encoding="utf-8", newline="") as out:
                    extra = ["position", "date_of_birth", "bats", "throws"] if table == "players" else []
                    writer = csv.writer(out)
                    writer.writerow(["player_id", *extra, *columns])
                    for p in PLAYERS:
                        shown = [live["FORMULAS"].get(row["대조 방법"], int)(raw(p, number)) + (wrong == (p, number))
                                 for number, row in columns.values()]
                        writer.writerow([p, *([1 if p == 13 else 7, born, p % 3 + 1, 1] if extra else []), *shown])

        def run(path, *earlier):
            return subprocess.run([sys.executable, "-I", str(ROOT / "tests/studio/live/read_fields.py"), str(path),
                                   str(folder / "copy"), str(folder), *map(str, earlier)],
                                  capture_output=True, text=True)

        export()
        good = run(write(folder, raw))
        assert good.returncode == 0 and "모두 맞음" in good.stdout, good.stdout + good.stderr
        assert f"{3 * len(ROWS)}/{3 * len(ROWS)}" in good.stdout
        before = folder / "before"
        before.write_bytes((folder / "values").read_bytes())
        assert run(folder / "values", before).returncode == 0
        for number in range(len(ROWS)):  # one wrong value of any field
            assert run(write(folder, lambda p, n: raw(p, n) + ((p, n) == (12, number)))).returncode == 1, number
        assert run(folder / "values", before).returncode == 1
        for bad in (dict(head=("fields incomplete",)), dict(head=())):
            assert run(write(folder, raw, **bad)).returncode == 1
        assert run(write(folder, raw, skip={(11, 0)}), before).returncode == 1  # one fewer than before
        write(folder, raw)
        export(wrong=(11, 0))
        assert run(folder / "values").returncode == 1
        export(born="1999-1-3")
        assert run(folder / "values").returncode == 1
    print("editor live reading: every made-up difference noticed")


main()
