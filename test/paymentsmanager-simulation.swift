import Foundation

@main
struct PaymentsManagerSimulationTests {
    static func main() {
        precondition(manualRate("5,5225") == Decimal(string: "5.5225"))
        precondition(manualRate("5.5225") == Decimal(string: "5.5225"))
        precondition(manualRate("0") == nil)
        precondition(manualRate("5,2,3") == nil)
        precondition(manualRate("5.") == nil)
        precondition(manualRate("5.1234567890123") == nil)
        let rate = manualRate("5.5225")!
        precondition(simulationTotal([Decimal(string: "1000")!], rate: rate) == Decimal(string: "5522.50"))
        precondition(simulationTotal([Decimal(string: "0.01")!, Decimal(string: "0.01")!], rate: rate) == Decimal(string: "0.12"))
        precondition(simulationTotal([], rate: rate) == nil)
        precondition(paymentEstimate(cents: 100_000, rate: rate) == Decimal(string: "5522.50"))
        precondition(paymentEstimate(cents: 100_000, rate: nil) == nil)
    }
}
