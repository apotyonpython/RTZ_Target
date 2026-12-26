-- RTZ Target 0.1.6 configuration.
-- Edit true/false values and save. VISE reloads scripts using this module.
-- Install in scripts/lib/rtz_target_config.luau, not the root scripts folder.
return {
    activation = "LALT",
    previous = "PAGEUP", next = "PAGEDOWN",
    selectKey = "ENTER", mouseSelect = true, cancel = "RMB",
    vehicleDistance = 4.5, pedDistance = 3.0,
    pedInteractions = false, -- temporarily disabled; true restores experimental ped actions
    rayLength = 20.0, rayInterval = 0.10, maxRayAge = 0.35,
    idleRayInterval = 0.20, -- after a miss; prevents repeated world queries on scenery
    playerInterval = 0.10, -- cache player eligibility/position between scans
    menuRefreshInterval = 0.30, -- refresh action availability, recheck on selection
    renderedCamera = true, maxAimDrift = 7.0,
    -- Ray-first performance mode. Nearby-array/pool scans are expensive.
    -- Home still explicitly toggles nearest mode even with fallback disabled.
    fallback = false, fallbackInterval = 1.0, manualNearestKey = "HOME",
    manualScanInterval = 0.45,
    screenRadius = 0.12, diagnosticLogs = false,
    stabilize = 0.09, visibleRows = 7,
    wheelViaDpad = true, wheelBridge = true, blockGame = true,
    extendedInputBlock = false, -- optional legacy full-menu lock; leave false for normal camera/movement
    toastMargin = 12, toastSeconds = 2.2,
    -- Vehicle actions: granted access only when ownershipRequired is true.
    ownershipRequired = true,
    seats = true,           -- Enter the targeted seat
    doors = true,           -- Open/close doors, hood, trunk
    engine = true,          -- Start/stop engine
    locks = true,           -- Lock/unlock
    repair = false,         -- Repair vehicle (disabled by default)
    customVehicleActions = true,

    -- Unregistered vehicles: the only available vehicle actions.
    breakWindow = true,
    cloneKey = true,

    -- Explicit registration, because the available game SDK has no verified
    -- getter for true player ownership. Hold Alt, aim at your car, press F7.
    registerKey = "F7",
    manualRegistration = true,
    persistentOwnership = true, -- save model+plate when available; otherwise session only
    -- Optional exact matches; use the model hash and plate logged by registration.
    -- Example: {model = "0x0123456789ABCDEF", plate = "MYCAR01"},
    ownedVehicles = {
    },
    maxPassengerSeats = 12, partTargeting = true,
    logActions = true,
}
