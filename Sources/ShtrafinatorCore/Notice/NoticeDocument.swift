import Foundation

/// Заполнение шаблона уведомления данными одной строки реестра.
public struct NoticeTemplate: Sendable {
    let data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(contentsOf url: URL) throws {
        guard let data = try? Data(contentsOf: url) else { throw ShtrafinatorError.templateUnavailable }
        self.data = data
    }

    static let placeholderSignatory = "[Подписант не указан]"
    static let placeholderDirector = "[Руководитель не указан]"

    /// Руководитель в дательном падеже и признак того, что его пришлось заменить заглушкой.
    public static func director(for record: NoticeRecord) -> (name: String, missing: Bool) {
        if let explicit = record.director?.trimmed, !explicit.isEmpty {
            return (RussianText.declineToDative(explicit), false)
        }
        let name = record.companyName.trimmed
        if name.uppercased().hasPrefix("ИП ") {
            return (RussianText.declineToDative(String(name.dropFirst(3)).trimmed), false)
        }
        return (placeholderDirector, true)
    }

    // The supplied template leaves 1450 twips before the signature. Reserve space for wrapped lines.
    public static func signatureSpacing(for record: NoticeRecord) -> Int {
        let director = director(for: record).name
        let name = isEntrepreneur(record) ? "" : record.companyName
        let words = (try? RussianText.fineFields(record.fine ?? 0).words) ?? ""
        let lines = [name, director, record.email ?? ""].reduce(0) {
            $0 + max(0, $1.count - 1) / 28
        }
        return max(100, 1450 - (lines + max(0, words.count - 45) / 65) * 320)
    }

    private static func isEntrepreneur(_ record: NoticeRecord) -> Bool {
        record.companyName.trimmed.uppercased().hasPrefix("ИП ") || record.ogrn?.count == 15
    }

    /// Готовый .docx и список замечаний (что пришлось заменить заглушками).
    public func fill(_ record: NoticeRecord, letterDate: CalendarDate, signatory: String = "") throws -> (data: Data, warnings: [String]) {
        var warnings: [String] = []

        let signatoryText: String
        if signatory.trimmed.isEmpty {
            signatoryText = Self.placeholderSignatory
            warnings.append("Подписант не указан")
        } else {
            signatoryText = signatory.trimmed
        }

        let (director, directorMissing) = Self.director(for: record)
        if directorMissing { warnings.append("Руководитель не указан") }

        let periodText: String
        if let period = record.period {
            periodText = RussianText.formatPeriod(period)
        } else {
            periodText = "[Период не указан]"
            warnings.append("Период не распознан")
        }

        guard let fineValue = record.fine else { throw ShtrafinatorError.fineMissing }
        let fine = try RussianText.fineFields(fineValue)

        let ogrnText: String
        if let ogrn = record.ogrn, !ogrn.isEmpty {
            ogrnText = ogrn
        } else {
            ogrnText = "[ОГРН не указан]"
            warnings.append("ОГРН не указан")
        }

        let emailText: String
        if let email = record.email, !email.isEmpty {
            emailText = email
        } else {
            emailText = "[Email не указан]"
            warnings.append("Email не указан")
        }

        var package = try ZipPackage(data: data)
        guard let documentData = package["word/document.xml"] else { throw ShtrafinatorError.templateUnavailable }
        let document = try XMLDocument.parseOOXMLPreservingSpaces(documentData)
        guard let root = document.rootElement() else { throw ShtrafinatorError.templateUnavailable }

        let ip = Self.isEntrepreneur(record)
        var fields = [
            "letter_no": "б/н", "letter_date": RussianText.formatLetterDate(letterDate),
            "payee": ip ? "ИП \(director)" : director,
            "reg_type": ip ? "ОГРНИП" : "ОГРН", "reg_id": ogrnText, "inn": record.inn,
            "email": emailText, "merchant_name": record.companyName, "month": periodText,
            "threshold_basis": "в общей сумме", "rub": fine.digits, "rub_text": fine.words,
            "kop": "00", "sig": signatoryText,
        ]
        for control in root.descendants(named: "sdt") {
            guard let tag = control.firstChild(named: "sdtPr")?.firstChild(named: "tag")?.attributeValue("val"),
                  let value = fields.removeValue(forKey: tag),
                  let content = control.firstChild(named: "sdtContent"),
                  let run = content.firstChild(named: "r"), let text = run.firstChild(named: "t"),
                  let parent = control.parent as? XMLElement, let position = control.indexInParent else {
                throw ShtrafinatorError.invalidTemplate
            }

            // Word can split a placeholder across several runs. Keep the first run's typography.
            text.stringValue = value
            if tag == "payee" && !ip {
                run.addChild(XMLElement.wordElement("br"))
                let company = XMLElement.wordElement("t")
                company.stringValue = record.companyName
                run.addChild(company)
            }
            if tag == "threshold_basis" {
                // Keep the template's dropdown so the operator can change the basis in Word.
                continue
            }
            run.detach()
            parent.insertChild(run, at: position)
            parent.removeChild(at: position + 1)
        }
        guard fields.isEmpty else { throw ShtrafinatorError.invalidTemplate }

        Self.applySignatureSpacing(root: root, spacing: Self.signatureSpacing(for: record))
        package["word/document.xml"] = document.ooxmlDataRestoringSpaces()

        if let settingsData = package["word/settings.xml"],
           let settings = try? XMLDocument.parseOOXMLPreservingSpaces(settingsData),
           let settingsRoot = settings.rootElement() {
            for protection in settingsRoot.childElements(named: "documentProtection") {
                if let position = protection.indexInParent { settingsRoot.removeChild(at: position) }
            }
            package["word/settings.xml"] = settings.ooxmlDataRestoringSpaces()
        }

        return (try package.serialized(), warnings)
    }

    /// Элементы `w:pPr`, которые по схеме идут после `w:spacing`.
    private static let afterSpacing: Set<String> = [
        "ind", "contextualSpacing", "mirrorIndents", "suppressOverlap", "jc", "textDirection",
        "textAlignment", "textboxTightWrap", "outlineLvl", "divId", "cnfStyle", "rPr", "sectPr", "pPrChange",
    ]

    /// Ставит `w:spacing w:after` абзацу перед таблицей подписи. В шаблоне `spacing` стоял
    /// после `rPr`, что нарушает порядок схемы, — здесь он переносится на правильное место.
    static func applySignatureSpacing(root: XMLElement, spacing: Int) {
        guard let body = root.firstChild(named: "body") else { return }
        let elements = body.childElements
        guard let signatureTable = elements.last(where: { $0.bareName == "tbl" }),
              let tableIndex = elements.firstIndex(where: { $0 === signatureTable }),
              tableIndex > 0
        else { return }
        let paragraph = elements[tableIndex - 1]
        guard paragraph.bareName == "p" else { return }

        let pPr: XMLElement
        if let existing = paragraph.firstChild(named: "pPr") {
            pPr = existing
        } else {
            pPr = XMLElement.wordElement("pPr")
            paragraph.insertChild(pPr, at: 0)
        }

        let spacingElement: XMLElement
        if let existing = pPr.firstChild(named: "spacing"), let position = existing.indexInParent {
            pPr.removeChild(at: position)
            spacingElement = existing
        } else {
            spacingElement = XMLElement.wordElement("spacing")
        }
        spacingElement.setWordAttribute("after", String(spacing))

        let children = pPr.children ?? []
        let insertAt = children.firstIndex { ($0 as? XMLElement).map { afterSpacing.contains($0.bareName) } ?? false }
            ?? children.count
        pPr.insertChild(spacingElement, at: insertAt)
    }
}
