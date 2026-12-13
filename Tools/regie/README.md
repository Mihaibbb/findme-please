# regie

The organizer's macOS dashboard for the demo ("Regie"). A SwiftUI window, built as a SwiftPM
executable, that runs the real `FriendFinderEngine` and CoreBluetooth link layer on this Mac,
exactly as `Tools/ffnode` does, and sends signed announcements and programme changes to the
phones over Bluetooth. Demo tool only: not part of the product. The UI is in Romanian.

It is also the organizer's side of the FindMe module (SDK) of the Nibiru app: a wide window with
a sidebar whose pages show AGGREGATED numbers (people in the festival, crowd cells, places,
groups, promo campaigns) from demo data. The organizer sees numbers, never persons (DECISIONS 42,
92–94). See "The numbers pages" below.

## Start

    cd Tools/regie
    swift run regie          # debug only: the tool uses @testable import, like ffnode

Start it from Terminal: macOS asks once for Bluetooth for Terminal (System Settings → Privacy
& Security → Bluetooth). There is no .app bundle and no entitlement; the tool sets its
activation policy to `.regular` so its window comes to the front and takes keyboard input.

Type the organizer code in the field and press "Pornește". The field is a secure field: the
code is never shown, written to disk or logged, and the field is emptied after every start
attempt (the engine gets an in-memory store; see "What stays in memory" below). Closing the window, Cmd-Q, Ctrl-C or SIGTERM in Terminal stop the engine
and quit.

## Environment

- `FF_ORGANIZER_CODE`: the code, used when the field is left empty; with it the Regie starts
  at once. It is visible to anything that can read this process's environment: prefer typing
  the code in the field, and never put it in a script or a file in the repository. The Regie
  reads it once, removes it from its own environment (`unsetenv`, so no child process would
  inherit it) and stops holding its own copy after the first start attempt. The copy the
  kernel keeps of the launch environment cannot be removed by the process: it stays visible
  to `ps -E` for the same user until the Regie quits, and the shell that launched it may keep
  it in its history.
- `FF_ORGANIZER_PUBKEY`: the organizer public key (64 hex characters) the app builds carry.
  With it, a code that does not derive this key is refused on the start screen ("Cod
  greșit"), before any engine or Bluetooth manager exists. Without it, the engine is
  configured with the code's own key, as `ffnode --organizer-code` without
  `--organizer-pubkey`: any code starts, the strip says "cheie neverificată", and if the code
  is not the real one every phone rejects every announcement.
- `REGIE_DEMO`, `REGIE_SNAPSHOT`, `REGIE_SNAPSHOT_DELAY`: for this README's screenshots only
  (Terminal had no screen-recording permission). `REGIE_SNAPSHOT=<file.png>` renders the
  window's own content into the file after the delay (default 8 s; drawn in light mode), then
  closes the window. `REGIE_DEMO=programme` selects Corina Val with 23:30 and fills the
  composer; `REGIE_DEMO=sent` also sends that change and a fake announcement.

## Colours

The Regie wears the festival's own look, measured from nibiru.net: a black ground, white type, near-black grey cards with a thin grey line, and one soft pink used very little. All colours live in `enum Brand` (`RegieStyle.swift`); the heat map ramp is `HeatColor` (`HeatMapView.swift`).

| Role | Hex | Contrast |
|---|---|---|
| Ground | #000000 to #0A0A0A | white 21:1 / 19.8:1 |
| Card, raised or selected row, line | #111111, #1A1A1A, #303030 | white 18.9:1 / 17.4:1 |
| Secondary text (white at 60 percent) | on #000 / #111 / #1A1A1A | 7.4:1 / 7.2:1 / 6.9:1 |
| Quiet text (white at 50 percent) | on #000 / #111 / #1A1A1A | 5.3:1 / 5.3:1 / 5.2:1 |
| Accent, fills (main button, chosen segment, marker, main chart series) | #FFA0D1, pressed #E06AB8 | black label 11.2:1 / 6.9:1; white on it 1.9:1, never used |
| Accent, small text, rings, icons | #FF93D9 | 10.4:1 on #000, 9.4:1 on #111, 8.6:1 on #1A1A1A |
| Live, warning, danger (text on the card) | #5BE37D, #FFB84D, #FF5C6C | 11.5:1, 11.0:1, 6.3:1 on #111 |
| Danger fill under white text | #C9202A | 5.6:1 |
| Other chart series | #F2F2F2, #B8B8B8, #8A8A8A | 16.9:1, 9.5:1, 5.5:1 on #111 |

Pink is for the one main action of a screen (black label), the selected state (sidebar marker, chosen segment, a thin ring), small eyebrow labels, and the main series of a chart. No pink backgrounds, cards, gradients or glow. Status colours carry a word or an icon next to them.

Heat map: the lightness only rises, from #262626 through greys to #B0B0B0, and only the densest step is tinted to the pink (#FFA0D1), so density reads in grey too. Each cell's number is white or black, whichever is better on that cell's colour (4.6:1 at the worst point, the middle grey). Pink rather than the festival's yellow #FFD268 for "hot": it is the accent already used, so the Regie keeps one accent, and yellow would sit next to the amber of the warnings.

## The numbers pages

The sidebar has five pages. The first four read an `AnalyticsDataset` through the
`AnalyticsSource` protocol and need no Bluetooth: they work with the engine stopped, so this Mac
can show them without a Bluetooth permission. Every one carries the amber "date demo" tag while
the source is a demo.

- **Live**: people in the festival now (a big number that ticks), the day's curve with its peak,
  the crowd cells over the HALO outline (hall names in the margins, the other places as icons in
  their cell), the busiest places now, and a scrubber with play/pause and speed. Cells under
  10 people say "sub 10".
- **Locuri**: visits, mean dwell time and peak hour per place; hours per place for the chosen
  place; the biggest flows A → B (a flow under 10 people is not listed).
- **Grupuri**: alone against with friends, and the group-size bands 1, 2, 3–5, 6+ counted in
  PERSONS (they add up to the attendance).
- **Campanii**: the campaigns of the day with delivered, shown, opened, conversions and their
  rates against delivered; "Trimite o campanie" opens the sender. A campaign sent from here
  climbs live, but its counters are SIMULATED and say "contor simulat" (see below).
- **Anunțuri**: what the Regie always did (start with the organizer code, the ready-made
  announcements, the programme, the composer, the list of what was sent), unchanged in behaviour.
- **Export CSV** (per page, in the page's header): numbers only, UTF-8 with a byte-order mark,
  "sub 10" under ten, and the column `sursa` = "date demo" on every row while the source is a demo.

### Data

`backend/tools/generate-demo-data.js` (Node 20, no dependencies, fixed seed) writes
`Sources/RegieCore/Resources/demo-halo-1-zi.json` (one day at HALO, 3.600 people) and
`demo-nibiru-3-zile.json` (3 days, 25.000 unique people, the plan still HALO's). Regenerate with
`node backend/tools/generate-demo-data.js`; test with `node --test backend/tools/test/` (it also
checks that the committed files are what the generator writes now). The sidebar's "Set de date"
menu picks a bundled set or opens a file with an open panel.

File format (`schema` 1), aggregates only: `venue` (outline, halls), `grid` (`cellMeters`, rows,
columns, cells with centre), `places` (id, name, kind `stage|food|bar|toilets|medical|entrance`,
coordinate), `days[]` with `present[bucket]` (people inside at each quarter of an hour),
`occupancy[place][bucket]`, `heat[bucket][cell]`, `placeStats` (visits, mean dwell), `flows`,
`groups` (bands, persons and groups), `campaigns`; `festival` (unique people, groups). The rules
the numbers keep are in DECISIONS 93, in `checkCoherence` (JavaScript) and `Coherence` (Swift,
run when a file is loaded: a file that breaks one is refused).

Seam for real data: implement `AnalyticsSource` (RegieCore/Analytics/AnalyticsDataset.swift) and
return the same `AnalyticsDataset`; with `isDemo` false the "date demo" tags disappear. The
demo's heat cells are 15 m (HALO is 90 m across); the product's are 50 m (DECISIONS 38 and 92).

### The campaign counter is simulated

The sender sends the campaign text as an ordinary signed announcement (kind `information`, valid
one hour) when the Regie's Bluetooth link is started, and only shows the counter when it is not.
The climbing counters come from `CampaignCountsSource`; its one implementation,
`SimulatedCampaignCounts`, is a made-up curve and every place that shows it says "contor
simulat". When the real reporting exists, a source that asks it replaces the simulation
(`isSimulated` false) and no page changes (DECISIONS 94).

### Screenshots

`REGIE_SECTION` (`live|places|groups|campaigns|announcements`), `REGIE_SET=nibiru`, `REGIE_DAY`
(index), `REGIE_AT=22:30` (the replay clock), `REGIE_PLAY=1`, `REGIE_CAMPAIGN=1` (launch a
simulated campaign without sending anything) and `REGIE_WINDOW=1920x1080` set the window up for
a capture; take it with `screencapture -o -l <window number printed on stderr>`. None of them
starts the Bluetooth engine.

## The window (the "Anunțuri" page)

- Status strip: Bluetooth state (`currentStatus().bluetooth`), phones linked now (distinct
  `neighbourSession` values in `currentDiagnostics().links`, so a phone on two links counts
  once), phones heard in the last minute (`currentStatus().nearbyPhoneCount`, relayed ones
  included), organizer unlocked (`currentStatus().isOrganizer`), and whether the key was
  verified against `FF_ORGANIZER_PUBKEY`.
- The four ready-made announcements, the same as the phone organizer's (text, kind,
  validity). Each only fills the composer. "Schimbare de program" points to the Program
  section.
- Composer: kind, text with a live UTF-8 byte counter against 304 and the codec's real limit, 4 slices of at most
  76 bytes cut between characters (a diacritic that does not fit at the end of a slice moves to the next, so a
  text under 304 bytes can still be too long), as the engine counts: the
  whole text, trimmed, machine line and newline included), validity (30 min, 1 h, 3 h,
  12 h), "Trimite" (Cmd-Return), and a plain Romanian result.
- "Program": the invented demo programme by stage and time, as the phones would show it with
  the programme changes sent from this window that are still valid. Select an act; "Ora
  nouă" (type 23:30), "Altă scenă", "Anulat"; "Pune în mesaj" fills the composer with the
  machine line, greyed and locked, and the human text, editable. As on the phone, choices
  compare with the printed programme, and the newest change for an act decides alone.
  Changes sent by an earlier run or by a phone organizer are not known here.
- "Trimise", newest first: HH:mm:ss, kind, the text a phone shows, valid until / expired (from
  the engine's `announcements` stream), a "program" mark and a "fals (trebuie respins)" mark.
- Hidden fake announcement: **Control-Option-Command-F**, or the small unlabeled grey dot in
  the bottom-right corner. It opens a panel that sends an urgent announcement signed with a
  throwaway key made in memory, so every phone must reject it. It cannot be confused with a
  real send: the panel has a red banner and a red frame, its button is red and needs two
  deliberate clicks (the first only arms it, typing disarms it, and there is no Return
  shortcut), the text always starts with "ANUNȚ FALS: " whatever is typed, and the real
  "Trimite" only exists in the main window.

### What stays in memory

The organizer code is typed into a secure field (cleared after each attempt) or read from
`FF_ORGANIZER_CODE`. While the Regie runs, the engine keeps the code in its in-memory
`PersistedState` (`MemoryGroupStore`, never saved) and the key derived from it, as long as the
organizer is unlocked: that is what signs announcements. Swift strings cannot be wiped, so
earlier copies (the field's buffer, the string passed to `unlockOrganizer`) are freed but not
overwritten until the memory is reused, and macOS may swap pages (encrypted). Everything is
gone when the Regie quits. Nothing is written to disk, to `UserDefaults`, the pasteboard,
a log line or a child process (the Regie starts none).

### How the fake works

A second engine, made on the first fake, unlocked with a random throwaway code (never shown
or logged) and configured with that code's own key. It has no Bluetooth of its own: its link
layer (`AnnouncementOnlyLink`) hands only its announcement frames to the real engine's
CoreBluetooth link layer, which sends them on every open link. The real engine is never
stopped, locked or reconfigured, so there is no switch: real sending works the moment after.
Phones verify with the real key, count the frame as invalid and show nothing (they may still
relay the frame, as for any well-formed announcement frame; see `docs/TESTS_DEVICE.md`,
Test 23).

## Programme changes

No new wire format. A programme change is an ordinary announcement of kind `scheduleChange`
whose text is one machine line, `\n`, then the human text:

    @p1;<actID>;<time>;<stage>

`<time>` is `HHmm` (`0000`–`2359`), `x` (cancelled) or `-` (as printed); `<stage>` is `s1`,
`s2` or `-`; at least one is not `-`; times before 06:00 belong to the night of the same
festival day; the end moves with the start. Accepted: `@p1;a03;2330;-`, `@p1;a05;x;-`,
`@p1;a02;2100;s2`, `@p1;a04;-;s1`. Rejected (shown whole, as plain text):
`@p1;a03;2530;-`, `@p1;a03;-;-`, `@p2;a03;2330;-`, `@p1;a03;2330`, `@p1;zz9;2330;-`.

The demo programme (two stages, ten acts) is invented demo data.

**Keep in step with the app.** App files cannot be imported into a SwiftPM tool, so the pure
logic is copied into `Sources/RegieCore/`, each copy marked at its top:
`Programme.swift` (from `FriendFinderDemo/Sources/App/Programme.swift`),
`ProgrammeChange.swift` (`ProgrammeEncoder`, from
`Organizer/OrganizerProgrammeEncoder.swift`), `ComposerText.swift` (presets, validities,
budget and draft, from `Organizer/OrganizerPresets.swift` and `OrganizerModel.swift`) and
`OrganizerSentences` in `Strings.swift` (from `Organizer/OrganizerStrings.swift`). Change one
side, change the other. The test `fullTextsMatchThePhoneByteForByte` asserts the full texts
the phone writes for the four accepted vectors.

## Verified and not

- Verified by build and tests: `swift build`, `swift test` (every accept and reject vector,
  the four full texts byte for byte, presets, the composer budget, the "newest decides" rule).
- Verified on this Mac: the window starts with a throwaway code; Bluetooth comes up; an
  announcement and a fake are signed and appear in their engines' `announcements` streams
  (stderr lines `regie: ... announcements stream: 1 valid [...]`); closing the window stops
  the engine and the process exits.
- Not verified: that a phone receives, shows or rejects anything. Two programs on one Mac
  cannot see each other over Bluetooth; that needs the phone test in `docs/TESTS_DEVICE.md`
  ("Regia pe Mac").
