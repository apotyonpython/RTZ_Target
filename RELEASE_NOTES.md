# RTZ_Target v0.1.5

First packaged drag-and-drop Windows x64 release.

### What's included

- Minimal black/cyan action-only target menu.
- Hood, trunk and door-specific targeting, seat entry, engine and lock actions for accessible vehicles.
- Instant key clone and window break for faster vehicle thefts in-game.
- RTZ vehicle access registry and configurable interaction rules.
- Bottom-of-screen action notifications.
- Precompiled native scroll-wheel companion (no compiler needed).
- Configurable pedestrian actions and vehicle repair, disabled by default.
- Planned integration with the upcoming RTZ_PolyZones release; zones are not included or active yet.

### Install

Download **RTZ-Target-v0.1.5-Windows-x64.zip**, unzip it and merge its `scripts` and `plugins` folders into:

```text
%LOCALAPPDATA%\AmericasLauncher\sources\vodka\target\release
```

Use the actual active VISE root if different. Back up old RTZ files first and restart your game. Existing VISE Luau/native bridge required. No QuickCMD or other RTZ mod is required.

Hold Left Alt to target, scroll or use Page Up/Page Down, and click or press Enter to select. Use Alt+F7 to register your vehicle. Edit `scripts/lib/rtz_target_config.luau` to customize behavior.

### Verification

88 mock assertions passed. The included owner-supplied wheel ASI is an x64 PE DLL with the expected VISE entry points and wheel event identifiers. Live mouse-wheel functionality is not yet confirmed; use the keyboard fallback if needed. Screenshot examples demonstrate the interaction HUD. 
