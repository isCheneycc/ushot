# Changelog

All notable changes to Ushot will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and released versions will follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.18] - 2026-12-04

### Added

- Laser Pointer (`⌃⌥L` or the menu bar): a live, multi-display presentation pointer that keeps the normal cursor while you move and shows a glowing dot only while the mouse button is down, fading emphasis strokes while dragging, click ripples, and Shift to keep several strokes on screen until released. Press 1–6 to switch color, `[` / `]` or Option-scroll to change thickness, Delete to clear, and Esc, a right click or the shortcut again to exit. The menu item shows a checkmark while it is on, the menu bar stays clickable above it, and quitting Ushot simply ends it. Defaults live in Settings → Laser Pointer. With Accessibility access, scrolling and trackpad gestures (including inertia) stay fully native on every display, and pinned images never pass scrolling to the window they cover; without it, clicks are still intercepted and ordinary scrolling is paused while the laser pointer is on. Trails are drawn on the GPU at the display's full refresh rate: each one fades and tapers continuously to a fine point with no beads or bands, the pointer dot blends into the head of its stroke, and it stays the only dot on screen.

### Fixed

- Re-editing multi-line text in the handwritten font (and any font with positive line leading) no longer fails with a layout mismatch; the inline editor no longer adds font leading on top of the saved line height.
- Errors during region confirmation and pinned quick annotation now appear as a dismissible notice beside the screenshot instead of a blocking alert, so the canvas, toolbar and Escape keep responding. Remaining screenshot failure alerts open on the display under the pointer, and keys pressed while any alert is open no longer reach the screenshot underneath.
- Pressing Return after re-editing text in region confirmation now closes the text box just like new text, instead of leaving a frame that looked editable but no longer accepted input (where a second Return pinned the screenshot). A selected text box now uses a dashed outline so it is easy to tell apart from one you are typing in.

## [0.1.17] - 2026-11-27

### Added

- Snap exposed desktop areas directly to the full display in region mode, and climb from control and window to Display with Tab or Option-scroll (Shift-Tab returns).
- Allow capturing the visible Ushot Settings window across region, window and display captures, while keeping overlays and toolbars excluded.

### Changed

- Restrict region smart snapping to the active application (or the previous application plus Ushot Settings when Ushot is frontmost), visible committed pinned screenshots and exposed desktop displays.
- Resolve the resting pointer immediately when region capture starts so clicking or pressing Tab works without moving the mouse first.

### Fixed

- Prevent multi-display and floating-layer snap pass-through with a front-to-back Window Server occlusion stack, symmetric 1 pt Core Graphics and ScreenCaptureKit boundary protection, display-gap rejection, freeze-time stability envelopes and mouse-down target revalidation.
- Preserve window shadows on floating panels and ordinary windows in region and display captures when Keep window shadow is enabled, and keep live color picking consistent with frozen screen pixels.
- Exempt system menu-bar screen-capture indicators whose on-display bounds lie strictly inside a visible menu bar so an unchanged desktop does not trigger freeze-stability restrictions.
- Harden Accessibility control ownership verification with tri-state attribute reads, popover container recognition, hit-test error classification and privacy-safe rejection diagnostics.

## [0.1.16] - 2026-11-07

### Changed

- Require macOS 15 or later and validate public-build startup on macOS 15 after retirement of the macOS 14 CI image.

### Fixed

- Keep text annotation borders at a consistent height when committing and reopening text, including handwritten fonts and fractional zoom.
- Restore focus to the application used before capture after copying, saving or cancelling, while respecting later application switches and open Canvas editors.
- Reduce region capture memory by separating frozen backgrounds from interactive redraws and copying final single-display crops into independent pixel storage.
- Defer full-image composition during transparent region confirmation and bound each session to one running bitmap render with only the latest pending inputs.
- Export current annotations during external drag and keep delayed file promises bound to the same resolved image.

## [0.1.15] - 2026-09-16

### Added

- Add handwritten text with bundled Excalifont and Xiaolai Chinese fallback, available offline in quick annotation tools, the Canvas editor and exports.
- Add a hand-drawn arrow style with a nearly straight single stroke and a slender open head.
- Add saved default font and arrow-style controls under Settings → Editor, with temporary tool choices retained within each screenshot.
- Allow region and pinned screenshot toolbars to move using a high-contrast drag handle, preserving their position through tool changes, Pin and hide/show.

### Fixed

- Preserve handwritten arrow geometry between drawing, commit, copy and export, and refresh older cached previews when reopening history.
- Allow precisely horizontal and vertical arrows to be created.
- Apply text font changes with consistent layout and a single undo step.

## [0.1.14] - 2026-09-09

### Added

- Add P as a quick Pin shortcut after selecting a region, preserving the latest annotations and normal text-field input.
- Add a persistent Freeze screen while picking colors switch under Settings → Color Picker, allowing live sampling when disabled.

### Changed

- Keep pinned screenshots visible and selectable during later captures so their images can be captured again.
- Freeze all displays by default when Color Picker starts so the visible screen, magnifier and copied color share the same pixels.

### Fixed

- Cancel frozen color picking when the display configuration changes and ignore late sampling results after cancellation.

## [0.1.13] - 2026-09-05

### Changed

- Save final edits before closing an editor or pinned image, or quitting Ushot, when history is enabled; keep content available for retry if saving fails.
- Require active capture, editing or output work to finish before a language change or settings reset can restart Ushot.

### Fixed

- Keep ongoing edits synchronized when reopening the same history screenshot, preventing newer changes from being overwritten.
- Prevent pending autosaves from recreating deleted or cleared history items.
- Fix misplaced or ineffective Blur and Mosaic effects after resizing a capture region, and refresh affected previews when reopening history screenshots.
- Prevent smart-snap selection from unexpectedly entering confirmation after cancellation with Esc.

### Removed

- Remove the inactive log-level option from Advanced settings.

## [0.1.12] - 2026-08-27

### Changed

- Keep newly drawn region-confirmation annotations visually unselected after commit, and show their supported edit controls only after a later explicit selection.
- Replace Option-Up/Down smart-snap hierarchy navigation with Tab and Shift-Tab while retaining Option-scroll.

### Fixed

- Remove the initial dead zone and closed-hand cursor flash when slowly resizing a selected region annotation.
- Reset a manually raised smart-snap ancestor when the deepest hovered control changes, keeping the HUD level, visible border and accepted capture frame synchronized.
- Keep region-confirmation resize controls from stealing near-edge annotation gestures by limiting the invisible border band to 2 pt inside the canvas while retaining the complete border and exterior margin as resize targets.
- Clear the selected region annotation when empty canvas is short-clicked with a gesture-creation tool still active, without requiring a switch back to Select.

## [0.1.11] - 2026-08-26

### Added

- Support multiple independently movable, resizable and editable pinned screenshots without replacing an existing pin.

## [0.1.10] - 2026-08-26

### Fixed

- Keep Screen Recording authorization attached to the installed Ushot release by giving Debug hosts a distinct bundle identity and isolated preferences and Application Support storage.
- Make macOS display the Ushot name and application icon consistently by embedding an explicit display name and validating every public build's complete icon resources.
- Prevent disposable build products and recoverable installation backups from becoming LaunchServices attribution candidates, and verify exact registration of the final `/Applications/Ushot.app` before launch.
- Make local-install rollback unregister a failed replacement before moving it away, then re-register and verify the restored application before relaunch.

## [0.1.9] - 2026-08-25

### Changed

- Advance the authenticated production update channel from 0.1.6 to 0.1.9 so supported installed versions receive the 0.1.7 and 0.1.8 improvements through **Check for Updates…**; application behavior otherwise matches 0.1.8.

## [0.1.8] - 2026-08-25

### Added

- Add Settings → Capture → Double-click region to copy, which copies a confirmed region and closes the overlay. Copy starts on the second pointer-up so an active press cannot be rejected as busy; physical mouse, trackpad press-twice and tap-to-click all work. Region movement waits for a drag threshold, the second click is recognized by timing and position as well as AppKit's clickCount, and the pinch-zoom recognizer no longer delays confirmation clicks.

### Fixed

- Let the text tool keep the caret inside an active field on click, and insert a hard line break with Shift+Return instead of committing.
- Grow and then wrap long text instead of scrolling the start of the sentence out of the field.
- Keep even padding around committed text so re-editing does not jump the accent box.
- Make editing, selection and final output use the same document-space native line ownership, visual origins and canonical baselines, preventing fractional-scale multiline drift and wrapped, bidirectional, emoji-fallback or tall-font text from shifting or being clipped.
- Persist a revision-qualified renderer-ready line plan whose glyph fingerprint binds the complete primary/fallback font sources, including color strikes and variation state. Decode validates saved structure without resolving fonts; authoring, rendering, history migration and edit admission report an unavailable or unreadable font source or changed shape instead of crashing, silently substituting, corrupting or hiding readable history.
- Validate explicit saved text width, height, overhang, UTF-16 ownership and glyph containment instead of allowing inconsistent geometry to draw outside its frame.
- Keep a saved text line's semantic width independent from the bounded editor viewport, so reopening wide or scaled text does not temporarily rewrap it.
- Version the new text-layout document format and preserve legacy text geometry during migration, preventing an older reader from silently rewriting the new layout state.
- Merge each continuous Canvas inspector gesture or focused text edit into one complete undo step and refresh Undo/Redo availability as soon as it finishes.

## [0.1.7] - 2026-08-24

### Added

- Add a brief eased entrance transition for window and display screenshot previews, including reduced-motion behavior.
- Add anchored trackpad pinch zoom for pinned screenshots while preserving their native aspect ratio.

### Changed

- Keep region, window, current-display, selected-display and all-display results available through the pinned-screenshot lifecycle.
- Redesign the color-picker card around the copy value, RGBA channels, concise metadata and a clearly grouped two-row shortcut guide.

### Fixed

- Keep macOS 14 and 15 launch-compatible while using the macOS 26 automatic natural-size window capture API when available.
- Capture window surfaces at validated native pixel geometry and use nearest-neighbor sampling only at exact one-to-one presentation, keeping previews crisp without introducing scaled jagged edges.
- Remove the display-edge dead zone that made pinned screenshots lag behind the pointer while crossing between displays.
- Reject Pin while a pointer move or resize is still active so output always uses committed geometry.

## [0.1.6] - 2026-08-15

### Added

- Add optional Accessibility-powered snapping to useful controls inside the topmost captured window.
- Add explicit parent and child snap-level navigation with Option-Up, Option-Down and Option-scroll.
- Upgrade the region magnifier with physical pixel coordinates, selection dimensions, a one-pixel grid, a center crosshair and the active snap-target level.

### Changed

- Keep smart snapping stable while pointer movement overlaps slower Accessibility lookups, preserving the selected hierarchy level across refreshed results.
- Exit the color picker immediately after a click or Command-C successfully copies a color.

### Fixed

- Prevent moving or resizing an existing rectangle annotation from arming a zero-size annotation draft that briefly appeared as a dot.

## [0.1.5] - 2026-08-12

### Added

- Add a configurable region-capture corner radius, with independent pixel and point units, shared by selection, confirmation and Copy, Save and Pin output.
- Add an in-app English / Simplified Chinese language preference under Advanced settings, with Simplified Chinese as the factory default.

### Changed

- Replace the Settings tab bar with an always-visible sidebar and make the Settings window resizable.
- Keep region selection and live-resize geometry on one whole-point coordinate grid.

### Fixed

- Preserve rounded region clipping through confirmation resizing, annotation editing, undo/redo and final output.
- Remove the selection-border and size-label jump that could occur when initial region selection finished.

## [0.1.4] - 2026-08-07

### Changed

- Publish Ushot 0.1.4 (build 5) as the first production feed item with authenticated in-app update from 0.1.3.
- Deploy the signed v1 appcast at `https://ischeneycc.github.io/ushot/updates/v1/appcast.xml` after immutable five-asset GitHub Release publication.

### Security

- Keep update checks manual-only with no automatic download or system profiling.
- Require signed-feed verification, host authenticated-XML validation, independent archive EdDSA and exact short/build identity for every update.

## [0.1.3] - 2026-08-06

### Changed

- Publish Ushot 0.1.3 (build 4) as the second manual GitHub-only transition with `publish_update_feed=false`; its five immutable assets passed anonymous download verification while both appcast endpoints remained HTTP 404, and the first production feed item and online update moves to 0.1.4 (build 5).
- Pin published Ushot 0.1.3 to the Sparkle hardening fork `2.9.5-ushot.4` at immutable revision `3d81360ff115ffb80222c2723d72cb4cfa802774` and SwiftPM ZIP SHA-256 `d8d36e5b5ee9e97b17babc1beeb26795b96558cafe5450130aafa5b169d5c829`; `.3` remains the historical authenticated-XML-hook predecessor.
- Keep Sparkle private-key plaintext in process memory and standard input in the backup, recovery-drill and protected-signing paths instead of creating plaintext key files.
- Validate encrypted-backup headers through one shared fixed-path hexadecimal probe. The previous backup helper called nonexistent macOS path `/usr/bin/dd`, hid that command failure and misreported a valid LibreSSL ciphertext as missing `Salted__`; the corrected path distinguishes tool failure from malformed ciphertext and is covered with real nonsecret LibreSSL output.
- Split release building, opaque signing-input preparation, secret-free approval, feed-only signing, immutable-feed validation, clean Pages packaging, GitHub publication, deployment admission and pure Pages deployment into separate capability boundaries. The no-feed path still requires approval without starting the signing environment or reading the update key.
- Rotate the then-unpublished update trust root at the 0.1.3 manual-install boundary, using the dedicated Sparkle Keychain account `io.github.ischeneycc.ushot.20260806`; published 0.1.1/0.1.2 artifact gates retain their historical public-key identity.

### Security

- Validate the exact authenticated appcast XML after signed-feed verification and before Sparkle parses item metadata, rejecting duplicate or misplaced fields, wrong namespaces, DTDs and entities that parsed `SUAppcastItem` values could conceal.
- Require the host opt-in `SURequireHostSignedAppcastValidation=true`, `SUMaximumSignedAppcastContentLength=1048576`, and framework capability markers `SUHostSignedAppcastValidationVersion=1` plus `SUFeedDownloadSizeLimitVersion=1` before the 0.1.3 updater can make a request.
- Keep fetched production-feed bytes opaque and capped until EdDSA verification succeeds. Reject oversized declared and chunked/streamed responses against the 1 MiB authenticated-prefix plus 512-byte trailer wire bound without applying that feed cap to ZIP/archive downloads; use freshly downloaded checksum-pinned and code-signature-verified Sparkle tools instead of a writable cache; compile and ad-hoc sign the fixed-source authenticated-XML validator plus public-key deriver on a credential-free runner, preserve them as an exact two-file artifact and bind each by independent SHA-256 and code signature; prohibit compilers on the secret-bearing runner; reject noncanonical signed history before Sparkle can normalize it; pin the repository shell scripts allowed to see the in-memory key by reviewed SHA-256; immediately preserve accepted signed bytes by immutable artifact ID before mutable runtime validation; reuse the same immutable helper artifact for that later no-key pass instead of invoking an implicit SwiftPM build; and isolate the private key and Pages/OIDC authority from build, validation and publication runners.
- Treat the existing same-disk encrypted old-key copy as retired staging evidence. The rotated key now has a recovery-checked, archived private GitHub ciphertext at root commit `9fe3d07a31bad91c6b75142955f31d1c30816ec1` with SHA-256 `f308c694d6597a52a700ab4f9b97386ee17bd5332ad7725655fd13ab666155d0`; a fresh clone passed exact-file/header/digest checks before the protected signing Secret was replaced through stdin without exposing plaintext.
- Record the owner's explicit single-provider recovery exception: the rotated-key ciphertext may live only in the feature-restricted private `isCheneycc/ushot-signing-key-backup` repository with its new high-entropy password outside GitHub. This removes workstation dependence but knowingly leaves GitHub account loss as a shared failure mode for both backup and signing Secret.

## [0.1.2] - 2026-08-06

### Changed

- Prepared the first manual direct-install transition to the versioned production update-feed endpoint used by later releases.
- Replaced the stock Sparkle runtime with a source-auditable hardened build while keeping the official Sparkle 2.9.5 publishing tools.

### Security

- Require the extracted application's semantic version and build number to match the authenticated appcast item before installation.
- Require every update archive to pass EdDSA verification independently; a matching Developer ID signature cannot replace a failed archive signature.
- Keep the legacy 0.1.1 feed URL permanently inactive so the previously published updater cannot install future releases.

## [0.1.1] - 2026-08-05

### Added

- Apache-2.0 project license, contribution guidance and security reporting policy.
- Product contracts for manual update checks, EdDSA-signed update archives, privacy-safe update diagnostics and release validation.
- Installation, privacy and manual-test documentation for the initial non-notarized GitHub distribution.

### Changed

- Adopted the official product name `Ushot`, bundle identifier `io.github.ischeneycc.ushot` and repository `https://github.com/isCheneycc/ushot`.
- Documented that future paid, closed-source modules do not revoke or alter the Apache-2.0 license on code already published in this repository.

### Security

- Limited the manual Gatekeeper workaround to removing `com.apple.quarantine` from an official Ushot release instead of clearing every extended attribute.
- Defined the Sparkle EdDSA private key as release-critical secret material requiring protected storage, an independent encrypted backup and an exercised recovery process.

[Unreleased]: https://github.com/isCheneycc/ushot/compare/v0.1.14...HEAD
[0.1.14]: https://github.com/isCheneycc/ushot/compare/v0.1.13...v0.1.14
[0.1.13]: https://github.com/isCheneycc/ushot/compare/v0.1.12...v0.1.13
[0.1.12]: https://github.com/isCheneycc/ushot/compare/v0.1.11...v0.1.12
[0.1.11]: https://github.com/isCheneycc/ushot/compare/v0.1.10...v0.1.11
[0.1.10]: https://github.com/isCheneycc/ushot/compare/v0.1.9...v0.1.10
[0.1.9]: https://github.com/isCheneycc/ushot/compare/v0.1.8...v0.1.9
[0.1.8]: https://github.com/isCheneycc/ushot/compare/v0.1.7...v0.1.8
[0.1.7]: https://github.com/isCheneycc/ushot/compare/v0.1.6...v0.1.7
[0.1.6]: https://github.com/isCheneycc/ushot/compare/v0.1.5...v0.1.6
[0.1.5]: https://github.com/isCheneycc/ushot/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/isCheneycc/ushot/releases/tag/v0.1.4
[0.1.3]: https://github.com/isCheneycc/ushot/releases/tag/v0.1.3
[0.1.2]: https://github.com/isCheneycc/ushot/releases/tag/v0.1.2
[0.1.1]: https://github.com/isCheneycc/ushot/releases/tag/v0.1.1
