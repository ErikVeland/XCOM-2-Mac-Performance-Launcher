<img src="docs/launcher-icon.png" alt="XCOM 2 performance launcher shield icon" width="96" align="right">

# XCOM 2 Mac Performance Launcher

Independent Mac launcher for the Feral version of XCOM 2: War of the Chosen.

[**Download 0.3 beta for Mac**](https://github.com/ErikVeland/XCOM-2-Mac-Performance-Launcher/releases/download/v0.3-beta/XCOM-2-Mac-Performance-Launcher.zip) · [Release notes](https://github.com/ErikVeland/XCOM-2-Mac-Performance-Launcher/releases/tag/v0.3-beta)

Requires an existing supported Steam installation. This is a native universal Mac launcher; the game remains Intel software running through Rosetta on Apple silicon.

## Play

Open the launcher and select **Play XCOM 2**. Three profiles are available. Stock uses the original executable and renderer. Optimised Intel applies the verified 31-byte RequestResources loading patch. Optimised Metal adds the source-backed allocator, mod-folder listing, localisation lookup, read-ahead/direct reads and Feral Metal pipeline stability hooks, and selects Feral’s own Metal renderer on eligible Apple-silicon Macs. Optimised Metal is the default after verifying the exact supported original game executable and sealed accelerator; unsupported Macs fall back to Optimised Intel. A manual profile choice is remembered. This is still the Intel game through Rosetta, not native engine or MetalFX. The Metal setting is changed only in the private copy and restored when the game closes; it is never applied to the original installation. The launcher detects your legitimate game and Feral save location, including linked application-support directories. Settings lets you choose other locations.

The first launch creates a private persistent play profile with copies of your existing campaign saves, settings and mod references. All three game profiles share the same private progress and retain it between sessions. Your original Steam installation and original saves are untouched. Mod files remain in your own Steam library. The profile starts as a snapshot of the original settings; later original-game changes are not automatically merged. The launcher opens the profile and log locations in Finder. To play the original game and its separate progress, open Steam normally.

**Show Metal HUD** is optional and off by default. In Optimised Metal only, it enables Apple’s [Metal Performance HUD](https://developer.apple.com/videos/play/tech-talks/110339/) for the launched game process. The overlay provides real-time graphics information; the launcher does not turn on system-wide HUD settings or extra logging. Benchmark remains HUD-free for a matched comparison.

## macOS Game Mode

On a supported Apple-silicon Mac running macOS 26 or later, Optimised Metal can use the separate macOS game session launcher. This uses the documented Game Mode eligibility metadata and the same-PID sandboxed handoff, with an independently verified exit-status monitor and private session lease. Game Mode still requires macOS full-screen gameplay. Turn off Use macOS Game Mode to use the stable direct-launch path instead. Benchmark launch handling remains unchanged. Actual game Game Mode qualification is separate from disposable fixture qualification.

## Display

Choose a connected screen using its stable display identity, or retain the game's current display. If an explicitly selected display disconnects, the primary screen is used. The launcher uses Feral's own zero-based display preference in the private play profile and preserves existing resolution settings. Both benchmark runs use the same selection. It does not rearrange macOS displays or modify the original game configuration.

## Mod Manager

The Mod Manager tab in the resizable launcher window uses a native sortable table, metadata-derived types, search and view grouping. Sorting and grouping never alter explicit load order. The organiser reads local and Steam Workshop `.XComMod` descriptors and the original ordered active mod list. Use Current installed mods to restore that order, Vanilla / No Mods to disable the list, or duplicate a preset to rename, enable, disable, search and reorder it. The Checks pane identifies missing and ambiguous mods, local Highlander-declared requirements and conflicts, potential overlapping class overrides, and edition review notices. It does not fetch the remote Workshop dependency graph or claim complete compatibility. Installed requirements can be enabled in an editable preset. Import and export a profile as a versioned JSON file containing only its name and ordered mod identifiers; missing mods are reported on import. Personal labels, notes and broken flags stay local and can be searched. Mod details show the actual verified local Workshop preview when present, lazily downsampled, and link to the matching installed Workshop identifier. Missing previews are clearly labelled; no invented artwork or background network fetch. Activity provides session-local undo for preset edits and switches. No mod archives are installed or removed, no mod files are edited, and no Steam subscriptions are changed. Existing campaigns may not load with a different list, so changing the active list requires confirmation. The launcher only changes `XComModOptions.ini` in its own private Play copy; original saves, mods, subscriptions and configuration are never modified. Named presets stay local in launcher preferences. Both benchmark copies use the same immutable ordered preset. The selected benchmark save may require the original mod set.

Skip intro videos is on by default and remembers your preference. It uses the startup-only `-nostartupmovies` option; it does not use `-nomovies` or disable mission cinematics. Turning it off strips that inherited startup flag from the private copied Feral command-line preference only, leaving unrelated options unchanged. Both benchmark runs use the same option.

**Suggested Collections** recommends [Iridar’s WOTC Core Collection](https://steamcommunity.com/sharedfiles/filedetails/?id=2165341111) as an optional bugfix and quality-of-life starting point, and features [XCOM 2 Nightmare Mode 2.0](https://steamcommunity.com/sharedfiles/filedetails/?id=2087712576), assembled by ErikVeland, separately from the weekly ranking and displays Steam’s current most-popular XCOM 2 public collections over the past seven days, with the fetch date. Weekly rankings are grouped by creator-stated experience and advertised difficulty (not inferred from popularity or mod count); original rank numbers are retained, and unclear collections remain unclassified. Refresh explicitly requests public metadata from Steam; a cached result retains its original fetch date when refresh fails. Paste a public Workshop collection URL or ID to preview its ordered entries, installed/disabled and missing states, and available local dependency checks. Nested collections are expanded with cycle and size limits. Import deliberately creates a new preset; missing Workshop IDs remain visible and resolve to installed descriptors after refreshing Mod Manager. Steam subscriptions and files are never changed. Steam collection order is not a verified game load order.

## Benchmark

Benchmark is optional. Choose a non-Ironman tactical save, a mod preset and a writable local APFS test location. Select **Run automatic benchmark…**. Both private copies use the same verified save, settings, mod order and initial shader cache. It opens the original Load menu, verifies the native save table and selected save, waits for actual tactical HUD and loading-movie completion, then requests normal game-engine exit. No mouse input or manual timing is needed. Results require both complete verified runs with normal exit and matching map identity; errors or timeouts produce no comparison. Save a local report and remove only the disposable benchmark copies when finished.

### First completed benchmark (M4 Pro, 221 enabled mods)

| Measurement | Stock | Optimised Metal | Shorter |
| --- | ---: | ---: | ---: |
| Engine startup | 69.68 s | 61.07 s | 12.4% |
| Shell ready to load | 80.96 s | 71.70 s | 11.4% |
| Native tactical load to HUD | 22.01 s | 21.17 s | 3.8% |
| Map component | 9.15 s | 7.22 s | 21.1% |
| Loading movie component | 32.80 s | 31.80 s | 3.0% |

This is one matched Stock-first pair with the same save and map. Engine callbacks are not frame presentation or a measured FPS result. OS cache warmth was uncontrolled; reverse-order testing can help evaluate repeatability. The benchmark does not request Game Mode or show the Metal HUD.

## Requirements

- macOS 14 or later; Apple silicon with Rosetta or Intel
- Legitimate Feral WOTC 1.3.2 (Steam build 5185290) with exact executable SHA-256 `850bd43e4cc3b6ef88ecde7ab7e2d80e87023bf3485d8beedad97a65654f9ef3`
- Steam ownership and authentication are unchanged
- New Play profiles require a writable local APFS location with at least 20 GiB free or the full logical copy size plus 10 GiB, whichever is greater, and 40 GiB internal. The game data stays linked read-only; only app bundles and support data are copied. New Benchmark copies still require at least 150 GiB and 40 GiB internal. Use existing profile chooses and verifies a matching private Play profile without restaging; the selected location is remembered.

The launcher is native universal macOS software. XCOM 2 itself remains Intel and runs via Rosetta on Apple silicon. It is an independent project, not an official Feral, Firaxis or 2K release. Performance varies with hardware, mods and cache state; see the measured example above.

## Privacy and data

No game executables, audio, game assets, mods, saves or user configurations are included in the download. The launcher displays original game art and icon only when locally available from your installed copy; its bundled Finder icon is original artwork. No benchmark telemetry is uploaded. Optional public Workshop metadata requests go to Steam; no credentials or subscriptions are changed. Optional benchmark reports omit local paths, mod identities and campaign name. The game uses Steam normally. No unrelated app or system process is stopped by the launcher.

## Build

On macOS with Xcode command line tools, run `./build.sh` with dedicated `BUILD_EXPORT`, `BUILD_SCRATCH` and `BUILD_RECEIPTS` directories, or inside the managed build lease. The accelerator uses Microsoft/Daan Leijen mimalloc 2.2.4 under MIT; for source builds supply the upstream archive (https://github.com/microsoft/mimalloc/archive/refs/tags/v2.2.4.tar.gz) as `MIMALLOC_ARCHIVE`. Its exact SHA-256 is `754a98de5e2912fddbeaf24830f982b4540992f1bab4a0a8796ee118e0752bda`. The accelerator is compiled from the included five-part source subset; unsupported experimental hooks are not present. There is no Xcode or Python requirement for users of the distributed app. Developer ID signing and notarisation are separate release steps. Original launcher source is MIT licensed; all third-party game content remains the property of its rights holders.

The five-part Metal profile was previously exercised on the exact supported resource-patched Feral binary. The public source-backed build is a new compile of the narrowed owned source, not byte-identical to that earlier private binary. Only the selected five hooks are enabled; no text, wait, overlap, trace, pass timing, menu, frame pacing or shader export mode is present. No additional garbage-collection change is applied. The automatic benchmark completed both exact-save Stock and Optimised Metal trials on build 22. Build 23 makes a display-only observer label correction; the game instrumentation and optimisation implementation are unchanged.
