import SwiftUI

@MainActor
struct HistoryView: View {
    @ObservedObject var draft: ConverterModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if draft.history.isEmpty {
                    Text(draft.text(
                        "Os meses encerrados aparecem aqui. Limpar o mês, ou virar o calendário, guarda os saques nesta lista.",
                        "Closed months show up here. Clear the month, or let the calendar change, and the withdrawals stay in this list."
                    ))
                    .foregroundStyle(.secondary)
                }
                ForEach(draft.history, id: \.token) { month in
                    archived(month)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
        }
    }

    private var language: Locale { Locale(identifier: draft.portuguese ? "pt_BR" : "en_US") }

    private func archived(_ month: MonthlySummary) -> some View {
        let rows = month.rows
        let known = rows.compactMap(\.brl)
        return VStack(alignment: .leading, spacing: 10) {
            Text(monthTitle(month.month)).font(.headline)
            HStack(alignment: .top) {
                figure(draft.text("Total sacado neste mês", "Withdrawn this month"), dollars(sum(rows.map(\.usd))))
                figure(
                    draft.text("BRL recebido informado", "Recorded BRL proceeds"),
                    known.isEmpty ? "—" : money(sum(known))
                )
            }
            if rows.contains(where: \.lacksBRL) {
                Text(draft.text("Há saque sem BRL informado.", "A withdrawal has no BRL amount."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ForEach(draft.monthlyPayments, id: \.id) { payment in
                let entries = month.entries(for: payment)
                if !entries.isEmpty || month.isSettled(payment) {
                    paymentRows(payment, entries: entries, settled: month.isSettled(payment))
                }
            }
        }
        .converterCard()
    }

    private func paymentRows(_ payment: SavedPayment, entries: [MonthEntry], settled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(payment.name ?? draft.text("Pagamento \(payment.id)", "Payment \(payment.id)"))
                    .font(.subheadline.weight(.semibold))
                if settled {
                    Text(draft.text("Quitado", "Settled"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.prior ? draft.text("Saldo anterior", "Prior balance") : displayDate(entry.date))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(dollars(entry.usd)).monospacedDigit()
                    Text(entry.brl.map { money($0) } ?? "—").monospacedDigit()
                }
                .font(.caption)
            }
        }
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sum(_ values: [Int64]) -> Int64 {
        values.reduce(Int64.zero) { partial, value in
            let (total, overflow) = partial.addingReportingOverflow(value)
            return overflow ? Int64.max : total
        }
    }

    private func money(_ cents: Int64) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "BRL").locale(language))
    }

    private func dollars(_ cents: Int64) -> String {
        (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(language)) + " USD"
    }

    private func monthTitle(_ month: String) -> String {
        guard month.count == 7, let year = Int(month.prefix(4)), let value = Int(month.suffix(2)) else { return month }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = value
        components.day = 1
        guard let date = components.date else { return month }
        return date.formatted(.dateTime.month(.wide).year().locale(language))
    }

    private func displayDate(_ iso: String) -> String {
        let parts = iso.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else {
            return iso
        }
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = year
        components.month = month
        components.day = day
        guard let date = components.date else { return iso }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(language))
    }
}
