import Foundation

struct MonthEntry: Codable, Equatable, Identifiable {
    var id: String
    var payment_id: UInt64
    var date: String = ""
    var usd: Int64 = 0
    var brl: Int64?
    var missing_brl = false
    var prior_balance = false

    var prior: Bool { prior_balance }
    var lacksBRL: Bool { missing_brl || brl == nil }

    enum CodingKeys: String, CodingKey {
        case id, payment_id, date, usd, brl, missing_brl, prior_balance
    }

    init(id: String, paymentID: UInt64, date: String = "", usd: Int64, brl: Int64? = nil, missingBRL: Bool = false, prior: Bool = false) {
        self.id = id
        payment_id = paymentID
        self.date = date
        self.usd = usd
        self.brl = brl
        missing_brl = missingBRL
        prior_balance = prior
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        payment_id = try values.decode(UInt64.self, forKey: .payment_id)
        date = try values.decodeIfPresent(String.self, forKey: .date) ?? ""
        usd = try values.decodeIfPresent(Int64.self, forKey: .usd) ?? 0
        brl = try values.decodeIfPresent(Int64.self, forKey: .brl)
        missing_brl = try values.decodeIfPresent(Bool.self, forKey: .missing_brl) ?? false
        prior_balance = try values.decodeIfPresent(Bool.self, forKey: .prior_balance) ?? false
    }
}

func dateFallsInMonth(_ iso: String, month: String) -> Bool {
    guard iso.count == 10, month.count == 7, iso.hasPrefix(month + "-") else { return false }
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    guard let date = formatter.date(from: iso) else { return false }
    return formatter.string(from: date) == iso
}

func isoDay(_ date: Date, calendar: Calendar = .current) -> String {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

func day(from iso: String, calendar: Calendar = .current) -> Date? {
    guard dateFallsInMonth(iso, month: String(iso.prefix(7))) else { return nil }
    let parts = iso.split(separator: "-").map(String.init)
    guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
        return nil
    }
    var components = DateComponents()
    components.calendar = calendar
    components.timeZone = calendar.timeZone
    components.year = year
    components.month = month
    components.day = day
    return components.date
}

func recordedUSD(_ entries: [MonthEntry], payment: UInt64) -> Int64 {
    var total: Int64 = 0
    for entry in entries where entry.payment_id == payment {
        let (sum, overflow) = total.addingReportingOverflow(entry.usd)
        if overflow { return Int64.max }
        total = sum
    }
    return total
}

func entryHeadroom(recurring: Int64, recorded: Int64) -> Int64 {
    max(0, recurring - recorded)
}

func maxEditableUSD(recurring: Int64, recorded: Int64, previous: Int64) -> Int64 {
    let others = recorded - previous
    return max(previous, max(0, recurring - others))
}

func entryFits(recurring: Int64, recorded: Int64, previous: Int64, next: Int64) -> Bool {
    next > 0 && next <= maxEditableUSD(recurring: recurring, recorded: recorded, previous: previous)
}

func splitAmountFits(usd: Int64, brl: Int64?, priorUSD: Int64, priorBRL: Int64?, priorMissing: Bool) -> Bool {
    guard usd > 0, usd <= priorUSD else { return false }
    if usd == priorUSD {
        if let priorBRL {
            return brl == priorBRL
        }
        return brl == nil
    }
    if brl == nil && (priorBRL == nil || priorMissing) {
        return true
    }
    guard let brl, let priorBRL, brl >= 0, brl <= priorBRL else { return false }
    if brl == priorBRL {
        return priorMissing
    }
    return true
}
