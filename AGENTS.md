# Real Life Roleplay iOS Runtime (`AGENTS.md`)

See root workspace `AGENTS.md` for full Android + iOS architecture notes.

## Quick Summary
- **Target:** GTA:SA iOS `v2.2.21` (build `2025.0311.1526`), sideloaded via ESign (strict W^X).
- **Build:** GitHub Actions `.github/workflows/build-gta-host.yml` — always start a **new** "Run workflow" on `main`.
- **Game Data Root:** `Documents/gamedata/` (visible in iOS Files app under **On My iPhone → Real Life Roleplay → gamedata/**; auto-migrates from legacy `Library/Application Support/ZonaApple/GameData/`).
- **Key Guardrails:**
  - All `gtasa` binary hooks/patches MUST be W^X-safe in `NativeRuntimeIOS/GTAStaticHooks-2.2.21.json`.
  - Never return `NULL`/`ENOENT` for `.osw` audio files in `ZonaApplePathRedirect.mm`.
  - Always keep `streamHandle != 0` in `hasValidStreamArchiveEntry()` and `hasValidColModel()` before `CWorld::Add`.
  - Keep `0x016C` (`restartIfWastedAt`) on spawn/death so `SAMP/main.scm` never crashes on Wasted.
  - Keep `0x04EE` + `0x04ED` + `0x038B` sync `.ifp` loading before `0x0812` (`TASK_PLAY_ANIM`).
  - Keep `syncPauseMenuOverlayVisibility` in `onFpsDisplayLink:` so CEF, TextDraws, chat, and 3D labels hide whenever `gMobileMenu` is open.
