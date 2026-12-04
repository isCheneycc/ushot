<p align="right">
  <strong>English</strong> · <a href="./README.zh-CN.md">简体中文</a>
</p>

<h1 align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Ushot — capture, annotate, and pin screenshots in a native, local-first macOS workflow">
</h1>

<p align="center">
  <a href="#one-capture-one-continuous-workflow">Workflow</a> ·
  <a href="#what-ushot-does">Features</a> ·
  <a href="#try-ushot-from-source">Try from source</a> ·
  <a href="#privacy-by-design">Privacy</a> ·
  <a href="#release-status-and-installation">Release status</a>
</p>

Ushot is a native screenshot and annotation utility for Apple silicon Macs running macOS 15 or later. Capture a region, window, or display; mark it up while keeping annotations editable; then copy, save, or keep it pinned across Spaces and full-screen apps.

Screenshot pixels, annotations, clipboard exports, color samples, history, and encoded files are processed locally. Ushot has no account, telemetry, analytics, advertising SDK, crash-report upload, or system-profile submission.

> [!IMPORTANT]
> Ushot 0.1.18 (build 19) is the current public release and production update. Protected run [`47259566334`](https://github.com/isCheneycc/ushot/actions/runs/47259566334) published and anonymously verified its immutable five-asset GitHub Release, then deployed the independently authenticated v1 feed with `publish_update_feed=true`; supported installed versions on macOS 15 or later can now reach 0.1.18 through **Check for Updates…**.

## One capture, one continuous workflow

<p align="center">
  <img src="./assets/readme/workflow.svg" width="100%" alt="Ushot workflow: freeze and select the desktop, annotate in place, then copy, save, or pin the result">
</p>

Region capture keeps the frozen desktop visible from selection through confirmation. Adjust any edge, annotate directly inside the selected frame, and choose the output you need—without detouring through a cropped screenshot preview.

## What Ushot does

- **Capture precisely.** Capture a region, window, current display, selected display, or every display. Region mode freezes participating displays, snaps only to visible windows of the app that was active when you started the capture (plus pinned images), never through a window or floating layer covering them; exposed desktop snaps to the whole display under the pointer; when Ushot itself is active (for example right after pinning), it snaps to the Settings window and the app you used before Ushot. It optionally refines to useful controls with Accessibility permission, and preserves native backing pixels across mixed-scale displays. Window and display previews stay crisp at their original size and enter with a brief eased transition.
- **Annotate without flattening.** Use shapes, lines, paper-plane arrows, freehand, text, counters, highlight, mosaic, blur, Spotlight, layers, and undo/redo. Start in the quick toolbar and continue in the full Canvas Editor with the same editable document.
- **Use handwritten styles.** Choose Arrow → Hand-drawn Arrow or Text → Handwritten. Bundled Excalifont and Xiaolai support Latin and Chinese text offline. Save your default font and arrow style under Settings → Editor → Text / Arrow; drag the quick toolbar by its left handle to keep it out of the way.
- **Keep captures within reach.** Pin multiple movable, proportionally resizable screenshots at once; each remains independent across display seams, Spaces, and full-screen apps. Pinned images begin read-only, support anchored trackpad zoom, and show their own toolbar only when you want to edit.
- **Inspect colors and dimensions.** Sample colors across displays with managed sRGB, Display P3, Generic RGB, and Adobe RGB (1998) output, or measure in logical points and physical pixels with the screen ruler.
- **Keep local history on your terms.** Editable history is optional, off by default, and stored as inspectable PNG and versioned JSON records. Export PNG, JPEG, or TIFF with optional source-profile preservation.

Implementation detail and current validation evidence live in [STATUS.md](STATUS.md) and [the architecture guide](docs/ARCHITECTURE.md), keeping this page focused on the product workflow.

## Try Ushot from source

You need:

- An Apple silicon Mac running macOS 15 or later.
- A full Xcode installation. Command Line Tools alone can run the SwiftPM checks, but cannot build the `.app` with `xcodebuild`.

Open the project and run the `ScreenshotApp` scheme:

```bash
open ScreenshotApp.xcodeproj
```

Grant Screen Recording permission when macOS asks, press `⌃⌥A`, select a region, add a mark, and choose **Copy**, **Save**, or **Pin**. Press `P` after selecting a region to pin it quickly. Pinned images stay visible in subsequent captures and can themselves be captured.

### Default global shortcuts

| Action | Shortcut |
| --- | :---: |
| Capture Region | `⌃⌥A` |
| Capture Window | `⌃⌥W` |
| Capture Current Display | `⌃⌥F` |
| Capture Selected Display | `⌃⌥D` |
| Capture All Displays | `⌃⌥M` |
| Color Picker | `⌃⌥C` |
| Screen Ruler | `⌃⌥R` |
| Laser Pointer | `⌃⌥L` |

Color Picker freezes the screen by default. Turn off **Settings → Color Picker → Freeze screen while picking colors** to sample the live screen instead.

Global shortcuts are configurable, and F1–F20 can be assigned without an additional modifier. Annotation-tool shortcuts are configurable separately and apply only while editing a screenshot.

## Privacy by design

- **Screen Recording is required** for capture, color sampling, and other pixel access. Pixels are read only after an explicit user action and are processed on the Mac.
- **Accessibility is optional.** It refines smart region snapping from an application window to a stable control hierarchy. During capture, Tab selects the next parent level (up to the whole display), Shift-Tab selects the previous child level, and Option-scroll remains available. Ordinary capture and window-level snapping continue to work when permission is absent, denied, or revoked. With it, ordinary scrolling also stays native while the Laser Pointer is on.
- **History is opt-in.** Disabling history stops new records; it does not silently delete existing ones.
- **Network access is user-initiated.** The only normal network entry is **Check for Updates…**. Those HTTPS requests expose ordinary connection metadata to GitHub Pages and GitHub Releases, but Ushot adds no screenshot, annotation, clipboard, history, advertising identifier, or system profile.

Read [PRIVACY.md](PRIVACY.md) for the complete data, permission, persistence, and network boundary.

## Release status and installation

Ushot 0.1.18 (build 19) is the current published release. Protected run [`47259566334`](https://github.com/isCheneycc/ushot/actions/runs/47259566334) attempt 1 completed all 11 capability-separated jobs with `publish_update_feed=true`, published and anonymously verified its immutable five-asset GitHub Release, and deployed the independently authenticated v1 appcast. Builds taken directly from `main` remain development artifacts rather than a supported distribution channel.

For a first installation, download [Ushot-0.1.18-arm64.dmg](https://github.com/isCheneycc/ushot/releases/download/v0.1.18/Ushot-0.1.18-arm64.dmg) from the immutable [Ushot v0.1.18 Release](https://github.com/isCheneycc/ushot/releases/tag/v0.1.18) and install it manually. Public artifacts are intentionally ad-hoc signed, have no Developer ID signature or Apple notarization, and are not sandboxed.

1. Open the DMG and drag `Ushot.app` into **Applications**.
2. Remove only the downloaded-file quarantine attribute, then open Ushot:

   ```bash
   xattr -d com.apple.quarantine "/Applications/Ushot.app"
   open "/Applications/Ushot.app"
   ```

Use this procedure only for a versioned Ushot DMG that is actually published on the official [Ushot Releases](https://github.com/isCheneycc/ushot/releases) page. Do not use an unversioned or third-party download as release evidence, replace the command with `xattr -cr`, or run it against a broader directory. A later install or update may require Screen Recording or Accessibility permission to be granted again.

The app bundle includes the applicable [third-party license notices](UshotApp/Resources/ThirdPartyNotices.txt), including Sparkle and its bundled components.

## Updates and trust

Update checks are manual only. Ushot does not check at launch or on a schedule, download automatically, or submit a system profile.

The 0.1.1 client remains pinned to the legacy `/updates/appcast.xml` endpoint, which stays permanently unavailable (HTTP 404). Ushot 0.1.2 and later point at the v1 feed. Its first item was 0.1.4 (build 5), and its current item is 0.1.18 (build 19): supported installed versions on macOS 15 or later can use **Check for Updates…** to download and install 0.1.18. The authenticated feed retains 0.1.17, 0.1.16, 0.1.15, 0.1.14, 0.1.13, 0.1.12, and 0.1.11 as history; direct-download-only 0.1.7 and 0.1.8 were intentionally not inserted retroactively. A 0.1.1 or 0.1.2 install should install the current release manually from GitHub.

- Ushot 0.1.2 and later are pinned to `https://ischeneycc.github.io/ushot/updates/v1/appcast.xml`; the legacy endpoint remains HTTP 404.
- Restricted-Markdown release notes are embedded in that signed feed, so showing them does not make a detached notes request.
- Accepted archives may come only from the official GitHub Release download path.
- The hardened runtime requires an exact match between the appcast and the extracted app's display/build versions, and requires every archive to pass EdDSA even if its application code signature matches. Starting with 0.1.3, the exact authenticated XML is also validated before Sparkle parses items, rejecting duplicate, misplaced, wrong-namespace, DTD and entity input that parsed item objects could conceal. The complete appcast is signed separately. HTTPS or a matching checksum is not a substitute.

Update checks remain user-initiated only: no check at launch, no schedule, no automatic download, and no system profile. Public distribution remains ad-hoc signed GitHub Releases; Apple Developer Program membership is not required for this channel. Developer ID and notarization remain a separate future track.

See [SECURITY.md](SECURITY.md), [PRIVACY.md](PRIVACY.md), and [the release guide](docs/RELEASING.md) for the complete trust model and release procedure.

## Build, test, and contribute

The Xcode project and Swift package compile the same implementation. Use focused checks during development and the complete scheme plus manual matrix for release work.

```bash
xcodebuild -project ScreenshotApp.xcodeproj \
  -scheme ScreenshotApp \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  test
```

```bash
swift build --configuration debug
scripts/test-clt.sh
```

Debug hosts automatically use the isolated bundle identifier `io.github.ischeneycc.ushot.debug`; the UI-test runner uses its own `.uitests` identity. Neither may reuse the production Screen Recording, preferences, login-item or Application Support identity.

Start with [CONTRIBUTING.md](CONTRIBUTING.md) and complete the relevant checks in [docs/MANUAL_TESTING.md](docs/MANUAL_TESTING.md).

## Project documentation

- [Privacy](PRIVACY.md) — local processing, permissions, persistence, and update-network boundaries.
- [Security](SECURITY.md) — vulnerability reporting and update trust.
- [Current status](STATUS.md) — implementation state, validation evidence, and known gaps.
- [Roadmap](docs/ROADMAP.md) — completed phases and release-readiness work.
- [Contributing](CONTRIBUTING.md) — development workflow and review expectations.
- [Architecture](docs/ARCHITECTURE.md) — module, lifecycle, and failure boundaries.
- [Manual testing](docs/MANUAL_TESTING.md) — required hardware and interaction matrix.
- [Releasing](docs/RELEASING.md) — signing, packaging, validation, and publication sequence.
- [Performance](docs/PERFORMANCE.md) — Instruments scenarios and measurement method.
- [Changelog](CHANGELOG.md) — user-visible changes by release.

## License

Ushot is available under the [Apache License 2.0](LICENSE). Future separately distributed paid modules or services do not revoke or narrow the rights already granted for published source.

Bundled Excalifont and Xiaolai remain under SIL Open Font License 1.1; see the [font sources and license notices](UshotCore/Sources/UshotCore/Resources/Fonts/README.md).
