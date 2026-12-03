# Klavomova app preview — scene plan, music and sound

Plan for a scripted screen recording of Klavomova and an edit that fits the App Store app preview rules. Nothing here is built yet: this file is the shot list, the Suno prompt and the sound list the capture and edit scripts will follow.

## Status — parked 2026-12-03

Paused until the release build is feature-complete; the final takes must show the release behaviour.

Done:

- Scene plan, captions in EN and UK, App Store rules, Suno prompts.
- Music chosen and measured (see "Chosen track"); 30 s window fixed at 40.125–70.125 s.
- Sound effects downloaded, first picks in [sfx.json](sfx.json), soft balance in `edit/sound_mockup.py`.
- Scene driver and take recorder in `drive/`; launch arguments for the `en` and `uk` demo state verified.

Next, in order:

1. Dry run `drive/take.sh prepare en`, then `drive/take.sh scene 1 en`, from a terminal with Accessibility and Screen Recording. Untested so far: finding panel rows through Accessibility, video-to-log sync, scene 6 with a hand-typed `unlock`.
2. Re-check the scenes against the release UI (menu rows, Settings, Cleaning Mode) and update the driver titles if they changed.
3. Record all scenes in `en` and `uk`.
4. Write the edit: crop and zoom per scene, captions from JSON, effects placed from the event logs, encode to the App Store spec.
5. Decide the Mac App Store question (App Sandbox) before uploading.

Local only (git-ignored, not on other machines): `assets/sfx/` (re-download from [sfx-sources.json](sfx-sources.json)), `assets/music/clean-bar-ending.mp3` (the original is in the user's Suno library and Downloads), renders and takes.

## Deliverables

| Cut | Length | Use | Format |
| --- | --- | --- | --- |
| `preview-en`, `preview-uk` | 30 s (15 bars at 120 BPM) | App Store app preview, one per localization | 1920 × 1080, 30 fps, H.264 High ≤ 4.0, 10–12 Mbps, stereo AAC 256 kbps 48 kHz, `.mp4` |
| `web-en`, `web-uk` | 45–60 s | README, website, social posts | Same encode; may also export 1080 × 1080 |
| Screenshots | — | App Store screenshots | 2880 × 1800 PNG, grabbed from the same takes |

### App Store rules that shape the edit

Source: [App preview specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications), [Show more with app previews](https://developer.apple.com/app-store/app-previews/), read 2026-12-03.

- Mac previews: 1920 × 1080, landscape only, 15–30 s, max 30 fps, H.264 or ProRes 422 HQ, ≤ 500 MB, up to three per localization.
- Show only content of the app itself; no hands or over-the-shoulder footage. Graphics and simple transitions (dissolves, fades) are fine.
- Previews autoplay muted, so captions carry the story and the sound is a bonus.
- No dates or "new for winter" copy, no prices. Music must be licensed.
- The default poster frame is at 0:05. That frame must be clean: caption fully on screen, no transition in progress.

### Open questions

- **Mac App Store at all?** The App Store requires App Sandbox. `Configuration/Base.xcconfig` has `ENABLE_APP_SANDBOX = NO`, and KV-15 plans a Developer ID build. Whether the event taps, Accessibility replacement and input filtering work under the sandbox is unverified. The web cuts are useful either way.
- **TextEdit on screen.** The correction is visible only inside another app's text field. Apple's "only content within the app" rule may be read strictly. Mitigation: keep the menu bar icon and Klavomova's popup in every correction shot, and show TextEdit as plain, unbranded paper (no toolbar, cropped window chrome).
- **Ukrainian app name.** The UI keeps `Klavomova` in both localizations. The captions below do the same until a Ukrainian name is decided.

## Localizations

App Store Connect holds previews per localization, and the app ships `en` and `uk` (KV-21). Each language gets its own takes and its own render. The music, sound effects and timeline are shared.

| | `en` cut | `uk` cut |
| --- | --- | --- |
| Klavomova UI | English | Ukrainian |
| Launch arguments | `-AppleLanguages (en) -AppleLocale en_US` | `-AppleLanguages (uk) -AppleLocale uk_UA` |
| Captions | EN column below | UK column below |
| What gets typed | The same words in both: `ghbdsn` → `привіт`, `руддщ` → `hello`, `щл` → `ok`, `unlock` | Same |
| Screenshots | 2880 × 1800 set from the `en` takes | Set from the `uk` takes |

Other localizations fall back to the `en` preview until they get their own.

The demo runs the Debug build with launch arguments only, so the app code stays untouched and the user's saved settings are not changed. Arguments go to the argument domain of `UserDefaults`, which overrides stored values for that launch:

- `-layoutAutomaticReplacementEnabled YES -layoutCorrectionPaused NO`: replacement on, not paused.
- `-layoutExceptions <> -layoutApplicationProfiles <> -layoutActionHotKey <>`: empty data, so no saved exceptions, per-app profiles or a custom shortcut leak into the take; the shortcut falls back to the default `⌃⇧⌘K`.
- `-KlavomovaSeasonPreview 2027-01-01` (web cut only): seasonal effects available on any date in Debug builds.

TextEdit menus follow the system language. The cuts crop them out, so one system language serves both takes.

## Capture setup

- **Display:** record the built-in Retina display at native resolution (16:10). The edit crops 16:9 regions and zooms in, so the menu bar stays sharp at 1080p.
- **Desktop:** plain dark wallpaper, Finder desktop icons hidden, Focus "Do Not Disturb" on, Dock hidden. Other apps' menu bar items are cropped out, or hidden with a menu bar manager if one is installed.
- **Input sources:** `ABC` and the modern `Ukrainian` only, as in the KV-03 checks.
- **TextEdit:** a new plain-text document, 28 pt SF Pro, window centred and sized to the 16:9 safe area.
- **Demo state:** set by launch arguments (see Localizations); no demo code in the app. CPU, RAM and SSD show real values, so close heavy apps before a take.
- **Driver:** `drive/Driver.swift` types each scene with human timing (70–110 ms per key, slight jitter), switches input sources, presses the hotkeys, clicks the menu bar item and panel rows through Accessibility, and logs every event with a wall-clock timestamp. `drive/take.sh` records the screen with ffmpeg next to the driver, so the log lines up with the video and drives sound placement in the edit.
- **Permissions:** the terminal that runs the driver needs Accessibility; the recorder needs Screen Recording. The user grants both once.
- **Cleaning Mode:** the filter blocks synthetic events (KV-11), so the driver cannot type `unlock`. The user types `unlock` on the physical keyboard during that take, or the take shows the countdown reaching zero.

## Timeline — 30 s App Store cut

Music at 120 BPM in 4/4: one bar is 2 s, so the cut has 15 bars. Every cut and caption change lands on a bar line, and big hits land on beat 1.

| # | Time | Bars | On screen | Caption EN / UK | Sound |
| --- | --- | --- | --- | --- | --- |
| 1 | 0:00–0:06 | 1–3 | TextEdit, `ABC`. Type `ghbdsn`, then Space. The word turns into `привіт`, and the input source flips to `Ukrainian`. Slow push-in on the word. | **Typed in the wrong layout?** → (bar 2) **Klavomova fixes it as you type.** / **Набрали не в тій розкладці?** → **Klavomova виправляє це під час набору.** | Music intro. Real key clicks. Soft "pop" on the replacement. Tiny glass tick when the input source changes. |
| 2 | 0:06–0:10 | 4–5 | Same document. Type `руддщ`, then Space → `hello`. The layout returns to `ABC`. | **English ↔ Ukrainian, both ways** / **Англійська ↔ українська, в обидва боки** | Key clicks. Pop. |
| 3 | 0:10–0:16 | 6–8 | Type `щл`, then Space. A passive suggestion `ok` appears above the caret. A keycap overlay shows `⌃⇧⌘K`, the action panel opens, Return picks **Replace**, and the word becomes `ok`. | **Not sure? It asks first.** / **Є сумнів? Спершу запитає.** | Soft bloop when the suggestion appears. Three key thuds for the hotkey. Confirm tick on Replace. |
| 4 | 0:16–0:20 | 9–10 | Zoom to the menu bar. Click the Klavomova icon: the Liquid Glass panel opens with the correction toggle, EN / UK, Actions, Cleaning and Resources. | **Lives in your menu bar** / **Живе у смузі меню** | Airy whoosh as the panel opens. Mouse click. |
| 5 | 0:20–0:24 | 11–12 | Open **Mac Resources**: the CPU, RAM and SSD rings fill. | **CPU, memory and disk at a glance** / **Процесор, пам’ять і диск одним поглядом** | Short rising shimmer while the rings fill. |
| 6 | 0:24–0:28 | 13–14 | **Start Cleaning**: the screen goes dark and the countdown runs. The user types `unlock`, the letters spring in one by one, and Return ends the session. Shot sped up 2× if needed. | **Wipe the keyboard. Nothing gets typed.** / **Протріть клавіатуру. Нічого не надрукується.** | Music drops to the pad. Low soft thump on dark. Ascending plucks, one per letter of `unlock`. |
| 7 | 0:28–0:30 | 15 | Settings window header: app icon (glass key with «ї») and the name. Hold. | **Klavomova — the right layout, every word.** / **Klavomova — правильна розкладка в кожному слові.** | Final hit and a short chime tail. Music button ending on beat 1 of bar 15, faded out by 0:30. |

Poster frame (0:05): bar 3 of scene 1 — `привіт` on screen, second caption fully visible.

### Extra scenes for the web cut (45–60 s)

Insert between scenes 3 and 4, then scenes 4–7 as above.

| # | Bars | On screen | Caption EN / UK |
| --- | --- | --- | --- |
| W1 | 2 | Type a terminal command and an AI command such as `/model` in a chat composer. Nothing gets replaced. | **Leaves commands and code alone** / **Команди й код не чіпає** |
| W2 | 2 | Settings → app profiles: set one app to **Off** and another to **Auto**. | **Per-app rules** / **Правила для кожного застосунку** |
| W3 | 2 | Keyboard-only walk through the action panel and Settings with a visible focus ring. | **Works without a mouse** / **Працює без миші** |
| W4 | 3 | Season preview: garland under the top bar, snow settling on window edges, the cursor nudging the bulbs. | **A little winter, if you want it** / **Трохи зими, якщо хочеться** |

W4 is for the web cut only: the App Store preview stays up all year and should not carry seasonal copy.

## Captions style

- SF Pro Display Semibold, 64 px on the 1080p canvas, white on a dark glass pill (blur behind, 70% black, 24 px radius), lower third.
- In on the bar line with a 6-frame fade and 12 px rise; out with a 6-frame fade.
- Keycap overlays (`⌃`, `⇧`, `⌘`, `K`, Return) as light glass keycaps that press down in time with the key sound.
- Captions live in one JSON file per language, so the EN and UK cuts render from one timeline.

## Music — Suno prompts

Generate on a paid Suno plan (Pro or Premier). Songs made on the free plan stay Suno's property and are non-commercial, and a later upgrade does not license them retroactively ([Suno help: rights and ownership](https://help.suno.com/en/articles/2416769)). A third-party source reports monthly download caps for commercial use in terms revised in 2026. Check the current terms in Suno before using a track.

Settings: Instrumental on. Generate four to six takes per prompt and pick one with a clean 120 BPM grid and a hard ending or a clean bar to cut on. Suno writes 2–4 minute tracks; the edit takes a 30-second window and fades the tail.

### Chosen track

`assets/music/clean-bar-ending.mp3` ("Clean Bar Ending", made with Suno). Measured from the file:

- 74.1 s, MP3 48 kHz stereo, −17.5 LUFS integrated, LRA 3.5 LU.
- Tempo 120.0 BPM. Downbeats fall at 0.125 s + 2 s × n.
- Strong hits at about 66.2 s and 68.2 s. From 68 s the track decays (−25 dBFS at 68 s, −32 at 70 s, −60 at 73 s) and is silent from 73.0 s.
- The 30 s cut uses track time 40.125–70.125 s. The final hit at 68.125 s lands on 0:28, the start of scene 7, and a 0.6 s fade closes the tail at 0:30. A listening copy is `assets/music/preview-30s-cut.m4a`.

Unverified: the plan the track was made on. Commercial use needs a Pro or Premier plan at the time of generation.

### Prompt A — glassy minimal (primary)

Style:

```
minimal electronic, modern tech product demo, 120 BPM, 4/4, bright major key, glassy plucked synths, soft marimba, light glitch percussion, finger snaps, warm sub bass, airy pads, playful and confident, clean crisp mix, wide stereo, no vocals
```

Lyrics field (structure only, no words):

```
[Intro]
[Main Theme]
[Build]
[Drop]
[Break]
[Final Hit]
[End]
```

Exclude styles: `vocals, choir, heavy distortion, dubstep, aggressive drums, lo-fi vinyl noise`

### Prompt B — warm, with a Ukrainian accent

```
warm indie electronic, 120 BPM, 4/4, major key, subtle sopilka flute motif, plucked bandura-like strings, soft electronic drums, gentle claps, round bass, airy pads, optimistic and cozy, polished modern mix, no vocals
```

Same lyrics field as A.

### Prompt C — upbeat electro-pop (for the web cut)

```
upbeat electro-pop instrumental, 120 BPM, 4/4, punchy but clean drums, bright synth chords, glassy arpeggios, sidechained pads, catchy hook, energetic tech launch video, crisp loud mix, no vocals
```

Lyrics field:

```
[Intro]
[Verse]
[Pre-Chorus]
[Chorus]
[Break]
[Chorus]
[Outro]
[End]
```

Notes: no artist names in prompts (Suno rejects them). If the tempo drifts, regenerate rather than time-stretch more than 3%.

## Sound effects

Licensing rule: CC0 sounds may be committed. Pixabay, Mixkit and Sonniss sounds may be used in the video but not redistributed as raw files, and this repository is public. So all downloaded audio goes in `Marketing/AppPreview/assets/` (git-ignored), and the table below records where each file came from.

I cannot listen to audio. The candidates are chosen by name, tags and duration; the user picks the final sounds by ear on `assets/audition.html` (190 candidates grouped by role, with tick boxes that build a picks list). [sfx-sources.json](sfx-sources.json) records the origin and licence of every downloaded file. Kenney's site and Pixabay refuse scripted downloads (HTTP 403): the Kenney packs came from their CC0 GitHub mirrors, and Pixabay is not used yet.

| Role | Scenes | Character | First choice | Fallback |
| --- | --- | --- | --- | --- |
| Key presses, Space, Return | 1–3, 6, W1–W3 | Real MacBook keys, close and dry | Record our own keyboard: about 60 single presses, 10 Space, 10 Return. Free of licence issues and true to the Mac. | [OpenGameArt laptop typing](https://opengameart.org/node/190926) (CC0); Pixabay "keyboard typing" |
| Word replaced | 1, 2 | Short soft pop, about 80 ms | [Kenney Interface Sounds](https://kenney.nl/assets/interface-sounds) (CC0, 100 files) | Mixkit UI pops |
| Input source flips | 1, 2 | Tiny glass tick, high | Kenney Interface Sounds | Kenney UI Audio |
| Suggestion appears / closes | 3 | Gentle bloop up / down | Kenney Interface Sounds | Mixkit |
| Hotkey keycaps | 3 | Three muted thuds | Own keyboard recording (modifier keys) | Kenney UI Audio |
| Replace confirmed | 3 | Bright confirm tick | Kenney Interface Sounds | Kenney UI Audio |
| Mouse click on the menu bar | 4 | Trackpad click | Own trackpad recording | [Kenney UI Audio](https://kenney.nl/assets/ui-audio) (CC0, 50 files) |
| Toggle switch | W2, W4 | Small mechanical switch | Kenney UI Audio | Kenney Interface Sounds |
| Panel opens | 4 | Short airy whoosh, under 400 ms | [Mixkit whoosh](https://mixkit.co/free-sound-effects/whoosh/) | [Pixabay sound effects](https://pixabay.com/sound-effects/) "soft whoosh" |
| Scene transitions | between scenes | Very soft swish, mixed low | [Mixkit transition](https://mixkit.co/free-sound-effects/transition/) | Pixabay |
| Resource rings fill | 5 | Rising shimmer, about 1.2 s | Pixabay "shimmer riser" | Mixkit cinematic |
| Cleaning screen goes dark | 6 | Low soft thump or power-down | Pixabay "soft impact" | Sonniss GDC bundle |
| `unlock` letters | 6 | Six plucks, pitched up one step each | One Kenney pluck pitched in the edit | Glass tap from Pixabay |
| End card | 7 | Short glassy chime with tail | Pixabay "glass chime" | Mixkit |
| Garland and snow | W4 | Faint sparkle, light bells | Pixabay "magic sparkle" | Mixkit |

Licences, as stated by the sources on 2026-12-03:

- **Kenney:** CC0, attribution optional.
- **Pixabay:** free for commercial use, no attribution required, no redistribution of the raw files ([Pixabay license](https://pixabay.com/service/license/)).
- **Mixkit:** the Mixkit License allows commercial video, attribution not required, no redistribution of the raw sounds. Some Mixkit items carry a Restricted License instead, so check each download.
- **Sonniss GDC bundles:** royalty-free, no attribution, no republishing of the raw files and no AI training. Terms change between years, so check the bundle's licence text.
- **Freesound:** the licence varies per sound. Use only items filtered to CC0.

Apple's own system sounds are not used: their licence for marketing use was not checked.

## Audio mix

- Music bed at about −20 LUFS under the sound effects; duck by 3 dB under each caption change.
- Key presses at −24 to −28 LUFS short-term, panned slightly toward the caret; the rest of the UI sounds 2–4 dB above the keys.
- Final master −16 LUFS integrated, true peak −1 dBTP, AAC 256 kbps stereo 48 kHz.
- The cut must also read with the sound off: every point is in a caption.

The first picks per role are in [sfx.json](sfx.json), chosen by measured length, level and tone balance rather than by ear. `python3 -I edit/sound_mockup.py` renders `assets/renders/sound-mockup-30s.m4a`: the music window plus 56 effects at the planned scene times. In that mix the music bed sits at −8 dB, and effects are kept soft: their peaks sit 2.5–4.5 dB above the bed's peaks, with the end chime at about 6 dB over the music's final hit. The master uses one static gain to −16 LUFS and a limiter (−1.2 dBFS peak). A dynamic `loudnorm` is not used, because it rides the gain and undoes the balance. Keystroke times are placeholders until a real take's driver log replaces them.

## Files to come

```
Marketing/AppPreview/
  PLAN.md               this file
  scenes.json           timeline: shots, bars, crop rects, captions per language
  sfx.json              chosen sounds: role, file, source URL, licence
  drive/                driver script for the scripted takes
  edit/                 ffmpeg render script: crop, zoom, captions, mix, encode
  assets/               downloaded and recorded audio, music, raw takes (git-ignored)
```
