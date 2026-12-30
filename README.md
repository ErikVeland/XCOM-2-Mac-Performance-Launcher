<img src="docs/launcher-icon.png" alt="XCOM 2 performance launcher icon" width="96" align="right">

# XCOM 2 Mac Performance Launcher

**[Download for Mac · 0.1 beta](https://github.com/ErikVeland/XCOM-2-Mac-Performance-Launcher/releases/download/v0.1-beta/XCOM-2-Mac-Performance-Launcher.zip)** · [Release notes and checksum](https://github.com/ErikVeland/XCOM-2-Mac-Performance-Launcher/releases/tag/v0.1-beta)

Universal · Signed and notarised · 1.6 MB
Independent beta benchmark launcher for the Feral macOS version of XCOM 2: War of the Chosen. It is not an official Firaxis, 2K or Feral product.

## Requirements
- macOS 14 or later, Apple silicon (Rosetta installed) or an Intel Mac
- Legitimate local Steam installation of **Feral WOTC 1.3.2, Steam build 5185290**. The executable must match SHA-256 `850bd43e4cc3b6ef88ecde7ab7e2d80e87023bf3485d8beedad97a65654f9ef3`.
- Steam must be available with your own game entitlement; authentication is unchanged.
- A non-Ironman campaign save. The app normally selects your second newest save; choose another if desired.
- A local APFS test directory outside the game and Steam data, with at least 150 GiB free for the conservative first beta staging guard, plus 40 GiB internal free.

## Run a benchmark
Open the launcher, confirm the detected Steam installation or choose it, select the save and a test folder, and prepare. Two single-use private copies have identical game data references, configurations, shader cache, saves and mod links. Only one local executable receives the hash-pinned 31-byte RequestResources patch. The stock and patched executables are not distributed. The original local game and saves remain untouched. No background apps or system processes are killed.

Start the first test, mark the main menu when responsive, select your chosen save, start tactical timing and mark once soldiers are controllable. Quit normally. Repeat for the second profile. The app displays absolute timings, seconds and percentage differences, and actual engine-reported map/movie duration where the log has an unambiguous marker. Manual timings include task switching and reaction delay. FPS is unavailable for this matched pair. Both profiles start with an identical copied shader cache, but OS cache temperature cannot be controlled. Repeat with reversed order before drawing conclusions.

Save a report locally, then remove private test copies if desired. There is no telemetry, network submission, account creation or remote game asset download. Reports do not include usernames, campaign names, local file paths or mod identities. Original title art and game icon are displayed only at runtime if they are present in the selected local game installation; no game art, audio, game files, mods or campaign data are bundled. The fallback app icon is original vector art.

## Build
Use Xcode command-line tools on a Mac. Under a managed build lease run `./build.sh`, or supply dedicated local output directories as `BUILD_EXPORT`, `BUILD_SCRATCH` and `BUILD_RECEIPTS`. Produces a universal Intel/ARM64 launcher with built-in focused tests. The game itself remains Intel. No Xcode or Python is required for the distributed app. Developer ID signing and notarisation are separate distribution steps.

## Scope
The patch is experimental. It changes only a verified performance routine; it does not bypass Steam, DRM, account requirements or ownership. Compatibility is intentionally restricted to the exact verified executable. Earlier local testing did not establish a repeatable general loading or FPS improvement. This beta enables testers to collect like-for-like evidence; it is not a native game-engine port.

MIT-licensed original launcher code. All third-party game content remains the property of its respective rights holders.
