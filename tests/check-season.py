"""Check consecutive MLB seasons from a copied-game QA log, without starting OOTP."""
import argparse
import json
import re
from datetime import date, timedelta
from pathlib import Path


def game_events(log):
    waiting = None
    acknowledged = False
    for line in log.splitlines():
        if not line.startswith("QA_"):
            continue
        event = line.split()[0]
        if event in ("QA_WAIT", "QA_NOTICE", "QA_RESUME"):
            match = re.match(r"QA_(?:WAIT|NOTICE|RESUME) date=(\d{4}-\d{2}-\d{2})(?: |$)", line)
            if not match:
                raise ValueError(line)
            day = date.fromisoformat(match[1])
            if event == "QA_WAIT" and waiting is None:
                waiting = day
                acknowledged = False
            elif event == "QA_NOTICE" and waiting == day and not acknowledged:
                acknowledged = True
            elif event == "QA_RESUME" and waiting == day:
                waiting = None
            else:
                raise ValueError(f"unpaired event: {line}")
        elif event == "QA_DFA" and not waiting:
            fields = dict(re.findall(r"(\w+)=(\S+)", line))
            if (fields.get("restored") != "1" or
                    date.fromisoformat(fields["next"]) != date.fromisoformat(fields["date"]) + timedelta(days=1)):
                raise ValueError(f"DFA recovery failed: {line}")
            yield line
        elif waiting:
            raise ValueError(f"event still pending since {waiting}: {line}")
        else:
            yield line
    if waiting:
        raise ValueError(f"event still pending since {waiting}")


def check(log, seasons, records=None):
    events = game_events(log)
    errors = ("QA_ERROR", "QA_SKIP", "QA_SEASON_STALLED")

    def expect(name, **fields):
        for line in events:
            event = line.split()[0]
            if event in errors:
                raise ValueError(line)
            if event != name:
                if event in ("QA_SEASON_START", "QA_SEASON_RESULT", "QA_LOADED"):
                    raise ValueError(f"expected {name}, got {line}")
                continue
            values = dict(re.findall(r"(\w+)=(.+?)(?= \w+=|$)", line))
            for key, value in fields.items():
                if values.get(key) != str(value):
                    raise ValueError(f"expected {key}={value}, got {line}")
            return values
        raise ValueError(f"missing {name}")

    expect("QA_LOADED", native_monitor=1)
    previous = None
    for _ in range(seasons):
        expect("QA_F9", visible=1)
        roster = expect("QA_ROSTER", tab="로스터 관리")
        if int(roster["rows"]) <= 0:
            raise ValueError("empty roster")
        expect("QA_COMPARE", ready=1)
        expect("QA_CACHE", hit=1)
        # The original single-season fixture predates the save action.
        saved = expect("QA_SAVED", saved=1) if seasons > 1 or "QA_SAVED " in log else None
        expect("QA_HISTORY", preserved=1)
        start = expect("QA_SEASON_START", scheduled=162, W=0, L=0)
        opening = date.fromisoformat(start["date"])
        year = opening.year
        if saved and int(saved["year"]) != year + 1:
            raise ValueError(f"expected a forecast for {year + 1}")
        if previous is not None and year != previous + 1:
            raise ValueError("non-consecutive seasons")
        regular = expect("QA_SEASON_REGULAR_DONE", newly_played=162)
        wins, losses = int(regular["W"]), int(regular["L"])
        result = expect("QA_SEASON_RESULT", status="PASS", scheduled=162,
                        newly_played=162, W=wins, L=losses)
        last = date.fromisoformat(regular["date"])
        finish = date.fromisoformat(result["date"])
        if wins + losses != 162 or min(wins, losses) < 0 or not (opening < last <= finish and finish.year == year):
            raise ValueError("inconsistent dates or standings")
        if records is not None:
            forecasts = records["forecast"]
            future = forecasts[str(year + 1)]
            if (future["date"] != opening.isoformat() or future["games"] != 162
                    or not 0 <= future["wins"] <= 162):
                raise ValueError(f"invalid forecast at {opening}")
            if "QA_FINANCE " in log:
                if "QA_FINANCE blocked=1" not in log or future.get("model") != 3:
                    raise ValueError("finance guard or roster-only forecast missing")
                if (set(future) & {"internal", "remaining", "plan"} or not 0 <= future["roster"] <= 162
                        or not abs(.8 * future["roster"] + 16.2 - future["wins"]) < .00001):
                    raise ValueError("invalid roster-only forecast")
            if future.get("model") == 2:
                if not (0 <= future["plan"] <= 162 and 0 <= future["internal"] <= 162
                        and abs(.8 * future["internal"] + 16.2 - future["wins"]) < .00001):
                    raise ValueError(f"invalid team forecast at {opening}")
            if previous is not None:
                entry = forecasts[str(year)]
                observed = date.fromisoformat(entry["observed"])
                if (entry["actual"] != wins or entry["played"] != 162
                        or not opening <= observed <= finish):
                    raise ValueError(f"stored result disagrees with {year} season")
        print(f'{year} MLB {wins}-{losses}, roster rows {roster["rows"]}')
        previous = year


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--seasons", type=int, default=2)
    parser.add_argument("--records", type=Path, help="JSON records for this run and team")
    args = parser.parse_args()
    if args.seasons < 1:
        parser.error("expected a positive season count")
    try:
        records = json.loads(args.records.read_text()) if args.records else None
        check(args.log.read_text(errors="replace"), args.seasons, records)
    except (KeyError, ValueError, TypeError, OSError) as error:
        parser.error(str(error))
