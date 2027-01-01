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
                short = "부분 확인"
                long = "내보낸 값과 일부만 맞아 뜻을 확정하지 못했습니다"
            case "정적 근거만":
                short = "대조 안 됨"
                long = "게임 코드에서만 보았고 실제 값과 맞춰 보지 못했습니다"
            default:
                short = "추정"
                long = "뜻을 추정한 값입니다"
            }
        }
    }

    let id: FieldID
    let isHidden: Bool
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
              let level = places["확인 수준"] else { return nil }
        var found: [EditField] = []
        var known = Set<FieldID>()
        for line in lines.dropFirst() {
            guard line.count == head.count, line[build] == Self.build,
                  ["공개", "숨김"].contains(line[open]) else { return nil }
            let id = FieldID(group: line[group], name: line[name])
            guard known.insert(id).inserted else { return nil }
            let support: EditField.Support
            if line[level] == "확인", let rule = Self.rules[id] {
                support = .editable(rule)
            } else {
                support = .blocked(EditField.Block(level: line[level]))
            }
            found.append(EditField(id: id, isHidden: line[open] == "숨김",
                                   observed: Self.range(line[seen]), support: support))
        }
        fields = found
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
