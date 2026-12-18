import XCTest
@testable import ShtrafinatorCore

final class RegistryTests: XCTestCase {
    private let d2026_02_01 = TestSupport.date(2026, 2, 1)

    // MARK: - Заголовки

    func testHeaderMatchesRequiresAllWordsOfOneOption() {
        XCTAssertTrue(Registry.headerMatches("Отчетный период", [["отчетный", "период"]]))
        XCTAssertFalse(Registry.headerMatches("Период", [["отчетный", "период"]]))
    }

    func testHeaderMatchesAcceptsAnyOption() {
        XCTAssertTrue(Registry.headerMatches("директор", [["директор"], ["руководитель"]]))
        XCTAssertTrue(Registry.headerMatches("руководитель", [["директор"], ["руководитель"]]))
        XCTAssertFalse(Registry.headerMatches("менеджер", [["директор"], ["руководитель"]]))
    }

    func testHeaderMatchTreatsYoAsYe() {
        // «Отчётный» с ё раньше не находился — теперь совпадает с «Отчетный»
        XCTAssertTrue(Registry.headerMatches("Отчётный период", [["отчетный", "период"]]))
    }

    func testDoNotMistakeJulyForCompanyOrPeriodForFine() {
        let sheet = Worksheet(name: "Для соп-я", cells: [
            1: [1: .string("ГД"), 2: .string("% фрода от оборота июль"),
                3: .string("Отчетный период (= штрафуем за показатели этого месяца)"),
                4: .string("Штраф 5% от оборота"), 5: .string("ФИО менеджера")],
        ], maxRow: 1, maxColumn: 5)
        let columns = Registry.columns(in: sheet)
        XCTAssertNil(columns[.companyName])
        XCTAssertEqual(columns[.director], 1)
        XCTAssertEqual(columns[.period], 3)
        XCTAssertEqual(columns[.fine], 4)
    }

    private var support: Worksheet {
        Worksheet(name: "Для соп-я", cells: [
            1: [1: .string(" ГД "), 2: .string("Решение (да/нет)"), 3: .string("Штраф"),
                4: .string("ОГРН"), 5: .string("Почта владельца ЛК")],
            2: [1: .string("Иванов Иван Иванович"), 2: .string(" ДА "), 3: .number(800),
                4: .number(1027700123456), 5: .string("test@example.com")],
            3: [2: .string("нет"), 3: .number(500)],
        ], maxRow: 3, maxColumn: 5)
    }

    private var registry: Worksheet {
        Worksheet(name: "Реестр", cells: [
            1: [1: .string("ОГРН"), 2: .string("ЮЛ"), 3: .string("ИНН"), 4: .string("Отчётный период"),
                5: .string("Решение"), 6: .string("Штраф"), 7: .string("ГД")],
            2: [1: .number(999), 2: .string("ООО Другая")],
            3: [1: .string("1027700123456"), 2: .string("ООО Тест"), 3: .string("0123456789"),
                4: .string("01.08.2026"), 5: .string("нет"), 6: .number(9999), 7: .string("Другой")],
        ], maxRow: 3, maxColumn: 7)
    }

    func testSupportOwnsDecisionsAndFinesWithoutFraudColumns() throws {
        let data = try Registry.read(support) { registry }
        XCTAssertEqual(data.records, [NoticeRecord(
            period: TestSupport.date(2026, 8, 1), inn: "0123456789", companyName: "ООО Тест", fine: 800,
            rowNumber: 2, director: "Иванов Иван Иванович", ogrn: "1027700123456", email: "test@example.com"
        )])
    }

    func testIncompleteOrAmbiguousLookupStopsGeneration() {
        var source = registry
        source.cells[2] = source.cells[3]
        XCTAssertThrowsError(try Registry.read(support) { source })
        source.cells[2] = nil
        source.cells[3]?[3] = nil
        XCTAssertThrowsError(try Registry.read(support) { source })
        source.cells[3] = nil
        XCTAssertThrowsError(try Registry.read(support) { source })
    }

    func testFullSupportSheetDoesNotConsultRegistry() throws {
        var sheet = registry
        sheet.cells[3]?[5] = .string("да")
        let data = try Registry.read(sheet) {
            XCTFail("Unexpected lookup")
            return nil
        }
        XCTAssertEqual(data.records.first?.fine, 9999)
    }

    // MARK: - Даты

    func testCoerceDateFromCellValues() {
        // настоящая дата проходит как есть
        XCTAssertEqual(DateParsing.coerce(.date(d2026_02_01)), d2026_02_01)
        // Excel-серийник (1900 date system)
        XCTAssertEqual(DateParsing.coerce(.number(46054)), d2026_02_01)
        // текстовые форматы
        XCTAssertEqual(DateParsing.coerce(.string("2026-02-01")), d2026_02_01)
        XCTAssertEqual(DateParsing.coerce(.string("01.02.2026")), d2026_02_01)
    }

    func testCoerceDateUnrecognisedIsNilNotCrash() {
        XCTAssertNil(DateParsing.coerce(.string("февраль 2026")))
        XCTAssertNil(DateParsing.coerce(nil))
        XCTAssertNil(DateParsing.coerce(.bool(true)))
        XCTAssertNil(DateParsing.coerce(.string("2026-02-30")))
    }

    // MARK: - Чтение реестра

    func testReadsOptionalColumns() throws {
        let records = try Registry.readRecords(from: TestSupport.fixture("optional_columns.xlsx"))
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.companyName, "ООО Тест")
        XCTAssertEqual(record.director, "Иванов Иван Иванович")
        XCTAssertEqual(record.ogrn, "1027700123456")
        XCTAssertEqual(record.email, "test@test.ru")
        XCTAssertEqual(record.period, d2026_02_01)
        XCTAssertEqual(record.inn, "1234567890")
        XCTAssertEqual(record.fine, 5000)
    }

    func testMissingOptionalColumnsGiveNil() throws {
        let records = try Registry.readRecords(from: TestSupport.fixture("missing_optional.xlsx"))
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.companyName, "ООО Тест")
        XCTAssertNil(record.director)
        XCTAssertNil(record.ogrn)
        XCTAssertNil(record.email)
    }

    func testTextualPeriodParsedAndUnknownPeriodSkipped() throws {
        // «неизвестно» — не дата, но строка не теряется (период nil)
        let records = try Registry.readRecords(from: TestSupport.fixture("textual_period.xlsx"))
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].period, d2026_02_01)
        XCTAssertNil(records[1].period)
        XCTAssertEqual(records[1].companyName, "ООО Тест2")
    }

    func testMixedWorkbookPicksSheetBySubstringAndFiltersRows() throws {
        let records = try Registry.readRecords(from: TestSupport.fixture("mixed.xlsx"))
        // «Пропуск» (нет) отброшена; «Без периода» с пустой датой пропущена целиком
        XCTAssertEqual(records.map(\.companyName), ["ИП Смирнов Алексей Викторович", "ООО «Текстовый штраф»"])

        let ip = records[0]
        XCTAssertEqual(ip.period, d2026_02_01)
        XCTAssertEqual(ip.inn, "7701234567")
        XCTAssertEqual(ip.fine, 243322)
        XCTAssertEqual(ip.rowNumber, 2)

        // Text amounts can contain spaces.
        let text = records[1]
        XCTAssertEqual(text.period, CalendarDate(year: 2026, month: 4, day: 1))
        XCTAssertEqual(text.inn, "502409876543")
        XCTAssertEqual(text.fine, 30000)
    }

    func testUnreadableFineIsNilNotFatal() throws {
        let records = try Registry.readRecords(from: TestSupport.fixture("unreadable_fine.xlsx"))
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].fine, 5000)
        XCTAssertNil(records[1].fine)
        XCTAssertEqual(records[1].companyName, "ООО Плохая")
    }

    func testMissingRequiredColumnsThrowWithFieldNames() throws {
        XCTAssertThrowsError(try Registry.readRecords(from: TestSupport.fixture("missing_columns.xlsx"))) { error in
            guard case ShtrafinatorError.missingColumns(let fields) = error else {
                return XCTFail("неожиданная ошибка: \(error)")
            }
            XCTAssertTrue(fields.contains("decision"))
            XCTAssertTrue(fields.contains("fine"))
            XCTAssertFalse(fields.contains("period"))
            XCTAssertFalse(fields.contains("inn"))
        }
    }

    func testNoMatchingSheetThrowsWithAvailableNames() throws {
        XCTAssertThrowsError(try Registry.readRecords(from: TestSupport.fixture("no_sheet.xlsx"))) { error in
            XCTAssertEqual(
                error as? ShtrafinatorError,
                ShtrafinatorError.sheetNotFound(available: ["Лист1", "Итоги"])
            )
        }
    }

    // MARK: - Инспекция

    func testInspectSummarisesRegistry() throws {
        let meta = try Registry.inspect(TestSupport.fixture("inspect.xlsx"))
        XCTAssertEqual(meta.sheetName, "Для соп-я")
        XCTAssertEqual(meta.totalRows, 2)
        XCTAssertEqual(meta.validRowsCount, 1)
        XCTAssertEqual(meta.totalFineSum, 5000.0)
        XCTAssertTrue(meta.hasDirector)
        XCTAssertTrue(meta.hasOgrn)
        XCTAssertTrue(meta.hasEmail)
        XCTAssertEqual(meta.samples.count, 1)
        XCTAssertEqual(meta.samples.first?.companyName, "ООО Альфа")
    }
}
