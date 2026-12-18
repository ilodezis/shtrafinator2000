import Foundation
import XCTest
@testable import ShtrafinatorCore

/// Reference values for number spelling, matching and the complete notice.
final class GoldenParityTests: XCTestCase {
    private static func load() throws -> [String: Any] {
        let url = try TestSupport.fixture("golden.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(object as? [String: Any])
    }

    private static func section(_ name: String) throws -> Any {
        try XCTUnwrap(try load()[name], "в golden.json нет раздела \(name)")
    }

    private static func parseISODate(_ text: String) throws -> CalendarDate {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        XCTAssertEqual(parts.count, 3, "дата \(text)")
        return try XCTUnwrap(CalendarDate(year: parts[0], month: parts[1], day: parts[2]))
    }

    // MARK: - Суммы прописью

    func testRublesMatchPython() throws {
        let table = try XCTUnwrap(try Self.section("rubles") as? [String: String])
        XCTAssertGreaterThan(table.count, 20)
        for (key, expected) in table {
            let amount = try XCTUnwrap(Int64(key), "ключ \(key)")
            XCTAssertEqual(try RussianText.rublesInWords(amount), expected, "сумма \(amount)")
        }
    }

    // MARK: - Нечёткое сходство

    func testSequenceRatioMatchesDifflib() throws {
        let triples = try XCTUnwrap(try Self.section("ratio") as? [[Any]])
        XCTAssertGreaterThan(triples.count, 3)
        for triple in triples {
            let a = try XCTUnwrap(triple[0] as? String)
            let b = try XCTUnwrap(triple[1] as? String)
            let expected = try XCTUnwrap(triple[2] as? Double)
            XCTAssertEqual(SequenceMatcher(a, b).ratio, expected, accuracy: 1e-12, "ratio(\(a.prefix(20)), \(b.prefix(20)))")
        }
    }

    // MARK: - Сопоставление с кандидатами

    func testBestCandidateMatchesPython() throws {
        let cases = try XCTUnwrap(try Self.section("match") as? [[Any]])
        XCTAssertGreaterThan(cases.count, 3)
        for item in cases {
            let extracted = try XCTUnwrap(item[0] as? String)
            let candidates = try XCTUnwrap(item[1] as? [String])
            let expected = item[2] as? String // null в JSON → nil
            XCTAssertEqual(
                CompanyRecognition.bestCandidate(for: extracted, among: candidates), expected,
                "извлечено «\(extracted)»"
            )
        }
    }

    // MARK: - Готовый документ

    func testFilledNoticeMatchesTemplate() throws {
        let golden = try XCTUnwrap(try Self.section("document") as? [String: Any])
        let recordDict = try XCTUnwrap(golden["record"] as? [String: Any])

        let record = NoticeRecord(
            period: try Self.parseISODate(try XCTUnwrap(recordDict["period"] as? String)),
            inn: try XCTUnwrap(recordDict["inn"] as? String),
            companyName: try XCTUnwrap(recordDict["yl"] as? String),
            fine: try XCTUnwrap(recordDict["fine"] as? Double),
            director: recordDict["director"] as? String,
            ogrn: recordDict["ogrn"] as? String,
            email: recordDict["email"] as? String
        )
        let letterDate = try Self.parseISODate(try XCTUnwrap(golden["letter_date"] as? String))
        let template = NoticeTemplate(data: try TestSupport.templateData())

        let (docx, warnings) = try template.fill(
            record, letterDate: letterDate, signatory: try XCTUnwrap(golden["signatory"] as? String)
        )

        XCTAssertEqual(try TestSupport.documentText(docx), try XCTUnwrap(golden["text"] as? String))
        XCTAssertEqual(warnings, try XCTUnwrap(golden["warnings"] as? [String]))
    }
}
