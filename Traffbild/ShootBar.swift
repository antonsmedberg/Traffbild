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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if tracking.isActive {
                TrackingBar(tracking: tracking)
            } else if typeSize.isAccessibilitySize {
                // At the largest text sizes Skjut gets a row of its own, so no word breaks.
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        undoButton
                        FollowMenu(hasCamera: hasCamera, compact: true, watch: watch, choosePhoto: choosePhoto, chooseFile: chooseFile)
                        Spacer(minLength: 0)
                    }
                    fireButton(wide: true)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            } else {
                HStack(spacing: 8) {
                    undoButton
                    FollowMenu(hasCamera: hasCamera, watch: watch, choosePhoto: choosePhoto, chooseFile: chooseFile)
                    Spacer(minLength: 0)
                    fireButton(wide: false)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
    }

    private var undoButton: some View {
        Button("Ångra", systemImage: "arrow.uturn.backward", action: undo)
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .disabled(count == 0)
    }

    private func fireButton(wide: Bool) -> some View {
        Button(action: fire) {
            Text("Skjut")
                .font(.display(.title3))
                .textCase(.uppercase)
                .foregroundStyle(Palette.primaryForeground)
                .padding(.horizontal, 8)
                .frame(maxWidth: wide ? .infinity : nil)
        }
        .buttonStyle(.glassProminent)
        .tint(Palette.primaryBackground)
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
