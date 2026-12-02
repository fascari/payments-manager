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

@MainActor
struct ConverterView: View {
    private enum Section: Hashable {
        case month
        case history
        case settings
        case simulation
    }

    private enum Field: Hashable {
        case name(UUID)
        case amount(UUID)

        var payment: UUID {
            switch self {
            case .name(let id), .amount(let id): return id
            }
        }
    }
    @ObservedObject var draft: ConverterModel
    @FocusState private var focusedField: Field?
    @StateObject private var sectionSelection = SectionSelection()

    private let accent = Color(red: 0.03, green: 0.48, blue: 0.43)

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
        VStack(alignment: .leading, spacing: 14) {
            heading
            summary
            if let error = draft.error {
                HStack(spacing: 10) {
                    Text(errorMessage(error)).font(.footnote).foregroundColor(.orange)
                    if error == "month-conflict" || error == "month-unknown" || error == "entry-conflict" || error == "entry-not-found" {
                        Button(draft.text("Recarregar saques", "Reload withdrawals")) { draft.syncMonth() }
                    }
                    if error == "conflict" {
                        Button(draft.text("Descartar e recarregar", "Discard and reload")) { draft.reload() }
                    }
                }
            }
            Picker(draft.text("Seção", "Section"), selection: $sectionSelection.selected) {
                if !draft.ready || showsMonthlySection {
                    Text(draft.text("Este mês", "This month")).tag(Section.month)
                    Text(draft.text("Histórico", "History")).tag(Section.history)
                }
                Text(draft.text("Ajustes", "Settings")).tag(Section.settings)
                Text(draft.text("Simulação", "Simulation")).tag(Section.simulation)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(draft.text("Seção", "Section"))
            sectionContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(18)
        .frame(minWidth: 620, idealWidth: 700, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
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
            .tint(accent)
        }
        .onChange(of: focusedField) { new in
            if let old = previousFocus.field, old.payment != new?.payment, draft.keypad == nil {
                draft.save(old.payment)
            }
            previousFocus.field = new
        }
        .onChange(of: draft.providerName) { _ in
            sectionSelection.selected = showsMonthlySection ? .month : .settings
        }
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in draft.syncMonth() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            draft.syncMonth()
        }
    }

    @StateObject private var previousFocus = PreviousFocus()

    private final class PreviousFocus: ObservableObject {
        var field: Field?
    }

    private final class SectionSelection: ObservableObject {
        @Published var selected = Section.month
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(draft.text("Conversor de pagamentos", "Payment converter"))
                .font(.title2.bold())
            Spacer()
            Text("\(draft.providerName)  ·  \(draft.paymentCurrency) → BRL")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    if let month = draft.monthly {
                        Text(monthTitle(month.month)).font(.headline)
                    }
                    Text(estimateLabel).font(.subheadline.weight(.medium))
                    Text(estimate.map(money) ?? "—")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
                Button(draft.text("Atualizar cotação", "Update rate")) { draft.refresh() }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .disabled(!draft.ready || draft.busy)
            }
            if let month = draft.monthly {
                HStack(alignment: .top) {
                    monthFigure(draft.text("Total sacado neste mês", "Withdrawn this month"), dollars(monthWithdrawn(month)))
                    monthFigure(draft.text("BRL recebido informado", "Recorded BRL proceeds"), monthProceeds(month))
                }
                if month.rows.contains(where: \.lacksBRL) {
                    Text(draft.text("Há saque sem BRL informado.", "A withdrawal has no BRL amount."))
                        .font(.caption)
                        .foregroundStyle(.yellow)
                }
            }
            Divider().overlay(.white.opacity(0.25))
            HStack(alignment: .top, spacing: 32) {
                rateLabel(draft.text("Taxa efetiva", "Effective rate"), value: draft.rate, unit: draft.currency)
                rateLabel(draft.text("Dólar comercial", "USD/BRL market rate"), value: draft.market, unit: "USD")
                Spacer()
                if let checked = draft.checked {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(draft.stale ? draft.text("Cotação desatualizada", "Rate is out of date") :
                             draft.text("Última consulta", "Last checked"))
                        Text(checked.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(language)))
                    }.font(.caption)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.33, blue: 0.32), accent],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18)
        )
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
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                MonthlyView(draft: draft)
                Text(draft.text("A cotação é uma referência e pode diferir da taxa no saque.",
                                "The quote is a reference and may differ from the withdrawal rate."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
        }
    }

    private var paymentsSection: some View {
        ScrollView {
            paymentEditor
                .padding(.vertical, 12)
                .padding(.horizontal, 8)
        }
    }

    private var simulationSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                simulationEditor
                manualVETEditor
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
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
        (Decimal(cents) / 100).formatted(.number.precision(.fractionLength(2)).locale(language)) + " USD"
    }

    private func monthFigure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).opacity(0.9)
            Text(value).font(.title3.bold()).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ", " + value)
    }

    private func rateLabel(_ label: String, value: Decimal?, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).opacity(0.90)
            Text(value.map { $0.formatted(.currency(code: "BRL").precision(.fractionLength(4)).locale(language)) + " / \(unit)" } ?? "—")
                .font(.body.weight(.semibold).monospacedDigit())
        }
    }

    private var paymentEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(draft.text("Pagamentos mensais", "Monthly payments")).font(.title3.bold())
                Spacer()
                if draft.removed != nil {
                    Button(draft.text("Desfazer remoção", "Undo removal")) { draft.undo() }
                }
                Button {
                    focusedField = .amount(draft.add())
                } label: {
                    Label(draft.text("Adicionar pagamento", "Add payment"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            VStack(spacing: 10) {
                HStack {
                    columnTitle(draft.text("Nome (opcional)", "Name (optional)")).frame(maxWidth: .infinity, alignment: .leading)
                    columnTitle(draft.text("Valor em", "Amount in") + " " + draft.paymentCurrency).frame(width: 135, alignment: .leading)
                    columnTitle(draft.text("Estimativa em BRL", "Estimate in BRL")).frame(width: 146, alignment: .trailing)
                    Color.clear.frame(width: 27, height: 1)
                }
                ForEach($draft.payments) { $payment in
                    let index = draft.payments.firstIndex { $0.id == payment.id } ?? 0
                    HStack {
                        TextField(draft.text("Pagamento", "Payment") + " \(index + 1)", text: $payment.name)
                            .focused($focusedField, equals: .name(payment.id))
                            .onSubmit { draft.save(payment.id) }
                        HStack(spacing: 4) {
                            TextField("0,00", text: $payment.amount)
                                .focused($focusedField, equals: .amount(payment.id))
                                .onSubmit { draft.save(payment.id) }
                            keypadButton(
                                .payment(payment.id),
                                label: draft.text("Teclado do pagamento \(index + 1)", "Keypad for payment \(index + 1)")
                            )
                        }
                        .frame(width: 135)
                        Text(output(payment.amount))
                            .foregroundStyle(draft.amount(payment.amount) != nil ? Color.primary : Color.secondary)
                            .monospacedDigit()
                            .frame(width: 146, alignment: .trailing)
                        if draft.canSave(payment) {
                            Button {
                                draft.save(payment.id)
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .help(draft.text("Salvar pagamento", "Save payment"))
                        }
                        Button(role: .destructive) {
                            draft.remove(payment.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .frame(width: 27)
                        .help(draft.text("Remover pagamento", "Remove payment"))
                    }
                    .textFieldStyle(.roundedBorder)
                }
                if draft.payments.isEmpty {
                    Text(draft.text("Adicione um pagamento para calcular o total.", "Add a payment to calculate the total."))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .converterCard(padding: 15)
        }
        .disabled(!draft.ready || draft.busy)
    }

    private var simulationEditor: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(draft.text("Simulação avulsa", "Quick simulation")).font(.title3.bold())
                Spacer()
                Text(draft.text("Não entra no total", "Excluded from the total")).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    TextField("0,00", text: $draft.simulation)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(draft.text("Valor da simulação em ", "Simulation amount in ") + draft.paymentCurrency)
                        .onChange(of: draft.simulation) { [previous = draft.simulation] text in
                            let amount = text.trimmingCharacters(in: .whitespaces)
                            if amount.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789.,").inverted) != nil {
                                draft.simulation = previous
                            }
                        }
                    keypadButton(.simulation, label: draft.text("Teclado da simulação", "Simulation keypad"))
                }
                .frame(width: 135)
                Text(draft.paymentCurrency).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Text(output(draft.simulation))
                    .font(.title3.weight(.semibold).monospacedDigit())
                Spacer()
            }
            .converterCard(padding: 15)
        }
    }

    private var manualVETEditor: some View {
        let rate = manualRate(draft.manualVET)
        let amounts = draft.payments.compactMap { draft.amount($0.amount) }
        let result = rate.flatMap { amounts.count == draft.payments.count ? simulationTotal(amounts, rate: $0) : nil }
        return VStack(alignment: .leading, spacing: 9) {
            Text(draft.text("Simular com VET da Higlobe", "Simulate with Higlobe VET")).font(.title3.bold())
            HStack(spacing: 12) {
                TextField(draft.text("Ex.: 5,5225", "e.g. 5.5225"), text: $draft.manualVET)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 135)
                    .accessibilityLabel(draft.text("VET manual", "Manual VET"))
                Button(draft.text("Limpar", "Clear")) { draft.manualVET = "" }
                    .disabled(draft.manualVET.isEmpty)
                Spacer()
                Text(draft.text("Total simulado", "Simulated total") + ":")
                    .foregroundStyle(.secondary)
                Text(result.map(money) ?? "—")
                    .font(.title3.weight(.semibold).monospacedDigit())
            }
            if !draft.manualVET.isEmpty && rate == nil {
                Text(draft.text("Informe uma VET positiva válida.", "Enter a valid positive VET."))
                    .foregroundStyle(.orange)
            }
            Text(draft.text("A VET é temporária e não altera a cotação ou a barra do SwiftBar.",
                            "The VET is temporary and does not change the rate or the SwiftBar menu bar."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .converterCard(padding: 15)
    }

    private func columnTitle(_ title: String) -> Text {
        Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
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
        .foregroundStyle(.primary)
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

    private func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: "BRL").locale(language))
    }

    private func errorMessage(_ error: String) -> String {
        converterError(draft, error)
    }
}

@MainActor
func converterError(_ draft: ConverterModel, _ error: String) -> String {
    switch error {
    case "rate": return draft.text("Falha ao consultar a cotação.", "Could not update the rate.")
    case "conflict": return draft.text("O pagamento mudou em outra janela.", "The payment changed in another window.")
    case "tracked": return draft.text("Limpe os saques deste pagamento antes de alterar o valor ou removê-lo.", "Clear this payment's withdrawals before changing its amount or removing it.")
    case "month-conflict": return draft.text("Os saques do mês mudaram. Confira os valores antes de tentar novamente.", "Monthly withdrawals changed. Check the values before trying again.")
    case "month-unknown": return draft.text("Não foi possível confirmar a alteração. Recarregue e confira os valores antes de tentar novamente.", "The change could not be confirmed. Reload and check the values before trying again.")
    case "invalid-withdrawal": return draft.text("Confira os valores do saque.", "Check the withdrawal amounts.")
    case "withdrawal-limit": return draft.text("O saque passa do restante do mês.", "The withdrawal exceeds the remaining amount for the month.")
    case "withdrawal-settled": return draft.text("Este pagamento já foi quitado neste mês.", "This payment is already settled this month.")
    case "entry-conflict": return draft.text("Este saque já foi registrado com outro valor. Recarregue antes de tentar de novo.", "This withdrawal was already recorded with different values. Reload before trying again.")
    case "entry-not-found": return draft.text("O saque não está mais neste mês.", "That withdrawal is no longer in this month.")
    case "install-in-progress": return draft.text("A atualização dos saques ainda não terminou. Tente de novo em instantes.", "The withdrawal update is not finished yet. Try again in a moment.")
    case "version": return draft.text("O conversor e o plugin estão em versões diferentes.", "The converter and the plugin are different versions.")
    case "pending": return draft.text("Conclua as edições antes de trocar de provedor.", "Finish editing before switching providers.")
    case "invalid": return draft.text("Confira o nome e o valor do pagamento.", "Check the payment name and amount.")
    default: return draft.text("Não foi possível acessar o estado do plugin.", "Could not access plugin state.")
    }
}

extension View {
    func converterCard(padding: CGFloat = 12) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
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
        .padding(18)
        .frame(width: 250)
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
