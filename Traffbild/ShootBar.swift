import SwiftUI
import TraffbildCore

/// Skjut's actions, on glass above the tab bar: take back the last hole, and follow the shots.
/// While shots are followed, how it goes and how to stop, in their place.
struct ShootBar: View {
    let count: Int
    let tracking: Tracking
    let hasCamera: Bool
    let undo: () -> Void
    let watch: () -> Void
    let choosePhoto: () -> Void
    let chooseFile: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if tracking.isActive {
                TrackingBar(tracking: tracking)
            } else {
                HStack(spacing: 8) {
                    Button("Ångra", systemImage: "arrow.uturn.backward", action: undo)
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .disabled(count == 0)
                    // At the largest text sizes its symbol alone, read by name, so no word breaks.
                    FollowMenu(hasCamera: hasCamera, compact: typeSize.isAccessibilitySize, watch: watch, choosePhoto: choosePhoto,
                               chooseFile: chooseFile)
                    Spacer(minLength: 0)
                }
                .buttonStyle(.glass)
                .controlSize(.regular)
            }
        }
    }
}

#Preview("Skjutraden") {
    // One tracking held by the preview: one made in its body anew on each update crashes it.
    @Previewable @State var tracking = Tracking()
    ShootBar(count: 3, tracking: tracking, hasCamera: true, undo: {}, watch: {}, choosePhoto: {}, chooseFile: {})
        .padding()
        .background(Palette.ground)
}
