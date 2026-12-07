# Tavelkamera iOS app: MVP

Oct 29, 2026 · @Anton Smedberg

## Product and MVP scope

The MVP scores an ISSF 25 m precision or 50 m pistol target shot by shot, live from the box at the firing line. It runs the same pipeline on a photo, so you can prove the scoring before the hardware exists.

The closest app today is [TargetScan](https://apps.apple.com/app/id448045769). It scores photos of 230+ targets for $17.99 and claims 0.2 to 0.5 mm accuracy. Träffbild's edge is live scoring from the firing line, with no walk to the target.

**In the MVP**

- **Connect:** join the box's Wi-Fi, find it over Bonjour, live preview, lock exposure, frame the target.
- **Live scoring:** each new hole is found, scored with the ISSF gauge rule for .22 or 9 mm and shown on the scoreboard.
- **Image mode:** take a photo or import one from Photos or Files. Same pipeline, same scoreboard.
- **Correct a shot:** drag, add or delete a hole. Borderline shots get a "check with gauge" flag.
- **Sessions:** series of 5 or 10 shots, totals, inner tens, mean point of impact, group size and history on the device.
- **AI coach:** a short on-device summary after each session, built from the computed numbers.
- **Polish:** the scoreboard graphics, Liquid Glass controls, haptics and the score read aloud.

**After the MVP**

- 25 m rapid fire and air pistol targets.
- Live Activity and Dynamic Island with the last shot and running total.
- Apple Watch tap on every shot.
- Siri and Spotlight through App Intents.
- A hole detector trained on its own images.
- PDF and CSV export, iCloud sync.

**Out of scope:** several lanes at once, competition scoring and user accounts. This is a training tool, not ISSF-certified scoring.

**Platform:** iOS 27.0 minimum, iPhone first, Xcode 27 and Swift 6.4 with strict concurrency. The AI features need a device with Apple Intelligence. Everything else works without it.

## Design direction

The target and the scoreboard are the hero, and glass is only for controls. Apple's guidelines put Liquid Glass in the control and navigation layer and say not to use it in the content layer ([HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)). On iOS 27 people can also slide the glass from clear to fully opaque ([What's new in SwiftUI, WWDC26](https://developer.apple.com/videos/play/wwdc2026/269/)), so every screen must work at both ends.

**Principles**

- **Content is solid.** The target image, shot marks and scoreboard are drawn sharp and opaque. Glass floats above them: tab bar, toolbar, the capture button and the connection pill.
- **One accent colour.** Take it from the scoreboard assets. If they have none, use the orange from the box's sealing ring, so the app and the hardware match.
- **Numbers are the typography.** The last shot is the largest thing on screen. Use monospaced digits and `contentTransition(.numericText())` so scores roll instead of jump.
- **Dark first.** Follow the system setting, but design the dark version first: a range is often dim, and the white target then becomes the brightest thing on screen.
- **Motion means something.** A new shot ripples in at its spot on the target, then slides into the shot list. Haptics scale with the score: a firm tap for a 10, a soft one for the rest. Everything respects Reduce Motion.

**Liquid Glass rules for the build**

- Standard controls get glass for free. Custom glass goes on at most four floating controls per screen, grouped in one `GlassEffectContainer`, which Apple recommends for performance ([Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)).
- `.regular.interactive()` for custom controls. `.clear` only over the live camera image, with a 35 % dark dimming layer when the image is bright.
- One `.buttonStyle(.glassProminent)` per screen, on its main action: Start session, Capture or Score.
- `glassEffectID` and `matchedGeometry` let the floating score pill morph into the full series card.
- New in iOS 27: `Tab(role: .prominent)` puts Shoot at the bottom trailing edge, `toolbarMinimizeBehavior(.onScrollDown, for: .navigationBar)` in History, and `swipeActions` on any view to delete a shot.

**Scoreboard assets**

- Import them into the asset catalog as PDF or SVG with vector data preserved. Use PNG at @3x only where there is no vector.
- They are read into `DesignTokens.swift`: colours, corner radii, an 8-point spacing grid and the type scale.
- The graphic is the frame. Every number is live SwiftUI text on top of it, never baked into the image, so it animates, scales with Dynamic Type and reads in VoiceOver.

**Accessibility**

- VoiceOver says each shot as a sentence: "Shot 7, nine, low left".
- Colour never carries meaning alone: every score has its number too.
- Test Dynamic Type up to the accessibility sizes, Reduce Transparency and Increase Contrast.

## Screens and flow

&#91;embedded content: screens and flow · 4 tabs, 6 screens\]

The Box tab is only for setup. Once the box is framed, every session starts from Shoot, the prominent tab, and ends saved in Sessions.

- **Live session:** the target in one `Canvas` with rings and shots, the scoreboard, a series strip, a floating score pill and glass controls for start or end series, undo and flag.
- **Image review:** the photo with fitted rings, every hole with its score, editing under a magnifier.
- **Session summary:** totals, mean point of impact, group size, sight correction and the AI coach card.
- **Session detail:** the whole session on one target, the series table and the stats.
- **Connect and frame:** QR join, live preview, drag to frame the target, exposure lock, temperature and battery.
- **Settings:** calibre, target, handedness, sight click value, spoken score, training decimals and language.
- **Onboarding:** three screens on first launch: what it does, connect the box, allow local network.

## Architecture

&#91;embedded content: architecture · 5 packages, 3 image sources\]

Frames from the box, the mock and the phone all go through the same `TargetCore`. Only scored shots reach the UI, the store and the coach, so a bug in scoring shows up the same way everywhere and is fixed in one place.

| Package | Holds | Depends on |
| --- | --- | --- |
| `TargetCore` | Target specs, geometry, finding, hole detection, scoring, stats | Accelerate, Vision |
| `PiLink` | Discovery, the WebSocket actor, frame decoding, reconnects | Network, ImageIO |
| `Store` | SwiftData models for sessions, series, shots and edits | SwiftData |
| `DesignSystem` | Design tokens, scoreboard, glass controls built from the scoreboard assets | SwiftUI |
| `Features` | Screens and their `@Observable` models, coach, settings | All of the above, Foundation Models |

## Core logic

Every shot goes through the same five steps, whether the image comes from the Pi or from a photo: find the target, map it to millimetres, find new holes, score them and check the result. All of it lives in one Swift package with no UI, so it can be unit-tested on golden images.

**1. Find the target**

- Find the black aiming disc (Ø200 mm): threshold, then take the largest dark region near the centre of the frame.
- Fit an ellipse to its edge with RANSAC. It gives the centre, the scale and the correction for a slightly tilted view.
- Refine with the printed ring lines: sample along radial lines, find the ring edges and fit circles by least squares. This gives a sub-pixel centre.
- At 25 m behind a 190 mm lens the view is close to straight-on, so an affine correction should be enough. Verify this on real images.
- On every new frame, align to the reference frame with Vision's `TrackHomographicImageRegistrationRequest` to cancel wind and tripod drift.

**2. Map pixels to millimetres**

- Store a `TargetGeometry`: centre in pixels, millimetres per pixel, rotation, and the target spec.
- The ISSF 25 m precision and 50 m pistol target has a 50 mm ten ring, and each ring adds 50 mm of diameter out to 500 mm ([TargetLog](https://target-log.net/blog/issf-target-dimensions-ring-sizes/)). The inner ten is 25 mm.
- Show the measured resolution in the app, for example 0.20 mm per pixel.

**3. Find new holes**

- Keep a reference image for the series, taken after the last accepted shot. Average 3 to 5 frames to cut noise and heat shimmer.
- Align the new image to the reference, subtract, threshold, clean up the mask and take the connected regions.
- Keep regions whose size and roundness match the calibre. At 0.20 mm per pixel a .22 hole is about 28 px across and a 9 mm hole about 45 px.
- A region much larger than one hole may be two overlapping shots. Fit two circles, and ask the shooter when it is unclear.
- The hole centre is the centroid of the region, refined by a circle fit to its edge.
- Holes inside the black disc only show if there is a light backing board behind the target. The box plan already calls for one.

**4. Score with the ISSF rule**

A hole that touches the outer edge of a ring gets the higher value (ISSF paper target scoring rules 5.2.1 and 1.1.2). The app scores the hole centre plus the gauge radius, like a plug gauge:

```latex
s = \min\left(10,\ \max\left(0,\ \left\lfloor 11 - \frac{d - r_g}{25} \right\rfloor\right)\right)
```

- d = distance from the target centre to the hole centre in millimetres.
- r\_g = gauge radius: 2.8 mm for 5.6 mm (.22) ammunition, 4.825 mm for centre fire with the 9.65 mm gauge ([ISSF rules 1.4.1 and 1.4.3](https://backoffice.issf-sports.org/getfile.aspx?mod=docf&pane=1&inst=31&iist=29&file=ISSF-Rules-for-Paper-Target-Scoring.pdf)).
- Inner ten: d − r\_g ≤ 12.5 mm. Compute in whole micrometres, not floating point: with x = d − r\_g, the score is 10 when x ≤ 0 and otherwise max(0, 10 − (x − 1) div 25 000). A floating-point test of the formula above scored a shot on a ring edge wrong.
- Borderline: when d − r\_g is within 0.15 mm of a ring edge, or within twice the measured uncertainty, the shot is flagged "check with gauge".
- A training decimal, 11 − (d − r\_g) / 25 capped at 10.9, is shown as an option and labelled as a training value, not an ISSF score.

**5. Confidence and correction**

- Every shot carries a confidence built from alignment error, hole roundness and contrast. Low confidence shows amber and asks for a confirm.
- The shooter can drag a shot under a magnifier, add a missed shot or delete a false one.
- Every edit is saved with the original value. Those pairs become training data for a hole detector later.

**Stats, all deterministic and unit-tested**

- Series and session totals, inner tens.
- Mean point of impact in millimetres, group size (largest centre-to-centre distance plus calibre) and mean radius.
- Sight correction: the mean point of impact divided by the sight's millimetres per click at 25 m, which the shooter enters once.

## Pi link

The app joins the box's own Wi-Fi, finds it with Bonjour and talks to it over one WebSocket: JSON for control, binary frames for images. The protocol is the one in the box plan, implemented as written.

**Connecting**

- **Join:** `NEHotspotConfiguration` with the box's network name and password. Print both as a QR code inside the back panel, scan it once, keep it in the Keychain. Needs the Hotspot Configuration capability.
- **Find:** `NetworkBrowser` looks for `_tavelcam._tcp` and hands back an endpoint you connect to directly ([Network framework](https://developer.apple.com/documentation/network)). Fallback: `tavelkamera.local` on port 8000.
- **Talk:** `NetworkConnection` with the `WebSocket` protocol over TCP, both iOS 26 and later ([WebSocket](https://developer.apple.com/documentation/network/websocket)). Hide it behind a `PiTransport` protocol. If the new API fights you, swap in `URLSessionWebSocketTask` without touching the rest.
- **Info.plist:** `NSLocalNetworkUsageDescription`, `NSBonjourServices` with `_tavelcam._tcp`, and `NSAllowsLocalNetworking` under App Transport Security.

**Messages from the app**

| type | Fields | What it does |
| --- | --- | --- |
| `hello` | `appVersion`, `protocol: 1` | Handshake. The Pi answers with `status`. |
| `preview.start` | `fps` 1 to 15, `width` up to 1280, `quality` 50 to 90 | Low-resolution live view |
| `preview.stop` |  | Stops the live view |
| `roi.set` | `x`, `y`, `w`, `h` as 0 to 1 of the sensor | Crops around the target at full pixel density |
| `scoring.start` | `fps` 1 to 5, `quality` 85 to 95 | Full-resolution crops for scoring |
| `scoring.stop` |  | Stops the scoring frames |
| `capture` | `id` (UUID) | One full-resolution still. The Pi answers `captured`. |
| `camera.set` | `exposureUs`, `gain`, `awb`, all optional | Locks exposure so frames compare |
| `record.start`, `record.stop` | `id` | Video on the Pi |
| `ping` | `t` | Every 5 seconds |

**Messages from the Pi:** `status` (`protocol`, `cpuTempC`, `throttled`, `battery`, `mode`, `roi`), `captured` (`id`, `url` at `/photos/<id>.jpg`, `width`, `height`, `timestamp`), `error` (`code`, `message`, `requestType`) and `pong` (`t`).

**Binary frames:** a 16-byte little-endian header, then a JPEG. Header: `kind` (UInt8, 1 = preview, 2 = scoring), 3 reserved bytes, `sequence` (UInt32) and `timestamp` in milliseconds (UInt64). Decode with ImageIO off the main actor.

**Behaviour**

- A `PiLink` actor owns the connection and exposes its state as an `AsyncStream`: searching, joining, connecting, ready, reconnecting, failed.
- It reconnects on its own after 1, 2 and 4 seconds and sends `hello` again.
- It drops a frame when the previous one is still being processed, so latency stays low.
- `error` with `code: busy` means another phone controls the box. The app says so in plain words.
- Before the box is used on a range with other people, add a shared secret to `hello`.

**A mock Pi for testing without hardware**

- `tools/mock_pi.py` speaks the same protocol on the Mac and announces `_tavelcam._tcp` on the local network.
- It streams target images from a folder. In synthetic mode it draws an ISSF target and adds one hole every few seconds at a known position, so the app's scores can be checked automatically.
- Python packages: `websockets`, `zeroconf`, `pillow` and `numpy`. All four are on PyPI under those names (checked 29 October 2026).

## Image mode

Image mode runs the exact same scoring core on a still image. You can verify the app on real targets today, and keep a set of reference photos that every build must pass.

- **Sources:** the app's own camera, `PhotosPicker`, Files through `fileImporter` (JPEG, HEIC, PNG) and stills from the Pi's `capture`.
- **Camera:** AVFoundation with `AVCapturePhotoOutput`. A live overlay outlines the black disc and turns green when the target is square, sharp and fills the frame.
- **Flow:** pick target and calibre, the app finds the target, shows every hole with its score, you confirm, drag, add or delete, then save it as a session.
- **All holes at once:** a photo has no "before" image, so image mode finds every hole in one pass instead of comparing frames.
- **Light behind the target:** holes in the black disc only show with light behind them. Hold the target against a window, or put a second phone or iPad with a white screen behind it. TargetScan uses the same trick.
- **Show the fit:** a toggle draws the fitted rings over the photo with the fit error in millimetres. When the rings don't sit on the printed lines, the scores aren't trusted.

**Reference photos (the proof that it works)**

- `Tests/GoldenImages/` holds at least 20 photos of real targets. You score each one by hand with a gauge and save the values as JSON beside the photo.
- A Swift Testing suite runs the core on every photo in every build.
- Done when every shot gets the right value and no false holes appear. Then repeat with frames from the box.

## AI features

The AI explains and assists, but it never sets a score. Scores come from the deterministic core, and the on-device model turns the computed numbers into words. Everything runs on the phone.

**In the MVP**

- **Coach summary after each session.** A `LanguageModelSession` fills a `@Generable` `CoachReport`: summary, one strength, one thing to work on, sight correction and a drill. The input is the computed stats: series totals, mean point of impact in millimetres and as a clock direction, group size trend and flagged shots.
- **Error hints from a rule table.** A fixed table maps group shape and offset to the common pistol error causes, such as low-left for a right-handed shooter. The model only phrases what the table found, and the app labels it as a hint.
- **Target check in image mode.** iOS 27 lets you pass images to the model with `Attachment(image)` ([Analyzing images with multimodal prompting](https://developer.apple.com/documentation/foundationmodels/analyzing-images-with-multimodal-prompting)). A `@Generable` enum picks the target type or "not a target" with greedy sampling, and the shooter confirms.

**After the MVP**

- **Siri and Spotlight.** iOS 27 App Intents entity and intent schemas let people ask for "my best series this week" in plain language ([WWDC26 iOS guide](https://developer.apple.com/wwdc26/guides/ios/)).
- **Own hole detector.** Train it on the corrected shots and run it with Core AI, the new on-device model framework in iOS 27.
- **Longer analyses.** Private Cloud Compute is free for apps in the App Store Small Business Program under 2 million first-time downloads, according to the same guide. It needs the `com.apple.developer.private-cloud-compute` entitlement.

**Guardrails**

- Check `SystemLanguageModel.default.availability`. Hide the AI features when it is unavailable, and never block scoring.
- Use the Evaluations framework from iOS 27 to test that every number in a coach report exists in its input.
- The model's tone follows the app language, Swedish or English.

## Performance and quality budgets

These are targets I set for the MVP, not measured numbers. Each one has a check, so a build either meets it or doesn't.

| Measure | Target | Check |
| --- | --- | --- |
| Frame in to score on screen | Under 300 ms | `os_signpost` interval in Instruments |
| Shot fired to score on screen | Under 1.5 s at 2 scoring frames a second | Mock Pi timestamps |
| Live preview | 15 fps with no UI hitches | Instruments Hitches |
| Score accuracy | Every shot right on the reference photos, centre within 0.3 mm of the hand measurement | Swift Testing |
| False holes | None on the reference sequences | Swift Testing |
| Saved box to connected | Under 3 s | `os_signpost` |
| Memory during a session | Under 300 MB | Instruments Allocations |

**How to hit them**

- Decode JPEG with ImageIO and process with Accelerate or Metal, never on the main actor.
- Reuse pixel buffers instead of allocating per frame.
- Draw the target, rings and shots in one SwiftUI `Canvas`, not hundreds of views.
- Keep custom glass to one `GlassEffectContainer` per screen.
- `@Observable` models and small views, so a new shot redraws only the shot list and the scoreboard.

## Milestones

Nine milestones, each small enough for a session or two of work. Scoring and image mode come first, because they prove the idea without the box.

- [ ] **M0. Project and design system.** Xcode project, local packages, the project notes, the scoreboard assets imported, `DesignTokens.swift`. Done when it builds, the tests run and a preview shows the scoreboard with sample numbers.
- [ ] **M1. Scoring core.** Target spec, geometry, the scoring rule in micrometres, stats, and a renderer that draws synthetic targets with holes at known positions. Done when every synthetic test passes, including shots exactly on ring edges.
- [ ] **M2. Image mode.** Camera, Photos and Files, target finding, one-pass hole detection, fit overlay, editing and saving. Done when all reference photos score right with no false holes.
- [ ] **M3. Shoot screen and scoreboard.** Target view, scoreboard with its graphics, shot list, series, history, glass controls, haptics and spoken score. Done when it has been walked through on an iPhone with VoiceOver, the largest text size and Reduce Transparency.
- [ ] **M4. Mock Pi and Pi link.** `tools/mock_pi.py`, the `PiLink` actor, discovery, preview and reconnects. Done when the app finds the mock on the Mac, the preview runs at 15 fps, and it recovers when you stop and start the mock.
- [ ] **M5. Live scoring.** Frame differencing on the stream, alignment, a new reference after each shot. Done when a synthetic stream of 60 shots scores right and each shot shows within 1.5 s.
- [ ] **M6. The real box.** Join by QR code, exposure lock, framing the target, first test at 25 m. Done when three series at 25 m match a hand gauge.
- [ ] **M7. AI coach.** Coach report, error-hint table, target check, availability guard and evaluations. Done when a test proves no report contains a number missing from its input.
- [ ] **M8. Release polish.** App icon, a three-screen onboarding, settings, privacy texts and a TestFlight build. Done when the TestFlight build runs on a phone.

## Sources

Pages opened on 29 October 2026.

- [What's new in SwiftUI, WWDC26 session 269](https://developer.apple.com/videos/play/wwdc2026/269/)
- [WWDC26 guide to iOS 27](https://developer.apple.com/wwdc26/guides/ios/)
- [Human Interface Guidelines: Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
- [Foundation Models](https://developer.apple.com/documentation/foundationmodels)
- [Analyzing images with multimodal prompting](https://developer.apple.com/documentation/foundationmodels/analyzing-images-with-multimodal-prompting)
- [Network framework](https://developer.apple.com/documentation/network), [NetworkConnection](https://developer.apple.com/documentation/network/networkconnection) and [WebSocket](https://developer.apple.com/documentation/network/websocket)
- [Vision](https://developer.apple.com/documentation/vision)
- [ISSF Rules for Paper Target Scoring, 2022 edition](https://backoffice.issf-sports.org/getfile.aspx?mod=docf&pane=1&inst=31&iist=29&file=ISSF-Rules-for-Paper-Target-Scoring.pdf)
- [TargetLog: ISSF target dimensions](https://target-log.net/blog/issf-target-dimensions-ring-sizes/)
- [TargetScan on the App Store](https://apps.apple.com/app/id448045769)
- [Xcode 27 release: Swift 6.4, shipped 14 September 2026](https://blakecrosley.com/blog/xcode-27-release) (a developer's blog, not Apple)
