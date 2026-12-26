# RTZ_Target

**Context-sensitive third-eye vehicle interactions for Americas / VODKA (VISE Luau).**

A lightweight, standalone single-player interaction mod with a minimal black-and-cyan action menu, aim-based vehicle targeting, and instant key clone and window break for faster vehicle thefts **in-game**.

[Download the drag-and-drop release](https://github.com/apotyonpython/RTZ_Target/releases/latest)

## Features

- Hold Left Alt to aim the third eye at a vehicle.
- See only the actions relevant to the targeted door, hood, or trunk.
- Open and close vehicle panels; enter available seats; lock/unlock and start/stop the engine where the vehicle is accessible.
- Unregistered vehicles show only **Break window** (when available) and **Clone key** by default. Cloning creates simulated RTZ access, not a real game inventory key.
- Scroll through actions with the included native Windows mouse-wheel companion; Page Up / Page Down are fallback controls.
- Clean action-only HUD, normal camera controls, and a bottom-aligned action notification.
- Editable configuration; pedestrian interactions and vehicle repair are disabled by default.
- Designed with future **RTZ_PolyZones** compatibility in mind: planned support for custom interaction zones will arrive with a later integration update. PolyZones is not required or included in this release.

## Screenshots

| Unregistered vehicles | Targeted trunk |
| --- | --- |
| ![Break window and clone key](screenshots/break-window.webp) | ![Close trunk](screenshots/close-trunk.webp) |

![Targeted hood interaction](screenshots/open-hood.webp)

## v0.1.6 — performance update

Ray-first targeting reduces unnecessary native calls while Alt is held. Automatic nearby vehicle/ped scans are disabled by default; a slower fallback remains configurable, and Alt+Home still enables explicit nearest mode. Empty raycasts are paced, player checks are cached, and HUD rows only update when changed. Existing vehicle interactions and wheel support are preserved.

In simulated 60-tick/s tests over 10 seconds, scenery targeting dropped from 5,997 to 2,032 native calls (66% fewer); vehicle targeting dropped from 11,746 to 9,022 (23% fewer). These are mock counts, not measured FPS. Live performance is pending confirmation.

## Installation — no compiling required

**RTZ Mod Manager:** close the game and refresh the mod list, then update RTZ_Target to v0.1.6. The full Windows x64 ZIP includes the script, matching configuration, and existing precompiled wheel companion. Back up custom configuration values first; retain the new performance defaults when merging them.


**Requirements:** Windows x64, an existing Americas/VODKA installation with the VISE Luau runtime and compatible native/HUD bridge. This release targets the tested 1.0.2.1 game API; other builds are not guaranteed. No FiveM, ox_target, QuickCMD, or other RTZ mods are required.

1. Close the game and launcher.
2. Download `RTZ-Target-v0.1.6-Windows-x64.zip` under **Assets** on the [latest release](https://github.com/apotyonpython/RTZ_Target/releases/latest).
3. Extract the ZIP.
4. Open File Explorer and enter:

   ```text
   %LOCALAPPDATA%\AmericasLauncher\sources\vodka\target\release
   ```

   If your VISE installation uses a different active root, use the folder containing its active `vise.log` and `vise.ini` instead.
5. Back up any previous RTZ Target files outside the watched folders. Drag the included **scripts** and **plugins** folders into that release directory. Merge the folders; overwrite only previous RTZ files. Do not delete or replace existing VISE or QuickCMD files.
6. Restart the game and hold Left Alt near a vehicle.

The installation should look like this:

```text
release/
├── scripts/
│   ├── rtz_target.luau
│   └── lib/
│       └── rtz_target_config.luau
└── plugins/
    └── rtz-wheel.asi
```

The companion is precompiled and included. Restart is needed for VISE installations with plugin watching disabled. An older `rtz-wheel.asi` in a different launcher folder does not replace the companion in the active VISE root.

## Controls

| Key | Effect |
| --- | --- |
| Left Alt (hold) | Activate targeting |
| Mouse wheel | Highlight previous/next action |
| Page Up / Page Down | Keyboard fallback |
| Enter / Left mouse button | Execute highlighted action |
| Release Alt / Right mouse button | Exit targeting |
| Alt + F7 | Register/unregister targeted vehicle in RTZ's ownership registry |

### Configuration

Edit `scripts/lib/rtz_target_config.luau` with a text editor and restart or reload the script, depending on your VISE setup. Options include ownership gating, seat entry, doors, engine, locks, repair, simulated key cloning, window breaking, experimental pedestrian actions, range, and input behavior.

RTZ uses a mod-managed access registry because a reliable native ownership getter has not been verified. Register your own car while aiming at it with Alt+F7. With persistence enabled, model and plate are saved when available; otherwise access is session-only. This does not modify game-save ownership. Only enable `ownershipRequired = false` if you want regular interactions unrestricted by that registry.

## Troubleshooting

Inspect `vise.log` in the active release root. Look for:

- `RTZ Target: v0.1.6 loaded` — script loaded.
- `RTZ Wheel: loaded; waiting for target lease` — ASI initialized.
- `RTZ Target: Raw wheel bridge connected` — wheel bridge replied while the target menu was active.

If scrolling doesn't work, verify that the ASI is in the active VISE **plugins** directory, close and restart the game, and check the log. Page Up and Page Down remain available. If options do not appear, stand closer and aim at an interactable vehicle panel. If your build requires the old nearby detection, set `fallback = true` in the config (scans are now throttled to one per second by default).

## Development

Lua/Luau script, configuration, C++ wheel bridge source, and mock tests are included here. The release includes a user-compiled x64 wheel binary. All 101 mock assertions passed; the VISE native validator reports zero errors or warnings. Live performance and wheel operation still need confirmation on the installed game. See [release notes](RELEASE_NOTES.md) and [changelog](CHANGELOG.md).

Run the mocked tests with Lua 5.4: `lua tests/run_mock_tests.lua` from the repository root. Advanced users can rebuild the companion using `wheel-bridge/Build-Wheel.cmd` with Visual Studio 2022 C++ x64 Build Tools.

This is an independent fan-made single-player mod and is not affiliated with Rockstar Games or the VISE project. No game, launcher or VISE binaries are distributed. The supplied VISE SDK header is covered by its included MIT license; see [third-party notices](THIRD-PARTY-NOTICES.txt).
