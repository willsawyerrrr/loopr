import Observation
import RouteKit
import SwiftUI

/// The phrases upcoming runs need a pace for, as the UI shows them.
@MainActor
@Observable
final class PendingPaces {
    static let shared = PendingPaces()

    private(set) var phrases = PaceStore().pending

    func reload() {
        phrases = PaceStore().pending
    }

    func enter(_ pace: Double, for phrase: String) {
        PaceStore().update { $0.type(pace, for: phrase) }
        reload()
    }
}

/// Lists phrases without a pace, each with a field to enter one.
struct PendingPacesSection: View {
    let phrases: [String]

    var body: some View {
        Section {
            ForEach(phrases, id: \.self) { PendingPaceRow(phrase: $0) }
        } header: {
            Text("Paces needed")
        } footer: {
            Text("Enter how fast you run each one, or just do the run: Loopr can learn the pace from it.")
        }
    }
}

private struct PendingPaceRow: View {
    let phrase: String
    @State private var text = ""

    private var pace: Double? {
        try? PaceFormatStyle().parseStrategy.parse(text)
    }

    var body: some View {
        HStack {
            Text(phrase)
            Spacer()
            TextField("Pace", text: $text, prompt: Text("M:SS"))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(width: 60)
                .accessibilityLabel("Pace for \(phrase)")
            Text("min/km").foregroundStyle(.secondary)
            Button("Save") {
                if let pace { PendingPaces.shared.enter(pace, for: phrase) }
            }
            .buttonStyle(.borderless)
            .disabled(pace == nil)
        }
    }
}
