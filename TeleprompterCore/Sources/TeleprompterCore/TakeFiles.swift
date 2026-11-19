import Foundation

/// Where takes go: `Documents/<dd_MM_yyyy>/take(N).mov`, dated by the day Start was tapped.
public enum TakeFiles {
    public static let movieExtension = "mov"

    /// The date folder name for a take started at `date`, such as `07_11_2026`.
    public static func dayFolderName(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        return String(format: "%02d_%02d_%04d", parts.day ?? 0, parts.month ?? 0, parts.year ?? 0)
    }

    public static func dayFolder(in documents: URL, for date: Date, timeZone: TimeZone = .current) -> URL {
        documents.appendingPathComponent(dayFolderName(for: date, timeZone: timeZone), isDirectory: true)
    }

    /// `take(3)` for 3.
    public static func takeID(_ number: Int) -> String {
        "take(\(number))"
    }

    /// The take number in a file name such as `take(3).mov`, or nil.
    public static func takeNumber(in name: String) -> Int? {
        let stem = (name as NSString).deletingPathExtension
        guard stem.hasPrefix("take("), stem.hasSuffix(")") else {
            return nil
        }
        let digits = stem.dropFirst("take(".count).dropLast()
        guard !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit), let number = Int(digits), number > 0 else {
            return nil
        }
        return number
    }

    /// One past the highest take number among `existing` file names. 1 when the folder
    /// has no takes. A binned take was never saved, so its number goes to the next take.
    public static func nextTakeNumber(existing: [String]) -> Int {
        (existing.compactMap(takeNumber(in:)).max() ?? 0) + 1
    }

    public static func movieName(_ id: String) -> String {
        "\(id).\(movieExtension)"
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        ("0"..."9").contains(self)
    }
}
