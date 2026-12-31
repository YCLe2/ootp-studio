"""Compares src/studio/editor/catalog/fields.csv with a real save. Isolated game only.

usage: python3 -I fields.py COPY EXPORT_FOLDER [--write]
COPY is made by fields.c, EXPORT_FOLDER is the save's import_export/csv, exported by
the game at the same point. --write stores the result and the seen range in the
catalog. Prints counts and ranges only, never a player's values.
"""
import collections
import csv
import pathlib
import struct
import sys

RECORD = 0x1500
CATALOG = pathlib.Path(__file__).resolve().parents[3] / "src/studio/editor/catalog/fields.csv"
TYPES = {"u8": "<B", "s16": "<h", "s32": "<i"}


def read_copy(path):
    data = pathlib.Path(path).read_bytes()
    size = RECORD + 4
    if not data or len(data) % size:
        sys.exit("the copy is empty or cut short")
    return {struct.unpack_from("<i", data, at)[0]: data[at + 4:at + size]
            for at in range(0, len(data), size)}


def read_table(path, players):
    """A comma inside a name shifts the rest of a line, so such lines are left out."""
    rows = {}
    with open(path, encoding="utf-8", errors="replace", newline="") as file:
        for row in csv.DictReader(file):
            if None in row or None in row.values() or not row["player_id"].isdigit():
                continue
            if int(row["player_id"]) in players:
                rows[int(row["player_id"])] = row
    return rows


def compare(row, players, table):
    form = TYPES[row["자료형"]]
    method, _, extra = row["대조 방법"].partition(":")

    def at(player, offset):
        return struct.unpack_from(form, players[player], offset)[0]

    offset = int(row["위치"], 16)
    seen = [at(player, offset) for player in players]
    spread = f"{min(seen)}~{max(seen)}"
    if method == "없음":
        return "내보내기에 없음", spread
    shown = collections.defaultdict(collections.Counter)
    differ = 0
    for player, line in table.items():
        value = at(player, offset)
        out = float(line[row["내보내기 열"]] or 0)
        differ += value != out
        if method == "잠재":  # the export never shows a potential below the present value
            value = max(value, at(player, int(extra, 16)))
        elif method == "조합":
            value = (value, players[player][int(extra, 16)])
        shown[value][out] += 1
    if method == "같음":
        wrong = differ
    else:  # one stored value must always be shown as the same exported value
        wrong = sum(sum(c.values()) - max(c.values()) for c in shown.values())
    if len({out for c in shown.values() for out in c}) < 2:
        return f"값이 하나뿐이라 판단 불가 ({len(table)}명)", spread
    if wrong:
        return f"{wrong}명 어긋남 / {len(table)}명", spread
    return f"모두 일치 / {len(table)}명", spread


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    players = read_copy(sys.argv[1])
    with open(CATALOG, encoding="utf-8", newline="") as file:
        rows = list(csv.DictReader(file))
    tables = {name: read_table(pathlib.Path(sys.argv[2]) / f"{name}.csv", players)
              for name in {row["내보내기 표"] for row in rows} - {""}}
    for row in rows:
        row["대조 결과"], row["관찰 범위"] = compare(row, players, tables.get(row["내보내기 표"]))
        print(row["분류"], row["필드"], row["위치"], row["대조 결과"], row["관찰 범위"], sep="\t")
    if sys.argv[3:] == ["--write"]:
        with open(CATALOG, "w", encoding="utf-8", newline="") as file:
            writer = csv.DictWriter(file, rows[0], lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)


main()
