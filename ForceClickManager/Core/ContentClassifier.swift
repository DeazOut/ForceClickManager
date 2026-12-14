import Foundation

/// Что оказалось под пальцем. Определяется локально и мгновенно, без нейросети.
enum DetectedContent: Equatable {
    case link(URL)
    case email(String)
    case phone(String)
    case address(String)
    case date(Date, TimeZone?, hasTime: Bool, text: String)
    case money(amount: Double, currency: String, text: String)
    case measurement(value: Double, unit: String, text: String)
    case plain
}

/// Результат распознавания и положение найденного в контексте (UTF-16) — чтобы подсветить фрагмент целиком.
struct Detection: Equatable {
    let content: DetectedContent
    let range: NSRange?
}

enum ContentClassifier {
    /// text — найденное слово или выделение; context и range — текст вокруг и положение слова в нём (UTF-16).
    static func classify(text: String, context: String? = nil, range: NSRange? = nil, linkURL: URL? = nil) -> DetectedContent {
        detect(text: text, context: context, range: range, linkURL: linkURL).content
    }

    static func detect(text: String, context: String? = nil, range: NSRange? = nil, linkURL: URL? = nil) -> Detection {
        if let url = linkURL, let scheme = url.scheme?.lowercased() {
            if scheme == "http" || scheme == "https" { return Detection(content: .link(url), range: nil) }
            if scheme == "mailto" { return Detection(content: .email(String(url.absoluteString.dropFirst("mailto:".count))), range: nil) }
            if scheme == "tel" { return Detection(content: .phone(String(url.absoluteString.dropFirst("tel:".count))), range: nil) }
        }

        let ctx: String
        let target: NSRange
        let isSelection: Bool
        if let context, let range, range.location != NSNotFound, NSMaxRange(range) <= (context as NSString).length {
            ctx = context
            target = range
            isSelection = false
        } else {
            ctx = text
            target = NSRange(location: 0, length: (text as NSString).length)
            isSelection = true
        }
        let plain = Detection(content: .plain, range: nil)
        guard target.length > 0 else { return plain }

        /// Для выделения тип засчитывается, только если найденное занимает почти всё выделение.
        func covers(_ r: NSRange) -> Bool {
            guard NSIntersectionRange(r, target).length > 0 || (target.location >= r.location && NSMaxRange(target) <= NSMaxRange(r)) else { return false }
            if isSelection {
                let trimmed = ctx.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
                return Double(r.length) >= Double(trimmed.length) * 0.6
            }
            return true
        }

        let ns = ctx as NSString
        func trimmed(_ r: NSRange) -> (String, NSRange) {
            var r = r
            while r.length > 0, let c = ns.substring(with: NSRange(location: r.location, length: 1)).unicodeScalars.first,
                  CharacterSet.whitespacesAndNewlines.contains(c) { r.location += 1; r.length -= 1 }
            while r.length > 0, let c = ns.substring(with: NSRange(location: NSMaxRange(r) - 1, length: 1)).unicodeScalars.first,
                  CharacterSet.whitespacesAndNewlines.contains(c) { r.length -= 1 }
            return (collapseSpaces(ns.substring(with: r)), r)
        }

        var candidates: [(priority: Int, range: NSRange, content: DetectedContent)] = []
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address, .date]
        if let detector = try? NSDataDetector(types: types.rawValue) {
            for m in detector.matches(in: ctx, range: NSRange(location: 0, length: ns.length)) {
                switch m.resultType {
                case .link:
                    let (s, r) = trimmed(m.range)
                    guard covers(r), let url = m.url, let scheme = url.scheme?.lowercased() else { continue }
                    if scheme == "mailto" { candidates.append((0, r, .email(String(url.absoluteString.dropFirst("mailto:".count))))) }
                    else if (scheme == "http" || scheme == "https") && s.contains(".") { candidates.append((0, r, .link(url))) }
                case .phoneNumber:
                    let (s, r) = trimmed(m.range)
                    guard covers(r), s.filter(\.isNumber).count >= 7 else { continue }
                    candidates.append((1, r, .phone(m.phoneNumber ?? s)))
                case .address:
                    let (s, r) = trimmed(extendAddressBackward(m.range, in: ns))
                    guard covers(r), s.count >= 8 else { continue }
                    candidates.append((2, r, .address(s)))
                case .date:
                    let (s0, r0) = trimmed(m.range)
                    guard covers(r0), let date = m.date, isMeaningfulDate(s0) else { continue }
                    let (s, r) = trimmed(extendDateYearSuffix(r0, in: ns))
                    let hasTime = s0.contains(":") || s0.range(of: "\\b(am|pm|a\\.m\\.|p\\.m\\.)\\b", options: [.regularExpression, .caseInsensitive]) != nil
                    candidates.append((3, r, .date(date, m.timeZone, hasTime: hasTime, text: s)))
                default:
                    continue
                }
            }
        }
        // Российские адреса («Большая Пироговская улица, 27», «ул. Ленина, 5») детектор macOS часто режет или не видит.
        for r in russianAddressRanges(in: ctx) where covers(r) {
            let (s, tr) = trimmed(r)
            candidates.append((2, tr, .address(s)))
        }
        if let best = candidates.min(by: { a, b in
            a.priority != b.priority ? a.priority < b.priority : a.range.length > b.range.length
        }) {
            return Detection(content: best.content, range: best.range)
        }

        if let money = findMoney(in: ctx, covering: covers) { return money }
        if let measure = findMeasurement(in: ctx, covering: covers) { return measure }
        return plain
    }

    /// «переулок,\n16» → «переулок, 16»: переносы строк внутри фрагмента — для заголовка и поиска на карте.
    static func collapseSpaces(_ s: String) -> String {
        s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Адреса

    /// «Пироговская улица, 27» → «Большая Пироговская улица, 27»: детектор отбрасывает прилагательные перед названием.
    static func extendAddressBackward(_ r: NSRange, in ns: NSString) -> NSRange {
        let before = ns.substring(to: r.location)
        let re = try! NSRegularExpression(pattern: "(?:(?<![\\p{L}])[А-ЯЁ][а-яё]*(?:ая|яя|ий|ый|ой|ое|ее|ые|ие)\\s){1,2}$")
        guard let m = re.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) else { return r }
        return NSRange(location: m.range.location, length: NSMaxRange(r) - m.range.location)
    }

    private static let streetTypes = "(?i:улица|ул\\.|проспект|просп\\.|пр-т|переулок|пер\\.|шоссе|бульвар|б-р|набережная|наб\\.|площадь|пл\\.|проезд|тупик|аллея|линия)"
    /// Те же типы улиц в транслите: «Bol'shaya Pirogovskaya Ulitsa», «Leninskiy Prospekt», «per. Sivtsev Vrazhek».
    private static let latinStreetTypes = "(?i:ulitsa|ulica|ul\\.|prospekt|prosp\\.|pr-t|pereulok|per\\.|shosse|bul'?var|bul’var|b-r|naberezhnaya|nab\\.|ploshchad['’]?|pl\\.|proezd|tupik|alleya|liniya)"
    /// Номер дома: «27», «32А», «16/14с7», «д. 5 к2», «12, стр. 3», «8 корп. 1», «27стр1», «27 str. 1», «5 k2», «10 bld 2».
    private static let house = "(?:,\\s?|\\s)(?:(?i:д\\.|дом|d\\.|dom)\\s?)?\\d{1,4}(?:/\\d{1,4})?(?:[а-яА-ЯA-Za-z](?![\\p{L}\\d]))?(?:(?:,\\s?|\\s)?(?:к\\d+|с\\d+|k\\d+|s\\d+|(?i:корп\\.?|корпус|стр\\.?|строение|korp\\.?|korpus|str\\.?|stroenie|bld\\.?|building)\\s?\\d+))*(?![\\p{L}\\d])"
    /// Необязательный хвост: «, Москва», «, Moscow», «, 119435».
    private static let addressTail = "(?:,\\s?(?:г\\.\\s?[А-ЯЁ][а-яё-]+|Москва|Санкт-Петербург|Moscow|Moskva|Saint[ -]Petersburg|St\\.?\\s?Petersburg|Sankt-Peterburg))?(?:,\\s?\\d{6}(?!\\d))?"

    static func russianAddressRanges(in ctx: String) -> [NSRange] {
        let full = NSRange(location: 0, length: (ctx as NSString).length)
        let cityPrefix = "(?:(?:г\\.\\s?|город\\s)?[А-ЯЁ][а-яё-]+,\\s?)?"
        let typeFirst = "(?<![\\p{L}])\(cityPrefix)\(streetTypes)\\s[А-ЯЁ0-9][\\p{L}\\d-]*(?:\\s[А-ЯЁ][\\p{L}-]*){0,2}\(house)\(addressTail)"
        let nameFirst = "(?<![\\p{L}\\d-])(?:[А-ЯЁ0-9][\\p{L}\\d-]*\\s){1,3}\(streetTypes)\(house)\(addressTail)"
        // Транслит: «Bol'shaya Pirogovskaya Ulitsa, 27стр1, Moscow, 119435», «ulitsa Tverskaya, 7».
        let latinWord = "[A-Z0-9][\\p{L}\\d'’-]*"
        let latinTypeFirst = "(?<![\\p{L}])\(latinStreetTypes)\\s\(latinWord)(?:\\s[A-Z][\\p{L}'’-]*){0,2}\(house)\(addressTail)"
        let latinNameFirst = "(?<![\\p{L}\\d'’-])(?:\(latinWord)\\s){1,3}\(latinStreetTypes)\(house)\(addressTail)"
        var out: [NSRange] = []
        for p in [typeFirst, nameFirst, latinTypeFirst, latinNameFirst] {
            let re = try! NSRegularExpression(pattern: p)
            out += re.matches(in: ctx, range: full).map(\.range)
        }
        return out
    }

    /// «12 декабря 2026» + « г.» / « года» — подсвечиваем дату вместе с «г.».
    static func extendDateYearSuffix(_ r: NSRange, in ns: NSString) -> NSRange {
        let rest = ns.substring(from: NSMaxRange(r))
        let re = try! NSRegularExpression(pattern: "^\\s?(?:г\\.|года|год)(?![\\p{L}])")
        guard let m = re.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) else { return r }
        return NSRange(location: r.location, length: r.length + m.range.length)
    }

    /// «2026» или «12» — не дата; «12 марта», «12.03.2026», «15:00», «tomorrow at 3pm» — дата.
    static func isMeaningfulDate(_ s: String) -> Bool {
        guard s.contains(where: \.isNumber) else { return false }
        let digitsOnly = s.allSatisfy { $0.isNumber }
        if digitsOnly { return false }
        // «1999 г.», «2026 год» — просто год, не событие.
        if s.range(of: "^\\d{4}\\s*(г\\.?|год[уа]?|year)?$", options: [.regularExpression, .caseInsensitive]) != nil { return false }
        return s.count >= 4
    }

    // MARK: - Числа

    /// Понимает «1 200», «1,200.50», «1.200,50», «3,5», неразрывные пробелы.
    static func parseNumber(_ raw: String) -> Double? {
        var s = raw.replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
        guard !s.isEmpty else { return nil }
        let hasComma = s.contains(",")
        let hasDot = s.contains(".")
        if hasComma && hasDot {
            // Последний разделитель — десятичный.
            if let lc = s.lastIndex(of: ","), let ld = s.lastIndex(of: "."), lc > ld {
                s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                s = s.replacingOccurrences(of: ",", with: "")
            }
        } else if hasComma {
            let parts = s.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count > 2 || (parts.count == 2 && parts[1].count == 3 && parts[0].count <= 3 && !parts[0].isEmpty && parts[0] != "0") {
                s = s.replacingOccurrences(of: ",", with: "")
            } else {
                s = s.replacingOccurrences(of: ",", with: ".")
            }
        } else if hasDot {
            let parts = s.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count > 2 { s = s.replacingOccurrences(of: ".", with: "") }
        }
        return Double(s)
    }

    static func multiplier(_ raw: String?) -> Double {
        guard let m = raw?.lowercased().trimmingCharacters(in: .whitespaces), !m.isEmpty else { return 1 }
        switch m {
        case "k", "к", "тыс", "тыс.", "thousand": return 1_000
        case "m", "м", "млн", "млн.", "million", "mln": return 1_000_000
        case "b", "bn", "млрд", "млрд.", "billion": return 1_000_000_000
        default: return 1
        }
    }

    // MARK: - Деньги

    static func currencyCode(_ token: String) -> String? {
        let t = token.lowercased().trimmingCharacters(in: .whitespaces)
        switch t {
        case "$", "usd", "us$", "dollar", "dollars", "bucks", "долл", "долл.", "доллар", "доллара", "долларов", "доллары": return "USD"
        case "€", "eur", "euro", "euros", "евро": return "EUR"
        case "£", "gbp", "фунт", "фунта", "фунтов", "фунтов стерлингов": return "GBP"
        case "¥", "jpy", "иен", "иена", "иены": return "JPY"
        case "cny", "rmb", "юань", "юаня", "юаней", "元": return "CNY"
        case "₽", "rub", "руб", "руб.", "рубль", "рубля", "рублей", "р.", "р": return "RUB"
        case "₸", "kzt", "тенге": return "KZT"
        case "₴", "uah", "грн", "гривен", "гривна", "гривны": return "UAH"
        case "byn", "бел. руб.": return "BYN"
        case "₺", "try", "лир", "лира", "лиры": return "TRY"
        case "aed", "дирхам", "дирхамов", "дирхама": return "AED"
        case "chf", "франк", "франков", "франка", "franken": return "CHF"
        case "₩", "krw", "won", "원": return "KRW"
        case "₹", "inr", "rupees", "rupee", "rs", "rs.": return "INR"
        case "r$", "brl", "reais", "real": return "BRL"
        case "zł", "pln", "złotych", "zloty": return "PLN"
        case "円", "yen": return "JPY"
        case "yuan", "renminbi": return "CNY"
        case "dólares", "dólar", "dollari", "dollaro", "dollars us", "dólares estadounidenses": return "USD"
        case "libras", "libra", "pfund", "sterline", "sterlina", "livres", "livre sterling": return "GBP"
        case "lira", "lire", "türk lirası": return "TRY"
        case "hkd": return "HKD"
        case "sgd": return "SGD"
        case "cad": return "CAD"
        case "aud": return "AUD"
        case "sek": return "SEK"
        case "nok": return "NOK"
        case "dkk": return "DKK"
        case "czk", "kč": return "CZK"
        case "mxn": return "MXN"
        case "thb", "฿": return "THB"
        case "vnd", "₫": return "VND"
        case "idr": return "IDR"
        case "ils", "₪": return "ILS"
        default: return nil
        }
    }

    private static let num = "(\\d[\\d\\u00A0\\u202F ,.']*\\d|\\d)"
    private static let mult = "(?:\\s?(k|K|к|тыс\\.?|млн\\.?|млрд\\.?|m|M|mln|bn|b|B)(?![\\p{L}]))?"
    private static let symbols = "R\\$|\\$|€|£|¥|₽|₸|₴|₺|₩|₹|₪|₫|฿|円|元|원|zł|Kč"
    private static let words = "usd|eur|gbp|jpy|cny|rmb|rub|kzt|uah|byn|try|aed|chf|krw|inr|brl|pln|hkd|sgd|cad|aud|sek|nok|dkk|czk|mxn|thb|vnd|idr|ils|yen|yuan|won|rupees?|reais|złotych|dólar(?:es)?|dollar[io]|libras?|pfund|sterlin[ae]|lir[ae]|franken|us\\$|dollars?|euros?|bucks|долл(?:\\.|ар(?:ов|а|ы)?)?|евро|фунт(?:ов|а)?|юан(?:ей|я|ь)|руб(?:\\.|л(?:ей|я|ь))?|р\\.|тенге|грн|гривен|гривн[аы]|лир[аы]?|дирхам(?:ов|а)?|франк(?:ов|а)?"

    static func findMoney(in ctx: String, covering: (NSRange) -> Bool) -> Detection? {
        let ns = ctx as NSString
        let full = NSRange(location: 0, length: ns.length)
        let prefix = try! NSRegularExpression(pattern: "(?<![\\p{L}\\d])(\(symbols)|(?:\(words))\\s)\\s?\(num)\(mult)", options: [.caseInsensitive])
        let suffix = try! NSRegularExpression(pattern: "(?<![\\p{L}\\d.,])\(num)\(mult)\\s?(\(symbols)|(?:\(words))(?![\\p{L}]))", options: [.caseInsensitive])
        for m in prefix.matches(in: ctx, range: full) where covering(m.range) {
            guard let cur = currencyCode(ns.substring(with: m.range(at: 1))),
                  let v = parseNumber(ns.substring(with: m.range(at: 2))) else { continue }
            let k = m.range(at: 3).location != NSNotFound ? multiplier(ns.substring(with: m.range(at: 3))) : 1
            return Detection(content: .money(amount: v * k, currency: cur, text: collapseSpaces(ns.substring(with: m.range))), range: m.range)
        }
        for m in suffix.matches(in: ctx, range: full) where covering(m.range) {
            guard let cur = currencyCode(ns.substring(with: m.range(at: 3))),
                  let v = parseNumber(ns.substring(with: m.range(at: 1))) else { continue }
            let k = m.range(at: 2).location != NSNotFound ? multiplier(ns.substring(with: m.range(at: 2))) : 1
            return Detection(content: .money(amount: v * k, currency: cur, text: collapseSpaces(ns.substring(with: m.range))), range: m.range)
        }
        return nil
    }

    // MARK: - Единицы измерения

    /// Канонический код единицы по написанию в тексте («кПа», «km/h», «мм рт. ст.»…).
    static func canonicalUnit(_ token: String) -> String? {
        UnitsConverter.aliasToCode[UnitsConverter.normalize(token)]
    }

    private static let unitPattern: String = {
        let raw = UnitsConverter.table.flatMap(\.aliases).sorted { $0.count > $1.count }
        return raw.map { alias in
            alias.map { ch -> String in
                if ch == " " { return "\\s?" }
                return NSRegularExpression.escapedPattern(for: String(ch))
            }.joined()
        }.joined(separator: "|")
    }()

    private static let measurementRegex = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\d.,])(-?\\d{1,3}(?:[\\u00A0\\u202F ]\\d{3})+(?:[.,]\\d+)?|-?\\d+(?:[.,]\\d+)?)\\s?(\(unitPattern))(?![\\p{L}\\d])",
        options: [.caseInsensitive])

    static func findMeasurement(in ctx: String, covering: (NSRange) -> Bool) -> Detection? {
        let ns = ctx as NSString
        for m in measurementRegex.matches(in: ctx, range: NSRange(location: 0, length: ns.length)) where covering(m.range) {
            let token = ns.substring(with: m.range(at: 2))
            guard let v = parseNumber(ns.substring(with: m.range(at: 1))),
                  let unit = canonicalUnit(token) else { continue }
            // «1999 г.» — это год, а не граммы.
            if token.lowercased().hasPrefix("г"), v >= 1000, v <= 2200, v == v.rounded() { continue }
            return Detection(content: .measurement(value: v, unit: unit, text: collapseSpaces(ns.substring(with: m.range))), range: m.range)
        }
        return nil
    }
}

// MARK: - Пересчёт единиц

enum UnitsConverter {
    enum Category { case temperature, length, mass, speed, pressure, volume, area, power, energy }

    struct Unit {
        let code: String
        let category: Category
        /// Множитель к базовой единице категории (м, кг, м/с, Па, л, м², Вт, Дж). Для температуры не используется.
        let factor: Double
        let symbol: String
        let aliases: [String]
    }

    static let table: [Unit] = [
        Unit(code: "C", category: .temperature, factor: 1, symbol: "°C", aliases: ["°C", "ºC", "°С", "ºС", "degrees C", "degree C", "celsius", "° цельсия", "цельсия"]),
        Unit(code: "F", category: .temperature, factor: 1, symbol: "°F", aliases: ["°F", "ºF", "degrees F", "degree F", "fahrenheit", "° фаренгейта", "фаренгейта"]),
        Unit(code: "K", category: .temperature, factor: 1, symbol: "K", aliases: ["kelvin", "кельвин", "кельвинов"]),

        Unit(code: "km", category: .length, factor: 1000, symbol: "км", aliases: ["km", "км", "километр", "километра", "километров"]),
        Unit(code: "m", category: .length, factor: 1, symbol: "м", aliases: ["m", "м", "метр", "метра", "метров"]),
        Unit(code: "cm", category: .length, factor: 0.01, symbol: "см", aliases: ["cm", "см"]),
        Unit(code: "mm", category: .length, factor: 0.001, symbol: "мм", aliases: ["mm", "мм"]),
        Unit(code: "mi", category: .length, factor: 1609.344, symbol: "mi", aliases: ["mi", "mile", "miles", "миля", "мили", "миль"]),
        Unit(code: "yd", category: .length, factor: 0.9144, symbol: "yd", aliases: ["yd", "yard", "yards", "ярд", "ярда", "ярдов"]),
        Unit(code: "ft", category: .length, factor: 0.3048, symbol: "ft", aliases: ["ft", "foot", "feet", "фут", "фута", "футов"]),
        Unit(code: "in", category: .length, factor: 0.0254, symbol: "in", aliases: ["inch", "inches", "″", "дюйм", "дюйма", "дюймов"]),
        Unit(code: "nmi", category: .length, factor: 1852, symbol: "мор. миль", aliases: ["nmi", "морских миль", "морские мили", "морская миля"]),

        Unit(code: "t", category: .mass, factor: 1000, symbol: "т", aliases: ["т", "тонн", "тонна", "тонны", "tonnes", "tonne"]),
        Unit(code: "kg", category: .mass, factor: 1, symbol: "кг", aliases: ["kg", "кг", "килограмм", "килограмма", "килограммов"]),
        Unit(code: "g", category: .mass, factor: 0.001, symbol: "г", aliases: ["g", "г", "гр", "гр.", "грамм", "грамма", "граммов"]),
        Unit(code: "mg", category: .mass, factor: 0.000001, symbol: "мг", aliases: ["mg", "мг"]),
        Unit(code: "lb", category: .mass, factor: 0.45359237, symbol: "lb", aliases: ["lb", "lbs", "pound", "pounds"]),
        Unit(code: "oz", category: .mass, factor: 0.028349523125, symbol: "oz", aliases: ["oz", "ounce", "ounces", "унция", "унции", "унций"]),

        Unit(code: "km/h", category: .speed, factor: 1 / 3.6, symbol: "км/ч", aliases: ["km/h", "kmh", "kph", "км/ч", "км/час"]),
        Unit(code: "m/s", category: .speed, factor: 1, symbol: "м/с", aliases: ["m/s", "м/с", "м/сек"]),
        Unit(code: "mph", category: .speed, factor: 0.44704, symbol: "mph", aliases: ["mph"]),
        Unit(code: "kn", category: .speed, factor: 1852.0 / 3600, symbol: "уз", aliases: ["knots", "kn", "kt", "kts", "узлов", "узла", "узел", "уз"]),

        Unit(code: "bar", category: .pressure, factor: 100_000, symbol: "бар", aliases: ["bar", "бар", "бара", "баров"]),
        Unit(code: "kPa", category: .pressure, factor: 1000, symbol: "кПа", aliases: ["kPa", "кПа"]),
        Unit(code: "MPa", category: .pressure, factor: 1_000_000, symbol: "МПа", aliases: ["MPa", "МПа"]),
        Unit(code: "hPa", category: .pressure, factor: 100, symbol: "гПа", aliases: ["hPa", "гПа", "mbar", "мбар"]),
        Unit(code: "Pa", category: .pressure, factor: 1, symbol: "Па", aliases: ["Pa", "Па"]),
        Unit(code: "atm", category: .pressure, factor: 101_325, symbol: "атм", aliases: ["atm", "атм", "атмосфер", "атмосферы", "атмосфера"]),
        Unit(code: "psi", category: .pressure, factor: 6894.757293, symbol: "psi", aliases: ["psi"]),
        Unit(code: "mmHg", category: .pressure, factor: 133.322387, symbol: "мм рт. ст.", aliases: ["mmHg", "мм рт. ст.", "мм рт.ст.", "мм рт ст", "мм. рт. ст."]),
        Unit(code: "kgf", category: .pressure, factor: 98_066.5, symbol: "кгс/см²", aliases: ["кгс/см²", "кгс/см2", "kgf/cm²", "kgf/cm2"]),

        Unit(code: "l", category: .volume, factor: 1, symbol: "л", aliases: ["l", "л", "литр", "литра", "литров", "liter", "liters", "litre", "litres"]),
        Unit(code: "ml", category: .volume, factor: 0.001, symbol: "мл", aliases: ["ml", "мл"]),
        Unit(code: "m3", category: .volume, factor: 1000, symbol: "м³", aliases: ["м³", "м3", "m³", "m3", "куб. м", "куб.м", "кубометров", "кубометра"]),
        Unit(code: "gal", category: .volume, factor: 3.785411784, symbol: "gal (US)", aliases: ["gal", "gallon", "gallons", "галлон", "галлона", "галлонов"]),
        Unit(code: "floz", category: .volume, factor: 0.0295735295625, symbol: "fl oz", aliases: ["fl oz", "fl. oz", "fl. oz.", "fl.oz", "fl.oz."]),

        Unit(code: "m2", category: .area, factor: 1, symbol: "м²", aliases: ["м²", "м2", "m²", "m2", "кв. м", "кв.м", "кв м", "sq m", "sqm"]),
        Unit(code: "km2", category: .area, factor: 1_000_000, symbol: "км²", aliases: ["км²", "км2", "km²", "km2", "кв. км", "кв.км", "sq km"]),
        Unit(code: "ha", category: .area, factor: 10_000, symbol: "га", aliases: ["ha", "га", "гектар", "гектара", "гектаров"]),
        Unit(code: "ar", category: .area, factor: 100, symbol: "сот.", aliases: ["сотка", "сотки", "соток"]),
        Unit(code: "ft2", category: .area, factor: 0.09290304, symbol: "ft²", aliases: ["ft²", "ft2", "sq ft", "sq. ft.", "sqft", "square feet"]),
        Unit(code: "acre", category: .area, factor: 4046.8564224, symbol: "acre", aliases: ["acre", "acres", "акр", "акра", "акров"]),

        Unit(code: "kW", category: .power, factor: 1000, symbol: "кВт", aliases: ["kW", "кВт"]),
        Unit(code: "W", category: .power, factor: 1, symbol: "Вт", aliases: ["W", "Вт", "watt", "watts", "ватт"]),
        Unit(code: "hp", category: .power, factor: 745.69987158, symbol: "hp", aliases: ["hp", "bhp", "horsepower"]),
        Unit(code: "ps", category: .power, factor: 735.49875, symbol: "л. с.", aliases: ["л. с.", "л.с.", "лс", "л.с", "лошадиных сил"]),

        Unit(code: "kcal", category: .energy, factor: 4184, symbol: "ккал", aliases: ["kcal", "ккал", "килокалорий", "Cal"]),
        Unit(code: "kJ", category: .energy, factor: 1000, symbol: "кДж", aliases: ["kJ", "кДж"]),
        Unit(code: "kWh", category: .energy, factor: 3_600_000, symbol: "кВт·ч", aliases: ["kWh", "кВт·ч", "кВт*ч", "кВтч", "кВт ч", "кВт-ч"]),
        Unit(code: "J", category: .energy, factor: 1, symbol: "Дж", aliases: ["Дж", "джоулей", "joules"]),
    ]

    /// Порядок, в котором показываем пересчёт: сначала метрические, затем имперские.
    private static let order: [Category: [String]] = [
        .temperature: ["C", "F", "K"],
        .length: ["km", "m", "cm", "mm", "mi", "yd", "ft", "in", "nmi"],
        .mass: ["t", "kg", "g", "mg", "lb", "oz"],
        .speed: ["km/h", "m/s", "mph", "kn"],
        .pressure: ["bar", "kPa", "MPa", "atm", "psi", "mmHg", "kgf", "hPa", "Pa"],
        .volume: ["l", "ml", "m3", "gal", "floz"],
        .area: ["m2", "km2", "ha", "ar", "ft2", "acre"],
        .power: ["kW", "W", "hp", "ps"],
        .energy: ["kcal", "kJ", "kWh", "J"],
    ]

    static let byCode: [String: Unit] = Dictionary(uniqueKeysWithValues: table.map { ($0.code, $0) })

    /// Международные обозначения для всех языков интерфейса, кроме русского.
    private static let intlSymbols: [String: String] = [
        "km": "km", "m": "m", "cm": "cm", "mm": "mm", "nmi": "nmi", "t": "t", "kg": "kg", "g": "g", "mg": "mg",
        "km/h": "km/h", "m/s": "m/s", "kn": "kn", "bar": "bar", "kPa": "kPa", "MPa": "MPa", "hPa": "hPa", "Pa": "Pa",
        "atm": "atm", "mmHg": "mmHg", "kgf": "kgf/cm²", "l": "L", "ml": "mL", "m3": "m³", "m2": "m²", "km2": "km²",
        "ha": "ha", "ar": "a", "kW": "kW", "W": "W", "ps": "PS", "kcal": "kcal", "kJ": "kJ", "kWh": "kWh", "J": "J",
    ]

    static func symbol(_ u: Unit) -> String {
        Loc.code == "ru" ? u.symbol : (intlSymbols[u.code] ?? u.symbol)
    }

    /// Имперские единицы: в США их показываем первыми.
    private static let imperial: Set<String> = ["F", "mi", "yd", "ft", "in", "lb", "oz", "mph", "psi", "gal", "floz", "ft2", "acre", "hp"]

    /// Для тестов; иначе — по региону Mac.
    static var imperialOverride: Bool?
    static var prefersImperial: Bool { imperialOverride ?? (Locale.current.measurementSystem == .us) }

    static func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: "º", with: "°")
            .replacingOccurrences(of: "°с", with: "°c")
    }

    static let aliasToCode: [String: String] = {
        var d: [String: String] = [:]
        for u in table { for a in u.aliases { d[normalize(a)] = d[normalize(a)] ?? u.code } }
        return d
    }()

    /// Строки результата: «360 кПа = 3,6 бар», «… = 52,2 psi». Показываем до 6 величин разумного масштаба.
    static func convert(value v: Double, unit: String, maxLines: Int = 6) -> [String] {
        guard let src = byCode[unit], var targets = order[src.category] else { return [] }
        if Loc.code != "ru" { targets.removeAll { $0 == "ar" } } // «сотка» — только для русского
        if prefersImperial { targets = targets.filter(imperial.contains) + targets.filter { !imperial.contains($0) } }
        let head = "\(format(v)) \(symbol(src)) = "
        var out: [String] = []
        for code in targets where code != unit {
            guard let t = byCode[code] else { continue }
            let x: Double
            if src.category == .temperature {
                x = fromKelvin(toKelvin(v, src.code), t.code)
            } else {
                x = v * src.factor / t.factor
                let a = abs(x)
                if a != 0 && (a < 0.1 || a >= 100_000) { continue }
            }
            out.append(head + "\(format(x)) \(symbol(t))")
            if out.count >= maxLines { break }
        }
        return out
    }

    private static func toKelvin(_ v: Double, _ code: String) -> Double {
        switch code {
        case "C": return v + 273.15
        case "F": return (v - 32) * 5 / 9 + 273.15
        default: return v
        }
    }

    private static func fromKelvin(_ k: Double, _ code: String) -> Double {
        switch code {
        case "C": return k - 273.15
        case "F": return (k - 273.15) * 9 / 5 + 32
        default: return k
        }
    }

    static func format(_ x: Double, maxFraction: Int = 2) -> String {
        let nf = NumberFormatter()
        nf.locale = Loc.locale
        nf.numberStyle = .decimal
        nf.maximumFractionDigits = abs(x) >= 100 ? 0 : (abs(x) >= 10 ? 1 : maxFraction)
        nf.minimumFractionDigits = 0
        return nf.string(from: NSNumber(value: x)) ?? String(x)
    }
}

// MARK: - Курсы ЦБ

enum CurrencyRates {
    /// Разбор https://www.cbr-xml-daily.ru/daily_json.js: стоимость одной единицы валюты в рублях.
    static func parse(_ data: Data) -> (date: String, rates: [String: Double])? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let valute = obj["Valute"] as? [String: Any] else { return nil }
        var rates: [String: Double] = ["RUB": 1]
        for (code, v) in valute {
            guard let d = v as? [String: Any],
                  let value = (d["Value"] as? NSNumber)?.doubleValue,
                  let nominal = (d["Nominal"] as? NSNumber)?.doubleValue, nominal > 0 else { continue }
            rates[code] = value / nominal
        }
        let date = (obj["Date"] as? String).map { String($0.prefix(10)) } ?? ""
        return (date, rates)
    }

    /// Ведущие валюты; первой идёт валюта региона пользователя.
    static let majors = ["USD", "EUR", "GBP", "CNY", "JPY", "RUB"]
    static let maxLines = 5

    /// Только для съёмки скриншотов.
    static var homeOverride: String?
    static var homeCurrency: String { homeOverride ?? Locale.current.currency?.identifier ?? "USD" }

    /// Сумма в валюте по правилам языка интерфейса: «14,5 $» по-русски, «$14.5» по-английски.
    static func money(_ amount: Double, _ code: String) -> String {
        let nf = NumberFormatter()
        nf.locale = Loc.locale
        nf.numberStyle = .currency
        nf.currencyCode = code
        let a = abs(amount)
        nf.maximumFractionDigits = a >= 100 ? 0 : (a >= 10 ? 1 : 2)
        nf.minimumFractionDigits = 0
        return nf.string(from: NSNumber(value: amount)) ?? "\(amount) \(code)"
    }

    /// Строки результата: сумма в валюте пользователя и ведущих валютах (кроме исходной), до 5 строк.
    /// rates — цена единицы каждой валюты в одной общей базе (рубль у ЦБ, доллар у ExchangeRate-API).
    static func lines(amount: Double, currency: String, rates: [String: Double], home: String = homeCurrency) -> [String] {
        guard let src = rates[currency] else { return [] }
        let base = amount * src
        var targets: [String] = []
        for c in [home] + majors where c != currency && !targets.contains(c) { targets.append(c) }
        let head = "\(money(amount, currency)) ≈ "
        return Array(targets.compactMap { code -> String? in
            guard let r = rates[code], r > 0 else { return nil }
            return head + money(base / r, code)
        }.prefix(maxLines))
    }

    /// Разбор https://open.er-api.com/v6/latest/USD (ExchangeRate-API, без ключа): цена единицы валюты в долларах.
    static func parseOpenER(_ data: Data) -> (date: String, rates: [String: Double])? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["result"] as? String) == "success",
              let raw = obj["rates"] as? [String: Any] else { return nil }
        var rates: [String: Double] = [:]
        for (code, v) in raw {
            guard let x = (v as? NSNumber)?.doubleValue, x > 0 else { continue }
            rates[code] = 1 / x
        }
        var date = ""
        if let unix = (obj["time_last_update_unix"] as? NSNumber)?.doubleValue {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            date = f.string(from: Date(timeIntervalSince1970: unix))
        }
        return (date, rates)
    }
}

// MARK: - Относительная дата

enum DateText {
    /// «сегодня», «завтра», «через 3 дня» — для даты без времени; «через 2 часа» — для даты со временем.
    static func relative(_ date: Date, hasTime: Bool, now: Date = Date(), calendar: Calendar = .current) -> String {
        let r = RelativeDateTimeFormatter()
        r.locale = Loc.locale
        r.unitsStyle = .full
        r.dateTimeStyle = .named
        if hasTime { return r.localizedString(for: date, relativeTo: now) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return r.localizedString(from: DateComponents(day: days))
    }
}

// MARK: - Событие для Календаря

enum ICSBuilder {
    static func event(start: Date, durationMinutes: Int = 60, allDay: Bool, title: String, now: Date = Date()) -> String {
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyyMMdd"
        let summary = title.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: ";", with: "\\;")
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Force Click Manager//RU", "BEGIN:VEVENT",
                     "UID:\(UUID().uuidString)@forceclickmanager", "DTSTAMP:\(utc.string(from: now))"]
        if allDay {
            lines.append("DTSTART;VALUE=DATE:\(day.string(from: start))")
            lines.append("DTEND;VALUE=DATE:\(day.string(from: start.addingTimeInterval(86_400)))")
        } else {
            lines.append("DTSTART:\(utc.string(from: start))")
            lines.append("DTEND:\(utc.string(from: start.addingTimeInterval(TimeInterval(durationMinutes * 60))))")
        }
        lines += ["SUMMARY:\(summary)", "END:VEVENT", "END:VCALENDAR"]
        return lines.joined(separator: "\r\n") + "\r\n"
    }
}

// MARK: - Ссылки на карты

enum MapLinks {
    private static func url(_ base: String, _ items: [(String, String)]) -> URL? {
        guard var c = URLComponents(string: base) else { return nil }
        c.percentEncodedQueryItems = items.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: SearchURLBuilder.queryValueAllowed))
        }
        return c.url
    }

    static func apple(_ q: String) -> URL? { url("https://maps.apple.com/", [("q", q)]) }
    static func yandex(_ q: String) -> URL? { url("https://yandex.ru/maps/", [("text", q)]) }
    static func google(_ q: String) -> URL? { url("https://www.google.com/maps/search/", [("api", "1"), ("query", q)]) }
}
