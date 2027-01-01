"""Mock test of the save backups in plan/02-pipeline/first-edits.txt.

A model with small made-up files in a temporary folder. It never looks for the game or
for a user's saves, and no product code exists yet.
"""
import hashlib
import json
import os
import pathlib
import shutil
import tempfile

STARTED, COMPLETED = "flag_save_started.dat", "flag_save_completed.dat"
SPARE = 1 << 20  # Space that must remain. The real value is not decided.


class Refused(Exception):
    """There is no usable backup; nothing may be written in the game."""


def listing(folder, hashes=True):
    """Every file with its size and content. Links could lead back to the original."""
    found = {}
    for path in sorted(folder.rglob("*")):
        name = str(path.relative_to(folder))
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise Refused("일반 파일이 아님")
        if path.is_file():
            info = path.stat()
            found[name] = [info.st_size, hashlib.sha256(path.read_bytes()).hexdigest()] if hashes \
                else [info.st_size, info.st_mtime_ns]
        else:
            found[name + "/"] = []
    return found


def checksum(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def complete(save):
    """The game removes the first mark and makes the second while it saves."""
    return (save / COMPLETED).is_file() and not (save / STARTED).exists()


class Backups:
    def __init__(self, store, free=None):
        self.store, self.free = store, free or (lambda: shutil.disk_usage(store).free)
        self.during = lambda: None  # What happens while files are copied.

    def make(self, save, moment):
        """Moment: which save, which session, which game date, and whether the game is still.

        It is asked again after copying, because the game goes on running."""
        before = moment()
        store, save = self.store.resolve(), save.resolve()
        if store == save.parent or save in (store, *store.parents):
            raise Refused("보관 위치")  # The game would list it as a save, or copy it into itself.
        if not before["멈춤"]:
            raise Refused("진행 중이거나 알 수 없음")
        if not complete(save):
            raise Refused("저장이 끝나지 않음")
        files = listing(save)
        if self.free() < sum(entry[0] for entry in files.values() if entry) + SPARE:
            raise Refused("공간 부족")
        number = 1
        while True:  # mkdir fails on any existing name, so nothing is ever replaced.
            final = store / f"{save.name}.{number}"
            partial = store / f"{final.name}.partial"
            number += 1
            if final.exists():
                continue
            try:
                partial.mkdir()
                break
            except FileExistsError:
                continue
        try:
            shutil.copytree(save, partial / "save")
            self.during()
            if listing(partial / "save") != files:
                raise Refused("복사본이 다름")
            if listing(save) != files or not complete(save) or moment() != before:
                raise Refused("백업 중에 바뀜")
            about = {"때": before, "파일": files,
                     "시각": listing(partial / "save", hashes=False)}
            (partial / "about.json").write_text(json.dumps([about, checksum(about)]))
            if final.exists():
                raise Refused("같은 이름이 있음")
            os.rename(partial, final)
        except (OSError, shutil.Error, Refused) as error:
            shutil.rmtree(partial)  # Only what this call made.
            raise error if isinstance(error, Refused) else Refused("복사 실패") from error
        return final

    @staticmethod
    def check(backup, moment=None, hashes=True):
        """Raises unless the backup is whole and, with a moment, belongs to it."""
        try:
            about, expected = json.loads((backup / "about.json").read_text())
        except (OSError, ValueError, TypeError) as error:
            raise Refused("불완전한 사본") from error
        if backup.name.endswith(".partial") or checksum(about) != expected:
            raise Refused("불완전한 사본")
        if listing(backup / "save", hashes) != about["파일" if hashes else "시각"]:
            raise Refused("손상된 사본")
        if moment is not None:
            if moment["세이브"] != about["때"]["세이브"]:
                raise Refused("다른 세이브의 사본")
            if (moment["세션"], moment["날짜"]) != (about["때"]["세션"], about["때"]["날짜"]):
                raise Refused("오래된 사본")

    def restore_as_new(self, backup, saves, name):
        """A backup comes back beside the save it came from, never over it."""
        self.check(backup)
        target = saves / name
        if target.exists():
            raise Refused("같은 이름이 있음")
        shutil.copytree(backup / "save", target)
        if listing(target) != listing(backup / "save"):
            raise Refused("복사본이 다름")
        return target


def refused(reason, action, *arguments, **named):
    try:
        action(*arguments, **named)
    except Refused as error:
        assert str(error) == reason, (str(error), reason)
        return
    raise AssertionError(f"not refused: {reason}")


class Place:
    def __init__(self, root):
        self.saves, self.store = root / "saved_games", root / "backups"
        self.save = self.saves / "새 게임.lg"
        (self.save / "news").mkdir(parents=True)
        self.store.mkdir()
        for name, text in ((COMPLETED, "done"), ("players.dat", "players" * 50), ("news/a.txt", "")):
            (self.save / name).write_text(text)
        self.now = {"세이브": "새 게임.lg/1/10", "세션": 1, "날짜": 20260401, "멈춤": True}
        self.backups = Backups(self.store)

    def moment(self):
        return dict(self.now)

    def make(self):
        return self.backups.make(self.save, self.moment)

    def left(self):
        return sorted(path.name for path in self.store.iterdir())


def test_independent(place):
    backup = place.make()
    Backups.check(backup, place.now)
    for path in (backup / "save").rglob("*"):
        twin = place.save / path.relative_to(backup / "save")
        assert path.stat().st_ino != twin.stat().st_ino
    original = listing(backup / "save")
    # The game saves over the original: the backup stays, and serves every edit of the session.
    (place.save / "players.dat").write_text("edited")
    assert listing(backup / "save") == original
    Backups.check(backup, place.now)
    Backups.check(backup, place.now, hashes=False)


def test_nothing_is_replaced(place):
    mine = place.store / "새 게임.lg.1"  # Somebody else's folder with the name we would use.
    mine.mkdir()
    (mine / "keep").write_text("user")
    half = place.store / "새 게임.lg.2.partial"  # Our program ended while it copied.
    half.mkdir()
    assert place.make().name == "새 게임.lg.3" and place.make().name == "새 게임.lg.4"
    assert (mine / "keep").read_text() == "user" and half.exists()
    refused("불완전한 사본", Backups.check, mine)
    refused("불완전한 사본", Backups.check, half)


def test_refused_before_copying(place):
    place.now["멈춤"] = False
    refused("진행 중이거나 알 수 없음", place.make)
    place.now["멈춤"] = True
    (place.save / STARTED).write_text("")
    refused("저장이 끝나지 않음", place.make)
    (place.save / STARTED).unlink()
    (place.save / COMPLETED).unlink()
    refused("저장이 끝나지 않음", place.make)
    (place.save / COMPLETED).write_text("done")
    (place.save / "link").symlink_to(place.save / "players.dat")
    refused("일반 파일이 아님", place.make)
    (place.save / "link").unlink()
    refused("보관 위치", Backups(place.saves).make, place.save, place.moment)
    refused("보관 위치", Backups(place.save / "news").make, place.save, place.moment)
    place.backups.free = lambda: SPARE
    refused("공간 부족", place.make)
    assert place.left() == []


def test_changes_while_copying(place):
    def full():
        raise OSError(28, "No space left on device")

    def damage():
        next(place.store.glob("*.partial/save/players.dat")).write_text("torn")

    for reason, during in (
            ("백업 중에 바뀜", lambda: (place.save / "players.dat").write_text("x" * 350)),
            ("백업 중에 바뀜", lambda: (place.save / STARTED).write_text("")),
            ("백업 중에 바뀜", lambda: place.now.update(날짜=20260402)),
            ("백업 중에 바뀜", lambda: place.now.update(세이브="다른.lg/1/10")),
            ("백업 중에 바뀜", lambda: place.now.update(세션=2)),
            ("백업 중에 바뀜", lambda: place.now.update(멈춤=False)),
            ("복사본이 다름", damage), ("복사 실패", full)):
        now = dict(place.now)
        place.backups.during = during
        refused(reason, place.make)
        assert place.left() == [], "a failed backup was left behind"
        place.now = now
        (place.save / STARTED).unlink(missing_ok=True)


def test_wrong_backup(place):
    backup = place.make()
    for reason, change in (("다른 세이브의 사본", {"세이브": "다른.lg/1/10"}),
                           ("오래된 사본", {"세션": 2}), ("오래된 사본", {"날짜": 20260402})):
        refused(reason, Backups.check, backup, {**place.now, **change})
    file = backup / "save/players.dat"
    good, info = file.read_bytes(), file.stat()
    file.write_bytes(good[:-1])
    refused("손상된 사본", Backups.check, backup, hashes=False)
    # Same size and time: the quick look misses this, the full one does not.
    file.write_bytes(good[:-1] + b"!")
    os.utime(file, ns=(info.st_atime_ns, info.st_mtime_ns))
    Backups.check(backup, hashes=False)
    refused("손상된 사본", Backups.check, backup)
    refused("손상된 사본", place.backups.restore_as_new, backup, place.saves, "복원.lg")
    file.write_bytes(good)
    (backup / "save/extra").write_text("")
    refused("손상된 사본", Backups.check, backup)
    (backup / "save/extra").unlink()
    about = json.loads((backup / "about.json").read_text())
    about[0]["때"]["날짜"] = 20260402
    (backup / "about.json").write_text(json.dumps(about))
    refused("불완전한 사본", Backups.check, backup)


def test_restore(place):
    original, backup = listing(place.save), place.make()
    (place.save / "players.dat").write_text("edited")
    edited = listing(place.save)
    refused("같은 이름이 있음", place.backups.restore_as_new, backup, place.saves, "새 게임.lg")
    restored = place.backups.restore_as_new(backup, place.saves, "새 게임 복원.lg")
    assert listing(restored) == original and listing(place.save) == edited


for test in (test_independent, test_nothing_is_replaced, test_refused_before_copying,
             test_changes_while_copying, test_wrong_backup, test_restore):
    with tempfile.TemporaryDirectory() as folder:
        test(Place(pathlib.Path(folder)))
print("editor backup design (model only): ok")
