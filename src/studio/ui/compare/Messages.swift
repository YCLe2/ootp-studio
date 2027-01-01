import Foundation

/// Playing time as it is written: plate appearances, or innings for outs.
enum Playing {
    static func parse(_ text: String, _ kind: StatKind) -> Int32? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if kind == .pitching {
            let outs = studio_compare_parse_innings(text)
            return outs > 0 && outs <= Int32(STUDIO_COMPARE_MAX_OUTS) ? outs : nil
        }
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int32(text), value > 0,
              value <= Int32(STUDIO_COMPARE_MAX_PA) else { return nil }
        return value
    }

    static func innings(_ outs: Int32) -> String { "\(outs / 3).\(outs % 3)" }

    static func text(_ value: Int32, _ kind: StatKind) -> String {
        kind == .batting ? "\(value)타석"
            : value % 3 == 0 ? "\(value / 3)이닝" : "\(innings(value))이닝"
    }

    static func presets(_ kind: StatKind) -> [Int32] {
        let p = kind == .batting ? studio_compare_batting_presets
            : studio_compare_pitching_presets
        return [p.0, p.1, p.2, p.3, p.4].filter { $0 > 0 }
    }
}

enum Messages {
    /// Always shown under the comparison (issues 4 and 17).
    static let limits = [
        "환산 성적은 실제 성적을 같은 출전량으로 늘리거나 줄인 값이며 예측이 아닙니다. 우위는 이 기록에서 값이 더 나은 쪽이라는 뜻입니다. 구장과 리그 수준은 보정하지 않습니다.",
        "게임이 진행 중인지는 알 수 없습니다. 진행 중이면 값이 서로 다른 시점의 것일 수 있고, 읽는 사이에 바뀌었다가 되돌아온 값도 구분하지 못합니다. 날짜 진행이 끝난 뒤 확인하세요.",
        "같은 세이브를 다시 불러온 것을 알아채지 못할 수 있습니다. 다시 불러왔다면 선수를 새로 고르세요."
    ]

    static func date(_ date: UInt32) -> String {
        "\(date / 10000)년 \(date / 100 % 100)월 \(date % 100)일"
    }

    static func age(born: UInt32, on date: UInt32) -> Int {
        let years = Int(date / 10000) - Int(born / 10000)
        return date % 10000 < born % 10000 ? years - 1 : years
    }

    /// The game's own numbers; nil for one that we do not know.
    static func position(_ number: Int32) -> String? {
        let names = ["투수", "포수", "1루수", "2루수", "3루수", "유격수", "좌익수", "중견수", "우익수", "지명타자"]
        return (1...Int32(names.count)).contains(number) ? names[Int(number) - 1] : nil
    }

    /// Why a player's raw values cannot be shown although the roster can.
    static func fields(_ outcome: ReadOutcome) -> String {
        switch outcome {
        case .refused(STUDIO_READONLY_NOT_ON_TEAM):
            return "선수가 담당 구단을 떠났거나 같은 선수인지 확인되지 않습니다."
        case .refused(let code): return refusal(code)
        default: return "게임의 응답이 없거나 형식이 맞지 않습니다. 자동으로 다시 시도합니다."
        }
    }

    /// Refusals that end by themselves while the same save stays open.
    static func isPassing(_ code: StudioReadonlyCode) -> Bool {
        code == STUDIO_READONLY_PROVIDER_ERROR || code == STUDIO_READONLY_STALE
    }

    static func refusal(_ code: StudioReadonlyCode) -> String {
        switch code {
        case STUDIO_READONLY_DENIED:
            return "이 세이브는 지원하지 않거나 아직 열리지 않았습니다. KBO, 온라인, 퍼펙트 팀, 산하 팀을 직접 맡은 세이브와 확인되지 않은 게임 버전은 읽지 않습니다."
        case STUDIO_READONLY_PROVIDER_ERROR, STUDIO_READONLY_STALE:
            return "게임이 자료를 바꾸고 있어 읽지 못했습니다. 자동으로 다시 시도합니다."
        case STUDIO_READONLY_NOT_ON_TEAM:
            return "선택한 선수가 담당 구단에 없습니다."
        case STUDIO_READONLY_TOO_MANY_LINES:
            return "한 시즌의 기록이 너무 많아 비교하지 않습니다."
        case STUDIO_READONLY_BAD_VERSION:
            return "앱과 게임 연결부의 버전이 다릅니다."
        default:
            return "게임이 요청을 거부했습니다. (코드 \(code.rawValue))"
        }
    }

    static func notice(_ change: ReadChange) -> String {
        switch change {
        case .save: return "세이브를 다시 불러왔거나 다른 세이브로 바뀌어 이전 선택과 결과를 지웠습니다."
        case .team: return "담당 구단이 바뀌어 이전 선택과 결과를 지웠습니다."
        case .date: return "게임 날짜가 바뀌어 이전 결과를 버리고 선수를 새 명단에서 다시 확인했습니다."
        case .players: return "선택한 선수가 담당 구단을 떠났거나 같은 선수인지 확인되지 않아 선택에서 뺐습니다."
        case .stats: return "게임의 성적이 바뀌어 이전 결과를 버리고 다시 계산했습니다."
        }
    }

    static func leagueLost(_ kind: StatKind) -> String {
        "고른 리그에 두 선수의 \(kind.title) 기록이 없어 담당 구단의 리그로 바꿨습니다."
    }

    static let unreliable = "게임이 보낸 명단에 같은 선수 번호가 둘 이상 있어 어느 선수인지 확인할 수 없습니다. 비교를 중단하고 자동으로 다시 확인합니다."

    /// Too little was played, whatever it is scaled to.
    static func smallSample(_ sample: Int32, _ kind: StatKind) -> String {
        let least = Int32(kind == .batting ? STUDIO_COMPARE_MIN_PA : STUDIO_COMPARE_MIN_OUTS)
        return "표본 부족. 실제 기록이 \(Playing.text(sample, kind))으로 \(Playing.text(least, kind))보다 적습니다."
    }
    static let notJudged = "표본이 부족해 어느 선수가 나은지 표시하지 않습니다. 차이는 참고로만 보세요."

    /// Why one side has no numbers, or nothing to scale; nil if all is well.
    static func state(_ state: StudioRecordState, _ kind: StatKind) -> String? {
        switch state {
        case STUDIO_RECORD_OK: return nil
        case STUDIO_RECORD_NONE:
            return "이 시즌과 리그의 \(kind.title) 기록이 없습니다."
        case STUDIO_RECORD_UNUSED:
            return kind == .batting ? "경기 기록은 있지만 타석이 없어 환산하지 않습니다."
                : "등판 기록은 있지만 잡은 아웃이 없어 환산하지 않습니다."
        case STUDIO_RECORD_UNKNOWN_TEAM:
            return "어느 구단의 기록인지 확인할 수 없는 줄이 있어 비교를 보류합니다."
        case STUDIO_RECORD_DAMAGED:
            return "서로 맞지 않는 값이 있는 기록이라 비교를 보류합니다."
        default: return "기록을 확인할 수 없습니다."
        }
    }
}

extension StatKind {
    var title: String { self == .batting ? "타격" : "투구" }
}
