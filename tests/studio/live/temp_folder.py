"""Mock test of how the game picks and empties its "$temp" folder when it quits.

A model of 27.6.90 read from its code (plan/02-pipeline/isolation.txt), run on made-up
files in a temporary folder. It starts no game and never looks at the real folders.
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

NAME = pathlib.Path("Out of the Park Developments/OOTP Baseball 27")


def temp_folder(home, app):
    """FOLDER::set("$temp"). app is the folder that holds the game's .app."""
    caches = home / "Library/Caches"
    if caches.exists():  # Only the last two levels are made. A missing Caches is an error.
        try:
            (caches / NAME).mkdir(parents=True, exist_ok=True)
            return caches / NAME
        except OSError:
            pass
    for folder in (app / "temp", app / "data/temp"):
        if folder.is_dir():
            return folder
    return app  # The failure is reported to the caller, which does not look.


def empty(folder):
    """FOLDER::remove_directory_contents. It uses stat, so a link to a folder is a folder."""
    for path in sorted(folder.iterdir()):
        try:
            if path.is_dir():
                empty(path)
                os.rmdir(path)  # Fails on a link: the link stays, what it led to is gone.
            else:
                path.unlink()
        except OSError:
            pass


def files(folder):
    return {str(p.relative_to(folder)) for p in folder.rglob("*") if p.is_file()}


def layout(root, caches):
    """The clone of tests/live/isolate.sh, which copies the layout install/updater.c makes."""
    home, app, steam = root / "home", root / "home/Library/game", root / "steam"
    for path in (app / "OOTP Baseball 27.app/Contents/exe", steam / "data/stats/history.odb",
                 home / "Application Support/save.lg/players.dat"):
        path.parent.mkdir(parents=True)
        path.write_text("x")
    (app / "data").symlink_to(steam / "data")
    if caches:
        (home / "Library/Caches").mkdir()
    return home, app, steam


def main():
    with tempfile.TemporaryDirectory() as folder:
        root = pathlib.Path(folder).resolve()

        def case(name, caches):
            (root / name).mkdir()
            return layout(root / name, caches)

        # No Library/Caches, as in the clone: the game and, through the link, Steam's data go.
        home, app, steam = case("clone", False)
        assert temp_folder(home, app) == app
        empty(app)
        assert not files(app) and not files(steam)
        assert (app / "data").is_symlink(), "as seen in the clone on 2027-01-01"
        assert files(home) == {"Application Support/save.lg/players.dat"}

        # With Library/Caches only the game's own cache is emptied.
        home, app, steam = case("caches", True)
        target = temp_folder(home, app)
        assert target == home / "Library/Caches" / NAME
        (target / "sound.wav").write_text("x")
        empty(target)
        assert not files(target) and files(app) and files(steam)

        # Library/Caches alone is not enough: the two levels below it may be impossible to make.
        home, app, steam = case("blocked", True)
        (home / "Library/Caches/Out of the Park Developments").write_text("x")
        assert temp_folder(home, app) == app

        # A "temp" folder beside the game is the next choice, so it catches both failures.
        for name, blocked in (("beside", False), ("beside-blocked", True)):
            home, app, steam = case(name, blocked)
            if blocked:
                (home / "Library/Caches/Out of the Park Developments").write_text("x")
            (app / "temp").mkdir()
            (app / "temp/sound.wav").write_text("x")
            assert temp_folder(home, app) == app / "temp"
            empty(temp_folder(home, app))
            assert not files(app / "temp") and files(app) and files(steam)

        # A link inside the right folder still leads out of it.
        home, app, steam = case("link", True)
        (temp_folder(home, app) / "link").symlink_to(steam)
        empty(temp_folder(home, app))
        assert not files(steam)

        # A data folder that is a copy limits the loss to the copy.
        home, app, steam = case("copy", False)
        (app / "data").unlink()
        shutil.copytree(steam / "data", app / "data")
        empty(temp_folder(home, app))
        assert not files(app) and files(steam)

        # The sandbox can refuse the loss itself, also through the link.
        if sys.platform == "darwin":
            home, app, steam = case("box", False)
            rules = "(version 1)(allow default)" + "".join(
                f'(deny file-write* (subpath "{path}"))' for path in (app, steam))
            probe = "import sys,pathlib; sys.path.insert(0, sys.argv[1]); " \
                    "import temp_folder as t; t.empty(pathlib.Path(sys.argv[2]))"
            here = str(pathlib.Path(__file__).resolve().parent)
            before = files(app), files(steam)
            subprocess.run(["/usr/bin/sandbox-exec", "-p", rules, sys.executable, "-B", "-c",
                            probe, here, str(app)], check=True)
            assert (files(app), files(steam)) == before and all(before)
    print("PASS the model of the game's temp folder (made-up files only)")


if __name__ == "__main__":
    main()
