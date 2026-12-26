-- Pure Lua 5.4-compatible mock of VISE. Run from release root:
-- lua tests/run_mock_tests.lua
-- Does NOT test real game rendering/native behavior. Simulates the documented ABI.
local path=os.getenv("RTZ_SCRIPT_PATH") or (arg and arg[1]) or "scripts/rtz_target.luau"
local P,V,N,W=string.rep("p",16),string.rep("v",16),string.rep("n",16),string.rep("w",16)
local ZERO=string.rep("\0",16)
buffer={}
function buffer.create(n) return {size=n,values={}} end
function buffer.readi32(b,i) return b.values[i] or 0 end
function buffer.readu32(b,i) return b.values[i] or 0 end
function buffer.fill(b,i,v) b.values={} end
function buffer.readf32(b,i) return b.values[i] or 0 end
function buffer.readstring(b,i,n) return b.values[i] or ZERO end

local checks=0
local function check(v,m) assert(v,m); checks=checks+1 end
local function setup(enablePed,overrides,store)
    local cfg=assert(loadfile("scripts/lib/rtz_target_config.luau"))()
    -- Regression suite intentionally uses legacy unrestricted vehicle behavior.
    -- New ownership tests below use the release configuration.
    cfg.ownershipRequired=false; cfg.repair=true
    if enablePed then cfg.pedInteractions=true end
    for k,v in pairs(overrides or {}) do cfg[k]=v end
    require=function(name) assert(name=="rtz_target_config");return cfg end
    local state={keys={},edges={},target=V,hit=true,coord={-0.9,0.35,0.65}, camera={-3,0.35,0.65}, yaw=-math.pi/2,lock=1,ratio=0,
        seat=true,fallbackCar=false,fallbackPed=false,projection=true,los=true,array=false,doors={[0]=true,[1]=true,[4]=true,[5]=true},actions={},logs={},
        hud={},nativeCalls=0,byName={},vehicleScans=0,poolScans=0,playerCalls=0,inputCalls=0,api=true,bridge=true,pedAlive=true,occupied=false,dpad={},exports={},emits={},listeners={},rects={},wheelEmits={},mask={},rayCalls=0,pedScans=0,windows={[0]=true,[1]=true},plate="TES123",store=store or {}}
    local function act(name,...)
        state.actions[#state.actions+1]={name,...}
    end
    vise={
        log=function(m) state.logs[#state.logs+1]=m end,
        native={
            available=function() return state.api end,
            handle_valid=function(h) return type(h)=="string" and #h==16 and h~=ZERO end,
            call=function(name,sig,...)
                state.nativeCalls=state.nativeCalls+1
                state.byName[name]=(state.byName[name] or 0)+1
                local a={...}
                if name=="PLAYER::PLAYER_PED_ID" then state.playerCalls=state.playerCalls+1; return P end
                if name=="PED::GET_PED_NEARBY_VEHICLES" or name=="PED::GET_PED_NEARBY_PEDS" then
                    if name=="PED::GET_PED_NEARBY_PEDS" then state.pedScans=state.pedScans+1 else state.vehicleScans=state.vehicleScans+1 end
                    assert(a[2].size==16)
                    if state.array then
                        a[2].values[0]=name=="PED::GET_PED_NEARBY_VEHICLES" and 65536 or 131072
                    end
                    return
                end
                if name=="VEHICLE::GET_CLOSEST_VEHICLE" then
                    assert(sig=="v3,f32,u64,i32->h" and #a==6)
                    return state.fallbackCar and V or ZERO
                end
                if name=="PED::GET_CLOSEST_PED" then
                    state.pedScans=state.pedScans+1
                    assert(sig=="v3,f32,b,b,buf,b,b,b,b->b" and #a==11)
                    a[7].values[0]=state.fallbackPed and N or ZERO
                    return state.fallbackPed
                end
                if name=="GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD" then
                    assert(sig=="v3,buf,buf->b" and #a==5)
                    a[4].values[0]=state.projection and 0.51 or 0.9
                    a[5].values[0]=0.51
                    return true
                end
                if name=="ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return state.los end
                if name=="ENTITY::DOES_ENTITY_EXIST" then return a[1]==P or a[1]==V or a[1]==N or a[1]==W end
                if name=="ENTITY::IS_ENTITY_DEAD" then return a[1]==N and not state.pedAlive end
                if name=="ENTITY::GET_ENTITY_COORDS" then
                    if a[1]==P then return 0,0,0 end
                    return table.unpack(state.coord)
                end
                if name=="PED::GET_VEHICLE_PED_IS_USING" then return state.occupied and a[1]==P and V or ZERO end
                if name=="ENTITY::IS_ENTITY_A_VEHICLE" then return a[1]==V end
                if name=="ENTITY::IS_ENTITY_A_PED" then return a[1]==N or a[1]==P end
                if name=="PED::IS_PED_A_PLAYER" then return a[1]==P end
                if name=="CAMERA::GET_FINAL_RENDERED_CAM_COORD" or name=="CAMERA::GET_GAMEPLAY_CAM_COORD" then return table.unpack(state.camera) end
                if name=="CAMERA::GET_FINAL_RENDERED_CAM_ROT" or name=="CAMERA::GET_GAMEPLAY_CAM_ROT" then return 0,0,state.yaw end
                if name=="ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then
                    assert(sig=="h,v3->v3"); return a[2],a[3],a[4]
                end
                if name=="ENTITY::GET_ENTITY_MODEL" then return "0x1111111111111111" end
                if name=="VISE::_GET_VEHICLE_PLATE_TEXT" then
                    if state.noPlate then return 0 end
                    a[2].values[0]=state.plate;return #state.plate
                end
                if name=="VEHICLE::IS_VEHICLE_WINDOW_INTACT" then return state.windows[a[2]]==true end
                if name=="VEHICLE::SMASH_VEHICLE_WINDOW" then
                    act(name,...);state.windows[a[2]]=false;return
                end
                if name=="VEHICLE::SET_VEHICLE_DOORS_LOCKED" then
                    act(name,...);if not state.failedUnlock then state.lock=a[2] end;return
                end
                if name=="MISC::GET_MODEL_DIMENSIONS" then
                    assert(sig=="u64,buf,buf->" and a[2].size==16 and a[3].size==16)
                    a[2].values={[0]=-1,[4]=-2,[8]=-.2}; a[3].values={[0]=1,[4]=2,[8]=1.5}; return
                end
                if name=="SHAPETEST::START_SHAPE_TEST_LOS_PROBE" or
                    name=="SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE" then
                    assert(sig=="v3,v3,i32,h,i32->i32" and #a==9 and a[8]==P)
                    assert(math.abs(a[4]-a[1]+math.sin(state.yaw)*20)<.01 and math.abs(a[5]-a[2]-math.cos(state.yaw)*20)<.01,"rendered-camera radians and direction")
                    state.rayCalls=state.rayCalls+1
                    return state.negativeRay and -123 or 1
                end
                if name=="SHAPETEST::GET_SHAPE_TEST_RESULT" then
                    assert(sig=="i32,buf,buf,buf,buf,b->u32" and #a==6 and a[6]==false)
                    assert(a[2].size==4 and a[3].size==16 and a[4].size==16 and a[5].size==16)
                    a[2].values[0]=state.hit and 1 or 0
                    a[3].values={[0]=state.coord[1],[4]=state.coord[2],[8]=state.coord[3]}
                    a[5].values[0]=state.target or ZERO
                    return 2
                end
                if name=="VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS" then return 1 end
                if name=="VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS" then return state.lock end
                if name=="VEHICLE::IS_VEHICLE_SEAT_FREE" then return state.seat end
                if name=="VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return state.doors[a[2]]==true end
                if name=="VEHICLE::IS_VEHICLE_DOOR_DAMAGED" then return false end
                if name=="VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then return state.ratio end
                if name=="VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING" then return false end
                if name=="PAD::DISABLE_CONTROL_ACTION" then
                    state.inputCalls=state.inputCalls+1;state.mask[a[2]]=true
                    if state.failBlock then error("mock block unavailable") end
                    return
                end
                if name=="PAD::IS_CONTROL_PRESSED" then return false end
                if name=="TASK::TASK_ENTER_VEHICLE" or name:match("^VEHICLE::SET_") or name:match("^TASK::TASK_") then
                    act(name,...);return
                end
                error("unmocked native: "..name)
            end,
        },
        storage={get=function(k) return state.store[k] end,set=function(k,v) state.store[k]=v;return true end},
        memory={read=function(address,n)
            if not state.array then return nil end
            if address==65536 or address==131072 then
                local count=address==65536 and (state.fallbackCar and 1 or 0) or
                    (state.fallbackPed and 1 or 0)
                if address==65536 and state.arrayBad then return {values={[8]=999,[12]=32,[16]=16}} end
                return {values={[8]=count,[12]=32,[16]=16}}
            end
            if address==65576 then return {values={[0]=V}} end
            if address==131112 then return {values={[0]=N}} end
        end},
        input={
            is_down=function(k) return state.keys[k]==true end,
            just_pressed=function(k) return state.edges[k]==true end,
            pad_is_down=function(k) return state.dpad[k]==true end
        },
        ui={
            available=function() return state.bridge end,
            on_hud=function(fn) state.render=fn end,
            viewport_size=function() return 1920,1080 end,
            draw_rect=function(x,y,w,h) state.rects[#state.rects+1]={x,y,w,h} end, draw_line=function() end,
            draw_text=function(x,y,s) state.hud[#state.hud+1]=s end,
            push_clip_rect=function() end,pop_clip_rect=function() end
        },
        on_tick=function(fn) state.tick=fn end,
        on_unload=function(fn) state.unload=fn end,
        exports={provide=function(name,fn) state.exports[name]=fn end},
        events={on=function(name,fn) state.listeners[name]=fn; return 1 end,
            emit=function(name,payload)
                local dest=name=="rtz.wheel.capture" and state.wheelEmits or state.emits
                dest[#dest+1]={name,payload};return 1
            end},
    }
    dofile(path)
    function state.step(n,dt)
        for _=1,n or 1 do state.tick(dt or .05);state.edges={} end
    end
    function state.press(k)
        state.keys[k]=true;state.edges[k]=true;state.step();state.keys[k]=false;state.step()
    end
    function state.open()
        state.keys.LALT=true;state.step(8)
    end
    function state.hasText(t)
        state.hud={};state.rects={};state.render()
        for _,s in ipairs(state.hud) do if s:find(t,1,true) then return true end end
        return false
    end
    function state.hasAction(label)
        state.hud={};state.render()
        for _,v in ipairs(state.hud) do if v==label then return true end end
        return false
    end
    return state
end
if os.getenv("RTZ_BENCH_ONLY")=="1" then return setup end
local s=setup()
s.step(2); check(not s.hasText("Enter driver seat"),"inactive HUD stays hidden")
s.open(); check(s.hasText("Enter driver seat"),"vehicle target acquired")
check(not s.hasText("RTZ / TARGET") and not s.hasText("Scroll") and not s.hasText("VEHICLE |"),"actions-only HUD")
check(s.hasText("Enter driver seat"),"driver seat present")
check(not s.hasText("Rear left door"),"nonexistent door hidden")
check(s.inputCalls>0,"input suppression requested")
s.press("ENTER"); check(#s.actions==1 and s.actions[1][1]=="TASK::TASK_ENTER_VEHICLE","driver entry")
check(s.actions[1][4]==10000 and s.actions[1][5]==-1,"entry timeout and seat correct")
check(s.hasText("Requested: Enter driver seat"),"confirmation displayed")
local bottom=false;for _,r in ipairs(s.rects) do if r[2]+r[4]==1068 then bottom=true end end
check(bottom,"confirmation 12px from bottom")
s.press("ENTER");check(#s.actions==1,"no duplicate while ALT held")
s.keys.LALT=false;s.step();s.open();s.dpad.DPAD_DOWN=true;s.step();s.dpad.DPAD_DOWN=false;s.step()
s.press("LMB");check(s.actions[2][1]=="VEHICLE::SET_VEHICLE_DOOR_OPEN" and s.actions[2][3]==0,"wheel mapping and LMB door selection")
s.keys.LALT=false;s.step();s.ratio=0.5;s.open();s.press("PAGEDOWN");s.press("ENTER")
check(s.actions[3][1]=="VEHICLE::SET_VEHICLE_DOOR_SHUT","dynamic closing label/action")
s=setup();s.seat=false;s.open();check(not s.hasText("Enter driver seat"),"occupied seat hidden")
s=setup();s.lock=2;s.open();check(s.hasText("Unlock vehicle") and not s.hasText("Open driver door"),"locked car hides opening")
s.press("ENTER");check(s.actions[1][1]=="VEHICLE::SET_VEHICLE_DOORS_LOCKED" and s.actions[1][3]==1,"unlock")
s=setup(true);s.target=N;s.open();check(s.hasText("Ask to stop") and s.hasText("Ask to stop"),"ped rows")
s.press("PAGEDOWN");s.press("ENTER");check(s.actions[1][1]=="TASK::TASK_GO_TO_ENTITY","ped approach")
s=setup(true);s.target=N;s.pedAlive=false;s.open();check(not s.hasText("Ask to stop"),"dead NPC ignored")
s=setup();s.coord={0,15,0};s.open();check(not s.hasText("Enter driver seat"),"range enforced");s.press("ENTER");check(#s.actions==0,"no out-of-range action")
s=setup();s.open();s.target=W;s.press("ENTER");check(#s.actions==0,"fresh occlusion check blocks stale selection")
s=setup();s.open();s.seat=false;s.press("ENTER");check(#s.actions==0,"changed seat cannot be entered")
s=setup();s.open();s.press("RMB");check(not s.hasText("Enter driver seat"),"cancel closes");s.press("ENTER");check(#s.actions==0,"cancel stays closed until release")
s=setup();s.open();s.failBlock=true;s.press("LMB");check(#s.actions==0,"mouse select fails closed if mask fails")
s=setup();s.api=false;s.open();check(not s.hasText("Enter driver seat"),"no native bridge, no target")
s=setup();s.occupied=true;s.open();check(not s.hasText("Enter driver seat"),"disabled while driving")
s=setup(true);s.target=N
check(s.exports["rtz_target.register"]({id="test",kind="ped",label="Test action",event="test.action"}),"custom register")
s.open();s.press("PAGEUP");s.press("ENTER")
check(#s.emits==1 and s.emits[1][1]=="test.action" and #s.emits[1][2].handle_hex==32,"custom emits hex handle")
check(s.exports["rtz_target.unregister"]("test"),"custom unregister")
s=setup();s.open();s.unload();check(not s.hasText("Enter driver seat"),"unload closes")
s=setup(false,{fallback=true});s.hit=false;s.fallbackCar=true;s.open()
check(s.hasText("Enter driver seat"),"automatic screen-nearby car fallback")
s.press("ENTER");check(#s.actions==1 and s.actions[1][1]=="TASK::TASK_ENTER_VEHICLE","vehicle fallback dispatch")
s=setup(true,{fallback=true});s.hit=false;s.fallbackPed=true;s.open()
check(s.hasText("Ask to stop"),"automatic screen-nearby pedestrian fallback")
s.press("ENTER");check(#s.actions==1 and s.actions[1][1]=="TASK::TASK_STAND_STILL","pedestrian fallback dispatch")
s=setup(false,{fallback=true});s.hit=false;s.fallbackCar=true;s.projection=false;s.open()
check(not s.hasText("Enter driver seat"),"off-center fallback rejected")
s.press("HOME");s.step(8);check(s.hasText("Enter driver seat"),"explicit nearest mode bypasses projection")
s.press("ENTER");check(#s.actions==1 and s.actions[1][1]=="TASK::TASK_ENTER_VEHICLE","manual nearest dispatch")
s=setup(true,{fallback=true});s.hit=false;s.fallbackPed=true;s.los=false;s.open()
check(not s.hasText("Ask to stop"),"automatic fallback LOS rejected")
s=setup(false,{fallback=true});s.hit=false;s.array=true;s.fallbackCar=true;s.open();check(s.hasText("Enter driver seat"),"managed vehicle array acquisition")
s=setup(true,{fallback=true});s.hit=false;s.array=true;s.fallbackPed=true;s.open();check(s.hasText("Ask to stop"),"managed ped array acquisition")
s=setup(false,{fallback=true});s.hit=false;s.array=true;s.fallbackCar=true;s.arrayBad=true;s.open()
check(s.hasText("Enter driver seat"),"invalid managed array falls back to direct nearest")
s=setup(false,{fallback=true});s.hit=false;s.fallbackCar=true;s.open();s.fallbackCar=false;s.press("ENTER")
check(#s.actions==0,"fallback recheck blocks vanished entity")
s=setup();s.negativeRay=true;s.open();check(s.hasText("Enter driver seat"),"negative nonzero shape handle accepted")
-- Context-sensitive vehicle parts: no unrelated options.
s=setup();s.coord={0,1.6,0.6};s.open()
check(s.hasText("Open hood") and not s.hasText("Enter driver seat") and not s.hasText("Open trunk") and not s.hasText("Repair vehicle"),"hood only")
s.press("ENTER");check(s.actions[1][1]=="VEHICLE::SET_VEHICLE_DOOR_OPEN" and s.actions[1][3]==4,"hood native index")
s=setup();s.coord={0,-1.7,0.6};s.open()
check(s.hasText("Open trunk") and not s.hasText("Open hood"),"trunk only")
s=setup();s.coord={0.9,0.5,0.6};s.open()
check(s.hasText("Open front passenger door") and s.hasText("Enter front passenger seat") and not s.hasText("Open driver door"),"passenger side only")
s=setup();s.doors[2]=true;s.coord={-0.9,-0.5,0.6};s.open()
check(s.hasText("Open rear left door") and not s.hasText("Open driver door"),"rear left door")
s=setup();s.coord={0,0.1,1.5};s.open()
check(s.hasText("Repair vehicle") and not s.hasText("Open hood"),"general roof/body actions")
s=setup();s.open();s.coord={0,1.8,0.6};s.step(6)
check(s.hasText("Open hood") and not s.hasText("Open driver door"),"aim moving on same car changes rows")
s=setup();s.open();s.coord={0,1.8,0.6};s.press("ENTER");check(#s.actions==0,"stale door selection rejected")
-- Raw wheel events, high-resolution half-notches and duplicate D-pad suppression.
s=setup();s.open();check(#s.wheelEmits>0 and s.wheelEmits[1][2]==true,"bridge activation lease")
s.listeners["rtz.wheel.ready"](true);s.listeners["rtz.wheel.delta"](-60);s.step()
s.listeners["rtz.wheel.delta"](-60);s.dpad.DPAD_DOWN=true;s.step();s.dpad.DPAD_DOWN=false;s.step()
s.press("ENTER");check(s.actions[1][1]=="VEHICLE::SET_VEHICLE_DOOR_OPEN","raw notch selects next, no duplicate dpad")
check(s.wheelEmits[#s.wheelEmits][2]==false,"bridge lease releases")
s=setup();s.open();s.yaw=0;s.step(1)
check(not s.hasText("Open driver door"),"camera turn immediately drops stale part")
check(not s.mask[0xA987235F] and not s.mask[0xD2047988],"look axes never blocked")
-- Pedestrians disabled in default configuration, including fallback scans.
s=setup();s.target=N;s.open()
check(not s.hasText("Ask to stop"),"ped rows disabled")
check(not s.exports["rtz_target.register"]({id="pedmod",kind="ped",label="Ped action",event="test.ped"}),"ped extension disabled")
s.press("ENTER");check(#s.actions==0,"no pedestrian task dispatched")
s=setup();s.hit=false;s.fallbackPed=true;s.array=true;s.open();s.press("HOME")
check(not s.hasText("Ask to stop") and s.pedScans==0,"both fallback modes skip ped scans")
s.press("ENTER");check(#s.actions==0,"no fallback ped action")
s=setup();s.open();s.step(45)
local timeout=false;for _,msg in ipairs(s.logs) do if msg:find("Raw wheel bridge not responding",1,true) then timeout=true end end
check(timeout,"missing companion diagnostic")
-- Camera/movement isolation and lighter input mask.
s=setup();s.open()
check(not s.mask[0xF84FA74F] and not s.mask[0xF8982F00] and not s.mask[0x9959A6F0]
    and not s.mask[0x7F8D09B8] and not s.mask[0x8FFC75D6] and not s.mask[0xDB096B85],
    "aim/lock-on/alternate camera/sprint/crouch remain native")
check(s.inputCalls<=9*8 and s.mask[0x07CE1E61] and s.mask[0xB2F377E8],"light mask preserves click safety")
s=setup();s.target=W;s.open();check(s.inputCalls==2*8,"empty targeting only masks attack and melee")
-- Release defaults and ownership gates.
local defaults=assert(loadfile("scripts/lib/rtz_target_config.luau"))()
check(defaults.ownershipRequired and not defaults.repair and not defaults.pedInteractions and not defaults.fallback,"release config defaults")
local restricted={ownershipRequired=true,repair=false}
s=setup(false,restricted);s.open()
check(s.hasText("Break window") and s.hasText("Clone key") and not s.hasText("Enter driver seat") and not s.hasText("Open driver door"),"unregistered vehicle actions only")
check(not s.hasText("Start engine") and not s.hasText("Repair vehicle") and not s.hasText("Unlock vehicle"),"no unregistered vehicle control")
s.press("ENTER");check(s.actions[1][1]=="VEHICLE::SMASH_VEHICLE_WINDOW" and s.actions[1][3]==0,"real window smash uses relevant side index")
s.keys.LALT=false;s.step();s.open()
check(s.hasText("Clone key") and not s.hasText("Enter driver seat"),"window break alone does not give key")
s.press("ENTER");check(s.actions[2][1]=="VEHICLE::SET_VEHICLE_DOORS_LOCKED" and s.actions[2][3]==1,"clone unlocks car via verified game native")
s.keys.LALT=false;s.step();s.open()
check(s.hasText("Enter driver seat") and s.hasText("Open driver door") and not s.hasAction("Clone key"),"cloned key permits access")
check(next(s.store)==nil,"cloned key not persisted")
s=setup(false,restricted);s.lock=2;s.failedUnlock=true;s.open();s.press("PAGEDOWN");s.press("ENTER")
s.keys.LALT=false;s.step();s.open()
check(not s.hasText("Enter driver seat") and s.hasText("Clone key"),"failed unlock does not grant access")
s=setup(false,restricted);s.open();s.press("F7");s.step(6)
check(s.hasText("Enter driver seat") and not s.hasAction("Clone key"),"F7 registers aimed vehicle")
local stored=s.store
check(type(stored.owned_vehicle_identities_v1)=="table" and stored.owned_vehicle_identities_v1["0x1111111111111111|TES123"],"registration saves exact model and plate")
s=setup(false,restricted,stored);s.open()
check(s.hasText("Enter driver seat"),"manual ownership survives reload")
s.press("F7");s.step(6);check(s.hasText("Clone key") and not s.hasText("Enter driver seat"),"F7 removes ownership")
s=setup(false,restricted);s.noPlate=true;s.open();s.press("F7");s.step(6)
check(s.hasText("Enter driver seat") and next(s.store)==nil,"missing plate API permits session registration only")
s=setup(false,{ownershipRequired=true,repair=false,ownedVehicles={{model="0x1111111111111111",plate="TES123"}}})
s.coord={0,0.1,1.5};s.open()
check(s.hasText("Start engine") and not s.hasText("Repair vehicle"),"registered body menu excludes repair")
s=setup(false,{ownershipRequired=true,repair=true,ownedVehicles={{model="0x1111111111111111",plate="TES123"}}})
s.coord={0,0.1,1.5};s.open();check(s.hasText("Repair vehicle"),"repair config opt-in on owned car")
s=setup(false,{ownershipRequired=true,repair=true});s.coord={0,0.1,1.5};s.open()
check(not s.hasText("Repair vehicle"),"repair opt-in cannot bypass access requirement")
s=setup(false,{ownershipRequired=true,repair=false,doors=false,seats=false,ownedVehicles={{model="0x1111111111111111",plate="TES123"}}})
s.open();check(not s.hasText("Enter driver seat") and not s.hasText("Open driver door"),"config disables owned seats and doors")
s=setup(false,{ownershipRequired=true,repair=false,breakWindow=false,cloneKey=false});s.open()
check(not s.hasText("Break window") and not s.hasAction("Clone key"),"config disables both unowned actions")
s=setup(false,restricted);s.fallbackCar=true;s.open();s.press("HOME");s.step(6)
check(not s.hasText("Enter driver seat") and not s.hasText("Repair vehicle"),"nearest mode cannot bypass access")
s.press("F7");s.step(6);check(not s.hasText("Enter driver seat"),"nearest mode does not register ambiguous car")
-- Long-duration high-frequency blank aim: no entity list, nearest native,
-- or pool traversal in default settings. No synchronous rays before selection.
s=setup(false,restricted);s.target=W;s.fallbackCar=true;s.array=true;s.keys.LALT=true;s.step(600,1/60)
check(s.vehicleScans==0 and s.pedScans==0,"blank eye never scans nearby pools by default")
check((s.byName["VEHICLE::GET_CLOSEST_VEHICLE"] or 0)==0,"blank eye never does nearest-vehicle query")
check(s.rayCalls<=55,"blank eye backoff limits raycasts to about five per second")
check(s.playerCalls<=105,"player state sampled at most around 10 Hz")
check(not s.byName["SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE"],"blank eye never runs synchronous shape tests")
check(not s.hasText("Clone key"),"scenery stays blank despite nearby car")
s.press("HOME");s.step(15);check(s.vehicleScans>0 and s.hasText("Clone key"),"explicit Home still supports nearest mode")
s.keys.LALT=false;s.step();local total=s.nativeCalls;s.step(600,1/60)
check(s.nativeCalls==total,"inactive target performs no game-native calls")
-- Optional fallback is throttled and still retains a fresh menu between scans.
s=setup(false,{fallback=true});s.hit=false;s.fallbackCar=true;s.keys.LALT=true;s.step(600,1/60)
check(s.vehicleScans<=11 and s.vehicleScans>0,"opt-in nearby scans capped at about 1 Hz")
check(s.hasText("Enter driver seat"),"optional fallback keeps fresh visible target")
s.press("ENTER");check(#s.actions==1,"optional fallback validates current target on click")
-- Fresh eligibility checks remain mandatory despite cached player state.
s=setup(false,restricted);s.open();s.occupied=true;s.edges.ENTER=true;s.step(1,0.001)
check(#s.actions==0,"cached on-foot state cannot authorize action after entering vehicle")
s=setup(false,restricted);s.open();s.keys.LALT=false;s.step();s.keys.LALT=true;s.step(12,1/60)
check(s.hasText("Clone key"),"ray targeting is responsive after reactivation")
print("PASS: "..checks.." mock assertions")
