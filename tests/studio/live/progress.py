"""Judges what progress.c wrote down in an isolated game (#17). Nothing here touches a game.

usage: python3 -I progress.py LOAD [--expect STEP,STEP...]   LOAD.samples and LOAD.marks
       python3 -I progress.py --test                         the same on made-up samples
--expect names the steps that were planned, in order; without it a forgotten mark between two
steps cannot be noticed.

Exit status: 0 for a whole record, 3 if only a part of it could be judged (what is lacking is
said, and the counts are of the rest), 2 if nothing could. A whole record has nothing cut off
or impossible in it, no hole longer than the rule allows, covers every step from its mark on,
and ends with the step 종료. How the rules did is in the counts, not in the status.

For each step between two marks it asks, whenever a watched player was seen to have changed,
what two rules said about the game:
  old   main loop turning within the last 0.1 s and no unfinished task: safe
  new   the state table (game_state.py), looked at every 50 ms as an app would
A change is seen when that player is next looked at, so it was made between that look and the
one before. "때" counts changes where the rule said safe when the change was seen. "직전"
counts those where the new rule said safe at any time from just before it could have been made:
somebody who had asked then, and written, would have met the change.
"""
import argparse
import bisect
import collections
import contextlib
import io
import pathlib
import math
import struct
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from game_state import BUILD, GAP_MS, IDLE, SIM_PAGE, UNKNOWN, Reading, WINDOW_MS, is_day, judge, one  # noqa: E402

SAMPLE = struct.Struct("<d3iI3ifQ14i")
Sample = collections.namedtuple("Sample", "time tick tasks workers date load changed place cost database "
                                          "live speed games windows marks areas p0 p1 p2 p3 p4 p5 p6 p7")
TURNS = 10  # each watched player is looked at on every tenth sample
STEP = 0.05
PER_SAMPLE = 24
END = "종료"


def day(sample):
    return (sample.date & 0xffff) * 10000 + (sample.date >> 24) * 100 + (sample.date >> 16 & 0xff)


def strange(sample):
    """Why this cannot be what progress.c wrote, or None. Also met by records of another layout."""
    if not math.isfinite(sample.time) or sample.time <= 0:
        return "시각이 정상이 아니다"
    if not math.isfinite(sample.cost) or sample.cost < 0:
        return "읽은 시간이 정상이 아니다"
    if not -1 <= sample.load < 100 or not 0 <= sample.changed <= PER_SAMPLE or not -1 <= sample.live < 256 or \
            sample.marks not in (-1, 0, 1, 2, 3) or min(sample.tasks, sample.games, sample.windows, sample.areas) < -1:
        return "있을 수 없는 값이다"
    if sample.date and not is_day(day(sample)):
        return "달력에 없는 날짜다"
    return None


def read(path):
    """The samples up to the first that cannot be true, and what is wrong with the file."""
    data = path.read_bytes()
    bad, samples = [], []
    if not data:
        return [], ["기록이 비었다"]
    if len(data) % SAMPLE.size:
        bad.append(f"마지막 기록이 잘렸다: {len(data) % SAMPLE.size}바이트 남음")
    count = len(data) // SAMPLE.size
    for number, values in enumerate(SAMPLE.iter_unpack(data[:count * SAMPLE.size])):
        sample = Sample(*values)
        why = strange(sample)
        if why is None and samples and sample.time <= samples[-1].time:
            why = "시각이 앞 기록과 같다" if sample.time == samples[-1].time else "시각이 거꾸로 간다"
        if why:
            bad.append(f"{number + 1}번째 기록부터 {count - number}개를 뺐다: {why}")
            break
        samples.append(sample)
    return samples, bad


def read_marks(path):
    marks, bad = [], []
    for line in path.read_text(encoding="utf-8").splitlines():
        time, _, text = line.partition(" ")
        try:
            time = float(time)
        except ValueError:
            time = math.nan
        if not math.isfinite(time) or not text or marks and time < marks[-1][0]:
            bad.append("표시 파일에 읽을 수 없거나 순서가 뒤바뀐 줄이 있다")
            break
        marks.append((time, text))
    return marks, bad


def lacking(samples, marks, expected=None):
    """What a record needs to count as whole and does not have."""
    steps = [(time, text[5:]) for time, text in marks if text.startswith("mark ")]
    names = [name for _, name in steps]
    if not steps:
        yield "단계의 시작 표시가 하나도 없다"
        return
    if any(not name.strip() for name in names):
        yield "이름 없는 단계가 있다"
    if expected is not None and names != expected:
        yield f"계획한 단계와 다르다: 계획 {len(expected)}개, 표시 {len(names)}개"
    if names[-1] != END or END in names[:-1]:
        yield "종료 표시가 없거나 마지막이 아니다"
    if samples[0].time > steps[0][0]:
        yield f"첫 단계가 시작된 뒤에야 기록이 시작된다: {samples[0].time - steps[0][0]:.1f}초 없음"
    for (start, name), (end, _) in zip(steps, [*steps[1:], (math.inf, "")]):
        if not any(start <= sample.time < end for sample in samples):
            yield f"단계에 기록이 없다: {name}"
    holes = [after.time - before.time for before, after in zip(samples, samples[1:])
             if after.time - before.time > GAP_MS / 1000]
    if holes:
        yield f"{GAP_MS / 1000}초보다 긴 공백 {len(holes)}번, 합 {sum(holes):.1f}초"


def watching(samples, marks):
    """For each sample whether players were being watched. Without, "no change" says nothing."""
    starts = [(time, int(text.split()[1])) for time, text in marks
              if text.startswith("watching ") and text.split()[1].isdigit()]
    found, on, at = [], False, 0
    before = None
    for sample in samples:
        if sample.load < 2 or before is not None and sample.database != before.database:
            on = False
        while at < len(starts) and starts[at][0] <= sample.time:
            on, at = starts[at][1] > 0 and sample.load >= 2, at + 1
        found.append(on)
        before = sample
    return found


def reading(sample, session):
    """The look that an app would have had. What could not be read is None."""
    # The screen has areas with a page of their own; a run of days fills one of them.
    # One that was not recorded or not read could be that one.
    pages = sample[-8:][:sample.areas] if 0 < sample.areas <= 8 else ()

    def known(value):
        return None if value == -1 else value

    return Reading(time=round(sample.time * 1000), loops=sample.tick, build=BUILD, load=sample.load,
                   session=session, date=day(sample), live=known(sample.live),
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
    said, watched = verdicts(samples), watching(samples, marks)
    times = [time for time, _, _ in said]
    stamps = [sample.time for sample in samples]
    steps = [(time, text[5:]) for time, text in marks if text.startswith("mark ")]
    for (start, name), (end, _) in zip(steps, [*steps[1:], (samples[-1].time + 1, "")]):
        low, high = bisect.bisect_left(stamps, start), bisect.bisect_left(stamps, end)
        row = {"step": name, "seconds": end - start, "samples": high - low, "changes": 0, "old": 0, "new": 0,
               "before": 0, "verdicts": collections.Counter(), "days": 0, "lead": None, "rest": None, "gap": 0.0,
               "watched": sum(watched[low:high]),
               "unread": sum(sample.load >= 2 and one(reading(sample, 1)) == UNKNOWN and not sample.windows > 0
                             for sample in samples[low:high])}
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
          "첫 변경보다 앞선 시간 | 마지막 변경 뒤 대기까지 | 가장 긴 빈틈 | "
          "지켜본 관찰 | 읽지 못하거나 모르는 값 | 새 규칙의 판정")
    for r in rows:
        total = sum(r["verdicts"].values()) or 1
        print(r["step"], f"{r['seconds']:.1f}", r["samples"], r["changes"], r["old"], r["new"], r["before"], r["days"],
              *("-" if r[key] is None else f"{r[key]:.2f}" for key in ("lead", "rest")), f"{r['gap']:.3f}",
              f"{100 * r['watched'] / (r['samples'] or 1):.0f}%", r["unread"],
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
    test_record(play, rows, idle)
    print("progress study (made-up samples only): ok")


def test_record(play, rows, idle):
    """A record that is not whole must never pass for one."""
    samples = play((5, {}, 0, True), (5, {"live": 1, "speed": 120, "games": 15}, 100, True), (4, {}, 0, True))
    text = ["0.0050 save somewhere", "0.0100 mark 대기", "0.5000 watching 240 players", "5.0000 mark 실시간", "10.0050 mark 종료"]
    plan = ["대기", "실시간", "종료"]
    size = SAMPLE.size
    with tempfile.TemporaryDirectory() as folder:
        path = str(pathlib.Path(folder) / "load")

        def run(data=b"".join(SAMPLE.pack(*sample) for sample in samples), marks=text, expected=plan):
            pathlib.Path(path + ".samples").write_bytes(data)
            pathlib.Path(path + ".marks").write_text("\n".join(marks) + "\n", encoding="utf-8")
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                code = judge_record(path, expected)
            assert ("판정: 온전한 기록" in said.getvalue()) == (code == 0), said.getvalue()
            return code, said.getvalue()

        whole = b"".join(SAMPLE.pack(*sample) for sample in samples)
        assert run()[0] == 0 and run(expected=None)[0] == 0
        assert "계획한 단계와 대조하지 않았다" in run(expected=None)[1]
        for cut in (1, 50, size - 1):  # cut off in the middle of the last record, or something behind it
            assert run(whole[:-cut])[0] == 3 and "잘렸다" in run(whole + b"x" * cut)[1], cut
        for nothing in (b"", b"x", whole[:size - 1], b"x" * size * 20):
            assert run(nothing)[0] == 2, len(nothing)
        for change in ({"time": samples[699].time}, {"time": samples[600].time}, {"time": math.nan}, {"time": math.inf},
                       {"time": 0.0}, {"cost": math.nan}, {"cost": -1.0}, {"load": 1000}, {"changed": 25}, {"changed": -1},
                       {"live": 256}, {"marks": 9}, {"tasks": -2}, {"date": 2026 | 13 << 24 | 8 << 16}):
            spoiled = [*samples[:700], samples[700]._replace(**change), *samples[701:]]
            code, said = run(b"".join(SAMPLE.pack(*sample) for sample in spoiled))
            assert code == 3 and "701번째 기록부터 700개를 뺐다" in said, (change, said)
        hole = b"".join(SAMPLE.pack(*sample) for sample in samples if not 7 < sample.time < 8)
        assert run(hole)[0] == 3 and "공백 1번" in run(hole)[1]
        # The record starts late, stops early, or a mark is missing.
        assert run(whole[200 * size:])[0] == 3 and run(whole[:900 * size])[0] == 3
        for marks in (text[:-1], text[:3] + text[4:], [text[0], *text[2:]], text + ["11.0 mark 저장"], text[:1] + text[2:3],
                      text[:-1] + ["1.0 mark 종료"], text[:-1] + ["x mark 종료"], text[:-1] + ["10.0050 mark"], []):
            assert run(marks=marks)[0] in (2, 3), marks
        assert run(marks=text[:1] + text[2:3])[0] == 2
        # Nobody was watched, or no save was open: nothing was observed.
        assert run(marks=[line for line in text if "watching" not in line])[0] == 2
        assert run(marks=[line.replace("240", "0") for line in text])[0] == 2
        assert run(b"".join(SAMPLE.pack(*sample._replace(load=0)) for sample in samples))[0] == 2
        # A value never read: the changes were seen, but no rule could be judged.
        code, said = run(b"".join(SAMPLE.pack(*sample._replace(areas=-1, p0=-1, live=-1)) for sample in samples))
        assert code == 2 and "한 번도 판정하지 못했다" in said
        for missing in (".samples", ".marks"):
            run()
            pathlib.Path(path + missing).unlink()
            with contextlib.redirect_stdout(io.StringIO()):
                assert judge_record(path, plan) == 2


def judge_record(path, expected=None):
    """Prints the study of one record and returns the exit status."""
    try:
        samples, bad = read(pathlib.Path(path + ".samples"))
        marks, more = read_marks(pathlib.Path(path + ".marks"))
    except (OSError, UnicodeDecodeError) as error:
        print(f"판정: 쓸 수 없음. 읽지 못했다: {error.__class__.__name__}")
        return 2
    bad += more
    if samples:
        bad += lacking(samples, marks, expected)
    rows = list(study(samples, marks)) if samples else []
    useful = [row for row in rows if row["watched"]]
    if not useful:
        print("판정: 쓸 수 없음.", *bad, "선수를 지켜본 구간이 없다", sep="\n  ")
        return 2
    print(f"관찰 {len(samples)}번, {samples[-1].time - samples[0].time:.1f}초, 한 번에 {sum(s.cost for s in samples) / len(samples):.2f}ms")
    show(rows)
    if all(set(row["verdicts"]) <= {UNKNOWN} for row in useful):
        print("판정: 쓸 수 없음. 지켜본 구간에서 한 번도 판정하지 못했다", *bad, sep="\n  ")
        return 2
    if expected is None:
        print("계획한 단계와 대조하지 않았다 (--expect)")
    if bad:
        print("판정: 부분 자료. 위의 수는 남은 기록만 센 것이다", *bad, sep="\n  ")
        return 3
    print("판정: 온전한 기록")
    return 0


def main():
    if sys.argv[1:] == ["--test"]:
        return test()
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("load")
    parser.add_argument("--expect", type=lambda text: text.split(","))
    asked = parser.parse_args()
    return judge_record(asked.load, asked.expect)


if __name__ == "__main__":
    sys.exit(main())
