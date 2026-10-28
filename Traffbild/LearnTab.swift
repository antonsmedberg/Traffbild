import SwiftUI
import TraffbildCore

/// Lär dig: five short lessons and the cause quiz.
struct LearnTab: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Lektioner") {
                    ForEach(Lesson.all) { lesson in
                        NavigationLink(value: lesson) {
                            Label(lesson.title, systemImage: lesson.symbol)
                        }
                    }
                }
                Section("Öva") {
                    NavigationLink(value: Quiz()) {
                        Label("Vad är felet?", systemImage: "questionmark.circle")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.ground)
            .navigationTitle("Lär dig")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Lesson.self) { LessonView(lesson: $0) }
            .navigationDestination(for: Quiz.self) { _ in QuizView() }
        }
    }
}

/// The quiz's place in the navigation path.
struct Quiz: Hashable {}

/// A short lesson: a few plain sentences and a drawn example.
struct Lesson: Identifiable, Hashable {
    let id: Int
    let title: LocalizedStringKey
    let symbol: String
    let points: [LocalizedStringKey]
    let example: [Shot]
    let caliber: Double
    var showsGroup = false
    var zoom = 1.0
    var focus = Point.zero

    static func == (a: Lesson, b: Lesson) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static var all: [Lesson] { [
        Lesson(id: 1, title: "Så räknas poängen", symbol: "target", points: [
            "Ringarna är 25 mm breda. Tian har 25 mm radie, inre tian 12,5 mm.",
            "Ett hål som nuddar linjen får den högre valören. Grovkaliber mäts med en mall på 9,65 mm, .22 med 5,6 mm.",
            "Är hålets mitt osäker visar appen värdet med frågetecken, som 10?.",
        ], example: [Shot(x: 27.6, y: 0), Shot(x: 29.0, y: 0), Shot(x: 0, y: 27.9, sd: 0.4)], caliber: 5.6, zoom: 3.2, focus: Point(x: 18, y: 12)),
        Lesson(id: 2, title: "Mitt och spridning", symbol: "scope", points: [
            "En grupp har två sidor: var mitten ligger och hur stor spridningen är.",
            "Mitten flyttar du med siktet. Spridningen kommer från hållning och avtryckning.",
            "Fem skott säger lite om mitten. Den blå ytan visar var den verkliga mitten kan ligga.",
        ], example: [Shot(x: 31, y: 34), Shot(x: 44, y: 22), Shot(x: 25, y: 18), Shot(x: 38, y: 40), Shot(x: 36, y: 27)], caliber: 5.6,
           showsGroup: true),
        Lesson(id: 3, title: "Vapen och hållning", symbol: "hand.raised", points: [
            "Vapnets grupp, fem skott från stöd, delad med 3,063 ger vapnets egen spridning.",
            "Din hållning lägger till sin: tillsammans blir spridningen roten ur summan av kvadraterna.",
            "Är hållningen mycket större än vapnet ger ett bättre vapen nästan inga poäng. Simulera visar hur mycket.",
        ], example: [Shot(x: -4, y: 3), Shot(x: 3, y: -5), Shot(x: 6, y: 4), Shot(x: -2, y: -3), Shot(x: 1, y: 7)], caliber: 9, zoom: 2.5),
        Lesson(id: 4, title: "Läs träffbilden", symbol: "circle.grid.cross", points: [
            "Tavlans sektorer pekar ut möjliga orsaker. Kl 4–5 är ofta att du rycker av skottet.",
            "Läs orsaken bara när mitten är Säker eller Trolig förskjuten. Annars kan det vara slump.",
            "Ett skott långt från de andra är en flygare. Leta orsaken där den hamnade.",
        ], example: [Shot(x: 40, y: -38), Shot(x: 52, y: -30), Shot(x: 33, y: -49), Shot(x: 47, y: -45), Shot(x: 41, y: -27)], caliber: 9,
           showsGroup: true),
        Lesson(id: 5, title: "Slumpen och de tre orden", symbol: "dice", points: [
            "Säker betyder att det nästan aldrig händer av en slump. Trolig: sällan. Inget säkert: det kan vara slump.",
            "Fler serier ger säkrare svar. Spara dina serier, så läser Analys dem tillsammans.",
            "Prognosen är en trend, inget löfte. Bandet runt den visar hur fel den kan slå.",
        ], example: [Shot(x: -22, y: 15), Shot(x: 18, y: 25), Shot(x: 9, y: -30), Shot(x: -14, y: -12), Shot(x: 27, y: -4)], caliber: 5.6,
           showsGroup: true),
    ] }
}

private struct LessonView: View {
    let lesson: Lesson

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LessonTarget(lesson: lesson)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(lesson.points.indices, id: \.self) { index in
                        Text(lesson.points[index])
                    }
                }
                .sheetStyle()
            }
            .padding(16)
        }
        .background(Palette.ground)
        .navigationTitle(lesson.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LessonTarget: View {
    let lesson: Lesson

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width, proxy.size.height) / 216 * lesson.zoom
            let points = lesson.example.map(\.point)
            TargetCanvas(holes: lesson.example.marks(caliber: lesson.caliber),
                         group: lesson.showsGroup ? groupStats(points, caliber: lesson.caliber).mpi.map { GroupMarks(centre: $0, test: centreTest(points)) } : nil,
                         zoom: lesson.zoom, pan: CGSize(width: -lesson.focus.x * scale, height: lesson.focus.y * scale))
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Exempel på tavlan")
        .accessibilityValue("\(lesson.example.count) skott: \(lesson.example.map { "\($0.score(caliber: lesson.caliber).value)" }.joined(separator: ", "))")
    }
}

/// Eight shots with one hidden cause: pick it from four.
struct QuizView: View {
    @State private var random = SeededRandom(seed: UInt32(truncatingIfNeeded: Int(Date.now.timeIntervalSince1970)))
    @State private var round: QuizRound?
    @State private var answer: Int?
    @State private var right = 0
    @State private var asked = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let round {
                    TargetCanvas(holes: round.shots.map { Shot($0) }.marks(caliber: 5.6))
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Åtta skott på tavlan")
                        .accessibilityValue(describe(round))
                    VStack(alignment: .leading, spacing: 10) {
                        SheetHeading(title: "Vad är felet?")
                        ForEach(round.options.indices, id: \.self) { index in
                            QuizOption(title: round.options[index].title, state: optionState(index, in: round)) {
                                guard answer == nil else { return }
                                answer = index
                                asked += 1
                                if index == round.answerIndex { right += 1 }
                            }
                        }
                        if answer != nil {
                            Text(round.explanation)
                                .font(.callout)
                            Button("Nästa", action: next)
                                .buttonStyle(PrimaryButtonStyle())
                        }
                        if asked > 0 {
                            Text("\(right) av \(asked) rätt")
                                .font(.footnote)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .sheetStyle()
                }
            }
            .padding(16)
        }
        .background(Palette.ground)
        .navigationTitle("Vad är felet?")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if round == nil { next() } }
    }

    private func next() {
        round = QuizRound(random: &random)
        answer = nil
    }

    private func optionState(_ index: Int, in round: QuizRound) -> QuizOption.State {
        guard let answer else { return .open }
        if index == round.answerIndex { return .right }
        return index == answer ? .wrong : .closed
    }

    /// The shots as clock directions and distances, for VoiceOver.
    private func describe(_ round: QuizRound) -> String {
        round.shots.map { "kl \(clockReading(clockAngle($0))), \(Int(hypot($0.x, $0.y).rounded())) mm" }.joined(separator: "; ")
    }
}

private struct QuizOption: View {
    enum State {
        case open
        case right
        case wrong
        case closed
    }

    let title: String
    let state: State
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                switch state {
                case .right: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.good).accessibilityLabel("Rätt svar")
                case .wrong: Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.fire).accessibilityLabel("Fel")
                case .open, .closed: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(state == .closed)
    }
}

#Preview("Lär dig") {
    LearnTab()
}

#Preview("Lektion") {
    NavigationStack { LessonView(lesson: Lesson.all[0]) }
}

#Preview("Quiz") {
    NavigationStack { QuizView() }
}

#Preview("Exempeltavla") {
    LessonTarget(lesson: Lesson.all[3])
        .padding()
}

#Preview("Svar") {
    VStack(spacing: 8) {
        QuizOption(title: "Kl 4–5: handleden släpper i skottögonblicket", state: .right) {}
        QuizOption(title: "Siktet är fel inställt", state: .wrong) {}
        QuizOption(title: "Inget fel, bara spridning", state: .closed) {}
        QuizOption(title: "Kl 7: vapnet lutar åt vänster och mynningen sjunker", state: .open) {}
    }
    .padding()
}
