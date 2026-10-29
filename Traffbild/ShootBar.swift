import SwiftUI
import TraffbildCore

/// Skjut's actions, on glass above the tab bar: take back the last hole, follow the shots, and
/// fire one with the active profile. While shots are followed, how it goes and how to stop, in
/// their place. A new card is in the card menu: firing and saving start one anyway.
struct ShootBar: View {
    let count: Int
    let tracking: Tracking
    let hasCamera: Bool
    let fire: () -> Void
    let undo: () -> Void
    let watch: () -> Void
    let choosePhoto: () -> Void
    let chooseFile: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if tracking.isActive {
                TrackingBar(tracking: tracking)
            } else {
                // Words where they fit; at the largest text sizes symbols, read by name.
                ViewThatFits(in: .horizontal) {
                    actions(compact: false)
                    actions(compact: true)
                }
            }
        }
    }

    private func actions(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button("Ångra", systemImage: "arrow.uturn.backward", action: undo)
                .labelStyle(.iconOnly)
                .buttonBorderShape(.circle)
                .disabled(count == 0)
            FollowMenu(hasCamera: hasCamera, compact: compact, watch: watch, choosePhoto: choosePhoto, chooseFile: chooseFile)
            Spacer(minLength: 0)
            Button(action: fire) {
                Text("Skjut")
                    .font(.display(.title3))
                    .textCase(.uppercase)
                    .foregroundStyle(Palette.primaryForeground)
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.primaryBackground)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }
}

#Preview("Skjutraden") {
    VStack(spacing: 16) {
        ShootBar(count: 3, tracking: Tracking(), hasCamera: true, fire: {}, undo: {}, watch: {}, choosePhoto: {}, chooseFile: {})
        ShootBar(count: 0, tracking: Tracking(), hasCamera: false, fire: {}, undo: {}, watch: {}, choosePhoto: {}, chooseFile: {})
    }
    .padding()
    .background(Palette.ground)
}
