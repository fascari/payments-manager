import Combine
import SwiftUI

private struct EntryForm: Identifiable {
    let id: String
    let payment: SavedPayment
    let current: MonthEntry?
    let token: String
    let month: String
    let recorded: Int64
    let settled: Bool

    var creating: Bool { current == nil }
    var previousUSD: Int64 { current?.usd ?? 0 }
}

private struct SplitForm: Identifiable {
    let id = UUID()
    let prior: MonthEntry
    let entryID: String
    let payment: SavedPayment
    let token: String
    let month: String
}

private final class MonthlyPresentation: ObservableObject {
    @Published var editor: EntryForm?
    @Published var splitting: SplitForm?
    @Published var removing: MonthEntry?
    @Published var confirmingReset = false
    var resetToken: String?
    var monthToken = ""
}

@MainActor
struct MonthlyView: View {
    @ObservedObject var draft: ConverterModel
    @StateObject private var presentation = MonthlyPresentation()

    var body: some View {
        if let month = draft.monthly {
            VStack(alignment: .leading, spacing: 12) {
                monthActions(month)
                if draft.monthlyPayments.isEmpty {
                    Text(draft.text("Adicione um pagamento para registrar saques.", "Add a payment to record withdrawals."))
                        .foregroundStyle(.secondary)
                }
                ForEach(draft.monthlyPayments, id: \.id) { payment in
                    paymentCard(payment, month: month)
                }
            }
            .disabled(draft.busy)
            .sheet(item: $presentation.editor) { form in
                EntryEditor(draft: draft, form: form)
            }
            .sheet(item: $presentation.splitting) { form in
                SplitEditor(draft: draft, form: form)
            }
            .alert(draft.text("Remover este saque?", "Remove this withdrawal?"), isPresented: removingPresented) {
                Button(draft.text("Cancelar", "Cancel"), role: .cancel) { presentation.removing = nil }
                Button(draft.text("Remover", "Remove"), role: .destructive) {
                    guard let entry = presentation.removing else { return }
                    draft.removeEntry(entry, token: presentation.monthToken) { _ in }
                    presentation.removing = nil
                }
            } message: {
                Text(draft.text("O total do mês será recalculado.", "The monthly total will be recalculated."))
            }
            .alert(draft.text("Limpar os saques deste mês?", "Clear this month's withdrawals?"), isPresented: $presentation.confirmingReset) {
                Button(draft.text("Cancelar", "Cancel"), role: .cancel) { presentation.resetToken = nil }
                Button(draft.text("Limpar", "Clear"), role: .destructive) {
                    if let token = presentation.resetToken { draft.resetMonth(token: token) }
                    presentation.resetToken = nil
                }
            } message: {
                Text(draft.text(
                    "Os saques vão para o Histórico. Os valores mensais padrão continuam.",
                    "Withdrawals move to History. Recurring amounts stay."
                ))
            }
        }
        if draft.trackingUnavailable {
            Text(draft.text("Não foi possível ler os saques do mês.", "Could not read monthly withdrawals."))
                .foregroundStyle(.orange)
        }
    }

    private var removingPresented: Binding<Bool> {
        Binding {
            presentation.removing != nil
        } set: { presented in
            if !presented { presentation.removing = nil }
        }
    }

    private var language: Locale { Locale(identifier: draft.portuguese ? "pt_BR" : "en_US") }

    private func money(_ cents: Int64) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "BRL").locale(language))
    }

    private func dollars(_ cents: Int64) -> String {
        (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(language)) + " USD"
    }

    private func monthActions(_ month: MonthlySummary) -> some View {
        let active = !month.rows.isEmpty || month.settled?.values.contains(true) == true
        return HStack {
            Spacer()
            Button(draft.text("Limpar mês", "Clear month")) {
                presentation.resetToken = month.token
                presentation.confirmingReset = true
            }
            .buttonStyle(.bordered)
            .disabled(!active)
        }
    }

    private func paymentCard(_ payment: SavedPayment, month: MonthlySummary) -> some View {
        let entries = month.entries(for: payment)
        let recorded = recordedUSD(entries, payment: payment.id)
        let remaining = entryHeadroom(recurring: payment.cents, recorded: recorded)
        let settled = month.isSettled(payment)
        let over = recorded > payment.cents
        let name = payment.name ?? draft.text("Pagamento \(payment.id)", "Payment \(payment.id)")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline)
                    if settled {
                        Label(draft.text("Quitado neste mês", "Settled this month"), systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button(settled ? draft.text("Reabrir neste mês", "Reopen this month") : draft.text("Quitar neste mês", "Settle this month")) {
                    draft.setSettled(!settled, payment: payment, token: month.token) { _ in }
                }
                .buttonStyle(.bordered)
            }
            LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 8) {
                metric(draft.text("Padrão mensal", "Recurring amount"), dollars(payment.cents))
                metric(draft.text("Já sacado", "Withdrawn"), dollars(recorded))
                metric(draft.text("Restante estimado", "Estimated remaining"), dollars(remaining))
                metric(draft.text("BRL recebido", "BRL proceeds"), proceedsLabel(entries))
            }
            if over {
                Text(draft.text(
                    "Os saques passam do valor mensal em \(dollars(recorded - payment.cents)). Corrija ou remova um saque para registrar outro.",
                    "Withdrawals exceed the recurring amount by \(dollars(recorded - payment.cents)). Correct or remove one before recording another."
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
            if entries.contains(where: \.lacksBRL) {
                Text(draft.text("Há saque sem BRL informado.", "A withdrawal has no BRL amount."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if entries.isEmpty {
                Text(draft.text("Nenhum saque neste mês.", "No withdrawals this month."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                entryRow(entry, payment: payment, month: month)
            }
            HStack {
                Spacer()
                Button(draft.text("Registrar saque", "Record withdrawal")) {
                    presentation.editor = EntryForm(
                        id: UUID().uuidString, payment: payment, current: nil, token: month.token,
                        month: month.month, recorded: recorded, settled: settled
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(settled || remaining == 0)
                .help(remaining == 0 ? draft.text("Não há restante neste mês.", "Nothing remains this month.") : "")
            }
        }
        .converterCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func proceedsLabel(_ entries: [MonthEntry]) -> String {
        let known = entries.compactMap(\.brl)
        guard !known.isEmpty else { return "—" }
        let total = known.reduce(Int64.zero) { partial, value in
            let (sum, overflow) = partial.addingReportingOverflow(value)
            return overflow ? Int64.max : sum
        }
        return money(total)
    }

    private func entryRow(_ entry: MonthEntry, payment: SavedPayment, month: MonthlySummary) -> some View {
        let recorded = recordedUSD(month.entries(for: payment), payment: payment.id)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.prior ? draft.text("Saldo anterior", "Prior balance") : displayDate(entry.date))
                    .font(.subheadline.weight(.semibold))
                Text(dollars(entry.usd)).monospacedDigit()
                Text(entry.brl.map(money) ?? draft.text("BRL não informado", "BRL not recorded"))
                    .font(.caption)
                    .foregroundStyle(entry.lacksBRL ? .orange : .secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if entry.prior && entry.usd > 0 {
                Button(draft.text("Separar saque", "Split withdrawal")) {
                    presentation.splitting = SplitForm(
                        prior: entry, entryID: UUID().uuidString, payment: payment,
                        token: month.token, month: month.month
                    )
                }
                .buttonStyle(.bordered)
            }
            Button(draft.text("Editar", "Edit")) {
                presentation.editor = EntryForm(
                    id: entry.id, payment: payment, current: entry, token: month.token,
                    month: month.month, recorded: recorded, settled: month.isSettled(payment)
                )
            }
            .buttonStyle(.bordered)
            Button(draft.text("Remover", "Remove"), role: .destructive) {
                presentation.monthToken = month.token
                presentation.removing = entry
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private func displayDate(_ iso: String) -> String {
        guard let date = day(from: iso) else { return iso }
        return date.formatted(.dateTime.day().month(.abbreviated).year().locale(language))
    }

    private var metricColumns: [GridItem] {
        [GridItem(.flexible()), GridItem(.flexible())]
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private final class EntryFields: ObservableObject {
    @Published var amount = ""
    @Published var proceeds = ""
    @Published var missing = false
    @Published var date = Date()
}

@MainActor
private struct EntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: ConverterModel
    let form: EntryForm
    @StateObject private var fields = EntryFields()

    private var usd: Int64? { draft.cents(fields.amount) }
    private var proceeds: OptionalCents { draft.optionalCents(fields.proceeds) }
    private var cap: Int64 {
        maxEditableUSD(recurring: form.payment.cents, recorded: form.recorded, previous: form.previousUSD)
    }
    private var remaining: Int64 { entryHeadroom(recurring: form.payment.cents, recorded: form.recorded) }

    private var entry: MonthEntry? {
        guard let usd, entryFits(recurring: form.payment.cents, recorded: form.recorded, previous: form.previousUSD, next: usd) else {
            return nil
        }
        if form.creating && form.settled { return nil }
        let brl: Int64?
        switch proceeds {
        case .blank:
            brl = nil
        case .value(let cents):
            brl = cents
        case .invalid:
            return nil
        }
        let dated = form.current?.prior != true
        let iso = isoDay(fields.date)
        if dated && !form.creating && !dateFallsInMonth(iso, month: form.month) { return nil }
        return MonthEntry(
            id: form.id, paymentID: form.payment.id, date: form.creating || form.current?.prior == true ? "" : iso,
            usd: usd, brl: brl, missingBRL: brl == nil || fields.missing
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(form.creating ? draft.text("Registrar saque", "Record withdrawal") : draft.text("Editar saque", "Edit withdrawal"))
                .font(.title2.bold())
            if let name = form.payment.name { Text(name).foregroundStyle(.secondary) }
            Text(draft.text("Restante do mês: \(dollars(remaining))", "Remaining this month: \(dollars(remaining))"))
                .font(.subheadline.monospacedDigit())
            if !form.creating {
                Text(draft.text("Máximo deste saque: \(dollars(cap))", "Maximum for this withdrawal: \(dollars(cap))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if form.creating {
                Text(draft.text("A data registrada é a de hoje.", "The recorded date is today."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if form.current?.prior == true {
                Text(draft.text("Saldo anterior, sem data.", "Prior balance, with no date."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                DatePicker(draft.text("Data", "Date"), selection: $fields.date, displayedComponents: .date)
                if !dateFallsInMonth(isoDay(fields.date), month: form.month) {
                    Text(draft.text("A data precisa ser neste mês.", "The date must be in this month."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            TextField(draft.text("Valor sacado em USD", "Withdrawn amount in USD"), text: $fields.amount)
                .accessibilityLabel(draft.text("Valor sacado em USD", "Withdrawn amount in USD"))
            TextField(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"), text: $fields.proceeds)
                .accessibilityLabel(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"))
            if case .value = proceeds {
                Toggle(draft.text("O BRL informado não cobre o saque inteiro", "The recorded BRL does not cover the whole withdrawal"), isOn: $fields.missing)
            }
            if let error = draft.error {
                Text(converterError(draft, error)).font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                Button(draft.text("Cancelar", "Cancel"), role: .cancel) { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button(form.creating ? draft.text("Registrar saque", "Record withdrawal") : draft.text("Salvar correção", "Save correction")) {
                    guard let entry else { return }
                    let finish: (Bool) -> Void = { if $0 { dismiss() } }
                    if form.creating {
                        draft.createEntry(entry, token: form.token, done: finish)
                    } else {
                        draft.editEntry(entry, token: form.token, done: finish)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(entry == nil || draft.busy)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 460)
        .onAppear {
            draft.editingWithdrawal = true
            guard let current = form.current else { return }
            fields.amount = input(current.usd)
            fields.proceeds = current.brl.map(input) ?? ""
            fields.missing = current.missing_brl
            if let date = day(from: current.date) { fields.date = date }
        }
        .onDisappear { draft.editingWithdrawal = false }
    }

    private func dollars(_ cents: Int64) -> String {
        let locale = Locale(identifier: draft.portuguese ? "pt_BR" : "en_US")
        return (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(locale)) + " USD"
    }

    private func input(_ cents: Int64) -> String {
        draft.keypadText(String(format: "%lld.%02lld", cents / 100, abs(cents % 100)))
    }
}

@MainActor
private struct SplitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: ConverterModel
    let form: SplitForm
    @StateObject private var fields = EntryFields()

    private var usd: Int64? { draft.cents(fields.amount) }
    private var proceeds: OptionalCents { draft.optionalCents(fields.proceeds) }
    private var brl: Int64?? {
        switch proceeds {
        case .blank: return .some(nil)
        case .value(let cents): return .some(cents)
        case .invalid: return nil
        }
    }
    private var valid: Bool {
        guard let usd, let brl else { return false }
        return dateFallsInMonth(isoDay(fields.date), month: form.month) && splitAmountFits(
            usd: usd, brl: brl, priorUSD: form.prior.usd, priorBRL: form.prior.brl, priorMissing: form.prior.missing_brl
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.text("Separar saque do saldo anterior", "Split a withdrawal from prior balance"))
                .font(.title2.bold())
            Text(draft.text(
                "O total do mês não muda. O saldo anterior diminui e o saque com data aparece separado.",
                "The monthly total stays the same. Prior balance decreases and the dated withdrawal appears on its own."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(draft.text("Saldo anterior: \(dollars(form.prior.usd))", "Prior balance: \(dollars(form.prior.usd))"))
                .monospacedDigit()
            DatePicker(draft.text("Data", "Date"), selection: $fields.date, displayedComponents: .date)
            if !dateFallsInMonth(isoDay(fields.date), month: form.month) {
                Text(draft.text("A data precisa ser neste mês.", "The date must be in this month."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            TextField(draft.text("Valor sacado em USD", "Withdrawn amount in USD"), text: $fields.amount)
            TextField(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"), text: $fields.proceeds)
            if let error = draft.error {
                Text(converterError(draft, error)).font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                Button(draft.text("Cancelar", "Cancel"), role: .cancel) { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button(draft.text("Separar saque", "Split withdrawal")) {
                    guard valid, let usd, let brl else { return }
                    let entry = MonthEntry(
                        id: form.entryID, paymentID: form.prior.payment_id, date: isoDay(fields.date),
                        usd: usd, brl: brl, missingBRL: brl == nil
                    )
                    draft.splitPrior(form.prior, entry: entry, token: form.token) { if $0 { dismiss() } }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!valid || draft.busy)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 460)
        .onAppear { draft.editingWithdrawal = true }
        .onDisappear { draft.editingWithdrawal = false }
    }

    private func dollars(_ cents: Int64) -> String {
        let locale = Locale(identifier: draft.portuguese ? "pt_BR" : "en_US")
        return (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(locale)) + " USD"
    }
}
