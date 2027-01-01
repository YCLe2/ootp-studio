import Foundation

/// A field by its group and name in src/studio/editor/catalog/fields.csv.
struct FieldID: Hashable {
    let group: String
    let name: String

    static let speed = FieldID(group: "주루", name: "스피드")
    static let workEthic = FieldID(group: "성격", name: "성실성")
}

/// What the user may enter and what has to follow. The stored value may lie outside the
/// range: the game itself goes beyond it, and it is never cut.
struct EditRule: Equatable {
    let range: ClosedRange<Int>
    let effect: String
}

struct EditField: Identifiable, Equatable {
    enum Support: Equatable {
        case editable(EditRule)
        case blocked(Block)
    }

    /// Why a field is locked: a word for the table, and what that means.
    struct Block: Hashable {
        let short: String
        let long: String

        /// By the level of the catalog; "확인" alone does not open a field.
        init(level: String) {
            switch level {
            case "확인":
                short = "편집 미검증"
                long = "값은 확인했지만 바꾸고 되돌리는 방법을 검증하지 않았습니다"
            case "부분 확인":
                short = "환산 미확인"
                long = "원값의 뜻은 알지만 화면 환산식과 바꾸는 방법을 검증하지 않았습니다"
            case "정적 근거만":
                short = "대조 안 됨"
                long = "게임 코드에서만 보았고 실제 값과 맞춰 보지 못했습니다"
            default:
                short = "추정"
                long = "뜻을 추정한 값입니다"
            }
        }
    }

    /// What becomes of the stored value on a scale of the game's screens.
    enum Conversion: Equatable {
        case none, formula(ShownFormula)
        /// Nobody has verified how, so nothing is calculated.
        case unknown
    }

    /// Whether a real player's stored value may be shown. It needs a certain place and meaning,
    /// not a known conversion, and has nothing to do with editing.
    enum Reading: Equatable {
        case allowed
        /// Made from other abilities by the game.
        case calculated
        case uncertain
        /// Certain, but of a kind that no screen shows yet.
        case elsewhere
    }

    let id: FieldID
    let isHidden: Bool
    /// Where the game keeps it in a player's record.
    let place: Int
    /// Its meaning was confirmed against values that the game exported.
    let isConfirmed: Bool
    let conversion: Conversion
    let reading: Reading
    let observed: ClosedRange<Int>?
    let support: Support

    /// Nobody knows yet what these are. They stay in the catalog for research.
    var isNamed: Bool { !id.name.hasPrefix("이름 미확인") }
    var block: Block? { if case .blocked(let block) = support { block } else { nil } }
    var rule: EditRule? { if case .editable(let rule) = support { rule } else { nil } }
}

/// The catalog and the rules of plan/02-pipeline/first-edits.txt. A new kind of field is a
/// line in the catalog and, once it is verified, a rule here. Everything else is blocked.
struct FieldCatalog {
    static let build = "27.6.90"
    static let rules: [FieldID: EditRule] = [
        .speed: EditRule(range: 1...250, effect: "선수 평가를 다시 계산해야 합니다"),
        .workEthic: EditRule(range: 1...200, effect: "이후의 성장과 노화에 영향을 줄 수 있습니다")
    ]

    let fields: [EditField]

    /// Nil if the text is no catalog of this build: then nothing at all is offered.
    init?(csv: String) {
        guard let lines = Self.cells(csv), let head = lines.first, lines.count > 1 else { return nil }
        let places = Dictionary(head.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        guard let group = places["분류"], let name = places["필드"], let open = places["공개 구분"],
              let build = places["검증 빌드"], let seen = places["관찰 범위"],
              let position = places["위치"], let conversion = places["환산식"],
              let reading = places["조회"], let stored = places["저장 구분"],
              let level = places["확인 수준"] else { return nil }
        var found: [EditField] = []
        var taken = Set<Int>()
        var known = Set<FieldID>()
        for line in lines.dropFirst() {
            guard line.count == head.count, line[build] == Self.build,
                  ["공개", "숨김"].contains(line[open]) else { return nil }
            let id = FieldID(group: line[group], name: line[name])
            guard known.insert(id).inserted, line[position].hasPrefix("0x"),
                  let place = Int(line[position].dropFirst(2), radix: 16),
                  taken.insert(place).inserted else { return nil }
            let isConfirmed = line[level] == "확인"
            let support: EditField.Support
            if isConfirmed, let rule = Self.rules[id] {
                support = .editable(rule)
            } else {
                support = .blocked(EditField.Block(level: line[level]))
            }
            guard let converted = Self.conversion(line[conversion]),
                  let readable = Self.reading(line[reading], converted),
                  readable != .allowed || line[stored].hasPrefix("원값") else { return nil }
            found.append(EditField(id: id, isHidden: line[open] == "숨김", place: place,
                                   isConfirmed: isConfirmed,
                                   conversion: converted, reading: readable,
                                   observed: Self.range(line[seen]), support: support))
        }
        fields = found
    }

    private static func conversion(_ text: String) -> EditField.Conversion? {
        switch text {
        case "해당 없음(값 그대로)": EditField.Conversion.none
        case "미확인": .unknown
        default: text.hasPrefix("확인: ") ? ShownFormula(rawValue: String(text.dropFirst(4))).map { .formula($0) } : nil
        }
    }

    /// Nil for a word that is not known, and if it does not go with the conversion.
    private static func reading(_ text: String, _ conversion: EditField.Conversion) -> EditField.Reading? {
        switch (text, conversion) {
        case ("원값", .none), ("원값만", .unknown), ("원값과 환산값", .formula): .allowed
        case ("안 함: 계산값", _): .calculated
        case ("안 함: 뜻 미확정", _): .uncertain
        case ("안 함: 화면 없음", _): .elsewhere
        default: nil
        }
    }

    init?(at url: URL?) {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        self.init(csv: text)
    }

    /// Nil if a quoted cell never ends. Line breaks inside a cell are not used.
    static func cells(_ csv: String) -> [[String]]? {
        var lines: [[String]] = []
        for text in csv.split(whereSeparator: \.isNewline) {
            var line = [""]
            var isQuoted = false
            var previous: Character?
            for letter in text {
                if letter == "\"" {
                    // Two in a row inside a quoted cell stand for one.
                    if !isQuoted, previous == "\"" { line[line.count - 1].append(letter) }
                    isQuoted.toggle()
                } else if letter == ",", !isQuoted {
                    line.append("")
                } else {
                    line[line.count - 1].append(letter)
                }
                previous = letter
            }
            guard !isQuoted else { return nil }
            lines.append(line)
        }
        return lines
    }

    static func range(_ text: String) -> ClosedRange<Int>? {
        let ends = text.split(separator: "~").compactMap { Int($0) }
        return ends.count == 2 && ends[0] <= ends[1] ? ends[0]...ends[1] : nil
    }
}

/// The game's own conversions to the 20 to 80 scale, as in tests/studio/live/fields.py. They
/// do not stop at 80. What a scout sees, or another scale, is something else.
enum ShownFormula: String {
    case general = "일반식", ability = "능력치식"

    func shown(_ raw: Int) -> Int {
        switch self {
        case .general: Self.general(raw)
        case .ability: Self.ability(raw)
        }
    }

    private static func general(_ raw: Int) -> Int {
        raw == 0 ? 0 : max(20, 20 + 5 * rounded(Double(raw - 1) / (200.0 / 12)))
    }

    /// 600 is bent into 250, partly in the game's single precision.
    private static func ability(_ raw: Int) -> Int {
        guard raw != 0 else { return 0 }
        let raw = min(raw, 600)
        let pieces: [(low: Int, high: Int, span: Int, start: Double, end: Double)] = [
            (1, 150, 149, -65, 10), (150, 300, 150, 10, 60), (300, 350, 50, 60, 75),
            (350, 400, 50, 75, 100), (400, 500, 100, 100, 200), (500, 601, 100, 200, 250)]
        let piece = pieces.first { raw < $0.high }!
        let part = Double(Float(Double(raw - piece.low) / Double(piece.span)))
        return general(max(1, rounded(Double(Float(piece.end * part)) + (1 - part) * piece.start)))
    }

    private static func rounded(_ value: Double) -> Int { Int(value < 0 ? value - 0.5 : value + 0.5) }
}

/// The groups of the catalog as the screen divides them.
enum FieldTab: String, CaseIterable, Identifiable {
    case running = "주루·성격", batting = "타격", pitching = "투구", fielding = "수비",
         contract = "계약", other = "기타"
    var id: String { rawValue }

    /// A group that nobody has placed yet still shows, under "기타".
    static func of(_ group: String) -> FieldTab {
        switch group {
        case "주루", "성격": .running
        case "타격", "타격 잠재": .batting
        case "투구", "투구 기타", "투구 잠재", "구종", "구종 잠재": .pitching
        case "수비": .fielding
        case "계약", "연장 계약", "신분": .contract
        default: .other
        }
    }
}
