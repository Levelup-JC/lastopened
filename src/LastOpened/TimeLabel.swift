import Foundation

/// "今天 22:41" / "昨天 09:12" / "3 天前" / "12月2日", always with a clock time.
enum TimeLabel {
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static let full: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    static func describe(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "未打开过" }
        let time = clock.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) {
            return "今天 \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(time)"
        }
        let startOfDate = calendar.startOfDay(for: date)
        let startOfNow = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: startOfDate, to: startOfNow).day ?? 0
        if days > 1, days < 7 {
            return "\(days) 天前 \(time)"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return monthDay.string(from: date)
        }
        return full.string(from: date)
    }

    static func opened(_ date: Date?) -> String {
        guard date != nil else { return "未打开过" }
        return "打开 \(describe(date))"
    }

    static func modified(_ date: Date?) -> String {
        guard let date else { return "修改时间未知" }
        return "修改 \(describe(date))"
    }
}
