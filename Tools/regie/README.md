# regie

The organizer's macOS dashboard for the demo ("Regie"). A SwiftUI window, built as a SwiftPM
executable, that runs the real `FriendFinderEngine` and CoreBluetooth link layer on this Mac,
exactly as `Tools/ffnode` does, and sends signed announcements and programme changes to the
phones over Bluetooth. Demo tool only: not part of the product. The UI is in Romanian.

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

## The window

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
