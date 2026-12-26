# RTZ_Target v0.1.6 — Performance Update

Full standalone Windows x64 release, compatible with the existing RTZ Mod Manager update workflow.

## Changes

- Optimized targeting while holding Alt, especially when looking at scenery.
- Disabled automatic nearby-vehicle scans by default. Optional slower fallback and Alt+Home nearest mode remain available.
- Reduced raycast frequency on misses, cached player checks, avoided unnecessary camera queries and HUD allocations.
- Preserves contextual doors, seats, hood and trunk, ownership/access rules, wheel navigation, bottom notifications and the actions-only menu.
- Includes existing precompiled wheel ASI; no compiling required.

## Installation

Close the game, refresh RTZ Mod Manager, then update RTZ_Target to v0.1.6. For manual install, extract the full Windows x64 ZIP and merge its scripts and plugins folders into the active VISE release root. Back up any custom settings first and preserve the new performance defaults when merging.

## Verification

101 mock regression assertions passed. VISE native validation: zero errors/warnings.

At 60 simulated ticks per second for 10 seconds:
- Aiming at scenery: 5,997 → 2,032 native calls (66% fewer); nearby scans 39 → 0.
- Aiming at a vehicle: 11,746 → 9,022 native calls (23% fewer).

Actual FPS improvement still requires in-game verification; the above figures are mock native-call counts, not measured FPS. No changes to RTZ_PolyZones, QuickCMD, VISE, or game files.
