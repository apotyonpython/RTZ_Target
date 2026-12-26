-- RTZ Target 0.1.6 | Original offline single-player VISE Luau interaction mod.
-- Targeted ABI: GTA VI 1.0.2.1, VISE source archive 4b2b328f643cef26f99608af294ede5f7b8d7211.
-- Edit scripts/lib/rtz_target_config.luau for settings. No trainer patches needed.
-- Configuration lives in scripts/lib/rtz_target_config.luau.
local cfg = require("rtz_target_config")
if type(cfg)~="table" or type(cfg.ownershipRequired)~="boolean" then
    error("RTZ Target: invalid configuration; install the matching config file")
end
local VERSION = "0.1.6"
-- Performance controls remain safe with older configuration modules; install
-- the matching config to opt out of continuous nearby scans by default.
local function interval(v,default,min,max)
    if type(v)~="number" or v~=v then return default end
    return math.max(min,math.min(v,max))
end
local idleRayInterval=interval(cfg.idleRayInterval,0.20,0.10,0.50)
local playerInterval=interval(cfg.playerInterval,0.10,0.05,0.25)
local menuRefreshInterval=interval(cfg.menuRefreshInterval,0.30,0.15,0.75)
local fallbackInterval=interval(cfg.fallbackInterval,1.0,0.75,5.0)
local manualScanInterval=interval(cfg.manualScanInterval,0.45,0.20,2.0)
local function targetMaxAge(t)
    if t.source=="nearest" then return manualScanInterval+cfg.maxRayAge end
    if t.source=="screen" then return fallbackInterval+cfg.maxRayAge end
    return cfg.maxRayAge
end
if not vise.native or not vise.ui or not vise.input or not vise.ui.on_hud then
    vise.log("RTZ Target: VISE Luau with HUD and native bridge required")
    return
end

local function log(s) vise.log("RTZ Target: " .. tostring(s)) end
local errors = {}
local function warnOnce(key, msg)
    if not errors[key] then errors[key] = true; log(msg) end
end
-- Errors are caught and logged once; nil is failure, not false.
local function call(name, sig, ...)
    local result = table.pack(pcall(vise.native.call, name, sig, ...))
    if not result[1] then
        warnOnce(name, name .. " failed: " .. tostring(result[2]))
        return false
    end
    return true, table.unpack(result, 2, result.n)
end
local function get(name, sig, ...)
    local ok, value = call(name, sig, ...)
    if ok then return value end
    return nil
end
local function valid(h)
    return type(h) == "string" and vise.native.handle_valid(h)
end
local function exists(h)
    return valid(h) and get("ENTITY::DOES_ENTITY_EXIST", "h->b", h) == true
end
local function pos(h)
    local ok, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", h, true)
    if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return {x=x,y=y,z=z}
    end
end
local function distance(a,b)
    return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2 + (a.z-b.z)^2)
end
local function player()
    local h = get("PLAYER::PLAYER_PED_ID", "->h")
    if exists(h) and get("ENTITY::IS_ENTITY_DEAD", "h->b", h) == false then return h end
end
local function inVehicle(p)
    local h = get("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", p, false)
    if h == nil then return nil end
    return exists(h)
end
local function kind(h, p)
    if not exists(h) or h == p then return nil end
    if get("ENTITY::IS_ENTITY_A_VEHICLE", "h->b", h) == true then return "vehicle" end
    if cfg.pedInteractions and get("ENTITY::IS_ENTITY_A_PED", "h->b", h) == true then
        if get("PED::IS_PED_A_PLAYER", "h->b", h) ~= false then return nil end
        if get("ENTITY::IS_ENTITY_DEAD", "h->b", h) ~= false then return nil end
        if inVehicle(h) ~= false then return nil end
        return "ped"
    end
    return nil
end

-- Four aligned, caller-owned output buffers: SDK World::raycast uses an int32
-- hit flag, 16B vectors, 16B entity handle, and a final bool (false).
local hitBuf, coordBuf, normalBuf, entBuf = buffer.create(4), buffer.create(16), buffer.create(16), buffer.create(16)
local ray, rayStart, rayNext = nil, 0, 0
local rayReason = "Scanning ray"
local fallbackReason = "Nearby scan pending"
local candidateCount = 0
local function rayFailed(reason) rayReason=reason; return nil,true end
local rayView
local function readCamera()
    local ok,x,y,z,rok,pitch,roll,yaw
    if cfg.renderedCamera then
        ok,x,y,z=call("CAMERA::GET_FINAL_RENDERED_CAM_COORD","->v3")
        rok,pitch,roll,yaw=call("CAMERA::GET_FINAL_RENDERED_CAM_ROT","i32->v3",2)
    end
    if not ok or not rok then
        ok,x,y,z=call("CAMERA::GET_GAMEPLAY_CAM_COORD","->v3")
        rok,pitch,roll,yaw=call("CAMERA::GET_GAMEPLAY_CAM_ROT","i32->v3",2)
    end
    local function finite(n) return type(n)=="number" and n==n and math.abs(n)<1000000 end
    if not ok or not rok or not (finite(x) and finite(y) and finite(z) and finite(pitch) and finite(yaw)) then
        return nil
    end
    -- Angles are radians, ZYX, heading zero faces +Y.
    return {x=x,y=y,z=z,dx=-math.sin(yaw)*math.cos(pitch),dy=math.cos(yaw)*math.cos(pitch),dz=math.sin(pitch)}
end
local function viewMatches(a,b)
    return a and b and a.dx*b.dx+a.dy*b.dy+a.dz*b.dz>=math.cos(math.rad(cfg.maxAimDrift))
        and distance(a,b)<=0.65
end
local function beginRay(now, p, synchronous, view)
    view=view or readCamera()
    if not view then rayReason="Camera unavailable"; rayNext=now+cfg.rayInterval; return nil end
    local x,y,z,dx,dy,dz=view.x,view.y,view.z,view.dx,view.dy,view.dz
    -- All collision categories, so walls can occlude the target.
    local h
    if synchronous then
        h = get("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
            x,y,z,x+dx*cfg.rayLength,y+dy*cfg.rayLength,z+dz*cfg.rayLength,-1,p,4)
    else
        h = get("SHAPETEST::START_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
            x,y,z,x+dx*cfg.rayLength,y+dy*cfg.rayLength,z+dz*cfg.rayLength,-1,p,4)
    end
    rayNext = now + cfg.rayInterval
    if type(h) == "number" and h ~= 0 then
        rayStart=now; rayView=view; return h
    end
    rayReason="Ray start failed"
end
local function pollRay(now, p, ppos, view)
    if not ray then
        if now >= rayNext then
            ray = beginRay(now,p,false,view)
            if not ray then return nil,true end
        end
        return nil, false
    end
    buffer.fill(hitBuf,0,0); buffer.fill(coordBuf,0,0)
    buffer.fill(normalBuf,0,0); buffer.fill(entBuf,0,0)
    local status = get("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32",
        ray,hitBuf,coordBuf,normalBuf,entBuf,false)
    if status == 1 and now-rayStart <= cfg.maxRayAge then return nil,false end
    ray = nil
    if status ~= 2 then return rayFailed("Ray status "..tostring(status)) end
    if now-rayStart > cfg.maxRayAge then return rayFailed("Ray timeout") end
    if not viewMatches(rayView,view or readCamera()) then return rayFailed("Camera moved during ray") end
    if buffer.readi32(hitBuf,0) == 0 then return rayFailed("Ray missed") end
    local h = buffer.readstring(entBuf,0,16)
    if not valid(h) then return rayFailed("Ray hit without entity") end
    local targetKind = kind(h,p)
    if not targetKind then return rayFailed("Ray entity rejected") end
    local point = {x=buffer.readf32(coordBuf,0), y=buffer.readf32(coordBuf,4), z=buffer.readf32(coordBuf,8)}
    local d = distance(ppos,point)
    local limit = targetKind == "vehicle" and cfg.vehicleDistance or cfg.pedDistance
    if not (d <= limit) then return rayFailed("Ray target too far") end
    rayReason="Ray locked"
    return {h=h,kind=targetKind,point=point,d=d,time=now,source="ray",view=rayView},true
end

-- Fallback: same native nearby entity lists used by the VISE trainer. In build
-- 1.0.2.1 the returned pointer is a managed script array (NOT a GTA V stack
-- array). Copy bounded handles in the same tick via VISE's guarded read API.
-- If unavailable or the header is incompatible, use nearest-entity natives.
local pointerBuf=buffer.create(16)
local closestPedBuf=buffer.create(16)
local sxBuf,syBuf=buffer.create(8),buffer.create(8)
local function readMemory(address,n)
    if not vise.memory or not vise.memory.read then return nil end
    local ok,b=pcall(vise.memory.read,address,n)
    if ok then return b end
end
local function nearbyArray(p,k)
    if not vise.memory or not vise.memory.read then return nil,"no memory API" end
    buffer.fill(pointerBuf,0,0)
    local ok
    if k=="vehicle" then
        ok=call("PED::GET_PED_NEARBY_VEHICLES","h,buf->",p,pointerBuf)
    else
        ok=call("PED::GET_PED_NEARBY_PEDS","h,buf,i32->",p,pointerBuf,-1)
    end
    if not ok then return nil,"nearby call failed" end
    local address=buffer.readu32(pointerBuf,0)+4294967296*buffer.readu32(pointerBuf,4)
    if address==0 then return nil,"no array" end
    if address<65536 or address>=140737488355328 then return nil,"invalid array address" end
    local header=readMemory(address,40)
    if not header then return nil,"unreadable array" end
    -- Live 1.0.2.1 findings: count/capacity pair at +8/+12, 16B element size at +16.
    -- Some VISE trainer code reads a qword count at +16; do NOT guess another
    -- layout if the live documented header does not match.
    local n,cap,stride=buffer.readu32(header,8),buffer.readu32(header,12),buffer.readu32(header,16)
    if stride~=16 or cap<1 or cap>512 or n>cap then
        return nil,"array header mismatch"
    end
    n=math.min(n,32)
    if n==0 then return {},"empty array" end
    local bytes=readMemory(address+40,n*16)
    if not bytes then return nil,"unreadable handles" end
    local out={}
    for i=0,n-1 do
        local h=buffer.readstring(bytes,i*16,16)
        if valid(h) and h~=p then out[#out+1]=h end
    end
    return out,"nearby array"
end
local function poolNearest(p,pp,k,r)
    if not vise.native.resolve then return nil end
    local ok,res=pcall(vise.native.resolve,"VISE::_POOL_FIND_NEAREST")
    if not ok or res==nil then return nil end
    return get("VISE::_POOL_FIND_NEAREST","i32,f32,f32,f32,f32,h->h",
        k=="vehicle" and 1 or 0,pp.x,pp.y,pp.z,r,p)
end
local function nearestNative(pp,k,r)
    if k=="vehicle" then
        -- This signature is verified; the wildcard/flag behavior must still
        -- be tested live on the user's runner. No raw addresses are used.
        local h=get("VEHICLE::GET_CLOSEST_VEHICLE","v3,f32,u64,i32->h",pp.x,pp.y,pp.z,r,"0x0000000000000000",0)
        if valid(h) then return h end
        return get("VEHICLE::GET_CLOSEST_VEHICLE","v3,f32,u64,i32->h",pp.x,pp.y,pp.z,r,"0x0000000000000000",70)
    end
    buffer.fill(closestPedBuf,0,0)
    local ok=get("PED::GET_CLOSEST_PED","v3,f32,b,b,buf,b,b,b,b->b",
        pp.x,pp.y,pp.z,r,true,true,closestPedBuf,false,false,true,false)
    if ok==true then return buffer.readstring(closestPedBuf,0,16) end
end
local function screenPoint(point,k)
    buffer.fill(sxBuf,0,0); buffer.fill(syBuf,0,0)
    local z=point.z+(k=="ped" and 0.8 or 0.45)
    if get("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD","v3,buf,buf->b",
        point.x,point.y,z,sxBuf,syBuf)~=true then return nil end
    local x,y=buffer.readf32(sxBuf,0),buffer.readf32(syBuf,0)
    if not (x>=0 and x<=1 and y>=0 and y<=1) then return nil end
    return math.sqrt((x-0.5)^2+(y-0.5)^2)
end
local function nearbyTarget(now,p,pp,manual)
    local seen,best={},nil
    local bestScore,validCount=math.huge,0
    local sources={}
    -- Avoid taking the player, dead NPCs, or an entity outside its actual distance.
    local function consider(h,expected,source)
        if not valid(h) or h==p or seen[h] then return end
        seen[h]=true
        local k=kind(h,p)
        if k~=expected then return end
        local point=pos(h)
        if not point then return end
        local d=distance(pp,point)
        local limit=k=="vehicle" and cfg.vehicleDistance or cfg.pedDistance
        if not (d<=limit) then return end
        validCount=validCount+1
        local score=d
        if not manual then
            local projected=screenPoint(point,k)
            if not projected or projected>cfg.screenRadius then return end
            -- Automatic screen fallback also requests entity-to-entity LOS. It
            -- is not identical to the camera ray, so mark the source on HUD.
            if get("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY","h,h,b,b->b",p,h,false,false)~=true then return end
            score=projected+d*0.005
        end
        if score<bestScore then
            bestScore=score
            best={h=h,kind=k,point=point,d=d,time=now,source=manual and "nearest" or "screen",provider=source}
        end
    end
    for _,k in ipairs(cfg.pedInteractions and {"vehicle","ped"} or {"vehicle"}) do
        local r=k=="vehicle" and cfg.vehicleDistance or cfg.pedDistance
        local list,why=nearbyArray(p,k)
        local previous=validCount
        if list then for _,h in ipairs(list) do consider(h,k,"nearby array") end end
        if validCount==previous then
            consider(poolNearest(p,pp,k,r),k,"VISE pool")
            if validCount==previous then consider(nearestNative(pp,k,r),k,"nearest native") end
        end
        sources[#sources+1]=k..": "..tostring(why)
    end
    candidateCount=validCount
    fallbackReason=best and (best.provider.." locked") or
        (validCount>0 and "Nearby but not aimed/visible" or "No entities within range")
    if cfg.diagnosticLogs and not best then
        local key="scan:"..table.concat(sources,"; ")
        warnOnce(key,key)
    end
    return best
end

-- Rows are declarative; actions are rebuilt and re-checked on selection.
local doors = {
    {0,"Driver door"}, {1,"Front passenger door"}, {2,"Rear left door"},
    {3,"Rear right door"}, {4,"Hood"}, {5,"Trunk"}
}
-- Model-specific bounds and the actual ray hit distinguish hood/trunk/side.
-- No GTA V door bone names are assumed. Open panels outside the original
-- body bounds can still be targeted via the optional known-name bone lookup.
local boundsCache={}
local minBuf,maxBuf=buffer.create(16),buffer.create(16)
local function finite(n) return type(n)=="number" and n==n and math.abs(n)<1000000 end
local function vector(name,sig,...)
    local ok,x,y,z=call(name,sig,...)
    if ok and finite(x) and finite(y) and finite(z) then return {x=x,y=y,z=z} end
end
local function localPoint(h,point)
    return vector("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS","h,v3->v3",h,point.x,point.y,point.z)
end
local function modelBounds(h)
    local model=get("ENTITY::GET_ENTITY_MODEL","h->u64",h)
    if type(model)~="string" and type(model)~="number" then return nil end
    if boundsCache[model] then return boundsCache[model] end
    buffer.fill(minBuf,0,0); buffer.fill(maxBuf,0,0)
    -- VI model hashes are 64 bit; these two output vectors are 16B buffers.
    if not call("MISC::GET_MODEL_DIMENSIONS","u64,buf,buf->",model,minBuf,maxBuf) then return nil end
    local a={x=buffer.readf32(minBuf,0),y=buffer.readf32(minBuf,4),z=buffer.readf32(minBuf,8)}
    local b={x=buffer.readf32(maxBuf,0),y=buffer.readf32(maxBuf,4),z=buffer.readf32(maxBuf,8)}
    local dx,dy,dz=b.x-a.x,b.y-a.y,b.z-a.z
    if not (dx>0.7 and dx<6 and dy>1.4 and dy<14 and dz>0.3 and dz<6) then return nil end
    local data={a=a,b=b,dx=dx,dy=dy,dz=dz}
    -- Bound cache for long sessions.
    local count=0; for _ in pairs(boundsCache) do count=count+1 end
    if count>=128 then boundsCache={} end
    boundsCache[model]=data
    return data
end
local function doorExists(h,idx)
    return get("VEHICLE::_DOES_VEHICLE_HAVE_DOOR","h,i32->b",h,idx)==true
end
-- Intersect the rendered eye ray with the model's local bounds as a fallback
-- for a nearby-screen target, never use the vehicle origin as a door hit.
local function localBoxHit(h,view,bounds)
    if not view then return nil end
    local o=localPoint(h,view)
    local e=localPoint(h,{x=view.x+view.dx,y=view.y+view.dy,z=view.z+view.dz})
    if not o or not e then return nil end
    local lo,hi=0,cfg.rayLength
    for _,axis in ipairs({"x","y","z"}) do
        local d=e[axis]-o[axis]
        if math.abs(d)<0.00001 then
            if o[axis]<bounds.a[axis] or o[axis]>bounds.b[axis] then return nil end
        else
            local t1=(bounds.a[axis]-o[axis])/d
            local t2=(bounds.b[axis]-o[axis])/d
            lo=math.max(lo,math.min(t1,t2)); hi=math.min(hi,math.max(t1,t2))
            if lo>hi then return nil end
        end
    end
    return {x=o.x+(e.x-o.x)*lo,y=o.y+(e.y-o.y)*lo,z=o.z+(e.z-o.z)*lo}
end
local partBones={
    [0]={"door_dside_f","door_lf"},[1]={"door_pside_f","door_rf"},
    [2]={"door_dside_r","door_lr"},[3]={"door_pside_r","door_rr"},
    [4]={"bonnet","hood"},[5]={"boot","trunk"}
}
local openCache={h=nil,time=-1,bones={}}
local function nearOpenPart(t)
    if t.source~="ray" or not vise.joaat then return nil end
    if openCache.h~=t.h or t.time-openCache.time>=0.35 or t.time<openCache.time then
        local bones={}
        for i=0,5 do
            if doorExists(t.h,i) and (get("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO","h,i32->f32",t.h,i) or 0)>0.08 then
                for _,name in ipairs(partBones[i]) do
                    local hash=vise.joaat(name)
                    if hash>=2147483648 then hash=hash-4294967296 end
                    local index=get("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME","h,i32->i32",t.h,hash)
                    if type(index)=="number" and index>=0 then
                        bones[#bones+1]={part=i,index=index};break
                    end
                end
            end
        end
        openCache={h=t.h,time=t.time,bones=bones}
    end
    local best,dist=nil,0.55
    for _,entry in ipairs(openCache.bones) do
        local b=vector("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE","h,i32->v3",t.h,entry.index)
        if b then
            local d=distance(b,t.point)
            if d<dist then best,dist=entry.part,d end
        end
    end
    return best
end
local function classifyPart(t)
    if t.kind~="vehicle" or not cfg.partTargeting or t.source=="nearest" then return nil end
    local open=nearOpenPart(t)
    if open~=nil then return open end
    local b=modelBounds(t.h)
    if not b then warnOnce("model-bounds","Model bounds unavailable; use Home or disable partTargeting for full vehicle menu"); return nil end
    local pt=t.source=="ray" and localPoint(t.h,t.point) or localBoxHit(t.h,t.view,b)
    if not pt then return nil end
    local x=(pt.x-b.a.x)/b.dx
    local y=(pt.y-b.a.y)/b.dy
    local z=(pt.z-b.a.z)/b.dz
    if x<-.18 or x>1.18 or y<-.18 or y>1.18 or z<-.2 or z>1.2 then return nil end
    if y>=0.72 and doorExists(t.h,4) then return 4 end
    if y<=0.25 and doorExists(t.h,5) then return 5 end
    -- Side of the cabin: doors only. Roof/chassis center retain car actions.
    if (x<=0.23 or x>=0.77) and z>=0.17 and y>=0.22 and y<=0.76 then
        local front=x<=0.23 and 0 or 1
        local rear=front+2
        if y<0.48 and doorExists(t.h,rear) then return rear end
        if doorExists(t.h,front) then return front end
    end
    return nil
end
-- RTZ ownership is a mod-managed access registry, NOT game save ownership.
-- The 16-byte entity handle is suitable only for live session records. On
-- supported runtimes, manual registration can additionally save model+plate.
local accessLive, accessSaved, accessConfigured = {},{},{}
local accessStoreKey="owned_vehicle_identities_v1"
local plateBuf=buffer.create(16)
local function modelKey(model)
    if type(model)=="string" and model:match("^0[xX]%x+$") then
        local digits=model:sub(3):upper():gsub("^0+","")
        if #digits<1 or #digits>16 then return nil end
        return "0x"..string.rep("0",16-#digits)..digits
    end
    -- Never round or stringify an imprecise 64-bit number.
    return nil
end
local function plateKey(plate)
    if type(plate)~="string" then return nil end
    plate=plate:match("^%s*(.-)%s*$"):upper()
    if #plate<1 or #plate>8 or plate:find("[%c]") then return nil end
    return plate
end
local function identity(model,plate)
    local m,p=modelKey(model),plateKey(plate)
    if m and p then return m.."|"..p end
end
local function vehicleIdentity(h)
    local model=modelKey(get("ENTITY::GET_ENTITY_MODEL","h->u64",h))
    if not model then return nil end
    buffer.fill(plateBuf,0,0)
    local count=get("VISE::_GET_VEHICLE_PLATE_TEXT","h,buf,i32->i32",h,plateBuf,16)
    if type(count)~="number" or count<1 or count>8 or count~=math.floor(count) then return nil end
    return identity(model,buffer.readstring(plateBuf,0,count))
end
for _,entry in ipairs(type(cfg.ownedVehicles)=="table" and cfg.ownedVehicles or {}) do
    if type(entry)=="table" then
        local id=identity(entry.model,entry.plate)
        if id then accessConfigured[id]=true else warnOnce("owned-config","Invalid ownedVehicles entry in config") end
    end
end
if cfg.persistentOwnership and vise.storage and type(vise.storage.get)=="function" then
    local ok,saved=pcall(vise.storage.get,accessStoreKey)
    if ok and type(saved)=="table" then
        local n=0
        for id,value in pairs(saved) do
            if type(id)=="string" and #id<=27 and value==true and id:match("^0x%x+|.+$") and n<128 then
                accessSaved[id]=true;n=n+1
            end
        end
    end
end
local function persistAccess()
    if not cfg.persistentOwnership or not vise.storage or type(vise.storage.set)~="function" then return false end
    local ok,result=pcall(vise.storage.set,accessStoreKey,accessSaved)
    return ok and result==true
end
local function hasVehicleAccess(h)
    if not cfg.ownershipRequired then return true end
    if accessLive[h] then return true end
    if next(accessConfigured) or next(accessSaved) then
        local id=vehicleIdentity(h)
        return id~=nil and (accessConfigured[id] or accessSaved[id])==true
    end
    return false
end
local function rememberAccess(h,reason)
    -- Bounded, live, generation-bearing handles only, never written to storage.
    local n=0
    for old in pairs(accessLive) do
        if not exists(old) then accessLive[old]=nil else n=n+1 end
    end
    if not accessLive[h] and n>=128 then return false end
    accessLive[h]=reason
    return true
end
local function toggleOwnership(h)
    local id=vehicleIdentity(h)
    if id and accessConfigured[id] then return "Owned in configuration" end
    if accessLive[h]=="owned" or (id and accessSaved[id]) then
        accessLive[h]=nil
        if id and accessSaved[id] then
            accessSaved[id]=nil
            if not persistAccess() then
                warnOnce("ownership-save-failed","Ownership save unavailable; removal applies to this session")
                return "Registration removed (session)"
            end
        end
        return "Vehicle registration removed"
    end
    if not rememberAccess(h,"owned") then return "Vehicle registry full" end
    if id then
        log("Registered model|plate: "..id)
        if cfg.persistentOwnership then
            local n=0;for _ in pairs(accessSaved) do n=n+1 end
            if n<128 then
                accessSaved[id]=true
                if persistAccess() then return "Vehicle registered" end
                accessSaved[id]=nil
            end
        end
    end
    return "Vehicle registered (session)"
end
-- Only known side windows, and only when the game reports them intact.
local function windowIndex(t,p)
    local h=t.h
    if t.part~=nil and t.part<4 then
        if doorExists(h,t.part) and get("VEHICLE::IS_VEHICLE_WINDOW_INTACT","h,i32->b",h,t.part)==true then
            return t.part
        end
        return nil
    end
    local pp=pos(p)
    local loc=pp and localPoint(h,pp)
    if not loc then return nil end
    local front=loc.x<=0 and 0 or 1
    local rear=front+2
    local candidates=loc.y>=0 and {front,rear} or {rear,front}
    for _,i in ipairs(candidates) do
        if doorExists(h,i) and get("VEHICLE::IS_VEHICLE_WINDOW_INTACT","h,i32->b",h,i)==true then return i end
    end
end
local seatNames = {[-1]="driver seat",[0]="front passenger seat",[1]="rear left seat",[2]="rear right seat"}
local custom = {}
local function add(rows,id,label,group,fn)
    rows[#rows+1] = {id=id,label=label,group=group,run=fn}
end
local function vehicleRows(t,p,access)
    local h, rows = t.h, {}
    if not access then
        if cfg.breakWindow then
            local index=windowIndex(t,p)
            if index~=nil then
                add(rows,"window:"..index,"Break window","WINDOW",function()
                    if hasVehicleAccess(h) or get("VEHICLE::IS_VEHICLE_WINDOW_INTACT","h,i32->b",h,index)~=true then return false end
                    return call("VEHICLE::SMASH_VEHICLE_WINDOW","h,i32->",h,index)
                end)
            end
        end
        if cfg.cloneKey and type(get("VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS","h->i32",h))=="number" then
            add(rows,"clonekey","Clone key","KEY",function()
                if hasVehicleAccess(h) then return false end
                -- Fictional RTZ-only key token. Do not touch inventory, native
                -- ownership flags, stored vehicles, or unverified key APIs.
                if not call("VEHICLE::SET_VEHICLE_DOORS_LOCKED","h,i32->",h,1) then return false end
                local lock=get("VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS","h->i32",h)
                if lock~=0 and lock~=1 then return false end
                return rememberAccess(h,"cloned")
            end)
        end
        return rows
    end
    local part=t.part
    local allParts=not cfg.partTargeting or t.source=="nearest"
    local max = get("VEHICLE::GET_VEHICLE_MAX_NUMBER_OF_PASSENGERS","h->i32",h)
    local lock = get("VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS","h->i32",h)
    -- Seat availability and lock status are checked again immediately before execution.
    if cfg.seats and type(max) == "number" and max >= 0 and inVehicle(p) == false and (lock == 0 or lock == 1) then
        for seat=-1,math.min(max-1,cfg.maxPassengerSeats-1) do
            if (allParts or (part~=nil and part<4 and seat==part-1)) and get("VEHICLE::IS_VEHICLE_SEAT_FREE","h,i32->b",h,seat) == true then
                local label = seatNames[seat] or ("passenger seat " .. tostring(seat+1))
                add(rows,"seat:"..seat,"Enter "..label,"SEAT",function()
                    if get("VEHICLE::IS_VEHICLE_SEAT_FREE","h,i32->b",h,seat) ~= true then return false end
                    return call("TASK::TASK_ENTER_VEHICLE","h,h,i32,i32,f32,i32->",p,h,10000,seat,1.0,0)
                end)
            end
        end
    end
    for _,door in ipairs(doors) do
        local idx,label = door[1],door[2]
        if cfg.doors and (allParts or part==idx) and get("VEHICLE::_DOES_VEHICLE_HAVE_DOOR","h,i32->b",h,idx) == true
            and get("VEHICLE::IS_VEHICLE_DOOR_DAMAGED","h,i32->b",h,idx) == false then
            local ratio = get("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO","h,i32->f32",h,idx)
            if type(ratio) == "number" then
                local opened = ratio > 0.08
                if opened or lock == 0 or lock == 1 then
                    add(rows, "door:"..idx, (opened and "Close " or "Open ")..label:lower(),"DOOR",function()
                        if opened then return call("VEHICLE::SET_VEHICLE_DOOR_SHUT","h,i32,b->",h,idx,false) end
                        return call("VEHICLE::SET_VEHICLE_DOOR_OPEN","h,i32,b,b->",h,idx,false,false)
                    end)
                end
            end
        end
    end
    if cfg.locks and type(lock)=="number" and (part==nil or allParts or (lock~=0 and lock~=1)) then
        local locked = lock ~= 0 and lock ~= 1
        add(rows,"lock",locked and "Unlock vehicle" or "Lock vehicle","CAR",function()
            return call("VEHICLE::SET_VEHICLE_DOORS_LOCKED","h,i32->",h,locked and 1 or 2)
        end)
    end
    if cfg.engine and (part==nil or allParts) then
        local running = get("VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING","h->b",h)
        if type(running)=="boolean" then
            add(rows,"engine",running and "Stop engine" or "Start engine","CAR",function()
                return call("VEHICLE::SET_VEHICLE_ENGINE_ON","h,b,b,b->",h,not running,true,false)
            end)
        end
    end
    if cfg.repair and (part==nil or allParts) then
        add(rows,"repair","Repair vehicle","CAR",function()
            return call("VEHICLE::SET_VEHICLE_FIXED","h->",h)
        end)
    end
    return rows
end
local function pedRows(t,p)
    local h,rows = t.h,{}
    add(rows,"ped:stop","Ask to stop (8 seconds)","PED",function()
        return call("TASK::TASK_STAND_STILL","h,i32->",h,8000)
    end)
    add(rows,"ped:come","Ask to come here","PED",function()
        return call("TASK::TASK_GO_TO_ENTITY","h,h,i32,f32,f32->",h,p,10000,1.5,1.0)
    end)
    add(rows,"ped:follow","Ask to follow (30 seconds)","PED",function()
        return call("TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY","h,h,v3,f32,i32,f32,b,b,b,b,b->",
            h,p,0,-1.5,0,1.2,30000,2.0,false,false,false,false,false)
    end)
    add(rows,"ped:leave","Dismiss / walk away","PED",function()
        return call("TASK::TASK_WANDER_STANDARD","h,f32,i32->",h,1.0,0)
    end)
    return rows
end
local function hex(h)
    return (h:gsub(".",function(c) return string.format("%02x",string.byte(c)) end))
end
local function rowsFor(t,p)
    if t.kind=="ped" and not cfg.pedInteractions then return {} end
    local access=t.kind=="vehicle" and hasVehicleAccess(t.h)
    local rows = t.kind == "vehicle" and vehicleRows(t,p,access) or pedRows(t,p)
    if t.kind=="vehicle" and (not cfg.customVehicleActions or not access) then return rows end
    -- External mods may add event-driven rows without loading other resources.
    local ids = {}
    for id,o in pairs(custom) do
        if o.kind == t.kind and t.part==nil then ids[#ids+1]=id end
    end
    table.sort(ids)
    for _,id in ipairs(ids) do
        local o=custom[id]
        add(rows,"custom:"..id,o.label,"MOD",function()
            local n=vise.events.emit(o.event,{id=id,kind=t.kind,handle_hex=hex(t.h),
                player_hex=hex(p),distance=t.d})
            return type(n)=="number" and n>0
        end)
    end
    return rows
end

if vise.exports and vise.events then
    vise.exports.provide("rtz_target.register",function(o)
        if type(o)~="table" or type(o.id)~="string" or #o.id<1 or #o.id>64
            or not o.id:match("^[%w_.:-]+$") or type(o.label)~="string" or #o.label<1 or #o.label>42
            or o.label:find("%c") or (o.kind~="ped" and o.kind~="vehicle")
            or (o.kind=="ped" and not cfg.pedInteractions)
            or type(o.event)~="string" or #o.event<1 or #o.event>96 then return false end
        local count=0
        for _ in pairs(custom) do count=count+1 end
        if count>=32 and not custom[o.id] then return false end
        custom[o.id]={label=o.label,kind=o.kind,event=o.event}
        return true
    end)
    vise.exports.provide("rtz_target.unregister",function(id)
        if custom[id] then custom[id]=nil; return true end
        return false
    end)
end

-- VISE input supports keyboard/mouse buttons, not raw wheel events. The optional
-- VISE MNK wheel->D-pad feature is read via raw pad OR game control families.
-- Gameplay/native action masks are requested every active tick, leaving camera look intact.
-- Fast path: physical D-pad or ordinary wheel-mapped weapon actions. The
-- broader compatibility aliases are opt-in because their menu/interaction
-- modes can fight normal game camera behavior.
local upHashes={0xF78D7337}
local downHashes={0xD0842EDF}
local blockHashes={
    0x07CE1E61, -- attack: click selects, not fire
    0xB2F377E8, -- melee
    0xCEFD9220, -- enter vehicle
    0xD0842EDF,0xF78D7337, -- weapon cycle / wheel
    0x972F8D1E,0xAC4BD4F1, -- character / wheel menus
    0xF6BB7378,0x424BD2D2, -- default interact
}
if cfg.extendedInputBlock then
    upHashes={0x911CB09E,0x0DC15ADD,0x6319DB71,0x4CF871D0,0xF78D7337}
    downHashes={0x4403F97F,0xB1DA5574,0x05CA7C52,0x0F39B3D4,0x972F8D1E,0xD0842EDF}
    local extra={
        0x4CF871D0,0x0F39B3D4,0xE8342FF2,0x580C4473,0xD9D0E1C0,0x8FFC75D6,
        0xF84FA74F,0xE30CD707,0xDE794E3E,0xDB096B85,0x7DCA9C75,0xB73BCA77,
        0xF19BE385,0x9469BE68,0xF8982F00,0xFEFAB9B4,0x63A0D258,0x65D24C98,
        0x22E0F7E7,0x9785CE13,0x889A626F,0x7F8D09B8,0x9959A6F0
    }
    for _,h in ipairs(extra) do blockHashes[#blockHashes+1]=h end
    if vise.joaat then
        for _,name in ipairs({"INPUT_VEH_ATTACK","INPUT_VEH_AIM","INPUT_VEH_ACCELERATE","INPUT_VEH_BRAKE",
            "INPUT_GAME_MENU_UP","INPUT_GAME_MENU_DOWN","INPUT_FRONTEND_UP","INPUT_FRONTEND_DOWN",
            "INPUT_SCRIPT_PAD_UP","INPUT_SCRIPT_PAD_DOWN"}) do blockHashes[#blockHashes+1]=vise.joaat(name) end
    end
end
local aimMasks={0x07CE1E61,0xB2F377E8}
local function block(aimOnly)
    if not cfg.blockGame then return false end
    local all=true
    local masks=aimOnly and not cfg.extendedInputBlock and aimMasks or blockHashes
    for _,hash in ipairs(masks) do
        if not call("PAD::DISABLE_CONTROL_ACTION","i32,u32,b->",0,hash,true) then all=false end
    end
    return all
end
local function key(k) return vise.input.is_down(k) end
local function edge(k) return vise.input.just_pressed(k) end
local function dpad(which, hashes)
    if not cfg.wheelViaDpad then return false end
    if vise.input.pad_is_down and vise.input.pad_is_down(which) then return true end
    for _,hash in ipairs(hashes) do
        if get("PAD::IS_CONTROL_PRESSED","i32,u32->b",0,hash)==true then return true end
    end
    return false
end

-- Script tick owns all game natives. HUD only draws a published snapshot.
local active, untilRelease, holdBlock = false,false,false
local target, selected, rows, stableAt = nil,1,{},0
local oldUp,oldDown = false,false
local clock, lastRefresh = 0,0
local nearestMode, nextFallback = false,0
local lastDiagnostic, diagnosticAt = "",0
local toast, toastUntil = nil,0
local snapshot = {active=false,options={},selected=1}
local publishedRows=nil
local cachedPlayer,cachedPosition,nextPlayerCheck=nil,nil,0
local function samplePlayer(fresh)
    if fresh or not cachedPlayer or clock>=nextPlayerCheck then
        local p=player()
        local pp=p and pos(p)
        if not pp or inVehicle(p)~=false then
            cachedPlayer,cachedPosition=nil,nil
        else
            cachedPlayer,cachedPosition=p,pp
        end
        nextPlayerCheck=clock+playerInterval
    end
    return cachedPlayer,cachedPosition
end
-- Optional native companion uses the public VISE event bridge rather than
-- simulating keypresses. It forwards only vertical wheel data during an
-- active target lease, and only while the game owns foreground focus.
local rawWheelReadyUntil,rawWheelPending,rawWheelRemainder = 0,0,0
local wheelLease, nextWheelLease, wheelLeaseStart = false,0,0
local wheelLogged=false
local wheelEvents=cfg.wheelBridge and vise.events and type(vise.events.on)=="function" and
    type(vise.events.emit)=="function"
if wheelEvents then
    vise.events.on("rtz.wheel.ready",function(ready)
        if ready==true and active and wheelLease then
            rawWheelReadyUntil=clock+0.8
            if not wheelLogged then log("Raw wheel bridge connected"); wheelLogged=true end
        else
            rawWheelReadyUntil=0; rawWheelPending=0; rawWheelRemainder=0
        end
    end)
    vise.events.on("rtz.wheel.delta",function(delta)
        if active and wheelLease and type(delta)=="number" and delta==delta and math.abs(delta)<=1440 then
            rawWheelReadyUntil=clock+0.8
            rawWheelPending=math.max(-1440,math.min(1440,rawWheelPending+delta))
        end
    end)
end
local function leaseWheel(on)
    if not wheelEvents then return end
    if on and not wheelLease then wheelLeaseStart=clock end
    if on~=wheelLease or (on and clock>=nextWheelLease) then
        wheelLease=on; nextWheelLease=clock+0.15
        vise.events.emit("rtz.wheel.capture",on)
    end
    if on and clock-wheelLeaseStart>=1.5 and rawWheelReadyUntil<=clock then
        warnOnce("wheel-no-reply","Raw wheel bridge not responding; verify rtz-wheel.asi is loaded; using keyboard/D-pad fallback")
    end
    if not on then rawWheelPending=0; rawWheelRemainder=0; rawWheelReadyUntil=0 end
end
local function setToast(s) toast=s; toastUntil=clock+cfg.toastSeconds; log(s) end
local function publish()
    local currentToast=clock<toastUntil and toast or nil
    -- Only materialize HUD rows when the menu changes. Nothing in the HUD
    -- reads the per-frame diagnostic state, so do not allocate it every tick.
    if publishedRows==rows and snapshot.active==active and snapshot.selected==selected
        and snapshot.toast==currentToast then return end
    local options=snapshot.options
    if publishedRows~=rows then
        options={}
        for i,r in ipairs(rows) do options[i]={label=r.label,group=r.group} end
        publishedRows=rows
    end
    snapshot={active=active,selected=selected,options=options,toast=currentToast}
end
local function close()
    leaseWheel(false)
    openCache={h=nil,time=-1,bones={}}
    active=false; target=nil; rows={}; selected=1; ray=nil; rayNext=0
    cachedPlayer,cachedPosition,nextPlayerCheck=nil,nil,0
    oldUp=false; oldDown=false; lastRefresh=0; nearestMode=false; nextFallback=0
    rayReason="Scanning ray"; fallbackReason="Nearby scan pending"; candidateCount=0
end
local function refresh(t,p)
    local id=rows[selected] and rows[selected].id
    rows=rowsFor(t,p)
    selected=1
    if id then
        for i,r in ipairs(rows) do if r.id==id then selected=i; break end end
    end
    lastRefresh=clock
end
local function advance(dir)
    if #rows>0 then selected=((selected-1+dir)%#rows)+1 end
end
local function verifyTarget(p, ppos)
    if not target or clock-stableAt<cfg.stabilize or clock-target.time>targetMaxAge(target) then return nil end
    if kind(target.h,p)~=target.kind then return nil end
    local current=pos(target.h)
    local limit=target.kind=="vehicle" and cfg.vehicleDistance or cfg.pedDistance
    if not current or distance(ppos,target.point)>limit or distance(ppos,current)>limit+3.0 then return nil end
    local verified,done
    if target.source=="ray" then
        ray=beginRay(clock,p,true)
        if ray then verified,done=pollRay(clock,p,ppos) end
    else
        verified=nearbyTarget(clock,p,ppos,target.source=="nearest")
        done=true
    end
    if not done or not verified or verified.h~=target.h or verified.kind~=target.kind then
        ray=nil; target=nil; rows={}; selected=1; setToast("Aim at the target again"); return nil
    end
    if verified.source=="screen" then verified.view=readCamera() end
    openCache={h=nil,time=-1,bones={}}
    verified.part=classifyPart(verified)
    return verified
end
local function registerTarget(p,pp)
    if not cfg.manualRegistration or not cfg.ownershipRequired or not target or target.kind~="vehicle"
        or target.source=="nearest" then return end
    local verified=verifyTarget(p,pp)
    if not verified then return end
    local ok=toggleOwnership(verified.h)
    setToast(ok);target=verified;refresh(target,p);stableAt=clock
end
local function choose(p, ppos)
    local entry=rows[selected]
    if not entry then return end
    local verified=verifyTarget(p,ppos)
    if not verified then return end
    if verified.part~=target.part then target=verified; refresh(target,p); stableAt=clock; return end
    target=verified
    -- Re-read state; if a row changed its meaning during selection, do not execute it.
    local fresh=rowsFor(target,p)
    for _,r in ipairs(fresh) do
        if r.id==entry.id and r.label==entry.label then
            local ok=r.run()
            if ok then setToast("Requested: "..r.label) else setToast("Action unavailable: "..r.label) end
            if cfg.logActions then log((ok and "dispatched " or "rejected ")..r.id) end
            holdBlock=true; untilRelease=true; close()
            return
        end
    end
    setToast("Target changed — select again")
    refresh(target,p)
end

vise.on_tick(function(dt)
    clock=clock+math.max(0,math.min(type(dt)=="number" and dt or 0.016,0.25))
    local held=key(cfg.activation)
    -- An inactive script does not query any game natives or build HUD tables.
    if not held and not active and not holdBlock then
        untilRelease=false
        publish(); return
    end
    if not vise.native.available() or not vise.ui.available() then
        if held then warnOnce("runtime","native or HUD bridge unavailable; no actions will run") end
        close(); holdBlock=false; publish(); return
    end
    if not held then
        untilRelease=false
        if active then close(); holdBlock=true end
    end
    if holdBlock then
        if key("LMB") or key(cfg.cancel) or key(cfg.selectKey) or key(cfg.previous) or key(cfg.next)
            or (cfg.wheelViaDpad and (dpad("DPAD_UP",upHashes) or dpad("DPAD_DOWN",downHashes))) then
            block()
        else holdBlock=false end
    end
    if held and untilRelease then
        -- A canceled/selected session owns its activation chord until ALT is
        -- released; repeated clicks cannot reopen or dispatch another action.
        block()
        publish(); return
    end
    if not held then publish(); return end
    if not active then
        if key("LMB") or key(cfg.cancel) or key(cfg.selectKey) then untilRelease=true; publish(); return end
        active=true; stableAt=clock
    end
    if edge("ESC") or edge(cfg.cancel) or edge("F4") or edge("INSERT") then
        block(); close(); untilRelease=true; holdBlock=true; publish(); return
    end
    local p,pp=samplePlayer(false)
    if not pp then close(); untilRelease=true; publish(); return end
    -- Sample virtual D-pad before masking gameplay so the MNK mapping is observable.
    local up,down=false,false
    if #rows>1 and rawWheelReadyUntil<=clock then
        up,down=dpad("DPAD_UP",upHashes),dpad("DPAD_DOWN",downHashes)
    end
    local blocked=block(#rows==0)
    if edge(cfg.manualNearestKey) then
        nearestMode=not nearestMode; ray=nil; rayNext=0; nextFallback=0
        target=nil; rows={}; selected=1; stableAt=clock
        log("Detection mode: "..(nearestMode and "explicit nearest (not aim-based)" or (cfg.fallback and "ray + screen fallback" or "ray only")))
    end
    local t,finished
    -- A blank eye does not need camera natives every frame. pollRay
    -- samples the rendered view when starting and completing an async ray.
    -- A visible target retains the immediate view-drift safety check.
    local view=not nearestMode and target and target.view and readCamera() or nil
    if not nearestMode and target and target.view and not viewMatches(target.view,view) then
        target=nil; rows={}; selected=1; stableAt=clock
    end
    if nearestMode then
        if clock>=nextFallback then
            t=nearbyTarget(clock,p,pp,true); finished=true; nextFallback=clock+manualScanInterval
        end
    else
        t,finished=pollRay(clock,p,pp,view)
        -- A successful ray leaves the optional fallback timer untouched.
        if not t and finished then
            local moved=rayReason=="Camera moved during ray"
            if not moved then rayNext=math.max(rayNext,clock+idleRayInterval) end
            -- Expensive nearby list/pool searches are strictly opt-in and
            -- only run after a completed, unsuccessful ray (never in flight).
            if cfg.fallback and not moved and clock>=nextFallback then
                view=view or readCamera()
                if view then
                    t=nearbyTarget(clock,p,pp,false)
                    if t then t.view=view end
                    nextFallback=clock+fallbackInterval
                end
            elseif target and target.source=="screen" and clock-target.time<=targetMaxAge(target) then
                finished=false
            end
        end
    end
    if finished then
        if t then
            t.part=classifyPart(t)
            if not target or target.h~=t.h or target.kind~=t.kind or target.part~=t.part then
                target=t; rows={}; selected=1; stableAt=clock; refresh(t,p)
            else
                target=t
                if clock-lastRefresh>=menuRefreshInterval then refresh(t,p) end
            end
        else
            target=nil; rows={}; selected=1
        end
    elseif target and clock-target.time>targetMaxAge(target) then target=nil; rows={}; selected=1 end
    leaseWheel(active and #rows>0)
    if edge(cfg.previous) then advance(-1) end
    if edge(cfg.next) then advance(1) end
    if wheelLease and rawWheelReadyUntil>clock then
        -- The raw bridge is authoritative while connected: don't also advance
        -- for corresponding D-pad or game-action pulses (double scroll).
        rawWheelRemainder=rawWheelRemainder+rawWheelPending
        rawWheelPending=0
        local steps=math.floor(math.abs(rawWheelRemainder)/120)
        if steps>0 then
            local direction=rawWheelRemainder>0 and -1 or 1
            rawWheelRemainder=rawWheelRemainder+direction*steps*120
            advance(direction*math.min(steps,12))
        end
    else
        rawWheelPending=0; rawWheelRemainder=0
        if up and not oldUp then advance(-1) end
        if down and not oldDown then advance(1) end
    end
    oldUp,oldDown=up,down
    local registering=cfg.manualRegistration and edge(cfg.registerKey)
    local selecting=not registering and (edge(cfg.selectKey) or (cfg.mouseSelect and blocked and edge("LMB")))
    if target and (registering or selecting) then
        -- Recheck live player state immediately before any game action.
        local freshP,freshPos=samplePlayer(true)
        if not freshPos or freshP~=p then
            close(); untilRelease=true; publish(); return
        end
        if registering then registerTarget(freshP,freshPos) else choose(freshP,freshPos) end
    end
    if cfg.diagnosticLogs and clock>=diagnosticAt then
        local summary=string.format("Detection: %s; %s; nearby candidates=%d; target=%s; rows=%d",
            rayReason,fallbackReason,candidateCount,target and (target.kind.."/"..target.source) or "none",#rows)
        if summary~=lastDiagnostic then log(summary);lastDiagnostic=summary end
        diagnosticAt=clock+1.5
    end
    publish()
end)

local ui=vise.ui
local cyan={0.10,0.86,0.96,1}
local dim={0.48,0.58,0.65,1}
local white={0.94,0.97,0.99,1}
local function text(x,y,s,c)
    ui.draw_text(x,y,s,c[1],c[2],c[3],c[4])
end
local function box(x,y,w,h,r,g,b,a,round)
    ui.draw_rect(x,y,w,h,r,g,b,a,round or 0)
end
ui.on_hud(function()
    local s=snapshot
    if not s.active and not s.toast then return end
    local w,h=ui.viewport_size()
    if w<400 or h<300 then return end
    -- Confirmation is bottom-center, not in the player's sightline. It
    -- describes the dispatched request; native success is not proof that an
    -- animated task has completed.
    if s.toast then
        local tw=math.min(w-32,350)
        local tx,ty=(w-tw)/2,h-34-cfg.toastMargin
        box(tx,ty,tw,34,0.035,0.055,0.07,0.94,5)
        box(tx,ty,3,34,0.10,0.86,0.96,1)
        if ui.push_clip_rect and ui.pop_clip_rect then
            ui.push_clip_rect(tx+9,ty,tw-18,34)
            text(tx+12,ty+9,s.toast,white)
            ui.pop_clip_rect()
        else
            text(tx+12,ty+9,s.toast,white)
        end
    end
    if not s.active then return end
    local cx,cy=w/2,h/2
    -- Unobtrusive original targeting glyph; cyan only when actions are available.
    local r=8
    local c=#s.options>0 and cyan or dim
    ui.draw_line(cx-r,cy,cx,cy-r,c[1],c[2],c[3],0.95,2)
    ui.draw_line(cx,cy-r,cx+r,cy,c[1],c[2],c[3],0.95,2)
    ui.draw_line(cx+r,cy,cx,cy+r,c[1],c[2],c[3],0.95,2)
    ui.draw_line(cx,cy+r,cx-r,cy,c[1],c[2],c[3],0.95,2)
    box(cx-1,cy-1,2,2,c[1],c[2],c[3],1)
    -- No heading, debug readout, helper text or empty menu. The only text in
    -- the context menu consists of actual available interaction actions.
    if #s.options==0 then return end
    local ww=math.min(268,w*0.43)
    local x=math.min(cx+22,w-ww-12)
    local rowH=30
    local maxRows=math.max(1,math.min(cfg.visibleRows,math.floor((h-60)/rowH)))
    local count=math.min(#s.options,maxRows)
    local first=math.max(1,math.min(s.selected-math.floor(maxRows/2),#s.options-count+1))
    local panelH=12+count*rowH
    local y=math.max(12,math.min(cy-rowH/2,h-panelH-12))
    box(x,y,ww,panelH,0.027,0.038,0.052,0.90,5)
    for slot=1,count do
        local i=first+slot-1
        local o=s.options[i]
        local yy=y+6+(slot-1)*rowH
        if i==s.selected then
            box(x+5,yy,ww-10,rowH-3,0.055,0.21,0.25,0.98,3)
            box(x+5,yy,3,rowH-3,0.10,0.86,0.96,1,1)
        end
        if ui.push_clip_rect and ui.pop_clip_rect then
            ui.push_clip_rect(x+12,yy,ww-24,rowH-3)
            text(x+14,yy+7,o.label,i==s.selected and cyan or white)
            ui.pop_clip_rect()
        else
            text(x+14,yy+7,o.label,i==s.selected and cyan or white)
        end
    end
end)

if vise.on_unload then
    vise.on_unload(function() close(); snapshot={active=false}; log("unloaded") end)
end
log("v"..VERSION.." loaded | vehicle access rules | actions-only HUD | ped interactions "..(cfg.pedInteractions and "enabled" or "disabled").." | ray-first performance mode | automatic fallback "..(cfg.fallback and "enabled" or "disabled").." | raw wheel bridge optional")
