import Foundation

func manualRate(_ input: String) -> Decimal? {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: ",", with: ".")
    guard value.range(of: #"^[0-9]{1,18}(\.[0-9]{1,12})?$"#, options: .regularExpression) != nil,
          let rate = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
          rate > 0 else { return nil }
    return rate
}

func paymentEstimate(cents: Int64, rate: Decimal?) -> Decimal? {
    guard let rate else { return nil }
    return simulationTotal([Decimal(cents) / 100], rate: rate)
}

func simulationTotal(_ amounts: [Decimal], rate: Decimal) -> Decimal? {
    guard !amounts.isEmpty, rate > 0 else { return nil }
    var total = Decimal.zero
    for amount in amounts {
        var amount = amount
        var rate = rate
        var exact = Decimal.zero
        guard NSDecimalMultiply(&exact, &amount, &rate, .plain) == .noError else { return nil }
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &exact, 2, .plain)
        guard rounded <= Decimal(Int64.max) / 100 - total else { return nil }
        total += rounded
    }
    return total
}
