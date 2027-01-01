"""Checks a clone made by isolate.sh. Python only reads here, except for its own record.

  box.py check <work>               refuses a clone in which quitting the game could erase
                                    something, or that leads out of <work>
  box.py record <work> <folder ...> notes every file of the clone's game and of the folders
  box.py compare <work>             says what differs from the note
  box.py saves <work>               says which saves of the clone were not finished
"""
import json
import os
import pathlib
import stat
import sys

CACHE = "home/Library/Caches/Out of the Park Developments/OOTP Baseball 27"
GAME = "home/Library/Application Support/OOTP27 Editor/game"
STEAM = "home/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
SAVES = "home/Application Support/Out of the Park Developments/OOTP Baseball 27/saved_games"
EMPTIED = (CACHE, GAME + "/temp", STEAM + "/temp")  # What the game may empty when it quits.
OPEN = ("temp", "data/live_start")  # Where the game may write in its own folder.


class Refused(Exception):
    pass


def inside(path, folder):
    return path == folder or folder in path.parents


def walk(folder):
    """Every entry below, never through a link. Files may vanish while a game runs."""
    try:
        entries = list(os.scandir(folder))
    except FileNotFoundError:
        return
    for entry in entries:
        try:
            info = entry.stat(follow_symlinks=False)
        except FileNotFoundError:
            continue
        yield pathlib.Path(entry.path), info
        if stat.S_ISDIR(info.st_mode):
            yield from walk(entry.path)


def check(work):
    if work.is_symlink() or not work.is_dir():
        raise Refused("작업 폴더가 아님")
    if inside(pathlib.Path.home().resolve(), work):
        raise Refused("작업 폴더가 사용자 홈을 포함함")
    for name in (*EMPTIED, GAME + "/data", STEAM + "/data"):
        path = work
        for part in pathlib.Path(name).parts:
            path /= part
            if path.is_symlink():
                raise Refused(f"경로에 링크가 있음: {path.relative_to(work)}")
            if not path.is_dir():
                raise Refused(f"폴더가 없음: {path.relative_to(work)}")
    for name in EMPTIED:
        for path, info in walk(work / name):
            if stat.S_ISLNK(info.st_mode):  # The game empties what a link leads to.
                raise Refused(f"임시 폴더에 링크가 있음: {path.relative_to(work)}")
    for path, info in walk(work / "home"):
        if stat.S_ISLNK(info.st_mode):
            if not inside(pathlib.Path(os.path.realpath(path)), work):
                raise Refused(f"바깥을 가리키는 링크: {path.relative_to(work)}")
        elif stat.S_ISREG(info.st_mode) and info.st_nlink > 1:
            raise Refused(f"다른 이름이 있는 파일: {path.relative_to(work)}")


def listing(folder):
    if not folder.is_dir():
        raise Refused(f"폴더가 없음: {folder}")
    found = {}
    for path, info in walk(folder):
        name = str(path.relative_to(folder))
        kind = stat.S_IFMT(info.st_mode)
        # A folder's times change with its entries, which are listed themselves.
        found[name] = [kind] if stat.S_ISDIR(info.st_mode) else \
            [kind, info.st_size, info.st_mtime_ns, info.st_ino]
    return found


def places(work, folders):
    return [str(work / GAME), str(work / STEAM), *folders]


def own(name):
    return any(name == place or name.startswith(place + "/") for place in OPEN)


def record(work, folders):
    note = {folder: listing(pathlib.Path(folder)) for folder in places(work, folders)}
    if not all(note.values()):
        raise Refused("빈 폴더는 비교할 수 없음")
    (work / "guard/before.json").write_text(json.dumps(note))


def compare(work):
    try:
        note = json.loads((work / "guard/before.json").read_text())
    except (OSError, ValueError) as error:
        raise Refused("시험 전 기록이 없음") from error
    changed = []
    for folder, before in note.items():
        try:
            after = listing(pathlib.Path(folder))
        except Refused:
            changed.append(f"없어짐 {folder}")
            continue
        clone = inside(pathlib.Path(folder), work)
        for name in sorted(before.keys() | after.keys()):
            if before.get(name) != after.get(name) and not (clone and own(name)):
                word = "없어짐" if name not in after else "생김" if name not in before else "바뀜"
                changed.append(f"{word} {folder}/{name}")
    if changed:
        raise Refused("\n".join([f"달라진 것 {len(changed)}개", *changed[:20]]))


def saves(work):
    """The game removes the first mark and makes the second while it saves."""
    bad = [save.name for save in sorted((work / SAVES).glob("*.lg"))
           if (save / "flag_save_started.dat").exists()
           or not (save / "flag_save_completed.dat").is_file()]
    if bad:
        raise Refused("저장이 끝나지 않은 세이브: " + ", ".join(bad))


def main():
    command, work, *rest = sys.argv[1:]
    work = pathlib.Path(work)
    if work != work.resolve():
        raise Refused("작업 폴더의 경로에 링크가 있음")
    {"check": check, "record": lambda w: record(w, rest), "compare": compare, "saves": saves}[command](work)


if __name__ == "__main__":
    try:
        main()
    except Refused as error:
        sys.exit(f"{error}")
