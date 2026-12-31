"""Replay captured game events. No game or Steam session required."""
import runpy
import json
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

root = Path(__file__).resolve().parents[2]
checker = runpy.run_path(str(root / "tests/check-season.py"))
events = checker["game_events"]
check = checker["check"]
logs = root / "tests/fixtures/qa"
wait = "QA_WAIT date=2032-05-31 message=owner\n"
notice = "QA_NOTICE date=2032-05-31\n"
resume = "QA_RESUME date=2032-05-31\n"


def reject(function, *args):
    try:
        function(*args)
    except ValueError:
        return
    raise AssertionError("accepted an incomplete simulation or event")


for sequence in (wait, notice, wait + wait, wait + notice + notice + resume,
                 wait + resume.replace("31", "30"), wait + "QA_SEASON_PROGRESS"):
    reject(list, events(sequence))
assert not list(events(wait + notice + resume))
assert not list(events(wait + resume))
with redirect_stdout(StringIO()):
    check((logs / "mlb-2031.txt").read_text(), 1)
    reject(check, (logs / "mlb-2031.txt").read_text(), 2)
    for suffix in ("block", "score", "retry", "perfect"):
        reject(check, (logs / f"mlb-2032-{suffix}.txt").read_text(), 1)
print("PASS season log replay and event ordering")
with redirect_stdout(StringIO()):
    complete = (logs / "mlb-2032-2033.txt").read_text()
    check(complete, 2)
    reject(check, complete.replace("saved=1", "saved=0"), 2)
    reject(check, complete.replace("QA_SAVED year=2033", "QA_SAVED year=2034"), 2)
    reject(check, complete.replace("QA_SAVED year=2033 saved=1", ""), 2)
    reject(check, complete.replace("QA_RESUME date=2032-10-30", ""), 2)
    reject(check, complete.replace("2033-", "2032-"), 2)
    reject(check, complete.replace("newly_played=162", "newly_played=161"), 2)
print("PASS consecutive MLB seasons and incomplete run detection")


snapshot = json.loads((root / "tests/fixtures/mlb-2033-history.json").read_text())
with redirect_stdout(StringIO()):
    check(complete, 2, snapshot)
    snapshot["forecast"]["2033"]["actual"] = 83
    reject(check, complete, 2, snapshot)
    snapshot["forecast"]["2033"]["actual"] = 84
    snapshot["forecast"]["2033"]["observed"] = "2033-03-30"
    reject(check, complete, 2, snapshot)
print("PASS forecast dates and actual standings")

dfa = (logs / "mlb-six-dfa-restored.txt").read_text()
assert any(row.startswith("QA_DFA ") for row in events(dfa))
reject(list, events(dfa.replace("restored=1", "restored=0")))
reject(list, events(dfa.replace("next=2032-04-01", "next=2032-03-31")))
print("PASS DFA control restoration and next calendar day")
