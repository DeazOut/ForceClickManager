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

enum ContentClassifier {
    /// text — найденное слово или выделение; context и range — текст вокруг и положение слова в нём (UTF-16).
    static func classify(text: String, context: String? = nil, range: NSRange? = nil, linkURL: URL? = nil) -> DetectedContent {
        if let url = linkURL, let scheme = url.scheme?.lowercased() {
            if scheme == "http" || scheme == "https" { return .link(url) }
            if scheme == "mailto" { return .email(String(url.absoluteString.dropFirst("mailto:".count))) }
            if scheme == "tel" { return .phone(String(url.absoluteString.dropFirst("tel:".count))) }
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
        guard target.length > 0 else { return .plain }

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
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address, .date]
        if let detector = try? NSDataDetector(types: types.rawValue) {
            let matches = detector.matches(in: ctx, range: NSRange(location: 0, length: ns.length)).filter { covers($0.range) }
            let ranked = matches.sorted { priority($0) < priority($1) }
            for m in ranked {
                let s = ns.substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines)
                switch m.resultType {
                case .link:
                    guard let url = m.url, let scheme = url.scheme?.lowercased() else { continue }
                    if scheme == "mailto" { return .email(String(url.absoluteString.dropFirst("mailto:".count))) }
                    if (scheme == "http" || scheme == "https") && s.contains(".") { return .link(url) }
                case .phoneNumber:
                    let digits = s.filter(\.isNumber)
                    if digits.count >= 7 { return .phone(m.phoneNumber ?? s) }
                case .address:
                    if s.count >= 8 { return .address(s) }
                case .date:
                    guard let date = m.date, isMeaningfulDate(s) else { continue }
                    let hasTime = s.contains(":") || s.range(of: "\\b(am|pm|a\\.m\\.|p\\.m\\.)\\b", options: [.regularExpression, .caseInsensitive]) != nil
                    return .date(date, m.timeZone, hasTime: hasTime, text: s)
                default:
                    continue
                }
            }
        }

        if let money = findMoney(in: ctx, covering: covers) { return money }
        if let measure = findMeasurement(in: ctx, covering: covers) { return measure }
        return .plain
    }

    private static func priority(_ m: NSTextCheckingResult) -> Int {
        switch m.resultType {
        case .link: return 0
        case .phoneNumber: return 1
        case .address: return 2
        case .date: return 3
        default: return 9
        }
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
        case "chf", "франк", "франков", "франка": return "CHF"
        default: return nil
        }
    }

    private static let num = "(\\d[\\d\\u00A0\\u202F ,.']*\\d|\\d)"
    private static let mult = "(?:\\s?(k|K|к|тыс\\.?|млн\\.?|млрд\\.?|m|M|mln|bn|b|B)(?![\\p{L}]))?"
    private static let symbols = "\\$|€|£|¥|₽|₸|₴|₺"
    private static let words = "usd|eur|gbp|jpy|cny|rmb|rub|kzt|uah|byn|try|aed|chf|us\\$|dollars?|euros?|bucks|долл(?:\\.|ар(?:ов|а|ы)?)?|евро|фунт(?:ов|а)?|юан(?:ей|я|ь)|руб(?:\\.|л(?:ей|я|ь))?|р\\.|тенге|грн|гривен|гривн[аы]|лир[аы]?|дирхам(?:ов|а)?|франк(?:ов|а)?"

    static func findMoney(in ctx: String, covering: (NSRange) -> Bool) -> DetectedContent? {
        let ns = ctx as NSString
        let full = NSRange(location: 0, length: ns.length)
        let prefix = try! NSRegularExpression(pattern: "(?<![\\p{L}\\d])(\(symbols)|(?:\(words))\\s)\\s?\(num)\(mult)", options: [.caseInsensitive])
        let suffix = try! NSRegularExpression(pattern: "(?<![\\p{L}\\d.,])\(num)\(mult)\\s?(\(symbols)|(?:\(words))(?![\\p{L}]))", options: [.caseInsensitive])
        for m in prefix.matches(in: ctx, range: full) where covering(m.range) {
            guard let cur = currencyCode(ns.substring(with: m.range(at: 1))),
                  let v = parseNumber(ns.substring(with: m.range(at: 2))) else { continue }
            let k = m.range(at: 3).location != NSNotFound ? multiplier(ns.substring(with: m.range(at: 3))) : 1
            return .money(amount: v * k, currency: cur, text: ns.substring(with: m.range).trimmingCharacters(in: .whitespaces))
        }
        for m in suffix.matches(in: ctx, range: full) where covering(m.range) {
            guard let cur = currencyCode(ns.substring(with: m.range(at: 3))),
                  let v = parseNumber(ns.substring(with: m.range(at: 1))) else { continue }
            let k = m.range(at: 2).location != NSNotFound ? multiplier(ns.substring(with: m.range(at: 2))) : 1
            return .money(amount: v * k, currency: cur, text: ns.substring(with: m.range).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    // MARK: - Единицы измерения

    /// Канонические обозначения единиц, которые умеет пересчитывать UnitsConverter.
    static func canonicalUnit(_ token: String) -> String? {
        let t = token.lowercased().replacingOccurrences(of: " ", with: "")
        switch t {
        case "°f", "ºf", "degreesf", "degreef", "fahrenheit", "°фаренгейта", "фаренгейта": return "F"
        case "°c", "ºc", "°с", "ºс", "degreesc", "celsius", "°цельсия", "цельсия": return "C"
        case "mi", "mile", "miles", "миля", "мили", "миль": return "mi"
        case "ft", "foot", "feet", "фут", "фута", "футов": return "ft"
        case "inch", "inches", "″", "\"", "дюйм", "дюйма", "дюймов": return "in"
        case "yd", "yard", "yards", "ярд", "ярда", "ярдов": return "yd"
        case "lb", "lbs", "pound", "pounds": return "lb"
        case "oz", "ounce", "ounces", "унция", "унции", "унций": return "oz"
        case "gal", "gallon", "gallons", "галлон", "галлона", "галлонов": return "gal"
        case "floz", "fl.oz", "fl.oz.": return "floz"
        case "mph": return "mph"
        case "km", "км": return "km"
        case "m", "м": return "m"
        case "cm", "см": return "cm"
        case "kg", "кг": return "kg"
        case "g", "г", "гр", "гр.": return "g"
        case "km/h", "kmh", "км/ч": return "km/h"
        case "l", "л", "литр", "литра", "литров", "liter", "liters", "litre", "litres": return "l"
        default: return nil
        }
    }

    private static let unitPattern = "°\\s?[FCС]|º\\s?[FCС]|degrees?\\s?[FC]|fahrenheit|celsius|°?\\s?(?:фаренгейта|цельсия)|fl\\.?\\s?oz\\.?|mph|km/h|км/ч|miles?|mi|feet|foot|ft|inch(?:es)?|″|yards?|yd|lbs?|pounds?|ounces?|oz|gallons?|gal|km|км|cm|см|kg|кг|мил[ьяи]|фут(?:ов|а)?|дюйм(?:ов|а)?|ярд(?:ов|а)?|унци[йия]|галлон(?:ов|а)?|литр(?:ов|а)?|liters?|litres?|m|м|g|г|л|l"

    static func findMeasurement(in ctx: String, covering: (NSRange) -> Bool) -> DetectedContent? {
        let ns = ctx as NSString
        let re = try! NSRegularExpression(pattern: "(?<![\\p{L}\\d.,])(-?\\d+(?:[.,]\\d+)?)\\s?(\(unitPattern))(?![\\p{L}\\d])", options: [.caseInsensitive])
        for m in re.matches(in: ctx, range: NSRange(location: 0, length: ns.length)) where covering(m.range) {
            let token = ns.substring(with: m.range(at: 2))
            guard let v = parseNumber(ns.substring(with: m.range(at: 1))),
                  let unit = canonicalUnit(token) else { continue }
            // «1999 г.» — это год, а не граммы.
            if token.lowercased().hasPrefix("г"), v >= 1000, v <= 2200, v == v.rounded() { continue }
            return .measurement(value: v, unit: unit, text: ns.substring(with: m.range))
        }
        return nil
    }
}

// MARK: - Пересчёт единиц

enum UnitsConverter {
    /// Строки результата: «72 °F = 22,2 °C». Имперские единицы переводятся в метрические и наоборот.
    static func convert(value v: Double, unit: String) -> [String] {
        func f(_ x: Double) -> String { format(x) }
        switch unit {
        case "F": return ["\(f(v)) °F = \(f((v - 32) * 5 / 9)) °C"]
        case "C": return ["\(f(v)) °C = \(f(v * 9 / 5 + 32)) °F"]
        case "mi": return ["\(f(v)) mi = \(f(v * 1.609344)) км"]
        case "ft": return ["\(f(v)) ft = \(f(v * 0.3048)) м"]
        case "in": return ["\(f(v)) in = \(f(v * 2.54)) см"]
        case "yd": return ["\(f(v)) yd = \(f(v * 0.9144)) м"]
        case "lb": return ["\(f(v)) lb = \(f(v * 0.45359237)) кг"]
        case "oz": return ["\(f(v)) oz = \(f(v * 28.349523125)) г"]
        case "gal": return ["\(f(v)) gal (US) = \(f(v * 3.785411784)) л"]
        case "floz": return ["\(f(v)) fl oz = \(f(v * 29.5735295625)) мл"]
        case "mph": return ["\(f(v)) mph = \(f(v * 1.609344)) км/ч"]
        case "km": return ["\(f(v)) км = \(f(v / 1.609344)) mi"]
        case "m": return ["\(f(v)) м = \(f(v / 0.3048)) ft"]
        case "cm": return ["\(f(v)) см = \(f(v / 2.54)) in"]
        case "kg": return ["\(f(v)) кг = \(f(v / 0.45359237)) lb"]
        case "g": return ["\(f(v)) г = \(f(v / 28.349523125)) oz"]
        case "km/h": return ["\(f(v)) км/ч = \(f(v / 1.609344)) mph"]
        case "l": return ["\(f(v)) л = \(f(v / 3.785411784)) gal (US)"]
        default: return []
        }
    }

    static func format(_ x: Double, maxFraction: Int = 2) -> String {
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "ru_RU")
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

    /// Строки результата: сумма в рублях, а для рублей — в долларах и евро.
    static func lines(amount: Double, currency: String, rates: [String: Double]) -> [String] {
        let fmt = { (x: Double) in UnitsConverter.format(x, maxFraction: 2) }
        if currency == "RUB" {
            var out: [String] = []
            if let usd = rates["USD"] { out.append("\(fmt(amount)) ₽ ≈ \(fmt(amount / usd)) $") }
            if let eur = rates["EUR"] { out.append("\(fmt(amount)) ₽ ≈ \(fmt(amount / eur)) €") }
            return out
        }
        guard let r = rates[currency] else { return [] }
        return ["\(fmt(amount)) \(currency) ≈ \(fmt(amount * r)) ₽"]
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
