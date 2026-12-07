import Foundation

func intervalSeconds(_ value: String?) -> TimeInterval? {
    guard let value, let unit = value.last, let amount = Double(value.dropLast()), amount > 0 else { return nil }
    switch unit {
    case "s": return amount
    case "m": return amount * 60
    case "h": return amount * 3600
    default: return nil
    }
}

// The network is often down for a few seconds after a wake.
let wakeRetryDelays: [TimeInterval] = [10, 30]
