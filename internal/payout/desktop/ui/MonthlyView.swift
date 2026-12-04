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
    let receipt: String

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
    let receipt: String
}

private final class MonthlyPresentation: ObservableObject {
    @Published var editor: EntryForm?
    @Published var splitting: SplitForm?
    @Published var removing: MonthEntry?
    @Published var confirmingReset = false
    @Published var pickingReceipt: UInt64?
    @Published var receiptDrafts: [UInt64: Date] = [:]
    var receiptAnchors: [UInt64: String] = [:]
    var resetToken: String?
    var monthToken = ""
}

@MainActor
struct MonthlyView: View {
    @ObservedObject var draft: PaymentsManagerModel
    @StateObject private var presentation = MonthlyPresentation()

    var body: some View {
        if let month = draft.monthly {
            VStack(alignment: .leading, spacing: 8) {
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
                    "Os saques e a data de recebimento na Higlobe vão para o Histórico. Os valores mensais padrão continuam.",
                    "Withdrawals and the Higlobe receipt date move to History. Recurring amounts stay."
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
        draft.conceal((Decimal(cents) / 100).formatted(.currency(code: "BRL").locale(language)))
    }

    private func dollars(_ cents: Int64) -> String {
        draft.conceal((Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(language)) + " USD")
    }

    private func monthActions(_ month: MonthlySummary) -> some View {
        let active = !month.rows.isEmpty || month.settled?.values.contains(true) == true || month.received?.isEmpty == false
        return HStack {
            Spacer()
            Button(draft.text("Limpar mês", "Clear month")) {
                presentation.resetToken = month.token
                presentation.confirmingReset = true
            }
            .buttonStyle(PaymentsManagerPill())
            .disabled(!active)
        }
    }

    private func paymentCard(_ payment: SavedPayment, month: MonthlySummary) -> some View {
        let entries = month.entries(for: payment)
        let recorded = recordedUSD(entries, payment: payment.id)
        let remaining = entryHeadroom(recurring: payment.cents, recorded: recorded)
        let settled = month.isSettled(payment)
        let over = recorded > payment.cents
        let finished = remaining == 0 && !over
        let received = month.receivedDate(payment) != nil
        let name = payment.name ?? draft.text("Pagamento \(payment.id)", "Payment \(payment.id)")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(PaymentsManagerChrome.ink)
                    if finished {
                        Text(draft.text("Ciclo encerrado", "Finished this cycle"))
                            .font(.system(size: 12))
                            .foregroundColor(PaymentsManagerChrome.accent)
                    } else if settled {
                        Text(draft.text("Quitado neste mês", "Settled this month"))
                            .font(.system(size: 12))
                            .foregroundColor(PaymentsManagerChrome.muted)
                    } else if entries.isEmpty {
                        Text(draft.text("Nenhum saque neste mês.", "No withdrawals this month."))
                            .font(.system(size: 12))
                            .foregroundColor(PaymentsManagerChrome.muted)
                    }
                }
                Spacer(minLength: 8)
                Button(draft.text("Registrar saque", "Record withdrawal")) {
                    presentation.editor = EntryForm(
                        id: UUID().uuidString, payment: payment, current: nil, token: month.token,
                        month: month.month, recorded: recorded, settled: settled,
                        receipt: month.receivedDate(payment) ?? ""
                    )
                }
                .buttonStyle(PaymentsManagerPill(filled: true, compact: true))
                .disabled(!received || settled || remaining == 0)
                .help(recordHelp(received: received, settled: settled, remaining: remaining))
            }
            receiptRow(payment, month: month, entries: entries)
            HStack(alignment: .top, spacing: 12) {
                metric(draft.text("Padrão mensal", "Recurring amount"), dollars(payment.cents))
                metric(draft.text("Já sacado", "Withdrawn"), dollars(recorded))
                metric(draft.text("Restante estimado", "Estimated remaining"), dollars(remaining), emphasized: true)
                metric(draft.text("BRL recebido", "BRL proceeds"), proceedsLabel(entries))
                metric(draft.text("Estimativa em BRL", "Estimate in BRL"), estimate(payment), emphasized: true)
            }
            if over {
                Text(draft.text(
                    "Os saques passam do valor mensal em \(dollars(recorded - payment.cents)). Corrija ou remova um saque para registrar outro.",
                    "Withdrawals exceed the recurring amount by \(dollars(recorded - payment.cents)). Correct or remove one before recording another."
                ))
                .font(.system(size: 12))
                .foregroundColor(.orange)
            }
            if finished {
                Text(draft.text(
                    "No próximo mês, informe a data de recebimento na Higlobe para recomeçar.",
                    "Next month, set the Higlobe receipt date to start again."
                ))
                .font(.system(size: 12))
                .foregroundColor(PaymentsManagerChrome.accent)
            }
            if entries.contains(where: \.lacksBRL) {
                Text(draft.text("Há saque sem BRL informado.", "A withdrawal has no BRL amount."))
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
            }
            ForEach(entries) { entry in
                entryRow(entry, payment: payment, month: month)
            }
        }
        .paymentsmanagerCard(padding: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func estimate(_ payment: SavedPayment) -> String {
        guard let result = paymentEstimate(cents: payment.cents, rate: draft.rate) else { return "—" }
        return draft.conceal(result.formatted(.currency(code: "BRL").locale(language)))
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
        let brl = entry.brl.map(money) ?? draft.text("BRL não informado", "BRL not recorded")
        return HStack(alignment: .center, spacing: 8) {
            Text(entry.prior ? draft.text("Saldo anterior", "Prior balance") : displayDate(entry.date))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(PaymentsManagerChrome.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(dollars(entry.usd))
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundColor(PaymentsManagerChrome.ink)
            Text(brl)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(entry.lacksBRL ? .orange : PaymentsManagerChrome.accent)
            if entry.prior && entry.usd > 0 {
                Button(draft.text("Separar saque", "Split withdrawal")) {
                    presentation.splitting = SplitForm(
                        prior: entry, entryID: UUID().uuidString, payment: payment,
                        token: month.token, month: month.month, receipt: month.receivedDate(payment) ?? ""
                    )
                }
                .buttonStyle(PaymentsManagerPill(compact: true))
            }
            Button(draft.text("Editar", "Edit")) {
                presentation.editor = EntryForm(
                    id: entry.id, payment: payment, current: entry, token: month.token,
                    month: month.month, recorded: recorded, settled: month.isSettled(payment),
                    receipt: month.receivedDate(payment) ?? ""
                )
            }
            .buttonStyle(PaymentsManagerPill(compact: true))
            Button(draft.text("Remover", "Remove"), role: .destructive) {
                presentation.monthToken = month.token
                presentation.removing = entry
            }
            .buttonStyle(PaymentsManagerPill(color: .orange, compact: true))
        }
        .accessibilityElement(children: .combine)
    }

    private func displayDate(_ iso: String) -> String {
        guard let date = day(from: iso) else { return iso }
        return formatted(date)
    }

    private func formatted(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(language))
    }

    private func receiptPopover(_ payment: SavedPayment, month: MonthlySummary, entries: [MonthEntry]) -> Binding<Bool> {
        Binding {
            presentation.pickingReceipt == payment.id
        } set: { presented in
            if presented {
                presentation.pickingReceipt = payment.id
                return
            }
            let closing = presentation.pickingReceipt == payment.id
            presentation.pickingReceipt = nil
            if closing {
                commitReceipt(payment, month: month, entries: entries)
            }
        }
    }

    private func recordHelp(received: Bool, settled: Bool, remaining: Int64) -> String {
        if !received {
            return draft.text(
                "Informe a data de recebimento na Higlobe antes de registrar um saque.",
                "Set the Higlobe receipt date before recording a withdrawal."
            )
        }
        if remaining == 0 || settled {
            return draft.text("Não há restante neste mês.", "Nothing remains this month.")
        }
        return ""
    }

    private func receiptRow(_ payment: SavedPayment, month: MonthlySummary, entries: [MonthEntry]) -> some View {
        let stored = month.receivedDate(payment)
        return HStack(spacing: 8) {
            Text(draft.text("Recebido na Higlobe", "Received in Higlobe"))
                .font(.system(size: 12))
                .foregroundColor(PaymentsManagerChrome.muted)
            if let stored {
                Text(displayDate(stored))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(PaymentsManagerChrome.ink)
                receiptButton(draft.text("Alterar", "Change"), payment: payment, month: month, entries: entries)
                if entries.isEmpty {
                    Button(draft.text("Limpar data", "Clear date")) {
                        draft.setReceipt(date: "", payment: payment, token: month.token) { _ in }
                    }
                    .buttonStyle(PaymentsManagerPill(compact: true))
                }
            } else {
                receiptButton(draft.text("Informar data", "Set date"), payment: payment, month: month, entries: entries)
            }
            Spacer(minLength: 0)
        }
    }

    private func receiptButton(
        _ title: String,
        payment: SavedPayment,
        month: MonthlySummary,
        entries: [MonthEntry]
    ) -> some View {
        Button(title) {
            openReceipt(payment.id, stored: month.receivedDate(payment), entries: entries)
        }
        .buttonStyle(PaymentsManagerPill(compact: true))
        .popover(isPresented: receiptPopover(payment, month: month, entries: entries)) {
            receiptCalendar(payment, month: month, entries: entries)
        }
    }

    private func receiptCalendar(_ payment: SavedPayment, month: MonthlySummary, entries: [MonthEntry]) -> some View {
        let limit = receiptLimit(entries)
        return DatePicker(
            draft.text("Data", "Date"),
            selection: receiptSelection(payment, month: month, entries: entries),
            in: ...limit,
            displayedComponents: .date
        )
        .datePickerStyle(.graphical)
        .labelsHidden()
        .frame(width: 280)
        .padding(12)
        .environment(\.locale, language)
        .background(PaymentsManagerChrome.card)
    }

    private func openReceipt(_ paymentID: UInt64, stored: String?, entries: [MonthEntry]) {
        let limit = receiptLimit(entries)
        let seed = min(day(from: stored ?? "") ?? limit, limit)
        var drafts = presentation.receiptDrafts
        drafts[paymentID] = seed
        presentation.receiptDrafts = drafts
        presentation.receiptAnchors[paymentID] = isoDay(seed)
        presentation.pickingReceipt = paymentID
    }

    private func commitReceipt(_ payment: SavedPayment, month: MonthlySummary, entries: [MonthEntry]) {
        let limit = receiptLimit(entries)
        let selected = min(presentation.receiptDrafts[payment.id] ?? limit, limit)
        let iso = isoDay(selected)
        guard iso != month.receivedDate(payment), !draft.busy else { return }
        draft.setReceipt(date: iso, payment: payment, token: month.token) { _ in }
    }

    private func receiptLimit(_ entries: [MonthEntry]) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let earliest = entries.compactMap { entry -> Date? in
            guard !entry.prior else { return nil }
            return day(from: entry.date).map { calendar.startOfDay(for: $0) }
        }.min()
        let day = min(earliest ?? today, today)
        return calendar.date(byAdding: DateComponents(day: 1, second: -1), to: day) ?? day
    }

    private func receiptSelection(_ payment: SavedPayment, month: MonthlySummary, entries: [MonthEntry]) -> Binding<Date> {
        let limit = receiptLimit(entries)
        return Binding {
            min(presentation.receiptDrafts[payment.id] ?? limit, limit)
        } set: { newValue in
            let chosen = min(newValue, limit)
            var drafts = presentation.receiptDrafts
            drafts[payment.id] = chosen
            presentation.receiptDrafts = drafts
            let iso = isoDay(chosen)
            guard iso != presentation.receiptAnchors[payment.id] else { return }
            presentation.receiptAnchors[payment.id] = iso
            let panel = presentation
            DispatchQueue.main.async {
                panel.pickingReceipt = nil
                self.commitReceipt(payment, month: month, entries: entries)
            }
        }
    }

    private func metric(_ title: String, _ value: String, emphasized: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(emphasized ? PaymentsManagerChrome.accent : PaymentsManagerChrome.muted)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(emphasized ? PaymentsManagerChrome.accent : PaymentsManagerChrome.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private func fieldCaption(_ title: String) -> some View {
    Text(title)
        .font(.system(size: 12))
        .foregroundColor(PaymentsManagerChrome.muted)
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
    @ObservedObject var draft: PaymentsManagerModel
    let form: EntryForm
    @StateObject private var fields = EntryFields()
    @FocusState private var focusedAmount: AmountField?

    private var usd: Int64? { draft.cents(fields.amount) }
    private var proceeds: OptionalCents { draft.optionalCents(fields.proceeds) }
    private var cap: Int64 {
        maxEditableUSD(recurring: form.payment.cents, recorded: form.recorded, previous: form.previousUSD)
    }
    private var remaining: Int64 { entryHeadroom(recurring: form.payment.cents, recorded: form.recorded) }
    private var datedISO: String { isoDay(fields.date) }
    private var dateTooEarly: Bool { !form.receipt.isEmpty && datedISO < form.receipt }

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
        if dated && dateTooEarly { return nil }
        if dated && !form.creating && !dateFallsInMonth(datedISO, month: form.month) { return nil }
        return MonthEntry(
            id: form.id, paymentID: form.payment.id, date: form.creating || form.current?.prior == true ? "" : datedISO,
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
                if dateTooEarly {
                    Text(draft.text(
                        "A data do saque é anterior ao recebimento na Higlobe.",
                        "The withdrawal date is before the Higlobe receipt date."
                    ))
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            } else if form.current?.prior == true {
                Text(draft.text("Saldo anterior, sem data.", "Prior balance, with no date."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                DatePicker(draft.text("Data", "Date"), selection: $fields.date, displayedComponents: .date)
                if !dateFallsInMonth(datedISO, month: form.month) {
                    Text(draft.text("A data precisa ser neste mês.", "The date must be in this month."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if dateTooEarly {
                    Text(draft.text(
                        "A data do saque é anterior ao recebimento na Higlobe.",
                        "The withdrawal date is before the Higlobe receipt date."
                    ))
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }
            fieldCaption(draft.text("Valor sacado em USD", "Withdrawn amount in USD"))
            TextField(draft.text("0,00", "0.00"), text: $fields.amount)
                .focused($focusedAmount, equals: .usd)
                .paymentsmanagerFieldChrome(unit: "USD", concealed: conceal(fields.amount, equals: .usd))
                .accessibilityLabel(draft.text("Valor sacado em USD", "Withdrawn amount in USD"))
            fieldCaption(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"))
            TextField(draft.text("0,00", "0.00"), text: $fields.proceeds)
                .focused($focusedAmount, equals: .brl)
                .paymentsmanagerFieldChrome(unit: "R$", concealed: conceal(fields.proceeds, equals: .brl))
                .accessibilityLabel(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"))
            if case .value = proceeds {
                Toggle(draft.text("O BRL informado não cobre o saque inteiro", "The recorded BRL does not cover the whole withdrawal"), isOn: $fields.missing)
            }
            if let error = draft.error {
                Text(paymentsmanagerError(draft, error)).font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                Button(draft.text("Cancelar", "Cancel"), role: .cancel) { dismiss() }
                    .buttonStyle(PaymentsManagerPill())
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
                .buttonStyle(PaymentsManagerPill(filled: true))
                .keyboardShortcut(.defaultAction)
                .disabled(entry == nil || draft.busy)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(PaymentsManagerChrome.page)
        .foregroundColor(PaymentsManagerChrome.ink)
        .onAppear {
            draft.editingWithdrawal = true
            guard let current = form.current else { return }
            fields.amount = input(current.usd)
            fields.proceeds = current.brl.map(input) ?? ""
            fields.missing = current.missing_brl
            if let date = day(from: current.date) { fields.date = date }
        }
        .onChange(of: draft.amountsVisible) { visible in
            if !visible { focusedAmount = nil }
        }
        .onDisappear { draft.editingWithdrawal = false }
    }

    private func dollars(_ cents: Int64) -> String {
        let locale = Locale(identifier: draft.portuguese ? "pt_BR" : "en_US")
        return draft.conceal((Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(locale)) + " USD")
    }

    private func conceal(_ text: String, equals field: AmountField) -> Bool {
        !draft.amountsVisible && focusedAmount != field && !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func input(_ cents: Int64) -> String {
        draft.keypadText(String(format: "%lld.%02lld", cents / 100, abs(cents % 100)))
    }
}

@MainActor
private struct SplitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: PaymentsManagerModel
    let form: SplitForm
    @StateObject private var fields = EntryFields()
    @FocusState private var focusedAmount: AmountField?

    private var usd: Int64? { draft.cents(fields.amount) }
    private var proceeds: OptionalCents { draft.optionalCents(fields.proceeds) }
    private var brl: Int64?? {
        switch proceeds {
        case .blank: return .some(nil)
        case .value(let cents): return .some(cents)
        case .invalid: return nil
        }
    }
    private var splitDay: String { isoDay(fields.date) }
    private var dateTooEarly: Bool { !form.receipt.isEmpty && splitDay < form.receipt }
    private var valid: Bool {
        guard let usd, let brl else { return false }
        return dateFallsInMonth(splitDay, month: form.month) && !dateTooEarly && splitAmountFits(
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
            if !dateFallsInMonth(splitDay, month: form.month) {
                Text(draft.text("A data precisa ser neste mês.", "The date must be in this month."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if dateTooEarly {
                Text(draft.text(
                    "A data do saque é anterior ao recebimento na Higlobe.",
                    "The withdrawal date is before the Higlobe receipt date."
                ))
                .font(.caption)
                .foregroundStyle(.orange)
            }
            fieldCaption(draft.text("Valor sacado em USD", "Withdrawn amount in USD"))
            TextField(draft.text("0,00", "0.00"), text: $fields.amount)
                .focused($focusedAmount, equals: .usd)
                .paymentsmanagerFieldChrome(unit: "USD", concealed: conceal(fields.amount, equals: .usd))
                .accessibilityLabel(draft.text("Valor sacado em USD", "Withdrawn amount in USD"))
            fieldCaption(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"))
            TextField(draft.text("0,00", "0.00"), text: $fields.proceeds)
                .focused($focusedAmount, equals: .brl)
                .paymentsmanagerFieldChrome(unit: "R$", concealed: conceal(fields.proceeds, equals: .brl))
                .accessibilityLabel(draft.text("BRL recebido (opcional)", "BRL proceeds (optional)"))
            if let error = draft.error {
                Text(paymentsmanagerError(draft, error)).font(.footnote).foregroundStyle(.orange)
            }
            HStack {
                Button(draft.text("Cancelar", "Cancel"), role: .cancel) { dismiss() }
                    .buttonStyle(PaymentsManagerPill())
                Spacer()
                Button(draft.text("Separar saque", "Split withdrawal")) {
                    guard valid, let usd, let brl else { return }
                    let entry = MonthEntry(
                        id: form.entryID, paymentID: form.prior.payment_id, date: splitDay,
                        usd: usd, brl: brl, missingBRL: brl == nil
                    )
                    draft.splitPrior(form.prior, entry: entry, token: form.token) { if $0 { dismiss() } }
                }
                .buttonStyle(PaymentsManagerPill(filled: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!valid || draft.busy)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(PaymentsManagerChrome.page)
        .foregroundColor(PaymentsManagerChrome.ink)
        .onAppear { draft.editingWithdrawal = true }
        .onChange(of: draft.amountsVisible) { visible in
            if !visible { focusedAmount = nil }
        }
        .onDisappear { draft.editingWithdrawal = false }
    }

    private func dollars(_ cents: Int64) -> String {
        let locale = Locale(identifier: draft.portuguese ? "pt_BR" : "en_US")
        return draft.conceal((Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(locale)) + " USD")
    }

    private func conceal(_ text: String, equals field: AmountField) -> Bool {
        !draft.amountsVisible && focusedAmount != field && !text.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

private enum AmountField: Hashable {
    case usd
    case brl
}
