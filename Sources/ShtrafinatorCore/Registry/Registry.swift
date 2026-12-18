import Foundation

/// Одна строка реестра с решением «да».
public struct NoticeRecord: Equatable, Sendable {
    public var period: CalendarDate?
    public var inn: String
    public var companyName: String
    /// `nil`, если сумма в ячейке не распозналась — такая строка даст ошибку генерации, а не уронит весь файл.
    public var fine: Double?
    public var rowNumber: Int
    public var director: String?
    public var ogrn: String?
    public var email: String?

    public init(
        period: CalendarDate? = nil, inn: String = "", companyName: String, fine: Double? = 0,
        rowNumber: Int = 0, director: String? = nil,
        ogrn: String? = nil, email: String? = nil
    ) {
        self.period = period
        self.inn = inn
        self.companyName = companyName
        self.fine = fine
        self.rowNumber = rowNumber
        self.director = director
        self.ogrn = ogrn
        self.email = email
    }
}

public enum RegistryField: String, CaseIterable, Sendable {
    case period, inn, companyName = "yl", fine, decision
    case director, ogrn, email

    static let optional: Set<RegistryField> = [.director, .ogrn, .email]

    /// Ключевые слова заголовка: подходит, если все слова одного из вариантов есть в заголовке.
    var anchors: [[String]] {
        switch self {
        case .period: return [["отчетный", "период"]]
        case .inn: return [["инн"]]
        case .companyName: return [["юл"]]
        case .fine: return [["штраф"]]
        case .decision: return [["решение"]]
        case .director: return [["директор"], ["руководитель"], ["гендир"], ["фио"]]
        case .ogrn: return [["огрн"]]
        case .email: return [["email"], ["e-mail"], ["почта"]]
        }
    }
}

public struct RegistryInspection: Sendable {
    public struct Sample: Sendable, Identifiable {
        public let id: Int
        public let companyName: String
        public let inn: String
        public let fine: Double
        public let director: String
    }

    public let sheetName: String
    public let totalRows: Int
    public let validRowsCount: Int
    public let totalFineSum: Double
    public let columnsFound: [RegistryField]
    public let hasDirector: Bool
    public let hasOgrn: Bool
    public let hasEmail: Bool
    public let samples: [Sample]
}

public enum Registry {
    static let preferredSheetName = "Для соп-я"

    static func normalize(_ text: String) -> String {
        // «ё» → «е», чтобы «Отчётный период» находился так же, как «Отчетный период».
        text.replacingOccurrences(of: "\u{00A0}", with: " ").trimmed.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
    }

    public static func headerMatches(_ header: String, _ options: [[String]]) -> Bool {
        let h = normalize(header)
        return options.contains { option in option.allSatisfy { h.contains($0) } }
    }

    static func columns(in sheet: Worksheet) -> [RegistryField: Int] {
        var mapping: [RegistryField: Int] = [:]
        if sheet.maxColumn > 0 {
            for column in 1...sheet.maxColumn {
                guard let value = sheet[1, column] else { continue }
                let header = value.text
                if normalize(header) == "гд" {
                    mapping[.director] = column
                    continue
                }
                for field in RegistryField.allCases where mapping[field] == nil {
                    // "Июль" contains "юл" and the period description can contain "штрафуем".
                    if field == .companyName && !normalize(header).split(whereSeparator: { !$0.isLetter }).contains("юл") {
                        continue
                    }
                    if field == .fine && headerMatches(header, RegistryField.period.anchors) { continue }
                    if headerMatches(header, field.anchors) {
                        mapping[field] = column
                        break
                    }
                }
            }
        }
        return mapping
    }

    private static func load(_ url: URL) throws
        -> (sheet: Worksheet, columns: Set<RegistryField>, records: [NoticeRecord]) {
        let workbook = try XLSXWorkbook(contentsOf: url)
        let name = workbook.sheetNames.first { $0 == preferredSheetName }
            ?? workbook.sheetNames.first { $0.lowercased().contains("соп") }
        guard let name else { throw ShtrafinatorError.sheetNotFound(available: workbook.sheetNames) }
        let sheet = try workbook.worksheet(named: name)
        let registryName = workbook.sheetNames.first { normalize($0) == "реестр" }
        return try read(sheet) {
            try registryName.map { try workbook.worksheet(named: $0) }
        }
    }

    private static let identity: Set<RegistryField> = [.period, .inn, .companyName]

    static func read(_ sheet: Worksheet, registry: () throws -> Worksheet?) throws
        -> (sheet: Worksheet, columns: Set<RegistryField>, records: [NoticeRecord]) {
        let mapping = columns(in: sheet)
        var available = Set(mapping.keys)
        let missing = identity.subtracting(available)
        var index: [String: [[RegistryField: CellValue]]] = [:]

        // Only borrow missing identity columns. The support sheet owns the decision and amount.
        if !missing.isEmpty, mapping[.ogrn] != nil, let source = try registry() {
            let lookup = columns(in: source)
            if let key = lookup[.ogrn], missing.isSubset(of: lookup.keys) {
                available.formUnion(missing)
                for (row, cells) in source.cells where row > 1 {
                    guard let id = cells[key]?.text.trimmed, !id.isEmpty else { continue }
                    var values: [RegistryField: CellValue] = [:]
                    for field in missing {
                        values[field] = lookup[field].flatMap { cells[$0] }
                    }
                    index[id, default: []].append(values)
                }
            }
        }
        let required = Set(RegistryField.allCases).subtracting(RegistryField.optional).subtracting(available)
        if !required.isEmpty { throw ShtrafinatorError.missingColumns(required.map(\.rawValue).sorted()) }

        func cell(_ row: Int, _ field: RegistryField) -> CellValue? {
            mapping[field].flatMap { sheet[row, $0] }
        }
        func optionalText(_ value: CellValue?) -> String? {
            guard let value else { return nil }
            let text = value.text.trimmed
            return text.isEmpty ? nil : text
        }

        guard sheet.maxRow >= 2 else { return (sheet, available, []) }
        var result: [NoticeRecord] = []
        for row in 2...sheet.maxRow {
            guard let decision = cell(row, .decision), decision.text.trimmed.lowercased() == "да" else { continue }

            var extra: [RegistryField: CellValue] = [:]
            if !missing.isEmpty {
                let id = cell(row, .ogrn)?.text.trimmed ?? ""
                guard let matches = index[id], matches.count == 1, let match = matches.first,
                      missing.allSatisfy({ match[$0]?.text.trimmed.isEmpty == false }) else {
                    throw ShtrafinatorError.invalidWorkbook(
                        "строка \(row) листа «\(sheet.name)» — проверь ОГРН. На листе «Реестр» нужна одна запись с этим номером и заполненными реквизитами."
                    )
                }
                extra = match
            }
            guard let periodCell = cell(row, .period) ?? extra[.period],
                  let innCell = cell(row, .inn) ?? extra[.inn],
                  let nameCell = cell(row, .companyName) ?? extra[.companyName],
                  let fineCell = cell(row, .fine)
            else { continue }

            result.append(NoticeRecord(
                period: DateParsing.coerce(periodCell),
                inn: innCell.text.trimmed,
                companyName: nameCell.text.trimmed,
                fine: NumberParsing.number(fineCell),
                rowNumber: row,
                director: optionalText(cell(row, .director)),
                ogrn: optionalText(cell(row, .ogrn)),
                email: optionalText(cell(row, .email))
            ))
        }
        return (sheet, available, result)
    }

    public static func readRecords(from url: URL) throws -> [NoticeRecord] {
        try load(url).records
    }

    /// Быстрый анализ файла для превью в интерфейсе.
    public static func inspect(_ url: URL) throws -> RegistryInspection {
        let (sheet, columns, records) = try load(url)
        return RegistryInspection(
            sheetName: sheet.name,
            totalRows: max(0, sheet.maxRow - 1),
            validRowsCount: records.count,
            totalFineSum: records.reduce(0) { $0 + ($1.fine ?? 0) },
            columnsFound: RegistryField.allCases.filter { columns.contains($0) },
            hasDirector: columns.contains(.director),
            hasOgrn: columns.contains(.ogrn),
            hasEmail: columns.contains(.email),
            samples: records.prefix(5).enumerated().map { index, record in
                .init(
                    id: index,
                    companyName: record.companyName,
                    inn: record.inn,
                    fine: record.fine ?? 0,
                    director: record.director ?? "—"
                )
            }
        )
    }
}
