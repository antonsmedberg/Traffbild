# Träffbild

[![Build and Test](https://github.com/antonsmedberg/Traffbild/actions/workflows/build-and-test.yml/badge.svg)](https://github.com/antonsmedberg/Traffbild/actions/workflows/build-and-test.yml)
![iOS 27+](https://img.shields.io/badge/iOS-27%2B-000000?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![Swift Testing](https://img.shields.io/badge/tests-Swift%20Testing-5E5CE6?style=flat-square)

A 25 m precision pistol trainer for iPhone. It scores a photographed paper target
on the phone and teaches you to read your groups: where the centre sits, how
large the spread is, whether a pattern is more than chance, and what would gain
points. The interface is in Swedish.

<p align="center">
  <img src="docs/images/skjut.png" width="200" alt="Skjut: the 3D target card with five holes, the last shot large below it and the series strip with a total of 42">
  <img src="docs/images/granska.png" width="200" alt="Granska fotot: a photographed GESAB card straightened, with five holes found, numbered and scored">
  <img src="docs/images/sessioner.png" width="200" alt="Sessioner: sessions grouped by week, each with its date, series, calibre and total">
  <img src="docs/images/installningar.png" width="200" alt="Inställningar: calibre, card, shots per series, training decimals and reading shots aloud">
</p>

- **Score from a photo.** The app straightens the card on its printed rings,
  finds each hole and scores it with the gauge rule for .22 or centre-fire. A hole
  too close to a line to call gets a flag to check with a gauge.
- **Shoot on a 3D board.** Tap shots in on a RealityKit card, or follow them live
  through the camera or from a recording.
- **Read the group.** A session ends with the group's centre in millimetres and as
  a clock, its size, its mean radius and how many sight clicks would move it.
- **Accessible.** Every shot can be read aloud, VoiceOver reads each one as a
  sentence, and UI tests run Xcode's accessibility audit on every tab.

The scoring core is a native port of the Träffbild web page, a separate private
project, and follows its rules, formulas and wording. The MVP it is built toward,
live scoring from a camera box at the firing line, is `docs/MVP.md`.

## Build and run

Requires Xcode 27 and XcodeGen. `project.yml` is the source of truth for the
Xcode project:

```sh
xcodegen generate --spec project.yml --quiet
xcodebuild build -project Traffbild.xcodeproj -scheme Traffbild \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

Launch arguments: `-demo` (an in-memory store with seeded sessions and a series on
the card), `-tab skjut|sessioner|installningar` and `-samplePhoto` (open the photo
review on Skjut with the bundled photo). The tests are under [Tests](#tests).

## What is in it

- **Skjut**: a session, a series at a time, on a centre card on a 3D board
  (RealityKit) that sits straight like a print: GESAB by default, or SPORTEC, Krüger orange or GES grey, each with
  its own size, corner cuts and paper from the shared spec, picked with the calibre in
  Inställningar. One finger tilts the card, freely to 25 degrees and then giving
  way like a scroll view pulled past its end (never past 35); two fingers twist it
  (15 degrees, giving way to 20), slide it and pinch it (1 to 8 times, giving way
  a quarter either side). Let go, it springs back straight and keeps its zoom,
  with a light tap of the phone each time it is pushed past a limit; a double tap
  sets it straight and whole. A new hole ripples in where it landed (with Reduce
  Motion, a ring that stands still and fades), with a firm tap of the phone for a
  10 and a soft one for the rest; with "Läs upp skotten" on, it is said aloud
  ("9, lågt till vänster"), and VoiceOver reads every shot as such a sentence. Tap the
  card to add a hole or check one, hold a hole a moment to lift it and drag it
  where it goes, or take it away in the check. The holes are torn through to the
  hardboard behind; the only mark on the card is a thin ring round the hole being
  checked. The scoreboard shows the last shot large and centred, the session's
  total and its inner tens, over the score strip that keeps the series' score,
  with a flag on a hole to check with a gauge (within 0,15 mm of a ring's edge,
  or twice its measured uncertainty) or flagged by you. In the tab bar's
  accessory, on its glass, as Music's player: Ångra, Flagga (the hole being
  checked, else the last), the series, which opens its card (a sheet just as
  tall as its rows, each shot a row to swipe away, which also says where the
  series is saved), and Starta serie or Avsluta serie. A series starts with Starta serie or
  the first tap and ends when its card is full (5 or 10 shots, set in
  Inställningar), each saved as you go as the
  next series of the session; Avsluta session in the toolbar, shown while there is
  a session, ends it and sums it
  up (the total, inner tens, holes to check with a gauge, the group's centre in
  mm and as a clock, its size outside to outside, its mean radius, and how far to
  move the hits, in clicks too once the click value is set), and one with no
  holes is not kept. Källa in the toolbar follows the card live through
  the camera (its picture with the card's lock drawn, pause and resume, a tap of
  the phone for each new hole) or reads a recording from Photos or Files: each new
  hole lands on the board as it is found, each series on a card of its
  own, saved as the next series of the session, which is dated when it was shot,
  with a timeline of the shots and the series totals. In debug builds Källa also
  starts demo shots: a seeded shooter's shots come in every two seconds, series
  after series, as if live from the box. On a found card (followed,
  or a photo's) a tap adds a hole the finder missed; moving, adding or taking away
  a hole on it is kept as an edit beside where the hole was. If the board can't
  load, the tab falls back to the drawn target.
- **Photo review, on Skjut**: Källa in the toolbar takes a photo of the card
  (the camera shows the black's outline as it finds it, white until the black is
  centred, seen square-on, at least 40 % of the picture's short side and sharp,
  then green, and says in words what to change), or picks one from Photos or
  Files (JPEG, HEIC, PNG), or the bundled sample. It is straightened on the black
  disk and the printed rings, the holes are found and fitted and shown as thin
  gauge-size outlines to confirm, flag, remove, add (tap) or move (hold and drag,
  with a loupe), with the printed rings to compare and how closely they were
  fitted. "Spara session" saves it as a session dated when it was taken (from its
  EXIF), each change kept beside what was found, and puts its holes on the board;
  the sample's holes only go on the board.
- **Inställningar**: the calibre, the card on the board, 5 or 10 shots a series,
  the training decimals (shown on the scoreboard and in the series card, labelled
  "träning": 11 − (d − r_g)/25 mm to a tenth, at most 10,9 and 0,0 for a miss),
  whether new shots are read aloud, and the sight's click value at 25 m, which
  the summary turns into clicks. Handedness, the target type and the language
  wait for what uses them: the error hints, more targets, English.
- **Sessioner**: the sessions by week, newest first; a swipe deletes one. A
  session opens on all its holes on one target with the group's centre, each
  series on its score strip, and the same summary as when it ended.

## Where it differs from the MVP

`docs/MVP.md` is the spec; so far, milestones M0 to M3 are built, and these
choices differ from it:

- The target is the 3D board, calm and straight, not a flat `Canvas`; the
  sessions' overview target is drawn with `Canvas`.
- The scoreboard is drawn in code, dark first with one orange accent, until
  there are scoreboard graphics to frame it.
- One package with two targets (`TraffbildCore`, `TraffbildBoard`) and the app,
  rather than five packages; the Pi link comes with M4, and with it the Box tab.
- Shots can also be tapped in, followed through the phone's camera or read from
  a recording.
- Inställningar has no handedness, target type or language yet: nothing reads
  them until the error hints (M7), more targets and English.
- Skjut's controls sit in the tab bar's accessory, on its glass, rather than as
  four custom glass controls floating over the page; custom glass is left for the
  bar shown while shots are followed. Their text grows with Dynamic Type only as
  far as the accessory holds it (up to xxxLarge where the phone's width allows),
  and a long press shows each control large, as in the system's own bars; the
  page above scales all the way.
- The series card is a sheet that grows out of the series button, on a solid
  surface and just as tall as its rows, rather than the pill morphing into the
  card with `glassEffectID`.
- Where the card is saved ("Sparas i sessionen 30 okt.") is said in the series
  card's header rather than under the strip, so that at rest the page ends above
  the controls.

## Layout

- `Packages/TraffbildCore`: a Swift package with no UI. The scoring and
  statistics are a port of the web page's `core.js` (scoring with the 9.65 mm
  centre-fire gauge, exact score odds, the centre, flyer and Rayleigh tests),
  the session statistics and the photo pipeline ported from
  `scripts/photo.swift` (black-disk ellipse, rectification with a homography
  fitted to every printed ring, the ring-median deviation map, disc fits with
  touching holes masked, the local ring correction and each hole's sd).
  It also has the spec's score check: each hole's margin to its line and to
  the next one in, and the sequence tracker for recordings: each frame locked
  onto the card at a reduced size (on the black's edge, or on the printed rings
  where a scope's eyepiece hides the edge), lined up with the card as last
  accepted, a compact change that holds for three frames counted as a hole and
  placed by its opening's edge. A card so small in the frame that a hole is under 4 pixels
  across is followed, but nothing on it is counted (the app asks to zoom in).
- `Packages/TraffbildCore/Sources/TraffbildBoard`: the 3D board. The card's
  textures are drawn with Core Graphics in millimetres, in 4 x 4 tiles at 16 px/mm
  so that a change redraws only the tiles it touches: the tiled paper, the print
  from the shared spec cut to the card's outline, and each hole stamped from a decal atlas
  with its opening cut to alpha 0, so the backer shows through.
- `Traffbild/Resources/Board/`: the board's assets, rendered in Blender by the
  web project (`swift scripts/target.swift ios`, `Exports/ios/`) and copied
  unchanged: the four centre cards' papers, the hardboard backer, the hole atlas
  (.22 and 9 mm, eight shapes each) and the studio environment.
  `manifest.json` gives each file's scale and colour space.
- `Traffbild/`: the SwiftUI app. SwiftData keeps the sessions in
  `Sessions.store` in Application Support (`StoreV1`: sessions of series of
  holes in whole micrometres, each hand edit kept beside the original); a store
  that won't open leaves the app in memory for that launch, and says so. The
  target is drawn with `Canvas` from the geometry in the shared spec, not from bitmaps.
  The icon is rendered in Blender by the web project's
  `scripts/blender/store_renders.py -- icon`.
- `TraffbildUITests/`: the accessibility audit over each tab and the hole check,
  the board's flows, and a session from Starta serie to Sessioner.

## Tests

Core tests (Swift Testing, on the Mac, no simulator): the golden values of
`core.test.mjs` with the same tolerances, scoring in whole micrometres at every
ring edge for both gauges, the session statistics, the photo pipeline on two
range photos, which must reproduce every fitted shot of the web project's
`data/fits` within 0.5 mm, targets drawn with holes at known places, and the
sequence tracker on a 12 s clip of the web project's labelled recordings
(`Exports/dataset/sequences`). The golden images (`Resources/GoldenImages`: the
two range photos, whose references are not gauge-checked, and three drawn
targets) must give every hole within the MVP's 0,3 mm, its score, and no other
hole; a case that can't yet says why in its `knownIssue`. The pipeline's
stages are signposted (`com.antonsmedberg.traffbild`, category `photo`) for
timing in Instruments.

```sh
cd Packages/TraffbildCore && swift test
```

The tracker on all of the labelled recordings (about a gigabyte, outside this
repository), best in release; it prints a table of holes found, how late, false
holes and series totals:

```sh
cd Packages/TraffbildCore && TRAFFBILD_SEQUENCES=/path/to/sequences \
  swift test -c release -Xswiftc -enable-testing --filter evaluation
```

App unit tests (Swift Testing, in the app on a simulator): the session store
(a bad file, deletes, edits, a reviewed photo saved with its changes), a session
on Skjut series by series and the card kept in step with its saved series,
following shots from a recording or the camera, stopped or started again while
it waits, the board's card changes, and the score strip's layout.

```sh
xcodebuild test -project Traffbild.xcodeproj -scheme Traffbild \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -collect-test-diagnostics never -only-testing:TraffbildTests
```

Accessibility audit (UI tests, simulator; one test per tab, the series card, the
hole check on the board, the photo review and the summary; the summary's runs on
demo shots, so it needs a debug build):

```sh
xcodebuild test -project Traffbild.xcodeproj -scheme Traffbild \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -collect-test-diagnostics never \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testShootTab \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testSeriesCard \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testHoleCheck \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testSessionSummary \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testImageReview \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testSessionsTab \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testSettingsTab
```
