# Real Life Roleplay — iOS SA-MP 0.3.7 Launcher

Native iOS GTA:SA (`v2.2.21`) + SA-MP `0.3.7` runtime and launcher built for non-jailbroken sideloading (ESign / W^X-safe).

## Structure
- `Assets/` — Launcher backgrounds, `RL` branding, HUD & speedometer icons, custom fonts (`Kanit`, `Chakra Petch`, `Arial`), and iOS `AppIcon` set.
- `NativeRuntimeIOS/` — ARM64 GTA:SA `v2.2.21` static W^X hooks, `CRunningScript` engine bridge, SA-MP `0.3.7` RakNet session (on-foot, driving, passenger, scoreboard, TextDraws, dialogs, Aurora CEF), data auto-updater, and UIKit launcher.
- `Scripts/` — `build_gta_host_ipa.sh`, `macho_static_hooks.py`, and `macho_add_dylib.py`.
- `.github/workflows/build-gta-host.yml` — Automated macOS IPA build workflow.
