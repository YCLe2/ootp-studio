// The app's state and views against a pretend game (game.c). No real game, save or
// socket. With a folder as the argument it also writes a picture of each window tested.
import AppKit
import Combine
import SwiftUI

func check(_ condition: @autoclosure () -> Bool, _ what: String = "", line: Int = #line) {
    if !condition() {
        print("tests/studio/ui/main.swift:\(line): \(what)")
        exit(1)
    }
}

@MainActor func spin(_ seconds: TimeInterval = 0.02) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor func wait(line: Int = #line, until done: () -> Bool) {
    let end = Date().addingTimeInterval(10)
    while !done() {
        check(Date() < end, "timed out", line: line)
        spin(0.005)
    }
}

@MainActor func settle(_ model: GameModel, line: Int = #line) {
    wait(line: line) { !model.isReading }
}

@MainActor func open() -> CompareModel {
    game_reset()
    let model = CompareModel(reader: GameReader(ask: game_ask, user: nil))
    check(model.link == .connecting)
    model.refresh()
    settle(model)
    check(model.link == .connected && model.roster != nil)
    return model
}

@MainActor func player(_ model: CompareModel, _ id: Int) -> Player {
    model.roster!.players.first { $0.id == Int32(id) }!
}

@MainActor func open(_ a: Int, _ b: Int) -> CompareModel {
    let model = open()
    model.choose(player(model, a))
    model.choose(player(model, b))
    settle(model)
    check(model.comparison != nil)
    return model
}

func row(_ rows: [CompareTable.Row], _ label: String, line: Int = #line) -> CompareTable.Row {
    let found = rows.first { $0.label == label }
    check(found != nil, label, line: line)
    return found!
}

func states(_ comparison: Comparison?) -> [StudioRecordState] {
    comparison?.sides.map(\.state) ?? []
}

@MainActor func testConnection() {
    let model = open()
    check(model.save?.teamName == "한빛 Harbor Lights" && model.save?.leagueName == "대륙 리그")
    check(Messages.date(model.save!.identity.date) == "2031년 7월 14일")
    check(model.found.count == 21)
    for (text, id) in [("김도윤", REGULAR), ("dufresne", UNUSED), ("오카다", RELIEVER),
                       ("okada", RELIEVER), ("103", LONG_NAME)] {
        model.search = text
        check(model.found.map(\.id) == [Int32(id)], text)
    }
    model.search = "없는 선수"
    check(model.found.isEmpty)
    check(!game_was_asked_on_main_thread())
    for limit in ["예측이 아닙니다", "진행 중", "되돌아온 값", "다시 불러온"] {
        check(Messages.limits.contains { $0.contains(limit) }, limit)
    }
}

@MainActor func testNumbers() {
    let model = open(REGULAR, BENCH)
    var table = CompareTable(model.comparison!)
    check(model.comparison!.season == 2031 && model.comparison!.leagueName == "대륙 리그")
    let expected: [(String, String, String, String, CompareTable.Better)] = [
        ("타율", ".300", ".250", "+.050", .first), ("출루율", ".376", ".317", "+.059", .first),
        ("장타율", ".509", ".444", "+.065", .first), ("OPS", ".885", ".761", "+.124", .first),
        ("BABIP", ".346", ".297", "+.049", .unjudged), ("볼넷%", "10.0%", "8.3%", "+1.7%p", .first),
        ("삼진%", "20.0%", "25.0%", "−5.0%p", .first)]
    for (label, a, b, difference, better) in expected {
        let found = row(table.rates, label)
        check(found.values == [a, b] && found.difference == difference && found.better == better,
              "\(found)")
    }
    // 120 plate appearances: 132 * 0.24 = 31.68 and so on.
    var hits = row(table.counts, "안타")
    check(hits.values == ["132", "27"] && hits.scaled == ["31.7", "27.0"] &&
          hits.difference == "+4.7" && hits.better == .first, "\(hits)")
    check(row(table.counts, "홈런").better == .second)
    check(row(table.counts, "경기").scaled == [nil, nil])
    check(row(table.counts, "타석").scaled == ["120", "120"])
    check(model.comparison!.sides.allSatisfy { !$0.enlarged && !$0.small_sample })
    check(!table.isSmallSample)

    model.setTarget(600, .batting)
    check(model.comparison == nil) // nothing old while the new one is on its way
    settle(model)
    table = CompareTable(model.comparison!)
    hits = row(table.counts, "안타")
    check(hits.scaled == ["158.4", "135.0"], "\(hits)")
    // Enlarged, but not a small sample: still judged.
    check(model.comparison!.sides[1].enlarged && !model.comparison!.sides[1].small_sample)
    check(hits.better == .first)

    model.targetText = " 450 "
    model.applyTargetText()
    settle(model)
    check(model.comparison!.result.target == 450 && !model.isTargetWrong)
    for text in ["", "0", "-5", "2001", "12a", "４５０", "33.1"] {
        model.targetText = text
        model.applyTargetText()
        check(model.isTargetWrong && model.target(.batting) == 450, text)
    }
    model.targetText = "1"
    check(!model.isTargetWrong)

    model.swapPlayers()
    settle(model)
    check(model.comparison!.players.map(\.id) == [Int32(BENCH), Int32(REGULAR)])
    check(row(CompareTable(model.comparison!).rates, "타율").difference == "−.050")
    check(row(CompareTable(model.comparison!).rates, "타율").better == .second)
    model.setSeasonsBack(1)
    settle(model)
    check(model.comparison!.season == 2030)
    check(states(model.comparison) == [STUDIO_RECORD_NONE, STUDIO_RECORD_OK])
}

@MainActor func testPitching() {
    let model = open(STARTER, RELIEVER)
    check(model.kind == .pitching) // two pitchers
    var table = CompareTable(model.comparison!)
    let era = row(table.rates, "평균자책점") // 45 * 27 / 362, 16 * 27 / 136
    check(era.values == ["3.36", "3.18"] && era.difference == "+0.18" && era.better == .second, "\(era)")
    check(row(table.rates, "K/9").better == .second)
    var innings = row(table.counts, "이닝")
    check(innings.values == ["120.2", "45.1"] && innings.scaled == ["45.1", "45.1"], "\(innings)")
    model.targetText = "33.1"
    model.applyTargetText()
    settle(model)
    check(model.comparison!.result.target == 100)
    table = CompareTable(model.comparison!)
    innings = row(table.counts, "이닝")
    check(innings.scaled == ["33.1", "33.1"])
    for text in ["33.3", "33.", "0", "2001", "abc"] {
        model.targetText = text
        model.applyTargetText()
        check(model.isTargetWrong, text)
    }
    model.setKind(.batting)
    check(model.targetText.isEmpty && model.kind == .batting)
    settle(model)
    check(states(model.comparison) == [STUDIO_RECORD_NONE, STUDIO_RECORD_NONE])
    check(row(CompareTable(model.comparison!).counts, "안타").values == [nil, nil])
    check(model.target(.batting) == 0) // each has its own

    // The unit goes with the kind when it changes by itself too.
    let mixed = open(STARTER, RELIEVER)
    mixed.targetText = "33.1"
    mixed.choose(player(mixed, REGULAR))
    settle(mixed)
    check(mixed.kind == .batting && mixed.targetText.isEmpty)

    // One who does both has both comparisons.
    let both = open(TWO_WAY, STARTER)
    check(both.kind == .pitching)
    both.setKind(.batting)
    settle(both)
    check(states(both.comparison) == [STUDIO_RECORD_OK, STUDIO_RECORD_NONE])
}

/// Too little played: the numbers stay, but nobody is called better.
@MainActor func testSmallSamples() {
    let model = open(REGULAR, TRAVELLER)
    model.setLeague(Int32(FARM_LEAGUE)) // 20 plate appearances against 250
    settle(model)
    let comparison = model.comparison!
    check(comparison.sides.map(\.small_sample) == [true, false])
    check(comparison.sides.allSatisfy { !$0.enlarged })
    let table = CompareTable(comparison)
    let average = row(table.rates, "타율"), hits = row(table.counts, "안타")
    check(table.isSmallSample && average.values == [".500", ".318"] && average.difference == "+.182")
    check(hits.values == ["9", "70"] && hits.scaled == ["9.0", "5.6"] && hits.difference == "+3.4")
    check((table.rates + table.counts).allSatisfy { $0.better == .unjudged })
    check(Messages.smallSample(20, .batting).contains("20타석") &&
          Messages.smallSample(20, .batting).contains("100타석"))
    check(Messages.smallSample(89, .pitching).contains("29.2이닝") &&
          Messages.smallSample(89, .pitching).contains("30이닝"))
}

/// A league chosen for batting does not stay chosen where there is no pitching in it.
@MainActor func testLeagueOfKind() {
    let model = open(TRAVELLER, TWO_WAY)
    model.setLeague(Int32(FARM_LEAGUE))
    settle(model)
    check(model.comparison!.leagueID == Int32(FARM_LEAGUE) && model.notice == nil)
    model.setKind(.pitching)
    settle(model)
    check(model.query.leagueID == 0 && model.comparison!.leagueID == Int32(CLUB_LEAGUE))
    check(states(model.comparison) == [STUDIO_RECORD_NONE, STUDIO_RECORD_OK])
    check(model.notice == Messages.leagueLost(.pitching))
    model.setKind(.batting)
    settle(model)
    check(model.query.leagueID == 0 && model.comparison!.leagueID == Int32(CLUB_LEAGUE))
    check(model.notice == nil)
}

/// An ID twice: neither is picked, nothing is compared, and nothing crashes.
@MainActor func testDuplicates() {
    for id in [REGULAR, LONG_NAME] { // one who is chosen, and one who is not
        let model = open(REGULAR, BENCH)
        game_duplicate(Int32(id), true)
        for _ in 0..<2 {
            model.refresh()
            settle(model)
            expectEmpty(model)
            check(model.link == .unreliable && model.roster == nil && model.save == nil)
        }
        game_duplicate(Int32(id), false)
        model.refresh()
        settle(model)
        check(model.link == .connected && model.found.count == 21)
        expectEmpty(model)
    }
    game_reset()
    game_duplicate(Int32(REGULAR), true) // from the start
    let model = CompareModel(reader: GameReader(ask: game_ask, user: nil))
    model.refresh()
    settle(model)
    check(model.link == .unreliable && model.found.isEmpty)
}

/// The answer to a request that took too long is not shown, whatever it says.
@MainActor func testTimeouts() {
    // Held at the last of the three requests, so that the late answer is a complete one;
    // and at the first, where the reader has to stop asking.
    for (atStats, noticed, late) in [(true, true, 3), (true, false, 3), (false, true, 1)] {
        let model = open(REGULAR, BENCH)
        model.patience = 0.5
        var shown = 0
        var links: [CompareModel.Link] = []
        let watch = [model.$comparison.dropFirst().sink { if $0 != nil { shown += 1 } },
                     model.$link.dropFirst().sink { links.append($0) }]
        let requests = game_requests()
        if atStats { game_hold_stats(true) } else { game_hold(true) }
        model.refresh()
        wait { game_requests() == requests + UInt32(late) }
        spin(0.6)
        if noticed {
            for _ in 0..<5 {
                let start = Date()
                model.tick()
                check(Date().timeIntervalSince(start) < 0.05)
            }
            spin(0.05)
            check(model.comparison == nil && model.link == .waiting && model.hasBoth)
            check(game_requests() == requests + UInt32(late)) // none piles up
            check(model.isReading)
        }
        game_hold(false)
        game_hold_stats(false)
        wait { shown > 0 }
        settle(model)
        spin(0.05)
        // The late one was thrown away, and one new reading took its place.
        check(shown == 1 && game_requests() == requests + UInt32(late) + 3,
              "\(shown) shown, \(game_requests() - requests) requests")
        check(links.first == .waiting && links.last == .connected && !links.contains(.disconnected),
              "\(links)")
        check(model.hasBoth && !game_was_asked_on_main_thread())
        watch.forEach { $0.cancel() }
    }

    // The save changed meanwhile: the choice is not carried over.
    let model = open(REGULAR, BENCH)
    model.patience = 0.5
    game_hold_stats(true)
    model.refresh()
    spin(0.6)
    model.tick()
    game_set_identity(8, 18, 20310714)
    game_hold_stats(false)
    wait { model.link == .connected }
    expectEmpty(model)
    check(model.notice == Messages.notice(.save))
}

@MainActor func testRecords() {
    for (id, state) in [(NEWCOMER, STUDIO_RECORD_NONE), (DAMAGED, STUDIO_RECORD_DAMAGED),
                        (NO_CLUB, STUDIO_RECORD_UNKNOWN_TEAM), (UNUSED, STUDIO_RECORD_UNUSED)] {
        let model = open(REGULAR, id)
        let comparison = model.comparison!
        check(states(comparison) == [STUDIO_RECORD_OK, state], "\(id)")
        check(comparison.result.outcome == STUDIO_COMPARE_UNSCALED)
        check(Messages.state(state, .batting) != nil)
        let hits = row(CompareTable(comparison).counts, "안타")
        check(hits.values == ["132", state == STUDIO_RECORD_UNUSED ? "0" : nil])
        check(hits.scaled == [nil, nil] && hits.difference == nil && hits.better == .unjudged)
        // The one with a good record can still be compared with others.
        model.remove(1)
        model.choose(player(model, BENCH))
        settle(model)
        check(model.comparison!.result.outcome == STUDIO_COMPARE_SCALED)
    }

    let model = open(TRAVELLER, REGULAR)
    check(states(model.comparison) == [STUDIO_RECORD_NONE, STUDIO_RECORD_OK])
    check(model.comparison!.hasExcluded)
    check(Set(model.comparison!.leagues.map(\.id)) == [Int32(CLUB_LEAGUE), Int32(FARM_LEAGUE)])
    model.setLeague(Int32(FARM_LEAGUE))
    settle(model)
    check(model.comparison!.leagueName == "International Farm League")
    check(states(model.comparison) == [STUDIO_RECORD_OK, STUDIO_RECORD_OK])
    // Back to the club's league once neither has played in the other.
    model.remove(0)
    model.choose(player(model, BENCH))
    model.remove(1)
    model.choose(player(model, LONG_NAME))
    settle(model)
    check(model.query.leagueID == 0 && model.comparison!.leagueID == Int32(CLUB_LEAGUE))
}

@MainActor func testChoosing() {
    let model = open(REGULAR, BENCH)
    model.activate(0)
    model.choose(player(model, LONG_NAME)) // takes the place of A
    settle(model)
    check(model.comparison!.players.map(\.id) == [Int32(LONG_NAME), Int32(BENCH)])
    model.choose(player(model, BENCH)) // the same again takes them out
    settle(model)
    check(model.query.players[1] == nil && model.activeSlot == 1 && model.comparison == nil)
    model.remove(0)
    settle(model)
    check(model.query.basis == nil)
}

@MainActor func testLateAnswers() {
    let model = open(REGULAR, BENCH)
    var shown: [[Int32]] = []
    let watch = model.$comparison.dropFirst().sink { if let c = $0 { shown.append(c.players.map(\.id)) } }
    game_hold(true)
    let requests = game_requests()
    model.refresh()
    wait { game_requests() == requests + 1 }
    // Main goes on while the game does not answer.
    let start = Date()
    model.activate(1)
    model.choose(player(model, LONG_NAME))
    model.choose(player(model, LONG_NAME))
    model.choose(player(model, TWO_WAY))
    model.setTarget(300, .batting)
    model.search = "김"
    check(model.found.count == 1)
    check(Date().timeIntervalSince(start) < 0.5)
    check(model.comparison == nil && game_requests() == requests + 1) // none piles up
    game_hold(false)
    wait { model.comparison != nil }
    check(shown == [[Int32(REGULAR), Int32(TWO_WAY)]], "\(shown)")
    check(model.comparison!.result.target == 300)
    settle(model)
    watch.cancel()

    // An answer that does not come leaves nothing unverified on screen.
    model.patience = 0.5
    game_hold(true)
    model.tick()
    check(model.comparison != nil)
    spin(0.6)
    model.tick()
    check(model.comparison == nil && model.link == .waiting && model.hasBoth)
    game_hold(false)
    wait { model.comparison != nil }
    check(model.link == .connected)
    check(!game_was_asked_on_main_thread())
}

@MainActor func expectEmpty(_ model: CompareModel, line: Int = #line) {
    check(model.comparison == nil && model.query.players == [nil, nil] && model.query.basis == nil,
          line: line)
}

@MainActor func testInvalidation() {
    let changes: [(ReadChange, () -> Void)] = [
        (.save, { game_set_identity(8, 18, 20310714) }),
        (.team, { game_set_identity(7, 19, 20310714) })]
    for (change, make) in changes {
        let model = open(REGULAR, BENCH)
        model.search = "김"
        make()
        model.refresh()
        settle(model)
        expectEmpty(model)
        check(model.link == .connected && model.notice == Messages.notice(change))
        check(model.search.isEmpty)
        // Chosen just before the change was seen: still not carried over.
        let late = open()
        make()
        late.choose(player(late, REGULAR))
        settle(late)
        expectEmpty(late)
    }

    // Another day in the same save and team: the players stay, the result does not.
    for day in [UInt32(20310715), 20310713] {
        let model = open(REGULAR, BENCH)
        model.search = "김"
        let before = model.comparison!.result.revision
        game_set_identity(7, 18, day)
        game_add_home_run(Int32(REGULAR))
        model.refresh()
        settle(model)
        check(model.query.players.map { $0?.id } == [Int32(REGULAR), Int32(BENCH)])
        check(model.query.basis?.date == day && model.save?.identity.date == day)
        check(model.comparison!.result.revision > before && model.search == "김")
        check(row(CompareTable(model.comparison!).counts, "홈런").values == ["21", "5"])
        check(model.notice == Messages.notice(.date))
    }
    // But only the same people; and if that day's stats cannot be read, no old ones.
    let next = open(REGULAR, BENCH)
    game_set_identity(7, 18, 20310715)
    game_set_birth_date(Int32(REGULAR), 19990909)
    next.refresh()
    settle(next)
    check(next.query.players.map { $0?.id } == [nil, Int32(BENCH)] && next.comparison == nil)
    check(next.notice == Messages.notice(.players))
    let unread = open(REGULAR, BENCH)
    game_set_identity(7, 18, 20310715)
    game_set_codes(Int32(STUDIO_READONLY_OK.rawValue), Int32(STUDIO_READONLY_OK.rawValue),
                   Int32(STUDIO_READONLY_PROVIDER_ERROR.rawValue))
    unread.refresh()
    settle(unread)
    check(unread.comparison == nil && unread.hasBoth && unread.statsRefusal != nil)

    var model = open(REGULAR, BENCH)
    let revision = model.comparison!.result.revision
    model.refresh()
    settle(model)
    check(model.comparison!.result.revision == revision && model.notice == nil)
    game_add_home_run(Int32(REGULAR))
    model.refresh()
    settle(model)
    check(model.comparison!.result.revision > revision)
    check(model.notice == Messages.notice(.stats))
    check(row(CompareTable(model.comparison!).counts, "홈런").values == ["21", "5"])

    game_remove(Int32(BENCH))
    model.refresh()
    settle(model)
    check(model.query.players.map { $0?.id } == [Int32(REGULAR), nil] && model.comparison == nil)
    check(model.notice == Messages.notice(.players) && model.activeSlot == 1)
    game_set_birth_date(Int32(REGULAR), 19990909) // another man with the number
    model.refresh()
    settle(model)
    check(model.query.players == [nil, nil])

    model = open(REGULAR, BENCH)
    game_disconnect(true)
    model.refresh()
    settle(model)
    expectEmpty(model)
    check(model.link == .disconnected && model.save == nil && model.roster == nil && model.found.isEmpty)
    game_disconnect(false)
    model.refresh()
    settle(model)
    expectEmpty(model)
    check(model.link == .connected)

    model = open(REGULAR, BENCH)
    let ok = Int32(STUDIO_READONLY_OK.rawValue)
    game_set_codes(Int32(STUDIO_READONLY_DENIED.rawValue), ok, ok)
    model.refresh()
    settle(model)
    expectEmpty(model)
    check(model.link == .refused(STUDIO_READONLY_DENIED) && model.roster == nil && model.save == nil)

    // The game was busy: nothing is shown, and the choice comes back if it still holds.
    for same in [true, false] {
        model = open(REGULAR, BENCH)
        model.search = "김"
        game_set_codes(ok, Int32(STUDIO_READONLY_PROVIDER_ERROR.rawValue), ok)
        model.refresh()
        settle(model)
        check(model.comparison == nil && model.roster == nil && model.save == nil)
        game_set_codes(ok, ok, ok)
        if !same { game_set_identity(9, 18, 20310714) }
        model.refresh()
        settle(model)
        if same { check(model.comparison != nil && model.search == "김") } else { expectEmpty(model) }
    }

    model = open(REGULAR, BENCH)
    game_set_codes(ok, ok, Int32(STUDIO_READONLY_TOO_MANY_LINES.rawValue))
    model.refresh()
    settle(model)
    check(model.comparison == nil && model.hasBoth && model.roster != nil)
    check(model.statsRefusal == .refused(STUDIO_READONLY_TOO_MANY_LINES))
}

// MARK: Editor

let catalogURL = URL(fileURLWithPath: "src/studio/editor/catalog/fields.csv")

@MainActor func openEditor() -> EditModel {
    let editor = MockPlayers.model(catalog: catalogURL)
    check(editor.catalog != nil && editor.found.count == 14)
    return editor
}

@MainActor func type(_ editor: EditModel, _ field: FieldID, _ text: String) {
    editor.setText(text, field)
}

@MainActor func value(_ editor: EditModel, _ field: FieldID) -> Int? { editor.selected?.values[field] }

/// Only what is verified and has a rule can be edited; a damaged catalog offers nothing.
@MainActor func testCatalog() {
    let text = try! String(contentsOf: catalogURL, encoding: .utf8)
    let catalog = FieldCatalog(csv: text)!
    check(catalog.fields.count == text.split(whereSeparator: \.isNewline).count - 1)
    check(catalog.fields.filter { $0.rule != nil }.map(\.id) == [.speed, .workEthic])
    let places = Dictionary(uniqueKeysWithValues: catalog.fields.map { ($0.id, $0) })
    check(places[.speed]!.isHidden == false && places[.workEthic]!.isHidden)
    check(places[.speed]!.rule!.range == 1...250 && places[.workEthic]!.rule!.range == 1...200)
    // A quoted cell with commas does not shift the ones after it.
    check(places[FieldID(group: "계약", name: "메이저 계약")]!.support == .blocked(EditField.Block(level: "확인")))
    check(places[FieldID(group: "투구", name: "피홈런 억제")]!.support == .blocked(EditField.Block(level: "부분 확인")))
    check(Set(["확인", "부분 확인", "정적 근거만", "추정"].map { EditField.Block(level: $0).short }).count == 4)
    check(FieldCatalog.cells("a,\"b,\"\"c\"\"\",d\n") == [["a", "b,\"c\"", "d"]])
    check(FieldCatalog.cells("a,\"b") == nil)
    check(Set(catalog.fields.map { FieldTab.of($0.id.group) }) == Set(FieldTab.allCases))

    let lines = text.split(whereSeparator: \.isNewline).map(String.init)
    let speed = lines.first { $0.hasPrefix("주루,스피드,") }!
    func with(_ line: String) -> FieldCatalog? { FieldCatalog(csv: lines[0] + "\n" + line) }
    check(with(speed)!.fields[0].rule != nil)
    // No longer verified: blocked although there is a rule.
    check(with(speed.replacingOccurrences(of: ",확인,미검증", with: ",추정,미검증"))!.fields[0].rule == nil)
    check(with(speed.replacingOccurrences(of: "27.6.90", with: "27.6.91")) == nil)
    check(with(speed.replacingOccurrences(of: ",공개,", with: ",,")) == nil)
    check(with(speed + ",") == nil && with(speed + "\n" + speed) == nil)
    check(FieldCatalog(csv: "") == nil && FieldCatalog(csv: lines[0]) == nil)
    check(FieldCatalog(csv: lines.dropFirst().joined(separator: "\n")) == nil)
    for url in [nil, URL(fileURLWithPath: "/nowhere/fields.csv")] {
        let editor = MockPlayers.model(catalog: url)
        check(editor.catalog == nil && editor.found.isEmpty && editor.selected == nil && !editor.canApply)
    }
}

@MainActor func testFinding() {
    let editor = openEditor()
    check(editor.selected?.name == "김도윤" && editor.age(editor.selected!) == 29)
    check(editor.age(editor.subjects[3]) == 30) // his birthday is still to come
    for (text, names) in [("dufresne", ["Marcus Dufresne"]), ("9003", ["이하람"]), ("  강노을 ", ["강노을"]),
                          ("들판 투수", ["강노을", "문가람"]), ("없는 선수", [])] {
        editor.search = text
        check(editor.found.map(\.name) == names, text)
    }
    editor.step(1)
    editor.chooseFirst()
    check(editor.selected?.name == "김도윤") // nobody found, nobody else chosen
    editor.search = "들판 투수"
    editor.step(1) // he is not in the list: to its first
    check(editor.selected?.name == "강노을")
    editor.step(1); editor.step(1)
    check(editor.selected?.name == "문가람")
    editor.step(-5)
    check(editor.selected?.name == "강노을")

    editor.visibility = .hidden
    check(editor.shownFields.allSatisfy(\.isHidden) && editor.shownFields.contains { $0.id == .workEthic })
    editor.visibility = .open
    check(editor.shownFields.map(\.id.group) == Array(repeating: "주루", count: 4))
    editor.visibility = .all
    check(editor.shownFields.count == 10)
    // Those without a name stay in the catalog, and are on no tab.
    check(editor.catalog!.fields.filter { !$0.isNamed }.count == 5)
    var shown = 0
    for tab in FieldTab.allCases {
        editor.tab = tab
        check(editor.shownFields.allSatisfy(\.isNamed), tab.rawValue)
        shown += editor.shownFields.count
    }
    check(shown == editor.catalog!.fields.count - 5)
    // What locks most of a group is said once.
    editor.tab = .batting
    let common = editor.commonBlock("타격")
    check(common != nil && editor.shownFields.filter { $0.id.group == "타격" && $0.block == common }.count > 1)
    check(editor.commonBlock("없는 분류") == nil)
}

@MainActor func testEntries() {
    let editor = openEditor()
    check(editor.entry(.speed) == .none && !editor.canApply)
    type(editor, .speed, " 200 ")
    check(editor.entry(.speed) == .change(FieldChange(field: .speed, before: 187, after: 200)))
    check(editor.canApply && value(editor, .speed) == 187)
    for text in ["0", "251", "-5", "+5", "1.5", "12a", "２００", " ", "99999999999999999999"] {
        type(editor, .speed, text)
        guard case .wrong(let reason) = editor.entry(.speed) else { check(false, text); return }
        check(reason.contains("1~250") && !editor.canApply && editor.hasWrong(editor.selected!), text)
        editor.applyToMock()
        check(editor.jobs.isEmpty && value(editor, .speed) == 187)
    }
    // One wrong entry holds back the right ones too.
    type(editor, .workEthic, "150")
    check(editor.changes(editor.selected!).count == 1 && !editor.canApply)
    type(editor, .speed, "187")
    check(editor.entry(.speed) == .same && editor.canApply)
    for (text, isWrong) in [("1", false), ("250", false)] {
        type(editor, .speed, text)
        check(editor.hasWrong(editor.selected!) == isWrong, text)
    }
    type(editor, .workEthic, "201")
    check(editor.hasWrong(editor.selected!))

    // Kept for this player, and not taken to another.
    editor.step(1)
    check(editor.text(.speed).isEmpty && !editor.hasEntries(editor.selected!))
    editor.step(-1)
    check(editor.text(.speed) == "250" && editor.hasEntries(editor.selected!))
    editor.reset()
    check(!editor.hasEntries(editor.selected!) && editor.entry(.workEthic) == .none)
    type(editor, .speed, "9")
    type(editor, .speed, "")
    check(!editor.hasEntries(editor.selected!))

    // A blocked field takes nothing in.
    for field in editor.catalog!.fields where field.rule == nil {
        type(editor, field.id, "1")
        check(editor.entry(field.id) == .none)
    }
    check(!editor.hasEntries(editor.selected!))
}

@MainActor func testUndoing() {
    let editor = openEditor()
    editor.step(1) // work ethic 232, above what may be entered
    let start = editor.selected!.values
    for text in ["100", "50", "100"] {
        type(editor, .workEthic, text)
        editor.applyToMock()
    }
    type(editor, .speed, "10")
    editor.applyToMock()
    check(editor.jobs.map(\.id) == [1, 2, 3, 4] && !editor.hasEntries(editor.selected!))
    check(editor.selected!.values.filter { start[$0.key] != $0.value }.count == 2)
    // The value is that of the first again, but the later ones come first.
    check(editor.obstacle(editor.jobs[0]) == "3번 먼저 복구")
    editor.previewUndo(editor.jobs[0])
    check(editor.undoing == nil)
    check(editor.obstacle(editor.jobs[3]) == nil) // another field does not matter

    editor.step(1)
    editor.previewUndo(editor.jobs[2]) // also from another player
    check(editor.selected?.name == "박서진" && editor.undoing == 3 && value(editor, .workEthic) == 100)
    check(EditText.lines(editor.undoingJob!, undo: true) == ["성실성 100 → 50 (−50)"])
    editor.cancelUndo()
    editor.undoInMock()
    check(value(editor, .workEthic) == 100 && !editor.jobs[2].isUndone)
    editor.previewUndo(editor.jobs[2])
    editor.step(1) // the preview does not stay for another player
    check(editor.undoing == nil)
    for job in [2, 1, 0, 3] {
        editor.previewUndo(editor.jobs[job])
        editor.undoInMock()
        check(editor.jobs[job].isUndone && editor.obstacle(editor.jobs[job]) != nil)
    }
    check(editor.selected!.values == start && value(editor, .workEthic) == 232)
}

/// The same as the model in tests/studio/editor/splits.py, to the last digit of the ratio.
@MainActor func testSplits() {
    typealias Part = SplitAbility.Part
    let parts: [String: Part] = ["overall": .overall, "left": .left, "right": .right, "ratio": .ratio]
    let reasons: [SplitAbility.Refusal: String] = [
        .outside: "0이거나 범위 밖의 값", .tooLow: "계산 결과가 범위 밖", .tooHigh: "계산 결과가 범위 밖",
        .badRatio: "비율이 0 이하이거나 숫자가 아님", .mismatch: "현재 값이 계산식과 맞지 않음",
        .same: "같은 값", .nothingChanges: "반올림하면 바뀌는 값이 없음",
        .unexplained: "반올림으로 설명되지 않는 차이"]
    let path = ProcessInfo.processInfo.environment["OOTP_TEST_SPLITS"]!
    let lines = try! String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
    var calculated = 0, rounded = 0, seen = Set<String>()
    for line in lines {
        let cell = line.split(separator: "|").map(String.init)
        let now = SplitAbility(overall: Int(cell[0])!, left: Int(cell[1])!, right: Int(cell[2])!,
                               ratio: Double(cell[3])!)
        do {
            let shown = try now.changing(parts[cell[4]]!, to: Double(cell[5])!)
            let wanted = cell[6].split(separator: " ").map { Double($0) }
            check(wanted == [Double(shown.after.overall), Double(shown.after.left), Double(shown.after.right),
                             shown.after.ratio, Double(shown.rounding)], String(line))
            calculated += 1
            if shown.rounding != 0 { rounded += 1 }
        } catch {
            check(reasons[error as! SplitAbility.Refusal] == cell[6], "\(line) \(error)")
            seen.insert(cell[6])
        }
    }
    check(lines.count > 10000 && calculated > 5000 && rounded > 500 && seen.count >= 5,
          "\(lines.count) \(calculated) \(rounded) \(seen)")
}

/// Values, what each is shown as, and the difference: always with the same number of decimals.
@MainActor func testRatioText() {
    let cases: [(Double, Double, String, String, String)] = [
        (0.7, 0.701, "0.700", "0.701", "+0.001"), (0.7, 0.699, "0.700", "0.699", "−0.001"),
        (0.7, 0.7001, "0.7000", "0.7001", "+0.0001"), (0.7, 0.6999, "0.7000", "0.6999", "−0.0001"),
        (0.7, 0.700001, "0.700000", "0.700001", "+0.000001"), (0.7, 0.699999, "0.700000", "0.699999", "−0.000001"),
        (0.7, 0.7000004, "0.700", "0.700", "+0.000001 미만"), (0.7, 0.6999996, "0.700", "0.700", "−0.000001 미만"),
        (0.7, 0.7.nextUp, "0.700", "0.700", "+0.000001 미만"), (0.7, 0.7.nextDown, "0.700", "0.700", "−0.000001 미만"),
        (0.7, 0.7, "0.700", "0.700", ""), (1, 2, "1.000", "2.000", "+1.000"),
        (1, 0.9999995, "1.000", "1.000", "−0.000001 미만"), (1, 0.999999, "1.000000", "0.999999", "−0.000001"),
        (0.9996, 1, "0.9996", "1.0000", "+0.0004"), (1, 1.0 / 3, "1.000000", "0.333333", "−0.666667"),
        (1.0 / 3500, 3500, "0.000286", "3500.000000", "+3499.999714"), (9.9999996, 10, "10.000", "10.000", "+0.000001 미만")]
    for (old, new, a, b, change) in cases {
        let count = RatioText.decimals([old, new])
        check([RatioText.text(old, decimals: count), RatioText.text(new, decimals: count),
               RatioText.difference(from: old, to: new)] == [a, b, change], "\(old) \(new)")
    }
    // The shown values and the shown difference always add up, and the sign is the real one.
    func number(_ text: String) -> Int { Int(text.filter { $0.isNumber })! }
    for step in 0..<20000 {
        let old = 0.5 + Double(step % 131) / 100, new = old + Double(step * 7919 % 20011 - 10005) / 3e6
        let count = RatioText.decimals([old, new]), change = RatioText.difference(from: old, to: new)
        check((3...6).contains(count) && change.isEmpty == (old == new))
        guard old != new else { continue }
        check(change.hasPrefix(new < old ? "−" : "+") && number(change) != 0, "\(old) \(new) \(change)")
        if !change.hasSuffix("미만") {
            check(abs(number(RatioText.text(new, decimals: count)) - number(RatioText.text(old, decimals: count)))
                == number(change), "\(old) \(new) \(change)")
        }
    }
}

@MainActor func testSplitPreview() {
    let editor = openEditor()
    editor.tab = .batting
    let before = editor.subjects
    let now = editor.selected!.splits["파워"]!
    check(editor.splitState == .empty && editor.selected!.values[FieldID(group: "타격", name: "파워")] == now.overall)
    func preview() -> SplitAbility? {
        if case .preview(let shown) = editor.splitState { shown.after } else { nil }
    }
    func refusal() -> String? { if case .refused(let why) = editor.splitState { why } else { nil } }
    editor.setSplit(" 300 ", .overall)
    check(preview().map { abs($0.overall - 300) <= 1 && $0.ratio == now.ratio } == true)
    editor.setSplit("310", .left) // takes the place of the other
    check(editor.splitText(.overall) == "" && preview()?.left == 310 && preview()?.right == now.right)
    editor.setSplit("", .overall) // says nothing about the left
    check(editor.splitText(.left) == "310")
    editor.setSplit("1.1", .ratio)
    check(preview()?.ratio == 1.1)
    for bad in ["1.2.3", "-1", "a", ".5", "1,1", "１", "1e3", "nan", "0.7000001"] {
        editor.setSplit(bad, .ratio)
        check(refusal() == "0보다 큰 숫자만 가능 (소수점 6자리까지)", bad)
    }
    for bad in ["300.0", "x", "-3", "9999999999999"] {
        editor.setSplit(bad, .right)
        check(refusal() == "1~600 정수만 가능", bad)
    }
    for (text, reason) in [("600", SplitAbility.Refusal.tooHigh), ("1", .tooLow), ("0", .outside), ("601", .outside)] {
        editor.setSplit(text, .overall)
        check(refusal() == reason.text, text)
    }
    check(SplitAbility.Refusal.tooHigh.text.contains("확인하지 못했습니다"))
    // The sides belong to the overall, but not to the ratio.
    let odd = SplitAbility(overall: now.overall, left: now.left, right: now.right, ratio: now.ratio * 1.2)
    check((try? odd.changing(.overall, to: 300)) == nil)

    // A preview alone changes nothing, and the table's own button has nothing to do with it.
    editor.setSplit("300", .overall)
    check(!editor.canApply && !editor.hasEntries(editor.selected!))
    editor.applyToMock()
    check(editor.jobs.isEmpty && editor.subjects == before)
    editor.setText("300", FieldID(group: "타격", name: "파워")) // still locked in the table
    check(!editor.hasEntries(editor.selected!))
    // Never under another ability or another player.
    editor.splitName = "갭"
    check(editor.splitEntry == nil)
    editor.setSplit("300", .overall)
    editor.step(1)
    check(editor.splitEntry == nil && editor.splitState == .empty)

    for subject in editor.subjects {
        editor.selection = subject.id
        editor.setSplit("250", .overall)
        if subject.position.hasSuffix("투수") {
            check(editor.splitState == .unavailable("투수는 좌우 가중치가 달라 계산하지 않습니다"))
        } else if subject.name == "서한결" {
            check(refusal() == SplitAbility.Refusal.mismatch.text)
        } else {
            check(preview() != nil && subject.splits.count == 5, subject.name)
        }
    }
}

/// Four values, one job: all of it or nothing, and back to exactly what was recorded.
@MainActor func testSplitJobs() {
    let editor = openEditor()
    editor.tab = .batting
    let start = editor.subjects
    func now(_ name: String) -> SplitAbility { editor.selected!.splits[name]! }
    func undo(_ number: Int) {
        editor.previewUndo(editor.jobs[number])
        editor.undoInMock()
    }
    // Nothing is applied without a preview.
    for (text, part) in [("", SplitAbility.Part.left), ("0", .overall), ("601", .right), ("600", .overall), ("1", .overall),
                         ("0", .ratio), ("0.000000", .ratio), ("99999", .ratio), ("0.0001", .ratio), ("x", .left),
                         ("\(now("파워").overall)", .overall)] {
        editor.setSplit(text, part)
        check(!editor.canApplySplit, "\(text) \(part)")
        editor.applySplitToMock()
        check(editor.jobs.isEmpty && editor.subjects == start, "\(text) \(part)")
    }

    // One job for the four, in the ability and in the table, and nothing else of anybody.
    editor.setSplit("300", .overall)
    guard case .preview(let preview) = editor.splitState else { return check(false) }
    editor.applySplitToMock()
    check(editor.jobs.count == 1 && now("파워") == preview.after && editor.splitEntry == nil)
    check(editor.jobs[0].content == .split(SplitChange(name: "파워", before: start[0].splits["파워"]!, after: preview.after)))
    for (part, id) in SplitAbility.fields("파워") { check(editor.selected!.values[id] == Int(preview.after[part]), id.name) }
    var same = editor.subjects
    same[0].splits["파워"] = start[0].splits["파워"]
    for (_, id) in SplitAbility.fields("파워") { same[0].values[id] = start[0].values[id] }
    check(same == start)
    check(EditText.lines(editor.jobs[0]).count == 5 && EditText.lines(editor.jobs[0]).last == "좌우 비율 0.700 유지")
    editor.applySplitToMock() // pressed twice
    check(editor.jobs.count == 1)

    // A second one on the same ability comes first when undoing; another ability or a field
    // does not stand in the way. What is being typed goes when the values under it change.
    editor.setSplit("0.7001", .ratio)
    editor.applySplitToMock()
    check(editor.jobs.count == 2 && now("파워").ratio == 0.7001)
    editor.splitName = "갭"
    editor.setSplit("310", .left)
    editor.applySplitToMock()
    editor.setText("50", .speed)
    editor.applyToMock()
    check(editor.jobs.count == 4 && editor.obstacle(editor.jobs[0]) == "2번 먼저 복구")
    undo(0)
    check(!editor.jobs[0].isUndone && now("파워").ratio == 0.7001)
    editor.splitName = "파워"
    editor.setSplit("200", .overall)
    undo(1)
    check(editor.splitEntry == nil && now("파워") == preview.after)
    undo(0)
    check(now("파워") == start[0].splits["파워"]! && now("갭").left == 310 && editor.selected!.values[.speed] == 50)
    undo(0) // already undone
    undo(2)
    undo(3)
    check(editor.subjects == start && editor.jobs.allSatisfy(\.isUndone))

    // Long chains on all abilities: each step back is exactly the state before, to the last bit
    // of the ratio, although calculating it again would not always give that.
    var random = SameNumbers(seed: 12), differs = 0, rounded = 0, applied = 0
    for _ in 0..<40 {
        let chain = openEditor()
        chain.tab = .batting
        chain.step(Int.random(in: 0...2, using: &random))
        var states = [chain.subjects]
        for _ in 0..<30 {
            chain.splitName = SplitAbility.names.randomElement(using: &random)!
            let part = SplitAbility.Part.allCases.randomElement(using: &random)!
            chain.setSplit(part == .ratio ? RatioText.text(Double.random(in: 0.2...3, using: &random), decimals: 6)
                : "\(Int.random(in: 0...620, using: &random))", part)
            let before = chain.selected!.splits[chain.splitName]!
            guard case .preview(let shown) = chain.splitState else {
                chain.applySplitToMock()
                check(chain.subjects == states.last! && chain.jobs.count == states.count - 1)
                continue
            }
            chain.applySplitToMock()
            check(chain.selected!.holds(shown.after, chain.splitName) && chain.jobs.count == states.count)
            states.append(chain.subjects)
            applied += 1
            if shown.rounding != 0 { rounded += 1 }
            if (try? shown.after.changing(part, to: before[part]).after) != before { differs += 1 }
        }
        for number in stride(from: chain.jobs.count - 1, through: 0, by: -1) {
            check(chain.obstacle(chain.jobs[number]) == nil)
            chain.previewUndo(chain.jobs[number])
            chain.undoInMock()
            check(chain.subjects == states[number], "\(number)")
        }
        check(chain.subjects == start)
    }
    check(applied > 300 && rounded > 20 && differs > 20, "\(applied) \(rounded) \(differs)")

    // If any one of the four, or the table, is not what the job left, nothing of it goes back.
    let before = start[0].splits["파워"]!, after = preview.after
    let content = EditJob.Content.split(SplitChange(name: "파워", before: before, after: after))
    let done = start[0].with(content)!
    check(done.with(content, undo: true) == start[0] && done.with(content) == nil && start[0].with(content, undo: true) == nil)
    let spoils: [(inout EditSubject) -> Void] = [
        { $0.splits["파워"]!.overall += 1 }, { $0.splits["파워"]!.left += 1 }, { $0.splits["파워"]!.right -= 1 },
        { $0.splits["파워"]!.ratio = $0.splits["파워"]!.ratio.nextUp }, { $0.splits["파워"] = nil },
        { $0.values[SplitAbility.fields("파워")[0].id]! += 1 }, { $0.values[SplitAbility.fields("파워")[1].id]! += 1 },
        { $0.values[SplitAbility.fields("파워")[2].id] = nil }]
    for (number, spoil) in spoils.enumerated() {
        var old = start[0], new = done
        spoil(&old)
        spoil(&new)
        check(old.with(content) == nil && new.with(content, undo: true) == nil, "\(number)")
        let other = EditModel(catalog: editor.catalog, subjects: [old], date: editor.date)
        other.setSplit("300", .overall)
        check(other.canApplySplit == (number == 3), "\(number)") // and no button that does nothing
        other.applySplitToMock()
        // The table has no ratio, so that one alone is simply another player's.
        check(other.jobs.isEmpty == (number != 3) && (number == 3 || other.subjects == [old]), "\(number)")
    }
    // A stored zero is no ability to calculate with.
    var none = start[0]
    none.splits["파워"] = SplitAbility(overall: 0, left: 0, right: 0, ratio: 0)
    for (_, id) in SplitAbility.fields("파워") { none.values[id] = 0 }
    let zero = EditModel(catalog: editor.catalog, subjects: [none], date: editor.date)
    for part in SplitAbility.Part.allCases {
        zero.setSplit(part == .ratio ? "1" : "300", part)
        check(!zero.canApplySplit)
        zero.applySplitToMock()
    }
    check(zero.subjects == [none] && zero.jobs.isEmpty)
    // Pitchers, and the player whose values do not follow the rule.
    for subject in start where subject.splits.isEmpty || subject.name == "서한결" {
        editor.selection = subject.id
        editor.setSplit("300", .overall)
        editor.applySplitToMock()
        check(editor.subjects == start && editor.jobs.count == 4, subject.name)
    }
}

/// The same numbers at every run.
struct SameNumbers: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: Screens and the game

/// The game is asked while the comparison is on screen and at no other time.
@MainActor func testLifecycle() {
    game_reset()
    let model = CompareModel(reader: GameReader(ask: game_ask, user: nil))
    model.interval = 0.05
    let editor = openEditor()
    let navigation = Navigation()
    navigation.screen = .editPlayer
    let window = TestWindow(contentRect: NSRect(x: -4000, y: 0, width: 960, height: 600),
                            styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: StudioWindow(model: model, fields: noFields(), editor: editor, navigation: navigation))
    window.orderFront(nil)
    spin(0.4)
    check(game_requests() == 0 && model.link == .connecting, "the editor first: \(game_requests()) requests")

    func go(_ screen: Screen) { navigation.screen = screen; spin(0.1) }
    /// Nothing is under way and nothing starts.
    func expectQuiet(line: Int = #line) {
        wait(line: line) { !model.isReading }
        let before = game_requests()
        spin(0.4)
        check(game_requests() == before, "\(game_requests() - before) requests behind the editor", line: line)
        check(model.save == nil && model.roster == nil && model.comparison == nil && model.lastRead == nil &&
              model.link == .connecting, "something old is left", line: line)
    }
    go(.comparePlayers)
    wait { model.link == .connected }
    model.choose(player(model, REGULAR))
    model.choose(player(model, BENCH))
    wait { model.comparison != nil }
    go(.editPlayer)
    expectQuiet()

    // Back and forth quickly: one timer, and never two requests at once.
    for _ in 0..<5 { go(.comparePlayers); go(.editPlayer) }
    expectQuiet()
    go(.comparePlayers)
    wait { model.comparison != nil } // the choice is still there, and was checked again
    check(model.hasBoth && model.notice == nil)
    model.interval = 0.2
    for _ in 0..<4 { model.start() }
    settle(model)
    let before = game_requests()
    spin(1.1)
    let readings = Double(game_requests() - before) / 3 // hello, roster and stats
    check((3...6).contains(readings), "\(readings) readings in 1.1 s with one timer of 0.2 s")

    // An answer that comes after the screen was left shows nothing and asks nothing.
    var shown = 0
    let watch = model.$comparison.dropFirst().sink { if $0 != nil { shown += 1 } }
    for back in [false, true] {
        settle(model) // first: an answer under way would be held too, and never come
        game_hold_stats(true)
        model.refresh()
        let held = game_requests()
        wait { game_requests() >= held }
        spin(0.2)
        go(.editPlayer)
        shown = 0
        model.refresh() // asked for by something else: not while stopped
        check(model.link == .connecting)
        if !back { model.patience = 0.05 } // and too late as well
        if back { game_set_identity(8, 18, 20310714); go(.comparePlayers) } // another save meanwhile
        check(model.comparison == nil && model.save == nil)
        game_hold_stats(false)
        if back {
            wait { model.link == .connected }
            settle(model)
            expectEmpty(model)
            check(shown == 0 && model.save?.identity.generation == 8 && model.notice == Messages.notice(.save))
        } else {
            expectQuiet()
            check(shown == 0 && model.hasBoth)
            let quiet = game_requests()
            model.refresh()
            spin(0.1)
            check(game_requests() == quiet)
            model.patience = 3
            go(.comparePlayers)
            wait { model.comparison != nil }
        }
    }
    watch.cancel()

    // Gone from the game while the editor was open: nothing of it comes back.
    go(.editPlayer)
    game_disconnect(true)
    go(.comparePlayers)
    wait { model.link == .disconnected }
    check(model.save == nil && model.roster == nil && model.query.basis == nil)
    game_disconnect(false)
    go(.editPlayer)
    expectQuiet()
    window.close()
}

// MARK: Real players, read only

@MainActor func noFields() -> FieldModel {
    FieldModel(reader: FieldReader(ask: game_ask, fields: game_ask_fields, user: nil),
               catalog: FieldCatalog(at: catalogURL))
}

@MainActor func openFields() -> FieldModel {
    game_reset()
    let model = noFields()
    model.refresh()
    settle(model)
    check(model.link == .connected && model.roster != nil && model.rows.isEmpty && game_field_requests() == 0)
    return model
}

@MainActor func choose(_ model: FieldModel, _ id: Int) {
    model.choose(model.roster!.players.first { $0.id == Int32(id) }!)
    settle(model)
}

/// Power is read from the game and edited for made-up players. Neither side gets at the other.
@MainActor func testSplitApart() {
    let model = openFields(), editor = openEditor()
    model.setTab(.batting)
    choose(model, REGULAR)
    let power = SplitAbility.fields("파워").map(\.id)
    let raws = model.rows.map(\.raw), asked = game_field_requests()
    let real = power.map { id in model.rows.first { $0.id == id }!.raw }
    check(real.count == 3 && !editor.subjects.contains { $0.id == REGULAR })
    let start = editor.subjects
    editor.tab = .batting
    editor.setSplit("300", .overall)
    editor.applySplitToMock()
    check(editor.jobs.count == 1 && editor.subjects != start)
    check(model.rows.map(\.raw) == raws && game_field_requests() == asked)
    let edited = editor.subjects
    model.refresh()
    settle(model)
    check(model.rows.map(\.raw) == raws && editor.subjects == edited)
    game_reset()
    // What may only be read raw has no edit of one value, where a job takes all four together.
    for field in editor.catalog!.fields where field.reading == .allowed && field.conversion == .unknown {
        editor.setText("300", field.id)
        check(field.rule == nil && editor.subjects == edited, field.id.name)
        editor.applyToMock()
        check(editor.subjects == edited && editor.jobs.count == 1, field.id.name)
    }
}

/// The formula is the one that was compared with the game.
@MainActor func testLeagueFormula() {
    let lines = try! String(contentsOfFile: ProcessInfo.processInfo.environment["OOTP_TEST_LEAGUE"]!, encoding: .utf8)
        .split(separator: "\n").map { $0.split(separator: "|").map(String.init) }
    check(lines.count == 18 * 654 && lines.contains { $0[3] == "x" } && lines.contains { $0[3] != "x" && $0[1].contains("e-3") })
    for line in lines {
        let number = { (i: Int) in Int(line[i])! }
        let value = LeagueScale.scaled(number(2), number(0), Double(line[1])!)
        guard let value else { check(line[3] == "x", "\(line)"); continue }
        check(value == Int(line[3]) && LeagueScale.onScale(value) == number(4), "\(line) \(value)")
        let ground = LeagueScale.grounded(value, number(5))!
        check(ground == number(6) && LeagueScale.onScale(ground) == number(7), "\(line) \(ground)")
    }
}

/// Only the converted value goes when the league cannot be used. The stored ones stay.
@MainActor func testLeague() {
    let editor = openEditor()
    let relative = editor.catalog!.fields.filter { LeagueScale.ability(of: $0.id) != nil }
    check(relative.count == 24 && relative.allSatisfy { $0.conversion == .unknown && $0.reading == .allowed })
    for name in ["컨택", "번트", "파워 잠재 A"] { check(LeagueScale.ability(of: FieldID(group: "타격", name: name)) == nil) }
    check(LeagueScale.ability(of: FieldID(group: "타격 잠재", name: "파워")) == nil)
    check(LeagueScale.ability(of: FieldID(group: "투구", name: "파워")) == nil)

    let start = editor.subjects
    func all(_ subject: EditSubject) -> [LeagueReading.Converted] { relative.map { editor.converted($0, subject.values)! } }
    var results: [MockLeague: [LeagueReading.Converted]] = [:]
    for league in MockLeague.allCases {
        editor.mockLeague = league
        results[league] = start.flatMap(all)
        check(editor.subjects == start && editor.jobs.isEmpty)
    }
    let count = relative.count * start.count
    for (league, why) in [(MockLeague.off, LeagueReading.Missing.off), (.changing, .changing),
                          (.missing, .unavailable), (.yesterday, .otherMoment)] {
        check(results[league] == Array(repeating: .missing(why), count: count), league.rawValue)
    }
    for league in [MockLeague.first, .second] {
        check(results[league]!.allSatisfy { if case .shown = $0 { true } else { false } }, league.rawValue)
    }
    check(results[.first] != results[.second]) // the same stored values

    // An answer is of its own save, club and day only.
    let now = StudioReadonlyIdentity(generation: 7, organization_id: 1, team_id: 2, date: 20310714)
    let reading = MockLeague.first.reading(now)
    let first = relative[0].id, values = start[0].values
    if case .shown? = reading.converted(first, in: values, now: SaveIdentity(now)) {} else { check(false) }
    for change: (inout StudioReadonlyIdentity) -> Void in [
        { $0.generation = 8 }, { $0.team_id = 3 }, { $0.date = 20310715 }] {
        var other = now
        change(&other)
        check(reading.converted(first, in: values, now: SaveIdentity(other)) == .missing(.otherMoment))
    }
    check(reading.converted(.speed, in: values, now: SaveIdentity(now)) == nil)
    check(reading.converted(first, in: [:], now: SaveIdentity(now)) == .missing(.incomplete))
    // Home runs allowed need the ground balls too; others do not.
    let homers = FieldID(group: "투구", name: "피홈런 억제"), control = FieldID(group: "투구", name: "제구")
    var without = start[3].values
    without[LeagueScale.groundBalls] = nil
    check(reading.converted(homers, in: without, now: SaveIdentity(now)) == .missing(.incomplete))
    if case .shown? = reading.converted(control, in: without, now: SaveIdentity(now)) {} else { check(false) }
    // A status that nobody knows is no league.
    check(LeagueReading(StudioLeagueScale(), identity: SaveIdentity(now)).league == .failure(.unavailable))

    // Follows a job and its undoing, which know nothing of it.
    editor.mockLeague = .first
    editor.tab = .batting
    let power = FieldID(group: "타격", name: "파워")
    let field = editor.catalog!.fields.first { $0.id == power }!
    func shown() -> Shown { editor.shown(field, editor.selected!, editor.planned(editor.selected!)) }
    let old = shown()
    check(old.isSame && old.now == old.planned && old.difference.isEmpty && old.detail == nil)
    editor.setSplit(editor.selected!.values[power]! > 300 ? "150" : "500", .overall)
    // What is entered shows before it is applied, and the value now stays beside it.
    let preview = shown()
    check(!preview.isSame && preview.now == old.now && preview.planned != old.now)
    check(!preview.difference.isEmpty && preview.detail!.hasSuffix("(\(preview.difference))"))
    editor.mockLeague = .missing // the stored values are planned all the same
    let hidden = shown()
    check(!hidden.isSame && hidden.difference.isEmpty && hidden.detail == "예상 환산 –")
    check(hidden.now == .missing(.unavailable) && Shown.text(hidden.now) == "–")
    check(editor.planned(editor.selected!)[power] != editor.selected!.values[power])
    editor.mockLeague = .first
    editor.applySplitToMock()
    check(editor.jobs.count == 1 && shown().isSame && shown().now == preview.planned)
    editor.previewUndo(editor.jobs[0])
    editor.undoInMock()
    check(shown() == old && editor.subjects == start)

    // A field with a formula of its own needs no league; a wrong entry plans nothing.
    editor.mockLeague = .missing
    let speed = editor.catalog!.fields.first { $0.id == .speed }!
    let before = editor.selected!.values[.speed]!
    for (text, after) in [("250", 250), ("300", before), ("", before)] {
        editor.setText(text, .speed)
        let shown = editor.shown(speed, editor.selected!, editor.planned(editor.selected!))
        check(shown.now == .shown(ShownFormula.general.shown(before)), text)
        check(shown.planned == .shown(ShownFormula.general.shown(after)) && shown.isSame == (after == before), text)
    }
    check(Shown().detail == nil && Shown.text(nil) == "–")
    // Averages that pass the checks but lead nowhere hide the value, and do not stop the app.
    var sent = StudioLeagueScale()
    sent.status = Int32(STUDIO_SCALE_ON.rawValue)
    for i in 0..<8 { studio_ui_set_ability(&sent, UInt32(i), StudioUIAbility(average: 5, spread: 5e-324)) }
    check(LeagueReading(sent, identity: SaveIdentity(now)).converted(relative[0].id, in: [relative[0].id: 600], now: SaveIdentity(now))
        == .missing(.unavailable))
}

/// Whatever the mock league says, a real player's abilities are not converted.
@MainActor func testLeagueApart() {
    let model = openFields(), editor = openEditor()
    for tab in [FieldTab.batting, .pitching] {
        model.setTab(tab)
        choose(model, REGULAR)
        for league in MockLeague.allCases {
            editor.mockLeague = league
            let rows = model.rows.filter { LeagueScale.ability(of: $0.id) != nil }
            check(!rows.isEmpty && rows.allSatisfy { $0.shown == nil && $0.shownText == "미확인" })
        }
    }
}

/// The host's list is what the catalog allows to be read, and the formulas are the game's.
@MainActor func testFieldList() {
    let catalog = FieldCatalog(at: catalogURL)!
    let text = try! String(contentsOf: catalogURL, encoding: .utf8)
    let lines = FieldCatalog.cells(text)!
    let type = lines[0].firstIndex(of: "자료형")!
    let sizes = Dictionary(uniqueKeysWithValues: lines.dropFirst().map { (Int($0[4].dropFirst(2), radix: 16)!, $0[type]) })
    for tab in FieldTab.readable {
        var count: UInt32 = 0
        let list = studio_readonly_fields(tab.group!, &count)!
        let sent = (0..<Int(count)).map { list[$0] }
        let wanted = catalog.fields.filter { FieldTab.of($0.id.group) == tab && $0.reading == .allowed }
        check(Set(sent.map { Int($0.place) }) == Set(wanted.map(\.place)) && sent.count == wanted.count, tab.rawValue)
        check(sent.allSatisfy { sizes[Int($0.place)] == ($0.size == 1 ? "u8" : "s16") }, tab.rawValue)
        check(wanted.allSatisfy { $0.isNamed && !$0.id.group.contains("잠재") }, tab.rawValue)
    }
    check(FieldTab.contract.group == nil && FieldTab.other.group == nil)
    let places = Dictionary(uniqueKeysWithValues: catalog.fields.map { ($0.id, $0) })
    check(places[.speed]!.conversion == .formula(.general) && places[.workEthic]!.conversion == .none)
    // Read, but never converted: that takes the averages of a league. And still not to be edited.
    let rawOnly = catalog.fields.filter { $0.reading == .allowed && $0.conversion == .unknown }
    check(Set(rawOnly.map { $0.id.name.components(separatedBy: " (")[0] })
        == ["파워", "갭", "선구안", "삼진 회피", "BABIP", "제구", "피홈런 억제", "피BABIP"] && rawOnly.count == 24)
    check(catalog.fields.allSatisfy { !["타격", "투구"].contains($0.id.group) || $0.conversion != .formula(.general)
        || $0.id.name.hasPrefix("번트") })
    // The stored value of 삼진 회피 is as certain as before; only its conversion is not.
    check(places[FieldID(group: "타격", name: "삼진 회피")]!.isConfirmed)
    check(rawOnly.allSatisfy { $0.rule == nil })
    for name in ["컨택", "컨택 (좌투수 상대)", "컨택 (우투수 상대)"] {
        check(places[FieldID(group: "타격", name: name)]!.reading == .calculated, name)
    }
    check(places[FieldID(group: "투구", name: "구위")]!.reading == .calculated)
    check(catalog.fields.filter { $0.reading == .allowed }.count == 74)
    // By the same rules as tests/studio/live/fields.py, which met the game's own values.
    let expected = ProcessInfo.processInfo.environment["OOTP_TEST_SHOWN"]!.split(separator: ",").map { Int($0)! }
    check(expected.count == 651)
    for raw in 0...650 {
        check(ShownFormula.general.shown(raw) == expected[raw], "general \(raw)")
    }
    let line = text.split(whereSeparator: \.isNewline).map(String.init)
    let speed = line.first { $0.hasPrefix("주루,스피드,") }!
    // Words that do not go together, or that nobody knows, open nothing.
    check(FieldCatalog(csv: line[0] + "\n" + speed) != nil)
    for (old, new) in [(",원값과 환산값", ",원값"), (",원값과 환산값", ",원값만"), (",원값과 환산값", ",읽기"),
                       (",원값과 환산값", ","), (",확인: 일반식,", ",미확인,"), (",확인: 일반식,", ",확인: 새 식,"),
                       (",확인: 일반식,", ",확인: 능력치식,"),
                       (",원값,", ",계산값(저장됨),")] {
        check(speed.contains(old) && FieldCatalog(csv: line[0] + "\n" + speed.replacingOccurrences(of: old, with: new)) == nil,
              "\(old) \(new)")
    }
    for bad in ["c2e", "0x", "0xzz"] {
        check(FieldCatalog(csv: line[0] + "\n" + speed.replacingOccurrences(of: "0xc2e", with: bad)) == nil, bad)
    }
    check(FieldCatalog(csv: [line[0], speed, speed.replacingOccurrences(of: "스피드", with: "다른")]
        .joined(separator: "\n")) == nil, "two fields in one place")
}

@MainActor func testFields() {
    let model = openFields()
    choose(model, REGULAR)
    check(model.values?.position == 6 && model.age == 31 && model.refusal == nil)
    check(model.rows.map(\.id.name).prefix(4) == ["스피드", "도루 능력", "도루 시도율", "주루"])
    check(model.rows.count == 10 && model.uncertainCount == 5 && model.calculated.isEmpty)
    for (i, row) in model.rows.enumerated() where i < 4 {
        check(row.raw == Int(game_field(Int32(REGULAR), 1, UInt32(i))))
        check(row.shown == ShownFormula.general.shown(row.raw))
    }
    check(model.rows.first { $0.id == .workEthic }!.shown == nil)
    model.visibility = .hidden
    check(model.rows.count == 6 && model.rows.allSatisfy(\.field.isHidden))
    model.visibility = .open
    check(model.rows.count == 4)
    model.visibility = .all

    // Power with its raw value and no converted one; contact not at all.
    model.setTab(.batting)
    settle(model)
    let power = model.rows.first { $0.id.name == "파워" }!
    check(model.rows.count == 22 && power.shown == nil && power.shownText == "미확인" && power.raw > 0)
    let avoid = model.rows.filter { $0.id.name.hasPrefix("삼진 회피") }
    check(avoid.count == 3 && avoid.allSatisfy { $0.raw > 0 && $0.shown == nil && $0.shownText == "미확인" })
    check(model.rows.first { $0.id.name == "타격 손" }.map { $0.shownText == "–" } != false)
    check(model.calculated == ["컨택"] && model.uncertainCount == 10 && model.leavesOutPotential)
    check(!model.rows.contains { $0.id.name.hasPrefix("컨택") || $0.id.name.contains("잠재") })
    model.setTab(.pitching)
    settle(model)
    check(model.rows.count == 23 && model.calculated == ["구위"])
    model.setTab(.running)
    settle(model)

    // One player and one tab at a time; choosing what is chosen asks nothing.
    let before = game_field_requests()
    model.setTab(.fielding)
    check(model.values == nil && model.rows.isEmpty) // never the last tab's under this name
    settle(model)
    check(model.rows.count == 19 && game_field_requests() == before + 1)
    model.setTab(.fielding)
    model.setTab(.contract)
    choose(model, REGULAR)
    check(game_field_requests() == before + 1 && model.query.tab == .fielding)
    model.search = "박하람"
    model.chooseFirst()
    check(model.values == nil)
    settle(model)
    check(model.query.player?.id == Int32(STARTER) && model.values?.player.id == Int32(STARTER))
    model.search = ""
    model.step(-1)
    settle(model)
    check(model.query.player?.id == Int32(LONG_NAME))

    // A value that changes in the game is shown with the next reading.
    let raw = model.rows[0].raw
    game_raise_fields(3)
    model.refresh()
    settle(model)
    check(model.rows[0].raw == raw + 3)
    check(!game_was_asked_on_main_thread())

    // What the catalog no longer allows to be read is not shown, whatever the host sends.
    let text = try! String(contentsOf: catalogURL, encoding: .utf8)
    let line = text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("주루,스피드,") }!
    let doubted = FieldCatalog(csv: text.replacingOccurrences(
        of: line, with: line.replacingOccurrences(of: ",원값과 환산값", with: ",안 함: 뜻 미확정")))!
    game_reset()
    let other = FieldModel(reader: FieldReader(ask: game_ask, fields: game_ask_fields, user: nil),
                           catalog: doubted)
    other.refresh()
    settle(other)
    choose(other, REGULAR)
    check(other.values?.values.count == 10 && other.rows.count == 9 && other.uncertainCount == 6)
    check(!other.rows.contains { $0.id == .speed })
}

/// A search that was typed in another save or club goes, also when nobody was chosen there.
@MainActor func testSearchAfterChange() {
    let moves: [(ReadChange?, UInt64, Int32, UInt32)] = [
        (.save, 8, 18, 20310714), (.team, 7, 19, 20310714), (.save, 8, 19, 20310715),
        (nil, 7, 18, 20310715), (nil, 7, 18, 20310714)]
    for (change, generation, team, day) in moves {
        for path in 0..<5 {
            for isCompare in [true, false] {
                let model: GameModel = isCompare ? open() : openFields()
                model.search = "김"
                let chosen = path == 4 // one player, which for a comparison is none yet
                if chosen {
                    let player = model.roster!.players.first { $0.id == Int32(REGULAR) }!
                    (model as? CompareModel)?.choose(player)
                    (model as? FieldModel)?.choose(player)
                    settle(model)
                }
                switch path {
                case 1: // the game does not answer for a moment in between
                    game_set_codes(Int32(STUDIO_READONLY_PROVIDER_ERROR.rawValue), 1, 1)
                    model.refresh()
                    settle(model)
                    check(model.search == "김" && model.roster == nil)
                    game_set_codes(1, 1, 1)
                case 2: model.stop() // another screen is open meanwhile
                case 3: // seen by a question that was replaced before its answer
                    game_hold(true)
                    model.refresh()
                    spin(0.05)
                    model.askAgain()
                default: break
                }
                game_set_identity(generation, team, day)
                if path == 2 { model.start() } else { model.refresh() }
                game_hold(false)
                settle(model)
                let what = "\(String(describing: change)) \(path) \(isCompare)"
                check(model.save?.identity.generation == generation && model.link == .connected, what)
                check(model.search == (change == nil ? "김" : ""), what)
                if change != nil {
                    check(model.notice == Messages.notice(change!), what)
                    check(model.found.count == model.roster!.players.count, what)
                    check((model as? FieldModel)?.query.player == nil, what)
                    check((model as? CompareModel)?.query.players.allSatisfy { $0 == nil } != false, what)
                }
                // Said once. What is typed from now on belongs to this save.
                model.search = "박"
                model.refresh()
                settle(model)
                check(model.search == "박", what)
                model.stop()
            }
        }
    }
}

/// Nothing stays on screen that nobody can vouch for.
@MainActor func testFieldsInvalidation() {
    func expectNone(_ model: FieldModel, line: Int = #line) {
        check(model.values == nil && model.rows.isEmpty, "old values are left", line: line)
    }
    for (number, change) in ([
        { game_set_identity(8, 18, 20310714) }, { game_set_identity(7, 19, 20310714) },
        { game_remove(Int32(REGULAR)) }, { game_set_birth_date(Int32(REGULAR), 20050505) }
    ] as [() -> Void]).enumerated() {
        let model = openFields()
        choose(model, REGULAR)
        model.search = "김"
        change()
        model.refresh()
        settle(model)
        expectNone(model)
        check(model.query.player == nil && model.query.basis == nil && model.link == .connected)
        check(model.notice == Messages.notice([.save, .team, .players, .players][number]))
        check(model.search == (number < 2 ? "" : "김"))
    }
    // A new day keeps the player and reads the values again.
    var model = openFields()
    choose(model, REGULAR)
    game_raise_fields(5)
    game_set_identity(7, 18, 20310715)
    model.refresh()
    settle(model)
    check(model.notice == Messages.notice(.date) && model.values?.identity.date == 20310715)
    check(model.rows[0].raw == Int(game_field(Int32(REGULAR), 1, 0)) + 5)

    for (code, passes) in [(STUDIO_READONLY_DENIED, false), (STUDIO_READONLY_BAD_VERSION, false),
                           (STUDIO_READONLY_PROVIDER_ERROR, true)] {
        model = openFields()
        choose(model, REGULAR)
        game_set_codes(Int32(code.rawValue), 1, 1)
        model.refresh()
        settle(model)
        expectNone(model)
        check(model.link == .refused(code) && model.roster == nil && model.save == nil)
        check((model.query.player != nil) == passes)
        game_set_codes(1, 1, 1)
        model.refresh()
        settle(model)
        check((model.values != nil) == passes)
    }
    // Only the fields are refused: the list stays, the values go and come back.
    for code in [STUDIO_READONLY_DENIED, STUDIO_READONLY_STALE, STUDIO_READONLY_NOT_ON_TEAM] {
        model = openFields()
        choose(model, REGULAR)
        game_set_fields_code(Int32(code.rawValue))
        model.refresh()
        settle(model)
        expectNone(model)
        check(model.refusal == .refused(code) && model.roster != nil)
        game_set_fields_code(1)
        model.refresh()
        settle(model)
        check(model.refusal == nil && model.rows.count == 10)
    }
    model = openFields()
    choose(model, REGULAR)
    game_duplicate(Int32(REGULAR), true)
    model.refresh()
    settle(model)
    expectNone(model)
    check(model.link == .unreliable)
    model = openFields()
    choose(model, REGULAR)
    game_disconnect(true)
    model.refresh()
    settle(model)
    expectNone(model)
    check(model.link == .disconnected && model.save == nil && model.query.player == nil)

    // An answer for the player chosen before, or one that is too late, is never shown.
    model = openFields()
    game_hold_fields(true)
    model.choose(model.roster!.players.first { $0.id == Int32(REGULAR) }!)
    spin(0.1)
    model.choose(model.roster!.players.first { $0.id == Int32(BENCH) }!)
    var seen: [Int32] = []
    let watch = model.$values.sink { if let id = $0?.player.id { seen.append(id) } }
    game_hold_fields(false)
    wait { model.values != nil }
    check(seen == [Int32(BENCH)], "\(seen)")
    model.patience = 0.1
    game_hold_fields(true)
    model.refresh()
    spin(0.2)
    model.tick()
    expectNone(model)
    check(model.link == .waiting)
    seen = []
    game_raise_fields(9)
    model.patience = 3
    game_hold_fields(false)
    wait { model.values != nil }
    settle(model)
    check(seen.allSatisfy { $0 == Int32(BENCH) } && model.link == .connected)
    watch.cancel()
}

/// Each screen asks for its own things, and only while it is open.
@MainActor func testFieldsLifecycle() {
    game_reset()
    let compare = CompareModel(reader: GameReader(ask: game_ask, user: nil))
    let model = noFields()
    compare.interval = 0.05
    model.interval = 0.05
    let navigation = Navigation()
    let window = TestWindow(contentRect: NSRect(x: -4000, y: 0, width: 960, height: 600),
                            styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: StudioWindow(
        model: compare, fields: model, editor: openEditor(), navigation: navigation))
    window.orderFront(nil)
    wait { compare.link == .connected }
    compare.choose(player(compare, REGULAR))
    compare.choose(player(compare, BENCH))
    wait { compare.comparison != nil }
    spin(0.3)
    check(game_field_requests() == 0 && model.link == .connecting, "the comparison asked for fields")
    navigation.screen = .readFields
    wait { model.link == .connected }
    choose(model, REGULAR)
    wait { model.values != nil }
    check(compare.save == nil && compare.comparison == nil && compare.link == .connecting)
    for _ in 0..<5 {
        navigation.screen = .comparePlayers
        spin(0.05)
        navigation.screen = .readFields
        spin(0.05)
    }
    wait { model.values != nil } // the choice was kept and checked again
    game_hold_fields(true)
    spin(0.2)
    navigation.screen = .editPlayer
    spin(0.1)
    game_hold_fields(false)
    wait { !model.isReading && !compare.isReading }
    let before = game_requests()
    spin(0.4)
    check(game_requests() == before, "the mock editor asks the game")
    check(model.values == nil && model.save == nil && model.roster == nil && model.link == .connecting)
    game_set_identity(8, 18, 20310714)
    navigation.screen = .readFields
    wait { model.link == .connected }
    check(model.values == nil && model.query.player == nil && model.notice == Messages.notice(.save))
    window.close()
    model.stop()
}

@MainActor func testFieldWindows() {
    let other = open()
    let model = openFields()
    show(other, "fields-start", width: 1180, height: 780, fields: model)
    choose(model, REGULAR)
    show(other, "fields-running", width: 1180, height: 780, fields: model)
    model.setTab(.batting)
    settle(model)
    show(other, "fields-batting", width: 1180, height: 780, fields: model)
    model.setTab(.running)
    settle(model)
    show(other, "fields-dark", width: 1180, height: 780, dark: true, fields: model)
    choose(model, LONG_NAME)
    model.setTab(.fielding)
    settle(model)
    show(other, "fields-smallest", width: 960, height: 600, fields: model)
    game_set_fields_code(Int32(STUDIO_READONLY_PROVIDER_ERROR.rawValue))
    model.refresh()
    settle(model)
    show(other, "fields-refused", width: 1180, height: 780, fields: model)
    game_set_fields_code(1)
    game_set_identity(9, 18, 20310714)
    model.refresh()
    settle(model)
    show(other, "fields-save-changed", width: 1180, height: 780, fields: model)
    game_disconnect(true)
    model.refresh()
    settle(model)
    show(other, "fields-disconnected", width: 960, height: 600, fields: model)
}

// MARK: Windows

let pictures = CommandLine.arguments.dropFirst().first

/// Not made smaller to fit the screen the test runs on.
final class TestWindow: NSWindow {
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Lays the window out at a size, checks that it fits, and draws it.
@MainActor func show(_ model: CompareModel, _ name: String, width: CGFloat, height: CGFloat,
                     dark: Bool = false, editor: EditModel? = nil, fields: FieldModel? = nil) {
    let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let navigation = Navigation()
    if editor != nil { navigation.screen = .editPlayer }
    if fields != nil { navigation.screen = .readFields }
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: StudioWindow(
        model: model, fields: fields ?? noFields(), editor: editor ?? MockPlayers.model(catalog: nil),
        navigation: navigation))
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    spin(0.2) // The tool bar comes only now and makes the window taller.
    window.setContentSize(NSSize(width: width, height: height))
    host.layoutSubtreeIfNeeded()
    spin(0.2)
    let size = host.frame.size
    check(size.width == width && size.height == height, "\(name) needs \(size)")
    let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: bitmap)
    var colours = Set<Int>()
    for x in stride(from: 0, to: bitmap.pixelsWide, by: 7) {
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 7) {
            if let c = bitmap.colorAt(x: x, y: y) {
                colours.insert(Int(c.redComponent * 15) << 8 | Int(c.greenComponent * 15) << 4 |
                               Int(c.blueComponent * 15))
            }
        }
    }
    check(colours.count > 4, "\(name) is blank")
    if let pictures {
        // As the window server has it: a view's own drawing leaves out the materials.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        window.setFrameOrigin(NSPoint(x: -4000, y: 0))
        window.orderFront(nil)
        spin(0.3)
        let capture = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
            .map { unsafeBitCast($0, to: Capture.self) }
        let image = capture?(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue()
        let bitmap = image.map { NSBitmapImageRep(cgImage: $0) } ?? bitmap
        try! bitmap.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: pictures).appendingPathComponent(name + ".png"))
    }
    window.contentView = nil
    window.close()
    spin(0.05)
    if let fields { fields.stop(); fields.start(); wait { !fields.isReading } }
    model.stop() // as its screen has gone, and on again for the next picture
    model.start()
    settle(model)
}

@MainActor func testWindows() {
    let model = open(REGULAR, LONG_NAME)
    show(model, "batting", width: 1180, height: 900)
    show(model, "smallest", width: 960, height: 600)
    show(model, "large-dark", width: 1700, height: 1050, dark: true)
    model.setTarget(600, .batting)
    settle(model)
    show(model, "enlarged", width: 1180, height: 960)
    model.setTarget(0, .batting)
    model.remove(1)
    model.choose(player(model, TRAVELLER))
    model.setLeague(Int32(FARM_LEAGUE))
    settle(model)
    show(model, "too-little-played", width: 1180, height: 960)
    show(open(STARTER, RELIEVER), "pitching", width: 1180, height: 860)
    show(open(TRAVELLER, REGULAR), "no-record", width: 1180, height: 960)
    let changed = open(REGULAR, BENCH)
    game_set_identity(8, 18, 20310714)
    changed.refresh()
    settle(changed)
    show(changed, "save-changed", width: 1180, height: 780)
    game_disconnect(true)
    changed.refresh()
    settle(changed)
    show(changed, "disconnected", width: 960, height: 600)
}

/// Real key presses, through the window to whatever has the keyboard.
@MainActor func testKeys() {
    let editor = openEditor()
    let navigation = Navigation()
    navigation.screen = .editPlayer
    let window = TestWindow(contentRect: NSRect(x: -4000, y: 0, width: 1180, height: 780),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: StudioWindow(model: open(), fields: noFields(), editor: editor, navigation: navigation))
    window.contentView = host
    window.orderFront(nil)
    spin(0.3)
    func press(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        if !(flags.contains(.command) && window.performKeyEquivalent(with: event)) { window.sendEvent(event) }
        spin(0.05)
    }
    func typeKeys(_ text: String) { for letter in text { press(String(letter), 0) } }

    press("]", 30, .command)
    check(editor.selected?.name == "박서진", "next")
    press("[", 33, .command)
    check(editor.selected?.name == "김도윤", "previous")
    press("f", 3, .command)
    check(window.firstResponder is NSTextView, "search has the keyboard")
    press("\u{F701}", 125, [.function, .numericPad])
    check(editor.selected?.name == "박서진", "down")
    press("\u{F700}", 126, [.function, .numericPad])
    check(editor.selected?.name == "김도윤", "up")
    typeKeys("duf")
    check(editor.search == "duf", editor.search)
    press("\r", 36)
    check(editor.selected?.name == "Marcus Dufresne", "return")
    press("\t", 48) // on to the first field that can be edited
    typeKeys("99")
    check(editor.text(.speed) == "99", "tab, then \(editor.text(.speed))")
    press("\r", 36, .command)
    check(value(editor, .speed) == 99 && editor.jobs.count == 1, "apply")
    editor.previewUndo(editor.jobs[0])
    spin(0.05)
    press("\u{1B}", 53)
    check(editor.undoing == nil && value(editor, .speed) == 99, "escape")
    type(editor, .speed, "5")
    spin(0.05)
    press("\u{7F}", 51, .command)
    check(!editor.hasEntries(editor.selected!), "reset")
    window.close()
}

@MainActor func testEditorWindows() {
    // Every name fits in the narrowest window.
    for field in openEditor().catalog!.fields {
        let width = (field.id.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
        check(width <= Column.name, "\(field.id.name): \(width)")
    }
    let model = open()
    let editor = openEditor()
    show(model, "editor-start", width: 1180, height: 780, editor: editor)
    editor.step(1)
    type(editor, .workEthic, "180")
    editor.applyToMock()
    type(editor, .workEthic, "120")
    editor.applyToMock()
    editor.step(2)
    type(editor, .speed, "300")
    editor.step(-3)
    type(editor, .speed, "210")
    type(editor, .workEthic, "96")
    show(model, "editor-changes", width: 1180, height: 780, editor: editor)
    show(model, "editor-changes-dark", width: 1180, height: 780, dark: true, editor: editor)
    show(model, "editor-smallest", width: 960, height: 600, editor: editor)
    show(model, "editor-large-dark", width: 1700, height: 1050, dark: true, editor: editor)
    editor.step(3)
    show(model, "editor-wrong", width: 1180, height: 780, editor: editor)
    editor.previewUndo(editor.jobs[1])
    show(model, "editor-undo", width: 1180, height: 780, editor: editor)
    editor.cancelUndo()
    editor.search = "castellanos"
    editor.chooseFirst()
    editor.tab = .batting
    show(model, "editor-blocked", width: 960, height: 600, dark: true, editor: editor)
    let other = openEditor()
    other.tab = .batting
    show(model, "splits-start", width: 1180, height: 780, editor: other)
    other.setSplit("300", .overall)
    for asked in 300..<400 { // the first that cannot be met exactly
        other.setSplit("\(asked)", .overall)
        if case .preview(let shown) = other.splitState, shown.rounding != 0 { break }
    }
    show(model, "splits-overall", width: 1180, height: 780, editor: other)
    other.setSplit("420", .left)
    show(model, "splits-left-dark", width: 1180, height: 780, dark: true, editor: other)
    other.setSplit("1.0", .ratio)
    other.setSplit("1.234567", .ratio)
    show(model, "splits-ratio-smallest", width: 960, height: 600, editor: other)
    other.applySplitToMock()
    other.splitName = "갭"
    other.setSplit("300", .overall)
    other.applySplitToMock()
    show(model, "splits-applied", width: 1180, height: 780, editor: other)
    other.previewUndo(other.jobs[0])
    show(model, "splits-undo", width: 1180, height: 780, editor: other)
    show(model, "splits-undo-smallest", width: 960, height: 600, dark: true, editor: other)
    other.undoInMock()
    other.previewUndo(other.jobs[1])
    other.undoInMock()
    other.splitName = "파워"
    other.setSplit("590", .overall)
    show(model, "splits-refused", width: 1180, height: 780, editor: other)
    other.step(3)
    show(model, "splits-pitcher", width: 1180, height: 780, editor: other)
    let league = openEditor()
    league.tab = .batting
    show(model, "league-batting", width: 1180, height: 780, editor: league)
    league.mockLeague = .second
    show(model, "league-second-dark", width: 1180, height: 780, dark: true, editor: league)
    league.mockLeague = .off
    league.mockLeague = .second
    league.setSplit("520", .overall)
    show(model, "league-change-dark", width: 1180, height: 780, dark: true, editor: league)
    league.mockLeague = .first
    show(model, "league-change-smallest", width: 960, height: 600, editor: league)
    league.clearSplit()
    league.mockLeague = .off
    show(model, "league-off-smallest", width: 960, height: 600, editor: league)
    league.step(3)
    league.tab = .pitching
    league.mockLeague = .first
    show(model, "league-pitching", width: 1180, height: 780, editor: league)
    league.mockLeague = .yesterday
    show(model, "league-yesterday", width: 1180, height: 780, editor: league)
    show(model, "editor-no-catalog", width: 960, height: 600, editor: MockPlayers.model(catalog: nil))
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    testConnection()
    testNumbers()
    testPitching()
    testSmallSamples()
    testLeagueOfKind()
    testRecords()
    testChoosing()
    testLateAnswers()
    testTimeouts()
    testDuplicates()
    testInvalidation()
    testCatalog()
    testFinding()
    testEntries()
    testUndoing()
    testSplits()
    testRatioText()
    testSplitPreview()
    testSplitJobs()
    testLifecycle()
    testFieldList()
    testSplitApart()
    testLeagueFormula()
    testLeague()
    testLeagueApart()
    testFields()
    testSearchAfterChange()
    testFieldsInvalidation()
    testFieldsLifecycle()
    testFieldWindows()
    testWindows()
    testEditorWindows()
    testKeys()
    print("studio ui: ok")
}
