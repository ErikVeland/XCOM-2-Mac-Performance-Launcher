<img src="docs/launcher-icon.png" alt="XCOM 2 performance launcher shield icon" width="96" align="right">

# XCOM 2 Mac Performance Launcher

Independent Mac launcher for the Feral version of XCOM 2: War of the Chosen.

[**Download 0.2 beta for Mac**](https://github.com/ErikVeland/XCOM-2-Mac-Performance-Launcher/releases/download/v0.2-beta/XCOM-2-Mac-Performance-Launcher.zip) · [Release notes](https://github.com/ErikVeland/XCOM-2-Mac-Performance-Launcher/releases/tag/v0.2-beta)

Developer ID signed, notarized and stapled. The older 0.1 beta has a known linked support-folder failure; use 0.2 instead.

## Play

Open the launcher and select **Play XCOM 2**. Three profiles are available. Stock uses the original executable and renderer. Optimised Intel applies the verified 31-byte RequestResources loading patch. Optimised Metal adds the source-backed allocator, mod-folder listing, localisation lookup, read-ahead/direct reads and Feral Metal pipeline stability hooks, and selects Feral’s own Metal renderer on eligible Apple-silicon Macs. Optimised Metal is the default after verifying the exact supported original game executable and sealed accelerator; unsupported Macs fall back to Optimised Intel. A manual profile choice is remembered. This is still the Intel game through Rosetta, not native engine or MetalFX. The Metal setting is changed only in the private copy and restored when the game closes; it is never applied to the original installation. The launcher detects your legitimate game and Feral save location, including linked application-support directories. Settings lets you choose other locations.

The first launch creates a private persistent play profile with copies of your existing campaign saves, settings and mod references. All three game profiles share the same private progress and retain it between sessions. Your original Steam installation and original saves are untouched. Mod files remain in your own Steam library. The profile starts as a snapshot of the original settings; later original-game changes are not automatically merged. The launcher opens the profile and log locations in Finder. To play the original game and its separate progress, open Steam normally.

**Show Metal HUD** is optional and off by default. In Optimised Metal only, it enables Apple’s [Metal Performance HUD](https://developer.apple.com/videos/play/tech-talks/110339/) for the launched game process. The overlay provides real-time graphics information; the launcher does not turn on system-wide HUD settings or extra logging. Benchmark remains HUD-free for a matched comparison.

## Mod Manager

The organiser reads local and Steam Workshop `.XComMod` descriptors and the original ordered active mod list. Use Current installed mods to restore that order, Vanilla / No Mods to disable the list, or duplicate a preset to rename, enable, disable, search and reorder it. Missing or duplicate descriptors are identified; dependency and conflict facts are not guessed. Existing campaigns may not load with a different list, so changing the active list requires confirmation. The launcher only changes `XComModOptions.ini` in its own private Play copy; original saves, mods, subscriptions and configuration are never modified. Named presets stay local in launcher preferences. Both benchmark copies use the same immutable ordered preset. The selected benchmark save may require the original mod set.

Skip intro videos is on by default and remembers your preference. It uses the startup-only `-nostartupmovies` option; it does not use `-nomovies` or disable mission cinematics. Turning it off strips that inherited startup flag from the private copied Feral command-line preference only, leaving unrelated options unchanged. Both benchmark runs use the same option.

## Benchmark

Benchmark is an optional second workflow, not a requirement to play. Choose Stock versus Optimised Intel or, on eligible Macs, Optimised Metal. It prepares two single-use isolated copies from the same original non-Ironman save, configuration, mod list and shader cache. Follow the guided menu/tactical timing prompts and repeat in reversed order. Engine map and loading-movie markers are shown separately when unambiguous. Manual times include reaction and task-switch latency; FPS is unavailable in this matched comparison. Save an optional report locally and remove only the benchmark copies. Persistent Play saves are not touched by benchmark cleanup.

## Requirements

- macOS 14 or later; Apple silicon with Rosetta or Intel
- Legitimate Feral WOTC 1.3.2 (Steam build 5185290) with exact executable SHA-256 `850bd43e4cc3b6ef88ecde7ab7e2d80e87023bf3485d8beedad97a65654f9ef3`
- Steam ownership and authentication are unchanged
- New Play profiles require a writable local APFS location with at least 20 GiB free or the full logical copy size plus 10 GiB, whichever is greater, and 40 GiB internal. The game data stays linked read-only; only app bundles and support data are copied. New Benchmark copies still require at least 150 GiB and 40 GiB internal. Use existing profile chooses and verifies a matching private Play profile without restaging; the selected location is remembered.

The launcher is native universal macOS software. XCOM 2 itself remains Intel and runs via Rosetta on Apple silicon. It is an independent project, not an official Feral, Firaxis or 2K release. No repeatable performance gain has been established yet.

## Privacy and data

No game executables, audio, game assets, mods, saves or user configurations are included in the download. The launcher displays original game art and icon only when locally available from your installed copy; its bundled Finder icon is original artwork. No telemetry or network submission. Optional benchmark reports omit local paths, mod identities and campaign name. The game uses Steam normally. No unrelated app or system process is stopped by the launcher.

## Build

On macOS with Xcode command line tools, run `./build.sh` with dedicated `BUILD_EXPORT`, `BUILD_SCRATCH` and `BUILD_RECEIPTS` directories, or inside the managed build lease. The accelerator uses Microsoft/Daan Leijen mimalloc 2.2.4 under MIT; for source builds supply the upstream archive (https://github.com/microsoft/mimalloc/archive/refs/tags/v2.2.4.tar.gz) as `MIMALLOC_ARCHIVE`. Its exact SHA-256 is `754a98de5e2912fddbeaf24830f982b4540992f1bab4a0a8796ee118e0752bda`. The accelerator is compiled from the included five-part source subset; unsupported experimental hooks are not present. There is no Xcode or Python requirement for users of the distributed app. Developer ID signing and notarisation are separate release steps. Original launcher source is MIT licensed; all third-party game content remains the property of its rights holders.

The five-part Metal profile was previously exercised on the exact supported resource-patched Feral binary. The public source-backed build is a new compile of the narrowed owned source, not byte-identical to that earlier private binary. Only the selected five hooks are enabled; no text, wait, overlap, trace, pass timing, menu, frame pacing or shader export mode is present. No additional garbage-collection change is applied. A real Apple-silicon playtest of build 4 reached the game with all five hooks active and tactical loading confirmed. The tester reported smooth gameplay; no matched baseline or measured frame-rate comparison has been established.
