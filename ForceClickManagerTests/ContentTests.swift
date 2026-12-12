import XCTest

final class ContentClassifierTests: XCTestCase {
    private func classify(_ word: String, in ctx: String) -> DetectedContent {
        let r = (ctx as NSString).range(of: word)
        return ContentClassifier.classify(text: word, context: ctx, range: r)
    }

    func testMoneyPrefixAndSuffix() {
        XCTAssertEqual(classify("49", in: "The plan costs $49 per month"), .money(amount: 49, currency: "USD", text: "$49"))
        XCTAssertEqual(classify("200", in: "Цена 1 200 руб. за штуку"), .money(amount: 1200, currency: "RUB", text: "1 200 руб."))
        XCTAssertEqual(classify("1.200,50", in: "Итого €1.200,50 с НДС"), .money(amount: 1200.5, currency: "EUR", text: "€1.200,50"))
        if case .money(let a, let c, _) = classify("5k", in: "raised 5k EUR last week") {
            XCTAssertEqual(a, 5000); XCTAssertEqual(c, "EUR")
        } else { XCTFail("5k EUR") }
        if case .money(let a, let c, _) = classify("3", in: "оборот 3 млн долларов") {
            XCTAssertEqual(a, 3_000_000); XCTAssertEqual(c, "USD")
        } else { XCTFail("3 млн долларов") }
    }

    func testMeasurement() {
        XCTAssertEqual(classify("72", in: "It is 72°F outside"), .measurement(value: 72, unit: "F", text: "72°F"))
        XCTAssertEqual(classify("5", in: "I ran 5 miles today"), .measurement(value: 5, unit: "mi", text: "5 miles"))
        XCTAssertEqual(UnitsConverter.convert(value: 72, unit: "F"), ["72 °F = 22,2 °C"])
        XCTAssertEqual(UnitsConverter.convert(value: 5, unit: "mi"), ["5 mi = 8,05 км"])
        XCTAssertEqual(UnitsConverter.convert(value: 10, unit: "lb"), ["10 lb = 4,54 кг"])
    }

    func testYearIsNotGrams() {
        XCTAssertEqual(classify("1999", in: "Это было в 1999 г. в Москве"), .plain)
    }

    func testLinks() {
        if case .link(let u) = classify("example", in: "see https://example.com/page now") {
            XCTAssertEqual(u.host, "example.com")
        } else { XCTFail("link") }
        XCTAssertEqual(ContentClassifier.classify(text: "Каталог", linkURL: URL(string: "https://ya.ru/catalog")),
                       .link(URL(string: "https://ya.ru/catalog")!))
        XCTAssertEqual(ContentClassifier.classify(text: "x", linkURL: URL(string: "mailto:a@b.ru")), .email("a@b.ru"))
    }

    func testEmailAndPhone() {
        if case .email(let e) = classify("hello", in: "Пишите на hello@example.com в любое время") {
            XCTAssertEqual(e, "hello@example.com")
        } else { XCTFail("email") }
        if case .phone = classify("495", in: "Звоните +7 (495) 123-45-67 с 9 до 18") {} else { XCTFail("phone") }
    }

    func testDate() {
        if case .date(_, _, let hasTime, _) = classify("15:00", in: "Встреча 12.03.2027 в 15:00 в офисе") {
            XCTAssertTrue(hasTime)
        } else { XCTFail("date") }
        XCTAssertFalse(ContentClassifier.isMeaningfulDate("2026"))
        XCTAssertFalse(ContentClassifier.isMeaningfulDate("12"))
    }

    func testPlainWords() {
        XCTAssertEqual(classify("serendipity", in: "What a serendipity this is"), .plain)
        XCTAssertEqual(classify("стартапов", in: "Каталог стартапов с проверенной выручкой"), .plain)
    }

    func testSelectionMustBeMostlyTheEntity() {
        // Длинное выделение с датой внутри — это не «дата», а текст для объяснения.
        let long = "Мы обсудили планы на квартал и договорились созвониться 12.03.2027 в 15:00, а потом подготовить отчёт для инвесторов."
        XCTAssertEqual(ContentClassifier.classify(text: long), .plain)
        if case .money = ContentClassifier.classify(text: "$1,250") {} else { XCTFail("selected money") }
    }

    func testParseNumber() {
        XCTAssertEqual(ContentClassifier.parseNumber("1 200"), 1200)
        XCTAssertEqual(ContentClassifier.parseNumber("1,200.50"), 1200.5)
        XCTAssertEqual(ContentClassifier.parseNumber("1.200,50"), 1200.5)
        XCTAssertEqual(ContentClassifier.parseNumber("3,5"), 3.5)
        XCTAssertEqual(ContentClassifier.parseNumber("1,250"), 1250)
        XCTAssertEqual(ContentClassifier.parseNumber("0,75"), 0.75)
        XCTAssertEqual(ContentClassifier.parseNumber("1\u{00A0}000\u{00A0}000"), 1_000_000)
    }

    func testCurrencyRates() {
        let json = #"{"Date":"2026-12-12T11:30:00+03:00","Valute":{"USD":{"Nominal":1,"Value":90.5},"EUR":{"Nominal":1,"Value":100.0},"JPY":{"Nominal":100,"Value":60.0}}}"#
        let parsed = CurrencyRates.parse(Data(json.utf8))
        XCTAssertEqual(parsed?.date, "2026-12-12")
        XCTAssertEqual(parsed?.rates["JPY"], 0.6)
        let usd = CurrencyRates.lines(amount: 49, currency: "USD", rates: parsed!.rates)
        XCTAssertEqual(usd.count, 1)
        XCTAssertTrue(usd[0].hasPrefix("49 USD ≈ "))
        XCTAssertTrue(["4434", "4435"].contains(usd[0].components(separatedBy: "≈")[1].filter(\.isNumber)))
        XCTAssertEqual(CurrencyRates.lines(amount: 1000, currency: "RUB", rates: parsed!.rates).count, 2)
    }

    func testICS() {
        let d = Date(timeIntervalSince1970: 1_800_000_000)
        let ics = ICSBuilder.event(start: d, allDay: false, title: "Встреча, важно; да", now: d)
        XCTAssertTrue(ics.contains("BEGIN:VEVENT"))
        XCTAssertTrue(ics.contains("DTSTART:20270115T080000Z"))
        XCTAssertTrue(ics.contains("SUMMARY:Встреча\\, важно\\; да"))
    }

    func testMapLinks() {
        XCTAssertEqual(MapLinks.yandex("Тверская 7")?.absoluteString,
                       "https://yandex.ru/maps/?text=%D0%A2%D0%B2%D0%B5%D1%80%D1%81%D0%BA%D0%B0%D1%8F%207")
        XCTAssertEqual(MapLinks.google("R&D Center")?.absoluteString,
                       "https://www.google.com/maps/search/?api=1&query=R%26D%20Center")
    }
}
