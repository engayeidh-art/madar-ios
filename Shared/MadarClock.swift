import Foundation

/// 24-hour clock for native screens, widgets and notifications.
/// Output is always `HH:mm` with Latin digits (08:00, 17:30). Inputs may be
/// 24-hour, 12-hour with AM/PM, or Arabic ص/م. Other words are left as they are.
public enum MadarClock {
    /// Arabic locale forced onto a 24-hour clock and Latin digits, for any
    /// system time picker the native UI presents.
    public static let locale: Locale = {
        var parts = Locale.Components(identifier: "ar")
        parts.hourCycle = .zeroToTwentyThree
        parts.numberingSystem = Locale.NumberingSystem("latn")
        return Locale(components: parts)
    }()

    public static func display(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return normalizeText(trimmed)
    }

    /// `hour` and `minute` of a `Date`, as `HH:mm`.
    public static func string(from date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return format(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    public static func normalizeText(_ text: String) -> String {
        let folded = latinDigits(text)
        return padBare(replaceMarked(folded))
    }

    // MARK: parsing

    private static func format(hour: Int, minute: Int) -> String {
        String(format: "%02d:%02d", hour, minute)
    }

    /// 12-hour hour + marker → 0...23. Without a marker, `hour` is already 0...23.
    static func to24(hour: Int, minute: Int, marker: String?) -> (Int, Int)? {
        guard (0...59).contains(minute) else { return nil }
        guard let marker else {
            guard (0...23).contains(hour) else { return nil }
            return (hour, minute)
        }
        let token = marker.trimmingCharacters(in: .whitespaces).uppercased()
        let isPM = token == "PM" || token == "م"
        let isAM = token == "AM" || token == "ص"
        guard isAM || isPM, (1...12).contains(hour) else { return nil }
        var h = hour % 12
        if isPM { h += 12 }
        return (h, minute)
    }

    private static func latinDigits(_ text: String) -> String {
        let map: [Character: Character] = [
            "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4",
            "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
            "۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4",
            "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9",
        ]
        return String(text.map { map[$0] ?? $0 })
    }

    /// `5:30 PM`, `5:30 م`, `8 ص` — not `5 مهام` (the letter continues a word).
    private static let marked = try! NSRegularExpression(
        pattern: #"(?<!\d)(\d{1,2})(?::(\d{2}))?\s*(AM|PM|am|pm|ص|م)(?![\u0600-\u06FFA-Za-z])"#
    )
    private static let bare = try! NSRegularExpression(
        pattern: #"(?<!\d)(\d{1,2}):(\d{2})(?!\d)"#
    )

    private static func replaceMarked(_ text: String) -> String {
        replace(text, regex: marked) { hour, minute, marker in
            guard let hm = to24(hour: hour, minute: minute, marker: marker) else { return nil }
            return format(hour: hm.0, minute: hm.1)
        }
    }

    private static func padBare(_ text: String) -> String {
        replace(text, regex: bare) { hour, minute, _ in
            guard let hm = to24(hour: hour, minute: minute, marker: nil) else { return nil }
            return format(hour: hm.0, minute: hm.1)
        }
    }

    private static func replace(
        _ text: String,
        regex: NSRegularExpression,
        convert: (Int, Int, String?) -> String?
    ) -> String {
        let original = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: original.length))
        guard !matches.isEmpty else { return text }
        var out = text
        for match in matches.reversed() {
            guard let hour = groupInt(original, match.range(at: 1)) else { continue }
            let minute: Int
            if match.range(at: 2).location == NSNotFound {
                minute = 0
            } else if let parsed = groupInt(original, match.range(at: 2)) {
                minute = parsed
            } else {
                continue
            }
            guard let span = Range(match.range, in: out) else { continue }
            let marker = match.numberOfRanges > 3 && match.range(at: 3).location != NSNotFound
                ? original.substring(with: match.range(at: 3))
                : nil
            guard let next = convert(hour, minute, marker) else { continue }
            out.replaceSubrange(span, with: next)
        }
        return out
    }

    private static func groupInt(_ ns: NSString, _ range: NSRange) -> Int? {
        guard range.location != NSNotFound else { return nil }
        return Int(ns.substring(with: range))
    }
}
