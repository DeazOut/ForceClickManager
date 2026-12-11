import Foundation

struct WordMatch: Equatable {
    /// Диапазон в UTF-16 (как у NSString и Accessibility API).
    let range: NSRange
    /// Слово без мягких переносов и без переноса строки внутри слова.
    let text: String
}

/// Находит слово по позиции символа. Работает с индексами UTF-16, как Accessibility API.
enum WordFinder {
    static let maxWordLength = 120

    private static let coreSet: CharacterSet = {
        var s = CharacterSet.letters
        s.formUnion(.decimalDigits)
        s.formUnion(.nonBaseCharacters)
        return s
    }()
    private static let hyphens: Set<Character> = ["-", "\u{2010}", "\u{2011}"]
    private static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{02BC}"]
    private static let softHyphen: Character = "\u{00AD}"

    // MARK: - Классы символов

    private static func char(_ ns: NSString, _ r: NSRange) -> Character? {
        guard r.location != NSNotFound, r.length > 0 else { return nil }
        return ns.substring(with: r).first
    }

    static func isCore(_ c: Character?) -> Bool {
        guard let c, let scalar = c.unicodeScalars.first else { return false }
        return coreSet.contains(scalar)
    }

    private static func isLowercaseLetter(_ c: Character?) -> Bool {
        guard let c else { return false }
        return c.isLetter && c.isLowercase
    }

    /// Соединители внутри слова: дефис, апостроф, &, мягкий перенос.
    private static func isJoiner(_ c: Character?) -> Bool {
        guard let c else { return false }
        return hyphens.contains(c) || apostrophes.contains(c) || c == "&" || c == softHyphen
    }

    // MARK: - Навигация по составным символам

    private static func composed(_ ns: NSString, at i: Int) -> NSRange? {
        guard i >= 0, i < ns.length else { return nil }
        return ns.rangeOfComposedCharacterSequence(at: i)
    }

    private static func before(_ ns: NSString, _ i: Int) -> NSRange? {
        guard i > 0 else { return nil }
        return ns.rangeOfComposedCharacterSequence(at: i - 1)
    }

    // MARK: - Поиск

    static func word(in string: String, at utf16Index: Int) -> WordMatch? {
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        let idx = min(max(utf16Index, 0), ns.length - 1)

        // Указатель на правой половине последней буквы может дать индекс следующего символа.
        var startRange: NSRange
        if let r = composed(ns, at: idx), isCore(char(ns, r)) {
            startRange = r
        } else if let r = before(ns, idx), isCore(char(ns, r)) {
            startRange = r
        } else {
            return nil
        }

        var lo = startRange.location
        var hi = NSMaxRange(startRange)

        // Влево
        while let p = before(ns, lo) {
            let pc = char(ns, p)
            if isCore(pc) { lo = p.location; continue }
            if isJoiner(pc), let pp = before(ns, p.location), isCore(char(ns, pp)) {
                lo = pp.location; continue
            }
            // Перенос строки внутри слова: «информа-\nция»
            if let br = lineBreakHyphenation(ns, endingBefore: lo), isLowercaseLetter(char(ns, composed(ns, at: lo) ?? NSRange(location: NSNotFound, length: 0))) {
                lo = br; continue
            }
            break
        }

        // Вправо
        while let n = composed(ns, at: hi) {
            let nc = char(ns, n)
            if isCore(nc) { hi = NSMaxRange(n); continue }
            if isJoiner(nc), let nn = composed(ns, at: NSMaxRange(n)), isCore(char(ns, nn)) {
                hi = NSMaxRange(nn); continue
            }
            if let resume = lineBreakHyphenation(ns, startingAt: hi) {
                hi = resume; continue
            }
            break
        }

        // Хвостовые + и # для C++, C#, F#.
        var tail = 0
        while tail < 2, let n = composed(ns, at: hi), let c = char(ns, n), c == "+" || c == "#" {
            hi = NSMaxRange(n); tail += 1
        }
        if tail > 0, isCore(char(ns, composed(ns, at: hi) ?? NSRange(location: NSNotFound, length: 0))) {
            // «a+b» — это не C++; откатываем.
            hi -= tail
        }

        let range = NSRange(location: lo, length: hi - lo)
        guard range.length > 0, range.length <= maxWordLength * 2 else { return nil }
        let text = clean(ns.substring(with: range))
        guard !text.isEmpty, text.count <= maxWordLength else { return nil }
        return WordMatch(range: range, text: text)
    }

    /// Если с позиции `i` начинается «-\n» + строчная буква, возвращает индекс этой буквы.
    private static func lineBreakHyphenation(_ ns: NSString, startingAt i: Int) -> Int? {
        guard let h = composed(ns, at: i), let hc = char(ns, h), hyphens.contains(hc) else { return nil }
        var j = NSMaxRange(h)
        guard let nl = composed(ns, at: j), let nlc = char(ns, nl), nlc.isNewline else { return nil }
        j = NSMaxRange(nl)
        guard let letter = composed(ns, at: j), isLowercaseLetter(char(ns, letter)) else { return nil }
        return j
    }

    /// Если перед позицией `i` стоят «буква-\n», возвращает индекс этой буквы.
    private static func lineBreakHyphenation(_ ns: NSString, endingBefore i: Int) -> Int? {
        guard let nl = before(ns, i), let nlc = char(ns, nl), nlc.isNewline,
              let h = before(ns, nl.location), let hc = char(ns, h), hyphens.contains(hc),
              let letter = before(ns, h.location), isCore(char(ns, letter))
        else { return nil }
        return letter.location
    }

    private static func clean(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\u{00AD}", with: "")
        out = out.replacingOccurrences(of: "[-\u{2010}\u{2011}]\\r?\\n", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "[-\u{2010}\u{2011}]\\r", with: "", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Выбор между выделением и словом под указателем.
enum SelectionPolicy {
    /// Указатель внутри выделения, если индекс символа под ним попадает в непустой диапазон.
    static func pointerIsInsideSelection(selection: NSRange?, characterIndex: Int) -> Bool {
        guard let s = selection, s.location != NSNotFound, s.length > 0 else { return false }
        return characterIndex >= s.location && characterIndex < s.location + s.length
    }

    /// Проверка по длинам трёх отрезков (для WebKit-маркеров, где нет числовых индексов):
    /// точка лежит между началом и концом, если |начало…точка| + |точка…конец| == |начало…конец|.
    static func pointIsBetween(startToPoint: Int, pointToEnd: Int, startToEnd: Int) -> Bool {
        guard startToEnd > 0 else { return false }
        return startToPoint + pointToEnd == startToEnd
    }
}

/// Предложение вокруг слова — для режима «Добавлять предложение вокруг слова».
enum SentenceFinder {
    static func sentence(in string: String, containing range: NSRange, maxLength: Int = 300) -> String? {
        let ns = string as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= ns.length else { return nil }
        var found: String?
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .bySentences) { sub, subRange, _, stop in
            if range.location >= subRange.location, range.location < NSMaxRange(subRange) {
                found = sub
                stop.pointee = true
            }
        }
        guard var s = found else { return nil }
        s = SearchURLBuilder.normalize(s)
        if s.count > maxLength { s = String(s.prefix(maxLength)) + "…" }
        let word = SearchURLBuilder.normalize(ns.substring(with: range))
        return s.isEmpty || s == word ? nil : s
    }
}
