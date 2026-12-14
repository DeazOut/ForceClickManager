import XCTest

final class ContentClassifierTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loc.override = "ru"
        UnitsConverter.imperialOverride = false
    }

    override func tearDown() {
        Loc.override = nil
        UnitsConverter.imperialOverride = nil
        super.tearDown()
    }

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
        XCTAssertEqual(UnitsConverter.convert(value: 72, unit: "F").first, "72 °F = 22,2 °C")
        XCTAssertEqual(UnitsConverter.convert(value: 5, unit: "mi").first, "5 mi = 8,05 км")
        XCTAssertEqual(UnitsConverter.convert(value: 10, unit: "lb").first, "10 lb = 4,54 кг")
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
        let usd = CurrencyRates.lines(amount: 49, currency: "USD", rates: parsed!.rates, home: "RUB").map(plainSpaces)
        XCTAssertEqual(usd.count, 3) // ₽, € и ¥ (фунта и юаня в этих тестовых курсах нет)
        XCTAssertTrue(usd[0].hasPrefix("49 $ ≈ "))
        XCTAssertTrue(usd[0].hasSuffix("₽"))
        XCTAssertTrue(["4434", "4435"].contains(usd[0].components(separatedBy: "≈")[1].filter(\.isNumber)))
        XCTAssertEqual(CurrencyRates.lines(amount: 1000, currency: "RUB", rates: parsed!.rates, home: "RUB").count, 3)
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

    // MARK: - Фрагмент целиком

    private func detect(_ word: String, in ctx: String) -> Detection {
        let r = (ctx as NSString).range(of: word)
        return ContentClassifier.detect(text: word, context: ctx, range: r)
    }

    private func plainSpaces(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private func sub(_ ctx: String, _ r: NSRange?) -> String? {
        r.map { (ctx as NSString).substring(with: $0) }
    }

    func testDetectionRangeCoversWholeEntity() {
        let money = "Цена 1 200 руб. за штуку"
        XCTAssertEqual(sub(money, detect("200", in: money).range), "1 200 руб.")
        let miles = "I ran 5 miles today"
        XCTAssertEqual(sub(miles, detect("miles", in: miles).range), "5 miles")
        let date = "Встреча 12 декабря 2026 г. в офисе"
        let d = detect("декабря", in: date)
        if case .date(_, _, let hasTime, _) = d.content { XCTAssertFalse(hasTime) } else { XCTFail("date: \(d.content)") }
        XCTAssertEqual(sub(date, d.range), "12 декабря 2026 г.")
    }

    func testRussianAddressWithAdjective() {
        let ctx = "Большая Пироговская улица, 27"
        for word in ["Большая", "Пироговская", "27"] {
            let d = detect(word, in: ctx)
            XCTAssertEqual(d.content, .address("Большая Пироговская улица, 27"), word)
            XCTAssertEqual(sub(ctx, d.range), "Большая Пироговская улица, 27", word)
        }
        let other = "Офис: Москва, ул. Ленина, д. 5 к2, вход со двора"
        XCTAssertEqual(detect("Ленина", in: other).content, .address("Москва, ул. Ленина, д. 5 к2"))
        XCTAssertEqual(detect("Ленинский", in: "Ленинский проспект, 32А").content, .address("Ленинский проспект, 32А"))
        // Без номера дома и просто слова — не адрес.
        XCTAssertEqual(detect("улица", in: "Эта улица очень тихая"), Detection(content: .plain, range: nil))
    }

    func testTransliteratedRussianAddress() {
        let ctx = "Bol'shaya Pirogovskaya Ulitsa, 27стр1, Moscow, 119435"
        for word in ["Bol'shaya", "Pirogovskaya", "Ulitsa", "27стр1", "Moscow", "119435"] {
            let d = detect(word, in: ctx)
            XCTAssertEqual(d.content, .address(ctx), word)
            XCTAssertEqual(sub(ctx, d.range), ctx, word)
        }
        XCTAssertEqual(detect("Tverskaya", in: "Office: ulitsa Tverskaya, 7, Moskva").content, .address("ulitsa Tverskaya, 7, Moskva"))
        XCTAssertEqual(detect("Leninskiy", in: "Leninskiy Prospekt, 32A k2").content, .address("Leninskiy Prospekt, 32A k2"))
        XCTAssertEqual(detect("Sivtsev", in: "per. Sivtsev Vrazhek, 5 str. 1").content, .address("per. Sivtsev Vrazhek, 5 str. 1"))
        // Кириллица с городом и индексом — подсвечиваем целиком.
        XCTAssertEqual(detect("Тверская", in: "ул. Тверская, 7, Москва, 125009").content, .address("ул. Тверская, 7, Москва, 125009"))
        // Без номера дома — не адрес.
        XCTAssertEqual(detect("Ulitsa", in: "Pirogovskaya Ulitsa is a quiet street").content, .plain)
    }

    func testPressureSpeedAndMoreUnits() {
        let ctx = "3,6 бар — это давление 360 кПа (или 0,36 МПа)."
        XCTAssertEqual(detect("360", in: ctx).content, .measurement(value: 360, unit: "kPa", text: "360 кПа"))
        XCTAssertEqual(detect("кПа", in: ctx).content, .measurement(value: 360, unit: "kPa", text: "360 кПа"))
        XCTAssertEqual(classify("3", in: ctx), .measurement(value: 3.6, unit: "bar", text: "3,6 бар"))
        XCTAssertEqual(classify("МПа", in: ctx), .measurement(value: 0.36, unit: "MPa", text: "0,36 МПа"))
        let kpa = UnitsConverter.convert(value: 360, unit: "kPa").map(plainSpaces)
        XCTAssertTrue(kpa.contains("360 кПа = 3,6 бар"), "\(kpa)")
        XCTAssertTrue(kpa.contains { $0.hasSuffix("psi") })
        XCTAssertTrue(kpa.contains { $0.hasSuffix("атм") })
        XCTAssertFalse(kpa.contains { $0.hasSuffix(" Па") }) // 360 000 Па — слишком крупно, не показываем
        XCTAssertLessThanOrEqual(kpa.count, 6)

        XCTAssertEqual(classify("60", in: "ехал 60 км/ч по городу"), .measurement(value: 60, unit: "km/h", text: "60 км/ч"))
        let kmh = UnitsConverter.convert(value: 60, unit: "km/h")
        XCTAssertEqual(kmh.first, "60 км/ч = 16,7 м/с")
        XCTAssertTrue(kmh.contains("60 км/ч = 37,3 mph"))
        XCTAssertEqual(classify("120", in: "давление 120 мм рт. ст. в норме"), .measurement(value: 120, unit: "mmHg", text: "120 мм рт. ст."))
        XCTAssertEqual(classify("150", in: "двигатель 150 л.с. и полный привод"), .measurement(value: 150, unit: "ps", text: "150 л.с."))
        XCTAssertEqual(classify("6", in: "участок 6 соток у леса"), .measurement(value: 6, unit: "ar", text: "6 соток"))
        XCTAssertEqual(classify("1", in: "трасса 1 200 км до моря"), .measurement(value: 1200, unit: "km", text: "1 200 км"))
        XCTAssertEqual(UnitsConverter.convert(value: 0, unit: "C"), ["0 °C = 32 °F", "0 °C = 273 K"])
        // Не единицы: «3 млн» — деньги или число, «в 5 минут» — не метры.
        XCTAssertEqual(classify("5", in: "осталось 5 мест в зале"), .plain)
    }

    func testCurrencyToAllMajors() {
        let rates: [String: Double] = ["RUB": 1, "USD": 80, "EUR": 90, "GBP": 100, "CNY": 11]
        let usd = CurrencyRates.lines(amount: 100, currency: "USD", rates: rates, home: "RUB").map(plainSpaces)
        XCTAssertEqual(usd.count, 4)
        XCTAssertTrue(usd[0].hasSuffix("8 000 ₽"), "\(usd)")
        XCTAssertTrue(usd[1].hasSuffix("88,9 €"), "\(usd)")
        XCTAssertTrue(usd[2].hasSuffix("80 £"), "\(usd)")
        XCTAssertTrue(usd[3].contains("727"), "\(usd)")
        XCTAssertEqual(CurrencyRates.lines(amount: 1000, currency: "RUB", rates: rates, home: "RUB").count, 4)
        XCTAssertEqual(CurrencyRates.lines(amount: 10, currency: "KZT", rates: rates, home: "RUB"), [])
        XCTAssertEqual(CurrencyRates.lines(amount: 10, currency: "KZT", rates: rates.merging(["KZT": 0.16]) { a, _ in a }, home: "RUB").count, 5)
        // Американцу первой — его валюта.
        let eur = CurrencyRates.lines(amount: 10, currency: "EUR", rates: rates, home: "USD")
        XCTAssertTrue(eur[0].contains("$"), "\(eur)")
    }

    func testRelativeDateWithoutTime() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 21, minute: 44))!
        let noon = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 12))!
        XCTAssertEqual(DateText.relative(noon, hasTime: false, now: now, calendar: cal), "сегодня")
        let in3 = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        XCTAssertEqual(DateText.relative(in3, hasTime: false, now: now, calendar: cal), "через 3 дня")
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12))!
        XCTAssertEqual(DateText.relative(tomorrow, hasTime: false, now: now, calendar: cal), "завтра")
    }

    // MARK: - Переносы строк

    func testAddressWithSlashBuildingAndLineBreak() {
        let ctx = "Большой Саввинский переулок, 16/14с7"
        XCTAssertEqual(detect("Саввинский", in: ctx).content, .address("Большой Саввинский переулок, 16/14с7"))
        let wrapped = "Большой Саввинский переулок,\n16/14с7"
        let d = detect("16", in: wrapped)
        XCTAssertEqual(sub(wrapped, d.range), wrapped)
        XCTAssertEqual(d.content, .address("Большой Саввинский переулок, 16/14с7"))
        if case .address(let a) = detect("Тверская", in: "Тверская улица, 12 стр. 3, офис 5").content {
            XCTAssertTrue(a.hasPrefix("Тверская улица, 12 стр. 3"), a)
        } else { XCTFail("Тверская") }
        // «27 с 9 до 18» — «с 9» не строение.
        if case .address(let a) = detect("Ленина", in: "ул. Ленина, 27 с 9 до 18").content {
            XCTAssertTrue(a.hasPrefix("ул. Ленина, 27"), a)
            XCTAssertFalse(a.contains("с 9"), a)
        } else { XCTFail("Ленина") }
    }

    func testMoneyAndUnitsAcrossLineBreak() {
        let ctx = "Стоимость 1200\nевро за курс"
        XCTAssertEqual(detect("1200", in: ctx).content, .money(amount: 1200, currency: "EUR", text: "1200 евро"))
        XCTAssertEqual(detect("евро", in: ctx).content, .money(amount: 1200, currency: "EUR", text: "1200 евро"))
        XCTAssertEqual(classify("360", in: "давление 360\nкПа"), .measurement(value: 360, unit: "kPa", text: "360 кПа"))
    }

    func testLineGrouping() {
        // Три слова на первой строке и два на второй (координаты AX, ось Y вниз).
        let rects = [
            CGRect(x: 100, y: 10, width: 60, height: 20), CGRect(x: 165, y: 10, width: 80, height: 20),
            CGRect(x: 250, y: 11, width: 70, height: 19),
            CGRect(x: 10, y: 40, width: 40, height: 20), CGRect(x: 55, y: 40, width: 30, height: 20),
        ]
        let lines = LineGrouping.lines(rects)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0], CGRect(x: 100, y: 10, width: 220, height: 20))
        XCTAssertEqual(lines[1], CGRect(x: 10, y: 40, width: 75, height: 20))
        let text = "Большой Саввинский переулок,\n16/14с7"
        let toks = LineGrouping.tokens(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(toks.map { (text as NSString).substring(with: $0) }, ["Большой", "Саввинский", "переулок,", "16/14с7"])
    }

    // MARK: - Языки

    func testLocalizationTableIsComplete() {
        let ph = try! NSRegularExpression(pattern: "%(?:\\d\\$)?@")
        func count(_ s: String) -> Int { ph.numberOfMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) }
        XCTAssertGreaterThan(LocTable.rows.count, 250)
        for (key, row) in LocTable.rows {
            XCTAssertEqual(row.count, Loc.order.count, key)
            for t in row {
                XCTAssertFalse(t.isEmpty, key)
                XCTAssertEqual(count(t), count(key), "\(key) → \(t)")
            }
        }
    }

    func testLanguageSwitching() {
        Loc.override = "en"
        XCTAssertEqual(L("Настройки…"), "Settings…")
        XCTAssertEqual(LF("Найдено моделей: %@", 3), "Models found: 3")
        Loc.override = "ja"
        XCTAssertEqual(L("Объяснить"), "説明")
        Loc.override = "de"
        XCTAssertEqual(L("строка, которой нет в таблице"), "строка, которой нет в таблице")
        Loc.override = "ru"
        XCTAssertEqual(L("Настройки…"), "Настройки…")
        XCTAssertEqual(Loc.format("%2$@ — %1$@", ["a", "b"]), "b — a")
        XCTAssertEqual(Loc.resolve(.system, preferred: ["pt-BR", "en"]), "pt")
        XCTAssertEqual(Loc.resolve(.system, preferred: ["zh-Hant-TW"]), "zh-Hans")
        XCTAssertEqual(Loc.resolve(.system, preferred: ["uk-UA"]), "ru")
        XCTAssertEqual(Loc.resolve(.system, preferred: ["nl-NL", "fr-FR"]), "fr")
        XCTAssertEqual(Loc.resolve(.system, preferred: ["nl-NL"]), "en")
        XCTAssertEqual(Loc.resolve(.ko, preferred: ["en"]), "ko")
    }

    func testSearchTemplateSurvivesLanguageChange() {
        Loc.override = "en"
        let stored = SearchTemplatePreset.whatIs.template!
        XCTAssertEqual(stored, "what is {text} in simple words")
        Loc.override = "de"
        XCTAssertEqual(SearchTemplatePreset.preset(for: stored), .whatIs)
        XCTAssertEqual(SearchTemplatePreset.current(stored), "was ist {text} einfach erklärt")
        XCTAssertEqual(SearchTemplatePreset.current("мой {text}"), "мой {text}")
    }

    func testUnitsInEnglishAndImperial() {
        Loc.override = "en"
        UnitsConverter.imperialOverride = true
        // Десятичный разделитель — по региону Mac («6,21» в России, «6.21» в США), поэтому сравниваем без него.
        let dot = { (s: String) in s.replacingOccurrences(of: ",", with: ".") }
        let km = UnitsConverter.convert(value: 10, unit: "km").map(dot)
        XCTAssertEqual(km.first, "10 km = 6.21 mi")
        let kpa = UnitsConverter.convert(value: 360, unit: "kPa").map(dot)
        XCTAssertEqual(kpa.first, "360 kPa = 52.2 psi")
        XCTAssertTrue(kpa.contains("360 kPa = 3.6 bar"), "\(kpa)")
        XCTAssertEqual(classify("3", in: "load 3 Meilen weit"), .plain) // немецкие «Meilen» не поддерживаем — и не путаем с метрами
    }

    func testOpenERRates() {
        let json = #"{"result":"success","time_last_update_unix":1797033600,"base_code":"USD","rates":{"USD":1,"EUR":0.9,"RUB":80}}"#
        let p = CurrencyRates.parseOpenER(Data(json.utf8))
        XCTAssertEqual(p?.rates["USD"], 1)
        XCTAssertEqual(p?.rates["RUB"] ?? 0, 1.0 / 80, accuracy: 1e-9)
        XCTAssertEqual(p?.date, "2026-12-12")
        XCTAssertNil(CurrencyRates.parseOpenER(Data(#"{"result":"error"}"#.utf8)))
    }

    func testMoreCurrencies() {
        if case .money(let a, let c, _) = classify("5000", in: "costs ₩5000 here") { XCTAssertEqual(a, 5000); XCTAssertEqual(c, "KRW") } else { XCTFail("krw") }
        if case .money(_, let c, _) = classify("300", in: "price 300 円 only") { XCTAssertEqual(c, "JPY") } else { XCTFail("jpy") }
        if case .money(_, let c, _) = classify("20", in: "cuesta 20 dólares") { XCTAssertEqual(c, "USD") } else { XCTFail("dólares") }
        if case .money(_, let c, _) = classify("99", in: "nur R$ 99 heute") { XCTAssertEqual(c, "BRL") } else { XCTFail("brl") }
    }

    // MARK: - Автообновление

    func testVersionComparison() {
        XCTAssertTrue(UpdateLogic.isNewer("v1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateLogic.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertTrue(UpdateLogic.isNewer("2", than: "1.99"))
        XCTAssertFalse(UpdateLogic.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateLogic.isNewer("v1.0.0", than: "1.0.1"))
        XCTAssertFalse(UpdateLogic.isNewer("1.2.0-beta", than: "1.2.0"))
        XCTAssertEqual(UpdateLogic.cleanVersion(" V1.2.3 "), "1.2.3")
    }

    func testParseLatestRelease() {
        let json = #"""
        {"tag_name":"v1.0.1","draft":false,"prerelease":false,"html_url":"https://github.com/DeazOut/ForceClickManager/releases/tag/v1.0.1",
         "body":"**New:** faster cards\n\n---\n\n**Новое:** быстрее карточки",
         "assets":[{"name":"notes.txt","browser_download_url":"https://github.com/x/notes.txt"},
                   {"name":"ForceClickManager.dmg","browser_download_url":"https://github.com/DeazOut/ForceClickManager/releases/download/v1.0.1/ForceClickManager.dmg"}]}
        """#
        let r = UpdateLogic.parseLatest(Data(json.utf8))
        XCTAssertEqual(r?.version, "1.0.1")
        XCTAssertEqual(r?.dmgURL?.lastPathComponent, "ForceClickManager.dmg")
        XCTAssertEqual(UpdateLogic.plainNotes(r!.notes, russian: false), "New: faster cards")
        XCTAssertEqual(UpdateLogic.plainNotes(r!.notes, russian: true), "Новое: быстрее карточки")
        XCTAssertNil(UpdateLogic.parseLatest(Data(#"{"tag_name":"v2","draft":true,"html_url":"https://github.com/a"}"#.utf8)))
        XCTAssertNil(UpdateLogic.parseLatest(Data(#"{"message":"Not Found"}"#.utf8)))
    }

    func testOnlyGitHubDownloadsAreTrusted() {
        XCTAssertTrue(UpdateLogic.isTrustedDownload(URL(string: "https://github.com/DeazOut/ForceClickManager/releases/download/v1/ForceClickManager.dmg")!))
        XCTAssertTrue(UpdateLogic.isTrustedDownload(URL(string: "https://objects.githubusercontent.com/x.dmg")!))
        XCTAssertFalse(UpdateLogic.isTrustedDownload(URL(string: "http://github.com/x.dmg")!))
        XCTAssertFalse(UpdateLogic.isTrustedDownload(URL(string: "https://github.com.evil.example/x.dmg")!))
        XCTAssertFalse(UpdateLogic.isTrustedDownload(URL(string: "https://evilgithub.com/x.dmg")!))
    }
}
