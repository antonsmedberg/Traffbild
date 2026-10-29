# Träffbild

A 25 m precision pistol trainer for iPhone. It scores a photographed paper target
on the phone and teaches you to read your groups: where the centre sits, how
large the spread is, whether a pattern is more than chance, and what would gain
points. It is the native sibling of the Träffbild web page and implements the
same rules, formulas, wording and look (`~/Developer/Sandbox/skjuttavla/SPEC.md`).
The interface is Swedish.

## What is in it

- **Skjut**: a fresh centre card on a 3D board (RealityKit) that sits straight
  like a print: GESAB by default, or SPORTEC, Krüger orange or GES grey, each with
  its own size, corner cuts and paper (SPEC.md), picked with the calibre in the
  menu at the top. One finger tilts the card, freely to 25 degrees and then giving
  way like a scroll view pulled past its end (never past 35); two fingers twist it
  (15 degrees, giving way to 20), slide it and pinch it (1 to 8 times, giving way
  a quarter either side). Let go, it springs back straight and keeps its zoom,
  with a light tap of the phone each time it is pushed past a limit; a double tap
  sets it straight and whole. It leans up to 3 degrees as the phone tilts, and
  settles straight when the phone is held still; not with Reduce Motion. Tap the
  card to add a hole or check one, hold a hole a moment to lift it and drag it
  where it goes, take it away in the check, or fire simulated shots one at a time
  with the active gun and shooter profile. The holes are torn through to the
  hardboard behind; the only mark on the card is a thin ring round the hole being
  checked. The score strip keeps score with "?" where a value is in doubt. Ångra,
  Följ and Skjut sit on glass above the tab bar, and a fresh card is in the card
  menu. "Följ" follows the card live through the camera (its picture with the
  card's lock drawn, pause and resume, a tap of the phone for each new hole) or
  reads a recording from Photos or Files: each new hole lands on the board as it
  is found, each series of five on a card of its own, saved as a series dated when
  it was shot, with a timeline of the shots and the series totals. If the board
  can't load, the tab falls back to the drawn target.
- **Foto**: a photo of the card (camera, Photos or Files) is straightened on the
  black disk and the printed rings, the holes are found and fitted, and shown as
  thin gauge-size outlines to confirm, remove, add (tap) or move (drag, with a
  loupe). Each scored photo is saved as a series dated when it was taken (from
  its EXIF) and kept in step with every change, so Analys follows the progress;
  "Visa på tavlan" puts its holes, with their uncertainty, on the Skjut board,
  where Kontrollera gives each value's chance. A bundled sample photo shows the
  flow and is never saved.
- **Analys**: each test as one plain word (Säker, Trolig, Inget säkert), the
  numbers in a drawer, the heat map from 10 shots, series totals and, from four
  series on two days spread over at least two weeks, a progress forecast with
  its 80 % band that looks no further ahead than the series reach back. CSV
  export.
- **Simulera**: gun and shooter profiles at 25 or 50 m, the exact odds per
  series and what gains the most points.
- **Lär dig**: five short lessons and a cause quiz.

## Layout

- `Packages/TraffbildCore`: a Swift package with no UI. The scoring and
  statistics are a port of the web page's `core.js` (scoring with the 9.65 mm
  centre-fire gauge, exact score odds, the centre, flyer and Rayleigh tests,
  heat maps), the SPEC v4 additions (plain verdicts, profiles, distance,
  forecast, quiz, export) and the photo pipeline ported from
  `scripts/photo.swift` (black-disk ellipse, rectification with a homography
  fitted to every printed ring, the ring-median deviation map, disc fits with
  touching holes masked, the local ring correction and each hole's sd).
  It also has the SPEC v5 score check: each hole's margin to its line and to
  the next one in, and the sequence tracker for recordings: each frame locked
  onto the card at a reduced size (on the black's edge, or on the printed rings
  where a scope's eyepiece hides the edge), lined up with the card as last
  accepted, a compact change that holds for three frames counted as a hole and
  placed by its opening's edge. A card so small in the frame that a hole is under 4 pixels
  across is followed, but nothing on it is counted (the app asks to zoom in).
- `Packages/TraffbildCore/Sources/TraffbildBoard`: the 3D board. The card's
  textures are drawn with Core Graphics in millimetres, in 4 x 4 tiles at 16 px/mm
  so that a change redraws only the tiles it touches: the tiled paper, the print
  from SPEC.md cut to the card's outline, and each hole stamped from a decal atlas
  with its opening cut to alpha 0, so the backer shows through.
- `Traffbild/Resources/Board/`: the board's assets, rendered in Blender by the
  web project (`swift scripts/target.swift ios`, `Exports/ios/`) and copied
  unchanged: the four centre cards' papers, the hardboard backer, the hole atlas
  (.22 and 9 mm, eight shapes each) and the studio environment.
  `manifest.json` gives each file's scale and colour space.
- `Traffbild/`: the SwiftUI app (SwiftData for profiles and saved series). The
  target is drawn with `Canvas` from the geometry in SPEC.md, not from bitmaps.
  The icon is rendered in Blender by the web project's
  `scripts/blender/store_renders.py -- icon`.
- `TraffbildUITests/`: the accessibility audit over the five tabs.

## Build and run

Requires Xcode 27 and XcodeGen. `project.yml` is the source of truth for the
Xcode project:

```sh
xcodegen generate --spec project.yml --quiet
xcodebuild build -project Traffbild.xcodeproj -scheme Traffbild \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

Core tests (Swift Testing, on the Mac, no simulator): the golden values of
`core.test.mjs` with the same tolerances, the v4 additions, the photo
pipeline on two range photos, which must reproduce every fitted shot of the web
project's `data/fits` within 0.5 mm, and the sequence tracker on a 12 s clip of
the web project's labelled recordings (`Exports/dataset/sequences`).

```sh
cd Packages/TraffbildCore && swift test
```

The tracker on all of the labelled recordings (about a gigabyte, outside this
repository), best in release; it prints a table of holes found, how late, false
holes and series totals:

```sh
cd Packages/TraffbildCore && TRAFFBILD_SEQUENCES=~/Developer/Sandbox/skjuttavla/Exports/dataset/sequences/sample \
  swift test -c release -Xswiftc -enable-testing --filter evaluation
```

App unit tests (Swift Testing, in the app on a simulator): following shots from
a recording or the camera, stopped or started again while it waits.

```sh
xcodebuild test -project Traffbild.xcodeproj -scheme Traffbild \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -collect-test-diagnostics never -only-testing:TraffbildTests
```

Accessibility audit (UI tests, simulator; one test per tab, and the hole check
on the board):

```sh
xcodebuild test -project Traffbild.xcodeproj -scheme Traffbild \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -collect-test-diagnostics never \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testShootTab \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testHoleCheck \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testPhotoTab \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testAnalysisTab \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testSimulateTab \
  -only-testing:TraffbildUITests/AccessibilityAuditTests/testLearnTab
```

Launch arguments: `-demo` (an in-memory store with seeded series and a series on
the card), `-tab skjut|foto|analys|simulera|lar` and `-samplePhoto` (read the
bundled photo on the Foto tab).
