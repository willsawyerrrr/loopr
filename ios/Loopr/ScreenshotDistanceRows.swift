import PhotosUI
import RouteKit
import SwiftUI
import UniformTypeIdentifiers

/// Sets `distanceKm` from a screenshot of a Runna workout, picked from Photos or pasted.
struct ScreenshotDistanceRows: View {
    @Binding var distanceKm: Double
    @Binding var reading: Bool

    private enum Outcome {
        case read(notes: [String])
        case unconfirmed(problems: [String])
        case failed(String)
    }

    @State private var pickerItem: PhotosPickerItem?
    @State private var outcome: Outcome?
    /// The distance the last screenshot set; changing it by hand clears `outcome`.
    @State private var readKm: Double?

    var body: some View {
        HStack {
            PhotosPicker(selection: $pickerItem, matching: .screenshots) {
                Label("Distance from screenshot", systemImage: "camera.viewfinder")
            }
            Spacer()
            if reading {
                ProgressView()
            } else {
                PasteButton(supportedContentTypes: [.image]) { providers in
                    Task { await read { await Self.image(from: providers) } }
                }
                .labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.borderless)
        .disabled(reading)
        .onChange(of: pickerItem) {
            guard let item = pickerItem else { return }
            pickerItem = nil
            Task { await read { try await item.loadTransferable(type: Data.self) } }
        }
        .onChange(of: distanceKm) { if distanceKm != readKm { outcome = nil } }

        switch outcome {
        case nil:
            EmptyView()
        case .read(let notes):
            Label("Distance set from your workout", systemImage: "checkmark.circle").font(.footnote)
            ForEach(notes, id: \.self) { Label($0, systemImage: "info.circle").font(.footnote) }
        case .unconfirmed(let problems):
            Label("Couldn't confirm the distance. Check it above.", systemImage: "exclamationmark.triangle").font(.footnote)
            ForEach(problems, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
        }
    }

    private func read(_ load: () async throws -> Data?) async {
        guard !reading else { return }
        reading = true
        outcome = nil
        defer { reading = false }
        do {
            guard let image = try await load() else {
                outcome = .failed("Couldn't open that image.")
                return
            }
            switch try await ScreenshotReader.distance(in: image) {
            case .confirmed(let distance):
                set(distance.km)
                outcome = .read(notes: distance.notes)
            case .unconfirmed(let problems, let suggestedKm):
                if let suggestedKm { set(suggestedKm) }
                outcome = .unconfirmed(problems: problems)
            }
        } catch {
            Log.error("Screenshot distance failed", error: error)
            outcome = .failed(error.localizedDescription)
        }
    }

    private func set(_ km: Double) {
        let km = min(max(km, RouteDistance.allowedKm.lowerBound), RouteDistance.allowedKm.upperBound)
        readKm = km
        distanceKm = km
    }

    private static func image(from providers: [NSItemProvider]) async -> Data? {
        guard let provider = providers.first,
            let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) })
        else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
