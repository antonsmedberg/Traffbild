import SwiftData
import SwiftUI
import TraffbildCore

@main
struct TraffbildApp: App {
    private let launch = LaunchOptions(ProcessInfo.processInfo.arguments)
    private let container: ModelContainer

    init() {
        container = Self.makeContainer(demo: launch.demo)
    }

    var body: some Scene {
        WindowGroup {
            RootView(launch: launch)
                .environment(\.locale, Locale(identifier: "sv_SE"))
        }
        .modelContainer(container)
    }

    /// The store on disk, or for `-demo` (screenshots and UI tests) one in memory with the demo data.
    private static func makeContainer(demo: Bool) -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: demo)
        let container: ModelContainer
        do {
            container = try ModelContainer(for: SavedSeries.self, Profile.self, configurations: configuration)
        } catch {
            fatalError("Could not open the store: \(error)")
        }
        let context = container.mainContext
        let profiles = (try? context.fetchCount(FetchDescriptor<Profile>())) ?? 0
        if profiles == 0 { Profile.starters().forEach(context.insert) }
        if demo { DemoData.series().forEach(context.insert) }
        return container
    }
}

/// Launch arguments: `-demo` (an in-memory store with demo data and a series on the
/// card), `-tab <skjut|foto|analys|simulera|lar>` and `-samplePhoto` (score the bundled photo).
struct LaunchOptions {
    var demo = false
    var tab = AppTab.shoot
    var samplePhoto = false

    init(_ arguments: [String]) {
        demo = arguments.contains("-demo")
        samplePhoto = arguments.contains("-samplePhoto")
        if let index = arguments.firstIndex(of: "-tab"), index + 1 < arguments.count, let tab = AppTab(rawValue: arguments[index + 1]) {
            self.tab = tab
        }
    }
}

enum AppTab: String, Hashable {
    case shoot = "skjut"
    case photo = "foto"
    case analysis = "analys"
    case simulate = "simulera"
    case learn = "lar"
}

struct RootView: View {
    let launch: LaunchOptions
    @State private var tab: AppTab
    /// Holes on their way to the board from Foto.
    @State private var delivery: BoardDelivery?

    init(launch: LaunchOptions) {
        self.launch = launch
        tab = launch.tab
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Skjut", systemImage: "scope", value: AppTab.shoot) {
                ShootTab(startShots: launch.demo ? DemoData.laneNineteen : [], delivery: delivery)
            }
            Tab("Foto", systemImage: "camera.viewfinder", value: AppTab.photo) {
                PhotoTab(loadSample: launch.samplePhoto) { holes in
                    delivery = holes
                    tab = .shoot
                }
            }
            Tab("Analys", systemImage: "chart.dots.scatter", value: AppTab.analysis) {
                AnalysisTab()
            }
            Tab("Simulera", systemImage: "dial.medium", value: AppTab.simulate) {
                SimulateTab()
            }
            Tab("Lär dig", systemImage: "graduationcap", value: AppTab.learn) {
                LearnTab()
            }
        }
        .tint(Palette.foreground)
        .modifier(ActiveProfileGuard())
    }
}

/// Keeps the stored active profile pointing at a profile that exists, so every picker
/// shows it: the first one when none is chosen or the chosen one is deleted.
struct ActiveProfileGuard: ViewModifier {
    @Query(sort: \Profile.created) private var profiles: [Profile]
    @AppStorage(SettingKey.activeProfile) private var activeProfileID = ""

    func body(content: Content) -> some View {
        content.onChange(of: profiles.map(\.id), initial: true) {
            guard !profiles.contains(where: { $0.id.uuidString == activeProfileID }), let first = profiles.first else { return }
            activeProfileID = first.id.uuidString
        }
    }
}

/// Seeded demo series, the same on every launch, for screenshots and UI tests.
enum DemoData {
    /// Bana 19, serie 1, as fitted from the photo (data/fits/range-f-lane19.json).
    static let laneNineteen = [
        Shot(x: -20.1, y: 18.56, sd: 0.39), Shot(x: 0.33, y: 16.17, sd: 0.44), Shot(x: -60.26, y: -16.48, sd: 0.43),
        Shot(x: -61.75, y: -26.12, sd: 0.37), Shot(x: -100.72, y: 23.38, sd: 0.38),
    ]

    /// Nine .22 series over five weeks: the spread shrinks, and the group sits a little low and left.
    static func series() -> [SavedSeries] {
        var random = SeededRandom(seed: 19)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        return (0..<9).map { k in
            let model = ShooterModel(sigma: 30 - 1.2 * Double(k), aspect: 1.1, bias: Point(x: -6, y: -8), flyerRate: 0.03)
            let shots = (0..<5).map { _ in
                let p = simulateShot(model, &random)
                return Shot(x: (p.x * 10).rounded() / 10, y: (p.y * 10).rounded() / 10)
            }
            return SavedSeries(date: start.addingTimeInterval(Double(k) * 4 * 86400), caliber: Caliber.twentyTwo.diameter, source: .simulated, shots: shots)
        }
    }
}

#Preview("App") {
    RootView(launch: LaunchOptions(["-demo"]))
        .modelContainer(PreviewData.container)
        .environment(\.locale, Locale(identifier: "sv_SE"))
}

/// An in-memory store with the starter profiles and the demo series, for previews.
@MainActor
enum PreviewData {
    static let container: ModelContainer = {
        do {
            let container = try ModelContainer(for: SavedSeries.self, Profile.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            Profile.starters().forEach(container.mainContext.insert)
            DemoData.series().forEach(container.mainContext.insert)
            return container
        } catch {
            fatalError("Could not make the preview store: \(error)")
        }
    }()
}
