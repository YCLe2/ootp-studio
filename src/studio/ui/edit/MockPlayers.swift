import Foundation

/// Made-up players for the editor's screen. Nobody here exists, and no value comes from a save.
enum MockPlayers {
    static let date: UInt32 = 20310714
    /// Groups without made-up values: money and dates would only look like real ones.
    private static let empty: Set<String> = ["계약", "연장 계약", "신분", "평가", "부상"]

    @MainActor static func model(catalog url: URL?) -> EditModel {
        let catalog = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .flatMap(FieldCatalog.init(csv:))
        return EditModel(catalog: catalog, subjects: players(catalog?.fields ?? []), date: date)
    }

    /// Name, position, club, birth date, hands, speed, work ethic.
    private static let people: [(String, String, String, UInt32, String, Int, Int)] = [
        ("김도윤", "중견수", "한빛 등대", 20020311, "좌/좌", 187, 142),
        ("박서진", "유격수", "한빛 등대", 20050622, "우/우", 164, 232),
        ("이하람", "포수", "한빛 등대", 19981104, "우/우", 41, 118),
        ("정우주", "선발 투수", "한빛 등대", 20000730, "우/우", 72, 96),
        ("최바다", "1루수", "한빛 등대", 19960214, "좌/우", 55, 74),
        ("한겨울", "마무리 투수", "한빛 등대", 19991225, "좌/좌", 88, 131),
        ("오카다 료", "2루수", "한빛 등대", 20010909, "우/좌", 143, 167),
        ("Marcus Dufresne", "우익수", "한빛 등대", 19970518, "우/우", 121, 59),
        ("Alejandro Villanueva-Castellanos", "3루수", "한빛 등대", 20030127, "우/우", 97, 188),
        ("윤새벽", "좌익수", "푸른 들판", 20041003, "좌/양", 205, 83),
        ("강노을", "선발 투수", "푸른 들판", 20020816, "좌/좌", 64, 200),
        ("서한결", "지명타자", "푸른 들판", 19940405, "우/우", 23, 105),
        ("Tomas Herrera", "중견수", "푸른 들판", 20060201, "우/양", 240, 151),
        ("문가람", "구원 투수", "푸른 들판", 19980719, "우/우", 79, 47)
    ]

    /// Made to belong together, and put into the table's values too. One player's do not, as
    /// happens where the rule does not hold.
    private static func madeSplits(_ place: Int, _ values: inout [FieldID: Int]) -> [String: SplitAbility] {
        var found: [String: SplitAbility] = [:]
        for (number, name) in SplitAbility.names.enumerated() {
            let ids = ["", " (좌투수 상대)", " (우투수 상대)"].map { FieldID(group: "타격", name: name + $0) }
            let ratio = Double(70 + (place * 37 + number * 23) % 80) / 100
            guard let overall = values[ids[0]],
                  var ability = try? SplitAbility(overall: overall, ratio: ratio) else { continue }
            if people[place].0 == "서한결" { ability.overall += 5 }
            (values[ids[0]], values[ids[1]], values[ids[2]]) = (ability.overall, ability.left, ability.right)
            found[name] = ability
        }
        return found
    }

    static func players(_ fields: [EditField]) -> [EditSubject] {
        people.enumerated().map { place, person in
            let (name, position, club, birth, hands, speed, ethic) = person
            var values: [FieldID: Int] = [:]
            for (number, field) in fields.enumerated() where !empty.contains(field.id.group) {
                guard let range = field.observed else { continue }
                // The same at every start, and somewhere in the middle of the range.
                let part = Double((place * 7919 + number * 104_729) % 61 + 20) / 100
                values[field.id] = range.lowerBound + Int(Double(range.count - 1) * part)
            }
            values[.speed] = speed
            values[.workEthic] = ethic
            let splits = position.hasSuffix("투수") ? [:] : madeSplits(place, &values)
            return EditSubject(id: 9001 + place, name: name, position: position, club: club,
                               birthDate: birth, hands: hands, values: values, splits: splits)
        }
    }
}
