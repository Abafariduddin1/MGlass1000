<h1 align="center">◈ MangaGlass</h1>

<p align="center"><strong>Read manga. Tune your music. Give Spotify a glass finish.</strong></p>

<p align="center">
  <img alt="Source release 3.3" src="https://img.shields.io/badge/SOURCE-v3.3-A78BFA?style=for-the-badge&amp;labelColor=241A37">
  <img alt="Build target iOS 14 and later" src="https://img.shields.io/badge/iOS-14%2B-5EEAD4?style=for-the-badge&amp;labelColor=102D30">
  <img alt="Architecture arm64" src="https://img.shields.io/badge/ARCH-arm64-FFB86B?style=for-the-badge&amp;labelColor=352519">
</p>

<p align="center">
  <a href="#install"><strong>Build &amp; install</strong></a> ·
  <a href="#music"><strong>My Songs</strong></a> ·
  <a href="#record"><strong>Test recording</strong></a> ·
  <a href="#reader"><strong>Reader &amp; themes</strong></a> ·
  <a href="#help"><strong>Troubleshooting</strong></a>
</p>

MangaGlass adds a **Manga** tab to Spotify on iPhone. Open a chapter, resume a bookmarked page, or play an imported song while you read. Each song remembers its own speed and bass settings.

> [!IMPORTANT]
> **Starting with a ZIP?** GitHub builds the tweak from the source ZIP. Sideloadly combines the resulting `MangaGlass.dylib` with your Spotify IPA. SideStore installs the exported IPA on your iPhone.

<a id="install"></a>

## ⚡ Build & install

You’ll need a GitHub repository you can run Actions in, Sideloadly on your computer, a clean Spotify IPA, and SideStore set up on your iPhone.

| File in your hands | Where it goes |
| --- | --- |
| `MangaGlass-v3.3-source.zip` | Unzip on your computer. Copy its contents into your repository as described below. |
| `MangaGlass-Dylib.zip` | Download from a successful GitHub build. Unzip it to get `MangaGlass.dylib`. |
| `MangaGlass.dylib` + your Spotify `.ipa` | Open both in Sideloadly using the steps below. |
| Exported `.ipa` | Open in SideStore on your iPhone. |

### 1 · Build the tweak on GitHub

1. Unzip the source and open the **MangaGlass** folder. Copy everything **inside** it into your repository. You should see `README.md`, `Makefile` and `Tweak.x` together on the repository’s front page.
2. Include the hidden **`.github/workflows/build.yml`** file and commit the files. A push to `main` or `master` starts the build. To start one manually, open **Actions → Build MangaGlass Dylib → Run workflow**.
3. Open the successful run. Under **Artifacts**, download **MangaGlass-Dylib** and unzip it. The file you need for the next step is **`MangaGlass.dylib`**.

### 2 · Export your IPA in Sideloadly

1. On your computer, drag the clean **Spotify IPA** into Sideloadly’s main window.
2. Open **Advanced Options**. In the tweak injection area, add **`MangaGlass.dylib`**. If you’re updating a working setup, use the same Substrate or Substitute support as before and include only one MangaGlass dylib.
3. Choose **Export IPA**, click **Start**, and save the exported `.ipa` somewhere you can find it.

### 3 · Install on iPhone

Transfer the exported IPA to **Files** on your iPhone. In **SideStore → My Apps**, tap **+** and select it. Once installed, open Spotify and look for **Manga** beside **Create**. Some Spotify layouts show a floating Manga button instead.

<a id="music"></a>

## 🎧 My Songs

Open **Manga → My Songs → +** and pick an audio file from Files. Pause Spotify playback, open the imported song, and tap **Play**. **Edit details** lets you change its title, artist and album. Swipe left on a song to remove its local copy.

| Preset | Speed | Bass |
| --- | --- | --- |
| Original | 1.00× | 0 dB |
| Sped up | 1.25× | 0 dB |
| Slowed | 0.80× | 0 dB |
| Bass + | 1.00× | +6 dB |

Fine-tune speed from **0.50× to 2.00×** and bass from **0 to +12 dB**. Speed changes pitch along with tempo. You can keep listening while reading. Closing the Manga library stops local playback.

<a id="record"></a>

## ◉ Test Wi-Fi recording

**Experimental in v3.3.** Portable checks passed. The iOS build and Spotify capture still need verification on a device. Capture depends on the app supplying track details and iOS delivering audible app audio. Saved tracks stay on the phone. This feature requires no Drive or Worker setup.

1. Connect to Wi-Fi. Open **Manga → My Songs → Record → Start Wi-Fi session** and approve the iOS prompt. Leave the microphone off.
2. Play a short track you have permission to record. Start at the beginning, turn crossfade off, and keep the phone unlocked for the first test.
3. Check **Record** for the track title, an increasing count of seconds received, and **signal detected**. Let the track finish and look for **Saved**.
4. Stop the session and pause Spotify. Turn on airplane mode, make sure Wi-Fi is off, then play the saved track from **My Songs**.

The session skips tracks already saved. It discards silent or interrupted takes. A three-minute stereo recording at 44.1 kHz and 16 bits takes about **32 MB**. Captures are excluded from device backups.

<a id="reader"></a>

## 📖 Reader & themes

| To do this | Open this |
| --- | --- |
| Read an image chapter or PDF | **Manga** → choose a folder and title. Adaptive PDF mode can trim generous page margins. Choose Original for PDFKit paging. |
| Resume an EPUB | **Manga → Bookmarks** or **Continue**. EPUB bookmarks restore the chapter and your place within it. |
| Change the appearance | **Manga → Settings → Spotify and Manga appearance**. Try Midnight, Ocean, Rose, Pearl, Spotify, or a custom palette. Native Liquid Glass requires iOS 26. |
| Make a Drive audio file available offline | In its player, choose **File options → Open in My Songs**. The first import stores a local copy. |

<a id="help"></a>

## 🛠 Troubleshooting

| What you see | What to check |
| --- | --- |
| **No build workflow in Actions** | Open the repository root and check for `.github/workflows/build.yml`. If everything sits inside another `MangaGlass/` folder, move its contents up one level. |
| **GitHub gives you another ZIP** | Open it. `MangaGlass.dylib` means you have the build artifact. `Makefile` and `Tweak.x` mean you have source. |
| **Waiting for track details** | Check the buffer count. A rising count means app audio buffers arrived, but the track information needed to identify and time the song is still missing. |
| **Waiting for the next track start** | Start a different song from its beginning with the session already running. |
| **Seconds increase, but “waiting for sound” stays on screen** | Buffers are arriving without a detectable audio signal. Check the last result after the track ends. |
| **Recording stops when the phone locks** | Repeat the same test unlocked. iOS may suspend monitoring while locked. |

For a recording issue, include the **exact status and last result**, the iOS and Spotify versions, and whether the screen was locked. For a build issue, include the first error from the failed GitHub Actions step.

## Technical reference


<details>
<summary><strong>Supported formats and reader behaviour</strong></summary>

| File | Reader | Limits |
| --- | --- | --- |
| PDF | Adaptive pages or original PDFKit view | Password-protected PDFs show an error. |
| JPG, PNG, WebP, GIF, HEIC and other ImageIO images | Manga reader | Animated images display a still page; decoding depends on iOS. |
| EPUB 2/3 | Local WebKit chapter reader | Unencrypted EPUBs with XHTML/HTML/SVG spine content. Scripts and remote resources are blocked. DRM content and ZIP64 are not supported. |
| MP3, M4A, AAC, WAV, AIFF, CAF, FLAC | Apple player | Native iOS codec support applies. Files stream from Drive through the Worker. |
| MOV, MP4, M4V and other listed video MIME types | Apple player | Container recognition does not guarantee that iOS supports the codec. Unsupported streams show a retry/error screen. |
| TXT, RTF, CSV, DOC/DOCX, XLS/XLSX, PPT/PPTX, Pages, Numbers, Keynote | Quick Look | Preview support depends on iOS. Uploaded files are supported; Google Docs/Sheets links are not exported. |

EPUB chapters follow the package spine rather than filename order. The chapter menu shows resource names. Reflowable books have text-size and serif/system-font choices. Fixed-layout books preserve their layout and WebKit zoom. Standard font obfuscation permits reading with the system-font fallback; no content decryption is performed.

Version 3.1 resolves package/chapter paths explicitly and supports raw or percent-encoded spaces, Unicode names, nested folders, and literal percent signs in package filenames. Both sides of WebKit's directory check use canonical paths. Missing/generic MIME declarations for HTML/SVG are recognized by extension. XML errors identify the file and line. Failed books are removed from the cache so Retry fetches a fresh copy. The failing EPUB was not attached; these changes address parser defects and packaging variations, rather than a verified repair of that particular file.

EPUB extraction runs on a serial background queue, validates paths and checksums, and reads one file at a time. Limits: 4,096 entries, 32 MiB per extracted file, and 256 MiB total. Temporary extracted files are removed when their reader is released. Only the original book download is kept in the existing bounded cache.

**PDF fitting:** Adaptive view fits the artwork inside an oversized white PDF sheet by default. Turn off **Fit PDF artwork in adaptive view** to keep the whole sheet. Cropping happens before spread splitting; layout uses the resulting aspect ratio. Original PDF view preserves the file's layout and uses native swipe paging horizontally or continuous scrolling vertically. Landscape two-page PDF view scrolls continuously.

Save EPUB bookmarks with the bookmark button or exit prompt. They restore chapter and scroll fraction. Media bookmarks restore playback time; document bookmarks reopen the file, without a page-position guarantee. **Bookmarks → tap** and the library's **Continue** shortcut support the new types.

Media begins with your play tap. Pause Spotify before starting your own audio if it is already playing: this tweak does not hook Spotify's playback engine or replace its remote-command handlers. Media streaming is not an offline-download feature.

</details>

<details>
<summary><strong>Glass styling and Manga tab placement</strong></summary>

### Glass and appearance

Open **Manga → settings → Spotify and Manga appearance**.

- Five presets: Spotify, Midnight, Ocean, Rose, and Pearl; plus a Custom palette.
- Custom accent, background, and text colors have a color wheel, brightness slider, preview, and editable six-digit hex field at the bottom. Changes apply when you tap Apply.
- Regular or Clear native glass, a glass-buttons toggle, and corner-shape choices.
- Optional matching of neutral Spotify text to the theme. Artwork and existing colored content keep their colors.
- Copy/paste appearance themes as JSON. Imports accept appearance preferences only.

Example:

```json
{"theme":"ocean","glass":true,"glassStyle":"regular","glassButtons":true,"hostText":true,"roundness":"20"}
```

Standard navigation bars, tab bars, and toolbars use UIKit's appearance API. App-owned buttons use native Clear glass on iOS 26 and transparent outlined controls on older systems. Spotify keeps its button configurations, images, titles, layout and update handlers; explicit neutral fills are cleared without replacing its buttons with generic glass configurations. Neutral content surfaces share the theme background instead of accumulating grey rectangles. The Spotify preset uses pure black. Artwork, videos and original PDF content retain their colors and layout.

Spotify's private/custom surfaces vary by version. The bounded adapter covers recognized Spotify screens, UIKit bars, visible foreground buttons, and neutral list/text surfaces; it cannot promise that every custom-rendered component adopts native glass. This is appearance customization, not desktop Spicetify's CSS/plugin runtime.

Reduce Transparency disables glass materials. The theme remains available with solid backgrounds. On older iOS releases the fallback is an approximation, not the native iOS 26 Liquid Glass renderer.

### Manga beside Create

The default **Manga entry → Beside Create** option identifies a visible Create tab and places an app-owned tab row over the original row. Each Spotify item routes to its original tab controller or original control action. Spotify's tab views, transforms, controller order and hit-test geometry are untouched. Manga has a separate action that opens the library; it does not invoke Create. Selection follows Spotify's active tab, so Manga is not permanently highlighted.

The adapter needs identifiable tab labels, usable original actions and enough room for the row. Private/custom dock hierarchies or localized labels may prevent detection. In that case Spotify's original row remains visible and a draggable Manga fallback appears above it; turn it off with **Show fallback if dock unavailable**. **Floating button** remains an explicit placement choice. Rotation, screen changes, and standard tab-bar layout trigger coalesced refreshes; the replacement row never triggers the original row's layout hook.

</details>

<details>
<summary><strong>Reader fixes and performance history</strong></summary>

### UI fixes in this update

- Removed generic glass configurations from Spotify buttons, which could erase their custom icons and labels.
- Grey neutral fills now match the selected background; native reader buttons use Clear glass.
- Replaced tab-view translations with a separate tab row and explicit original-action routing.
- Manga is an unselected tab while Spotify is visible and hides while its library/reader is open.
- Adaptive PDF fitting trims large empty margins and reports the artwork's aspect ratio.
- Original PDF mode enables horizontal paging and vertical continuous scrolling.
- Theme colors have a wheel, brightness control and hex input.
- EPUB path resolution and error reporting are more tolerant of common packaging variations; failed downloads can be retried fresh.

Idle stability changes remove stock-tab transforms, repeated configuration assignment on each dock refresh, and native glass construction inside small Spotify controller views. Backgrounding hides the overlay and its replacement bar does not re-enter the stock layout hook. There is no 13-second timer in this source. The reported idle crash cannot be confirmed resolved without running the injected IPA on the affected phone or examining its crash report.

Earlier reader fixes remain:

- Bar materials no longer sit over buttons; normal, compact, and scroll-edge appearances share explicit foreground colors.
- Manga's opener stays hidden even when a reader presents another dialog.
- Reusing a zoomed manga cell restores page-swiping state.
- A page turn that does not move no longer waits indefinitely for a scrolling-animation callback.
- Folder requests reject stale callbacks after refresh or another request.
- Initial/very narrow collection widths produce valid cell sizes.
- Continue and bookmark labels distinguish pages, EPUB chapters, and playback time.
- EPUB link anchors keep their destination instead of always resetting to the chapter top.
- Themed counters, settings, and document titles remain legible and use the original file name.

### Performance choices

The defaults retain normal reader quality. The optional lower-memory reader mode remains available.

- No global view-layout hook, display-link polling, or continuous screen traversal. Standard tab-bar events queue one refresh; unchanged replacement items, frames and selection are left alone.
- Theme passes are bounded and happen on mount/settings changes. Theme colors are cached.
- Spotify buttons retain their own rendering. Native materials are limited to UIKit bars and app-owned controls; recycled rows do not receive their own live effects.
- Reader rendering is serial, with request cancellation, one-group prefetch, and an 18/48 MiB decoded-image cache. Long strips have a separate bounded pixel budget.
- Native PDF display and background raster jobs use separate PDF objects. Cropped pages retain only their displayed bitmap, and Core Image is initialized only when a reader filter needs it.
- EPUBs display one chapter at a time in a nonpersistent WebKit session. Video/audio streams use byte ranges rather than downloading an entire movie first.

These choices reduce CPU/GPU and memory work, but smoothness, temperature, battery use, and appearance on an iPhone 13 need device profiling in the actual IPA. Use the device checks below before relying on the build.

### Performance changes in 3.2

- Neutral speed and EQ bypass their effects. The local engine starts on Play, pauses on Pause and is released on Stop or at track end.
- Visible pages still render normally. The reader cancels speculative work when you leave or the app becomes inactive. It skips preloading while Low Power Mode is on or the phone reports serious thermal pressure.
- Whole pages without filters reuse the decoded image. A page only needs a compact bitmap copy when a crop actually removes pixels and the filter has not already produced a separate bitmap.
- Floating-button mode skips the dock search. Other dock searches convert coordinates only for matching candidates. Disk cache maintenance skips sorting whenever the cache is within budget.

</details>

<details>
<summary><strong>Validation and device checks</strong></summary>

### Validation

Run the existing **Build MangaGlass Dylib** workflow to compile the iOS tweak and run the Apple-native tests. The portable suite covers preset selection, custom values, range limits, 28 reader geometry checks, 5,000 randomized layouts, 19 archive tests and 26 Worker tests. The macOS checks exercise WAV import, two songs with the same title, metadata and preset persistence, Drive deduplication, corruption handling, and removal. They also run the EPUB fixture suite. This source update was checked with the portable suite on Linux. The iOS build, audio output, host compatibility, and energy impact need Apple hardware validation.

### Device checks

1. Home, Search, Your Library, Now Playing, Create, and Manga still respond. Confirm that the Manga entry does not overlap another tab's tap target.
2. Open a PDF, image chapter, EPUB, MP3, MOV/MP4, and a document; try a mixed folder, a missing file, and an unsupported codec.
3. Bookmark an EPUB halfway through a chapter and media halfway through playback. Resume through Continue and Bookmarks.
4. Rotate manga on a spread, zoom/pan, reuse cells by swiping rapidly, try vertical reading, and switch to original PDF view.
5. Try all presets, custom colors, theme copy/paste, Regular/Clear glass, Reduce Transparency, and glass off. Controls should remain visible.
6. Repeat navigation and content opening while watching memory and frame pacing on the oldest target phone. Check accessibility text sizes and VoiceOver.
7. Import two songs, edit title/artist/album, and give them different presets. Listen, pause and resume, switch songs, then reopen the app and verify each preset. Check speaker and headphones. Try a corrupt file and confirm that a failed import leaves no song in the list.
8. For an energy comparison, use the same phone, brightness, output, book and song. Compare the previous and current builds separately while reading and sitting idle. Record CPU and Energy Impact in Instruments. Check that the local audio engine is idle after pausing or finishing a track.
9. Leave Spotify Home idle for at least a minute, then repeat in Manga, original PDF and EPUB views. If the app exits, retain the Spotify .ips crash report, including the exception and crashed-thread backtrace. A screenshot alone cannot identify that crash.

</details>

<details>
<summary><strong>Optional Drive library setup</strong></summary>

The cloud reader uses the version 3 Cloudflare Worker. For a new deployment, deploy `worker/worker.mjs`, set `DRIVE_API_KEY` as a secret, and configure `ROOT_FOLDER_ID`. If you host your own Worker, set its URL in `MGConfig.h` before building. An existing version 3 deployment can serve this update.

</details>

[GitHub Actions help](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow) · [Sideloadly](https://sideloadly.io/) · [SideStore](https://sidestore.io/) · [Theos](https://theos.dev/docs/)
