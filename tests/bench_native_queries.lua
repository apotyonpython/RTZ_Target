-- Simulated native-call count over ten seconds at 60 ticks / second.
-- This is not a game benchmark (native timings and rendering are not simulated).
local setup=dofile("tests/run_mock_tests.lua")
local legacy=os.getenv("RTZ_LEGACY_BENCH")=="1"
local opts={ownershipRequired=true,repair=false}
if legacy then
    opts.fallback=true; opts.fallbackInterval=0.25; opts.rayInterval=0.075; opts.diagnosticLogs=true
end
for _,scenario in ipairs({"inactive","aim at scenery","aim at vehicle"}) do
    local s=setup(false,opts)
    if scenario=="aim at scenery" then s.target=string.rep("w",16) end
    s.keys.LALT=scenario~="inactive"
    s.step(600,1/60)
    print(string.format("%-16s total=%5d nearby=%3d rays=%3d player checks=%3d",
        scenario,s.nativeCalls,s.vehicleScans,s.rayCalls,s.playerCalls))
end
