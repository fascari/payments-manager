import Foundation

@main
struct MonthlyUITests {
    static func main() {
        precondition(dateFallsInMonth("2026-12-02", month: "2026-12"))
        precondition(!dateFallsInMonth("2026-11-02", month: "2026-12"))
        precondition(!dateFallsInMonth("2026-12-32", month: "2026-12"))
        precondition(!dateFallsInMonth("2025-02-29", month: "2025-02"))
        precondition(dateFallsInMonth("2024-02-29", month: "2024-02"))
        precondition(day(from: "2026-12-02") != nil)
        precondition(isoDay(day(from: "2026-12-02")!) == "2026-12-02")

        let prior = MonthEntry(id: "prior", paymentID: 1, usd: 1_310_833, brl: 7_302_334, missingBRL: true, prior: true)
        let dated = MonthEntry(id: "dated", paymentID: 1, date: "2026-12-02", usd: 1_000_000, brl: 5_573_121)
        precondition(recordedUSD([prior], payment: 1) == 1_310_833)
        precondition(entryHeadroom(recurring: 1_000_000, recorded: 1_310_833) == 0)
        precondition(entryHeadroom(recurring: 1_310_833, recorded: 1_310_833) == 0)
        precondition(maxEditableUSD(recurring: 1_000_000, recorded: 1_310_833, previous: 1_000_000) == 1_000_000)
        precondition(entryFits(recurring: 1_000_000, recorded: 1_310_833, previous: 1_000_000, next: 999_999))
        precondition(!entryFits(recurring: 1_000_000, recorded: 1_310_833, previous: 1_000_000, next: 1_000_001))
        precondition(!entryFits(recurring: 1_000, recorded: 1_000, previous: 0, next: 1))
        precondition(entryFits(recurring: 1_000, recorded: 400, previous: 400, next: 1_000))
        precondition(!entryFits(recurring: 1_000, recorded: 400, previous: 400, next: 1_001))

        precondition(splitAmountFits(
            usd: 1_000_000, brl: 5_573_121, priorUSD: prior.usd, priorBRL: prior.brl, priorMissing: prior.missing_brl
        ))
        precondition(!splitAmountFits(
            usd: prior.usd, brl: 5_573_121, priorUSD: prior.usd, priorBRL: prior.brl, priorMissing: true
        ))
        precondition(splitAmountFits(
            usd: prior.usd, brl: prior.brl, priorUSD: prior.usd, priorBRL: prior.brl, priorMissing: true
        ))
        precondition(!splitAmountFits(
            usd: 1_000, brl: 30_000, priorUSD: 8_000, priorBRL: 30_000, priorMissing: false
        ))
        precondition(splitAmountFits(
            usd: 1_000, brl: 30_000, priorUSD: 8_000, priorBRL: 30_000, priorMissing: true
        ))
        precondition(dated.date == "2026-12-02")
        precondition(prior.prior)
        precondition(prior.date.isEmpty)
        precondition(prior.lacksBRL)
        precondition(!dated.lacksBRL)
    }
}
