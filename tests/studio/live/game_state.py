"""Mock test of the state table in plan/02-pipeline/safe-point.txt (27.6.90).

A model on made-up readings. Where the values are kept was read from the game's code and has
not been watched in a running game. Nothing here reads, locks or changes a game.

Two conditions stay apart and editing needs both:
  judge    what the game seems to be doing. Anything unclear is UNKNOWN.
  Held     proof that the game cannot change its data while we look and write.
           No way to get one is known, so every edit is refused today.
"""
import datetime
from dataclasses import dataclass, fields, replace

BUILD = "27.6.90"
# How long and how closely to look first. Chosen by us: real-time games move about once a second.
# Looks closer than about 50 ms would see the loop stand still in a quiet game.
WINDOW_MS, GAP_MS = 1500, 100
SIM_PAGE = 0x21

IDLE, DAY, DAYS, LIVE, PAUSED, GAME = (
    "일반 대기", "하루 진행", "여러 날 진행", "실시간 시뮬레이션", "일시 정지", "직접 경기 진행")
CLOSED, LOADING, SAVING, BUSY, WORKERS, UNKNOWN = (
    "세이브 없음", "로드 중", "저장 중", "처리 중", "백그라운드 작업", "판정 불가")


@dataclass(frozen=True)
class Reading:
    """One look. None means that the value could not be read."""
    time: int                   # ms, ours
    loops: int = 0              # main_loop_tick
    build: str = BUILD
    load: int = 2               # DATABASE::load_database_result
    session: int = 1            # from the watch of game_host.c
    date: int = 20260401
    live: int = 0               # WORLD+0x970
    speed: int = 0              # WORLD+0x974
    games: int = 0              # WORLD+0x924
    page: int = 1               # the number of the page in front
    windows: int = 0            # open message windows
    jobs: int = 0               # THREAD_POOL+0x08
    save_started: bool = False  # the marks in the save's folder
    save_completed: bool = True


@dataclass(frozen=True)
class Held:
    """The game cannot change anything since this time. Only the model can make one."""
    since: int
    until: int


def is_day(date):
    """A day of the calendar written as YYYYMMDD. Which years a game may reach is not known."""
    if not 1000_00_00 < date < 10000_00_00:
        return False
    try:
        datetime.date(date // 10000, date // 100 % 100, date % 100)
    except ValueError:
        return False
    return True


# What cannot be a value at all: times, counts and the numbers of a page or a session are never
# below zero, and a session starts at 1. How high they may go is not known, so nothing is said
# about that. live, load and speed have a meaning below, where a value we do not know is UNKNOWN.
LOWEST = {"time": 0, "loops": 0, "session": 1, "games": 0, "page": 0, "windows": 0, "jobs": 0}


def valid(reading):
    """Whether this is a look at all. Asked of every one before anything is calculated with it."""
    if type(reading) is not Reading:
        return False
    for field in fields(Reading):
        value = getattr(reading, field.name)
        wanted = str if field.name == "build" else bool if field.name.startswith("save") else int
        if type(value) is not wanted or wanted is int and value < LOWEST.get(field.name, value):
            return False
    return reading.build == BUILD and is_day(reading.date)


def one(reading):
    """What a single look says. IDLE only means that nothing speaks against it."""
    if type(reading) is Reading and valid(replace(reading, date=20000101)) and reading.load in (0, 1):
        return (CLOSED, LOADING)[reading.load]  # There need not be a day yet.
    if not valid(reading):
        return UNKNOWN
    if reading.load not in (2, 3):  # Failed, or a value we do not know.
        return UNKNOWN
    if reading.live not in (0, 1):
        return UNKNOWN
    if reading.save_started:
        return SAVING
    if not reading.save_completed:  # The last save did not end well.
        return UNKNOWN
    if reading.live:
        return LIVE if reading.speed > 0 else PAUSED
    if reading.page == SIM_PAGE:  # Also after it was stopped: the last day may still be running.
        return DAYS
    if reading.games:
        return GAME
    if reading.windows:  # The game waits inside something that it has not finished.
        return UNKNOWN
    return WORKERS if reading.jobs else IDLE


def judge(readings):
    """What the game does, from looks that cover WINDOW_MS. Every doubt ends in UNKNOWN."""
    if type(readings) not in (list, tuple) or not readings:
        return UNKNOWN
    last = one(readings[-1])
    if last != IDLE:
        return last
    if not all(map(valid, readings)):  # Before the first subtraction below.
        return UNKNOWN
    times = [reading.time for reading in readings]
    gaps = [after - before for before, after in zip(times, times[1:])]
    if times[-1] - times[0] < WINDOW_MS or any(not 0 < gap <= GAP_MS for gap in gaps):
        return UNKNOWN
    for reading in reversed(readings):
        if one(reading) != IDLE:  # It was busy a moment ago: wait for a whole quiet window.
            return UNKNOWN
    if len({reading.session for reading in readings}) > 1:
        return UNKNOWN
    if len({reading.date for reading in readings}) > 1:
        return DAY
    loops = [reading.loops for reading in readings]
    if any(after < before for before, after in zip(loops, loops[1:])):
        return UNKNOWN
    if any(after == before for before, after in zip(loops, loops[1:])):
        return BUSY  # A day, a save or a recalculation: the loop cannot tell them apart.
    return IDLE


def refusals(readings, held=None, locked=None):
    """Why nothing may be written. Empty only when both conditions are met.

    While the game is held its loop stands still, so judge() looks before, and locked is one
    more look from inside that must show the same game.
    """
    found, state = [], judge(readings)
    if state != IDLE:
        found.append(f"상태: {state}")
    if type(held) is not Held or type(held.since) is not int or type(held.until) is not int or \
            not 0 <= held.since < held.until:
        found.append("동시 변경을 막을 방법이 없음")
    elif state == IDLE:
        before = readings[-1]
        if not valid(locked) or not held.since <= locked.time < held.until or \
                not before.time <= held.since <= before.time + GAP_MS:
            found.append("막은 뒤에 다시 확인하지 않음")
        elif replace(locked, time=0, loops=0) != replace(before, time=0, loops=0) or \
                not before.loops <= locked.loops <= before.loops + 10:
            found.append("막는 사이에 바뀜")
    return found


def quiet(**values):
    """Looks every 50 ms at a game that runs about 40 loops a second."""
    return [Reading(time, loops=1000 + time // 25, **values) for time in range(0, 1601, 50)]


def then(readings, **values):
    """The same, but the last look differs."""
    return [*readings[:-1], replace(readings[-1], **values)]


def test_states():
    table = (
        (IDLE, {}), (IDLE, {"load": 3}), (IDLE, {"speed": 3}),  # A speed left from before.
        (LIVE, {"live": 1, "speed": 1}), (LIVE, {"live": 1, "speed": 120, "games": 15}),
        (PAUSED, {"live": 1, "speed": 0}), (PAUSED, {"live": 1, "speed": -1, "games": 15}),
        (DAYS, {"page": SIM_PAGE}), (DAYS, {"page": SIM_PAGE, "jobs": 9}),
        (GAME, {"games": 1}), (CLOSED, {"load": 0}), (LOADING, {"load": 1}),
        (SAVING, {"save_started": True, "save_completed": False}), (SAVING, {"save_started": True}),
        (WORKERS, {"jobs": 1}),
        # Not known, or not known to be good.
        (UNKNOWN, {"save_completed": False}), (UNKNOWN, {"windows": 1}), (UNKNOWN, {"load": 4}),
        (UNKNOWN, {"load": -1}), (UNKNOWN, {"live": 2}), (UNKNOWN, {"live": 255}),
        (UNKNOWN, {"games": -1}), (UNKNOWN, {"jobs": -1}), (UNKNOWN, {"windows": -1}),
        (UNKNOWN, {"page": -1}), (UNKNOWN, {"build": "27.6.91"}))
    for expected, values in table:
        assert judge(quiet(**values)) == expected, (expected, values)
        assert judge(then(quiet(), **values)) == expected, "one look is enough to refuse"
        assert (refusals(quiet(**values), Held(1600, 9999), replace(
            quiet(**values)[-1], time=1601)) == []) == (expected == IDLE)
    for field in fields(Reading):  # Every value is needed, and a wrong type is no value.
        for bad in (None, "x" if field.name != "build" else 1):
            if field.name != "time":
                assert judge(then(quiet(), **{field.name: bad})) == UNKNOWN, field.name


def test_bad_input():
    """Whatever is handed over, the answer is a refusal and never an exception."""
    base, held = quiet(), Held(1605, 2000)
    inside = replace(base[-1], time=1610)
    assert refusals(base, held, inside) == []
    bad = [{field.name: value} for field in fields(Reading)
           for value in (None, "x", 1.0, [], float("nan"), *([True] if field.type is int else [1]))
           if not (field.name == "build" and value == BUILD)]
    bad += [{name: -1} for name in ("time", "loops", "session", "games", "page", "windows", "jobs")] + [{"session": 0}]
    bad += [{"date": date} for date in (0, 1, -20260401, 20260001, 20261301, 20260400, 20260230, 20270229, 260401,
                                     120260401)]
    bad += [{"load": 4}, {"load": -1}, {"live": 2}, {"live": -1}]
    for values in bad:
        for place in (0, 1, len(base) // 2, len(base) - 2, len(base) - 1):
            readings = [*base[:place], replace(base[place], **values), *base[place + 1:]]
            assert judge(readings) == UNKNOWN, (values, place)
            assert refusals(readings, held, inside) == ["상태: 판정 불가"], (values, place)
        assert judge([replace(reading, **values) for reading in base]) == UNKNOWN, values
        assert refusals(base, held, replace(inside, **values)) in (
            ["막은 뒤에 다시 확인하지 않음"], ["막는 사이에 바뀜"]), values
    for junk in (None, 0, "x", {}, {"time": 1}, held):  # A look that is missing or is none.
        for place in (0, len(base) // 2, len(base) - 1):
            assert judge([*base[:place], junk, *base[place + 1:]]) == UNKNOWN, (junk, place)
        assert refusals(base, held, junk) == ["막은 뒤에 다시 확인하지 않음"], junk
        assert judge(junk) == UNKNOWN and refusals(junk, held, inside) == ["상태: 판정 불가"]
    for since, until in ((None, 2000), (1605, None), ("x", 2000), (1605.0, 2000), (True, 2000), (1605, 1605),
                         (2000, 1605), (-1, 2000)):
        assert refusals(base, Held(since, until), inside) == ["동시 변경을 막을 방법이 없음"]
    # Order and distance in time.
    assert judge(base[::-1]) == judge([base[1], base[0], *base[2:]]) == judge([base[0], *base]) == UNKNOWN
    assert judge([*base[:-1], replace(base[-1], time=base[-2].time + GAP_MS + 1)]) == UNKNOWN
    assert judge([*base[:-1], replace(base[-1], time=base[-2].time + GAP_MS)]) == IDLE
    # There is no day before a save is open; that is a state and no fault.
    assert judge(quiet(load=0, date=0)) == CLOSED and judge(quiet(load=1, date=0)) == LOADING
    # High values are not refused for being high: no limit is known.
    assert judge(quiet(page=10 ** 6, session=2 ** 40, speed=10 ** 6)) == IDLE
    assert judge(quiet(jobs=10 ** 6)) == WORKERS and judge(quiet(games=10 ** 6)) == GAME


def test_over_time():
    base = quiet()
    middle = len(base) // 2

    def change(**values):
        return [*base[:middle], *(replace(one_, **values) for one_ in base[middle:])]

    assert judge([]) == judge(base[:1]) == judge(base[:-3]) == UNKNOWN  # Too short.
    assert judge([*base[:5], *base[8:]]) == UNKNOWN  # Our own looking stopped for a while.
    assert judge([*base[:5], base[4], *base[5:]]) == UNKNOWN
    assert judge(change(date=20260402)) == DAY
    assert judge(change(session=2)) == UNKNOWN
    assert judge([*base[:middle], *(replace(r, loops=r.loops - 900) for r in base[middle:])]) == UNKNOWN
    stood = base[middle].loops
    assert judge([*base[:middle], *(replace(r, loops=stood) for r in base[middle:])]) == BUSY
    # One look at a state that has ended, and the gap between two days of a run.
    for values in ({"live": 1, "speed": 1}, {"live": 1}, {"jobs": 4}, {"page": SIM_PAGE},
                   {"games": 1}, {"save_started": True}, {"load": 1}, {"windows": 1}):
        readings = [*base[:middle], replace(base[middle], **values), *base[middle + 1:]]
        assert judge(readings) == UNKNOWN, values

    # The counterexample of 2027-01-01: loops and jobs of a real-time game look idle.
    watched = quiet(live=1, speed=120, games=15)
    assert all(r.jobs == 0 for r in watched) and judge(watched) == LIVE
    assert judge([replace(r, live=0, games=0) for r in watched]) == IDLE, "without the new values"


def test_two_conditions():
    base = quiet()
    assert judge(base) == IDLE and refusals(base) == ["동시 변경을 막을 방법이 없음"]
    assert refusals(quiet(live=1)) == ["상태: 일시 정지", "동시 변경을 막을 방법이 없음"]
    for wrong in (True, "확보", 1600, object()):
        assert refusals(base, wrong) == ["동시 변경을 막을 방법이 없음"]
    held, inside = Held(1605, 2000), replace(base[-1], time=1610, loops=base[-1].loops + 1)
    assert refusals(base, held, inside) == []  # In the model only.
    assert refusals(quiet(jobs=1), held, replace(inside, jobs=1)) == ["상태: 백그라운드 작업"]
    for bad_held, look in ((held, None), (held, replace(inside, time=1604)), (held, replace(inside, time=2000)),
                           (Held(1599, 2000), inside), (Held(1701, 2000), replace(inside, time=1710))):
        assert refusals(base, bad_held, look) == ["막은 뒤에 다시 확인하지 않음"]
    for values in ({"live": 1}, {"jobs": 1}, {"date": 20260402}, {"session": 2}, {"page": 2},
                   {"loops": base[-1].loops + 11}, {"loops": 0}, {"windows": 1}, {"speed": 1}):
        assert refusals(base, held, replace(inside, **values)) == ["막는 사이에 바뀜"], values


def test_blind_spot():
    """What no reading can show. This is why judge() alone never allows an edit."""
    # A recalculation of 20 ms between two looks leaves the same readings as a quiet game,
    # and the user can start a day right after the last look.
    assert judge(quiet()) == IDLE
    assert refusals(quiet()) != []


if __name__ == "__main__":
    for test in (test_states, test_bad_input, test_over_time, test_two_conditions, test_blind_spot):
        test()
    print("game state table (model only): ok")
