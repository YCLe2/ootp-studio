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

@MainActor func settle(_ model: CompareModel, line: Int = #line) {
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
    let changes: [(Reading.Change, () -> Void)] = [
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

// MARK: Windows

let pictures = CommandLine.arguments.dropFirst().first

/// Not made smaller to fit the screen the test runs on.
final class TestWindow: NSWindow {
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Lays the window out at a size, checks that it fits, and draws it.
@MainActor func show(_ model: CompareModel, _ name: String, width: CGFloat, height: CGFloat,
                     dark: Bool = false) {
    let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView: StudioWindow(model: model))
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
    window.close()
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
    testWindows()
    print("studio ui: ok")
}
