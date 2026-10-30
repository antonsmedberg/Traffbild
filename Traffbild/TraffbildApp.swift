import SwiftData
import SwiftUI
import TraffbildCore

@main
struct TraffbildApp: App {
    private let launch = LaunchOptions(ProcessInfo.processInfo.arguments)
    private let container: ModelContainer
    /// The sessions on disk would not open, so this launch keeps them in memory.
    private let storeFailed: Bool

    init() {
        // For `-demo` (screenshots and UI tests): in memory, with the demo sessions.
        (container, storeFailed) = SessionStore.open(demo: launch.demo)
        if launch.demo { DemoData.insertSessions(into: container.mainContext) }
    }

    var body: some Scene {
        WindowGroup {
            RootView(launch: launch, storeFailed: storeFailed)
                .environment(\.locale, Locale(identifier: "sv_SE"))
        }
        .modelContainer(container)
    }
}

/// Launch arguments: `-demo` (an in-memory store with demo data and a series on the
/// card), `-tab <skjut|sessioner|installningar>`, `-samplePhoto` (review the bundled photo on
/// Skjut), and for now `-score b`, `-bottom b` and `-card b` (the B designs).
struct LaunchOptions {
    var demo = false
    var tab = AppTab.shoot
    var samplePhoto = false
    var variants = DesignVariants()

    init(_ arguments: [String]) {
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        demo = arguments.contains("-demo")
        samplePhoto = arguments.contains("-samplePhoto")
        if let tab = value(after: "-tab").flatMap(AppTab.init(rawValue:)) {
            self.tab = tab
        }
        variants.score = value(after: "-score") == "b" ? .b : .a
        variants.bottom = value(after: "-bottom") == "b" ? .b : .a
        variants.card = value(after: "-card") == "b" ? .b : .a
    }
}

/// Temporary, while Anton picks between two designs of the scoreboard, Skjut's bottom row and
/// the series card: A unless the launch arguments ask for B. Gone once he has chosen.
struct DesignVariants: Equatable {
    enum Variant {
        case a
        case b
    }

    var score = Variant.a
    var bottom = Variant.a
    var card = Variant.a
}

extension EnvironmentValues {
    @Entry var designVariants = DesignVariants()
}

enum AppTab: String, Hashable {
    case shoot = "skjut"
    case sessions = "sessioner"
    case settings = "installningar"
}

struct RootView: View {
    let launch: LaunchOptions
    @State private var tab: AppTab
    @State private var showsStoreFailure: Bool
    @State private var shootBar = ShootBar()

    init(launch: LaunchOptions, storeFailed: Bool = false) {
        self.launch = launch
        tab = launch.tab
        showsStoreFailure = storeFailed
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Sessioner", systemImage: "list.bullet.rectangle", value: AppTab.sessions) {
                SessionsTab()
            }
            Tab("Inställningar", systemImage: "gearshape", value: AppTab.settings) {
                SettingsTab()
            }
            // The main tab, at the bottom trailing edge.
            Tab("Skjut", systemImage: "target", value: AppTab.shoot, role: .prominent) {
                ShootTab(startShots: launch.demo ? DemoData.laneNineteen : [], reviewSample: launch.samplePhoto,
                         bar: launch.variants.bottom == .b ? shootBar : nil)
            }
        }
        // Small while a page scrolls down, so the page has the room.
        .tabBarMinimizeBehavior(.onScrollDown)
        // Design B: Skjut's controls on the tab bar, as Music's player.
        .tabViewBottomAccessory(isEnabled: tab == .shoot && shootBar.controls != nil) {
            if let controls = shootBar.controls {
                controls
            }
        }
        .tint(Palette.foreground)
        .environment(\.designVariants, launch.variants)
        .alert("Sessionerna kunde inte öppnas", isPresented: $showsStoreFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Det du sparar nu finns bara kvar tills appen stängs. Starta om appen för att försöka igen.")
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

    /// Six .22 sessions of two to four series over five weeks, the same on every launch: the
    /// spread shrinks, and the group sits a little low and left. Oldest first.
    @discardableResult
    static func insertSessions(into context: ModelContext) -> [Session] {
        var random = SeededRandom(seed: 19)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        return (0..<6).map { k in
            let session = Session(date: start.addingTimeInterval(Double(k) * 6 * 86400 + 18 * 3600), caliber: Caliber.twentyTwo.diameter)
            context.insert(session)
            let model = ShooterModel(sigma: 30 - 1.5 * Double(k), aspect: 1.1, bias: Point(x: -6, y: -8), flyerRate: 0.03)
            for _ in 0..<(2 + k % 3) {
                let series = session.addSeries()
                for _ in 0..<Target.shotsPerSeries {
                    let p = simulateShot(model, &random)
                    series.add(Shot(x: (p.x * 10).rounded() / 10, y: (p.y * 10).rounded() / 10), origin: .tapped)
                }
            }
            return session
        }
    }
}

#Preview("App") {
    RootView(launch: LaunchOptions(["-demo"]))
        .modelContainer(PreviewData.container)
        .environment(\.locale, Locale(identifier: "sv_SE"))
}

/// An in-memory store with the demo sessions, for previews.
@MainActor
enum PreviewData {
    private static let seeded: (container: ModelContainer, sessions: [Session]) = {
        let container = SessionStore.inMemory()
        return (container, DemoData.insertSessions(into: container.mainContext))
    }()

    static var container: ModelContainer { seeded.container }
    /// The newest demo session.
    static var newestSession: Session { seeded.sessions[seeded.sessions.count - 1] }
}
