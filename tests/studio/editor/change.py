"""Mock test of the design in plan/02-pipeline/first-edits.txt for speed and work ethic.

Everything here is a model: a pretend game made of dictionaries. Nothing reads or
writes the real game, and no product code exists yet. The test fixes which cases the
real implementation must refuse, undo or report.
"""
import copy

BUILD = "27.6.90"
# New values: the range of the game's own edit screen without 0, whose meaning is unknown.
# Recovery never uses it: an original value may be above it (work ethic 232 was seen).
FIELDS = {"스피드": (1, 250, True), "성실성": (1, 200, False)}


class Refused(Exception):
    """Nothing was written."""


class Lost(Exception):
    """The connection ended; what the game did is unknown."""


def valuation(player):
    """Stands for recalculate_all_values: depends on speed, but also on other things."""
    return player["스피드"] * 3 + player["성적"]


class Game:
    def __init__(self):
        self.build, self.save, self.day, self.still, self.trouble = BUILD, "양키스", 1, True, None
        self.backup = True
        self.players = {7: {"이름": "가", "스피드": 120, "성실성": 232, "성적": 40, "연봉": 5},
                        8: {"이름": "나", "스피드": 60, "성실성": 90, "성적": 10, "연봉": 3}}
        for player in self.players.values():
            player["평가"] = valuation(player)
        self.writes = 0

    def write(self, who, field, value):
        self.writes += 1
        trouble, self.trouble = self.trouble, None
        if trouble == "lost before":
            raise Lost
        if trouble != "ignored":
            self.players[who][field] = value
        if trouble == "neighbour":
            self.players[who]["연봉"] += 1
        if trouble == "stuck":
            self.players[who][field] = value + 1
            self.trouble = "ignored"
        if trouble == "lost after":
            raise Lost
        if FIELDS[field][2] and trouble != "no recalculation":
            self.players[who]["평가"] = valuation(self.players[who])


class Editor:
    def __init__(self, game):
        self.game, self.journal, self.journal_works = game, [], True

    def check_place(self, plan):
        """Is this the save, the player and the moment the user looked at?"""
        game = self.game
        if game.build != BUILD:
            raise Refused("빌드")
        if game.save != plan["세이브"]:
            raise Refused("세이브")
        if not game.still:
            raise Refused("진행 중이거나 알 수 없음")
        if game.players.get(plan["번호"], {}).get("이름") != plan["이름"]:
            raise Refused("선수")

    def preview(self, who, field, value):
        low, high, _ = FIELDS[field]
        if type(value) is not int or not low <= value <= high:
            raise Refused("범위")
        player = self.game.players[who]
        if player[field] == value:
            raise Refused("같은 값")
        return {"세이브": self.game.save, "날짜": self.game.day, "번호": who, "이름": player["이름"],
                "필드": field, "새 값": value, "이전": copy.deepcopy(player)}

    def apply(self, plan):
        if any(entry["상태"] in ("쓰는 중", "확인 필요") for entry in self.journal):
            raise Refused("끝나지 않은 작업")
        self.check_place(plan)
        if self.game.day != plan["날짜"] or self.game.players[plan["번호"]] != plan["이전"]:
            raise Refused("미리보기 뒤에 바뀜")
        if not self.game.backup:
            raise Refused("세이브 사본 없음")
        if not self.journal_works:
            raise Refused("복구 기록 실패")
        entry = {**copy.deepcopy(plan), "상태": "쓰는 중"}
        self.journal.append(entry)
        return self.put(entry, plan["새 값"], "적용", "이전 값으로 되돌림")

    def undo(self, entry, date_confirmed=False):
        if entry["상태"] != "적용":
            raise Refused("복구할 상태가 아님")
        self.check_place(entry)
        now = self.game.players[entry["번호"]][entry["필드"]]
        if now == entry["이전"][entry["필드"]]:
            entry["상태"] = "이미 원래 값"
            return entry["상태"]
        if now != entry["새 값"]:
            raise Refused("다른 변경이 있음")
        if self.game.day != entry["날짜"] and not date_confirmed:
            raise Refused("날짜가 지남")
        entry["상태"] = "쓰는 중"
        # No range check: the original goes back exactly as it was.
        return self.put(entry, entry["이전"][entry["필드"]], "복구", "적용")

    def put(self, entry, value, done, undone):
        """Write one value and look at the whole record; on trouble put the old one back."""
        who, field = entry["번호"], entry["필드"]
        before = copy.deepcopy(self.game.players[who])
        try:
            self.game.write(who, field, value)
            if self.matches(who, field, value, before):
                entry["상태"] = done
                return done
            self.game.write(who, field, before[field])
        except Lost:
            entry["상태"] = "확인 필요"
            return entry["상태"]
        entry["상태"] = undone if self.game.players[who] == before else "확인 필요"
        return entry["상태"]

    def matches(self, who, field, value, before):
        expected = {**before, field: value}
        if FIELDS[field][2]:
            expected["평가"] = valuation(expected)
        return self.game.players[who] == expected

    def look_again(self, entry):
        """After a lost connection: read only, and unlock only what is certain."""
        if entry["상태"] != "확인 필요":
            raise Refused("확인할 것이 없음")
        self.check_place(entry)
        before, who = entry["이전"], entry["번호"]
        if self.game.players[who] == before:
            entry["상태"] = "이전 값으로 되돌림"
        elif self.matches(who, entry["필드"], entry["새 값"], before):
            entry["상태"] = "적용"
        return entry["상태"]


def refused(reason, action, *arguments, game=None):
    writes = game.writes if game else 0
    try:
        action(*arguments)
    except Refused as error:
        assert str(error) == reason, (str(error), reason)
        assert not game or game.writes == writes, "refused after writing"
        return
    raise AssertionError(f"not refused: {reason}")


def start():
    game = Game()
    return game, Editor(game)


def test_values():
    game, editor = start()
    for field, bad in (("스피드", (0, 251, -1, "9", 9.0, True, None)), ("성실성", (0, 201, 232))):
        for value in bad:
            refused("범위", editor.preview, 7, field, value, game=game)
    refused("같은 값", editor.preview, 7, "스피드", 120, game=game)

    # Speed: the valuation follows, comes back, and nothing else moves.
    original = copy.deepcopy(game.players)
    assert editor.apply(editor.preview(7, "스피드", 200)) == "적용"
    assert game.players[7]["평가"] == 640 and game.players[8] == original[8]
    assert editor.undo(editor.journal[0]) == "복구" and game.players == original
    refused("복구할 상태가 아님", editor.undo, editor.journal[0], game=game)

    # Work ethic: 232 is above what may be entered and still returns unchanged.
    assert editor.apply(editor.preview(7, "성실성", 200)) == "적용"
    assert game.players[7]["평가"] == original[7]["평가"]
    assert editor.undo(editor.journal[1]) == "복구" and game.players[7]["성실성"] == 232


def test_refusals():
    changes = {
        "빌드": lambda game: setattr(game, "build", "27.6.91"),
        "세이브": lambda game: setattr(game, "save", "다른 세이브"),
        "진행 중이거나 알 수 없음": lambda game: setattr(game, "still", False),
        "선수": lambda game: game.players[7].update(이름="다"),
        "세이브 사본 없음": lambda game: setattr(game, "backup", False),
    }
    for reason, change in changes.items():
        game, editor = start()
        plan = editor.preview(7, "스피드", 200)
        change(game)
        refused(reason, editor.apply, plan, game=game)
        assert editor.journal == []
    for change in (lambda game: game.players[7].update(스피드=121),
                   lambda game: game.players[7].update(성적=41),
                   lambda game: setattr(game, "day", 2)):
        game, editor = start()
        plan = editor.preview(7, "스피드", 200)
        change(game)
        refused("미리보기 뒤에 바뀜", editor.apply, plan, game=game)
    game, editor = start()
    editor.journal_works = False
    refused("복구 기록 실패", editor.apply, editor.preview(7, "스피드", 200), game=game)


def test_failures():
    for trouble in ("ignored", "neighbour", "no recalculation", "stuck"):
        game, editor = start()
        before = copy.deepcopy(game.players)
        plan = editor.preview(7, "스피드", 200)
        game.trouble = trouble
        result = editor.apply(plan)
        if trouble in ("neighbour", "stuck"):
            # The value could not be put back, or something else moved: stop all writing.
            assert result == "확인 필요" and game.players != before
            assert editor.look_again(editor.journal[0]) == "확인 필요"
            refused("끝나지 않은 작업", editor.apply, editor.preview(8, "성실성", 100), game=game)
        else:
            assert result == "이전 값으로 되돌림" and game.players == before, trouble

    for trouble, found in (("lost before", "이전 값으로 되돌림"), ("lost after", "확인 필요")):
        game, editor = start()
        plan = editor.preview(7, "스피드", 200)
        game.trouble = trouble
        assert editor.apply(plan) == "확인 필요"
        refused("끝나지 않은 작업", editor.apply, plan, game=game)
        writes = game.writes
        assert editor.look_again(editor.journal[0]) == found and game.writes == writes
    # Speed arrived but its valuation did not, so it is not called applied. Work ethic has none.
    game, editor = start()
    plan = editor.preview(7, "성실성", 100)
    game.trouble = "lost after"
    assert editor.apply(plan) == "확인 필요" and editor.look_again(editor.journal[0]) == "적용"
    assert editor.undo(editor.journal[0]) == "복구" and game.players[7]["성실성"] == 232

    # A failed recovery leaves the applied value, not something in between.
    game, editor = start()
    editor.apply(editor.preview(7, "스피드", 200))
    game.trouble = "ignored"
    assert editor.undo(editor.journal[0]) == "적용" and game.players[7]["스피드"] == 200


def test_later():
    # Saved, restarted and advanced: the game itself may have changed the value since.
    game, editor = start()
    editor.apply(editor.preview(7, "성실성", 100))
    again = Editor(copy.deepcopy(game))
    again.journal = copy.deepcopy(editor.journal)
    again.game.day = 30
    again.game.players[7]["성적"] = 90
    refused("날짜가 지남", again.undo, again.journal[0], game=again.game)
    assert again.undo(again.journal[0], True) == "복구" and again.game.players[7]["성실성"] == 232
    assert again.game.players[7]["성적"] == 90

    game.players[7]["성실성"] = 101
    refused("다른 변경이 있음", editor.undo, editor.journal[0], True, game=game)
    # An older copy of the save was opened: nothing to undo and nothing is written.
    game.players[7]["성실성"], writes = 232, game.writes
    assert editor.undo(editor.journal[0]) == "이미 원래 값" and game.writes == writes


for test in (test_values, test_refusals, test_failures, test_later):
    test()
print("editor change design (model only): ok")
