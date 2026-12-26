import RouteKit
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(RunCalendar.chosenCalendarKey) private var calendarID = ""
    @AppStorage(MorningRefresh.enabledKey) private var morningEnabled = false

    @State private var calendars: [CalendarSummary] = []
    @State private var table = PaceStore().table
    @State private var rows = PaceStore().table.rows
    @State private var runPace = PaceStore().runPace
    @State private var notificationsDenied = false
    @State private var defaultStart = DefaultStartStore().value
    @State private var showDefaultStart = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if RunCalendar.access == .granted {
                        Picker("Calendar", selection: $calendarID) {
                            Text("Automatic (\(RunPlan.calendarName))").tag("")
                            ForEach(calendars, id: \.id) { Text($0.title).tag($0.id) }
                        }
                    } else {
                        Text("Allow calendar access on the Runs tab to choose a calendar.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Calendar")
                } footer: {
                    Text("Automatic uses the calendar whose name contains “\(RunPlan.calendarName)”.")
                }

                Section {
                    Button { showDefaultStart = true } label: {
                        LabeledContent("Start", value: defaultStart?.displayName ?? "Current location")
                    }
                    .foregroundStyle(.primary)
                    if defaultStart != nil {
                        Button("Clear", role: .destructive) { defaultStart = nil }
                    }
                } header: {
                    Text("Default start")
                } footer: {
                    Text("Where routes start and finish unless a route has its own start. Morning refresh, Siri and Shortcuts use it too. Without one, routes start from where you are.")
                }

                Section("Route preferences") { PreferenceSliders() }

                Section {
                    HStack {
                        Text("Run pace")
                        Spacer()
                        TextField("min/km", value: $runPace, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 60)
                        Text("min/km").foregroundStyle(.secondary)
                    }
                    ForEach($rows) { $row in
                        HStack {
                            if row.isLearned {
                                VStack(alignment: .leading) {
                                    Text(row.phrase)
                                    learnedCaption(for: $row)
                                }
                                Spacer()
                            } else {
                                TextField("Pace phrase", text: $row.phrase)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                            TextField("min/km", value: $row.pace, format: .number.precision(.fractionLength(0...2)))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 60)
                            Text("min/km").foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { rows.remove(atOffsets: $0) }
                    Button("Add pace", systemImage: "plus") { rows.append(PaceRow(phrase: "", pace: 6)) }
                } header: {
                    Text("Paces")
                } footer: {
                    Text("Run pace is how fast you run when a workout gives no pace, and is used to estimate how long a run takes. Pace phrases are how fast you run each Runna pace, used to work out each workout's distance. Loopr learns them from your completed runs, so a pace you type is used until a run teaches one. Changing a learned pace keeps yours. A phrase you delete comes back if a completed run uses it.")
                }

                Section {
                    Toggle("Prepare routes each morning", isOn: morningBinding)
                } footer: {
                    Text(
                        notificationsDenied
                            ? "Notifications are off for Loopr. Allow them in the system Settings to use this."
                            : "Around 06:00 Loopr prepares the route for today's (or the next) run and notifies you. iOS chooses when background refreshes run, so timing isn't guaranteed."
                    )
                }
                if notificationsDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { calendars = RunCalendar.access == .granted ? RunCalendar.calendars().sorted { $0.title < $1.title } : [] }
            .sheet(isPresented: $showDefaultStart) { DefaultStartPicker(place: $defaultStart) }
            .onChange(of: defaultStart) { DefaultStartStore().save(defaultStart) }
            .onChange(of: runPace) { PaceStore().runPace = runPace }
            .onChange(of: rows) { old, new in
                PaceStore().update { $0.apply(from: old, to: new) }
                table = PaceStore().table
            }
        }
    }

    @ViewBuilder
    private func learnedCaption(for row: Binding<PaceRow>) -> some View {
        switch table.source(of: row.wrappedValue.phrase) {
        case .learned(let learned):
            Text("Learned from ^[\(learned.runs) run](inflect: true)").font(.caption).foregroundStyle(.secondary)
        case .pinned(let learned):
            Button("Use learned pace (\(learned.minPerKm.formatted(.number.precision(.fractionLength(0...2)))))") {
                PaceStore().update { $0.unpin(row.wrappedValue.phrase) }
                table = PaceStore().table
                row.wrappedValue.pace = learned.minPerKm
            }
            .font(.caption)
            .buttonStyle(.borderless)
        case .typed, nil:
            EmptyView()
        }
    }

    private var morningBinding: Binding<Bool> {
        Binding(
            get: { morningEnabled },
            set: { newValue in
                if newValue {
                    Task {
                        notificationsDenied = !(await MorningRefresh.enable())
                    }
                } else {
                    morningEnabled = false
                    Task { await MorningRefresh.schedule() }
                    notificationsDenied = false
                }
            }
        )
    }
}
