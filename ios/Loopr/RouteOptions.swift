import RouteKit
import SwiftUI

/// The options every screen that makes a route offers: hills, green, shape, and Generate or Regenerate.
struct RouteOptions: View {
    @Binding var shape: RouteShape
    /// The loop's target distance, when known; used to flag pins that are too far away.
    let targetKm: Double?
    /// Whether there is a route to regenerate.
    let hasRoute: Bool
    let busy: Bool
    let generate: () -> Void

    @State private var showShape = false

    var body: some View {
        PreferenceSliders()
        ShapeRow(shape: shape) { showShape = true }
            .sheet(isPresented: $showShape) { ShapeSheet(shape: $shape, targetKm: targetKm) }
        Button(action: generate) {
            HStack {
                if hasRoute {
                    Label("Regenerate", systemImage: "arrow.clockwise")
                } else {
                    Label("Generate route", systemImage: "figure.run")
                }
                if busy {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(busy)
    }
}
