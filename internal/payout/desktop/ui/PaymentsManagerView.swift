import AppKit

import Combine
import SwiftUI

enum KeypadTarget: Identifiable {
    case payment(UUID)
    case simulation

    var id: String {
        switch self {
        case .payment(let id): return id.uuidString
        case .simulation: return "simulation"
        }
    }
}

private struct MonthFit: Equatable {
    var content: CGFloat = 0
    var viewport: CGFloat = 0
    var width: CGFloat = 0
}

private struct MonthFitKey: PreferenceKey {
    static var defaultValue = MonthFit()

    static func reduce(value: inout MonthFit, nextValue: () -> MonthFit) {
        let next = nextValue()
        if next.content > 0 { value.content = next.content }
        if next.viewport > 0 { value.viewport = next.viewport }
        if next.width > 0 { value.width = next.width }
    }
}

@MainActor
struct PaymentsManagerView: View {
    private enum Section: Hashable {
        case month
        case history
        case settings
        case simulation
    }

    private enum Field: Hashable {
        case name(UUID)
        case amount(UUID)
        case simulation
        case vet

        var payment: UUID? {
            switch self {
            case .name(let id), .amount(let id): return id
            case .simulation, .vet: return nil
            }
        }
    }
    @ObservedObject var draft: PaymentsManagerModel
    @FocusState private var focusedField: Field?
    @StateObject private var sectionSelection = SectionSelection()
    @StateObject private var monthChrome = MonthChrome()

    private var language: Locale { Locale(identifier: draft.portuguese ? "pt_BR" : "en_US") }

    private var total: Decimal? {
        guard let rate = draft.rate, !draft.payments.isEmpty else { return nil }
        let amounts = draft.payments.compactMap { draft.amount($0.amount) }
        let results = amounts.compactMap { converted($0, rate: rate) }
        let total = results.reduce(Decimal.zero, +)
        guard results.count == amounts.count, total <= Decimal(Int64.max) / 100 else { return nil }
        return total
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            summary
            if let error = draft.error {
                HStack(spacing: 8) {
                    Text(errorMessage(error)).font(.system(size: 12)).foregroundColor(.orange)
                    if error == "month-conflict" || error == "month-unknown" || error == "entry-conflict" || error == "entry-not-found" {
                        Button(draft.text("Recarregar saques", "Reload withdrawals")) { draft.syncMonth() }
                            .buttonStyle(PaymentsManagerPill())
                    }
                    if error == "conflict" {
                        Button(draft.text("Descartar e recarregar", "Discard and reload")) { draft.reload() }
                            .buttonStyle(PaymentsManagerPill())
                    }
                }
            }
            tabBar
            sectionContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 700, minHeight: 480, alignment: .topLeading)
        .background(PaymentsManagerChrome.page)
        .tint(PaymentsManagerChrome.accent)
        .sheet(item: $draft.keypad) { target in
            NumericKeypad(
                value: keypadValue(target),
                portuguese: draft.portuguese,
                title: draft.text("Teclado numérico", "Numeric keypad"),
                clearTitle: draft.text("Limpar", "Clear"),
                doneTitle: draft.text("Concluir", "Done"),
                valuePrefix: draft.text("Valor: ", "Amount: "),
                deleteLabel: draft.text("Apagar último caractere", "Delete the last character"),
                normalize: draft.keypadText
            ) {
                draft.keypad = nil
                if case .payment(let id) = target { draft.save(id) }
            }
            .tint(PaymentsManagerChrome.accent)
        }
        .onChange(of: focusedField) { new in
            if let old = previousFocus.field?.payment, old != new?.payment, draft.keypad == nil {
                draft.save(old)
            }
            previousFocus.field = new
        }
        .onChange(of: draft.amountsVisible) { visible in
            if !visible {
                if draft.busy, let id = focusedField?.payment {
                    previousFocus.pendingPrivacySave = id
                }
                focusedField = nil
                let target = draft.keypad
                draft.keypad = nil
                if case .payment(let id) = target {
                    if draft.busy {
                        previousFocus.pendingPrivacySave = id
                    } else {
                        draft.save(id)
                    }
                }
            }
        }
        .onChange(of: draft.busy) { busy in
            if !busy, let id = previousFocus.pendingPrivacySave {
                previousFocus.pendingPrivacySave = nil
                draft.save(id)
            }
        }
        .onChange(of: draft.providerName) { _ in
            sectionSelection.selected = showsMonthlySection ? .month : .settings
        }
        .onAppear {
            NSApp.appearance = NSAppearance(named: .darkAqua)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in draft.syncMonth() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            draft.reloadAmounts()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            draft.reloadAmounts()
            draft.syncMonth()
        }
        .onChange(of: sectionSelection.selected) { _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .paymentsmanagerRefit, object: nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .paymentsmanagerScrollIndicator)) { note in
            let show = note.userInfo?["show"] as? Bool ?? false
            if monthChrome.showsIndicator != show { monthChrome.showsIndicator = show }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            if !draft.ready || showsMonthlySection {
                tab(draft.text("Este mês", "This month"), .month)
                tab(draft.text("Histórico", "History"), .history)
            }
            tab(draft.text("Simulação", "Simulation"), .simulation)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(draft.text("Seção", "Section"))
    }

    private func tab(_ title: String, _ section: Section) -> some View {
        Button(title) { sectionSelection.selected = section }
            .buttonStyle(PaymentsManagerPill(filled: sectionSelection.selected == section))
    }

    private var settingsTab: some View {
        let title = draft.text("Ajustes", "Settings")
        return Button {
            sectionSelection.selected = sectionSelection.selected == .settings ? .month : .settings
        } label: {
            Image(systemName: "gearshape")
                .frame(width: 16, height: 16)
        }
        .buttonStyle(PaymentsManagerPill(filled: sectionSelection.selected == .settings))
        .help(title)
        .accessibilityLabel(title)
    }

    @StateObject private var previousFocus = PreviousFocus()

    private final class PreviousFocus: ObservableObject {
        var field: Field?
        var pendingPrivacySave: UUID?
    }

    private final class SectionSelection: ObservableObject {
        @Published var selected = Section.month
    }

    private final class MonthChrome: ObservableObject {
        @Published var showsIndicator = false
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Payments Manager")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(PaymentsManagerChrome.ink)
                Text("\(draft.providerName)  ·  \(draft.paymentCurrency) → BRL")
                    .font(.system(size: 13))
                    .foregroundColor(PaymentsManagerChrome.muted)
            }
            Spacer(minLength: 8)
            Button {
                draft.toggleAmounts()
            } label: {
                Image(systemName: draft.amountsVisible ? "eye.slash" : "eye")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(PaymentsManagerPill())
            .help(amountVisibilityLabel)
            .accessibilityLabel(amountVisibilityLabel)
            settingsTab
            Button(draft.text("Atualizar cotação", "Update rate")) { draft.refresh() }
                .buttonStyle(PaymentsManagerPill(filled: true))
                .disabled(!draft.ready || draft.busy)
        }
    }

    private var amountVisibilityLabel: String {
        draft.amountsVisible
            ? draft.text("Ocultar valores", "Hide amounts")
            : draft.text("Mostrar valores", "Show amounts")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if let month = draft.monthly {
                    Text(monthTitle(month.month))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(PaymentsManagerChrome.muted)
                }
                Text(estimateLabel)
                    .font(.system(size: 12))
                    .foregroundColor(PaymentsManagerChrome.muted)
            }
            Text(estimate.map(money) ?? "—")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(PaymentsManagerChrome.accent)
            HStack(alignment: .top, spacing: 12) {
                if let month = draft.monthly {
                    monthFigure(draft.text("Total sacado neste mês", "Withdrawn this month"), dollars(monthWithdrawn(month)))
                    monthFigure(draft.text("BRL recebido informado", "Recorded BRL proceeds"), monthProceeds(month))
                }
                rateLabel(draft.text("Taxa efetiva", "Effective rate"), value: draft.rate, unit: draft.currency)
                rateLabel(draft.text("Dólar comercial", "USD/BRL market rate"), value: draft.market, unit: "USD")
                if let checked = draft.checked {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(draft.stale ? draft.text("Cotação desatualizada", "Rate is out of date") :
                             draft.text("Última consulta", "Last checked"))
                            .font(.system(size: 12))
                            .foregroundColor(draft.stale ? .orange : PaymentsManagerChrome.muted)
                        Text(checked.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(language)))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(PaymentsManagerChrome.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if draft.monthly?.rows.contains(where: \.lacksBRL) == true {
                Text(draft.text("Há saque sem BRL informado.", "A withdrawal has no BRL amount."))
                    .font(.system(size: 12))
                    .foregroundColor(.yellow)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PaymentsManagerChrome.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(PaymentsManagerChrome.line) }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch sectionSelection.selected {
        case .month:
            monthSection
        case .history:
            HistoryView(draft: draft)
        case .settings:
            paymentsSection
        case .simulation:
            simulationSection
        }
    }

    private var monthSection: some View {
        ScrollView(showsIndicators: monthChrome.showsIndicator) {
            VStack(alignment: .leading, spacing: 8) {
                MonthlyView(draft: draft)
                Text(draft.text("A cotação é uma referência e pode diferir da taxa no saque.",
                                "The quote is a reference and may differ from the withdrawal rate."))
                    .font(.system(size: 12))
                    .foregroundColor(PaymentsManagerChrome.muted)
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(
                    key: MonthFitKey.self,
                    value: MonthFit(content: proxy.size.height, width: proxy.size.width)
                )
            })
        }
        .background(GeometryReader { proxy in
            Color.clear.preference(key: MonthFitKey.self, value: MonthFit(viewport: proxy.size.height, width: proxy.size.width))
        })
        .onPreferenceChange(MonthFitKey.self) { fit in
            guard fit.width >= 600, fit.content > 1, fit.viewport > 1 else { return }
            let content = fit.content
            let viewport = fit.viewport
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .paymentsmanagerRefit,
                    object: nil,
                    userInfo: ["content": content, "viewport": viewport]
                )
            }
        }
    }

    private var paymentsSection: some View {
        ScrollView {
            paymentEditor
        }
    }

    private var simulationSection: some View {
        ScrollView {
            simulationCard
        }
    }

    private var estimateLabel: String {
        if draft.monthly != nil || draft.monthlyUnavailable {
            return draft.text("Restante estimado do mês", "Estimated remainder for the month")
        }
        return draft.text("Total mensal estimado", "Estimated monthly total")
    }

    private var estimate: Decimal? {
        if let monthly = draft.monthly { return monthly.estimate.map { Decimal($0) / 100 } }
        if draft.monthlyUnavailable { return nil }
        return total
    }

    private var showsMonthlySection: Bool {
        draft.monthly != nil || draft.monthlyUnavailable || draft.trackingUnavailable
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

    private func monthWithdrawn(_ month: MonthlySummary) -> Int64 {
        month.rows.reduce(Int64.zero) { partial, entry in
            let (sum, overflow) = partial.addingReportingOverflow(entry.usd)
            return overflow ? Int64.max : sum
        }
    }

    private func monthProceeds(_ month: MonthlySummary) -> String {
        let known = month.rows.compactMap(\.brl)
        guard !known.isEmpty else { return "—" }
        let total = known.reduce(Int64.zero) { partial, value in
            let (sum, overflow) = partial.addingReportingOverflow(value)
            return overflow ? Int64.max : sum
        }
        return money(Decimal(total) / 100)
    }

    private func dollars(_ cents: Int64) -> String {
        draft.conceal((Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(language)) + " USD")
    }

    private func concealField(_ text: String, equals field: Field) -> Bool {
        !draft.amountsVisible && focusedField != field && !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func monthFigure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12)).foregroundColor(PaymentsManagerChrome.muted)
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundColor(PaymentsManagerChrome.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ", " + value)
    }

    private func rateLabel(_ label: String, value: Decimal?, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 12)).foregroundColor(PaymentsManagerChrome.muted)
            Text(rateText(value, unit: unit))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(PaymentsManagerChrome.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var paymentEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(draft.text("Pagamentos mensais", "Monthly payments"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(PaymentsManagerChrome.ink)
                Spacer()
                if draft.removed != nil {
                    Button(draft.text("Desfazer remoção", "Undo removal")) { draft.undo() }
                        .buttonStyle(PaymentsManagerPill())
                }
                Button {
                    focusedField = .amount(draft.add())
                } label: {
                    Label(draft.text("Adicionar pagamento", "Add payment"), systemImage: "plus")
                }
                .buttonStyle(PaymentsManagerPill(filled: true))
            }
            VStack(spacing: 8) {
                HStack {
                    columnTitle(draft.text("Nome (opcional)", "Name (optional)")).frame(maxWidth: .infinity, alignment: .leading)
                    columnTitle(draft.text("Valor", "Amount")).frame(width: 196, alignment: .leading)
                    if !showsMonthlySection {
                        columnTitle(draft.text("Estimativa em BRL", "Estimate in BRL")).frame(width: 146, alignment: .trailing)
                    }
                    Color.clear.frame(width: 27, height: 1)
                }
                ForEach($draft.payments) { $payment in
                    let index = draft.payments.firstIndex { $0.id == payment.id } ?? 0
                    HStack {
                        TextField(draft.text("Pagamento", "Payment") + " \(index + 1)", text: $payment.name)
                            .focused($focusedField, equals: .name(payment.id))
                            .onSubmit { draft.save(payment.id) }
                            .paymentsmanagerFieldChrome()
                        HStack(spacing: 4) {
                            TextField(draft.text("0,00", "0.00"), text: $payment.amount)
                                .focused($focusedField, equals: .amount(payment.id))
                                .onSubmit { draft.save(payment.id) }
                                .paymentsmanagerFieldChrome(
                                    unit: draft.paymentCurrency,
                                    concealed: concealField(payment.amount, equals: .amount(payment.id))
                                )
                                .accessibilityLabel(draft.text("Valor em", "Amount in") + " " + draft.paymentCurrency)
                            keypadButton(
                                .payment(payment.id),
                                label: draft.text("Teclado do pagamento \(index + 1)", "Keypad for payment \(index + 1)")
                            )
                        }
                        .frame(width: 196)
                        if !showsMonthlySection {
                            Text(output(payment.amount))
                                .foregroundColor(draft.amount(payment.amount) != nil ? PaymentsManagerChrome.accent : PaymentsManagerChrome.muted)
                                .font(.system(size: 14, weight: .semibold))
                                .monospacedDigit()
                                .frame(width: 146, alignment: .trailing)
                        }
                        if draft.canSave(payment) {
                            Button {
                                draft.save(payment.id)
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .foregroundColor(PaymentsManagerChrome.accent)
                            .help(draft.text("Salvar pagamento", "Save payment"))
                        }
                        Button(role: .destructive) {
                            draft.remove(payment.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .foregroundColor(PaymentsManagerChrome.muted)
                        .frame(width: 27)
                        .help(draft.text("Remover pagamento", "Remove payment"))
                    }
                }
                if draft.payments.isEmpty {
                    Text(draft.text("Adicione um pagamento para calcular o total.", "Add a payment to calculate the total."))
                        .foregroundColor(PaymentsManagerChrome.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .paymentsmanagerCard(padding: 12)
        }
        .disabled(!draft.ready || draft.busy)
    }

    private var simulationCard: some View {
        let rate = manualRate(draft.manualVET)
        let amounts = draft.payments.compactMap { draft.amount($0.amount) }
        let result = rate.flatMap { amounts.count == draft.payments.count ? simulationTotal(amounts, rate: $0) : nil }
        let quick = output(draft.simulation)
        let vetUnit = draft.paymentCurrency.isEmpty ? "R$ / USD" : "R$ / \(draft.paymentCurrency)"
        return VStack(alignment: .leading, spacing: 8) {
            Text(draft.text("Simulação avulsa", "Quick simulation"))
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(PaymentsManagerChrome.ink)
            HStack(spacing: 8) {
                TextField(draft.text("0,00", "0.00"), text: $draft.simulation)
                    .focused($focusedField, equals: .simulation)
                    .accessibilityLabel(draft.text("Valor da simulação em ", "Simulation amount in ") + draft.paymentCurrency)
                    .onChange(of: draft.simulation) { [previous = draft.simulation] text in
                        let amount = text.trimmingCharacters(in: .whitespaces)
                        if amount.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789.,").inverted) != nil {
                            draft.simulation = previous
                        }
                    }
                    .paymentsmanagerFieldChrome(
                        unit: draft.paymentCurrency,
                        concealed: concealField(draft.simulation, equals: .simulation)
                    )
                keypadButton(.simulation, label: draft.text("Teclado da simulação", "Simulation keypad"))
            }
            if !draft.simulation.trimmingCharacters(in: .whitespaces).isEmpty {
                resultBar(quick, emphasize: quick != "—")
            }
            Text(draft.text("Simular com VET da Higlobe", "Simulate with Higlobe VET"))
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(PaymentsManagerChrome.ink)
                .padding(.top, 6)
            HStack(spacing: 8) {
                TextField(draft.text("Ex.: 5,5225", "e.g. 5.5225"), text: $draft.manualVET)
                    .focused($focusedField, equals: .vet)
                    .accessibilityLabel(draft.text("VET manual", "Manual VET"))
                    .paymentsmanagerFieldChrome(unit: vetUnit, concealed: concealField(draft.manualVET, equals: .vet))
                Button(draft.text("Limpar", "Clear")) { draft.manualVET = "" }
                    .buttonStyle(PaymentsManagerPill())
                    .disabled(draft.manualVET.isEmpty)
            }
            if !draft.manualVET.isEmpty && rate == nil {
                Text(draft.text("Informe uma VET positiva válida.", "Enter a valid positive VET."))
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
            }
            if rate != nil {
                ForEach(Array(draft.payments.enumerated()), id: \.element.id) { index, payment in
                    HStack {
                        Text(paymentTitle(payment, index: index))
                            .font(.system(size: 14))
                            .foregroundColor(PaymentsManagerChrome.ink)
                        Spacer(minLength: 8)
                        Text(rate.map { atRate(payment.amount, rate: $0) } ?? "—")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(PaymentsManagerChrome.accent)
                    }
                }
            }
            if !draft.manualVET.isEmpty {
                HStack {
                    Text(draft.text("Total simulado", "Simulated total"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(PaymentsManagerChrome.ink)
                    Spacer(minLength: 8)
                    Text(result.map(money) ?? "—")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(result == nil ? PaymentsManagerChrome.muted : PaymentsManagerChrome.accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(PaymentsManagerChrome.accent.opacity(result == nil ? 0.06 : 0.16)))
            }
            Text(draft.text(
                "Não entra no total. A VET é temporária e não altera a cotação ou a barra do SwiftBar.",
                "Excluded from the total. The VET is temporary and does not change the rate or the SwiftBar menu bar."
            ))
            .font(.system(size: 12))
            .foregroundColor(PaymentsManagerChrome.muted)
        }
        .paymentsmanagerCard(padding: 12)
    }

    private func paymentTitle(_ payment: Payment, index: Int) -> String {
        let name = payment.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            return draft.text("Pagamento", "Payment") + " \(index + 1)"
        }
        return name
    }

    private func atRate(_ input: String, rate: Decimal) -> String {
        guard let amount = draft.amount(input), let result = converted(amount, rate: rate) else { return "—" }
        return money(result)
    }

    private func resultBar(_ text: String, emphasize: Bool) -> some View {
        Text(text)
            .font(.system(size: 22, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundColor(emphasize ? PaymentsManagerChrome.accent : PaymentsManagerChrome.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(PaymentsManagerChrome.accent.opacity(emphasize ? 0.16 : 0.06)))
    }

    private func columnTitle(_ title: String) -> Text {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(PaymentsManagerChrome.muted)
    }

    private var calculatorIcon: some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 1)
                .frame(width: 8, height: 3)
            ForEach(0..<2) { _ in
                HStack(spacing: 2) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
        }
        .frame(width: 12, height: 16)
        .background(RoundedRectangle(cornerRadius: 2).strokeBorder(lineWidth: 1))
        .frame(width: 25, height: 23)
        .contentShape(Rectangle())
    }

    private func paymentAmount(_ id: UUID) -> Binding<String> {
        Binding {
            draft.payments.first { $0.id == id }?.amount ?? ""
        } set: { text in
            if let index = draft.payments.firstIndex(where: { $0.id == id }) {
                draft.payments[index].amount = text
            }
        }
    }

    private func keypadValue(_ target: KeypadTarget) -> Binding<String> {
        switch target {
        case .payment(let id): return paymentAmount(id)
        case .simulation: return $draft.simulation
        }
    }

    private func keypadButton(_ target: KeypadTarget, label: String) -> some View {
        Button {
            draft.keypad = target
        } label: {
            calculatorIcon
        }
        .buttonStyle(.plain)
        .foregroundColor(PaymentsManagerChrome.ink)
        .help(draft.text("Abrir teclado numérico", "Open numeric keypad"))
        .accessibilityLabel(label)
    }

    private func converted(_ amount: Decimal, rate: Decimal) -> Decimal? {
        var exact = amount * rate
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &exact, 2, .plain)
        guard rounded <= Decimal(Int64.max) / 100 else { return nil }
        return rounded
    }

    private func output(_ input: String) -> String {
        guard let rate = draft.rate, let amount = draft.amount(input),
              let result = converted(amount, rate: rate) else { return "—" }
        return money(result)
    }

    private func rateText(_ value: Decimal?, unit: String) -> String {
        guard let value else { return "—" }
        let formatted = value.formatted(.currency(code: "BRL").precision(.fractionLength(4)).locale(language)) + " / \(unit)"
        return draft.conceal(formatted)
    }

    private func money(_ value: Decimal) -> String {
        draft.conceal(value.formatted(.currency(code: "BRL").locale(language)))
    }

    private func errorMessage(_ error: String) -> String {
        paymentsmanagerError(draft, error)
    }
}

@MainActor
func paymentsmanagerError(_ draft: PaymentsManagerModel, _ error: String) -> String {
    switch error {
    case "rate": return draft.text("Falha ao consultar a cotação.", "Could not update the rate.")
    case "conflict": return draft.text("O pagamento mudou em outra janela.", "The payment changed in another window.")
    case "tracked": return draft.text("Limpe os saques deste pagamento antes de alterar o valor ou removê-lo.", "Clear this payment's withdrawals before changing its amount or removing it.")
    case "month-conflict": return draft.text("Os saques do mês mudaram. Confira os valores antes de tentar novamente.", "Monthly withdrawals changed. Check the values before trying again.")
    case "month-unknown": return draft.text("Não foi possível confirmar a alteração. Recarregue e confira os valores antes de tentar novamente.", "The change could not be confirmed. Reload and check the values before trying again.")
    case "invalid-withdrawal": return draft.text("Confira os valores do saque.", "Check the withdrawal amounts.")
    case "withdrawal-limit": return draft.text("O saque passa do restante do mês.", "The withdrawal exceeds the remaining amount for the month.")
    case "withdrawal-settled": return draft.text("Este pagamento já foi quitado neste mês.", "This payment is already settled this month.")
    case "receipt-required": return draft.text("Informe a data de recebimento na Higlobe antes de registrar um saque.", "Set the Higlobe receipt date before recording a withdrawal.")
    case "receipt-date": return draft.text("Confira a data de recebimento na Higlobe.", "Check the Higlobe receipt date.")
    case "entry-conflict": return draft.text("Este saque já foi registrado com outro valor. Recarregue antes de tentar de novo.", "This withdrawal was already recorded with different values. Reload before trying again.")
    case "entry-not-found": return draft.text("O saque não está mais neste mês.", "That withdrawal is no longer in this month.")
    case "install-in-progress": return draft.text("A atualização dos saques ainda não terminou. Tente de novo em instantes.", "The withdrawal update is not finished yet. Try again in a moment.")
    case "version": return draft.text("O Payments Manager e o plugin estão em versões diferentes.", "Payments Manager and the plugin have different versions.")
    case "pending": return draft.text("Conclua as edições antes de trocar de provedor.", "Finish editing before switching providers.")
    case "invalid": return draft.text("Confira o nome e o valor do pagamento.", "Check the payment name and amount.")
    case "privacy-write": return draft.text("Não foi possível salvar a privacidade. Os valores podem continuar visíveis.", "Could not save privacy settings. Amounts may still be visible.")
    case "privacy-refresh": return draft.text("Não foi possível atualizar a barra. Confira a visibilidade no menu do SwiftBar.", "Could not refresh the menu bar. Check visibility in the SwiftBar menu.")
    case "privacy-unconfirmed": return draft.text("Confira se o total também foi ocultado na barra do SwiftBar.", "Check that the total is also hidden in the SwiftBar menu bar.")
    default: return draft.text("Não foi possível acessar o estado do plugin.", "Could not access plugin state.")
    }
}

extension View {
    func paymentsmanagerCard(padding: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PaymentsManagerChrome.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(PaymentsManagerChrome.line) }
    }

    func paymentsmanagerFieldChrome(unit: String = "", concealed: Bool = false) -> some View {
        modifier(PaymentsManagerFieldChrome(unit: unit, concealed: concealed))
    }
}

enum PaymentsManagerChrome {
    static let page = Color(red: 18.0 / 255, green: 17.0 / 255, blue: 15.0 / 255)
    static let card = Color(red: 28.0 / 255, green: 27.0 / 255, blue: 25.0 / 255)
    static let accent = Color(red: 125.0 / 255, green: 206.0 / 255, blue: 196.0 / 255)
    static let ink = Color(red: 244.0 / 255, green: 242.0 / 255, blue: 238.0 / 255)
    static let muted = Color(red: 168.0 / 255, green: 162.0 / 255, blue: 158.0 / 255)
    static let buttonInk = Color(red: 28.0 / 255, green: 25.0 / 255, blue: 23.0 / 255)
    static let line = Color.white.opacity(0.08)
}

struct PaymentsManagerPill: ButtonStyle {
    var filled = false
    var color = PaymentsManagerChrome.ink
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        PaymentsManagerPillLabel(
            filled: filled,
            color: color,
            compact: compact,
            pressed: configuration.isPressed,
            label: AnyView(configuration.label)
        )
    }
}

private struct PaymentsManagerPillLabel: View {
    var filled: Bool
    var color: Color
    var compact: Bool
    var pressed: Bool
    var label: AnyView
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 4 : 6)
            .foregroundColor(filled ? PaymentsManagerChrome.buttonInk : color)
            .background(Capsule().fill(filled ? PaymentsManagerChrome.ink : Color.white.opacity(0.08)))
            .opacity(!isEnabled ? 0.4 : (pressed ? 0.75 : 1))
    }
}

private struct PaymentsManagerFieldChrome: ViewModifier {
    var unit: String
    var concealed: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if concealed {
            field(content).accessibilityValue("****")
        } else {
            field(content)
        }
    }

    private func field(_ content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .foregroundColor(concealed ? .clear : PaymentsManagerChrome.ink)
            .padding(.leading, 10)
            .padding(.vertical, 7)
            .padding(.trailing, unit.isEmpty ? 10 : 92)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.03))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PaymentsManagerChrome.line))
            )
            .overlay(alignment: .leading) {
                if concealed {
                    Text("****")
                        .font(.system(size: 14))
                        .foregroundColor(PaymentsManagerChrome.ink)
                        .padding(.leading, 10)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(PaymentsManagerChrome.muted)
                        .padding(.trailing, 10)
                        .allowsHitTesting(false)
                }
            }
    }
}

private final class KeypadEntry: ObservableObject {
    @Published var replacesValue = true
}

private struct NumericKeypad: View {
    @Binding var value: String
    let portuguese: Bool
    let title: String
    let clearTitle: String
    let doneTitle: String
    let valuePrefix: String
    let deleteLabel: String
    let normalize: (String) -> String
    let finish: () -> Void
    @StateObject private var entry = KeypadEntry()

    private var rows: [[String]] { [
        ["7", "8", "9"],
        ["4", "5", "6"],
        ["1", "2", "3"],
        [portuguese ? "," : ".", "0", "⌫"]
    ] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(value.isEmpty ? "0" : value)
                .font(.title2.monospacedDigit())
                .padding(.horizontal, 6)
                .background(entry.replacesValue && !value.isEmpty ? Color.accentColor.opacity(0.25) : .clear)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .lineLimit(1)
                .accessibilityLabel(valuePrefix + (value.isEmpty ? "0" : value))
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { key in
                        Button { press(key) } label: {
                            Text(key)
                                .font(.headline.monospacedDigit())
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)
                        .tint(Color.primary)
                        .accessibilityLabel(key == "⌫" ? deleteLabel : key)
                    }
                }
            }
            HStack {
                Button(clearTitle) {
                    value = ""
                    entry.replacesValue = false
                }
                    .foregroundColor(.primary)
                    .tint(Color.primary)
                Spacer()
                Button(doneTitle, action: finish)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 250)
        .background(PaymentsManagerChrome.page)
        .foregroundColor(PaymentsManagerChrome.ink)
    }

    private func press(_ key: String) {
        if key == "⌫" {
            if entry.replacesValue { value = normalize(value) }
            if !value.isEmpty { value.removeLast() }
            entry.replacesValue = false
            return
        }
        let separator = key == "," || key == "."
        if entry.replacesValue {
            value = separator ? "0" + key : key
            entry.replacesValue = false
            return
        }
        if separator {
            if !value.contains(","), !value.contains(".") {
                value += value.isEmpty ? "0" + key : key
            }
            return
        }
        let candidate = value + key
        if candidate.range(of: #"^[0-9]{1,18}([,.][0-9]{1,2})?$"#, options: .regularExpression) != nil {
            value = candidate
        }
    }
}
