import FamilyControls
import SwiftUI

/// The gym: today, the streak, and which apps wait until it is answered.
struct GymScreen: View {
    @Bindable var store: RoutineStore
    @State private var phone = GymPhone.shared
    @State private var isPicking = false
    @State private var selection = FamilyActivitySelection()
    @State private var typing: Leaving?
    @State private var isConfirmingCancel = false

    /// Leaving close to the time or during it costs typing a text.
    enum Leaving: String, Identifiable { case cancel, emergency; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let phase = store.phase(at: context.date)
                ScrollView {
                    VStack(spacing: 14) {
                        today(phase, context.date)
                        GymProgress(store: store, now: context.date).card(padding: 18)
                        apps(isLocked: phase.isCovering)
                        GymSchedule(store: store).card(padding: 18).disabled(phase != .idle && phase != .morning(at: store.routine.start(on: context.date, store.today(context.date))))
                    }
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Gimnasio")
            .toolbar { CloseAppButton() }
            .refreshable { await phone.refresh() }
        }
        .task {
            selection = phone.selection
            await phone.refresh()
        }
        .familyActivityPicker(isPresented: $isPicking, selection: $selection)
        .onChange(of: isPicking) { _, isPicking in if !isPicking { phone.choose(selection) } }
        .sheet(item: $typing) { LeaveSheet(store: store, leaving: $0) }
        .confirmationDialog(store.stats.streak > 0 ? "¿Cancelar y terminar tu racha de \(store.stats.streak)?" : "¿Cancelar el gimnasio de hoy?", isPresented: $isConfirmingCancel, titleVisibility: .visible) {
            Button("Sí, cancelar hoy", role: .destructive) { store.answer(.cancelled, reason: "planned") }
        }
        .problem("Gimnasio", $phone.problem)
        .problem("No se pudo guardar", $store.problem)
        .sensoryFeedback(.success, trigger: store.today()?.outcome) { _, outcome in outcome == .exercise }
    }

    private func today(_ phase: Routine.Phase, _ now: Date) -> some View {
        VStack(spacing: 16) {
            switch phase {
            case let .locked(until):
                Text(timerInterval: now ... max(now, until), countsDown: true).font(.system(size: 64, weight: .thin, design: .rounded).monospacedDigit()).multilineTextAlignment(.center)
                    .accessibilityLabel("Tiempo restante")
                if let phrase { Text(phrase).font(.title3.italic()).multilineTextAlignment(.center).foregroundStyle(.secondary) }
                Button("Emergencia") { typing = .emergency }.font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            case .checkIn:
                Text("¿Qué hiciste?").font(.title2.weight(.semibold))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(RoutineDay.Outcome.answers, id: \.self) { outcome in
                        Button { withAnimation { store.answer(outcome) } } label: {
                            VStack(spacing: 8) {
                                Image(systemName: outcome.icon).font(.title2).foregroundStyle(outcome.color)
                                Text(outcome.label).font(.subheadline.weight(.medium))
                            }
                            .frame(maxWidth: .infinity, minHeight: 84).background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 18)).contentShape(.rect)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            case .idle, .morning, .warning:
                let outcome = store.today(now)?.outcome
                Image(systemName: outcome?.icon ?? "figure.strengthtraining.traditional").font(.system(size: 40)).foregroundStyle(outcome?.color ?? .green)
                Text(GymText.today(store, now)).font(.title2.weight(.semibold))
                if outcome == nil, now < store.routine.start(on: now, store.today(now)), store.routine.applies(on: now) { changes(phase, now) }
            }
        }
        .frame(maxWidth: .infinity)
        .card(padding: 18)
    }

    private func changes(_ phase: Routine.Phase, _ now: Date) -> some View {
        var isNear = false
        if case .warning = phase { isNear = true }
        let options = store.routine.startOptions(after: now)
        return HStack(spacing: 10) {
            if !isNear {
                Menu("Cambiar hora") {
                    ForEach(options, id: \.self) { option in Button(BlockText.time(option)) { store.change { $0.startMinutes = option; $0.isSeen = true } } }
                }
                .disabled(options.isEmpty)
            }
            Button("Cancelar hoy") { if isNear { typing = .cancel } else { isConfirmingCancel = true } }
        }
        .buttonStyle(.bordered).controlSize(.large)
    }

    private func apps(isLocked: Bool) -> some View {
        let count = phone.selection.applicationTokens.count + phone.selection.categoryTokens.count + phone.selection.webDomainTokens.count
        return Button { Task { await pick() } } label: {
            HStack(spacing: 12) {
                Image(systemName: isLocked && count > 0 ? "lock.fill" : "apps.iphone").foregroundStyle(.green).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apps en pausa").font(.headline)
                    Text(count == 0 ? "Elige cuáles esperan hasta que respondas" : count == 1 ? "1 elegida" : "\(count) elegidas").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if !isLocked { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(isLocked)
        .card(padding: 18)
    }

    private func pick() async {
        if AuthorizationCenter.shared.authorizationStatus != .approved {
            do { try await AuthorizationCenter.shared.requestAuthorization(for: .individual) } catch {
                phone.problem = "No se dio permiso para pausar apps."
                return
            }
        }
        selection = phone.selection
        isPicking = true
    }

    /// One a day, the same all day.
    private var phrase: String? {
        guard let phrases = store.routine.phrases, !phrases.isEmpty else { return nil }
        return phrases[(Calendar.current.ordinality(of: .day, in: .year, for: .now) ?? 0) % phrases.count]
    }
}

private struct LeaveSheet: View {
    let store: RoutineStore
    let leaving: GymScreen.Leaving
    @State private var typed = ""
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let match = TypingMatch(typed: typed, target: target)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(Text(target.prefix(match.correct)))\(Text(target.dropFirst(match.correct)).foregroundStyle(.secondary))").font(.system(.title3, design: .serif)).lineSpacing(4)
                        .accessibilityLabel(target)
                    TextField("Escribe el texto", text: $typed, axis: .vertical).lineLimit(3...).focused($isTyping)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).writingToolsBehavior(.disabled)
                        .padding(12).background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(match.hasError ? .orange : .clear) }
                        // A key adds one character, two at most; more is a paste.
                        .onChange(of: typed) { old, new in if new.count > old.count + 2 { typed = old } }
                    ProgressView(value: Double(match.correct), total: Double(max(match.length, 1))).tint(match.hasError ? .orange : .green)
                }
                .padding(20)
            }
            .navigationTitle(leaving == .cancel ? "Cancelar hoy" : "Emergencia").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Volver") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(leaving == .cancel ? "Cancelar" : "Abrir") { store.answer(leaving == .cancel ? .cancelled : .emergency); dismiss() }.disabled(!match.isComplete)
                }
            }
        }
        .onAppear { isTyping = true }
    }

    private var target: String { leaving == .cancel ? GymText.cancel(streak: store.stats.streak) : GymText.emergency(store.routine) }
}
