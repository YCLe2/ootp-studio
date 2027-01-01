"""Mock test of the design in plan/02-pipeline/first-edits.txt for speed and work ethic.

Everything here is a model: a pretend game, a pretend journal and a pretend backup.
Nothing reads or writes the real game, and no product code exists yet. The test fixes
which cases the real implementation must refuse, undo or report. What makes a backup
usable is tested with real files in backup.py.
"""
import copy
import hashlib
import json

BUILD = "27.6.90"
# New values: the range of the game's own edit screen without 0, whose meaning is unknown.
# Recovery never uses it: an original value may be above it (work ethic 232 was seen).
FIELDS = {"스피드": (1, 250, True), "성실성": (1, 200, False)}
UNFINISHED = ("쓰는 중", "확인 필요")
PERSON = ("이름", "생년월일")
# What a job was when it was first applied. Attempts to undo it are kept beside this.
FIRST = ("작업", "빌드", "세이브", "번호", "선수", "필드", "원래 값", "적용 값", "적용 날짜")


class Refused(Exception):
    """Nothing was written."""


class Lost(Exception):
    """The connection ended; what the game did is unknown."""


class Crash(Exception):
    """Our program ended here; only the journal on disk is left."""


def frozen(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True)


def valuation(player):
    """Stands for recalculate_all_values: depends on speed, but also on other things."""
    return player["스피드"] * 3 + player["성적"]


class Game:
    def __init__(self):
        self.build, self.session, self.day, self.still, self.trouble = BUILD, 1, 1, True, None
        self.save = {"폴더": "새 게임.lg", "리그": 1, "구단": 10}
        self.players = {
            7: {"이름": "가", "생년월일": 19950102, "스피드": 120, "성실성": 232, "성적": 40, "연봉": 5},
            8: {"이름": "나", "생년월일": 19991231, "스피드": 60, "성실성": 90, "성적": 10, "연봉": 3}}
        for player in self.players.values():
            player["평가"] = valuation(player)
        self.writes = 0

    def write(self, who, field, value):
        self.writes += 1
        trouble, self.trouble = self.trouble, None
        if trouble in ("lost before", "crash before"):
            raise Lost if trouble == "lost before" else Crash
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
        if trouble == "crash after":
            raise Crash


class Journal:
    """Lines on disk, each with a checksum; the last line of a job counts.

    The first application of a job is written once: a later line must repeat it."""

    def __init__(self):
        self.lines, self.mode, self.on_write = [], None, lambda: None

    def put(self, job):
        text = frozen(job)
        if self.mode == "fails":
            raise Refused("복구 기록 실패")
        known = self.jobs().get(job["작업"])
        if known is not None and any(known[key] != job[key] for key in FIRST):
            raise Refused("최초 적용 기록은 바꿀 수 없음")
        if self.mode != "forgets":
            self.lines.append((text, hashlib.sha256(text.encode()).hexdigest()))
        self.on_write()
        if self.jobs().get(job["작업"]) != json.loads(text):
            raise Refused("복구 기록 실패")

    def jobs(self):
        found = {}
        for text, checksum in self.lines:
            if hashlib.sha256(text.encode()).hexdigest() != checksum:
                raise Refused("복구 기록 손상")
            job = json.loads(text)
            found[job["작업"]] = job
        return found


class Backup:
    def __init__(self, game):
        self.save, self.session, self.day, self.whole = dict(game.save), game.session, game.day, True

    def problem(self, game):
        if not self.whole:
            return "세이브 사본 손상"
        if self.save != game.save:
            return "다른 세이브의 사본"
        if (self.session, self.day) != (game.session, game.day):
            return "오래된 세이브 사본"
        return None


class Editor:
    def __init__(self, game, journal=None):
        self.game, self.journal = game, journal or Journal()
        self.backup, self.approved, self.count = Backup(game), {}, 0

    # What the user sees and agrees to. The editor keeps its own copy to compare with.

    def offer(self, request):
        self.count += 1
        request = {**request, "요청": self.count, "빌드": self.game.build, "세이브": self.game.save,
                   "세션": self.game.session, "날짜": self.game.day,
                   "직전": self.game.players[request["번호"]]}
        self.approved[self.count] = frozen(request)
        return json.loads(frozen(request))

    def preview(self, who, field, value):
        self.check_range(field, value)
        player = self.game.players[who]
        if player[field] == value:
            raise Refused("같은 값")
        return self.offer({"종류": "적용", "번호": who, "필드": field, "쓸 값": value,
                           "선수": {key: player[key] for key in PERSON}})

    def preview_undo(self, number):
        job = self.job(number, "적용")
        if job["번호"] not in self.game.players:
            raise Refused("선수")
        tried = job["시도"]
        return self.offer({"종류": "복구", "작업": number, "번호": job["번호"], "필드": job["필드"],
                           "쓸 값": job["원래 값"], "선수": job["선수"],
                           "적용 날짜": job["적용 날짜"], "지난 날": self.game.day - job["적용 날짜"],
                           "실패한 복구": tried["횟수"] if tried["종류"] == "복구" else 0})

    def accept(self, shown, kind):
        """The request as it was approved, once; anything else needs a new preview."""
        kept = self.approved.pop(shown.get("요청"), None)
        if kept is None:
            raise Refused("승인한 요청이 아님")
        if frozen(shown) != kept or shown["종류"] != kind:
            raise Refused("승인한 요청과 다름")
        return json.loads(kept)

    # Checks. Applying and undoing pass the same ones.

    @staticmethod
    def check_range(field, value):
        low, high, _ = FIELDS[field]
        if type(value) is not int or not low <= value <= high:
            raise Refused("범위")

    def check_place(self, wanted, save):
        game = self.game
        if game.build != BUILD or wanted["빌드"] != BUILD:
            raise Refused("빌드")
        if game.save != save:
            raise Refused("세이브")
        if not game.still:
            raise Refused("진행 중이거나 알 수 없음")
        player = game.players.get(wanted["번호"])
        if player is None or {key: player[key] for key in PERSON} != wanted["선수"]:
            raise Refused("선수")
        return player

    def check_moment(self, request):
        """The save, the player and the values are still the ones of the preview."""
        player = self.check_place(request, request["세이브"])
        if self.game.session != request["세션"]:
            raise Refused("세이브를 다시 불러옴")
        if self.game.day != request["날짜"] or player != request["직전"]:
            raise Refused("미리보기 뒤에 바뀜")

    def check_before_write(self, request, own=None):
        """Before the journal is written, and with our own job in it just before the game is."""
        self.check_moment(request)
        jobs = self.journal.jobs()
        if own is not None and jobs.pop(own["작업"], None) != own:
            raise Refused("복구 기록 실패")
        if any(job["상태"] in UNFINISHED for job in jobs.values()):
            raise Refused("끝나지 않은 작업")
        problem = "세이브 사본 없음" if self.backup is None else self.backup.problem(self.game)
        if problem:
            raise Refused(problem)

    def job(self, number, state):
        job = self.journal.jobs().get(number)
        if job is None or job["상태"] != state:
            raise Refused("작업의 상태")
        return job

    def check_order(self, job, now):
        """Edits of one value are undone from the last one back.

        A later edit whose result is not in the game was not saved; it does not count."""
        jobs = self.journal.jobs()
        for number in sorted(jobs, reverse=True):
            later = jobs[number]
            if number > job["작업"] and later["상태"] == "적용" and now == later["적용 값"] and \
                    all(later[key] == job[key] for key in ("세이브", "번호", "선수", "필드")):
                raise Refused("나중 편집을 먼저 복구")

    # Writing.

    def apply(self, shown):
        request = self.accept(shown, "적용")
        self.check_before_write(request)
        self.check_range(request["필드"], request["쓸 값"])
        job = {**{key: request[key] for key in ("빌드", "세이브", "번호", "선수", "필드")},
               "작업": max(self.journal.jobs(), default=0) + 1,
               "원래 값": request["직전"][request["필드"]], "적용 값": request["쓸 값"],
               "적용 날짜": request["날짜"]}
        return self.put(job, request, 1, "적용", "되돌림")

    def undo(self, shown):
        request = self.accept(shown, "복구")
        job = self.job(request["작업"], "적용")
        self.check_place(request, job["세이브"])
        self.check_moment(request)
        now = request["직전"][job["필드"]]
        self.check_order(job, now)
        if now == job["원래 값"]:
            # Nothing to write, so neither a backup nor the journal is needed. The job
            # stays as it is: a newer copy of the save may still hold the applied value.
            return "이미 원래 값"
        if now != job["적용 값"]:
            raise Refused("다른 변경이 있음")
        self.check_before_write(request)
        # No range check: the original goes back exactly as it was recorded.
        if request["쓸 값"] != job["원래 값"]:
            raise Refused("승인한 요청과 다름")
        return self.put(job, request, request["실패한 복구"] + 1, "복구", "적용")

    def put(self, job, request, count, done, undone):
        """Record, check everything once more, write one value, look at the whole record."""
        tried = {**{key: request[key] for key in ("종류", "세션", "날짜", "직전", "쓸 값")},
                 "횟수": count, "성공": done, "실패": undone}
        job = {**job, "상태": "쓰는 중", "시도": tried}
        self.journal.put(job)
        try:
            self.check_before_write({**job, **tried}, own=job)
        except Refused:
            self.finish(job, undone)  # Nothing was written in the game.
            raise
        who, field, before = job["번호"], job["필드"], tried["직전"]
        try:
            self.game.write(who, field, tried["쓸 값"])
            if self.matches(job):
                return self.finish(job, done)
            self.game.write(who, field, before[field])
        except Lost:
            return self.finish(job, "확인 필요")
        return self.finish(job, undone if self.game.players[who] == before else "확인 필요")

    def finish(self, job, state):
        try:
            self.journal.put({**job, "상태": state})
            return state
        except Refused:
            return "확인 필요"  # The disk still says 쓰는 중, which blocks all writing.

    def matches(self, job):
        tried = job["시도"]
        expected = {**tried["직전"], job["필드"]: tried["쓸 값"]}
        if FIELDS[job["필드"]][2]:
            expected["평가"] = valuation(expected)
        return self.game.players[job["번호"]] == expected

    def look_again(self, number):
        """After a lost connection or a crash: read only, and settle only what is certain."""
        job = self.journal.jobs().get(number)
        if job is None or job["상태"] not in UNFINISHED:
            raise Refused("작업의 상태")
        player = self.check_place(job, job["세이브"])
        tried = job["시도"]
        if self.game.day != tried["날짜"]:
            return self.finish(job, "확인 필요")
        if player == tried["직전"]:
            return self.finish(job, tried["실패"])
        return self.finish(job, tried["성공"] if self.matches(job) else "확인 필요")


def refused(reason, action, *arguments, game):
    writes, players = game.writes, copy.deepcopy(game.players)
    try:
        action(*arguments)
    except Refused as error:
        assert str(error) == reason, (str(error), reason)
        assert game.writes == writes and game.players == players, "refused after writing"
        return
    raise AssertionError(f"not refused: {reason}")


def start(applied=None):
    """A new game and editor; with applied, one job (player 7, field, value) is done."""
    game = Game()
    editor = Editor(game)
    if applied:
        assert editor.apply(editor.preview(7, *applied)) == "적용"
    return game, editor


def state(editor, number=1):
    return editor.journal.jobs()[number]["상태"]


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
    assert editor.undo(editor.preview_undo(1)) == "복구" and game.players == original
    refused("작업의 상태", editor.preview_undo, 1, game=game)

    # Work ethic: 232 is above what may be entered and still returns unchanged.
    assert editor.apply(editor.preview(7, "성실성", 100)) == "적용"
    assert game.players[7]["평가"] == original[7]["평가"]
    assert editor.undo(editor.preview_undo(2)) == "복구" and game.players == original


def test_reported_faults():
    """The four cases the team lead reproduced in the first version (instruction 009)."""
    # A. The backup is gone before the undo.
    game, editor = start(("성실성", 100))
    shown, editor.backup = editor.preview_undo(1), None
    refused("세이브 사본 없음", editor.undo, shown, game=game)
    # B. The journal cannot be written, or says it was and was not.
    for mode in ("fails", "forgets"):
        game, editor = start(("성실성", 100))
        shown, editor.journal.mode = editor.preview_undo(1), mode
        refused("복구 기록 실패", editor.undo, shown, game=game)
        assert state(editor) == "적용"
    # C. Another job is not settled.
    game, editor = start(("성실성", 100))
    shown, other = editor.preview_undo(1), editor.preview(8, "성실성", 100)
    game.trouble = "lost before"
    assert editor.apply(other) == "확인 필요"
    refused("끝나지 않은 작업", editor.undo, shown, game=game)
    # D. The value is changed after the preview, in the shown copy or in the editor's too.
    game, editor = start()
    shown = editor.preview(7, "성실성", 100)
    shown["쓸 값"] = 255
    refused("승인한 요청과 다름", editor.apply, shown, game=game)
    shown = editor.preview(7, "성실성", 100)
    shown["쓸 값"] = 255
    editor.approved[shown["요청"]] = frozen(shown)
    refused("범위", editor.apply, shown, game=game)


def once(action):
    """Something that happens during the next write of the journal only."""
    def run(editor):
        editor.journal.on_write = lambda: None
        action(editor)
    return lambda editor: setattr(editor.journal, "on_write", lambda: run(editor))


def another_job(editor):
    """Another program leaves a job for player 8 that is not settled."""
    other = {"작업": 99, "빌드": BUILD, "세이브": editor.game.save, "번호": 8, "선수": {},
             "필드": "성실성", "원래 값": 90, "적용 값": 91, "적용 날짜": 1, "상태": "쓰는 중"}
    editor.journal.put(other)


def crash(editor):
    raise Crash


def test_after_recording():
    """Instruction 010 A: the last check before the write covers everything again."""
    for reason, event in (
            ("세이브 사본 없음", lambda editor: setattr(editor, "backup", None)),
            ("세이브 사본 손상", lambda editor: setattr(editor.backup, "whole", False)),
            ("오래된 세이브 사본", lambda editor: setattr(editor.backup, "day", 0)),
            ("끝나지 않은 작업", another_job),
            ("세이브를 다시 불러옴", lambda editor: setattr(editor.game, "session", 2)),
            ("진행 중이거나 알 수 없음", lambda editor: setattr(editor.game, "still", False))):
        for undoing in (False, True):
            game, editor = start(("성실성", 100) if undoing else None)
            shown = editor.preview_undo(1) if undoing else editor.preview(7, "성실성", 100)
            once(event)(editor)
            refused(reason, editor.undo if undoing else editor.apply, shown, game=game)
            # Our own record does not stay open: nothing was written.
            assert state(editor) == ("적용" if undoing else "되돌림")

    # The journal breaks right after our line: it stays 쓰는 중 and blocks all writing, until
    # the disk works again and the game is looked at.
    for undoing in (False, True):
        game, editor = start(("성실성", 100) if undoing else None)
        shown = editor.preview_undo(1) if undoing else editor.preview(7, "성실성", 100)
        once(lambda editor: (setattr(editor, "backup", None),
                             setattr(editor.journal, "mode", "fails")))(editor)
        refused("세이브 사본 없음", editor.undo if undoing else editor.apply, shown, game=game)
        assert state(editor) == "쓰는 중"
        again = Editor(game, editor.journal)
        refused("끝나지 않은 작업", again.apply, again.preview(8, "성실성", 100), game=game)
        editor.journal.mode = None
        assert again.look_again(1) == ("적용" if undoing else "되돌림")

    # Our line is lost, or somebody else settles our job, after it was read back.
    def settle(editor):
        editor.journal.put({**editor.journal.jobs()[1], "상태": "되돌림"})

    def after_reading(action):
        def event(editor):
            read = editor.journal.jobs

            def jobs():
                editor.journal.jobs, found = read, read()
                action(editor)
                return found
            editor.journal.jobs = jobs
        return event
    for action in (lambda editor: editor.journal.lines.pop(), settle):
        game, editor = start()
        shown = editor.preview(7, "성실성", 100)
        once(after_reading(action))(editor)
        refused("복구 기록 실패", editor.apply, shown, game=game)


def test_first_application():
    """Instruction 010 B: failed recoveries do not touch the record of the first change."""
    game, editor = start(("성실성", 100))
    first = {key: editor.journal.jobs()[1][key] for key in FIRST}
    assert first["적용 날짜"] == 1
    for count, (day, trouble) in enumerate(((30, "ignored"), (30, "ignored"), (31, "ignored"),
                                            (45, "lost before"), (45, "crash before"))):
        game.day, editor.backup = day, None
        editor.backup = Backup(game)
        shown = editor.preview_undo(1)
        assert (shown["적용 날짜"], shown["지난 날"], shown["실패한 복구"]) == (1, day - 1, count)
        game.trouble = trouble
        try:
            result = editor.undo(shown)
            assert result == ("적용" if trouble == "ignored" else "확인 필요")
        except Crash:
            assert state(editor) == "쓰는 중"
        if trouble != "ignored":
            editor = Editor(game, editor.journal)  # Started again.
            refused("작업의 상태", editor.preview_undo, 1, game=game)
            assert editor.look_again(1) == "적용"
        job = editor.journal.jobs()[1]
        assert {key: job[key] for key in FIRST} == first and job["시도"]["날짜"] == day
    assert editor.undo(editor.preview_undo(1)) == "복구" and game.players[7]["성실성"] == 232
    assert editor.journal.jobs()[1]["적용 날짜"] == 1

    game.day = 50
    editor.backup = Backup(game)
    assert editor.apply(editor.preview(7, "성실성", 100)) == "적용"
    assert editor.preview_undo(2)["적용 날짜"] == 50

    # The journal itself refuses to replace the first application.
    job = editor.journal.jobs()[1]
    refused("최초 적용 기록은 바꿀 수 없음", editor.journal.put, {**job, "적용 날짜": 30}, game=game)


def test_interrupted_undo():
    for trouble, field, day, found in (
            ("before", "성실성", 30, "적용"), ("crash before", "성실성", 30, "적용"),
            ("crash after", "성실성", 30, "복구"), ("lost after", "성실성", 30, "복구"),
            ("lost after", "스피드", 30, "확인 필요"),  # The valuation is not back.
            ("crash after", "성실성", 31, "확인 필요")):  # A day passed before the look.
        game, editor = start((field, 99))
        game.day = 30
        editor.backup = Backup(game)
        shown = editor.preview_undo(1)
        if trouble == "before":  # Between the journal and the game.
            once(crash)(editor)
        else:
            game.trouble = trouble
        try:
            assert editor.undo(shown) == "확인 필요"
        except Crash:
            assert state(editor) == "쓰는 중"
        game.day, writes = day, game.writes
        again = Editor(game, editor.journal)
        for action in (lambda: again.apply(again.preview(8, "성실성", 100)),
                       lambda: again.undo(again.preview_undo(1))):
            try:
                action()
                raise AssertionError("written with an unfinished job")
            except Refused:
                pass
        assert again.look_again(1) == found and game.writes == writes, (trouble, found)
        assert again.journal.jobs()[1]["적용 날짜"] == 1
        if found == "확인 필요":
            refused("작업의 상태", again.preview_undo, 1, game=game)


def test_order():
    def edit(editor, *values, field="성실성"):
        for value in values:
            assert editor.apply(editor.preview(7, field, value)) == "적용"

    def undo(editor, number):
        return editor.undo(editor.preview_undo(number))

    # The value is back at what job 1 wrote, but job 3 wrote it: job 1 must wait.
    game, editor = start()
    edit(editor, 100, 50, 100)
    refused("나중 편집을 먼저 복구", undo, editor, 1, game=game)
    refused("나중 편집을 먼저 복구", undo, editor, 2, game=game)
    assert [undo(editor, number) for number in (3, 2, 1)] == ["복구"] * 3
    assert game.players[7]["성실성"] == 232

    # The last edit returned to the first original: that is an edit too.
    game, editor = start(("성실성", 100))
    game.players[7]["성실성"] = 150
    edit(editor, 100)
    refused("나중 편집을 먼저 복구", undo, editor, 1, game=game)

    # Another field or player does not matter.
    game, editor = start()
    edit(editor, 100)
    edit(editor, 100, field="스피드")  # Even with the same number.
    assert editor.apply(editor.preview(8, "성실성", 100)) == "적용"
    assert undo(editor, 1) == "복구" and game.players[7]["스피드"] == 100

    # Job 2 was never saved and an older save is open: it does not block job 1.
    game, editor = start()
    edit(editor, 100, 150)
    game.players[7]["성실성"], game.session = 100, 2
    editor.backup = Backup(game)
    assert undo(editor, 2) == "이미 원래 값" and undo(editor, 1) == "복구"
    assert game.players[7]["성실성"] == 232

    # A failed undo of the last one leaves the order as it was.
    game, editor = start()
    edit(editor, 100, 50, 100)
    shown, game.trouble = editor.preview_undo(3), "ignored"
    assert editor.undo(shown) == "적용"
    refused("나중 편집을 먼저 복구", undo, editor, 1, game=game)


def test_approval():
    for change in ({"쓸 값": 101}, {"번호": 8}, {"필드": "스피드"}, {"종류": "복구"}, {"추가": 1}):
        game, editor = start()
        shown = editor.preview(7, "성실성", 100)
        refused("승인한 요청과 다름", editor.apply, {**shown, **change}, game=game)
        refused("승인한 요청이 아님", editor.apply, shown, game=game)  # Needs a new preview.
    game, editor = start()
    shown = editor.preview(7, "성실성", 100)
    refused("승인한 요청이 아님", Editor(game).apply, shown, game=game)
    assert editor.apply(shown) == "적용"
    refused("승인한 요청이 아님", editor.apply, shown, game=game)
    shown = editor.preview_undo(1)
    refused("승인한 요청과 다름", editor.undo, {**shown, "쓸 값": 231}, game=game)
    refused("승인한 요청과 다름", editor.apply, editor.preview_undo(1), game=game)


def test_refusals():
    """Applying and undoing refuse the same things."""
    def set_(**values):
        return lambda game, editor: [setattr(game, key, value) for key, value in values.items()]

    def player(**values):
        return lambda game, editor: game.players[7].update(values)

    def backup(**values):
        return lambda game, editor: [setattr(editor.backup, k, v) for k, v in values.items()]

    def spoil(game, editor):
        editor.journal.lines.append(("{}", "0"))

    cases = (
        ("빌드", set_(build="27.6.91")), ("진행 중이거나 알 수 없음", set_(still=False)),
        ("세이브", set_(save={"폴더": "다른.lg", "리그": 1, "구단": 10})),
        # The same folder name with another club in it.
        ("세이브", set_(save={"폴더": "새 게임.lg", "리그": 1, "구단": 11})),
        ("세이브를 다시 불러옴", set_(session=2)), ("미리보기 뒤에 바뀜", set_(day=2)),
        ("선수", player(이름="다")), ("선수", player(생년월일=19950103)),
        ("선수", lambda game, editor: game.players.pop(7)),
        ("미리보기 뒤에 바뀜", player(성적=41)), ("미리보기 뒤에 바뀜", player(성실성=99)),
        ("세이브 사본 없음", lambda game, editor: setattr(editor, "backup", None)),
        ("세이브 사본 손상", backup(whole=False)), ("오래된 세이브 사본", backup(session=0)),
        ("오래된 세이브 사본", backup(day=0)), ("다른 세이브의 사본", backup(save={})),
        ("복구 기록 실패", lambda game, editor: setattr(editor.journal, "mode", "fails")),
        ("복구 기록 손상", spoil))
    for reason, change in cases:
        for undoing in (False, True):
            game, editor = start(("성실성", 100) if undoing else None)
            shown = editor.preview_undo(1) if undoing else editor.preview(7, "성실성", 100)
            change(game, editor)
            refused(reason, editor.undo if undoing else editor.apply, shown, game=game)

    # Something moves while the journal is being written: the last look finds it.
    for undoing in (False, True):
        game, editor = start(("성실성", 100) if undoing else None)
        shown = editor.preview_undo(1) if undoing else editor.preview(7, "성실성", 100)
        editor.journal.on_write = lambda: setattr(game, "still", False)
        refused("진행 중이거나 알 수 없음", editor.undo if undoing else editor.apply, shown, game=game)
        assert state(editor) == ("적용" if undoing else "되돌림")


def test_failures():
    for trouble in ("ignored", "neighbour", "no recalculation", "stuck"):
        game, editor = start()
        before = copy.deepcopy(game.players)
        shown = editor.preview(7, "스피드", 200)
        game.trouble = trouble
        result = editor.apply(shown)
        if trouble in ("neighbour", "stuck"):
            # The value could not be put back, or something else moved: stop all writing.
            assert result == "확인 필요" and game.players != before
            assert editor.look_again(1) == "확인 필요"
            refused("끝나지 않은 작업", editor.apply, editor.preview(8, "성실성", 100), game=game)
        else:
            assert result == "되돌림" and game.players == before, trouble

    # The connection or our program ends around the write. A new editor knows only the journal.
    for trouble, field, found in (
            ("lost before", "성실성", "되돌림"), ("lost after", "성실성", "적용"),
            ("crash before", "성실성", "되돌림"), ("crash after", "성실성", "적용"),
            ("crash after", "스피드", "적용"),
            # Speed arrived but its valuation did not: that is not called applied.
            ("lost after", "스피드", "확인 필요")):
        game, editor = start()
        original, shown = game.players[7][field], editor.preview(7, field, 99)
        game.trouble = trouble
        try:
            assert editor.apply(shown) == "확인 필요" and trouble.startswith("lost")
        except Crash:
            assert trouble.startswith("crash")
        again = Editor(game, editor.journal)
        refused("끝나지 않은 작업", again.apply, again.preview(8, "성실성", 100), game=game)
        writes = game.writes
        assert again.look_again(1) == found and game.writes == writes, trouble
        if found == "적용":
            assert again.undo(again.preview_undo(1)) == "복구"
            assert game.players[7][field] == original

    # Undoing can fail in the same ways and never ends in between.
    for trouble, result, found in (("ignored", "적용", None), ("lost before", "확인 필요", "적용"),
                                   ("lost after", "확인 필요", "복구")):
        game, editor = start(("성실성", 100))
        shown = editor.preview_undo(1)
        game.trouble = trouble
        assert editor.undo(shown) == result
        assert found is None or editor.look_again(1) == found
        assert game.players[7]["성실성"] == (232 if found == "복구" else 100)

    # The value was written but the journal could not say so: treated as not settled.
    game, editor = start()
    shown = editor.preview(7, "성실성", 100)
    editor.journal.on_write = lambda: setattr(editor.journal, "mode", "fails")
    assert editor.apply(shown) == "확인 필요" and state(editor) == "쓰는 중"


def test_later():
    # Saved, restarted and advanced: another session needs another backup.
    game, editor = start(("성실성", 100))
    game.session, game.day = 2, 30
    game.players[7]["성적"] = 90
    again = Editor(game, editor.journal)
    again.backup = editor.backup
    refused("오래된 세이브 사본", again.undo, again.preview_undo(1), game=game)
    again.backup = Backup(game)
    shown = again.preview_undo(1)
    assert shown["지난 날"] == 29  # The user is told that the days in between stay as they are.
    assert again.undo(shown) == "복구" and game.players[7]["성실성"] == 232
    assert game.players[7]["성적"] == 90

    # The game changed the value itself: its change is not overwritten.
    game, editor = start(("성실성", 100))
    game.players[7]["성실성"] = 101
    refused("다른 변경이 있음", editor.undo, editor.preview_undo(1), game=game)

    # Already the original value (an older copy was opened): nothing is written, so this
    # works without a backup and a journal. It is no success of a recovery.
    game.players[7]["성실성"], writes = 232, game.writes
    editor.backup, editor.journal.mode = None, "fails"
    assert editor.undo(editor.preview_undo(1)) == "이미 원래 값" and game.writes == writes
    assert state(editor) == "적용"


for test in (test_values, test_reported_faults, test_after_recording, test_first_application,
             test_interrupted_undo, test_order, test_approval, test_refusals, test_failures,
             test_later):
    test()
print("editor change design (model only): ok")
