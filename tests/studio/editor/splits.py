"""Mock test of editing an ability with its values against left and right handers.

The rules are in plan/02-pipeline/split-edit.txt. The curve was read from the code of 27.6.90
and agrees with one test save; it is used for that build and for the raw values of five batting
abilities only. This is a design: editing power is not approved and no product code exists.
"""
import math
from dataclasses import astuple, dataclass, replace

BUILD = "27.6.90"
RAW = "원값"  # Not the value on screen, in an export or from a scout.
ABILITIES = ("파워", "갭", "선구안", "삼진 회피", "BABIP")  # Contact is made another way.
VALUES, LEVELS = (1, 150, 300, 400, 500, 600), (1, 150, 450, 900, 1800, 3500)
LEFT = 0.25  # How much the value against left handers counts.
# The most that rounding explained among the 12,380 players of the test save.
OVERALL_OFF, SPLIT_OFF = 1, 2


class Refused(Exception):
    """This cannot be calculated, or the rule is not known to hold here."""


@dataclass(frozen=True)
class Ability:
    """The four stored values. They are shown, changed, recorded and put back together."""
    overall: int
    left: int
    right: int
    ratio: float  # level(right) / level(left)


@dataclass(frozen=True)
class Preview:
    before: Ability
    after: Ability
    asked: float
    rounding: int  # after.overall minus what was asked for or kept


def level(value):
    if type(value) is not int or not VALUES[0] <= value <= VALUES[-1]:
        raise Refused("0이거나 범위 밖의 값")
    for i in range(len(VALUES) - 1):
        if value <= VALUES[i + 1]:
            part = (value - VALUES[i]) / (VALUES[i + 1] - VALUES[i])
            return LEVELS[i] + part * (LEVELS[i + 1] - LEVELS[i])


def value(amount):
    """The game cuts at the lowest value and we do not know what it does at the highest."""
    if not math.isfinite(amount) or not LEVELS[0] <= amount <= LEVELS[-1]:
        raise Refused("계산 결과가 범위 밖")
    for i in range(len(LEVELS) - 1):
        if amount <= LEVELS[i + 1]:
            part = (amount - LEVELS[i]) / (LEVELS[i + 1] - LEVELS[i])
            return math.floor(VALUES[i] + part * (VALUES[i + 1] - VALUES[i]) + 0.5)


def check_ratio(ratio):
    if type(ratio) is not float or not math.isfinite(ratio) or ratio <= 0:
        raise Refused("비율이 0 이하이거나 숫자가 아님")


def splits(overall, ratio):
    check_ratio(ratio)
    left = value(level(overall) / ((1 - LEFT) * ratio + LEFT))
    return left, value(level(left) * ratio)


def overall(left, right):
    return value(LEFT * level(left) + (1 - LEFT) * level(right))


def check(now, build, ability, kind, adjusted=False):
    """Whether the rule may be used, and whether these four values follow it at all."""
    if build != BUILD:
        raise Refused("확인하지 않은 빌드")
    if kind != RAW:
        raise Refused("원값이 아님")
    if ability not in ABILITIES:
        raise Refused("이 계산을 쓰지 않는 능력치")
    if adjusted:  # PLAYER+0x1298: another conversion, never seen in the test save.
        raise Refused("추가 보정이 있는 선수")
    left, right = splits(now.overall, now.ratio)
    if abs(overall(now.left, now.right) - now.overall) > OVERALL_OFF or \
            max(abs(left - now.left), abs(right - now.right)) > SPLIT_OFF:
        raise Refused("현재 값이 계산식과 맞지 않음")


def preview(now, what, asked, **where):
    """Like the game's edit page: the overall is made again from the two sides at the end."""
    check(now, **where)
    if what in ("left", "right"):
        new = replace(now, **{what: asked})
        ratio = level(new.right) / level(new.left)
        kept = overall(new.left, new.right)  # Nothing to compare with: it follows the sides.
    elif what in ("overall", "ratio"):
        kept, ratio = (asked, now.ratio) if what == "overall" else (now.overall, asked)
        new = replace(now, left=0, right=0)
        new = replace(new, **dict(zip(("left", "right"), splits(kept, ratio))))
    else:
        raise Refused("모르는 항목")
    if asked == getattr(now, what):
        raise Refused("같은 값")
    made = overall(new.left, new.right)
    if abs(made - kept) > OVERALL_OFF:
        raise Refused("반올림으로 설명되지 않는 차이")
    after = Ability(made, new.left, new.right, ratio)
    if after == now:
        raise Refused("반올림하면 바뀌는 값이 없음")
    check(after, **where)  # At the very edge the result could not be edited or checked again.
    return Preview(now, after, asked, made - kept)


class Record:
    """One job for all four values."""

    def __init__(self, player, shown):
        if player["파워"] != shown.before:
            raise Refused("미리보기 뒤에 바뀜")
        self.before, self.after = shown.before, shown.after
        player["파워"] = shown.after

    def undo(self, player):
        """Puts back what was recorded. Calculating it again could land one off."""
        if player["파워"] != self.after:
            raise Refused("다른 변경이 있음")
        player["파워"] = self.before


HERE = {"build": BUILD, "ability": "파워", "kind": RAW}


def refused(reason, action, *arguments, **named):
    try:
        action(*arguments, **named)
    except Refused as error:
        assert str(error) == reason, (str(error), reason)
        return
    raise AssertionError(f"not refused: {reason}")


def made(total, ratio):
    left, right = splits(total, ratio)
    return Ability(overall(left, right), left, right, ratio)


def test_curve():
    assert [level(v) for v in VALUES] == list(LEVELS) and [value(a) for a in LEVELS] == list(VALUES)
    assert all(value(level(v)) == v for v in range(1, 601))
    assert all(level(v) < level(v + 1) for v in range(1, 600))
    for bad in (0, -1, 601, 300.0, True, None):
        refused("0이거나 범위 밖의 값", level, bad)
    for bad in (0.99, 3500.1, math.nan, math.inf, 0.0):
        refused("계산 결과가 범위 밖", value, bad)


def test_directions():
    # Worked out by hand. level(264) = 378, times 1.25 = 472.5, which is 305.
    now = made(300, 1.25)
    assert astuple(now) == (299, 264, 305, 1.25)
    # Overall: the ratio stays and both sides move. 900 / 1.1875 = 757.9 and 756 * 1.25 = 945.
    shown = preview(now, "overall", 400, **HERE)
    assert astuple(shown.after) == (400, 368, 405, 1.25) and shown.rounding == 0
    # Asking for 300 gives 299: shown as rounding, not as what was asked for.
    shown = preview(made(200, 1.25), "overall", 300, **HERE)
    assert shown.after == now and shown.rounding == -1
    # One side: the other stays, overall and ratio follow. 0.25 * 378 + 0.75 * 900 = 769.5.
    shown = preview(now, "right", 400, **HERE)
    assert astuple(shown.after) == (371, 264, 400, 900 / 378)
    shown = preview(now, "left", 300, **HERE)
    assert astuple(shown.after) == (304, 300, 305, 1.05)
    # Ratio: the overall stays and both sides move.
    assert astuple(preview(now, "ratio", 1.0, **HERE).after) == (299, 299, 299, 1.0)
    assert astuple(preview(now, "ratio", 0.8, **HERE).after) == (299, 317, 286, 0.8)


def test_rounding_and_limits():
    """Every overall and a wide range of ratios: right within one, or refused. Never silently off."""
    results = {"같음": 0, "반올림": 0, "계산 불가": 0}
    for step in range(20, 73):  # 0.5 to 1.8, as far as the test save goes.
        ratio = step / 40
        for total in range(1, 601):
            try:
                now = made(400 if abs(total - 300) < 5 else 300, ratio)
                shown = preview(now, "overall", total, **HERE)
            except Refused as error:
                assert str(error) in ("계산 결과가 범위 밖", "반올림으로 설명되지 않는 차이"), error
                results["계산 불가"] += 1
                continue
            assert shown.after.overall - total == shown.rounding and abs(shown.rounding) <= 1
            assert shown.after.ratio == ratio
            results["반올림" if shown.rounding else "같음"] += 1
            check(shown.after, **HERE)
    assert all(results.values()), results
    print("  ", results)

    now = made(300, 1.25)
    for what in ("overall", "left", "right"):
        for bad in (0, -5, 601, 250.5, None):
            refused("0이거나 범위 밖의 값", preview, now, what, bad, **HERE)
    for bad in (0.0, -1.0, math.nan, math.inf, 1, None):
        refused("비율이 0 이하이거나 숫자가 아님", preview, now, "ratio", bad, **HERE)
    refused("계산 결과가 범위 밖", preview, now, "ratio", 1e9, **HERE)
    refused("계산 결과가 범위 밖", preview, now, "ratio", 1e-300, **HERE)
    refused("계산 결과가 범위 밖", preview, now, "overall", 600, **HERE)  # Right would pass 600.
    refused("계산 결과가 범위 밖", preview, now, "overall", 1, **HERE)  # Left would be below 1.
    refused("같은 값", preview, now, "overall", 299, **HERE)
    refused("반올림하면 바뀌는 값이 없음", preview, now, "overall", 300, **HERE)
    refused("모르는 항목", preview, now, "talent", 300, **HERE)


def test_where_it_holds():
    now = made(300, 1.25)
    for reason, change in (("확인하지 않은 빌드", {"build": "27.6.91"}), ("원값이 아님", {"kind": "화면값"}),
                           ("원값이 아님", {"kind": "CSV"}), ("원값이 아님", {"kind": "스카우트 평가"}),
                           ("이 계산을 쓰지 않는 능력치", {"ability": "컨택"}),
                           ("추가 보정이 있는 선수", {"adjusted": True})):
        refused(reason, preview, now, "overall", 400, **{**HERE, **change})
    # Values that do not belong together: the rule does not describe this player.
    refused("현재 값이 계산식과 맞지 않음", preview, replace(now, overall=301), "overall", 400, **HERE)
    refused("현재 값이 계산식과 맞지 않음", preview, replace(now, ratio=1.5), "overall", 400, **HERE)
    for bad, reason in ((replace(now, left=0), "0이거나 범위 밖의 값"),
                        (replace(now, overall=0), "0이거나 범위 밖의 값"),
                        (replace(now, ratio=0.0), "비율이 0 이하이거나 숫자가 아님")):
        refused(reason, preview, bad, "overall", 400, **HERE)
    preview(replace(now, overall=300), "overall", 400, **HERE)  # One off is usual.


def test_one_unit():
    for now in (made(300, 1.25), replace(made(300, 1.25), overall=300), made(77, 0.6180339887)):
        for what, asked in (("overall", 200), ("left", 200), ("right", 200), ("ratio", 1.1)):
            player = {"파워": now}
            shown = preview(now, what, asked, **HERE)
            job = Record(player, shown)
            assert player["파워"] == shown.after != now
            job.undo(player)
            assert player["파워"] == now  # All four, the ratio to the last digit.
            refused("다른 변경이 있음", job.undo, player)
    player = {"파워": made(300, 1.25)}
    shown = preview(player["파워"], "overall", 200, **HERE)
    player["파워"] = replace(player["파워"], left=263)
    refused("미리보기 뒤에 바뀜", Record, player, shown)
    job = Record(player, preview(player["파워"], "overall", 200, **HERE))
    player["파워"] = replace(player["파워"], ratio=1.2500001)  # Any of the four counts.
    refused("다른 변경이 있음", job.undo, player)


for test in (test_curve, test_directions, test_rounding_and_limits, test_where_it_holds, test_one_unit):
    test()
print("split ability design (model only): ok")
