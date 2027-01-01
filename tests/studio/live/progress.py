"""Judges what progress.c wrote down in an isolated game (#17). Nothing here touches a game.

usage: python3 -I progress.py LOAD     LOAD.samples and LOAD.marks
       python3 -I progress.py --test   the same on made-up samples

For each step between two marks it asks, whenever a watched player was seen to have changed,
what two rules said about the game:
  old   main loop turning within the last 0.1 s and no unfinished task: safe
  new   the state table (game_state.py), looked at every 50 ms as an app would
A change is seen when that player is next looked at, so it was made between that look and the
one before. "때" counts changes where the rule said safe when the change was seen. "직전"
counts those where the new rule said safe at any time from just before it could have been made:
somebody who had asked then, and written, would have met the change.
"""
import bisect
import collections
import pathlib
import struct
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from game_state import BUILD, IDLE, SIM_PAGE, Reading, WINDOW_MS, judge, one  # noqa: E402

SAMPLE = struct.Struct("<d3iI3ifQ14i")
Sample = collections.namedtuple("Sample", "time tick tasks workers date load changed place cost database "
                                          "live speed games windows marks areas p0 p1 p2 p3 p4 p5 p6 p7")
TURNS = 10  # each watched player is looked at on every tenth sample
STEP = 0.05


def read(path):
    data = path.read_bytes()
    return [Sample(*values) for values in SAMPLE.iter_unpack(data[:len(data) // SAMPLE.size * SAMPLE.size])]


def reading(sample, session):
    """The look that an app would have had. What could not be read is None."""
    year, month, day = sample.date & 0xffff, sample.date >> 24, sample.date >> 16 & 0xff

    # The screen has areas with a page of their own; a run of days fills one of them.
    # One that was not recorded or not read could be that one.
    pages = sample[-8:][:sample.areas] if 0 < sample.areas <= 8 else ()

    def known(value):
        return None if value == -1 else value

    return Reading(time=round(sample.time * 1000), loops=sample.tick, build=BUILD, load=sample.load,
                   session=session, date=year * 10000 + month * 100 + day, live=known(sample.live),
                   speed=None if sample.speed == -2**31 else sample.speed, games=known(sample.games),
                   page=None if not pages or -1 in pages else SIM_PAGE if SIM_PAGE in pages else max(pages),
                   windows=known(sample.windows), jobs=known(sample.tasks),
                   save_started=None if sample.marks == -1 else bool(sample.marks & 1),
                   save_completed=None if sample.marks == -1 else bool(sample.marks & 2))


def verdicts(samples):
    """(time, verdict, what the last look alone says) every STEP, from the looks up to then."""
    looks, found, session, before, due = collections.deque(), [], 1, None, 0
    for sample in samples:
        if before and (sample.database != before.database or (sample.load < 2) != (before.load < 2)):
            session += 1
        before = sample
        if sample.time < due:
            continue
        due = sample.time + STEP * 0.9
        looks.append(reading(sample, session))
        while len(looks) > 1 and looks[-1].time - looks[1].time >= WINDOW_MS:
            looks.popleft()
        found.append((sample.time, judge(list(looks)), one(looks[-1])))
    return found


def old_rule(samples, number):
    """As in the first observation: 84 of 85 changes of real-time play were called safe."""
    now = samples[number]
    first = number
    while first > 0 and now.time - samples[first - 1].time <= 0.1:
        first -= 1
    return now.tasks == 0 and now.tick > samples[first].tick


def study(samples, marks):
    """One line of counts for each step."""
    said = verdicts(samples)
    times = [time for time, _, _ in said]
    stamps = [sample.time for sample in samples]
    steps = [(time, text[5:]) for time, text in marks if text.startswith("mark ")]
    for (start, name), (end, _) in zip(steps, [*steps[1:], (samples[-1].time + 1, "")]):
        low, high = bisect.bisect_left(stamps, start), bisect.bisect_left(stamps, end)
        row = {"step": name, "seconds": end - start, "samples": high - low, "changes": 0, "old": 0, "new": 0,
               "before": 0, "verdicts": collections.Counter(), "days": 0, "lead": None, "rest": None, "gap": 0.0}
        part = said[bisect.bisect_left(times, start):bisect.bisect_left(times, end)]
        row["verdicts"].update(verdict for _, verdict, _ in part)
        seen = []
        for number in range(max(low, 1), high):
            sample = samples[number]
            row["gap"] = max(row["gap"], sample.time - samples[number - 1].time)
            row["days"] += sample.date != samples[number - 1].date and sample.date and samples[number - 1].date and 1
            if not sample.changed:
                continue
            seen.append(sample.time)
            row["changes"] += 1
            row["old"] += old_rule(samples, number)
            last = bisect.bisect_right(times, sample.time) - 1
            row["new"] += last >= 0 and said[last][1] == IDLE
            first = bisect.bisect_right(times, samples[max(number - TURNS, 0)].time) - 1
            row["before"] += any(verdict == IDLE for _, verdict, _ in said[max(first, 0):last + 1])
        if seen:
            # How long before the first change the rule had stopped saying safe; below zero: after it.
            at = bisect.bisect_right(times, seen[0]) - 1
            while at >= 0 and said[at][1] != IDLE:
                at -= 1
            if at + 1 < len(said):
                row["lead"] = seen[0] - times[at + 1]
            row["rest"] = next((time - seen[-1] for time, verdict, _ in said
                                if time > seen[-1] and time < end and verdict == IDLE), None)
        yield row


def show(rows):
    print("단계 | 초 | 관찰 | 변경 | 옛 규칙 오판(때) | 새 규칙 오판(때) | 새 규칙 오판(직전) | 날짜 바뀜 | "
          "첫 변경보다 앞선 시간 | 마지막 변경 뒤 대기까지 | 가장 긴 빈틈 | 새 규칙의 판정")
    for r in rows:
        total = sum(r["verdicts"].values()) or 1
        print(r["step"], f"{r['seconds']:.1f}", r["samples"], r["changes"], r["old"], r["new"], r["before"], r["days"],
              *("-" if r[key] is None else f"{r[key]:.2f}" for key in ("lead", "rest")), f"{r['gap']:.3f}",
              ", ".join(f"{name} {100 * count / total:.0f}%" for name, count in r["verdicts"].most_common()), sep=" | ")


def test():
    idle = Sample(0, 0, 0, 8, 2026 | 4 << 24 | 8 << 16, 2, 0, 0, 0.2, 77, 0, 0, 0, 0, 2, 2, 0, 1, -1, -1, -1, -1, -1, -1)
    assert SAMPLE.size == len(SAMPLE.pack(*idle)) == 104

    def play(*parts):
        """Parts of (seconds, values, changed every so many samples, whether the loop turns)."""
        samples, loops, number = [], 1000.0, 0
        for seconds, values, every, turns in parts:
            for step in range(round(seconds * 100)):
                loops += 0.42 if turns else 0
                number += 1
                samples.append(idle._replace(time=number / 100, tick=int(loops),
                                             changed=int(bool(every) and step % every == every - 1), **values))
        return samples

    def rows(samples, *names):
        return {row["step"]: row for row in study(samples, [(time, f"mark {name}") for time, name in names])}

    live = play((5, {}, 0, True), (10, {"live": 1, "speed": 120, "games": 15}, 100, True), (5, {}, 0, True))
    found = rows(live, (0, "idle"), (5, "live"), (15.005, "after"))
    assert found["live"]["changes"] == 10 and found["live"]["old"] == 10 and found["live"]["new"] == 0
    assert found["live"]["before"] == 0 and found["idle"]["changes"] == found["after"]["changes"] == 0
    assert found["idle"]["verdicts"][IDLE] > 60 and found["live"]["verdicts"][IDLE] == 0
    # The same changes without the value that gives them away.
    hidden = [sample._replace(live=0, speed=0, games=0) for sample in live]
    assert rows(hidden, (0, "idle"), (5, "live"), (15.005, "after"))["live"]["new"] == 10
    # A day: the first change is only just after the loop stopped, and whoever asked before it was told "safe".
    day = rows(play((5, {}, 0, True), (0.5, {}, 4, False), (4, {"date": 2026 | 4 << 24 | 9 << 16}, 0, True)), (0, "day"))["day"]
    assert day["days"] == 1 and day["new"] < day["changes"] and day["before"] > day["new"], day
    assert day["lead"] < 0.1 and day["rest"] > 1.4
    # A value that could not be read is never safe.
    for broken in ({"live": -1}, {"p1": -1}, {"areas": 9}, {"areas": -1}, {"windows": -1}, {"marks": -1}, {"speed": -2**31}, {"tasks": -1}):
        assert rows(play((5, broken, 50, True)), (0, "x"))["x"]["verdicts"][IDLE] == 0, broken
    print("progress study (made-up samples only): ok")


def main():
    if sys.argv[1:] == ["--test"]:
        return test()
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    marks = [line.split(" ", 1) for line in pathlib.Path(sys.argv[1] + ".marks").read_text().splitlines()]
    samples = read(pathlib.Path(sys.argv[1] + ".samples"))
    print(f"관찰 {len(samples)}번, 한 번에 {sum(s.cost for s in samples) / len(samples):.2f}ms")
    show(study(samples, [(float(time), text) for time, text in marks]))


main()
