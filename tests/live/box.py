"""Checks a clone made by isolate.sh. Python only reads here, except for its own record.

  box.py check <work>               refuses a clone in which quitting the game could erase
                                    something, or that leads out of <work>
  box.py record <work> <folder ...> notes every file of the clone's game, of the folders and of
                                    the clone's saves, with the SHA-256 of what is in it
  box.py compare <work> <save ...>  says what differs from the note; the saves named are those
                                    that the test saved on purpose
  box.py saves <work>               says which saves of the clone were not finished
  box.py reject <work>              no command starts in this clone any more
"""
import concurrent.futures
import hashlib
import json
import os
import pathlib
import stat
import sys
import time

CACHE = "home/Library/Caches/Out of the Park Developments/OOTP Baseball 27"
GAME = "home/Library/Application Support/OOTP27 Editor/game"
STEAM = "home/Library/Application Support/Steam/steamapps/common/Out of the Park Baseball 27"
SAVES = "home/Application Support/Out of the Park Developments/OOTP Baseball 27/saved_games"
EMPTIED = (CACHE, GAME + "/temp", STEAM + "/temp")  # What the game may empty when it quits.
REJECTED = "guard/rejected"
# In each of three saves of 27.6.90 that were looked at. Others, such as challenge.dat, come and go.
CORE = ("players.dat", "teams.dat", "coaches.dat", "human_managers.dat", "world.dat", "names.dat",
        "parks.dat", "text_data.dat", "retired.dat")
STARTED, COMPLETED = "flag_save_started.dat", "flag_save_completed.dat"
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
    if os.path.lexists(work / REJECTED):
        raise Refused("검사에 실패해 다시 쓰지 않는 복제본")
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


def digest(path):
    """Of a file that is not being written: what it holds, whatever its size and time say."""
    found = hashlib.sha256()
    with open(path, "rb") as file:
        while block := file.read(1 << 20):
            found.update(block)
    return found.hexdigest()


def listing(folder):
    if folder.is_symlink() or not folder.is_dir():
        raise Refused(f"폴더가 없음: {folder}")
    found, files = {}, []
    for path, info in walk(folder):
        name = str(path.relative_to(folder))
        kind = stat.S_IFMT(info.st_mode)
        # A folder's times change with its entries, which are listed themselves.
        found[name] = [kind] if stat.S_ISDIR(info.st_mode) else \
            [kind, info.st_size, info.st_mtime_ns, info.st_ino]
        if stat.S_ISREG(info.st_mode):
            files.append((name, path))
        elif stat.S_ISLNK(info.st_mode):
            found[name].append(os.readlink(path))
    with concurrent.futures.ThreadPoolExecutor(8) as threads:
        for (name, _), value in zip(files, threads.map(digest, [path for _, path in files])):
            found[name].append(value)
    return found


def save_list(work):
    """Each save by name: which folder it is, and its files. None if there is no folder of saves."""
    root = work / SAVES
    if not os.path.lexists(root):
        return None
    if root.is_symlink() or not root.is_dir():
        raise Refused("saved_games가 폴더가 아님")
    found = {}
    for path in sorted(root.glob("*.lg")):
        if path.is_symlink() or not path.is_dir():
            raise Refused(f"세이브가 폴더가 아님: {path.name}")
        all_files = listing(path)
        files = {name: entry for name, entry in all_files.items()
                 if name.split("/")[0] != "temp" and entry[0] != stat.S_IFDIR}
        # Nothing in a save is a link, a pipe or the like, and a mark is never a folder.
        odd = sorted(name for name, entry in all_files.items() if name.split("/")[0] != "temp" and
                     (entry[0] not in (stat.S_IFREG, stat.S_IFDIR) or
                      name in (STARTED, COMPLETED) and entry[0] != stat.S_IFREG))
        found[path.name] = {"folder": path.stat().st_ino, "files": files, "odd": odd,
                            "empty": all_files == {"temp": [stat.S_IFDIR]}}
    return found


def unfinished(save):
    """Why this is no complete save. The game removes the first mark when it makes the second,
    which was the last file written in each save looked at."""
    files = save["files"]
    if save["odd"]:
        return "보통 파일이 아닌 것이 든 세이브: " + ", ".join(save["odd"][:5])
    if STARTED in files or COMPLETED not in files:
        return "저장이 끝나지 않은 세이브"
    missing = [name for name in CORE if name not in files or files[name][0] != stat.S_IFREG or not files[name][1]]
    if missing:
        return "핵심 파일이 없거나 빈 세이브: " + ", ".join(missing)
    if any(files[name][2] > files[COMPLETED][2] for name in CORE):
        return "완료 표시 뒤에 바뀐 세이브"
    if files[COMPLETED][2] > time.time_ns() + 2_000_000_000:  # It would hide later changes.
        return "완료 표시의 시각이 미래인 세이브"
    if any(files[name][3] == files[COMPLETED][3] for name in CORE):
        return "완료 표시가 핵심 파일과 같은 파일인 세이브"
    return None


def compare_saves(work, before, saved):
    """Yields what is wrong. A new save is none of it, and is only said. Nor is a new folder with
    nothing but an empty temp in it: the game makes one on its way out of the start screen."""
    now = save_list(work)
    if before is not None and now is None:
        yield "saved_games 폴더가 없어짐"
    before, now = before or {}, now or {}
    for name in sorted(set(saved) - now.keys()):
        yield f"저장했다는 세이브가 없음: {name}"
    folders = {save["folder"]: name for name, save in now.items()}
    for name, old in before.items():
        new = now.get(name)
        if new is None or new["folder"] != old["folder"]:
            moved = folders.get(old["folder"]) or next(
                (str(path.relative_to(work)) for path, info in walk(work / "home")
                 if info.st_ino == old["folder"] and stat.S_ISDIR(info.st_mode)), None)
            yield f"기존 세이브가 옮겨짐: {name} → {moved}" if moved else \
                f"기존 세이브가 없어지고 다른 것이 생김: {name}" if new else f"기존 세이브가 없어짐: {name}"
            continue
        changed = [file for file in old["files"].keys() | new["files"].keys()
                   if old["files"].get(file) != new["files"].get(file)]
        if name in saved:
            if old["files"].get(COMPLETED) == new["files"].get(COMPLETED):
                yield f"저장했다는 세이브가 저장되지 않음: {name}"
        elif changed:
            yield f"저장하지 않은 세이브가 바뀜: {name} ({', '.join(sorted(changed)[:5])})"
    for name, new in now.items():
        if name not in before:
            print(f"빈 세이브 폴더가 생김: {name}" if new["empty"] else f"새 세이브: {name}")
        if new["empty"] and name not in saved:
            continue # one that was a save before has changed, which is said above
        if why := unfinished(new):
            yield f"{why}: {name}"


def places(work, folders):
    return [str(work / GAME), str(work / STEAM), *folders]


def own(name):
    return any(name == place or name.startswith(place + "/") for place in OPEN)


def record(work, folders):
    note = {folder: listing(pathlib.Path(folder)) for folder in places(work, folders)}
    if not all(note.values()):
        raise Refused("빈 폴더는 비교할 수 없음")
    (work / "guard/before.json").write_text(json.dumps({"folders": note, "saves": save_list(work)}))


def compare(work, saved):
    try:
        note = json.loads((work / "guard/before.json").read_text())
        folders, before_saves = note["folders"], note["saves"]
    except (OSError, ValueError, KeyError) as error:
        raise Refused("시험 전 기록이 없음") from error
    changed = list(compare_saves(work, before_saves, saved))
    for folder, before in folders.items():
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
    bad = [f"{why}: {name}" for name, save in (save_list(work) or {}).items()
           if not save["empty"] and (why := unfinished(save))]
    if bad:
        raise Refused("\n".join(bad))


def reject(work):
    (work / REJECTED).touch()


def main():
    command, work, *rest = sys.argv[1:]
    work = pathlib.Path(work)
    if work != work.resolve():
        raise Refused("작업 폴더의 경로에 링크가 있음")
    {"check": check, "record": lambda w: record(w, rest), "compare": lambda w: compare(w, rest),
     "saves": saves, "reject": reject}[command](work)


if __name__ == "__main__":
    try:
        main()
    except Refused as error:
        sys.exit(f"{error}")
