-- Onboard UI Rework 1.2.3
-- Multiverse 5.5.1 / Hyperspace 1.23.2
-- Hover for side-panel details. Left click purchases; right click refunds.
-- Aether Tech, large resource icons, dependencies and global Undo.
-- Free [X] conversions use their own button; reservations last until ACCEPT.
-- Full Crew Lab: facility, species, primary, secondary and transformation research.
-- Mission Report: native ship/crew sprites and persistent unread records.
-- The original MV events are not replaced.

local TAB_INTERNAL = "oui_internal"
local TAB_LAB = "oui_lab"
local TAB_REPORT = "oui_rep"

-- PLATFORM / LOCALIZED WINDOW ALIGNMENT (Hyperspace 1.23.2).
-- The native TabbedWindow draws the background at its own position.
-- Its post-render callback returns to absolute logical coordinates, and
-- its native origin is not exposed to Lua in 1.23.2.
-- Offsets are in FTL logical units, not device/screen pixels.
-- The iPad game running on Android has a left-anchored upgrade window.
-- Its profile is independent of desktop language offsets.
-- For another port or translation, edit the appropriate profile below.
-- Full locale codes take precedence over their base language codes.
local LOCALE_LAYOUT = {
    mode = "auto", -- "auto", "desktop", or "mobile" (manual override).
    offsets = {
        en = {x=0, y=0},
        es = {x=-40, y=0},
        spanish = {x=-40, y=0},
    },
    mobileOffsets = {
        -- Calibrated against the iPad-binary Android 1.23.2 screenshot.
        -- The mobile menu is already left-anchored; do not stack desktop
        -- localization offsets on top of its own anchor.
        default = {x=-292, y=0},
        -- Example: ["es-es"] = {x=-292, y=0},
    },
    -- The tested mobile build renders its own native Undo even with
    -- hasUndo=false. Use that visible button, not a second drawn one.
    -- Set false if a future port stops providing the native button.
    mobileNativeUndo = true,
    x=0, y=0,
}
function LOCALE_LAYOUT.detect()
    if LOCALE_LAYOUT.mode=="mobile" or LOCALE_LAYOUT.mode=="desktop" then
        return LOCALE_LAYOUT.mode,"manual override"
    end
    -- The port may expose a platform in its build identifier. Do not
    -- interpret architecture alone (desktop macOS also uses arm64).
    local ok,version=pcall(function() return tostring(Hyperspace.version) end)
    local build=ok and version or ""
    local idOk,identifier=pcall(function()
        return Hyperspace.version:toIdentifierString()
    end)
    if idOk and type(identifier)=="string" then build=build.." "..identifier end
    build=build:lower()
    if build:find("%f[%a]android%f[%A]") or build:find("%f[%a]ios%f[%A]")
        or build:find("%f[%a]ipad%f[%A]") then
        return "mobile","Hyperspace build identifier"
    end
    -- Native Android uses the POSIX Lua build. A Windows copy running
    -- under Wine/Winlator must retain the desktop layout.
    local windows=type(package)=="table" and type(package.config)=="string"
        and package.config:sub(1,1)=="\\"
    if windows or build:find("%f[%a]windows%f[%A]") then
        return "desktop","Windows game binary"
    end
    -- A native Android process exposes these standard platform markers.
    -- Use pcall because a port can omit or restrict the Lua os library.
    local envOK,android=pcall(function()
        local root=os.getenv("ANDROID_ROOT")
        local data=os.getenv("ANDROID_DATA")
        return type(root)=="string" and root:sub(1,1)=="/"
            and type(data)=="string" and data:sub(1,1)=="/"
    end)
    if envOK and android then return "mobile","Android process" end
    if build:find("%f[%a]macos%f[%A]") or build:find("%f[%a]linux%f[%A]") then
        return "desktop","desktop build identifier"
    end
    -- The Android port runs the real iPad game. Its base game data has
    -- distinct iPad-only hangar and menu backgrounds. ImageExists is a
    -- read-only resource query; it does not load or draw either asset.
    -- Check both to avoid mistaking a single addon texture for the port.
    local function hasImage(path)
        local success,exists=pcall(function()
            return Hyperspace.Resources:ImageExists(path)
        end)
        if success and exists==true then return true end
        local prefixed,present=pcall(function()
            return Hyperspace.Resources:ImageExists("img/"..path)
        end)
        return prefixed and present==true
    end
    if hasImage("ipad/customizeUI/custom_background.png")
        and hasImage("ipad/main_menus/main_base2.png") then
        return "mobile","iPad game resources"
    end
    return "desktop","default"
end
function LOCALE_LAYOUT.refresh()
    -- Detect after the game has loaded its resource index, once per
    -- session. A failed optional probe never prevents desktop use.
    if not LOCALE_LAYOUT.profile then
        LOCALE_LAYOUT.profile,LOCALE_LAYOUT.reason=LOCALE_LAYOUT.detect()
    end
    local ok,language=pcall(function() return Hyperspace.Settings.language end)
    if not ok or type(language)~="string" then language="en" end
    language=language:lower():gsub("_","-")
    local base=language:match("^[^-]+")
    local mobile=LOCALE_LAYOUT.profile=="mobile"
    local profiles=mobile and LOCALE_LAYOUT.mobileOffsets or LOCALE_LAYOUT.offsets
    local offset=profiles[language] or profiles[base]
        or (mobile and profiles.default or profiles.en)
    LOCALE_LAYOUT.x,LOCALE_LAYOUT.y=offset.x,offset.y
    LOCALE_LAYOUT.language=base
    LOCALE_LAYOUT.useNativeUndo=mobile and LOCALE_LAYOUT.mobileNativeUndo
end
function LOCALE_LAYOUT.mouse()
    local mouse=Hyperspace.Mouse.position
    -- Use the inverse of the render translation for all hover and click tests.
    return {x=mouse.x-LOCALE_LAYOUT.x,y=mouse.y-LOCALE_LAYOUT.y}
end

-- CATALOG: MV 5.5.1 data (events_special_storage.xml,
-- hyperspace.xml and mv_scripts/value-trackers.lua).
-- system: FTL system ID; kind: special requirement (reactor or artillery).
-- cost: scrap, fuel, missiles, drones (drone parts).
-- max: augment copy limit; required/maximumSystem: system level limits.
-- Multiverse implements the effects; this script does not duplicate them.
local function entry(id,name,system,systemName,required,max,scrap,fuel,missiles,drones,effect,extra)
    local u = {id=id,name=name,system=system,systemName=systemName,
        required=required,max=max,cost={scrap=scrap,fuel=fuel,missiles=missiles,drones=drones},
        effect=effect}
    if extra then for key,value in pairs(extra) do u[key]=value end end
    return u
end

-- Single catalog: upgrade data is independent of the UI.
local UPGRADES = {
    -- Aether: the five real MV augments. List these first so UNDO
    -- removes dependent upgrades before their prerequisites.
    entry("UPG_AETHER_ENGINES","Aether Overdrive",1,"Engines",0,1,40,7,0,1,
        {"Maximizes FTL recharge rate."},
        {kind="aether",category="aether",prereqAug="UPG_ENGINES_PERFORMANCE",
         prereqCount=3,prereqName="Engine performance",prereqReason="NEED 3 ENGINE UPGRADES",
         refundReason="REFUND AETHER OVERDRIVE FIRST"}),
    entry("UPG_AETHER_PREIGNITER","Aether Overcharger",3,"Weapons",0,1,90,0,5,3,
        {"Weapons charge to full on jump.","Weapons and artillery suffer","30% reduced fire rate."},
        {kind="aether",category="aether",prereqAug="UPG_WEAPONS_PERFORMANCE",
         prereqCount=2,prereqName="Weapon performance",prereqReason="NEED 2 WEAPON UPGRADES",
         refundReason="REFUND AETHER OVERCHARGER FIRST"}),
    entry("UPG_AETHER_SHIELDS","Aether Shielding",0,"Shields",0,1,50,4,0,2,
        {"Adds 3 energy shield points.","Stacks with other energy shields."},
        {kind="aether",category="aether",prereqAug="UPG_SHIELDS_PERFORMANCE",
         prereqCount=3,prereqName="Shield performance",prereqReason="NEED 3 SHIELD UPGRADES",
         refundReason="REFUND AETHER SHIELDING FIRST"}),
    entry("UPG_AETHER_SCANNERS","Anomaly Detector",7,"Sensors",3,1,30,3,0,3,
        {"More info on adjacent beacons.","Detects space anomalies."},
        {kind="aether",category="aether"}),
    entry("UPG_AETHER_TRANSLATOR","Runic Translator",7,"Sensors",2,1,10,0,0,1,
        {"Partially translates ancient","runes."},
        {kind="aether",category="aether"}),
    -- One internal arm slot (LIST_UPG_ARMS), four options.
    -- Dismantling credits follow MV, rounded down.
    entry("UPG_ARM_SCRAP","Scrap Gatherer",nil,"Arms",0,1,50,0,0,0,
        {"Increases scrap gain by 10%."},
        {kind="arm",category="arms",salvage={scrap=25,fuel=0,missiles=0,drones=0}}),
    entry("UPG_ARM_MAGNETIC","Magnetic Arm",nil,"Arms",0,1,65,3,0,0,
        {"Allows safe salvage at","time-sensitive beacons and","an alternative low-risk option."},
        {kind="arm",category="arms",salvage={scrap=32,fuel=1,missiles=0,drones=0}}),
    entry("UPG_ARM_DRONES","Drone Recovery",nil,"Arms",0,1,50,0,0,3,
        {"Recover surviving combat and","defense drones on jump."},
        {kind="arm",category="arms",salvage={scrap=25,fuel=0,missiles=0,drones=1}}),
    entry("UPG_ARM_REPAIR","Repair Arm",nil,"Arms",0,1,35,0,0,1,
        {"Repairs hull when collecting","scrap; -10% scrap gain unless","hull is at full capacity."},
        {kind="arm",category="arms",salvage={scrap=17,fuel=0,missiles=0,drones=0},
         conflicts={"REPAIR_HULL"},conflictReason="BLOCKED: ASSIMILATIVE PLATING"}),
    entry("UPG_ENGINES_PERFORMANCE","Engine performance",1,"Engines",1,3,25,2,0,0,
        {"+30% FTL charge rate","per installed level."}),
    entry("UPG_ENGINES_JUMPER","Long Ranged Jump",1,"Engines",4,1,25,3,0,2,
        {"Jump to previously visited","beacons."},{freeCrew="unique_mafan"}),
    entry("UPG_PILOT_REPAIR","Logistical Assistant",6,"Piloting",3,1,25,0,0,2,
        {"Manual piloting repairs","are four times as fast."}),
    entry("UPG_PILOT_REROUTE","Expanded Circuitry",6,"Piloting",1,1,15,0,0,1,
        {"Bonus power from crew and","drones in piloting powers","the engines instead."}),
    entry("UPG_BATTERY_BOOSTER","Battery performance",12,"Battery",1,1,35,2,0,0,
        {"Backup Battery cooldown","is reduced by 80%."}),
    entry("UPG_BATTERY_GENERATOR","Emergency Generator",12,"Battery",2,1,55,7,0,0,
        {"Combat augments ignore their","power and fuel costs."}),
    entry("UPG_SHIELDS_PERFORMANCE","Shield performance",0,"Shields",1,3,40,3,0,0,
        {"+17% shield recharge rate","per installed level."}),
    entry("UPG_SHIELDS_STUN","Electrical insulation",0,"Shields",1,1,20,2,0,0,
        {"Allied crew in the shield","room are immune to stuns."}),
    entry("UPG_SHIELD_ION","Ion Field",0,"Shields",4,1,50,1,0,0,
        {"50% chance to ignore ion","damage to a system."},
        {conflicts={"SALT_ARMOR"},conflictReason="BLOCKED: SALT PLATING"}),
    -- This upgrade changes an actual system level, not an augment.
    -- The MV event does not increment loc_internal_upgrades.
    entry("OUI_CLOAK_LEVEL3","Level 3 Cloaking",10,"Cloaking",2,1,65,3,0,1,
        {"Unlocks a third cloaking bar.","15-second cloak at full power."},
        {kind="systemLevel",targetLevel=3,reserveVar="oui_pending_cloak3",conflicts={"UPG_CLOAK_FIRE"},
         conflictReason="INCOMPATIBLE: SHADOW WEAPONRY",
         warning="Incompatible: Shadow Weaponry."}),
    entry("UPG_CLOAK_FIRE","Shadow Weaponry",10,"Cloaking",1,1,55,2,4,0,
        {"Firing weapons does not","shorten cloak duration."},
        {maximumSystem=2,conflictSystemUpgrade="OUI_CLOAK_LEVEL3",
         systemConflictReason="INCOMPATIBLE: LEVEL 3 CLOAKING",
         warning="Incompatible: Level 3 Cloaking."}),
    entry("UPG_DOOR_NOPHASE","Emancipation Grills",8,"Doors",1,1,35,2,0,1,
        {"Enemies cannot phase through","doors or use short-range","teleporters on your ship."}),
    entry("UPG_WEAPONS_PERFORMANCE","Weapon performance",3,"Weapons",5,2,50,0,7,0,
        {"+10% weapon and artillery","fire rate per installed level."}),
    entry("UPG_WEAPONS_REPLICATOR","Explosive Replicator",3,"Weapons",5,1,50,0,9,0,
        {"50% chance to save missile","ammo; stacks multiplicatively","with weapon replication."},
        {conflicts={"LOCKED_KERNEL_REPLICATOR"},conflictReason="BLOCKED: KERNEL GREENHOUSE"}),
    entry("UPG_ARTILLERY_TARGETING","Targeting Override",11,"Artillery",1,1,60,0,10,0,
        {"Manual artillery targeting","at +50% charge time."},{kind="artillery"}),
    entry("UPG_DRONE_SPEED","Drone Booster",4,"Drones",3,2,30,1,0,4,
        {"Crew drones: +40% movement,"," +25% damage, repair/firefighting,"," +15% crew healing per level."}),
    entry("UPG_HACK_JAMMER","FTL Jammer",15,"Hacking",1,1,30,0,0,1,
        {"Doubles enemy FTL charge","time."}),
    entry("UPG_HACK_STUN","Neural Disruptor",15,"Hacking",1,1,35,0,0,2,
        {"Crew in the hacked room","are stunned during the pulse."}),
    entry("UPG_TELEPORTER_HEAL","Reconstructive Teleporter",9,"Teleporter",2,1,60,3,0,0,
        {"Crew heal to full whenever","they teleport."},{maximumSystem=3}),
    entry("UPG_TELEPORTER_POWER","Self-Powered Teleporter",9,"Teleporter",3,1,40,0,0,3,
        {"Powers the teleporter at max","level while undamaged, freeing","reactor power."}),
    entry("UPG_MIND_BUFF","Cerebral Overcharge",14,"Mind Control",2,1,30,0,0,2,
        {"While MC is powered: allies","gain +15% repair and damage,","and +50% healing speed."}),
    entry("UPG_MIND_IMMUNITY","Tinfoil Array",14,"Mind Control",3,1,65,3,0,0,
        {"While MC is fully powered:","allies gain MC immunity and","adjacent room vision."}),
    entry("UPG_MIND_KILLSWITCH","Neural Killswitch",14,"Mind Control",1,1,50,0,0,2,
        {"Controlled enemies gain an","ability to take 45 damage once","during your control."}),
    entry("UPG_MEDBAY_NANO","Med-Bot Dispersal",5,"Medbay",1,1,50,0,0,3,
        {"Powered medbay heals crew","shipwide at 25% medbay speed."},
        {conflicts={"LOCKED_REGEN_GAS","PECULIAR_GAS"},conflictReason="BLOCKED: EXPEDITIVE GAS"}),
    entry("UPG_MEDBAY_SPEED","Medical Stimulants",5,"Medbay",1,1,25,2,0,0,
        {"Crew gain +25% movement","speed per powered medbay level."}),
    entry("UPG_MEDBAY_RESISTANCE","Safety Blankets",5,"Medbay",1,1,20,0,0,0,
        {"Crew in medbay ignore","fire and suffocation damage."}),
    entry("UPG_CLONEBAY_DNA","Backup DNA Banks",13,"Clone Bay",2,1,45,3,0,0,
        {"Crew in clone storage are","safe if the system is offline,","hacked or destroyed."}),
    entry("UPG_TECH_SEALANT","Breach Sealant",nil,"Reactor",10,1,30,3,0,0,
        {"Hull breaches repair","automatically."},{kind="reactor",
        conflicts={"LOCKED_SLUG_GEL","LOCKED_COAL_AUG","HEKTAR_GEL","PLEASURE_GEL",
            "LOCKED_REGEN_ARMOR","LOCKED_NANITE_GAS","STORY_TELLER"},
        conflictReason="EQUIVALENT TECH PRESENT"}),
    entry("UPG_TECH_EXTINGUISHERS","Fire Extinguishers",nil,"Reactor",10,1,45,5,2,0,
        {"Automatically fights fires","aboard the ship."},{kind="reactor",
        conflicts={"STORY_TELLER"},conflictReason="EQUIVALENT TECH PRESENT"}),
    entry("UPG_TECH_BYPASS","Hard-Light Bypass",nil,"Reactor",8,1,60,2,0,1,
        {"Teleports, bombs and mind","control bypass energy shields."},{kind="reactor"}),
    entry("UPG_TECH_SCRAMBLER","Defense Scrambler",nil,"Reactor",8,1,110,0,0,10,
        {"Disables enemy defense drones."},{kind="reactor"}),
    entry("UPG_TECH_LIFEFORM","Lifeform Scanner",nil,"Reactor",1,1,20,0,0,2,
        {"Enemy crew locations remain","visible without sensors."},{kind="reactor"}),
    entry("UPG_TECH_RESPIRATOR","Respirators",nil,"Reactor",1,1,60,0,0,0,
        {"Crew take half damage from","lack of oxygen."},{kind="reactor"}),
    -- Original standalone option: conversion only, not a paid purchase.
    entry("PAYLOAD_CREATOR","Payload Fabricator",nil,"Onboard",0,1,0,0,0,0,
        {"Fabricate Magnetic Payloads","for 15 scrap and 4 missiles","at empty beacons."},
        {kind="externalOnly",category="payload",noCounter=true})
}
-- Exact source IDs from the INSTALL_* events in MV 5.5.1. Do not convert
-- by display name or equivalent effect: these are distinct items.
local EXTERNAL_SOURCES={
    PAYLOAD_CREATOR="EX_PAYLOAD_CREATOR",
    UPG_TECH_SEALANT="EX_BREACH_SEALANT",
    UPG_TECH_EXTINGUISHERS="EX_FIRE_EXTINGUISHERS",
    UPG_TECH_BYPASS="EX_ZOLTAN_BYPASS",
    UPG_TECH_SCRAMBLER="EX_DEFENSE_SCRAMBLER",
    UPG_TECH_LIFEFORM="EX_LIFE_SCANNER",
    UPG_TECH_RESPIRATOR="EX_O2_MASKS",
    UPG_ENGINES_JUMPER="EX_FTL_JUMPER",
    UPG_ENGINES_PERFORMANCE="EX_FTL_BOOSTER",
    UPG_SHIELD_ION="EX_ION_ARMOR",
    UPG_SHIELDS_PERFORMANCE="EX_SHIELD_RECHARGE",
    UPG_WEAPONS_REPLICATOR="EX_EXPLOSIVE_REPLICATOR",
    UPG_WEAPONS_PERFORMANCE="EX_AUTO_COOLDOWN",
    UPG_ARTILLERY_TARGETING="EX_ARTILLERY_TARGETING",
    UPG_MIND_BUFF="EX_MIND_BUFF",
    UPG_MIND_IMMUNITY="EX_MIND_IMMUNITY",
    UPG_HACK_JAMMER="EX_FTL_JAMMER",
    UPG_HACK_STUN="EX_HACKING_STUN",
    UPG_BATTERY_BOOSTER="EX_BATTERY_BOOSTER",
    UPG_BATTERY_GENERATOR="EX_BATTERY_GENERATOR",
    UPG_PILOT_REROUTE="EX_PILOT_REROUTE",
    UPG_DRONE_SPEED="EX_DRONE_SPEED",
    UPG_TELEPORTER_HEAL="EX_TELEPORT_HEAL",
    UPG_CLOAK_FIRE="EX_CLOAK_FIRE",
    UPG_MEDBAY_NANO="EX_MEDBAY_NANO",
    UPG_MEDBAY_SPEED="EX_MEDBAY_SPEED",
    UPG_MEDBAY_RESISTANCE="EX_MEDBAY_RESISTANCE",
    UPG_CLONEBAY_DNA="EX_BACKUP_DNA",
}
for _,u in ipairs(UPGRADES) do u.external=EXTERNAL_SOURCES[u.id] end

-- Transactions from the current menu session; declared before Aether visibility.
local journal = {}

-- The physical ShipInfo map avoids function aliases: EX_PAYLOAD_CREATOR
-- implements PAYLOAD_CREATOR but is not an internal copy.
local function rawAugCount(id)
    local ok,n=pcall(function()
        local map=Hyperspace.Global:GetShipInfo(false).augList
        if not map:has_key(id) then return 0 end
        return map[id]
    end)
    if ok and type(n)=="number" then return n end
    return nil
end
local function actualAugLevel(ship,u)
    if u.kind=="externalOnly" then
        -- If the API cannot count exact copies, disable this special conversion:
        -- the external and internal effects cannot be distinguished safely.
        local hidden=rawAugCount("HIDDEN "..u.id)
        local visible=rawAugCount(u.id)
        if hidden==nil or visible==nil then return u.max end
        return hidden+visible
    end
    return ship:HasAugmentation(u.id)
end
-- The native inventory distinguishes installed equipment from cargo.
-- Count exact IDs; HasEquipment may also match lists/aliases.
local function countInVector(items,id)
    local n=0
    for i=0,items:size()-1 do
        if items[i]==id then n=n+1 end
    end
    return n
end
local function externalInventory(ship,id)
    local installed=rawAugCount(id)
    if installed==nil then
        local ok,n=pcall(function()
            return countInVector(ship:GetAugmentationList(),id)
        end)
        -- Do not match by effect if the API cannot return the item list.
        if not ok then return 0,0,false end
        installed=n
    end
    local cargoOK,cargo=pcall(function()
        return countInVector(Hyperspace.App.gui.equipScreen:GetCargoHold(),id)
    end)
    -- If cargo cannot be inspected, allow conversion only from a visible
    -- augment slot and never ask the engine to modify cargo.
    return installed,cargoOK and cargo or 0,cargoOK
end
local function reservedExternal(u)
    local record=journal[u.id]
    return record and record.externalCount or 0
end
local function externalAvailable(ship,u)
    if not u.external then return false end
    local installed,cargo=externalInventory(ship,u.external)
    return installed+cargo>reservedExternal(u)
end
local function payloadVisible(ship)
    local installed,cargo=externalInventory(ship,"EX_PAYLOAD_CREATOR")
    return installed+cargo>0 or journal.PAYLOAD_CREATOR~=nil or
        (rawAugCount("HIDDEN PAYLOAD_CREATOR") or 0)>0 or
        (rawAugCount("PAYLOAD_CREATOR") or 0)>0
end
-- Exact MV 5.5.1 BLUELIST_AETHER fallback. Prefer the engine's actual
-- blueprint list, including entries supplied by other addons.
local AETHER_FALLBACK={
    "ZENITH_1","LANCE_1","BOMB_CLUSTER","ANCIENT_LASER",
    "ANCIENT_LASER_2","ANCIENT_LASER_3","ANCIENT_MISSILES","ANCIENT_BOMB",
    "ANCIENT_MINELAUNCHER","ANCIENT_BEAM","ANCIENT_BEAM_2","ANCIENT_BEAM_3",
    "ANCIENT_HAVOC","ANCIENT_FOCUS","ANCIENT_FOCUS_2","ANCIENT_ION_1",
    "ANCIENT_ION_2","ANCIENT_STUN","ROYAL_LASER_3","ROYAL_BEAM_3",
    "ROYAL_HAVOC","ROYAL_FOCUS","ROYAL_MISSILES","ROYAL_BOMB",
    "ROYAL_ION_2","ANCIENT_COMBAT_LASER","ANCIENT_COMBAT_LASER_2","ANCIENT_COMBAT_MISSILE",
    "ANCIENT_COMBAT_ION","ANCIENT_DEFENSE_1","ROYAL_COMBAT_LASER_2","ROYAL_COMBAT_MISSILE",
    "ROYAL_COMBAT_ION","ROYAL_DEFENSE_1","MENDER","DIRECTOR",
    "ATOM_BOARDER","ATOM_DEFEND","MENDERR","ATOMR_BOARDER",
    "ATOMR_DEFEND","ROOMBA_BOARDER","ROOMBA_DEFEND","ANCIENT_COMBAT_EQUALIZER",
    "ANCIENT_COMBAT_ASB","WEAPON_PREIGNITE","ANCIENT_PREIGNITE","ANCIENT_REPLICATOR",
    "ANCIENT_PROTECTANT","ANCIENT_DNA","ANCIENT_SHIELD_PLAYER","ROYAL_SHIELD_PLAYER",
    "LOCKED_SYLVAN_SHIELD","SYLVAN_SHIELD_REWARD","LOCKED_SYLVAN_SHIELD_CONTINUITY","SYLVAN_SHIELD_PRIME",
    "LOCKED_ANCIENT_SHIELD","LOCKED_ROYAL_SHIELD","MULTIVERSE_DRIVE_GOOD","COMBAT_HAZARD",
}
local aetherBlueprints=nil
local function getAetherBlueprints()
    if aetherBlueprints then return aetherBlueprints end
    local ok,ids=pcall(function()
        local list=Hyperspace.Blueprints:GetBlueprintList("BLUELIST_AETHER")
        local result={}
        for i=0,list:size()-1 do result[#result+1]=list[i] end
        return result
    end)
    aetherBlueprints=ok and #ids>0 and ids or AETHER_FALLBACK
    return aetherBlueprints
end
local function hasAetherAccess(ship)
    -- HasEquipment(...,true) also checks cargo and hidden augments,
    -- matching the <checkCargo/> condition in the original MV events.
    if ship:HasEquipment("BLUELIST_AETHER",true)>0 then return true end
    for _,id in ipairs(getAetherBlueprints()) do
        if ship:HasEquipment(id,true)>0 then return true end
    end
    return false
end
local function aetherVisible(ship)
    if hasAetherAccess(ship) then return true end
    -- If enabling equipment is lost in another tab, allow refunds for
    -- this session but do not allow further purchases.
    for _,u in ipairs(UPGRADES) do
        if u.kind=="aether" and journal[u.id] then return true end
    end
    return false
end

-- Original MV 5.5.1 contextual menu order.
-- icon: system texture basename used by mv_scripts/core.lua.
-- Show only categories that contain upgrades and meet their visibility condition.
-- visibleWhen supports special categories (e.g. Aether) without changing
-- navigation or the transaction journal.
local CATEGORIES = {
    {key="arms",name="Arms",short="ARMS",kind="arm"},
    {key="tech",name="Onboard Tech",short="TECH",kind="reactor"},
    {key="aether",name="Aether Tech",short="AETH",kind="aether",visibleWhen=aetherVisible},
    {key="engines",name="Engines",short="ENG",system=1,icon="engines"},
    {key="shields",name="Shields",short="SHD",system=0,icon="shields"},
    {key="weapons",name="Weapons",short="WPN",system=3,icon="weapons"},
    {key="artillery",name="Artillery",short="ART",system=11,icon="artillery",kind="artillery"},
    {key="drones",name="Drone Control",short="DRN",system=4,icon="drones"},
    {key="cloaking",name="Cloaking",short="CLK",system=10,icon="cloaking"},
    {key="teleporter",name="Teleporter",short="TEL",system=9,icon="teleporter"},
    {key="clonebay",name="Clone Bay",short="CLN",system=13,icon="clonebay"},
    {key="medbay",name="Medbay",short="MED",system=5,icon="medbay"},
    {key="mind",name="Mind Control",short="MC",system=14,icon="mind"},
    {key="hacking",name="Hacking",short="HCK",system=15,icon="hacking"},
    {key="battery",name="Battery",short="BAT",system=12,icon="battery"},
    {key="piloting",name="Piloting",short="PLT",system=6,icon="pilot"},
    {key="doors",name="Door Control",short="DOR",system=8,icon="doors"},
    {key="payload",name="Payload Fabricator",short="PAY",visibleWhen=payloadVisible}
}
local byKey,bySystem={},{}
for _,cat in ipairs(CATEGORIES) do
    cat.items={}
    byKey[cat.key]=cat
    if cat.system then bySystem[cat.system]=cat end
end
for _,u in ipairs(UPGRADES) do
    local cat = u.category and byKey[u.category] or
        (u.kind=="reactor" and byKey.tech or bySystem[u.system])
    assert(cat, "Onboard UI: missing category for "..u.id)
    cat.items[#cat.items+1]=u
end

-- PUBLIC COMPATIBILITY API (v1)
-- Other mods should load their compatibility Lua AFTER this file, then call
-- functions in mods.onboard_ui for upgrades, research, Morph families/forms,
-- modules/modular families and equipment modes. The registration window closes at
-- the first ship-menu render so that live transactions cannot shift cards.
-- Each function returns true on success, or false and a readable error.
-- The compatibility guide uses fictional blueprint IDs.
-- The API adds menu entries only: define the actual systems, crew, hidden
-- augments, markers, external augments and their effects in your own mod.
-- Never use visible display names instead of exact blueprint IDs.
--
-- Example: in your own Lua file, after Onboard UI has loaded:
-- local api = mods and mods.onboard_ui
-- if not api or api.apiVersion ~= 1 then return end
-- local ok, err = api.registerSystem{
--     key="myaddon_system", name="Example System", short="EXS", system="myaddon_system",
--     iconPath="icons/s_myaddon_system_overlay.png",
--     items={{id="MYADDON_INTERNAL_A", name="Example Upgrade", required=2,
--         max=1, cost={scrap=30, fuel=2}, effect={"Describe the actual effect."}}}
-- }
-- if not ok then log(err) end
-- Replace the example system name, augment, icon and costs with your own.
-- To append to an existing system, use api.registerUpgrade("engines", item).
local EXT={api={apiVersion=1},ids={},closed=false}
for _,u in ipairs(UPGRADES) do EXT.ids[u.id]="upgrade" end

do
    -- Shared registration validation. Validate the entire request before
    -- publishing any entries, and copy input data to avoid later mutation.
    function EXT.check(ok,message)
        if not ok then error(message,0) end
    end
    function EXT.text(value,field)
        EXT.check(type(value)=="string" and value:match("%S"),field.." must be a non-empty string")
        return value
    end
    function EXT.id(value,field)
        EXT.text(value,field)
        EXT.check(value:match("^[%w_%.%-]+$"),field.." must be an exact blueprint ID or key (no HIDDEN prefix)")
        return value
    end
    function EXT.integer(value,min,max,field)
        EXT.check(type(value)=="number" and value==math.floor(value) and value>=min and value<=max,
            field.." must be an integer from "..min.." to "..max)
        return value
    end
    function EXT.sequence(value,field,min,max)
        EXT.check(type(value)=="table",field.." must be an array")
        local n=#value
        EXT.check(n>=min and n<=max,field.." must contain "..min.." to "..max.." entries")
        local count=0
        for k in pairs(value) do
            EXT.check(type(k)=="number" and k==math.floor(k) and k>=1 and k<=n,field.." must be a dense array")
            count=count+1
        end
        EXT.check(count==n,field.." must be a dense array")
        return value
    end
    function EXT.copyStrings(value,field,min,max,ids)
        local result={}
        for i,v in ipairs(EXT.sequence(value,field,min,max)) do
            result[i]=ids and EXT.id(v,field) or EXT.text(v,field)
        end
        return result
    end
    function EXT.cost(value,research)
        EXT.check(type(value)=="table","cost must be a table")
        local result,types,last={},0,0
        for _,k in ipairs({"scrap","fuel","missiles","drones"}) do
            result[k]=EXT.integer(value[k]==nil and 0 or value[k],0,999,"cost."..k)
            if result[k]>0 then types=types+1; last=result[k] end
        end
        for k in pairs(value) do EXT.check(result[k]~=nil,"unknown cost resource: "..tostring(k)) end
        EXT.check(not research or types<=3,"research supports at most three resource types per card")
        EXT.check(not ((research and types==3) or (not research and types==4)) or last<=99,
            "the last amount must be <= 99 when all available price slots are used")
        return result
    end
    function EXT.claim(id,role,pending)
        EXT.check(not EXT.ids[id] and not pending[id],"duplicate upgrade/marker ID: "..id)
        pending[id]=role
    end
    function EXT.publish(pending)
        for id,role in pairs(pending) do EXT.ids[id]=role end
    end
    function EXT.wrap(fn)
        return function(...)
            if EXT.closed then return false,"Registration is closed; load compatibility scripts before opening the ship menu." end
            local ok,message=pcall(fn,...)
            if not ok then return false,"Onboard UI: "..tostring(message) end
            return true
        end
    end
    local function newUpgrade(cat,spec,pending)
        EXT.check(type(spec)=="table","upgrade must be a table")
        EXT.check(spec.kind==nil or spec.kind=="augment" or spec.kind==cat.kind,
            "custom entries must be ordinary augment-backed upgrades")
        EXT.check(cat.kind=="reactor" or (cat.system~=nil and not cat.kind),
            "only ordinary system categories and tech support registerUpgrade")
        local id=EXT.id(spec.id,"upgrade.id")
        EXT.claim(id,"upgrade",pending)
        local name=EXT.text(spec.name,"upgrade.name")
        local cost=EXT.cost(spec.cost,false)
        local required=EXT.integer(spec.required==nil and 1 or spec.required,1,999,"upgrade.required")
        local max=EXT.integer(spec.max==nil and 1 or spec.max,1,3,"upgrade.max")
        local effect=EXT.copyStrings(spec.effect,"upgrade.effect",1,6,false)
        local options={category=cat.key,kind=cat.kind}
        if spec.maximumSystem~=nil then
            EXT.check(cat.system~=nil,"maximumSystem is only valid for a system upgrade")
            options.maximumSystem=EXT.integer(spec.maximumSystem,required,999,"upgrade.maximumSystem")
        end
        if spec.external~=nil then
            options.external=EXT.id(spec.external,"upgrade.external")
            EXT.check(options.external~=id,"external source cannot equal internal augment")
        end
        if spec.conflicts~=nil then
            options.conflicts=EXT.copyStrings(spec.conflicts,"upgrade.conflicts",1,64,true)
            options.conflictReason=EXT.text(spec.conflictReason or "INCOMPATIBLE AUGMENT PRESENT","upgrade.conflictReason")
        end
        if spec.warning~=nil then options.warning=EXT.text(spec.warning,"upgrade.warning") end
        return entry(id,name,cat.system,cat.kind=="reactor" and "Reactor" or cat.name,
            required,max,cost.scrap,cost.fuel,cost.missiles,cost.drones,effect,options)
    end
    local function appendUpgrade(cat,u)
        cat.items[#cat.items+1]=u
        UPGRADES[#UPGRADES+1]=u
    end

    -- Register a category for an actual custom Hyperspace system. The
    -- Use the canonical system name for load-order-independent ID resolution,
    -- or pass the numeric ID used by ShipManager:HasSystem(id).
    -- icon is the basename of img/icons/s_<icon>_overlay.png; iconPath may
    -- instead specify a complete resource path relative to img/.
    EXT.api.registerSystem=EXT.wrap(function(spec)
        EXT.check(type(spec)=="table","system definition must be a table")
        local key=EXT.id(spec.key,"system.key")
        local system=spec.system
        local systemName
        if type(system)=="string" then
            systemName=EXT.id(system,"system.system")
            local ok,id=pcall(function() return Hyperspace.ShipSystem.NameToSystemId(systemName) end)
            EXT.check(ok and type(id)=="number" and id>=0,"unknown system name: "..systemName)
            local reverseOK,name=pcall(function() return Hyperspace.ShipSystem.SystemIdToName(id) end)
            EXT.check(not reverseOK or name==systemName,"unknown or non-canonical system name: "..systemName)
            system=id
        end
        system=EXT.integer(system,0,65535,"system.system")
        EXT.check(not byKey[key],"duplicate category key: "..key)
        EXT.check(not bySystem[system],"system already has a category; use registerUpgrade")
        local cat={key=key,system=system,name=EXT.text(spec.name,"system.name"),
            short=EXT.text(spec.short,"system.short"),items={}}
        EXT.check(#cat.short<=4,"system.short must contain at most four characters")
        cat.icon=systemName
        if spec.icon~=nil then cat.icon=EXT.id(spec.icon,"system.icon") end
        if spec.iconPath~=nil then cat.iconPath=EXT.text(spec.iconPath,"system.iconPath") end
        local pending,items={},{}
        for _,def in ipairs(EXT.sequence(spec.items,"system.items",1,8)) do
            items[#items+1]=newUpgrade(cat,def,pending)
        end
        CATEGORIES[#CATEGORIES+1]=cat
        byKey[key]=cat
        bySystem[system]=cat
        for _,u in ipairs(items) do appendUpgrade(cat,u) end
        EXT.publish(pending)
    end)

    -- Append a normal augment-backed upgrade to an existing system or tech
    -- category. The limit of eight cards keeps the existing window layout.
    -- Example: api.registerUpgrade("engines", {id=..., name=..., ...}).
    EXT.api.registerUpgrade=EXT.wrap(function(key,spec)
        local cat=byKey[EXT.id(key,"category key")]
        EXT.check(cat~=nil,"unknown internal category: "..key)
        EXT.check(#cat.items<8,"category already has eight cards")
        local pending={}
        local u=newUpgrade(cat,spec,pending)
        appendUpgrade(cat,u)
        EXT.publish(pending)
    end)
end

local function visibleCategories(ship)
    local visible={}
    for _,cat in ipairs(CATEGORIES) do
        local unlocked
        if cat.visibleWhen then
            unlocked=cat.visibleWhen(ship)
        elseif cat.kind=="artillery" then
            unlocked=ship.artillerySystems:size()>0
        elseif cat.system then
            unlocked=ship:HasSystem(cat.system)
        else
            unlocked=true
        end
        if unlocked and #cat.items>0 then visible[#visible+1]=cat end
    end
    return visible
end
local function findCategory(visible,key)
    for _,cat in ipairs(visible) do
        if cat.key==key then return cat end
    end
end

-- Temporary state. Each record describes ONLY purchases in this menu session.
-- Previously installed upgrades from earlier sessions are never included.
local currentTab = nil
local sessionOpen = false
local closeRequested = false
local tabRendered = false
local closeTicks = 0
local lastHoverKey = nil
local selectedCategory = "tech"
local categoryOffset = 0
-- Track only dismantling of an existing permanent arm in THIS session.
-- Do not change loc_internal_upgrades, matching MV dismantling behavior.
local removedArm = nil

-- FTL logical coordinates (1280 x 720).
-- 12 visible slots per full page; arrows are always present.
-- Auxiliary categories (ARMS, TECH) occupy the same slots.
local CATEGORY_SLOTS=12
local PREV_CATEGORY={x=350,y=170,w=25,h=34}
local NEXT_CATEGORY={x=875,y=170,w=25,h=34}
local function categoryArea(index)
    return {x=379+(index-1)*41,y=170,w=39,h=34}
end
local function maxOffset(visible)
    return math.max(0,math.floor((#visible-1)/CATEGORY_SLOTS)*CATEGORY_SLOTS)
end
local function clampOffset(visible)
    categoryOffset=math.max(0,math.min(categoryOffset,maxOffset(visible)))
end
local function pageForCategory(visible,key)
    for i,cat in ipairs(visible) do
        if cat.key==key then return math.floor((i-1)/CATEGORY_SLOTS)*CATEGORY_SLOTS end
    end
end
-- Shared circular page calculation; each tab keeps its own selection.
local function nextCategoryPage(visible,currentOffset,direction)
    local n=math.floor(maxOffset(visible)/CATEGORY_SLOTS)+1
    if n<=1 then return nil end
    local page=math.floor(currentOffset/CATEGORY_SLOTS)
    local nextOffset=((page+direction)%n)*CATEGORY_SLOTS
    return nextOffset,visible[nextOffset+1].key
end
local function changePage(visible,direction)
    local nextOffset,key=nextCategoryPage(visible,categoryOffset,direction)
    if nextOffset==nil then return false end
    categoryOffset,selectedCategory=nextOffset,key
    return true
end
local function dismantleArea(card)
    return {x=card.x+145,y=card.y+52,w=114,h=24}
end
-- Below the normal price row and to the right of the level indicators.
local function conversionArea(card)
    return {x=card.x+111,y=card.y+52,w=148,h=24}
end
local renderedConversionButtons={}
local function cardArea(index)
    return {x=350 + ((index-1)%2)*280,
        y=210 + math.floor((index-1)/2)*88, w=270, h=80}
end
local function inside(x, y, area)
    return x >= area.x and x < area.x + area.w
       and y >= area.y and y < area.y + area.h
end

local function diagnostic(value)
    local line = "[Onboard UI 1.2.3] " .. value
    if type(log) == "function" then log(line) else print(line) end
end
local function feedback(value, good)
    -- The card and detail panel states are sufficient for the player.
    -- Keep diagnostics in the log rather than at the bottom of the menu.
    diagnostic((good and "OK: " or "Blocked: ")..value)
end
-- Use existing FTL/Hyperspace sounds; no audio files are bundled.
-- ReactorButton uses upgradeSystem, downgradeSystem and powerUpFail.
-- MV and Hyperspace expose moreInfoOn (select_up1.wav).
-- Volume -1 uses the game's normal mix/settings.
local SOUND_BUY="upgradeSystem"
local SOUND_UNDO="downgradeSystem"
local SOUND_FAIL="powerUpFail"
local SOUND_HOVER="hoverBeep"
local SOUND_SELECT="moreInfoOn"
local warnedSounds={}
local function playNativeSound(name)
    local ok,err=pcall(function() Hyperspace.Sounds:PlaySoundMix(name,-1,false) end)
    if not ok and not warnedSounds[name] then
        warnedSounds[name]=true
        diagnostic("Sound unavailable: "..name.." ("..tostring(err)..")")
    end
end
local function hoverSound(key)
    if key~=lastHoverKey then
        lastHoverKey=key
        if key then playNativeSound(SOUND_HOVER) end
    end
end

-- Purchases modify real MV augments and ship resources.
-- Use the exact MV IDs and system levels. For artillery, check whether
-- any artillery system is at maximum level, as in loc_artillery_max_player.
-- For the reactor, use actual reactor power.
local function realSystemLevel(ship,id)
    if not ship:HasSystem(id) then return 0 end
    return ship:GetSystem(id).powerState.second
end
local function requirementStatus(ship,u,convert)
    if convert then
        -- MV's [X] conversion option is independent of the minimum purchase level.
        -- Check inventory, installed system and (separately)
        -- upgrade incompatibilities.
        if not externalAvailable(ship,u) then
            return false,"EXTERNAL AUGMENT REQUIRED","External augment required"
        end
        local present=not u.system or ship:HasSystem(u.system)
        if u.kind=="artillery" then present=ship.artillerySystems:size()>0 end
        return present,"SYSTEM NOT INSTALLED","External augment available"
    end
    if u.kind=="aether" then
        if not hasAetherAccess(ship) then
            return false,"REQUIRES AETHER TECHNOLOGY","Aether tech: not available"
        end
        if u.prereqAug then
            local n=ship:HasAugmentation(u.prereqAug)
            return n>=u.prereqCount,u.prereqReason,
                u.prereqName..": "..math.floor(n).." / "..u.prereqCount
        end
        -- Both scanning devices require the actual Sensors level.
    end
    if u.kind=="systemLevel" then
        local level=realSystemLevel(ship,u.system)
        if level>=u.targetLevel then return true,"FULLY INSTALLED",u.systemName..": Lv "..level end
        return level==u.required,"REQUIRES SYSTEM LV "..u.required,
            u.systemName..": Lv "..level.." (need "..u.required..")"
    end
    if u.kind=="externalOnly" then
        return false,"EXTERNAL AUGMENT ONLY","External augment only"
    end
    if u.kind=="arm" then
        return true,"AVAILABLE","Arm slot: one per ship"
    end
    if u.kind=="artillery" then
        local art=ship.artillerySystems
        local anyMax=false
        for i=0,art:size()-1 do
            local system=art[i]
            if system.powerState.second>=system.maxLevel then anyMax=true; break end
        end
        if art:size()==0 then return false,"SYSTEM NOT INSTALLED","Artillery: not installed" end
        return anyMax,"REQUIRES MAX ARTILLERY","Artillery: max level required"
    end
    local level
    if u.kind=="reactor" then
        level=Hyperspace.PowerManager.GetPowerManager(0).currentPower.second
    else
        level=realSystemLevel(ship,u.system)
    end
    local detail=string.format("%s: Lv %d / Lv %d",u.systemName,math.floor(level),u.required)
    if u.maximumSystem then
        detail=string.format("%s: Lv %d (need %d-%d)",u.systemName,math.floor(level),u.required,u.maximumSystem)
    end
    if level<=0 and u.kind~="reactor" then return false,"SYSTEM NOT INSTALLED",detail end
    if level<u.required then
        local reason=u.kind=="reactor" and "REQUIRES REACTOR LV " or "REQUIRES SYSTEM LV "
        return false,reason..u.required,detail
    end
    if u.maximumSystem and level>u.maximumSystem then
        return false,"INCOMPATIBLE SYSTEM LEVEL",detail
    end
    return true,"AVAILABLE",detail
end

-- checkCargo=true matches the checkCargo condition in MV's Onboard menu.
local function hasEquipment(ship,name)
    return ship:HasEquipment(name,true)>0
end
local function costFor(ship,u)
    -- Mafan's blue option requires Engines level 4 (checked separately).
    if u.freeCrew and hasEquipment(ship,u.freeCrew) then
        return {scrap=0,fuel=0,missiles=0,drones=0,free=true}
    end
    return u.cost
end
local function installedLevel(ship, upgrade)
    if upgrade.kind=="systemLevel" then
        -- Display the reservation as a new level, but do not change the native system
        -- until ACCEPT. Undo therefore never has to downgrade a native system.
        if realSystemLevel(ship,upgrade.system)>=upgrade.targetLevel then return 1 end
        local record=journal[upgrade.id]
        return record and record.count or 0
    end
    return actualAugLevel(ship,upgrade)+reservedExternal(upgrade)
end
local function provisionalCount(upgrade)
    local record = journal[upgrade.id]
    return record and record.count or 0
end
local function compatibleRecord(ship, upgrade)
    local record = journal[upgrade.id]
    if upgrade.kind=="systemLevel" then return true end -- only a resource reservation
    return not record or (not record.blocked and
        installedLevel(ship, upgrade) == record.base + record.count)
end
local function hasResources(ship,price)
    return ship.currentScrap>=price.scrap
        and ship.fuel_count>=price.fuel
        and ship:GetMissileCount()>=price.missiles
        and ship:GetDroneCount()>=price.drones
end
local function armOccupied(ship)
    for _,u in ipairs(byKey.arms.items) do
        if installedLevel(ship,u)>0 or hasEquipment(ship,u.id) then return true end
    end
    return false
end
local function isRemovedArm(u)
    return removedArm and removedArm.upgrade.id==u.id
end
-- Actual incompatibilities, separate from insufficient resources or system level.
-- Use the same criteria to block purchases and color their indicators.
local function incompatibilityReason(ship,u,ignoreLaterExternal)
    if u.kind=="arm" and installedLevel(ship,u)==0 and armOccupied(ship) then
        return "ARM SLOT OCCUPIED"
    end
    if u.conflicts then
        for _,id in ipairs(u.conflicts) do
            local pending=journal[id]
            if hasEquipment(ship,id) or (not ignoreLaterExternal and pending and (pending.externalCount or 0)>0) then
                return u.conflictReason
            end
        end
    end
    if u.conflictSystemUpgrade and journal[u.conflictSystemUpgrade] then
        return u.systemConflictReason
    end
    if u.maximumSystem and realSystemLevel(ship,u.system)>u.maximumSystem then
        return u.systemConflictReason or "INCOMPATIBLE SYSTEM LEVEL"
    end
end
-- MV's stock [X] branch is independent of the paid branch, including
-- maximum system levels and equivalent/incompatible augments. The exact
-- external source is still mandatory, and max copies/system/safety remain.
-- Do not silently change the conflict policy of third-party extensions.
local function conversionConflict(ship,u,source)
    if source and EXTERNAL_SOURCES[u.id]==source and u.external==source then return nil end
    return incompatibilityReason(ship,u)
end
-- convert=false: normal paid purchase, even if an external copy exists.
-- convert=true: only the conversion button, with no resource charge.
local function purchaseState(ship, upgrade, convert)
    if installedLevel(ship, upgrade)>=upgrade.max then
        if upgrade.kind=="systemLevel" and journal[upgrade.id] then
            return false,"RESERVED - ACCEPT TO APPLY"
        end
        return false,"MAX LEVEL"
    end
    if not compatibleRecord(ship,upgrade) then
        return false,"LEVEL CHANGED OUTSIDE MENU"
    end
    if Hyperspace.App.gui.dangerLocation or ship.bJumping then
        return false,"NOT SAFE"
    end
    if upgrade.kind=="arm" and isRemovedArm(upgrade) then
        return false,"USE RESTORE BUTTON"
    end
    local conflict
    if convert then conflict=conversionConflict(ship,upgrade,upgrade.external)
    else conflict=incompatibilityReason(ship,upgrade) end
    if conflict then return false,conflict end
    local allowed,reason=requirementStatus(ship,upgrade,convert)
    if not allowed then return false,reason end
    local price=convert and {scrap=0,fuel=0,missiles=0,drones=0,external=upgrade.external}
        or costFor(ship,upgrade)
    if not hasResources(ship,price) then
        return false,"NOT ENOUGH RESOURCES"
    end
    return true,"AVAILABLE",price
end
local function conversionButtonVisible(ship,u)
    return u.external~=nil and
        (externalAvailable(ship,u) or reservedExternal(u)>0 or u.kind=="externalOnly")
end
-- RMB on a card: undo the last transaction. RMB on the conversion button:
-- undo only the last conversion, even if a paid copy was bought later.
local function refundableIndex(u,conversionOnly)
    local record=journal[u.id]
    if not record then return nil end
    if not conversionOnly then
        return record.count>0 and record.count or nil
    end
    for i=record.count,1,-1 do
        if record.prices[i] and record.prices[i].external then return i end
    end
end
local function refundState(ship, upgrade, conversionOnly)
    if not sessionOpen or provisionalCount(upgrade) <= 0 then
        return false, "NO NEW LEVELS TO UNDO"
    end
    if not compatibleRecord(ship, upgrade) then
        return false, "LEVEL CHANGED OUTSIDE MENU"
    end
    local index=refundableIndex(upgrade,conversionOnly)
    if not index then return false,"NO CONVERSION TO UNDO" end
    local tx=journal[upgrade.id].prices[index]
    if not tx then return false,"REFUND RECORD MISSING" end
    -- An [X] reservation does not change the REAL level of an Aether prerequisite.
    -- For paid purchases, check the actual level, not the virtual level.
    if not tx.external then
        local target=installedLevel(ship,upgrade)-reservedExternal(upgrade)-1
        for _,dependent in ipairs(byKey.aether.items) do
            if dependent.prereqAug==upgrade.id and target<dependent.prereqCount
                and installedLevel(ship,dependent)>0 then
                return false,dependent.refundReason
            end
        end
    end
    return true, "UNDO ONE LEVEL"
end

-- Exact charges and refunds: false prevents scrap income/bonus modifiers
-- (Scrap Recovery Arm, Repair Arm, etc.) from changing the amount.
local function changeResources(ship,price,direction)
    if price.scrap>0 then ship:ModifyScrapCount(direction*price.scrap,false) end
    if price.fuel>0 then ship.fuel_count=ship.fuel_count+direction*price.fuel end
    if price.missiles>0 then ship:ModifyMissileCount(direction*price.missiles) end
    if price.drones>0 then ship:ModifyDroneCount(direction*price.drones) end
end
local function changeCounter(delta)
    local vars = Hyperspace.playerVariables
    vars.loc_internal_upgrades = math.max(0, (vars.loc_internal_upgrades or 0) + delta)
end

local function purchase(ship, upgrade, convert)
    local allowed, reason, price = purchaseState(ship, upgrade, convert)
    if not allowed or not sessionOpen then
        feedback(not allowed and reason or "MENU CLOSED", false)
        return false
    end
    if upgrade.kind=="systemLevel" then
        -- MV modifies a real ShipSystem; negative upgrades are not reliable.
        -- Charge/reserve now, but upgrade the actual system only on acceptance.
        changeResources(ship,price,-1)
        journal[upgrade.id]={base=0,count=1,prices={price},native=true}
        Hyperspace.playerVariables[upgrade.reserveVar]=1
        feedback("ADDED: "..upgrade.name.." (refundable)",true)
        return true
    end
    local before = installedLevel(ship, upgrade)
    if price.external then
        -- Do not modify inventory or resources before confirmation.
        -- Use the same purchase ledger for Undo, even for multiple copies
        -- or mixed paid purchases and conversions.
        local record=journal[upgrade.id]
        if not record then
            record={base=before,count=0,blocked=false,prices={},externalCount=0}
            journal[upgrade.id]=record
        end
        record.count=record.count+1
        record.externalCount=(record.externalCount or 0)+1
        record.prices[record.count]=price
        feedback("RESERVED: "..upgrade.name,true)
        return true
    end
    local ok, err = pcall(function()
        ship:AddAugmentation("HIDDEN " .. upgrade.id)
    end)
    local after = installedLevel(ship, upgrade)
    if after ~= before+1 then
        feedback("INSTALL FAILED - NO CHARGE", false)
        diagnostic("Add failed " .. upgrade.id .. " (" .. before .. " -> " ..
            after .. "): " .. tostring(err))
        return false
    end
    if not ok then diagnostic("Add reported error after success: " .. tostring(err)) end

    changeResources(ship, price, -1)
    changeCounter(1)
    local record = journal[upgrade.id]
    if not record then
        record = {base=before, count=0, blocked=false, prices={}}
        journal[upgrade.id] = record
    end
    record.count = record.count + 1
    -- Store the actual paid price: if Mafan leaves before a refund,
    -- do not recalculate or refund resources that were never paid.
    record.prices[record.count]=price
    feedback("ADDED: " .. upgrade.name .. " (refundable)", true)
    diagnostic("Added " .. upgrade.id .. " (" .. before .. " -> " .. after .. ")")
    return true
end

-- Extra protection: if native RemoveAugmentation removes several copies,
-- restore prior copies until the exact original level is reached.
-- Refund only after verifying the result.
local function restoreUpTo(ship, upgrade, target)
    local current = installedLevel(ship, upgrade)
    local limit = upgrade.max + 1
    while current < target and limit > 0 do
        limit = limit - 1
        pcall(function() ship:AddAugmentation("HIDDEN " .. upgrade.id) end)
        local nextLevel = installedLevel(ship, upgrade)
        if nextLevel ~= current + 1 then break end
        current = nextLevel
    end
    return installedLevel(ship, upgrade) == target
end
local function refund(ship, upgrade, conversionOnly)
    local allowed, reason = refundState(ship, upgrade, conversionOnly)
    if not allowed then
        feedback(reason, false)
        return false
    end
    local record = journal[upgrade.id]
    local index=refundableIndex(upgrade,conversionOnly)
    local paid=index and record.prices[index]
    if not paid then feedback("REFUND RECORD MISSING",false); return false end
    if upgrade.kind=="systemLevel" then
        changeResources(ship,paid,1)
        Hyperspace.playerVariables[upgrade.reserveVar]=0
        journal[upgrade.id]=nil
        feedback("REFUNDED: "..upgrade.name,true)
        return true
    end
    if paid.external then
        record.externalCount=record.externalCount-1
        table.remove(record.prices,index)
        record.count=record.count-1
        if record.count==0 then journal[upgrade.id]=nil end
        feedback("CONVERSION CANCELLED: "..upgrade.name,true)
        return true
    end
    local before = installedLevel(ship, upgrade)
    local target = before - 1
    local ok, err = pcall(function()
        ship:RemoveAugmentation("HIDDEN " .. upgrade.id)
    end)
    local after = installedLevel(ship, upgrade)
    if after < target then
        restoreUpTo(ship, upgrade, target)
        after = installedLevel(ship, upgrade)
    end
    if after ~= target then
        if after < before then restoreUpTo(ship, upgrade, before) end
        if installedLevel(ship, upgrade) ~= before then record.blocked = true end
        feedback("UNDO FAILED - NO REFUND", false)
        diagnostic("Undo failed " .. upgrade.id .. " (" .. before .. " -> " ..
            installedLevel(ship, upgrade) .. "): " .. tostring(err))
        return false
    end
    if not ok then diagnostic("Remove reported error after success: " .. tostring(err)) end

    changeResources(ship, paid, 1)
    changeCounter(-1)
    record.prices[record.count]=nil
    record.count = record.count - 1
    if record.count == 0 then journal[upgrade.id] = nil end
    feedback("REFUNDED: " .. upgrade.name, true)
    diagnostic("Refunded " .. upgrade.id .. " (" .. before .. " -> " .. target .. ")")
    return true
end
-- Dismantling an arm installed before opening the menu grants partial credit.
-- Only the explicit button dismantles; right click remains Undo.
local function dismantleState(ship,u)
    if u.kind~="arm" or installedLevel(ship,u)~=1 or provisionalCount(u)>0
        or not compatibleRecord(ship,u) or removedArm then return false end
    return sessionOpen and not Hyperspace.App.gui.dangerLocation and not ship.bJumping
end
local function dismantleArm(ship,u)
    if not dismantleState(ship,u) then
        feedback("CANNOT DISMANTLE ARM",false); return false
    end
    local ok,err=pcall(function() ship:RemoveAugmentation("HIDDEN "..u.id) end)
    if installedLevel(ship,u)~=0 then
        feedback("DISMANTLE FAILED - NO CREDIT",false)
        diagnostic("Dismantle failed "..u.id..": "..tostring(err))
        return false
    end
    if not ok then diagnostic("Remove reported error after success: "..tostring(err)) end
    removedArm={upgrade=u,credit=u.salvage}
    changeResources(ship,u.salvage,1)
    feedback("DISMANTLED: "..u.name.." (reversible)",true)
    return true
end
local function restoreArmState(ship,u)
    if not sessionOpen or not isRemovedArm(u) then return false,"NO ARM TO RESTORE" end
    if armOccupied(ship) then return false,"REFUND NEW ARM FIRST" end
    if not hasResources(ship,removedArm.credit) then return false,"NOT ENOUGH RESOURCES TO RESTORE" end
    if Hyperspace.App.gui.dangerLocation or ship.bJumping then return false,"NOT SAFE" end
    return true
end
local function restoreArm(ship,u)
    local ok,reason=restoreArmState(ship,u)
    if not ok then feedback(reason,false); return false end
    local success,err=pcall(function() ship:AddAugmentation("HIDDEN "..u.id) end)
    if installedLevel(ship,u)~=1 then
        feedback("RESTORE FAILED - NO CHARGE",false)
        diagnostic("Restore failed "..u.id..": "..tostring(err))
        return false
    end
    if not success then diagnostic("Add reported error after success: "..tostring(err)) end
    changeResources(ship,removedArm.credit,-1)
    removedArm=nil
    feedback("RESTORED: "..u.name,true)
    return true
end

-- UNDO refunds purchases across all categories, then restores the
-- previous arm if it was dismantled during this session.
local function undoAll(ship)
    local total,failed=0,false
    for _,u in ipairs(UPGRADES) do
        for _=1,provisionalCount(u) do
            if not refund(ship,u) then failed=true; break end
            total=total+1
        end
    end
    if removedArm then
        if restoreArm(ship,removedArm.upgrade) then total=total+1
        else failed=true end
    end
    if failed then feedback("SOME CHANGES COULD NOT BE UNDONE",false)
    elseif total>0 then feedback("ALL CHANGES UNDONE",true)
    else feedback("NO NEW LEVELS TO UNDO",false) end
    return total>0
end

-- Run only when the menu actually closes. Refund the reservation if the
-- upgrade was installed elsewhere, the system vanished, or the API failed.
local function commitNativeUpgrades(ship)
    if not ship then return end
    for _,u in ipairs(UPGRADES) do
        local record=journal[u.id]
        if u.kind=="systemLevel" and record and record.native then
            local before=realSystemLevel(ship,u.system)
            local success=false
            -- If level 3 was reserved before a free Shadow Weaponry
            -- conversion, execute that valid earlier reservation first.
            -- A real installed conflict still blocks the native upgrade.
            if before==u.required and not incompatibilityReason(ship,u,true) then
                local ok,err=pcall(function()
                    ship:GetSystem(u.system):UpgradeSystem(u.targetLevel-before)
                end)
                success=realSystemLevel(ship,u.system)>=u.targetLevel
                if not ok then diagnostic("Native upgrade "..u.id..": "..tostring(err)) end
            end
            if success then
                diagnostic("Committed native system upgrade: "..u.name)
            else
                changeResources(ship,record.prices[1],1)
                diagnostic("Native system upgrade unavailable or failed; cost refunded: "..u.name)
            end
            Hyperspace.playerVariables[u.reserveVar]=0
            journal[u.id]=nil
        end
    end
end

-- Confirm conversions only when the ENTIRE menu closes.
-- RemoveItem is the same native operation as MV's <remove>; true includes cargo.
-- Verify inventory counts before and after to avoid duplicating an
-- augment or consuming its source if installation failed.
local function commitOneExternal(ship,u,source)
    local installed,cargo,cargoKnown=externalInventory(ship,source)
    local sourceBefore=installed+cargo
    local before=actualAugLevel(ship,u)
    if source~=u.external or sourceBefore<=0 or before>=u.max or conversionConflict(ship,u,source)
        or Hyperspace.App.gui.dangerLocation or ship.bJumping
        or (u.system and u.kind~="artillery" and not ship:HasSystem(u.system))
        or (u.kind=="artillery" and ship.artillerySystems:size()==0) then
        diagnostic("Conversion cancelled (requirements/inventory changed): "..u.name)
        return false
    end
    local ok,err=pcall(function() ship:AddAugmentation("HIDDEN "..u.id) end)
    if actualAugLevel(ship,u)~=before+1 then
        diagnostic("Conversion install failed; source unchanged: "..u.name.." "..tostring(err))
        return false
    end
    if not ok then diagnostic("Conversion Add returned error after success: "..tostring(err)) end
    local removed,removeError=pcall(function()
        ship:RemoveItem(source,cargoKnown)
    end)
    local installedAfter,cargoAfter=externalInventory(ship,source)
    local sourceAfter=installedAfter+cargoAfter
    if sourceAfter==sourceBefore-1 then
        if not removed then diagnostic("RemoveItem returned error after success: "..tostring(removeError)) end
        if not u.noCounter then changeCounter(1) end
        diagnostic("Converted "..source.." -> "..u.id)
        return true
    end
    -- If the engine did not consume exactly one copy, revert the new upgrade.
    -- If it removed multiple copies, restore the extra copies first.
    if sourceAfter<sourceBefore then
        local missing=sourceBefore-sourceAfter
        for _=1,missing do
            if installedAfter<installed then
                pcall(function() ship:AddAugmentation(source) end)
            elseif cargoKnown then
                pcall(function() Hyperspace.App.gui.equipScreen:AddToCargo(source) end)
            end
            local nextInstalled,nextCargo=externalInventory(ship,source)
            if nextInstalled+nextCargo<=installedAfter+cargoAfter then break end
            installedAfter,cargoAfter=nextInstalled,nextCargo
        end
    end
    -- Do not remove an upgrade if its source has been irrecoverably lost.
    -- In the normal failure case, no source copy was consumed.
    if installedAfter+cargoAfter<sourceBefore then
        if not u.noCounter then changeCounter(1) end
        diagnostic("Unexpected native inventory error; retained internal augment: "..u.name)
        return true
    end
    pcall(function() ship:RemoveAugmentation("HIDDEN "..u.id) end)
    for _=1,before do
        if actualAugLevel(ship,u)>=before then break end
        pcall(function() ship:AddAugmentation("HIDDEN "..u.id) end)
    end
    diagnostic("Conversion removal failed; source retained: "..u.name.." "..tostring(removeError))
    return false
end
local function commitExternalConversions(ship)
    if not ship then return end
    for _,u in ipairs(UPGRADES) do
        local record=journal[u.id]
        if record and reservedExternal(u)>0 then
            for _,price in ipairs(record.prices) do
                if price.external then commitOneExternal(ship,u,price.external) end
            end
        end
    end
end

-- The original event grants Forgotten Tech when installing any Aether upgrade.
-- Grant it only on acceptance, never for a purchase later refunded.
local function commitAetherAchievement(ship)
    if not ship then return end
    for _,u in ipairs(byKey.aether.items) do
        if provisionalCount(u)>0 and compatibleRecord(ship,u)
            and installedLevel(ship,u)>0 then
            local ok,err=pcall(function()
                Hyperspace.CustomAchievementTracker.instance:SetAchievement("ACH_OBEL_AETHERTECH",false)
            end)
            if not ok then diagnostic("Aether achievement unavailable: "..tostring(err)) end
            return
        end
    end
end

-- Recovery when saving/loading with an unconfirmed reservation.
-- The marker is saved in the same game as the deducted resources.
local function recoverNativeReservations(ship)
    if not ship then return end
    for _,u in ipairs(UPGRADES) do
        if u.reserveVar and not journal[u.id] and
            (Hyperspace.playerVariables[u.reserveVar] or 0)>0 then
            changeResources(ship,u.cost,1)
            Hyperspace.playerVariables[u.reserveVar]=0
            diagnostic("Recovered unconfirmed reservation: "..u.name)
        end
    end
end

-- Panel and card rendering.
local function color(r,g,b,a)
    return Graphics.GL_Color(r,g,b,a or 1)
end
local function rect(x,y,w,h,c)
    Graphics.CSurface.GL_DrawRect(x,y,w,h,c)
end
local function center(font,x,y,value,c)
    Graphics.CSurface.GL_SetColor(c)
    Graphics.freetype.easy_printCenter(font,x,y,value)
end
local function left(font,x,y,value,c)
    Graphics.CSurface.GL_SetColor(c)
    Graphics.freetype.easy_print(font,x,y,value)
end
-- Native FTL typography: bold titles and resource amounts, regular body text.
-- ID 1 is the more compact bold variant for long names.
local FONT_TITLE,FONT_BOLD_COMPACT,FONT_BODY=13,1,10
local function textWidth(font,value)
    local ok,measured=pcall(function()
        return Graphics.freetype.easy_measureWidth(font,value)
    end)
    if ok and type(measured)=="number" and measured>=0 then return measured end
    -- Conservative fallback estimate if the width measurement API is unavailable.
    return #value*(font==FONT_TITLE and 10 or (font==FONT_BOLD_COMPACT and 9 or 8))
end
local function drawTitle(x,y,value,width)
    local font=FONT_TITLE
    if textWidth(font,value)>width then font=FONT_BOLD_COMPACT end
    -- Last resort, only for exceptionally long names.
    if textWidth(font,value)>width then font=FONT_BODY end
    left(font,x,y,value,color(1,1,1))
end
-- Wrap descriptions to their measured width without breaking words.
local function wrapBody(value,width,font)
    font=font or FONT_BODY
    local lines={}
    local line=""
    for word in value:gmatch("%S+") do
        local nextLine=line=="" and word or line.." "..word
        if line~="" and textWidth(font,nextLine)>width then
            lines[#lines+1]=line
            line=word
        else
            line=nextLine
        end
    end
    if line~="" then lines[#lines+1]=line end
    return lines
end
local function palette()
    return {
        amber=color(0.95,0.67,0.36), white=color(0.93,0.95,0.98),
        muted=color(0.66,0.75,0.82), panel=color(0.06,0.10,0.15),
        edge=color(0.25,0.34,0.42), blue=color(0.14,0.23,0.32),
        hover=color(0.23,0.34,0.43), dim=color(0.13,0.18,0.23),
        green=color(0.57,0.88,0.65), red=color(0.95,0.48,0.43),
        aether=color(0.31,0.86,0.43), aetherFill=color(0.10,0.28,0.16),
        aetherHover=color(0.16,0.40,0.23)
    }
end
local function frame(a,border,fill)
    rect(a.x,a.y,a.w,a.h,border)
    rect(a.x+1,a.y+1,a.w-2,a.h-2,fill)
end

-- Independent cache for installed system and resource textures.
-- GL_CreateImagePrimitive / GetImageId use the same APIs as MV.
local imageCache={}
local textureCache={}
local function loadTexture(path)
    local cached=textureCache[path]
    if cached~=nil then return cached or nil end
    local ok,tex=pcall(function() return Hyperspace.Resources:GetImageId(path) end)
    textureCache[path]=ok and tex or false
    return textureCache[path] or nil
end
local function nativeIcon(path,width,height)
    height=height or width
    local key=path..":"..width..":"..height
    local cached=imageCache[key]
    if cached~=nil then return cached or nil end
    local ok,primitive=pcall(function()
        local tex=loadTexture(path)
        if not tex then return nil end
        return Graphics.CSurface.GL_CreateImagePrimitive(tex,0,0,width,height,0,color(1,1,1))
    end)
    imageCache[key]=ok and primitive or false
    if not imageCache[key] then diagnostic("Icon unavailable: "..path.." (text fallback)") end
    return imageCache[key] or nil
end
local function renderIcon(icon,x,y)
    Graphics.CSurface.GL_PushMatrix()
    Graphics.CSurface.GL_Translate(x,y)
    Graphics.CSurface.GL_RenderPrimitive(icon)
    Graphics.CSurface.GL_PopMatrix()
end
-- SKIN: draw textures at their logical element sizes.
-- Use white tint to preserve each PNG's RGB/alpha.
-- If a texture is unavailable, use procedural rendering as a fallback.
local function drawSkin(path,a)
    local image=nativeIcon("onboard_ui/skin/"..path..".png",a.w,a.h)
    if not image then return false end
    Graphics.CSurface.GL_SetColor(color(1,1,1))
    renderIcon(image,a.x,a.y)
    return true
end
local function skinFrame(path,a,border,fill)
    if not drawSkin(path,a) then frame(a,border,fill) end
end
-- Shared textures: load each file once for arrows and button backgrounds.
-- Click geometry does not depend on the texture.
local skinTextures={}
local function skinTexture(path)
    local cached=skinTextures[path]
    if cached~=nil then return cached or nil end
    skinTextures[path]=loadTexture("onboard_ui/skin/"..path..".png") or false
    if not skinTextures[path] then diagnostic("Skin texture unavailable: "..path) end
    return skinTextures[path] or nil
end

-- Nine-slice: keep the 10-pixel corners of the original 32x32 texture at 1:1.
-- Stretch the edges only along their length, and the center in both axes.
-- GL_BlitImagePartial takes normalized UV coordinates.
local function drawNineSlice(path,a,size,b)
    local tex=skinTexture(path)
    if not tex then return false end
    size,b=size or 32,b or 10
    local bx=math.min(b,math.floor(a.w/2))
    local by=math.min(b,math.floor(a.h/2))
    local X={a.x,a.x+bx,a.x+a.w-bx,a.x+a.w}
    local Y={a.y,a.y+by,a.y+a.h-by,a.y+a.h}
    local U={0,b/size,(size-b)/size,1}
    local white=color(1,1,1)
    local ok,result=pcall(function()
        local gl=Graphics.CSurface
        gl.GL_SetColor(white)
        for row=1,3 do
            for col=1,3 do
                local w=X[col+1]-X[col]
                local h=Y[row+1]-Y[row]
                if w>0 and h>0 then
                    if gl.GL_BlitImagePartial(tex,X[col],Y[row],w,h,
                        U[col],U[col+1],U[row],U[row+1],1,white,false)==false then
                        return false
                    end
                end
            end
        end
        return true
    end)
    if ok and result then return true end
    skinTextures[path]=false
    diagnostic("Nine-slice unavailable: "..path.." (procedural fallback)")
    return false
end
local function skinPanel(a,p)
    if not drawNineSlice("panels/Details",a,64,12) then frame(a,p.edge,p.panel) end
end
local function skinButton(a,enabled,hover,border,fill,selected,aether)
    local path
    if aether then
        path=not enabled and "buttons/Button_Aether_Dissabled"
            or ((hover or selected) and "buttons/Button_Aether_Selected" or "buttons/Button_Aether_On")
    else
        path=not enabled and "buttons/Button_Disabled"
            or ((hover or selected) and "buttons/Button_Selected" or "buttons/Button")
    end
    if not drawNineSlice(path,a) then frame(a,border,fill) end
end
local function skinLevel(state,a,border,fill)
    local names={installed="Button_on",pending="Button_pending",
        blocked="Button_blocked",empty="Button_empty"}
    skinFrame("buttons/"..names[state],a,border,fill)
end
local function skinSpecial(key,a)
    local size=(key=="arms" or key=="tech") and 32 or 28
    return drawSkin("icons/"..key,{x=a.x+math.floor((a.w-size)/2),
        y=a.y+math.floor((a.h-size)/2),w=size,h=size})
end

-- LOCALIZED UNDO BUTTON
-- Hyperspace 1.23.2 creates the native custom-tab Undo with a fixed
-- 97x32 inner rectangle, regardless of the language. Long strings such
-- as DESHACER do not fit. Our two XML tabs therefore set hasUndo=false.
-- Reuse the actual game TextButton, its font, text key and base texture,
-- but measure the localized label and enlarge its rectangle as needed.
-- Only the centre of the base image stretches; its corners stay intact.
-- Native anchor matches the confirmed mobile build. The custom desktop
-- artwork needs a small independent inset correction (logical pixels),
-- calibrated against the mobile reference: right 1, up 2. The base,
-- TextButton and hitbox must always use the same corrected rectangle.
-- Do not change the native anchor when adjusting desktop alignment.
local UNDO={
    x=358,y=558,h=32,minW=97,maxW=330,padding=24,
    desktopDx=1,desktopDy=-2,
}
function UNDO.label()
    local ok,label=pcall(function()
        return Hyperspace.Text:GetText("button_undo")
    end)
    if ok and type(label)=="string" and label~="" and label~="button_undo" then
        return label
    end
    if LOCALE_LAYOUT.language=="es" or LOCALE_LAYOUT.language=="spanish" then
        return "DESHACER"
    end
    return "UNDO"
end
function UNDO.measure(font,label)
    local ok,width=pcall(function()
        return Graphics.freetype.easy_measureWidth(font,label)
    end)
    if ok and type(width)=="number" and width>0 then return width end
    -- Conservative estimate when a font measurement is unavailable.
    return #label*(font==4 and 20 or 11)
end
function UNDO.layout()
    local label=UNDO.label()
    local desktop=LOCALE_LAYOUT.profile~="mobile"
    local x=UNDO.x+(desktop and UNDO.desktopDx or 0)
    local y=UNDO.y+(desktop and UNDO.desktopDy or 0)
    -- The native font measurement is only needed when the label, language
    -- or local anchor changes, not on every rendered frame.
    local cached=UNDO.geometry
    if cached and cached.raw==label and cached.language==LOCALE_LAYOUT.language
        and cached.area.x==x and cached.area.y==y then
        return cached.label,cached.font,cached.area
    end
    local rawLabel=label
    local font=4 -- Same font as the native Hyperspace Undo button.
    local limit=UNDO.maxW-UNDO.padding
    if UNDO.measure(font,label)>limit then
        for _,candidate in ipairs({FONT_TITLE,FONT_BOLD_COMPACT,FONT_BODY}) do
            font=candidate
            if UNDO.measure(font,label)<=limit then break end
        end
    end
    -- An unusually long custom translation must never intrude on ACCEPT.
    if UNDO.measure(font,label)>limit then
        local short=label
        while #short>0 and UNDO.measure(font,short.."...")>limit do
            -- Remove a whole UTF-8 character, not just one byte.
            local pos=#short
            while pos>1 and short:byte(pos)>=128 and short:byte(pos)<192 do pos=pos-1 end
            short=short:sub(1,pos-1)
        end
        label=short.."..."
    end
    local w=math.max(UNDO.minW,math.min(UNDO.maxW,
        math.ceil(UNDO.measure(font,label)+UNDO.padding)))
    local area={x=x,y=y,w=w,h=UNDO.h}
    UNDO.geometry={raw=rawLabel,language=LOCALE_LAYOUT.language,label=label,font=font,area=area}
    return label,font,area
end
function UNDO.drawBase(a)
    local tex=loadTexture("upgradeUI/buttons_undo_base.png")
    if not tex or UNDO.baseFailed then return false end
    local ok,result=pcall(function()
        local sw,sh=tex.width,tex.height
        if type(sw)~="number" or type(sh)~="number" or sw<60 or sh<=0 then return false end
        local cap=math.min(30,math.floor(sw/3))
        local w=sw+a.w-UNDO.minW
        local x,y=a.x-23,a.y-7 -- Native TextButton::SetBaseImage offset.
        local xs={x,x+cap,x+w-cap,x+w}
        local us={0,cap/sw,(sw-cap)/sw,1}
        local gl=Graphics.CSurface
        local white=color(1,1,1)
        gl.GL_SetColor(white)
        for i=1,3 do
            if gl.GL_BlitImagePartial(tex,xs[i],y,xs[i+1]-xs[i],sh,
                us[i],us[i+1],0,1,1,white,false)==false then return false end
        end
        return true
    end)
    if ok and result then return true end
    UNDO.baseFailed=true
    diagnostic("Undo base unavailable; using fallback frame")
    return false
end
function UNDO.prepare(label,font,a)
    if UNDO.cachedLabel==label and UNDO.cachedFont==font and UNDO.cachedWidth==a.w
        and UNDO.cachedX==a.x and UNDO.cachedY==a.y then return end
    UNDO.cachedLabel,UNDO.cachedFont,UNDO.cachedWidth=label,font,a.w
    UNDO.cachedX,UNDO.cachedY=a.x,a.y
    UNDO.native,UNDO.text=nil,nil
    local ok,button,text=pcall(function()
        local value=Hyperspace.TextString(label,true)
        local b=Hyperspace.TextButton()
        b:OnInit(Hyperspace.Point(a.x,a.y),Hyperspace.Point(a.w,a.h),font,value,63)
        b:SetActive(true)
        return b,value
    end)
    if ok then UNDO.native,UNDO.text=button,text
    else diagnostic("Native Undo text button unavailable; using fallback") end
end
function UNDO.draw(mouse)
    if LOCALE_LAYOUT.useNativeUndo then
        -- The iPad binary has already drawn the native button. Do not
        -- draw one more or play a second hover sound. Keep our own
        -- hitbox so the visible button refunds this addon tab even on
        -- mobile builds that never dispatch TABBED_WINDOW_UNDO.
        UNDO.area={x=UNDO.x,y=UNDO.y,w=UNDO.minW,h=UNDO.h}
        return false
    end
    local label,font,a=UNDO.layout()
    UNDO.prepare(label,font,a)
    local hovered=inside(mouse.x,mouse.y,a)
    local base=UNDO.drawBase(a)
    if not base then
        frame({x=a.x-5,y=a.y-3,w=a.w+10,h=a.h+6},
            color(0.38,0.60,0.83),color(0.95,0.98,1))
    end
    local rendered=false
    if UNDO.native then
        local ok=pcall(function()
            UNDO.native.bHover=hovered
            UNDO.native:OnRender()
        end)
        rendered=ok
        if not ok then
            UNDO.native=nil
            diagnostic("Native Undo render unavailable; using fallback")
        end
    end
    if not rendered then
        -- A missing native binding must not remove the undo control.
        frame(a,color(0.10,0.20,0.28),hovered and color(0.75,0.87,0.99) or color(0.95,0.98,1))
        center(font,a.x+a.w/2,a.y+4,label,color(0.10,0.20,0.28))
    end
    UNDO.area=a -- Click geometry is exactly the last rendered rectangle.
    return hovered
end

local PRICE_ICONS={
    {"scrap","ui_icons/icon_scrap.png","~"},
    {"fuel","ui_icons/icon_fuel.png","{"},
    {"missiles","ui_icons/icon_missiles.png","}"},
    {"drones","ui_icons/icon_drones.png","|"}
}
-- 24 instead of 16: native FTL textures include transparent padding.
local PRICE_ICON_SIZE=24
local function drawPrice(price,x,y,c)
    local textY=y+4
    if price.externalOnly then left(FONT_BODY,x,textY,"Not for sale",c); return end
    if price.free then left(FONT_BODY,x,textY,"Free (Mafan)",c); return end
    local any=false
    for _,res in ipairs(PRICE_ICONS) do
        local n=price[res[1]]
        if n>0 then
            local icon=nativeIcon(res[2],PRICE_ICON_SIZE)
            if icon then
                Graphics.CSurface.GL_SetColor(color(1,1,1))
                renderIcon(icon,x,y)
                left(FONT_TITLE,x+28,textY,tostring(n),c)
            else
                left(FONT_TITLE,x,textY,tostring(n)..res[3],c)
            end
            x=x+62
            any=true
        end
    end
    if not any then left(FONT_BODY,x,textY,"Free",c) end
end
local function displayPrice(ship,u)
    if u.kind=="externalOnly" then return {externalOnly=true} end
    return costFor(ship,u)
end
-- Show the panel ONLY while the mouse is over a card.
-- It sits outside the main window like the crew/cargo information panel,
-- but retains the addon's own palette.
-- Indicators already convey installed/purchase states.
-- Show only meaningful requirements, warnings and blocking reasons.
local quietStatus={
    ["AVAILABLE"]=true,["MAX LEVEL"]=true,["MAX LEVEL REACHED"]=true,
    ["FULLY INSTALLED"]=true,["INSTALLED"]=true,["RESERVED"]=true,
    ["RESERVED - ACCEPT TO APPLY"]=true,["USE RESTORE BUTTON"]=true
}
local function detailReason(available,reason)
    return not available and reason and not quietStatus[reason]
end
-- All descriptions share the same 64x64 frame. Its height follows the
-- content, without leaving gaps for removed status lines.
local function infoPanel(p,title)
    local rows={{y=17,text=title,title=true}}
    local y=45
    local info={}
    function info.line(value,c)
        if value and value~="" then
            for _,text in ipairs(wrapBody(value,288)) do
                rows[#rows+1]={y=y,text=text,c=c}
                y=y+20
            end
        end
    end
    function info.gap(n) y=y+(n or 6) end
    function info.cost(label,price,c,free)
        rows[#rows+1]={y=y,label=label,price=price,c=c,free=free}
        y=y+29
    end
    function info.draw()
        local a={x=940,y=121,w=316,h=math.max(86,y+10)}
        skinPanel(a,p)
        for _,row in ipairs(rows) do
            if row.price then
                local x=954
                if row.label then left(FONT_TITLE,x,a.y+row.y+4,row.label,p.white); x=1008 end
                if row.free then left(FONT_BODY,x,a.y+row.y+4,row.free,row.c)
                else drawPrice(row.price,x,a.y+row.y,row.c) end
            elseif row.title then
                drawTitle(954,a.y+row.y,row.text,a.w-28)
            else
                left(FONT_BODY,954,a.y+row.y,row.text,row.c)
            end
        end
    end
    return info
end
local function drawDetails(ship,u,p)
    local info=infoPanel(p,u.name)
    for _,line in ipairs(u.effect) do info.line(line,p.white) end
    if u.warning then info.line(u.warning,p.red) end
    local level=installedLevel(ship,u)
    local pending=provisionalCount(u)
    local available,reason=purchaseState(ship,u)
    local canConvert,conversionReason=purchaseState(ship,u,true)
    local hasConversion=conversionButtonVisible(ship,u)
    local canRefund,refundReason=refundState(ship,u)
    info.gap()
    if isRemovedArm(u) then
        local restoreOK,restoreReason=restoreArmState(ship,u)
        if not restoreOK then info.line(restoreReason,p.red) end
        info.line("Return to repay:",p.muted)
        info.cost(nil,removedArm.credit,p.white)
    else
        info.cost("COST:",displayPrice(ship,u),p.white)
        if detailReason(available,reason) then info.line(reason,p.red) end
        if u.kind=="arm" and level>0 and pending==0 then
            info.gap()
            info.line("Dismantle (partial return):",p.muted)
            info.cost(nil,u.salvage,p.white)
        elseif pending>0 and canRefund then
            info.gap()
            if reservedExternal(u)>0 then
                info.line("External augment kept until Accept.",p.muted)
                info.line("Right-click button: cancel.",p.muted)
            elseif u.kind=="systemLevel" then
                info.line("Right-click refunds one level.",p.muted)
                info.line("System level applied on Accept.",p.muted)
            elseif canConvert then
                info.line("Internalize: free conversion.",p.green)
                info.line("Frees its slot on Accept.",p.muted)
            else
                info.line("Right-click refunds one level.",p.muted)
            end
        elseif pending>0 then
            info.line(refundReason,p.red)
        elseif hasConversion and level<u.max then
            info.gap()
            if canConvert then
                info.line("Internalize: free conversion.",p.green)
                info.line("Frees its slot on Accept.",p.muted)
            else
                info.line("Conversion unavailable.",p.red)
                if detailReason(false,conversionReason) then info.line(conversionReason,p.muted) end
            end
        end
    end
    info.draw()
end

-- Load icons directly from the installed game; do not duplicate game assets.
local function drawCategoryIcon(cat,a,p,active)
    if (cat.key=="arms" or cat.key=="tech" or cat.key=="aether") and skinSpecial(cat.key,a) then
        return
    end
    local path=cat.iconPath or (cat.icon and "icons/s_"..cat.icon.."_overlay.png")
    local icon=path and nativeIcon(path,26)
    if icon then
        renderIcon(icon,a.x+math.floor((a.w-26)/2),a.y+3)
    else
        -- Compact fallback labels: ARMS / TECH do not overlap.
        center(FONT_BODY,a.x+a.w/2,a.y+10,cat.short,
            cat.key=="aether" and p.white or (active and p.white or p.muted))
    end
end
-- All three arrow textures face left.
-- Draw the opposite arrow with the same texture and mirror=true.
local function drawArrow(a,direction,enabled,mouse,p)
    local hover=enabled and inside(mouse.x,mouse.y,a)
    local path="arrows/buttons_system_arrow_"..
        (not enabled and "off" or (hover and "select2" or "on"))
    local tex=skinTexture(path)
    if tex then
        local w,h=14,12
        local x=a.x+math.floor((a.w-w)/2)
        local y=a.y+math.floor((a.h-h)/2)
        local ok,result=pcall(function()
            return Graphics.CSurface.GL_BlitImage(tex,x,y,w,h,0,color(1,1,1),direction==1)
        end)
        if ok and result~=false then return end
        skinTextures[path]=false
        diagnostic("Arrow rendering unavailable: "..path.." (procedural fallback)")
    end
    frame(a,enabled and p.amber or p.edge,hover and p.hover or p.panel)
    local c=enabled and p.white or p.edge
    -- 10-pixel vector chevron; no special font glyph is needed.
    for dy=-5,5 do
        local dx=direction==-1 and math.abs(dy) or 5-math.abs(dy)
        rect(a.x+8+dx,a.y+16+dy,2,2,c)
    end
end

local function drawCategoryDetails(cat,p)
    local a={x=940,y=121,w=316,h=86}
    skinPanel(a,p)
    drawTitle(954,138,cat.name,a.w-28)
    left(FONT_BODY,954,166,#cat.items.." internal upgrade"..(#cat.items==1 and "" or "s"),p.muted)
end

local function drawInternal(ship,mouse)
    local p=palette()
    local visible=visibleCategories(ship)
    local active=findCategory(visible,selectedCategory)
    if not active then
        active=findCategory(visible,"tech") or visible[1]
        selectedCategory=active.key
    end
    -- When systems change, the page follows the category's stable key.
    categoryOffset=pageForCategory(visible,selectedCategory) or 0
    center(FONT_TITLE,626,135,"INTERNAL UPGRADES",color(0.10,0.17,0.23))

    -- System selectors are not native tabs and do not modify the journal.
    -- Track the system key, not its visible index.
    local canPage=maxOffset(visible)>0
    drawArrow(PREV_CATEGORY,-1,canPage,mouse,p)
    drawArrow(NEXT_CATEGORY,1,canPage,mouse,p)
    local hoverKey=nil
    if canPage and inside(mouse.x,mouse.y,PREV_CATEGORY) then hoverKey="page:prev"
    elseif canPage and inside(mouse.x,mouse.y,NEXT_CATEGORY) then hoverKey="page:next" end
    local hoveredCategory=nil
    for slot=1,CATEGORY_SLOTS do
        local c=visible[categoryOffset+slot]
        if not c then break end
        local a=categoryArea(slot)
        local open=c.key==selectedCategory
        local hover=inside(mouse.x,mouse.y,a)
        if hover then
            hoveredCategory=c
            hoverKey="category:"..c.key
        end
        if c.key=="aether" then
            skinButton(a,true,hover,p.aether,
                (open or hover) and p.aetherHover or p.aetherFill,open,true)
        else
            skinButton(a,true,hover,open and p.white or p.edge,
                (open or hover) and p.hover or p.panel,open)
        end
        drawCategoryIcon(c,a,p,open or hover)
    end

    local hovered=nil
    renderedConversionButtons={}
    for i,u in ipairs(active.items) do
        local a=cardArea(i)
        local over=inside(mouse.x,mouse.y,a)
        if over then hovered=u end
        local available=purchaseState(ship,u)
        local hasConversion=conversionButtonVisible(ship,u)
        local canConvert=hasConversion and purchaseState(ship,u,true)
        local canCancelConversion=hasConversion and refundState(ship,u,true)
        local canRefund=refundState(ship,u)
        local level=installedLevel(ship,u)
        local pending=provisionalCount(u)
        local base=math.max(0,level-pending)
        local conflict=incompatibilityReason(ship,u)

        local canRestore=isRemovedArm(u) and restoreArmState(ship,u)
        local actionable=available or canConvert or canRefund or dismantleState(ship,u) or canRestore
        if over and actionable then hoverKey="upgrade:"..u.id end
        skinButton(a,actionable,over,
            over and p.white or p.edge,over and p.blue or (actionable and p.panel or p.dim),
            false,u.kind=="aether")
        drawTitle(a.x+10,a.y+7,u.name,a.w-20)
        local price=displayPrice(ship,u)
        drawPrice(price,a.x+10,a.y+27,available and p.white or p.muted)
        for j=1,u.max do
            local blocked=j>level and conflict~=nil
            local fill=j<=base and p.green or (j<=level and p.amber or (blocked and p.red or p.dim))
            local state=j<=base and "installed" or (j<=level and "pending" or (blocked and "blocked" or "empty"))
            skinLevel(state,{x=a.x+10+(j-1)*34,y=a.y+54,w=32,h=16},
                blocked and p.red or p.edge,fill)
        end
        if hasConversion then
            local ca=conversionArea(a)
            renderedConversionButtons[u.id]=true
            local hoverButton=inside(mouse.x,mouse.y,ca)
            local held=reservedExternal(u)>0
            local enabled=canConvert or canCancelConversion
            local accent=canConvert and p.green or (held and p.amber or p.edge)
            skinButton(ca,enabled,hoverButton,accent,
                enabled and (hoverButton and p.hover or p.blue) or p.dim)
            center(FONT_BODY,ca.x+ca.w/2,ca.y+5,
                (held and not canConvert) and "Reserved" or "Internalize (free)",
                canConvert and p.green or (held and p.amber or p.muted))
            if hoverButton then
                hoverKey=enabled and ("conversion:"..u.id) or nil
            end
        elseif u.kind=="arm" and level>0 and pending==0 then
            local da=dismantleArea(a)
            local enabled=dismantleState(ship,u)
            local hoverButton=inside(mouse.x,mouse.y,da)
            skinButton(da,enabled,hoverButton,
                enabled and p.amber or p.edge,enabled and (hoverButton and p.hover or p.blue) or p.dim)
            if enabled and hoverButton then hoverKey="dismantle:"..u.id end
            center(FONT_BODY,da.x+da.w/2,da.y+5,"Dismantle",enabled and p.white or p.muted)
        elseif isRemovedArm(u) then
            local da=dismantleArea(a)
            local enabled=canRestore
            local hoverButton=inside(mouse.x,mouse.y,da)
            skinButton(da,enabled,hoverButton,enabled and p.white or p.edge,
                enabled and (hoverButton and p.hover or p.blue) or p.dim)
            if hoverButton then hoverKey=enabled and ("restore:"..u.id) or nil end
            center(FONT_BODY,da.x+da.w/2,da.y+5,"Restore",enabled and p.white or p.muted)
        end
    end

    if UNDO.draw(mouse) then hoverKey="undo:"..currentTab end
    hoverSound(hoverKey)
    if hovered then drawDetails(ship,hovered,p)
    elseif hoveredCategory then drawCategoryDetails(hoveredCategory,p) end
end

-- CREW LAB: real MV operations, independent of the system-upgrade journal.
-- Reserve resources while the menu is open; apply augments and counters
-- on close so permanent effects/achievements do not activate before ACCEPT.
local LAB={}
do
local species={
    {key="human",name="Human",short="HUM",req="LIST_CREW_HUMAN",fallback={"human","human_medic","human_soldier","human_angel","human_engineer","human_technician","unique_tully","unique_haynes","unique_ellie","unique_ellie_lvl2","unique_ellie_lvl3","unique_ellie_lvl4","unique_ellie_lvl5","unique_ellie_lvl6","unique_ellie_stephan","human_mfk","human_legion","human_legion_pyro","unique_jerry","unique_jerry_gun","unique_jerry_pony","unique_jerry_pony_crystal","easter_coomer","easter_tommy","easter_bubby","human_humanoid"},items={
        {id="LAB_HUMAN_DIVERSE",name="Diversification",kind="primary",cost={scrap=30,fuel=0,missiles=0,drones=0},effect={"+12% movement, combat, repair and","maximum health."},marker="LAB_HUMAN_INSTALLED"},
        {id="LAB_HUMAN_TEAMWORK",name="Teamwork Neurons",kind="primary",cost={scrap=30,fuel=0,missiles=0,drones=0},effect={"+15% combat and repair per other","friendly Human in the room."},marker="LAB_HUMAN_INSTALLED"},
        {id="LAB_HUMAN_INTUITION",name="Natural Intuition",kind="primary",cost={scrap=0,fuel=6,missiles=0,drones=0},effect={"New Humans begin with level 2 in","every crew skill."},marker="LAB_HUMAN_INSTALLED"},
        {id="LAB_HUMAN_BASIC_SACRIFICE",name="Martyrdom Instincts",kind="secondary",cost={scrap=30,fuel=0,missiles=0,drones=0},effect={"Regular Humans are selected first","in crew-loss events."},subtype="Human"},
        {id="LAB_MEDIC_OATH",name="Hippocratic Oath",kind="secondary",cost={scrap=35,fuel=0,missiles=1,drones=0},effect={"Medics repair/sabotage instead of","fighting. Room allies gain 95%","stun, fire and suffocation","resistance."},subtype="Medic"},
        {id="LAB_ENGINEER_DRONES",name="Field Training",kind="secondary",cost={scrap=25,fuel=0,missiles=0,drones=3},effect={"Normal repair speed; heals crew","drones 6 HP/s and boosts their","combat and repair by 15%."},subtype="Engineer"},
    }},
    {key="engi",name="Engi",short="ENG",req="LIST_CREW_ENGI",fallback={"engi","engi_separatist","engi_separatist_nano","engi_defender","unique_turzil","pony_engi","pony_engi_nano","pony_engi_chaos","pony_engi_nano_chaos","unique_judge_corby"},items={
        {id="LAB_ENGI_COMBAT",name="Combat Systems",kind="primary",cost={scrap=15,fuel=0,missiles=0,drones=3},effect={"Combat x1, +10 maximum HP, -25%","repair speed."},marker="LAB_ENGI_INSTALLED",blockedExternal="EX_LAB_ENGI_COMBAT"},
        {id="LAB_ENGI_EFFICIENCY",name="Nanite Efficiency",kind="primary",cost={scrap=20,fuel=1,missiles=0,drones=2},effect={"+15% repair speed."},marker="LAB_ENGI_INSTALLED"},
        {id="LAB_ENGI_ADAPT",name="Environmental Adaptation",kind="primary",cost={scrap=0,fuel=2,missiles=0,drones=5},effect={"Immune to suffocation."},marker="LAB_ENGI_INSTALLED",blockedExternal="EX_LAB_ENGI_ADAPT"},
        {id="LAB_SEPARATIST_HEAL",name="Unified Colonies",kind="secondary",cost={scrap=25,fuel=0,missiles=0,drones=2},effect={"Normal healing in nano mode; no","longer phases through doors."},subtype="Separatist"},
        {id="LAB_DEFENDER_REPAIRS",name="Priority Reallocation",kind="secondary",cost={scrap=55,fuel=0,missiles=0,drones=3},effect={"Defenders repair or sabotage even","when enemies are present, instead","of fighting."},subtype="Defender"},
    }},
    {key="zoltan",name="Zoltan",short="ZOL",req="LIST_CREW_ZOLTAN",fallback={"zoltan","zoltan_monk","zoltan_peacekeeper","zoltan_devotee","zoltan_martyr","zoltan_infernum","zoltan_infernum_defector","unique_anurak","unique_devorak","unique_mafan","unique_symbiote"},items={
        {id="LAB_ZOLTAN_OVERCLOCK",name="Overclocking",kind="primary",cost={scrap=35,fuel=6,missiles=0,drones=0},effect={"Double passive power output; -40%","maximum health."},marker="LAB_ZOLTAN_INSTALLED",blockedExternal="EX_LAB_ZOLTAN_OVERCLOCK"},
        {id="LAB_ZOLTAN_SHIELD",name="Hard-Light Shielding",kind="primary",cost={scrap=40,fuel=3,missiles=0,drones=0},effect={"Room allies and drones take half","crew combat damage. Zoltans","repair/sabotage instead of","fighting."},marker="LAB_ZOLTAN_INSTALLED"},
        {id="LAB_ZOLTAN_EMITTER",name="Emitter Calibration",kind="primary",cost={scrap=15,fuel=0,missiles=0,drones=2},effect={"Regain 2.5 HP/s after 5s without","damage; removes other residual","healing."},marker="LAB_ZOLTAN_INSTALLED"},
        {id="LAB_MONK_COMBAT",name="Spiritual Abandonment",kind="secondary",cost={scrap=25,fuel=0,missiles=3,drones=0},effect={"Monks can fight at half damage,","overriding Hard-Light Shielding."},subtype="Monk"},
    }},
    {key="orchid",name="Orchid",short="ORC",req="LIST_CREW_ORCHID",fallback={"orchid","orchid_caretaker","orchid_praetor","orchid_vampweed","orchid_cultivator","unique_mayeb","unique_tyerel","unique_ivar"},items={
        {id="LAB_ORCHID_THORNS",name="Thorns",kind="primary",cost={scrap=25,fuel=0,missiles=0,drones=0},effect={"+30% ranged combat damage."},marker="LAB_ORCHID_INSTALLED"},
        {id="LAB_ORCHID_TOTIPOTENCY",name="Totipotency",kind="primary",cost={scrap=0,fuel=5,missiles=0,drones=0},effect={"+15% fire vulnerability; regain 3","HP/s after 4s without damage."},marker="LAB_ORCHID_INSTALLED"},
        {id="LAB_ORCHID_DEPRESSURIZED",name="Anaerobic Synthesis",kind="primary",cost={scrap=10,fuel=2,missiles=0,drones=0},effect={"Increased oxygen production","aboard ships without Life","Support."},marker="LAB_ORCHID_INSTALLED",blockedExternal="EX_LAB_ORCHID_DEPRESSURIZED"},
        {id="LAB_CARETAKER_HAZARD",name="Calming Spores",kind="secondary",cost={scrap=40,fuel=0,missiles=0,drones=2},effect={"Room allies gain immunity to fire","and stun; Caretakers stop","producing oxygen."},subtype="Caretaker"},
        {id="LAB_VAMPWEED_HEAL",name="Decomposers",kind="secondary",cost={scrap=25,fuel=4,missiles=0,drones=0},effect={"All non-Vampweed crew in the room","cannot heal."},subtype="Vampweed"},
    }},
    {key="mantis",name="Mantis",short="MAN",req="LIST_CREW_MANTIS",fallback={"mantis","mantis_free","mantis_warlord","mantis_suzerain","unique_kaz","mantis_bishop","unique_freddy","unique_freddy_sombrero","unique_freddy_jester","unique_freddy_fedora","unique_freddy_twohats"},items={
        {id="LAB_MANTIS_MELEE",name="Selective Killing",kind="primary",cost={scrap=35,fuel=1,missiles=0,drones=0},effect={"+60% melee damage; -50% ranged","damage."},marker="LAB_MANTIS_INSTALLED"},
        {id="LAB_MANTIS_FIRE",name="Fireflies",kind="primary",cost={scrap=40,fuel=3,missiles=0,drones=0},effect={"75% fire resistance and +20%","sabotage; Suzerain/Bishop ability","negates fire protection."},marker="LAB_MANTIS_INSTALLED",blockedExternal="EX_LAB_MANTIS_FIRE"},
        {id="LAB_MANTIS_SPEED",name="Observational Learning",kind="primary",cost={scrap=0,fuel=4,missiles=0,drones=0},effect={"Repair speed x0.8 when non-Mantis","crew share the room."},marker="LAB_MANTIS_INSTALLED"},
        {id="LAB_HIVE_SLASH",name="Claw Slash",kind="secondary",cost={scrap=30,fuel=0,missiles=0,drones=0},effect={"Regular Mantis gain a 15-damage","room slash, twice per jump."},subtype="Regular Mantis"},
        {id="LAB_SUZERAIN_SLAVES",name="Slave Masters",kind="secondary",cost={scrap=30,fuel=0,missiles=0,drones=3},effect={"Each Suzerain or Bishop in a room","doubles Engi repair speed."},subtype="Suzerain / Bishop",blockedExternal="EX_LAB_SUZERAIN_SLAVES"},
    }},
    {key="rock",name="Rockman",short="RCK",req="LIST_CREW_ROCK",fallback={"rock","unique_symbiote","rock_commando","rock_crusader","rock_paladin","rock_elder","rock_outcast","rock_cultist","unique_tuco","unique_ariadne","unique_vortigon","unique_judge_wakeson","easter_brick"},items={
        {id="LAB_ROCK_DOORS",name="Titan Fists",kind="primary",cost={scrap=25,fuel=0,missiles=0,drones=2},effect={"Triple door damage; attacking","drones take double damage."},marker="LAB_ROCK_INSTALLED"},
        {id="LAB_ROCK_SKIN",name="Obsidian Skin",kind="primary",cost={scrap=50,fuel=0,missiles=0,drones=0},effect={"+33% maximum HP; -40% movement","speed."},marker="LAB_ROCK_INSTALLED",blockedExternal="EX_LAB_ROCK_SKIN"},
        {id="LAB_ROCK_SPEED",name="Crumbling Exterior",kind="primary",cost={scrap=25,fuel=3,missiles=0,drones=0},effect={"+75% movement speed; -12% maximum","HP."},marker="LAB_ROCK_INSTALLED"},
        {id="LAB_CULTIST_MIND",name="Unbreaking Faith",kind="secondary",cost={scrap=40,fuel=0,missiles=0,drones=0},effect={"Cultists resist stun and mind","control completely; nearby Rock","allies ignore stun."},subtype="Cultist",blockedExternal="EX_LAB_CULTIST_MIND"},
    }},
    {key="crystal",name="Crystal",short="CRY",req="LIST_CREW_CRYSTAL",fallback={"crystal","crystal_sentinel","crystal_liberator","unique_ruwen","unique_dianesh"},items={
        {id="LAB_CRYSTAL_SUFFOCATION",name="Crystallized Hydrogen",kind="primary",cost={scrap=45,fuel=0,missiles=0,drones=0},effect={"Immune to suffocation."},marker="LAB_CRYSTAL_INSTALLED",blockedExternal="EX_LAB_CRYSTAL_SUFFOCATION"},
        {id="LAB_CRYSTAL_SABOTAGE",name="Hardened Crystals",kind="primary",cost={scrap=40,fuel=0,missiles=3,drones=0},effect={"+75% sabotage speed; -50%","movement speed."},marker="LAB_CRYSTAL_INSTALLED"},
        {id="LAB_CRYSTAL_FIRE",name="Geodification",kind="primary",cost={scrap=30,fuel=2,missiles=0,drones=0},effect={"85% fire resistance; removes","suffocation resistance."},marker="LAB_CRYSTAL_INSTALLED"},
    }},
    {key="slug",name="Slug",short="SLG",req="LIST_CREW_SLUG",fallback={"slug","slug_saboteur","slug_hektar","slug_hektar_box","slug_clansman","slug_ranger","slug_knight","unique_slocknog","unique_irwin","unique_irwin_demon","unique_nights","unique_sylvan","unique_billy","unique_billy_box","dylan","nexus_sylvan_cel","sylvanclan","sylvan1d","sylvanrebel","sylvansans","sylvanleah","sylvanrick","prime","nexus_sylvan_gman","beans"},items={
        {id="LAB_SLUG_STUN",name="Neuron Pathing",kind="primary",cost={scrap=25,fuel=0,missiles=0,drones=0},effect={"75% stun resistance; no skill","loss on cloning."},marker="LAB_SLUG_INSTALLED"},
        {id="LAB_SLUG_BUFF",name="Neural Redirection",kind="primary",cost={scrap=30,fuel=0,missiles=0,drones=1},effect={"+25% combat, sabotage and repair;","removes enemy-ship crew","detection."},marker="LAB_SLUG_INSTALLED"},
        {id="LAB_SLUG_MIND",name="Telepathic Synergies",kind="primary",cost={scrap=25,fuel=0,missiles=0,drones=0},effect={"Room allies become immune to mind","control; room enemies lose their","immunity."},marker="LAB_SLUG_INSTALLED"},
    }},
    {key="shell",name="Shell",short="SHL",req="LIST_CREW_SHELL",fallback={"shell","shell_mechanic","shell_scientist","shell_guardian","shell_radiant","unique_alkali"},items={
        {id="LAB_SHELL_SUFFOCATION",name="Anatomical Gyroscopes",kind="primary",cost={scrap=35,fuel=3,missiles=0,drones=0},effect={"Removes suffocation penalty; -25%","movement speed."},marker="LAB_SHELL_INSTALLED"},
        {id="LAB_SHELL_TELEPATHY",name="Evolutionary Rebranching",kind="primary",cost={scrap=30,fuel=0,missiles=0,drones=0},effect={"Gains Slug-style telepathy."},marker="LAB_SHELL_INSTALLED"},
        {id="LAB_SHELL_SPEED",name="Dextile Shells",kind="primary",cost={scrap=35,fuel=0,missiles=0,drones=0},effect={"+50% movement and healing speed,","including ability healing except","Radiants."},marker="LAB_SHELL_INSTALLED"},
        {id="LAB_GUARDIAN_DEFEND",name="Homeland Defender",kind="secondary",cost={scrap=25,fuel=0,missiles=0,drones=0},effect={"On your ship: 33% less damage","from every source and 50% shorter","ability cooldown."},subtype="Guardian"},
        {id="LAB_MECH_REPAIR",name="Cybernetic Rehabilitation",kind="secondary",cost={scrap=0,fuel=0,missiles=0,drones=5},effect={"Mechanic repair x0.75; post-","ability cooldown rises from 2s to","8s."},subtype="Mechanic"},
        {id="LAB_SCIENTIST_DOT",name="Artificial Radiancy",kind="secondary",cost={scrap=25,fuel=3,missiles=0,drones=0},effect={"Nearby enemies lose 2 HP/s;","Scientists heal 50% slower."},subtype="Scientist"},
    }},
    {key="leech",name="Leech",short="LCH",req="LIST_CREW_LEECH",fallback={"leech","leech_ampere","unique_tonysr","unique_alkram","unique_tyrdeo"},items={
        {id="LAB_LEECH_DOOR",name="Burrows",kind="primary",cost={scrap=25,fuel=0,missiles=3,drones=0},effect={"+50% movement; phases through","doors and lockdowns."},marker="LAB_LEECH_INSTALLED"},
        {id="LAB_LEECH_POWER",name="High Voltage",kind="primary",cost={scrap=30,fuel=2,missiles=0,drones=0},effect={"+1 bonus system power; +50% stun","duration and +33% hazard damage."},marker="LAB_LEECH_INSTALLED"},
        {id="LAB_LEECH_PARASITE",name="Parasitical Dependencies",kind="primary",cost={scrap=50,fuel=0,missiles=0,drones=1},effect={"-60 max HP, combat x0.25; drains","3 HP/s from non-Leech enemies."},marker="LAB_LEECH_INSTALLED"},
    }},
    {key="lanius",name="Lanius",short="LAN",req="LIST_CREW_LANIUS",fallback={"lanius","lanius_welder","lanius_augmented","unique_anointed","unique_eater"},items={
        {id="LAB_LANIUS_RUST",name="Rusting",kind="primary",cost={scrap=25,fuel=4,missiles=0,drones=0},effect={"Double oxygen drain; half","movement speed."},marker="LAB_LANIUS_INSTALLED"},
        {id="LAB_LANIUS_METAL",name="Selective Metalworking",kind="primary",cost={scrap=35,fuel=0,missiles=0,drones=0},effect={"+50% repair and sabotage; -30%","combat damage."},marker="LAB_LANIUS_INSTALLED"},
        {id="LAB_LANIUS_HEALTH",name="Experimental Alloy",kind="primary",cost={scrap=30,fuel=0,missiles=2,drones=0},effect={"+35% maximum HP; oxygen drain","x0.25."},marker="LAB_LANIUS_INSTALLED",blockedExternal="EX_LAB_LANIUS_HEALTH"},
    }},
    {key="ghost",name="Ghost",short="GHO",req="LIST_CREW_GHOST",fallback={"phantom","phantom_alpha","phantom_goul","phantom_goul_alpha","phantom_mare","phantom_mare_alpha","phantom_wraith","phantom_wraith_alpha","unique_dessius","gbeleanor","gbgozer","gbpsych","gbscoleri","gbslimer","gbvinz","gbzuul"},items={
        {id="LAB_GHOST_HEALTH",name="Denser Molecules",kind="primary",cost={scrap=25,fuel=0,missiles=0,drones=0},effect={"+20 maximum HP."},marker="LAB_GHOST_INSTALLED"},
        {id="LAB_GHOST_FIRE",name="Chemical Proliferation",kind="primary",cost={scrap=20,fuel=2,missiles=4,drones=0},effect={"Fires restore health; Gouls heal","at half the rate."},marker="LAB_GHOST_INSTALLED",blockedExternal="EX_LAB_GHOST_FIRE"},
        {id="LAB_GHOST_SPEED",name="Aerodynamic Gases",kind="primary",cost={scrap=15,fuel=5,missiles=0,drones=0},effect={"Double movement speed; -25%","sabotage speed."},marker="LAB_GHOST_INSTALLED"},
        {id="LAB_VAGABOND_STABLE",name="Vagabond Stabilizer",kind="secondary",cost={scrap=25,fuel=4,missiles=0,drones=0},effect={"Vagabond abilities become","manually activated instead of","periodic."},subtype="Vagabond"},
        {id="LAB_PHANTOM_SABOTAGE",name="Non-Corporealism",kind="secondary",cost={scrap=50,fuel=0,missiles=5,drones=0},effect={"New ability: briefly ignore","enemies to repair or sabotage."},subtype="Phantom",blockedExternal="EX_LAB_PHANTOM_SABOTAGE"},
    }},
    {key="morph",name="Morph",short="MOR",req="LIST_CREW_MORPH",fallback={"unique_ooj","blob","blobhuman","blobzoltan","blobrock","blobcrystal","blobmantis","blobfreemantis","blobslug","bloborchid","blobvampweed","blobswarm","blobshell","blobleech","blobhatch","blobspider","blobweaver","bloblizard","blobpony","blobsalt","techno","technoengi","technolanius","technoancient","technoavatar","technobattle","technobattle2","technoboarderion","technorepair","technodoctor","technomanning","technorecon","technoconstructor","technoproducer","technograzier","technoatom","technodirector","technomender","technoroomba","technoa55","technogana","gold","goldsoldier","golddefend","goldcrusader","goldsentinel","goldsuzerain","goldwarlord","goldsabo","goldwelder","goldpraetor","goldcultivator","goldtoxic","goldampere","goldroyal","goldqueen"},items={
        {id="LAB_MORPH_FIRE",name="Neoprene Membrane",kind="primary",cost={scrap=30,fuel=2,missiles=0,drones=0},effect={"Fire immunity replaces","suffocation immunity."},marker="LAB_MORPH_INSTALLED"},
        {id="LAB_MORPH_DOOR",name="Elastic Surface",kind="primary",cost={scrap=25,fuel=2,missiles=0,drones=0},effect={"+60% movement; phases through","doors and lockdowns."},marker="LAB_MORPH_INSTALLED",blockedExternal="EX_LAB_MORPH_DOOR"},
        {id="LAB_MORPH_HEALTH",name="Hulking Mass",kind="primary",cost={scrap=35,fuel=0,missiles=0,drones=0},effect={"+50% maximum HP; -50% movement","speed."},marker="LAB_MORPH_INSTALLED",blockedExternal="EX_LAB_MORPH_HEALTH"},
        {id="LAB_TECHNO_BAY",name="Robotic Mimickry",kind="secondary",cost={scrap=0,fuel=0,missiles=0,drones=3},effect={"Heals Technopaths 6.4 HP/s inside","powered Drone Control."},subtype="Technopath"},
    }},
    {key="spider",name="Spider",short="SPD",req="LIST_CREW_SPIDER",fallback={"spider_hatch","spider","spider_weaver","unique_queen","easter_angel","spider_venom","spider_venom_chaos"},items={
        {id="LAB_SPIDER_WEBS",name="Webbing",kind="primary",cost={scrap=55,fuel=0,missiles=0,drones=3},effect={"All other species in the room","move at half speed."},marker="LAB_SPIDER_INSTALLED",blockedExternal="EX_LAB_SPIDER_WEBS"},
        {id="LAB_SPIDER_SILK",name="Silk Touch",kind="primary",cost={scrap=25,fuel=3,missiles=0,drones=0},effect={"Triple repair speed; -25% combat","damage."},marker="LAB_SPIDER_INSTALLED",blockedExternal="EX_LAB_SPIDER_SILK"},
        {id="LAB_SPIDER_PREDATOR",name="Predatory Instincts",kind="primary",cost={scrap=70,fuel=0,missiles=0,drones=0},effect={"+50% combat and movement; cannot","repair or man systems."},marker="LAB_SPIDER_INSTALLED"},
        {id="OUI_LAB_HATCH",name="Evolve Hatchling",kind="transform",source="spider_hatch",target="spider",cost={scrap=0,fuel=1,missiles=0,drones=0},effect={"Hatchling to adult: 85 HP, 0.25x","repair, 2.3x damage, 1.6x move,","2x healing, 12s control."}},
        {id="OUI_LAB_WEAVER",name="Evolve Adult Spider",kind="transform",source="spider",target="spider_weaver",cost={scrap=0,fuel=1,missiles=0,drones=0},effect={"Adult to Weaver: 95 HP, 1.5x","repair, 2x damage, 0.8x move, 15s","control."}},
    }},
    {key="pony",name="Equinoid",short="EQU",req="LIST_CREW_PONY",fallback={"pony","pony_tamed","easter_sunkist","unique_jerry_pony","ponyc","unique_jerry_pony_crystal","pony_engi","pony_engi_chaos","pony_engi_nano","pony_engi_nano_chaos"},items={
        {id="OUI_LAB_PONY",name="Tame Equinoid",kind="transform",source="pony",target="pony_tamed",cost={scrap=0,fuel=0,missiles=0,drones=3},effect={"Fully controllable, 0.3x repair,","2x firefighting, 3.2x movement,","1.4x damage."}},
    }},
    {key="lizard",name="Lizard",short="LIZ",req="LIST_CREW_LIZARD",fallback={"unique_guntput","unique_metyunt","lizard"},items={
        {id="LAB_LIZARD_STRENGTH",name="Together Strong",kind="primary",cost={scrap=40,fuel=0,missiles=0,drones=0},effect={"+10% combat and repair per allied","Lizard in the room."},marker="LAB_LIZARD_INSTALLED"},
        {id="LAB_LIZARD_TECH",name="Technophobia",kind="primary",cost={scrap=40,fuel=0,missiles=0,drones=3},effect={"Double sabotage and combat vs","rooms with hostile drones;","movement scales with enemy","Shields."},marker="LAB_LIZARD_INSTALLED",blockedExternal="EX_LAB_LIZARD_TECH"},
        {id="LAB_LIZARD_FIRE",name="Cold Blooded",kind="primary",cost={scrap=40,fuel=4,missiles=0,drones=0},effect={"Immune to fire."},marker="LAB_LIZARD_INSTALLED"},
    }},
    {key="ancient",name="Obelisk",short="OBL",req="LIST_CREW_ANCIENT",fallback={"obelisk","obelisk_royal","unique_wither"},items={
        {id="LAB_ANCIENT_MORTAL",name="Mortality Initiatives",kind="primary",cost={scrap=40,fuel=2,missiles=0,drones=2},effect={"+50 maximum HP and +25% combat;","loses fire and suffocation","immunity."},marker="LAB_ANCIENT_INSTALLED"},
        {id="LAB_ANCIENT_NEURAL",name="Advanced Neural Complex",kind="primary",cost={scrap=25,fuel=0,missiles=0,drones=3},effect={"Adjacent-room vision; resistance","to mind control and stun."},marker="LAB_ANCIENT_INSTALLED"},
        {id="LAB_ANCIENT_ONEPUNCH",name="Equalizer",kind="primary",cost={scrap=35,fuel=0,missiles=4,drones=4},effect={"Combat damage x5; other enemies","in the room deal x3 damage."},marker="LAB_ANCIENT_INSTALLED",blockedExternal="EX_LAB_ANCIENT_ONEPUNCH"},
    }},
    {key="cognitive_all",name="Cognitive",short="COG",req="LIST_CREW_COGNITIVE_ALL",fallback={"cognitive","cognitive_automated","cognitive_advanced","cognitive_advanced_automated"},items={
        {id="LAB_COGNITIVE_RAGE",name="Rage Mode",kind="primary",cost={scrap=40,fuel=0,missiles=4,drones=0},effect={"Liberated: phases through doors,","drains 1 power and 3 oxy/s on","enemy ship; +2 HP/s regen."},marker="LAB_COGNITIVE_INSTALLED",blockedExternal="EX_LAB_COGNITIVE_RAGE"},
        {id="LAB_COGNITIVE_FIRE",name="Hazard-proof Systems",kind="primary",cost={scrap=30,fuel=2,missiles=0,drones=0},effect={"Fire and stun immunity; half","toggle cooldown."},marker="LAB_COGNITIVE_INSTALLED"},
        {id="LAB_COGNITIVE_POWER",name="Mobile Batteries",kind="primary",cost={scrap=35,fuel=4,missiles=0,drones=0},effect={"Liberated: +1 system power, 3","HP/s enemy damage; +10% toggle","cooldown."},marker="LAB_COGNITIVE_INSTALLED"},
    }},
}

-- Representative species sprites come from the player's installation.
-- RenderIcon draws the normal appearance of the crew blueprint.
local speciesBlueprints={
    human="human", engi="engi", zoltan="zoltan", orchid="orchid",
    mantis="mantis", rock="rock", crystal="crystal", slug="slug",
    shell="shell", leech="leech", lanius="lanius", ghost="phantom",
    morph="blob", spider="spider", pony="pony", lizard="lizard",
    ancient="obelisk", cognitive_all="cognitive"
}
local crewIconCache={}
local function crewCategoryIcon(c,a)
    local id=speciesBlueprints[c.key]
    if not id then return false end
    local bp=crewIconCache[id]
    if bp==nil then
        local ok,value=pcall(function()
            return Hyperspace.Blueprints:GetCrewBlueprint(id)
        end)
        bp=ok and value or false
        crewIconCache[id]=bp
        if not bp then diagnostic("Crew icon unavailable: "..id.." (text fallback)") end
    end
    if not bp then return false end
    local gl=Graphics.CSurface
    -- Draw the native icon with its origin at the selector's center.
    gl.GL_PushMatrix()
    local ok,err=pcall(function()
        gl.GL_Translate(a.x+a.w/2,a.y+a.h/2-1)
        gl.GL_Scale(0.85,0.85,1)
        gl.GL_SetColor(color(1,1,1))
        bp:RenderIcon(1.0)
    end)
    gl.GL_PopMatrix()
    gl.GL_SetColor(color(1,1,1))
    if not ok then
        crewIconCache[id]=false
        diagnostic("Crew icon unavailable: "..id.." (text fallback): "..tostring(err))
    end
    return ok
end

local facility={key="facility",name="Laboratory",short="LAB",items={
    {id="LAB_INSTALLED",name="Install Crew Lab",kind="install",
     cost={scrap=30,fuel=3,missiles=2,drones=3},
     effect={"Unlocks primary species research.","Medbay Lv 2: free installation."}},
    {id="LAB_UPGRADE",name="Upgrade Crew Lab",kind="upgrade",
     cost={scrap=25,fuel=2,missiles=0,drones=2},
     effect={"Unlocks secondary crew research.","Medbay Lv 3: free upgrade."}}
}}
local selected="facility"
local offset=0
local order,records={},{}
local pendingTransform=nil
local drawnKey=nil
local resKeys={"scrap","fuel","missiles","drones"}
local zero={scrap=0,fuel=0,missiles=0,drones=0}
local function labAccent() return color(0.53,0.77,0.97) end
for _,cat in ipairs(species) do
    for _,u in ipairs(cat.items) do u.category=cat end
end
for _,u in ipairs(facility.items) do u.category=facility end

-- Use real blueprint IDs and raw counts to distinguish external augments
-- from equivalent internally installed research.
-- PUBLIC CREW LAB COMPATIBILITY
-- Register a new species with its LIST_CREW_* blueprint list (or an exact
-- crew blueprint ID), fallback IDs, representative iconBlueprint and items.
-- Primary research shares one marker per species; secondary research
-- requires Laboratory level 2. All augments/markers must already be
-- defined by the compatibility mod, without a HIDDEN prefix in these IDs.
-- Existing species may be extended with registerResearch(speciesKey, item).
--
-- Example (run in a separate compatibility script, not in this file):
-- local api = mods and mods.onboard_ui
-- if not api or api.apiVersion ~= 1 then return end
-- local ok, err = api.registerSpecies{
--     key="myaddon_species", name="Example Species", short="EXR",
--     req="LIST_CREW_MYADDON", fallback={"myaddon_crew"},
--     iconBlueprint="myaddon_crew",
--     items={
--         {id="MYADDON_LAB_PRIMARY", name="Example Primary", kind="primary",
--          marker="MYADDON_LAB_INSTALLED", cost={scrap=30},
--          effect={"Describe the primary research effect."}},
--         {id="MYADDON_LAB_SECONDARY", name="Example Secondary", kind="secondary",
--          subtype="Example Species", cost={fuel=2},
--          effect={"Describe the secondary research effect."}}
--     }
-- }
-- if not ok then log(err) end
do
    local speciesByKey={}
    for _,cat in ipairs(species) do
        speciesByKey[cat.key]=cat
        for _,u in ipairs(cat.items) do
            EXT.ids[u.id]="research"
            if u.marker then EXT.ids[u.marker]="marker:"..cat.key end
        end
    end
    for _,u in ipairs(facility.items) do EXT.ids[u.id]="facility" end

    local function currentMarker(cat)
        for _,u in ipairs(cat.items) do
            if u.kind=="primary" then return u.marker end
        end
    end
    local function newResearch(cat,def,pending)
        EXT.check(type(def)=="table","research must be a table")
        local id=EXT.id(def.id,"research.id")
        EXT.claim(id,"research",pending)
        EXT.check(def.kind=="primary" or def.kind=="secondary",
            "research.kind must be primary or secondary")
        local u={id=id,name=EXT.text(def.name,"research.name"),kind=def.kind,
            cost=EXT.cost(def.cost,true),effect=EXT.copyStrings(def.effect,"research.effect",1,6,false),
            category=cat}
        if def.kind=="primary" then
            local marker=EXT.id(def.marker,"research.marker")
            local role="marker:"..cat.key
            EXT.check(not currentMarker(cat) or currentMarker(cat)==marker,
                "all primary research in a species must share its existing marker")
            EXT.check(not EXT.ids[marker] or EXT.ids[marker]==role,"marker ID belongs to another entry: "..marker)
            EXT.check(not pending[marker] or pending[marker]==role,"duplicate marker ID: "..marker)
            pending[marker]=role
            u.marker=marker
        else
            EXT.check(def.marker==nil,"secondary research must not install a primary marker")
            u.subtype=EXT.text(def.subtype or cat.name,"research.subtype")
        end
        if def.blockedExternal~=nil then
            u.blockedExternal=EXT.id(def.blockedExternal,"research.blockedExternal")
            EXT.check(u.blockedExternal~=u.id,"blockedExternal cannot equal the research augment")
        end
        return u
    end

    EXT.api.registerSpecies=EXT.wrap(function(spec)
        EXT.check(type(spec)=="table","species definition must be a table")
        local key=EXT.id(spec.key,"species.key")
        EXT.check(key~="facility" and not speciesByKey[key],"duplicate lab category key: "..key)
        local cat={key=key,name=EXT.text(spec.name,"species.name"),
            short=EXT.text(spec.short,"species.short"),req=EXT.id(spec.req,"species.req"),
            fallback=EXT.copyStrings(spec.fallback or {},"species.fallback",0,128,true),items={}}
        EXT.check(#cat.short<=4,"species.short must contain at most four characters")
        local icon=spec.iconBlueprint or cat.fallback[1]
        if icon~=nil then icon=EXT.id(icon,"species.iconBlueprint") end
        local pending={}
        for _,def in ipairs(EXT.sequence(spec.items,"species.items",1,10)) do
            cat.items[#cat.items+1]=newResearch(cat,def,pending)
        end
        species[#species+1]=cat
        speciesByKey[key]=cat
        speciesBlueprints[key]=icon
        EXT.publish(pending)
    end)
    EXT.api.registerResearch=EXT.wrap(function(key,def)
        local cat=speciesByKey[EXT.id(key,"species key")]
        EXT.check(cat~=nil,"unknown species: "..key)
        EXT.check(#cat.items<10,"species already has ten research cards")
        local pending={}
        local u=newResearch(cat,def,pending)
        cat.items[#cat.items+1]=u
        EXT.publish(pending)
    end)
end

local function actual(ship,id)
    local hidden,visible=rawAugCount("HIDDEN "..id),rawAugCount(id)
    if hidden~=nil and visible~=nil then return hidden+visible end
    return ship:HasAugmentation(id)
end
local function pendingAug(id)
    for _,tx in ipairs(order) do
        for _,aug in ipairs(tx.augs) do if aug==id then return true end end
    end
    return false
end
local function hasLabAug(ship,id)
    return actual(ship,id)>0 or pendingAug(id)
end
local function hasSpecies(ship,cat)
    if not cat.req then return true end
    -- Match LIST_CREW_* event requirements; prefer the engine's actual
    -- list when available to include additional addons.
    if hasEquipment(ship,cat.req) then return true end
    if not cat.runtimeList then
        local ok,ids=pcall(function()
            local v=Hyperspace.Blueprints:GetBlueprintList(cat.req)
            local items={}
            for i=0,v:size()-1 do items[#items+1]=v[i] end
            return items
        end)
        cat.runtimeList=ok and #ids>0 and ids or cat.fallback
    end
    for _,id in ipairs(cat.runtimeList) do
        if hasEquipment(ship,id) then return true end
    end
    return false
end
local function ownsPrimary(ship,u,virtual)
    local function owns(id)
        return actual(ship,id)>0 or (virtual and pendingAug(id))
    end
    if owns(u.marker) then return true end
    for _,other in ipairs(u.category.items) do
        if other.kind=="primary" and owns(other.id) then return true end
    end
    return false
end
local function heldByCategory(cat)
    for _,tx in ipairs(order) do if tx.item.category==cat then return true end end
    return false
end
local function visibleCategoriesLab(ship)
    local visible={facility}
    if hasLabAug(ship,"LAB_INSTALLED") then
        for _,cat in ipairs(species) do
            if hasSpecies(ship,cat) or heldByCategory(cat) then
                visible[#visible+1]=cat
            end
        end
    else
        -- Pending research remains cancelable even if another addon changes
        -- the requirements before confirmation.
        for _,cat in ipairs(species) do
            if heldByCategory(cat) then visible[#visible+1]=cat end
        end
    end
    return visible
end
local function visibleItems(ship,cat)
    local items={}
    for _,u in ipairs(cat.items) do
        if u.kind~="transform" or hasEquipment(ship,u.source) or records[u.id] then
            items[#items+1]=u
        end
    end
    return items
end
local function labPrice(ship,u)
    if u.kind=="install" or u.kind=="upgrade" then
        if hasEquipment(ship,"unique_alkali") then
            return zero,"Free (Alkali)"
        elseif realSystemLevel(ship,5)>=(u.kind=="install" and 2 or 3) then
            return zero,"Free (Medbay)"
        end
    end
    return u.cost,nil
end
local function conflicts(ship,u,virtual)
    if u.kind=="primary" and ownsPrimary(ship,u,virtual) then
        return "PRIMARY SLOT OCCUPIED"
    end
    if u.blockedExternal and hasEquipment(ship,u.blockedExternal) then
        return "EXTERNAL VERSION PRESENT"
    end
end
local function transformAPI()
    local ok,v=pcall(function() return Hyperspace.CustomEventsParser.GetInstance() end)
    return ok and v~=nil
end
local function status(ship,u)
    if u.kind~="transform" and actual(ship,u.id)>0 then return false,"INSTALLED" end
    if records[u.id] or pendingAug(u.id) then return false,"RESERVED" end
    if Hyperspace.App.gui.dangerLocation or ship.bJumping then return false,"NOT SAFE" end
    if u.kind~="install" and not hasLabAug(ship,"LAB_INSTALLED") then return false,"REQUIRES CREW LAB" end
    if not hasSpecies(ship,u.category) then return false,"REQUIRES SPECIES ONBOARD" end
    local conflict=conflicts(ship,u,true)
    if conflict then return false,conflict,true end
    if u.kind=="secondary" and not hasLabAug(ship,"LAB_UPGRADE") then return false,"REQUIRES LAB LEVEL 2" end
    if u.kind=="transform" then
        if not hasEquipment(ship,u.source) then return false,"REQUIRES MATCHING CREW" end
        if pendingTransform then return false,"TRANSFORMATION ALREADY QUEUED" end
        for _,tx in ipairs(order) do
            if tx.item.kind=="transform" then return false,"ONE TRANSFORMATION PER VISIT" end
        end
        if not transformAPI() then return false,"NATIVE EVENT UNAVAILABLE" end
    end
    local price=labPrice(ship,u)
    if not hasResources(ship,price) then return false,"NOT ENOUGH RESOURCES" end
    return true,"AVAILABLE",false,price
end
local function adjustHold(price,direction)
    local vars=Hyperspace.playerVariables
    for _,k in ipairs(resKeys) do
        local key="oui_lab_hold_"..k
        if price[k]>0 then vars[key]=math.max(0,(vars[key] or 0)+direction*price[k]) end
    end
end
local function reserve(ship,u)
    local ok,reason,_,price=status(ship,u)
    if not ok or not sessionOpen then feedback(reason,false); return false end
    local augs={}
    if u.kind~="transform" then
        augs[1]=u.id
        if u.marker then augs[2]=u.marker end
        if u.kind=="install" and hasEquipment(ship,"unique_alkali") and actual(ship,"LAB_UPGRADE")==0 then
            augs[2]="LAB_UPGRADE"
        end
    end
    changeResources(ship,price,-1); adjustHold(price,1)
    local tx={item=u,price=price,augs=augs}
    order[#order+1]=tx; records[u.id]=tx
    diagnostic("Lab reserved: "..u.id)
    return true
end
local function refundStatus(u)
    local tx=records[u.id]
    if not tx then return false,"NO PENDING RESEARCH" end
    if u.kind=="install" then
        if #order>1 then return false,"UNDO LAB RESEARCH FIRST" end
    elseif u.kind=="upgrade" then
        for _,other in ipairs(order) do
            if other.item.kind=="secondary" then return false,"UNDO SECONDARY RESEARCH FIRST" end
        end
    end
    return true,"UNDO RESEARCH"
end
local function refundLab(ship,u)
    if not sessionOpen then return false end
    local allowed,reason=refundStatus(u)
    if not allowed then feedback(reason,false); return false end
    local tx=records[u.id]
    changeResources(ship,tx.price,1); adjustHold(tx.price,-1)
    for i,t in ipairs(order) do
        if t==tx then table.remove(order,i); break end
    end
    records[u.id]=nil
    diagnostic("Lab refunded: "..u.id)
    return true
end
function LAB.undo(ship)
    local changed=false
    for i=#order,1,-1 do
        if refundLab(ship,order[i].item) then changed=true end
    end
    return changed
end

-- Recheck current inventory, dependencies and crew before confirmation.
-- Preserve the price actually paid.
local function canCommit(ship,u)
    if Hyperspace.App.gui.dangerLocation or ship.bJumping then return false end
    if u.kind~="transform" and actual(ship,u.id)>0 then return false end
    if u.kind=="install" then return true end
    if actual(ship,"LAB_INSTALLED")==0 or not hasSpecies(ship,u.category) then return false end
    if conflicts(ship,u,false) then return false end
    if u.kind=="secondary" and actual(ship,"LAB_UPGRADE")==0 then return false end
    if u.kind=="transform" and (not hasEquipment(ship,u.source) or not transformAPI()) then return false end
    return true
end
local function rollbackAug(ship,id,base)
    -- Lab IDs are single-copy augments. Do not change prior levels.
    if actual(ship,id)>base then pcall(function() ship:RemoveAugmentation("HIDDEN "..id) end) end
    for _=1,base do
        if actual(ship,id)>=base then break end
        pcall(function() ship:AddAugmentation("HIDDEN "..id) end)
    end
    return actual(ship,id)==base
end
local function commitAugs(ship,tx)
    local added={}
    for _,id in ipairs(tx.augs) do
        local base=actual(ship,id)
        if base==0 then
            pcall(function() ship:AddAugmentation("HIDDEN "..id) end)
            if actual(ship,id)~=base+1 then
                rollbackAug(ship,id,base)
                for i=#added,1,-1 do
                    if not rollbackAug(ship,added[i],0) then diagnostic("Lab rollback failed: "..added[i]) end
                end
                return false
            end
            added[#added+1]=id
        end
    end
    if tx.item.kind=="primary" then
        local vars=Hyperspace.playerVariables
        vars.loc_lab_upgrades=(vars.loc_lab_upgrades or 0)+1
    end
    return true
end
function LAB.commit(ship)
    if not ship then order={}; records={}; return end
    for _,tx in ipairs(order) do
        local u=tx.item
        if canCommit(ship,u) then
            if u.kind=="transform" then
                -- Use the native transformRace event on the next tick,
                -- outside the render stack and ship menu.
                pendingTransform=tx
            elseif commitAugs(ship,tx) then
                adjustHold(tx.price,-1)
                diagnostic("Lab committed: "..u.id)
            else
                changeResources(ship,tx.price,1); adjustHold(tx.price,-1)
                diagnostic("Lab install failed, refunded: "..u.id)
            end
        else
            changeResources(ship,tx.price,1); adjustHold(tx.price,-1)
            diagnostic("Lab requirements changed, refunded: "..u.id)
        end
    end
    order={}; records={}; drawnKey=nil
end
function LAB.reset()
    order={}; records={}; pendingTransform=nil
    selected="facility"; offset=0; drawnKey=nil
    crewIconCache={}
end
function LAB.recover(ship)
    if not ship or #order>0 or pendingTransform then return end
    local vars=Hyperspace.playerVariables
    local price={}
    local any=false
    for _,k in ipairs(resKeys) do
        price[k]=math.max(0,vars["oui_lab_hold_"..k] or 0)
        any=any or price[k]>0
    end
    if any then
        changeResources(ship,price,1); adjustHold(price,-1)
        diagnostic("Recovered unconfirmed lab resources")
    end
end
local function settleTransform(ship,success,reason)
    local tx=pendingTransform
    pendingTransform=nil
    if not success then changeResources(ship,tx.price,1) end
    adjustHold(tx.price,-1)
    Hyperspace.playerVariables.oui_lab_transform_done=0
    diagnostic(success and ("Lab transformed: "..tx.item.id)
        or ("Lab transformation cancelled, refunded: "..tostring(reason)))
end
function LAB.busy() return pendingTransform~=nil end
function LAB.tick(ship)
    if not pendingTransform or not ship then return end
    local tx=pendingTransform
    local gui=Hyperspace.App.gui
    local vars=Hyperspace.playerVariables
    if tx.dispatched then
        -- Some game loads complete the event on a later frame.
        -- Do not refund while an event dialogue is active.
        if (vars.oui_lab_transform_done or 0)>0 then
            settleTransform(ship,true)
        elseif not sessionOpen and not gui.menu_pause and not gui.choiceBoxOpen and not gui.event_pause then
            tx.wait=(tx.wait or 0)+1
            if tx.wait>=3 then settleTransform(ship,false,"no completion marker") end
        end
        return
    end
    if sessionOpen or gui.menu_pause or gui.choiceBoxOpen or gui.event_pause then return end
    if not canCommit(ship,tx.item) then
        settleTransform(ship,false,"requirements changed")
        return
    end
    vars.oui_lab_transform_done=0
    tx.dispatched=true
    local ok,err=pcall(function()
        Hyperspace.CustomEventsParser.GetInstance():LoadEvent(
            Hyperspace.App.world,tx.item.id,false,-1)
    end)
    -- The custom event marks successful execution. Do not charge twice:
    -- the resources were already reserved from the card.
    if (vars.oui_lab_transform_done or 0)>0 then
        settleTransform(ship,true)
    elseif not ok then
        settleTransform(ship,false,err)
    end
end

local function colorPrice(ship,u,x,y,c)
    local price,free=labPrice(ship,u)
    if free then left(FONT_BODY,x,y+4,free,c) else drawPrice(price,x,y,c) end
end
local function typeLabel(u)
    if u.kind=="primary" then return "PRIMARY"
    elseif u.kind=="secondary" then return "SECONDARY: "..u.subtype
    elseif u.kind=="transform" then return "TRANSFORMATION"
    else return u.kind=="install" and "LAB LEVEL 1" or "LAB LEVEL 2" end
end
local function labDetails(ship,u,p)
    local info=infoPanel(p,u.name)
    info.line(typeLabel(u),p.muted)
    info.gap()
    for _,line in ipairs(u.effect) do info.line(line,p.white) end
    if (u.kind=="install" or u.kind=="upgrade") and hasEquipment(ship,"unique_alkali") then
        info.line(u.kind=="install" and "Alkali: both lab levels for free."
            or "Alkali: free upgrade.",p.white)
    end
    local available,reason=status(ship,u)
    local pending=records[u.id]~=nil or pendingAug(u.id)
    info.gap()
    if u.kind=="primary" then
        info.line("One primary per species.",p.muted)
    elseif u.kind=="transform" then
        info.line("Transforms one matching crew.",p.muted)
    elseif u.kind=="install" then
        info.line("Level 1 unlocks primary research.",p.muted)
    elseif u.kind=="upgrade" then
        info.line("Level 2 unlocks secondary research.",p.muted)
    end
    local price,free=labPrice(ship,u)
    info.cost("COST:",price,available and p.white or p.muted,free)
    if detailReason(available,reason) then info.line(reason,p.red) end
    if pending then
        local canRefund,refundReason=refundStatus(u)
        info.gap()
        if canRefund then info.line("Right-click to cancel.",p.muted)
        elseif records[u.id] then info.line(refundReason,p.red)
        else
            info.line(hasEquipment(ship,"unique_alkali")
                and "Included with Alkali installation."
                or "Included with lab installation.",p.muted)
        end
    elseif u.kind=="primary" and available then
        info.line("Locks other primary choices.",p.muted)
    end
    info.draw()
end
local function changeLabPage(visible,direction)
    local nextOffset,key=nextCategoryPage(visible,offset,direction)
    if nextOffset==nil then return false end
    offset,selected=nextOffset,key
    return true
end
-- Lab: each research option has a single level. Use two shorter columns
-- with the indicator in the corner and the price on the second line.
-- Internal Upgrades cards retain their own dimensions.
local function labCardArea(index)
    return {x=350+((index-1)%2)*280,
        y=210+math.floor((index-1)/2)*66,w=270,h=58}
end
function LAB.draw(ship,mouse)
    local p=palette(); local accent=labAccent()
    local visible=visibleCategoriesLab(ship)
    local cat=findCategory(visible,selected) or facility
    selected=cat.key; offset=pageForCategory(visible,selected) or 0
    drawnKey=cat.key
    center(FONT_TITLE,626,135,"CREW LAB",color(0.10,0.17,0.23))
    local canPage=maxOffset(visible)>0
    drawArrow(PREV_CATEGORY,-1,canPage,mouse,p); drawArrow(NEXT_CATEGORY,1,canPage,mouse,p)
    local hoverKey=nil
    if canPage and inside(mouse.x,mouse.y,PREV_CATEGORY) then hoverKey="lab:prev"
    elseif canPage and inside(mouse.x,mouse.y,NEXT_CATEGORY) then hoverKey="lab:next" end
    local hoveredCat,hovered
    for slot=1,CATEGORY_SLOTS do
        local c=visible[offset+slot]; if not c then break end
        local a=categoryArea(slot)
        local open=c.key==selected
        local over=inside(mouse.x,mouse.y,a)
        skinButton(a,true,over,open and accent or p.edge,
            (open or over) and p.hover or p.panel,open)
        if not ((c.key=="facility" and skinSpecial("lab",a)) or crewCategoryIcon(c,a)) then
            center(FONT_BODY,a.x+a.w/2,a.y+10,c.short,open and p.white or p.muted)
        end
        if over then hoveredCat=c; hoverKey="lab:category:"..c.key end
    end
    local items=visibleItems(ship,cat)
    for i,u in ipairs(items) do
        local a=labCardArea(i); local over=inside(mouse.x,mouse.y,a)
        local available,_,conflict=status(ship,u)
        local pending=records[u.id]~=nil or pendingAug(u.id)
        local owned=u.kind~="transform" and actual(ship,u.id)>0
        local canRefund=refundStatus(u)
        local actionable=available or canRefund
        skinButton(a,actionable,over,
            over and accent or p.edge,over and p.blue or (actionable and p.panel or p.dim))
        drawTitle(a.x+10,a.y+7,u.name,a.w-54)
        colorPrice(ship,u,a.x+10,a.y+27,available and p.white or p.muted)
        local indicator=owned and p.green or (pending and p.amber or (conflict and p.red or p.dim))
        local state=owned and "installed" or (pending and "pending" or (conflict and "blocked" or "empty"))
        skinLevel(state,{x=a.x+a.w-38,y=a.y+6,w=32,h=16},
            conflict and p.red or p.edge,indicator)
        if u.kind=="primary" or u.kind=="secondary" or u.kind=="transform" then
            center(FONT_BODY,a.x+a.w-48,a.y+34,u.kind=="transform" and "TRANSFORM" or u.kind:upper(),
                u.kind=="primary" and accent or p.muted)
        end
        if over then hovered=u; if actionable then hoverKey="lab:item:"..u.id end end
    end
    if #items==0 then center(FONT_BODY,626,250,"No eligible crew for research.",p.muted) end
    if UNDO.draw(mouse) then hoverKey="undo:"..currentTab end
    hoverSound(hoverKey)
    if hovered then labDetails(ship,hovered,p)
    elseif hoveredCat then
        local a={x=940,y=121,w=316,h=86}
        skinPanel(a,p)
        drawTitle(954,138,hoveredCat.name,a.w-28)
        left(FONT_BODY,954,166,#visibleItems(ship,hoveredCat).." research options",p.muted)
    end
    -- Snapshot of rendered rows: a disappearing crew must not shift a
    -- click from one card to another between render and input.
    LAB.drawnItems={}
    for i,u in ipairs(items) do LAB.drawnItems[i]=u.id end
end
function LAB.click(ship,x,y,isRefund)
    local visible=visibleCategoriesLab(ship)
    if inside(x,y,PREV_CATEGORY) then
        if not isRefund and changeLabPage(visible,-1) then playNativeSound(SOUND_SELECT) end
        return Defines.Chain.PREEMPT
    elseif inside(x,y,NEXT_CATEGORY) then
        if not isRefund and changeLabPage(visible,1) then playNativeSound(SOUND_SELECT) end
        return Defines.Chain.PREEMPT
    end
    for slot=1,CATEGORY_SLOTS do
        local c=visible[offset+slot]; if not c then break end
        if inside(x,y,categoryArea(slot)) then
            if not isRefund then selected=c.key; playNativeSound(SOUND_SELECT) end
            return Defines.Chain.PREEMPT
        end
    end
    local cat=findCategory(visible,selected)
    if not cat or cat.key~=drawnKey or pageForCategory(visible,selected)~=offset then
        return Defines.Chain.CONTINUE
    end
    for i,u in ipairs(visibleItems(ship,cat)) do
        if inside(x,y,labCardArea(i)) then
            if not LAB.drawnItems or LAB.drawnItems[i]~=u.id then
                playNativeSound(SOUND_FAIL); return Defines.Chain.PREEMPT
            end
            local success
            if isRefund then success=refundLab(ship,u)
            else success=reserve(ship,u) end
            playNativeSound(success and (isRefund and SOUND_UNDO or SOUND_BUY) or SOUND_FAIL)
            return Defines.Chain.PREEMPT
        end
    end
    return Defines.Chain.CONTINUE
end
end

-- MISSION REPORT (read-only game records, with separate unread markers).
-- Load the already patched MV event file via the HS 1.23.2 resource API.
-- The original event choices are the canonical data: labels, exact signed
-- requirements/ranges, and lore. Never execute events or change MV flags.
-- Only our namespaced per-run variables record whether a card was read.
local REPORT={}
do
local categories={
    {title="Reputation",event="STORAGE_CHECK_STATUS_NOTORIETY"},
    {title="Bosses",event="STORAGE_CHECK_STATUS_BOSS"},
    {title="Renegades",event="STORAGE_CHECK_STATUS_MV"},
    {title="Crew",event="STORAGE_CHECK_STATUS_CREW"},
    {title="Transports",event="STORAGE_CHECK_STATUS_LOOT"},
    {title="Extras",event="OUI_REPORT_EXTRAS"},
}
local SOURCE="data/events_special_storage.xml"
local catalog=nil
-- Reputation variants are grouped by the original MV variable. A zero
-- value stays hidden until that faction has previously appeared in this
-- run; an already recorded faction can subsequently return to neutral.
local reputationGroups={}
-- These three factions use positive reputation (rather than positive
-- notoriety). Invert the visual severity bands, not the saved MV value.
-- Add any custom positive-reputation variable to this table.
local positiveReputation={rep_comb_smuggler=true,rep_comb_merc=true,rep_comb_slaver=true}
local selected,page,focus,detailPage=1,0,nil,0
local frameState=nil
local DETAIL_LINES=19
-- Two columns in every category. Large hull cards need two rows; crew
-- cards have a portrait column; reputation keeps the compact list.
local layouts={
    {size=10,h=55,step=61,kind="reputation"},
    {size=4,h=146,step=151,kind="ship"},
    {size=4,h=146,step=151,kind="ship"},
    {size=6,h=96,step=101,kind="crew"},
    {size=4,h=146,step=151,kind="ship"},
    {size=8,h=70,step=75,kind="extra"},
}
-- Reference existing MV hull graphics by their verified blueprint img
-- stems. Enemy hulls normally live in ships_glow/ or ships_noglow/;
-- ship/ is the player hull fallback. Do not redistribute artwork.
-- Add a custom report flag here to give its record a hull sprite.
-- For MV encounters sharing a variable across variants, use a canonical
-- encounter hull. DA-SR 12 draws a representative stealth destroyer
-- from its original random stealth ship list.
local shipImages={
    ach_boss_mfkgunboat="mu_rebel_artillery_selite",
    ach_boss_construction="boss_3",
    ach_boss_engineermother="mu_engineer_mothership",
    ach_boss_autodread="mu_auto_dread",
    ach_boss_cura="mu_estate_cruiser",
    ach_boss_stealth="mu_stealth_destroyer",
    ach_boss_mildread="mu_militia_dread",
    ach_boss_milcruiser="mu_militia_cruiser",
    ach_boss_harmony="mu_engi_cruiser",
    ach_boss_osmian="mu_osmian_cruiser",
    ach_boss_zone="mu_zonekeeper",
    ach_boss_monkprophet="mu_zoltan_prophet",
    ach_boss_orchidcruiser="mu_orchid_cruiser",
    ach_boss_vampcruiser="mu_cultivator_cruiser",
    ach_boss_donut="mu_shell_donut",
    ach_boss_delta="mu_shell_lab_alpha",
    ach_boss_morph="mu_morph_cruiser",
    ach_boss_rockcruiser="mu_rock_cruiser_boss",
    ach_boss_lostsun="mu_lostsun_cruiser",
    ach_boss_vortigon="mu_cultist_boss",
    ach_boss_kazaaak="mu_mantis_cruiser",
    ach_boss_bishop="mu_bishop_cruiser",
    ach_boss_suzzycruiser="mu_suzerain_cruiser",
    ach_boss_dianesh="mu_crystal_cruiser",
    ach_boss_pleasurebarge="mu_pleasure_barge",
    ach_boss_hacker="mu_hacker_cruiser",
    ach_boss_slocknog="mu_slug_cruiser",
    ach_boss_nights="mu_black_raven",
    ach_boss_clancruiser="mu_clan_cruiser",
    ach_boss_hektarloyalty="mu_hektar_boss",
    ach_boss_cealaformer="mu_coalition_cealaformer",
    ach_boss_turban="mu_coalition_cruiser",
    ach_boss_beaconeater="mu_lanius_beacon_eater",
    ach_boss_augcruiser="mu_aug_cruiser",
    ach_boss_deathbringer="mu_angel_death",
    ach_boss_tuco="mu_tuco",
    ach_boss_smugglergun="mu_smuggler_gunboat",
    ach_boss_a55="mu_a5540l3",
    ach_boss_ghostflag="mu_ghost_flagship",
    ach_boss_salvager="mu_dynasty_salvager",
    ach_boss_salt="mu_salt_cruiser",
    ach_boss_casino="mu_casino_enforcer",
    ach_boss_brood="mu_brood_cruiser",
    ach_boss_leechdread="mu_leech_dread",
    ach_boss_revcruiser="mu_leech_cruiser_alkram",
    ach_boss_dread="mu_ancient_dreadnaught",
    ach_boss_royaldread="mu_royal_dreadnaught",
    ach_mv_kestrel="mt_boss_kestrel",
    ach_mv_fed="mt_boss_fed",
    ach_mv_stealth="mt_boss_stealth",
    ach_mv_engineer="mt_boss_engineer",
    ach_mv_mvrebel="mt_boss_mvrebel",
    ach_mv_tuco="mt_boss_tuco",
    ach_mv_engi="mt_boss_engi",
    ach_mv_separatist="mt_boss_separatist",
    ach_mv_zoltan="mt_boss_zoltan",
    ach_mv_monk="mt_boss_monk",
    ach_mv_dusk="mt_boss_duskbringer",
    ach_mv_mantis="mt_boss_mantis",
    ach_mv_freeman="mt_boss_freemantis",
    ach_mv_rock="mt_boss_rock",
    ach_mv_lostsun="mt_boss_lostsun",
    ach_mv_crystal="mt_boss_crystal",
    ach_mv_slug="mt_boss_slug",
    ach_mv_clan="mt_boss_clansmen",
    ach_mv_lanius="mt_boss_lanius",
    ach_mv_orchid="mt_boss_orchid",
    ach_mv_vampweed="mt_boss_vampweed",
    ach_mv_shell="mt_boss_shell",
    ach_mv_leech="mt_boss_leech",
    ach_mv_coalition="mt_boss_coalition",
    ach_mv_equinoid="mts_boss_horse",
    ach_mv_mfk="mts_boss_mfk",
    ach_mv_spider="mts_boss_spider",
    ach_mv_angel="mts_boss_angel",
    ach_mv_osmian="mts_boss_osmian",
    ach_mv_salt="mts_boss_salt",
    ach_mv_sylvan="mts_boss_sylvan",
    ach_mv_hektar="mts_boss_hektar",
    ach_mv_morph="mts_boss_morph",
    ach_trans_union="mu_union_transport",
    ach_trans_militia="mu_militia_transport",
    ach_trans_fed="mu_fed_transport",
    ach_trans_rebel="mu_rebel_transport",
    ach_trans_jerry="mu_rebel_transport",
    ach_trans_auto="mu_auto_transport",
    ach_trans_stargrove="mu_ghost_siren_transport",
    ach_trans_engi="mu_engi_transport_a",
    ach_trans_separatist="mu_engi_transport_b",
    ach_trans_zoltan="mu_zoltan_transport",
    ach_trans_duskbringer="mu_dusk_transport",
    ach_trans_mantis="mu_mantis_transport",
    ach_trans_freemantis="mu_freemantis_transport_elite",
    ach_trans_orchid="mu_orchid_transport",
    ach_trans_vampweed="mu_vampweed_transport",
    ach_trans_dynasty="mu_dynasty_transport",
    ach_trans_crystal="mu_crystal_transport_a",
    ach_trans_rock="mu_rock_transport",
    ach_trans_lostsun="mu_lostsun_transport",
    ach_trans_slug="mu_slug_transport_a",
    ach_trans_clan="mu_clan_hauler",
    ach_trans_shell="mu_shell_transport",
    ach_trans_coalition="mu_coalition_transport",
    ach_trans_lanius="mu_lanius_transport_a",
    ach_trans_leech="mu_leech_transport",
    ach_trans_aug="mu_aug_transport",
    ach_trans_ancient="mu_ancient_transport",
    ach_trans_royal="mu_royal_transport",
    ach_trans_cultist="mu_cultist_transport",
    ach_trans_hektar="mu_hektar_transport",
    ach_trans_estate="mu_estate_cargo",
}
-- Add custom crew record flags here, mapped to their actual crewBlueprint
-- name. Both Symbiote profiles share the one combined crew blueprint.
local crewBlueprints={
    ach_crew_haynes="unique_haynes",
    ach_crew_tully="unique_tully",
    ach_crew_a55="a55",
    ach_crew_jerry="unique_jerry",
    ach_crew_ellie="unique_ellie",
    ach_crew_stephan="unique_ellie_stephan",
    ach_crew_turzil="unique_turzil",
    ach_crew_symbiote="unique_symbiote",
    ach_crew_anurak="unique_anurak",
    ach_crew_devorak="unique_devorak",
    ach_crew_mafan="unique_mafan",
    ach_crew_freddy="unique_freddy",
    ach_crew_kazaaak="unique_kaz",
    ach_crew_ariadne="unique_ariadne",
    ach_crew_vortigon="unique_vortigon",
    ach_crew_tuco="unique_tuco",
    ach_crew_dianesh="unique_dianesh",
    ach_crew_ruwen="unique_ruwen",
    ach_crew_nights="unique_nights",
    ach_crew_slocknog="unique_slocknog",
    ach_crew_irwin="unique_irwin",
    ach_crew_billy="unique_billy",
    ach_crew_sylvan="unique_sylvan",
    ach_crew_beacon="unique_eater",
    ach_crew_anointed="unique_anointed",
    ach_crew_dessius="unique_dessius",
    ach_crew_mayeb="unique_mayeb",
    ach_crew_ivar="unique_ivar",
    ach_crew_tyerel="unique_tyerel",
    ach_crew_alkali="unique_alkali",
    ach_crew_alkram="unique_alkram",
    ach_crew_tyrdeo="unique_tyrdeo",
    ach_crew_tony="unique_tonysr",
    ach_crew_obyn="unique_obyn",
    ach_crew_aenwithe="unique_wither",
    ach_crew_queen="unique_queen",
    ach_crew_guntput="unique_guntput",
    ach_crew_metyunt="unique_metyunt",
    ach_crew_ooj="unique_ooj",
}
local reportCrewCache={}
local reportShipCache={}
local spriteFailures={}
local snapshot,unreadCategories=nil,nil
local anyUnread=false

local LIST_PREV={x=350,y=515,w=25,h=34}
local LIST_NEXT={x=875,y=515,w=25,h=34}
local DETAIL_PREV={x=954,y=515,w=25,h=34}
local DETAIL_NEXT={x=1217,y=515,w=25,h=34}
local DETAIL_AREA={x=940,y=121,w=316,h=438}
local tabWidths={100,78,92,62,118,80}
local function tabArea(i)
    local x=350
    for j=1,i-1 do x=x+tabWidths[j]+4 end
    return {x=x,y=170,w=tabWidths[i],h=34}
end
local function rowArea(i,index)
    local layout=layouts[index or selected]
    return {x=350+((i-1)%2)*280,y=210+math.floor((i-1)/2)*layout.step,w=270,h=layout.h}
end
local function trim(s)
    return (s:gsub("^%s+",""):gsub("%s+$",""))
end
local function attributes(text)
    local a={}
    for name,quote,value in text:gmatch("([%w_:%-]+)%s*=%s*([\"'])(.-)%2") do a[name]=value end
    return a
end
local function decode(text)
    local named={amp="&",lt="<",gt=">",quot='"',apos="'",nbsp=" "}
    return (text:gsub("&([%w#]+);",function(entity)
        if named[entity] then return named[entity] end
        local n
        if entity:sub(1,2)=="#x" then n=tonumber(entity:sub(3),16)
        elseif entity:sub(1,1)=="#" then n=tonumber(entity:sub(2)) end
        if n then
            local ok,ch=pcall(function() return utf8.char(n) end)
            if ok then return ch end
        end
        return "&"..entity..";"
    end))
end
local function resolveText(value,attr,preserveLines)
    if attr.id then
        local ok,translated=pcall(function() return Hyperspace.Text:GetText(attr.id) end)
        if ok and type(translated)=="string" and translated~="" and translated~=attr.id then
            value=translated
        end
    end
    value=decode(value):gsub("\r\n","\n"):gsub("\r","\n")
    if preserveLines then
        local parts={}
        for line in (value.."\n"):gmatch("(.-)\n") do
            parts[#parts+1]=trim((line:gsub("[\t ]+"," ")))
        end
        return trim(table.concat(parts,"\n"))
    end
    return trim((value:gsub("%s+"," ")))
end
-- Narrow XML reader: MV report events contain top-level choices, literal
-- or text-id labels, and optional nested-event lore. Unrelated XML is
-- never interpreted, and nested "Return" choices are not report records.
-- Parse attributes rather than assuming their order; skip comments and
-- preserve duplicate requirement IDs (some unlock two different profiles).
local function parseCategory(source,eventName,extra)
    local pos,start=1,nil
    while true do
        local a,b,raw=source:find("<event%s+([^<>]*)>",pos)
        if not a then break end
        if attributes(raw).name==eventName and not raw:match("/%s*$") then
            start=b+1
            break
        end
        pos=b+1
    end
    if not start then return nil,"event not found: "..eventName end
    local entries,eventDepth,choiceDepth,current={},1,0,nil
    pos=start
    while pos<=#source do
        local a,b,closing,tag,raw=source:find("<(/?)([%w_:%-]+)([^<>]*)>",pos)
        if not a then break end
        pos=b+1
        local selfClosing=raw:match("/%s*$")~=nil
        if tag=="event" then
            if closing=="/" then
                eventDepth=eventDepth-1
                if eventDepth==0 then return entries end
            else
                if current and eventDepth==1 and choiceDepth==1 then
                    current.target=attributes(raw).load
                end
                if not selfClosing then eventDepth=eventDepth+1 end
            end
        elseif tag=="choice" then
            if closing=="/" then
                if choiceDepth==1 and eventDepth==1 then
                    if current and current.req and current.label and current.label~="" then
                        current.id=eventName..":"..(#entries+1)
                        entries[#entries+1]=current
                    end
                    current=nil
                end
                choiceDepth=math.max(0,choiceDepth-1)
            elseif not selfClosing then
                if eventDepth==1 and choiceDepth==0 then
                    local attr=attributes(raw)
                    if attr.req then
                        current={req=attr.req,min=tonumber(attr.lvl) or 1,
                            max=tonumber(attr.max_lvl) or math.huge}
                    end
                end
                choiceDepth=choiceDepth+1
            end
        elseif tag=="text" and closing=="" then
            local field=current and choiceDepth==1 and
                (eventDepth==1 and "label" or (eventDepth==2 and "lore"))
            if field then
                local attr=attributes(raw)
                if selfClosing then
                    current[field]=resolveText("",attr,field=="lore" or extra)
                else
                    local textStart,textEnd=source:find("</text%s*>",pos)
                    if not textStart then return nil,"unterminated report text: "..eventName end
                    current[field]=resolveText(source:sub(pos,textStart-1),attr,field=="lore" or extra)
                    pos=textEnd+1
                end
            end
        end
    end
    return nil,"unterminated report event: "..eventName
end

-- Read only the text of the actual event chapters; choice labels (e.g.
-- "Stop reading") are not a chapter. No event is ever executed by Extras.
local function comicChapters(source,eventName)
    if not eventName then return nil end
    local pos=1
    local start
    while true do
        local a,b,raw=source:find("<event%s+([^<>]*)>",pos)
        if not a then return nil end
        if attributes(raw).name==eventName and not raw:match("/%s*$") then start=b+1;break end
        pos=b+1
    end
    pos=start
    local events,choices,chapters=1,0,{}
    while pos<=#source do
        local a,b,closing,tag,raw=source:find("<(/?)([%w_:%-]+)([^<>]*)>",pos)
        if not a then return nil end
        pos=b+1
        local selfClosing=raw:match("/%s*$")~=nil
        if tag=="event" then
            if closing=="/" then
                events=events-1
                if events==0 then return chapters end
            elseif not selfClosing then events=events+1 end
        elseif tag=="choice" then
            if closing=="/" then choices=math.max(0,choices-1)
            elseif not selfClosing then choices=choices+1 end
        elseif tag=="text" and closing=="" then
            local value=""
            if not selfClosing then
                local first,last=source:find("</text%s*>",pos)
                if not first then return nil end
                value=source:sub(pos,first-1);pos=last+1
            end
            if choices==events-1 then
                local text=resolveText(value,attributes(raw),true)
                if text~="" then chapters[#chapters+1]=text end
            end
        end
    end
end
local function loadExtras(source)
    local comics,comicError=parseCategory(source,"STORAGE_CHECK_COMICS",true)
    local boons,boonError=parseCategory(source,"STORAGE_CHECK_INVENTORY",true)
    local result={}
    for _,entry in ipairs(comics or {}) do
        if entry.req:match("^COMIC_") and entry.target then
            local chapters=comicChapters(source,entry.target)
            entry.label="Comic: "..trim((entry.label:gsub("^Read about%s+",""):gsub("^the%s+",""):gsub("%.$","")))
            local parts={}
            for i,chapter in ipairs(chapters or {}) do
                parts[#parts+1]="CHAPTER "..i.."\n"..chapter
            end
            entry.lore=#parts>0 and table.concat(parts,"\n\n") or "Comic text unavailable."
            entry.id="comic:"..entry.req
            result[#result+1]=entry
        end
    end
    for _,entry in ipairs(boons or {}) do
        local isBoon=entry.req:match("^JUDGE_BOON_") or entry.req:match("_boon_active$")
            or entry.req:match("^prof_[zer]_boon_") or entry.label:match("^Currently active %w+:")
        if entry.req=="detergent_mode" or entry.req=="chaos_mode" then
            -- Match the native inventory status and its exact requirement.
            -- Display only active modes; never enable/disable them here.
            entry.lore=entry.label
            entry.label=entry.req=="detergent_mode" and "Detergent Mode" or "Chaos Mode"
            entry.id="mode:"..entry.req
            result[#result+1]=entry
        elseif isBoon then
            local first,body=entry.label:match("^([^\n]+)\n(.*)$")
            first=first or entry.label
            entry.label=trim((first:gsub("^Currently active %w+:%s*","")))
            entry.lore=body and trim(body) or "Active judge reward."
            entry.id="boon:"..entry.req
            result[#result+1]=entry
        end
    end
    if comicError then diagnostic("Mission Report Extras: "..comicError) end
    if boonError then diagnostic("Mission Report Extras: "..boonError) end
    return result,comicError and boonError or nil
end

local function loadCatalog()
    if catalog then return end
    catalog={}
    -- The binding returns a Lua string (the wrapper frees the native buffer).
    -- Read once on first use, after FTL has loaded its resource index.
    local ok,source=pcall(function() return Hyperspace.Resources:LoadFile(SOURCE) end)
    if not ok or type(source)~="string" or source=="" then
        diagnostic("Mission Report: could not read "..SOURCE)
        for i=1,#categories do catalog[i]={error=true,entries={}} end
        return
    end
    source=source:gsub("<!%-%-.-%-%->","")
    local total=0
    for i,category in ipairs(categories) do
        local entries,err
        if category.title=="Extras" then entries,err=loadExtras(source)
        else entries,err=parseCategory(source,category.event) end
        catalog[i]={entries=entries or {},error=entries==nil or err~=nil}
        if err then diagnostic("Mission Report: "..err)
        else
            total=total+#entries
            local occurrences,groupsByReq={},{}
            for _,entry in ipairs(entries) do
                occurrences[entry.req]=(occurrences[entry.req] or 0)+1
                local suffix=i==1 and "" or "_"..occurrences[entry.req]
                entry.readKey="oui_report_read_"..category.event.."_"..entry.req..suffix
                if i==1 then
                    -- Strip the original warning and numeric bracket only
                    -- from reputation titles. Keep the canonical warning
                    -- for each actual notoriety range.
                    local name,warning=entry.label:match("^(.-)%s+%-%s+(GUARDS WILL ATTACK ON SIGHT)$")
                    if name then entry.label=name; entry.warning=warning end
                    entry.label=trim((entry.label:gsub("%s*%[[%d%+%-]+%]%s*$","")))
                    local group=groupsByReq[entry.req]
                    if not group then
                        group={req=entry.req,entries={},readKey=entry.readKey,
                            historyKey="oui_report_history_"..category.event.."_"..entry.req}
                        group.neutral={req=entry.req,label=entry.label,
                            id=category.event..":neutral:"..entry.req,readKey=entry.readKey,
                            min=0,max=0}
                        groupsByReq[entry.req]=group
                        reputationGroups[#reputationGroups+1]=group
                    end
                    group.entries[#group.entries+1]=entry
                    -- A custom catalog's explicit neutral choice takes
                    -- precedence over the synthetic neutral title.
                    if entry.min<=0 and entry.max>=0 then group.neutral=entry end
                end
            end
        end
    end
    diagnostic("Mission Report: loaded "..total.." event choices")
end

-- Read signed MV variables once per render across all categories. Only
-- write namespaced report metadata, never the actual reputation flags.
local function reportValue(req,values)
    if values[req]==nil then
        values[req]=tonumber(Hyperspace.playerVariables[req]) or 0
    end
    return values[req]
end
local function reputationRows(values)
    local rows={}
    for _,group in ipairs(reputationGroups) do
        local v=reportValue(group.req,values)
        local seen=tonumber(Hyperspace.playerVariables[group.readKey]) or 0
        local history=tonumber(Hyperspace.playerVariables[group.historyKey]) or 0
        local chosen
        if v==0 then
            -- Initial neutral factions never fill the list. history=1
            -- means previously recorded; history=2 means its neutral
            -- return was read. Nonzero read values also migrate from
            -- 0.7.1 without losing the previously known faction.
            if history~=0 or seen~=0 then
                chosen=group.neutral
                rows[#rows+1]={entry=chosen,value=v,stamp=v,
                    neutralHistoryKey=group.historyKey,unread=history~=2 or seen~=0}
            end
        else
            for _,entry in ipairs(group.entries) do
                if v>=entry.min and v<=entry.max then chosen=entry; break end
            end
            -- Preserve MV's extreme range when a custom event or console
            -- pushes a variable beyond its conventional +/-999 bounds.
            if not chosen then
                for _,entry in ipairs(group.entries) do
                    if (v>999 and entry.max>=999 and entry.min>0)
                        or (v< -999 and entry.min<= -999 and entry.max<0) then
                        chosen=entry; break
                    end
                end
            end
            if chosen then
                if history~=1 then Hyperspace.playerVariables[group.historyKey]=1 end
                rows[#rows+1]={entry=chosen,value=v,stamp=v,unread=seen~=v}
            end
        end
    end
    return rows
end
local function extraInventory()
    -- The report refreshes even on other tabs. Acquire the native map
    -- and cargo vector once, not twice for every judge reward per frame.
    local ok,map=pcall(function() return Hyperspace.Global:GetShipInfo(false).augList end)
    local cargoOK,cargo=pcall(function()
        local v=Hyperspace.App.gui.equipScreen:GetCargoHold()
        local counts={}
        for i=0,v:size()-1 do
            local id=v[i]
            if type(id)=="string" then counts[id]=(counts[id] or 0)+1 end
        end
        return counts
    end)
    return {map=ok and map or nil,cargo=cargoOK and cargo or nil}
end
local function extraValue(req,values,inventory)
    local v=reportValue(req,values)
    local ship=Hyperspace.ships.player
    if not ship then return v end
    -- Judge rewards and comics are normally hidden augments, while
    -- Chaos/Merchant use variables. The physical map is authoritative.
    local mapOK,n=pcall(function()
        local map=inventory.map
        if not map then return nil end
        local hidden="HIDDEN "..req
        return (map:has_key(req) and map[req] or 0)+(map:has_key(hidden) and map[hidden] or 0)
    end)
    local comic=req:match("^COMIC_")~=nil
    if mapOK and type(n)=="number" then
        v=math.max(v,n)
        if comic and inventory.cargo then v=math.max(v,n+(inventory.cargo[req] or 0)) end
        if req:match("^JUDGE_BOON_") or req:match("_boon_active$") or (comic and inventory.cargo) then return v end
    end
    -- Fallback for unsupported maps and future custom native req lists.
    local ok,count=pcall(function() return ship:HasEquipment(req,true) end)
    if ok and type(count)=="number" then v=math.max(v,count) end
    return v
end
local function visibleEntries(index,values)
    loadCatalog()
    values=values or {}
    if index==1 then return reputationRows(values) end
    local rows={}
    local inventory=categories[index].title=="Extras" and extraInventory() or nil
    for _,entry in ipairs(catalog[index].entries) do
        local v=inventory and extraValue(entry.req,values,inventory) or reportValue(entry.req,values)
        if v>=entry.min and v<=entry.max then
            local seen=tonumber(Hyperspace.playerVariables[entry.readKey]) or 0
            rows[#rows+1]={entry=entry,value=v,stamp=1,unread=seen~=1}
        end
    end
    return rows
end
function REPORT.refresh()
    snapshot,unreadCategories={},{}
    anyUnread=false
    local values={}
    for i=1,#categories do
        local rows=visibleEntries(i,values)
        snapshot[i]=rows
        for _,row in ipairs(rows) do
            if row.unread then
                unreadCategories[i]=true
                anyUnread=true
                break
            end
        end
    end
end
local function markRead(row)
    if row.unread then
        Hyperspace.playerVariables[row.entry.readKey]=row.stamp
        if row.neutralHistoryKey then
            Hyperspace.playerVariables[row.neutralHistoryKey]=2
        end
        row.unread=false
    end
end
local function badge(x,y,onLight)
    -- Native bold font rather than a separate PNG. Dark red on the
    -- native light tab, bright amber on the dark record cards.
    center(FONT_TITLE,x,y,"!",onLight and color(0.72,0.20,0.12) or color(1,0.76,0.26))
end
function REPORT.drawTabBadge(shift,logical)
    -- Called after native TabbedWindow rendering, on ALL six tabs. These
    -- logical coordinates are beside the sixth tab's star; apply the
    -- same platform/locale transform as the rest of the overlay.
    if anyUnread then badge(811+(shift or 0)+(logical and 0 or LOCALE_LAYOUT.x),91+(logical and 0 or LOCALE_LAYOUT.y),true) end
end
local function pageCount(n,size)
    return math.max(1,math.ceil(n/size))
end
local function movePage(current,n,direction)
    if n<=1 then return current,false end
    return (current+direction)%n,true
end
local function findRow(rows,id)
    if id then
        for _,row in ipairs(rows) do if row.entry.id==id then return row end end
    end
end

-- Width-aware wrapping for long labels/lore, preserving paragraph breaks
-- and splitting exceptionally long words only on UTF-8 boundaries.
local function wrap(value,font,width)
    local lines={}
    for paragraph in (value.."\n"):gmatch("(.-)\n") do
        local line=""
        for word in paragraph:gmatch("%S+") do
            local nextLine=line=="" and word or line.." "..word
            if line~="" and textWidth(font,nextLine)>width then
                lines[#lines+1]=line; line=""
            end
            if textWidth(font,word)>width then
                local start=1
                while start<=#word do
                    local stop=start
                    local piece=""
                    while stop<=#word do
                        local after=stop+1
                        while after<=#word and word:byte(after)>=128 and word:byte(after)<192 do
                            after=after+1
                        end
                        local candidate=word:sub(start,after-1)
                        if piece~="" and textWidth(font,candidate)>width then break end
                        piece=candidate; stop=after
                    end
                    if stop<=#word then lines[#lines+1]=piece else line=piece end
                    start=stop
                end
            else
                line=line=="" and word or line.." "..word
            end
        end
        if line~="" then lines[#lines+1]=line
        elseif paragraph=="" then lines[#lines+1]="" end
    end
    return lines
end
-- Native crew icons and hulls are rendered from installed resources.
-- Missing assets never remove or block the report card.
local function spriteFailed(id)
    if not spriteFailures[id] then
        spriteFailures[id]=true
        diagnostic("Mission Report: sprite unavailable: "..id.." (text fallback)")
    end
end
-- FTL AE stores enemy hulls separately from player hulls. The old
-- ship/ only lookup could return a non-nil dummy texture on a miss,
-- so a successful GL call alone did not prove that an image existed.
local function reportImageExists(path)
    local ok,value=pcall(function() return Hyperspace.Resources:ImageExists(path) end)
    return ok and value==true
end
local function reportHullTexture(path)
    local tex=loadTexture(path)
    if not tex then return nil end
    local ok,w,h=pcall(function() return tex.width,tex.height end)
    -- All mapped full-size MV hulls are larger than 64x64. Do not
    -- accept the tiny missing-texture placeholder as a real ship.
    if not ok or type(w)~="number" or type(h)~="number" or w<64 or h<64 then return nil end
    local idOk,id=pcall(function() return tex.id end)
    if idOk and type(id)=="number" and id<=0 then
        local logicalOk,logical=pcall(function() return tex.isLogical end)
        -- Logical atlas textures can have a different native handle.
        if not (logicalOk and logical) then return nil end
    end
    return {texture=tex,path=path,width=w,height=h}
end
local function resolveReportHull(stem)
    local cached=reportShipCache[stem]
    if cached~=nil then return cached or nil end
    local verified,unverified={},{}
    for _,folder in ipairs({"ships_glow/","ships_noglow/","ship/"}) do
        local path=folder..stem.."_base.png"
        -- ImageExists implementations may expect the resource-relative
        -- name or the full img/ path. GetImageId normally takes the
        -- resource-relative name (like the existing UI sprites).
        local found=reportImageExists(path) or reportImageExists("img/"..path)
        local list=found and verified or unverified
        list[#list+1]=path
    end
    local function tryPaths(paths)
        for _,path in ipairs(paths) do
            local hull=reportHullTexture(path)
                or reportHullTexture("img/"..path)
            if hull then return hull end
        end
    end
    -- Some ports do not index atlased images through ImageExists.
    -- Only after trying all confirmed files, try validated textures
    -- from the remaining paths as a compatibility fallback.
    local hull=tryPaths(verified) or tryPaths(unverified)
    reportShipCache[stem]=hull or false
    if hull then
        diagnostic("Mission Report: hull "..stem.." -> "..hull.path..
            " ("..hull.width.."x"..hull.height..")")
    end
    return hull
end
local function shipSprite(entry,a)
    local stem=shipImages[entry.req]
    if not stem or spriteFailures[stem] then return false end
    local hull=resolveReportHull(stem)
    if not hull then spriteFailed(stem); return false end
    -- Turn the original enemy-facing hull clockwise so its bow points
    -- right, like the player's vessel. Fit the rotated rectangle, but
    -- never enlarge it beyond the previous unrotated scale.
    local scale=math.min(a.w/hull.height,a.h/hull.width,
        a.w/hull.width,a.h/hull.height)
    local w,h=hull.width*scale,hull.height*scale
    local cx,cy=a.x+a.w/2,a.y+a.h/2
    local gl=Graphics.CSurface
    local white=color(1,1,1)
    local function renderRotated(draw)
        gl.GL_PushMatrix()
        local ok,drawn=pcall(function()
            gl.GL_SetColor(white)
            gl.GL_Translate(cx,cy)
            gl.GL_Rotate(90,0,0,1)
            gl.GL_Translate(-w/2,-h/2)
            return draw()~=false
        end)
        gl.GL_PopMatrix()
        gl.GL_SetColor(white)
        return ok and drawn
    end
    -- The primitive is still cached at the correct native aspect ratio.
    -- Apply the same pivot/rotation to the raw texture fallback.
    local primitive=nativeIcon(hull.path,w,h)
    if primitive and renderRotated(function() return gl.GL_RenderPrimitive(primitive) end) then
        return true
    end
    if renderRotated(function()
        return gl.GL_BlitImage(hull.texture,0,0,w,h,0,white,false)
    end) then return true end
    spriteFailed(stem)
    return false
end
local function crewSprite(entry,a)
    local id=crewBlueprints[entry.req]
    if not id or spriteFailures[id] then return false end
    local bp=reportCrewCache[id]
    if bp==nil then
        local ok,value=pcall(function() return Hyperspace.Blueprints:GetCrewBlueprint(id) end)
        bp=ok and value or false
        reportCrewCache[id]=bp
    end
    if not bp then spriteFailed(id); return false end
    local gl=Graphics.CSurface
    gl.GL_PushMatrix()
    local ok=pcall(function()
        gl.GL_Translate(a.x+a.w/2,a.y+a.h/2-1)
        gl.GL_Scale(1.65,1.65,1)
        gl.GL_SetColor(color(1,1,1))
        bp:RenderIcon(1.0)
    end)
    gl.GL_PopMatrix()
    gl.GL_SetColor(color(1,1,1))
    if not ok then spriteFailed(id); return false end
    return true
end
-- ASCII MV labels plus common accented Latin letters used by translated
-- catalogs; Lua's string.upper alone handles only ASCII in the C locale.
local accents={["á"]="Á",["é"]="É",["í"]="Í",["ó"]="Ó",["ú"]="Ú",["ü"]="Ü",
    ["ñ"]="Ñ",["à"]="À",["è"]="È",["ì"]="Ì",["ò"]="Ò",["ù"]="Ù",
    ["ä"]="Ä",["ë"]="Ë",["ï"]="Ï",["ö"]="Ö",["â"]="Â",["ê"]="Ê",
    ["î"]="Î",["ô"]="Ô",["û"]="Û",["ç"]="Ç",["ã"]="Ã",["õ"]="Õ",["ß"]="SS"}
local function upper(value)
    for lowerLetter,upperLetter in pairs(accents) do value=value:gsub(lowerLetter,upperLetter) end
    return value:upper()
end
-- Use the supplied 32x32 icons at native size. Only the visual band
-- changes; the exact signed reputation and original warning stay in
-- Details. Very good includes all values <= -4, very bad all >= 3.
local reversedReputationBand={vgood="vbad",good="bad",neutral="neutral",bad="good",vbad="vgood"}
local reputationFallback={vgood="++",good="+",neutral="N",bad="-",vbad="--"}
local function reputationBand(row)
    local v=row.value
    local band
    if v<=-4 then band="vgood"
    elseif v<0 then band="good"
    elseif v==0 then band="neutral"
    elseif v<3 then band="bad"
    else band="vbad" end
    return positiveReputation[row.entry.req] and reversedReputationBand[band] or band
end
local function drawReputationIcon(row,a,p)
    local band=reputationBand(row)
    if not drawSkin("icons/rep_"..band,a) then
        -- Keep the band legible if a custom skin omits its PNG.
        center(FONT_BOLD_COMPACT,a.x+a.w/2,a.y+8,reputationFallback[band],p.white)
    end
end
local function cardText(row,a,p)
    local e=row.entry
    local kind=layouts[selected].kind
    local tx,ty,tw,th=a.x+10,a.y+4,a.w-30,a.h-8
    local maxLines=3
    local centered=false
    if kind=="ship" then
        -- Large hull above its caption; reserve the upper-right badge.
        if shipSprite(e,{x=a.x+13,y=a.y+6,w=a.w-36,h=83}) then
            tx,ty,tw,th=a.x+10,a.y+91,a.w-20,a.h-96
            centered=true
        end
    elseif kind=="crew" then
        if crewSprite(e,{x=a.x+10,y=a.y+8,w=70,h=a.h-16}) then
            tx,ty,tw,th=a.x+86,a.y+6,a.w-104,a.h-12
        end
        maxLines=4
    elseif kind=="reputation" then
        -- Reserve the right-hand icon column and the upper-right unread
        -- marker independently. Warnings retain their full-width line.
        tw=a.w-65
        maxLines=2
        if e.warning then ty=a.y+2; th=a.h-24 end
        drawReputationIcon(row,{x=a.x+a.w-50,
            y=a.y+(e.warning and 2 or math.floor((a.h-32)/2)),w=32,h=32},p)
    end
    local cached=e.cardLayout
    if not cached or cached.language~=LOCALE_LAYOUT.language or cached.width~=tw or cached.maxLines~=maxLines then
        local font=FONT_BOLD_COMPACT
        local lines=wrap(upper(e.label),font,tw)
        local last=math.min(#lines,maxLines)
        if #lines>last then lines[last]="..." end
        cached={language=LOCALE_LAYOUT.language,font=font,lines=lines,last=last,width=tw,maxLines=maxLines}
        e.cardLayout=cached
    end
    local step=16
    local y=ty+math.max(0,math.floor((th-cached.last*step)/2))
    for i=1,cached.last do
        if centered then center(cached.font,tx+tw/2,y+(i-1)*step,cached.lines[i],p.white)
        else left(cached.font,tx,y+(i-1)*step,cached.lines[i],p.white) end
    end
    if e.warning then
        -- Actual MV text, not a new threshold rule.
        left(FONT_BOLD_COMPACT,a.x+10,a.y+a.h-19,e.warning,color(0.96,0.48,0.38))
    end
    if row.unread then badge(a.x+a.w-12,a.y+4,false) end
end
local function bodyFor(row)
    local entry=row.entry
    local text=entry.lore
    if selected==1 then
        return "Recorded reputation: "..tostring(row.value)..(entry.warning and "\n\n"..entry.warning or "")
    elseif text and text~="" then
        return text
    elseif selected==2 then
        return "Defeated or pacified during this run."
    elseif selected==3 then
        return "Renegade encountered and defeated during this run."
    elseif selected==4 then
        return "Recruited during this run."
    elseif selected==6 then
        return "No details available."
    end
    return "Special transport raided during this run."
end
local function renderDetail(row,mouse,p)
    local e=row.entry
    local text=bodyFor(row)
    local cached=e.detailLayout
    if not cached or cached.language~=LOCALE_LAYOUT.language or cached.text~=text then
        local titleWidth=DETAIL_AREA.w-28-(selected==1 and 40 or 0)
        local title=wrap(upper(e.label),FONT_BOLD_COMPACT,titleWidth)
        local body=wrap(text,FONT_BODY,DETAIL_AREA.w-28)
        -- Extra-long translated titles remain fully accessible in the body.
        if #title>2 then
            body=wrap(e.label.."\n\n"..text,FONT_BODY,DETAIL_AREA.w-28)
            title={upper(categories[selected].title)}
        end
        cached={language=LOCALE_LAYOUT.language,text=text,title=title,body=body}
        e.detailLayout=cached
    end
    local title,body=cached.title,cached.body
    local n=pageCount(#body,DETAIL_LINES)
    detailPage=math.max(0,math.min(detailPage,n-1))
    local first=detailPage*DETAIL_LINES+1
    local last=math.min(#body,first+DETAIL_LINES-1)
    local height=n>1 and DETAIL_AREA.h or math.max(104,70+(last-first+1)*17)
    local a={x=DETAIL_AREA.x,y=DETAIL_AREA.y,w=DETAIL_AREA.w,h=height}
    skinPanel(a,p)
    if selected==1 then
        drawReputationIcon(row,{x=a.x+a.w-47,y=a.y+10,w=32,h=32},p)
    end
    for i,line in ipairs(title) do
        left(FONT_BOLD_COMPACT,a.x+14,a.y+17+(i-1)*17,line,p.white)
    end
    for i=first,last do
        local value=body[i]
        if value~="" then
            local tint=(e.warning and value==e.warning) and color(0.96,0.48,0.38) or p.white
            left(FONT_BODY,a.x+14,a.y+59+(i-first)*17,value,tint)
        end
    end
    local hover=nil
    if n>1 then
        drawArrow(DETAIL_PREV,-1,true,mouse,p)
        drawArrow(DETAIL_NEXT,1,true,mouse,p)
        center(FONT_BODY,a.x+a.w/2,526,tostring(detailPage+1).." / "..n,p.muted)
        if inside(mouse.x,mouse.y,DETAIL_PREV) then hover="report:detail-prev"
        elseif inside(mouse.x,mouse.y,DETAIL_NEXT) then hover="report:detail-next" end
    end
    return n,a,hover
end

function REPORT.reset()
    selected,page,focus,detailPage=1,0,nil,0
    frameState=nil
    snapshot,unreadCategories=nil,nil
    anyUnread=false
end
function REPORT.clearFrame()
    frameState=nil
end
function REPORT.draw(ship,mouse)
    local p=palette()
    if not snapshot then REPORT.refresh() end
    local rows=snapshot[selected]
    local pageSize=layouts[selected].size
    local n=pageCount(#rows,pageSize)
    page=math.max(0,math.min(page,n-1))
    center(FONT_TITLE,626,135,"MISSION REPORT",color(0.10,0.17,0.23))
    local hoverKey=nil
    for i,cat in ipairs(categories) do
        local a=tabArea(i)
        local over=inside(mouse.x,mouse.y,a)
        local active=i==selected
        skinButton(a,true,over,(active or over) and p.white or p.edge,
            (active or over) and p.hover or p.panel,active)
        local hasNew=unreadCategories[i]
        local title=upper(cat.title)
        -- The longest category fits the original tab with compact bold
        -- text. Put its marker at the right without covering the title.
        local font=FONT_BOLD_COMPACT
        local room=a.w-(hasNew and 18 or 6)
        local width=textWidth(font,title)
        local cx=a.x+a.w/2-(hasNew and 6 or 0)
        if cat.title=="Transports" and width>room then
            -- Retain bold even on ports where the native glyphs are wider;
            -- fit just the label horizontally, not the button or hitbox.
            local gl=Graphics.CSurface
            gl.GL_PushMatrix()
            gl.GL_Translate(cx,0,0)
            gl.GL_Scale(room/width,1,1)
            center(font,0,a.y+8,title,p.white)
            gl.GL_PopMatrix()
        else
            if width>room then font=FONT_BODY end
            center(font,cx,a.y+8,title,p.white)
        end
        if hasNew then badge(a.x+a.w-9,a.y+7,false) end
        if over then hoverKey="report:category:"..i end
    end
    local displayed={}
    local first=page*pageSize+1
    local last=math.min(#rows,first+pageSize-1)
    local hovered
    for i=first,last do
        local row=rows[i]
        displayed[#displayed+1]=row
        local a=rowArea(#displayed)
        if inside(mouse.x,mouse.y,a) then hovered=row end
    end
    -- Hovering a visible record previews it and acknowledges its new badge.
    -- Run this even if focus is unchanged (for example, a reputation update).
    -- The click handler still acknowledges records for touch controls.
    if hovered then
        if focus~=hovered.entry.id then focus=hovered.entry.id; detailPage=0 end
        markRead(hovered)
    end
    local focused=findRow(displayed,focus)
    if not focused then focus=nil; detailPage=0 end
    for i,row in ipairs(displayed) do
        local a=rowArea(i)
        local over=hovered==row
        local active=focus==row.entry.id
        skinButton(a,true,over,(active or over) and p.white or p.edge,
            (active or over) and p.hover or p.panel,active)
        cardText(row,a,p)
        if over then hoverKey="report:record:"..row.entry.id end
    end
    if #rows==0 and catalog[selected].error then
        center(FONT_BODY,626,270,"Report data unavailable.",p.white)
        center(FONT_BODY,626,294,"Use the original Onboard Menu report.",p.muted)
    end
    drawArrow(LIST_PREV,-1,n>1,mouse,p)
    drawArrow(LIST_NEXT,1,n>1,mouse,p)
    if n>1 then
        center(FONT_BODY,626,526,tostring(page+1).." / "..n,p.muted)
        if inside(mouse.x,mouse.y,LIST_PREV) then hoverKey="report:prev"
        elseif inside(mouse.x,mouse.y,LIST_NEXT) then hoverKey="report:next" end
    end
    local detailPages,detailArea=1,nil
    if focused then
        local detailHover
        detailPages,detailArea,detailHover=renderDetail(focused,mouse,p)
        if detailHover then hoverKey=detailHover end
    end
    hoverSound(hoverKey)
    frameState={category=selected,page=page,pages=n,rows=displayed,
        detailPages=detailPages,detailArea=detailArea,focus=focus}
end
function REPORT.click(ship,x,y,isRefund)
    -- A read-only tab never forwards report controls to purchase handlers.
    -- Preserve native Accept, ship tabs and clicks outside the report.
    local function consumed() return Defines.Chain.PREEMPT end
    local function selectSound() playNativeSound(SOUND_SELECT) end
    local f=frameState
    for i=1,#categories do
        if inside(x,y,tabArea(i)) then
            if not isRefund and i~=selected then
                selected,page,focus,detailPage=i,0,nil,0
                frameState=nil
                selectSound()
            end
            return consumed()
        end
    end
    if inside(x,y,LIST_PREV) or inside(x,y,LIST_NEXT) then
        if not isRefund and f and f.category==selected and f.page==page then
            local new,changed=movePage(page,f.pages,inside(x,y,LIST_PREV) and -1 or 1)
            if changed then page,focus,detailPage=new,nil,0; frameState=nil; selectSound() end
        end
        return consumed()
    end
    if f and f.detailArea and inside(x,y,f.detailArea) then
        if not isRefund and f.focus==focus and f.detailPages>1 then
            local direction=inside(x,y,DETAIL_PREV) and -1 or (inside(x,y,DETAIL_NEXT) and 1)
            if direction then detailPage=movePage(detailPage,f.detailPages,direction); selectSound() end
        end
        return consumed()
    end
    local pageSize=layouts[selected].size
    for i=1,pageSize do
        if inside(x,y,rowArea(i)) then
            if not isRefund and f and f.category==selected and f.page==page and f.rows[i] then
                local wanted=f.rows[i].entry.id
                local rows=visibleEntries(selected)
                local row=rows[page*pageSize+i]
                if row and row.entry.id==wanted and row.value==f.rows[i].value then
                    if focus~=wanted then focus,detailPage=wanted,0 end
                    markRead(row)
                    -- Recalculate all tab badges on the next frame.
                    snapshot=nil
                    selectSound()
                end
            end
            return consumed()
        end
    end
    return Defines.Chain.CONTINUE
end
end

-- MORPH TRANSFORMATIONS (MV 5.5.1)
-- Integrated into the original Crew Manifest. No native dismiss/rename UI
-- is replaced. Morphs, Technopaths and Malforms share a transformation system.
-- Each definition references existing racial blueprints and MV equipment lists.
-- For an addon: add the form, base, requirements and fuel cost below.
-- A native ActivatedPower transforms the exact selected CrewMember. No art
-- is copied and no per-form XML event or random crew selector is required.
-- One bottom dock for both contextual menus. Native ACCEPT and its
-- backing art end by y=612; the logical viewport ends at y=720.
-- Follow the native window horizontally in all locale/platform profiles.
local INTERACTION_DOCK={x=326,y=614,w=601,h=100,compact=278}
function INTERACTION_DOCK.preRender(draw,ship)
    -- TABBED_WINDOW pre is relative to the engine's native origin,
    -- unlike its absolute post-render. Normalize the known desktop
    -- origin correction used by the Ancient Activator.
    local dx,dy=0,0
    if LOCALE_LAYOUT.profile=="desktop" then dx,dy=-1,-4 end
    local gl=Graphics.CSurface
    gl.GL_PushMatrix()
    gl.GL_Translate(-326-dx,-82-dy,0)
    local ok,err=pcall(draw,ship,LOCALE_LAYOUT.mouse())
    gl.GL_PopMatrix()
    gl.GL_SetColor(color(1,1,1))
    if not ok then diagnostic("Interaction dock render failed: "..tostring(err)) end
end
local MORPH={}
do
local forms={
    {base="blob",race="blobhuman",name="Human",resetFuel=0,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_HUMAN"}},
    {base="blob",race="blobzoltan",name="Organic Zoltan",resetFuel=1,fuel=0,req={"zoltan_osmian"}},
    {base="blob",race="blobrock",name="Rockman",resetFuel=0,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_ROCK"}},
    {base="blob",race="blobcrystal",name="Crystal",resetFuel=1,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_CRYSTAL"}},
    {base="blob",race="blobmantis",name="Mantis",resetFuel=0,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_MORPH_MANTIS"}},
    {base="blob",race="blobfreemantis",name="Free Mantis",resetFuel=0,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_FREEMAN"}},
    {base="blob",race="blobslug",name="Slug",resetFuel=0,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_SLUG"}},
    {base="blob",race="bloborchid",name="Orchid",resetFuel=0,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_MORPH_ORCHID"}},
    {base="blob",race="blobvampweed",name="Vampweed",resetFuel=0,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_MORPH_VAMPWEED"}},
    {base="blob",race="blobswarm",name="Swarm",resetFuel=3,fuel=0,req={"ORCHID_KIDS"}},
    {base="blob",race="blobshell",name="Shell",resetFuel=1,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_SHELL"}},
    {base="blob",race="blobleech",name="Leech",resetFuel=1,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_LEECH"}},
    {base="blob",race="blobhatch",name="G.A.S. hatchling",resetFuel=0,fuel=0,req={"spider_hatch"}},
    {base="blob",race="blobspider",name="G.A.S. adult",resetFuel=0,fuel=0,req={"spider"}},
    {base="blob",race="blobweaver",name="G.A.S. weaver",resetFuel=0,fuel=0,req={"spider_weaver"}},
    {base="blob",race="bloblizard",name="Lizard",resetFuel=1,fuel=0,req={"LIST_CREW_LIZARD"}},
    {base="blob",race="blobpony",name="Equinoid",resetFuel=0,fuel=0,req={"LIST_CREW_PONY"}},
    {base="blob",race="blobsalt",name="Saltman",resetFuel=2,fuel=0,req={"LIST_CREW_MORPH_SALT"}},
    {base="techno",race="technoengi",name="Engi",resetFuel=0,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_ENGI"}},
    {base="techno",race="technolanius",name="Lanius",resetFuel=1,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_LANIUS"}},
    {base="techno",race="technoancient",name="Obelisk",resetFuel=2,fuel=0,req={"LIST_CREW_ANCIENT"}},
    {base="techno",race="technoavatar",name="Cognitive",resetFuel=0,fuel=0,req={"LIST_CREW_COGNITIVE_ALL"}},
    {base="techno",race="technoa55",name="A5540L3",resetFuel=3,fuel=0,req={"LIST_A55"}},
    {base="techno",race="technogana",name="Gana",resetFuel=2,fuel=0,req={"LIST_GANA"}},
    {base="techno",race="technobattle",name="Battle Drone",resetFuel=0,fuel=0,req={"LIST_CREW_MORPH_BATTLE1"}},
    {base="techno",race="technobattle2",name="Battle Drone II",resetFuel=0,fuel=0,req={"LIST_CREW_MORPH_BATTLE2"}},
    {base="techno",race="technoboarderion",name="Ion Intruder",resetFuel=0,fuel=0,req={"BOARDER_ION"}},
    {base="techno",race="technorepair",name="Repair Drone",resetFuel=0,fuel=0,req={"LIST_CREW_MORPH_REPAIR"}},
    {base="techno",race="technodoctor",name="Doctor Drone",resetFuel=0,fuel=0,req={"LIST_DOCTOR_DRONES"}},
    {base="techno",race="technomanning",name="Manager Drone",resetFuel=0,fuel=0,req={"MANNING"}},
    {base="techno",race="technorecon",name="Recon Drone",resetFuel=0,fuel=0,req={"LIST_CREW_MORPH_RECON"}},
    {base="techno",race="technoconstructor",name="Constructor Drone",resetFuel=1,fuel=0,req={"CONSTRUCTOR"}},
    {base="techno",race="technoproducer",name="Producer Drone",resetFuel=1,fuel=0,req={"PRODUCER"}},
    {base="techno",race="technograzier",name="Grazier Drone",resetFuel=1,fuel=0,req={"LIST_CREW_MORPH_GRAZIER"}},
    {base="techno",race="technoatom",name="Atomizer",resetFuel=0,fuel=0,req={"LIST_CREW_MORPH_ATOM"}},
    {base="techno",race="technodirector",name="Director",resetFuel=0,fuel=0,req={"DIRECTOR"}},
    {base="techno",race="technomender",name="Mender",resetFuel=0,fuel=0,req={"LIST_CREW_MORPH_MENDER"}},
    {base="techno",race="technoroomba",name="Roomba",resetFuel=3,fuel=0,req={"LIST_CREW_MORPH_ROOMBA"}},
    {base="gold",race="goldsoldier",name="Soldier",resetFuel=4,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_HUMAN"}},
    {base="gold",race="golddefend",name="Defender",resetFuel=4,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_ENGI"}},
    {base="gold",race="goldcrusader",name="Crusader",resetFuel=4,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_ROCK"}},
    {base="gold",race="goldsentinel",name="Sentinel",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_CRYSTAL"}},
    {base="gold",race="goldsuzerain",name="Suzerain",resetFuel=4,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_MORPH_MANTIS"}},
    {base="gold",race="goldwarlord",name="Warlord",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_FREEMAN"}},
    {base="gold",race="goldsabo",name="Saboteur",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_SLUG"}},
    {base="gold",race="goldwelder",name="Welder",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_LANIUS"}},
    {base="gold",race="goldpraetor",name="Praetor",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_MORPH_ORCHID"}},
    {base="gold",race="goldcultivator",name="Cultivator",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_MORPH_VAMPWEED"}},
    {base="gold",race="goldtoxic",name="Radiant",resetFuel=4,fuel=0,req={"MORPH_DATABASE","MORPH_DATABASE_ADV","LIST_CREW_SHELL"}},
    {base="gold",race="goldampere",name="Ampere",resetFuel=4,fuel=0,req={"MORPH_DATABASE_ADV","LIST_CREW_LEECH"}},
    {base="gold",race="goldroyal",name="Obelisk Royal",resetFuel=6,fuel=0,req={"LIST_CREW_ANCIENT"}},
    {base="gold",race="goldqueen",name="G.A.S. Queen",resetFuel=6,fuel=0,req={"LIST_CREW_SPIDER"}},
}
local familyNames={blob="Morph",techno="Technopath",gold="Malform"}
local byRace,byFamily={},{}
for _,f in ipairs(forms) do
    byRace[f.race]=f
    byFamily[f.base]=byFamily[f.base] or {}
    table.insert(byFamily[f.base],f)
end
-- Keep the stock catalogue and addon registrations in the same indices.
local familyTitleIds={blob="crew_morph_title",techno="crew_techno_title",gold="crew_gold_title"}
local customFamilies={}
local function prepareForms(base,spec)
    local result,seen={},{}
    for _,v in ipairs(EXT.sequence(spec,"forms",1,256)) do
        EXT.check(type(v)=="table","form must be a table")
        local race=EXT.id(v.race,"form.race")
        EXT.check(race~=base and not familyNames[race] and not byRace[race] and not seen[race],
            "duplicate Morph race: "..race)
        seen[race]=true
        result[#result+1]={base=base,race=race,name=EXT.text(v.name,"form.name"),
            fuel=EXT.integer(v.fuel,0,999,"form.fuel"),
            resetFuel=EXT.integer(v.resetFuel,0,999,"form.resetFuel"),
            req=EXT.copyStrings(v.req,"form.req",0,64,true),custom=true}
    end
    return result
end
local function addForms(base,entries)
    for _,v in ipairs(entries) do
        byRace[v.race]=v
        table.insert(byFamily[base],v)
    end
end
EXT.api.registerMorphFamily=EXT.wrap(function(spec)
    EXT.check(type(spec)=="table","Morph family must be a table")
    local base=EXT.id(spec.base,"family.base")
    EXT.check(not familyNames[base] and not byRace[base],"duplicate Morph family: "..base)
    local name=EXT.text(spec.name,"family.name")
    local titleId=spec.titleId and EXT.id(spec.titleId,"family.titleId")
    local entries=prepareForms(base,spec.forms)
    familyNames[base],familyTitleIds[base],byFamily[base],customFamilies[base]=name,titleId,{},true
    addForms(base,entries)
end)
EXT.api.registerMorphForms=EXT.wrap(function(base,entries)
    EXT.id(base,"family.base")
    EXT.check(familyNames[base],"unknown Morph family: "..base)
    addForms(base,prepareForms(base,entries))
end)
EXT.api.registerMorphForm=EXT.wrap(function(base,entry)
    EXT.id(base,"family.base")
    EXT.check(familyNames[base],"unknown Morph family: "..base)
    addForms(base,prepareForms(base,{entry}))
end)
local AREA={x=0,y=0,w=INTERACTION_DOCK.w,h=INTERACTION_DOCK.h}
local SELECTOR={x=0,y=0,w=INTERACTION_DOCK.compact,h=INTERACTION_DOCK.h}
local ROWS=4
local page,rosterPage,selected=0,0,nil
local expanded=false
local frameState=nil
local records,order,pending={},{},{}
local HOLD="oui_morph_hold_fuel"
local function adjustHold(ship,delta)
    if delta==0 then return end
    local vars=Hyperspace.playerVariables
    ship.fuel_count=ship.fuel_count-delta
    vars[HOLD]=math.max(0,(vars[HOLD] or 0)+delta)
end
local function refund(ship,id)
    local tx=records[id]
    if not tx then return false end
    adjustHold(ship,-tx.option.fuel)
    records[id]=nil
    for i,v in ipairs(order) do if v==id then table.remove(order,i); break end end
    return true
end
local icons={}
local function isCrewTab(tab)
    -- Hyperspace supplies string IDs; accept aliases for ports.
    return type(tab)=="string" and (tab:lower()=="crew" or tab:lower()=="crewmanifest" or tab:lower()=="crew_manifest")
end
MORPH.isCrewTab=isCrewTab
local function getMember(c)
    if not c or c.iShipId~=0 or c.currentShipId~=0 or c.bDead or c.bMindControlled or c:OutOfGame() or c:IsDrone() or not c:IsCrew() then return nil end
    local race=c.type
    -- Do not target a temporary statboost race.
    if type(race)~="string" or (c.species and c.species~=race) then return nil end
    local f=byRace[race]
    local family=familyNames[race] and race or (f and f.base)
    local id=c.extend.selfId
    local name=c:GetName()
    if type(id)~="number" or type(name)~="string" then return nil end
    return {id=id,race=race,base=family,name=name,crew=c}
end
local function roster(ship)
    local result={}
    local ok=pcall(function()
        local list=ship.vCrewList
        for i=0,list:size()-1 do
            local read,row=pcall(getMember,list[i])
            if read and row then result[#result+1]=row end
        end
    end)
    return ok and result or {}
end
local function find(rows,id)
    for i,r in ipairs(rows) do if r.id==id then return r,i end end
end
local function options(row)
    if not row then return {} end
    local f=byRace[row.race]
    if f then
        return {{name="Return to "..familyNames[f.base],race=f.base,fuel=f.resetFuel,
            req={},custom=f.custom or customFamilies[f.base]}}
    end
    local out={}
    for _,v in ipairs(byFamily[row.base] or {}) do
        out[#out+1]={name=v.name,race=v.race,fuel=v.fuel,req=v.req,custom=v.custom}
    end
    return out
end
local function qualifies(ship,o)
    if o.custom then
        -- Actual blueprints may be loaded after addon scripts. Never
        -- dispatch a custom race if the engine cannot resolve its exact ID.
        local ok,exact=pcall(function()
            local bp=Hyperspace.Blueprints:GetCrewBlueprint(o.race)
            return bp and bp.name==o.race
        end)
        if not ok or not exact then return false end
    end
    if #o.req==0 then return true end
    for _,req in ipairs(o.req) do
        local ok,valid=pcall(hasEquipment,ship,req)
        if ok and valid then return true end
    end
    return false
end
local function availableOptions(ship,row)
    local out={}
    for _,o in ipairs(options(row)) do
        if qualifies(ship,o) then out[#out+1]=o end
    end
    return out
end
local function allowed(ship,row,o,credit)
    if not row or not o then return false,"CREW NO LONGER AVAILABLE" end
    if Hyperspace.App.gui.dangerLocation or ship.bJumping then return false,"NOT SAFE" end
    if not qualifies(ship,o) then return false,"REQUIRES MATCHING SAMPLE OR DATABASE" end
    if ship.fuel_count+(credit or 0)<o.fuel then return false,"NOT ENOUGH FUEL" end
    -- Duplicate races are allowed; dispatch verifies the exact member.
    if not row.crew then return false,"CREW NO LONGER AVAILABLE" end
    if not Hyperspace.ActivatedPowerDefinition or not Hyperspace.ActivatedPower then
        return false,"NATIVE TRANSFORMATION UNAVAILABLE"
    end
    return true
end
local function sprite(race,x,y,scale)
    if icons[race]==nil then
        local ok,bp=pcall(function() return Hyperspace.Blueprints:GetCrewBlueprint(race) end)
        icons[race]=ok and bp or false
    end
    local bp=icons[race]
    if not bp then return end
    local gl=Graphics.CSurface
    gl.GL_PushMatrix()
    local ok=pcall(function()
        gl.GL_Translate(x,y)
        gl.GL_Scale(scale,scale,1)
        gl.GL_SetColor(color(1,1,1))
        bp:RenderIcon(1.0)
    end)
    gl.GL_PopMatrix()
    if not ok then icons[race]=false end
end
local function select(row,i)
    if row and selected~=row.id then selected=row.id; page=0 end
    if i then rosterPage=math.floor((i-1)/4) end
end
-- Native CustomCrewManifest layout, calibrated against the PC screenshots.
-- Eight PORTRAITS per page (3 + 3 + 2); half-slot crew still have a full
-- portrait. Native order is CrewMemberFactory, NOT ShipManager.vCrewList.
-- All positions use the same logical translation as the existing tabs.
local MANIFEST={x=334,y=121,w=584,h=420}
local MANIFEST_PREV={x=842,y=133,w=35,h=29}
local MANIFEST_NEXT={x=877,y=133,w=35,h=29}
local nativePage,nativePages,nativeTotal=0,nil,nil
local dismissGuard=nil
-- A crew manifest is a layout, not a list of valid Morph targets.
-- One failed identity or a stale corpse in the global factory must not
-- invalidate the remaining portraits. Preserve slots for other live crew.
function MORPH.chatIdentity(c)
    local function read(fn)
        local ok,v=pcall(fn)
        if ok then return v end
    end
    local function yes(v) return v==true or v==1 end
    if not c or read(function() return c.iShipId end)~=0
        or yes(read(function() return c:IsDrone() end))
        or yes(read(function() return c.bDead end))
        or yes(read(function() return c:IsDead() end))
        or yes(read(function() return c:OutOfGame() end))
        or yes(read(function() return c.bOutOfGame end)) then return end
    local race=read(function() return c.type end)
    local species=read(function() return c.species end)
    local blueprintRace=read(function() return c.blueprint.name end)
    local id=read(function() return c.extend.selfId end)
    local name=read(function() return c:GetName() end)
    local current=read(function() return c.currentShipId end)
    local controlled=yes(read(function() return c.bMindControlled end))
    return {id=type(id)=="number" and id or nil,race=type(race)=="string" and race or species,
        species=species,blueprintRace=blueprintRace,name=type(name)=="string" and name or "",
        crew=c,talkable=type(id)=="number" and (current==0 or current==nil) and not controlled}
end
-- Optional port fallback: read the installed HS configuration rather
-- than hardcoding the limits of individual Multiverse ships.
function MORPH.chatShipCapacity(ship)
    local ok,name=pcall(function() return ship.myBlueprint.blueprintName end)
    if not ok or type(name)~="string" then return end
    local success,n=pcall(function()
        return Hyperspace.CustomShipSelect.GetInstance():GetDefinition(name).crewLimit
    end)
    if success and type(n)=="number" and n>=0 then return n end
    if MORPH.chatLimits==nil then
        local loaded,xml=pcall(function() return Hyperspace.Resources:LoadFile("data/hyperspace.xml") end)
        MORPH.chatLimits=false
        if loaded and type(xml)=="string" then
            local limits={}
            xml=xml:gsub("<!%-%-.-%-%->","")
            for attr,body in xml:gmatch("<customShip(%s[^>]*)>(.-)</customShip>") do
                local key=attr:match('name%s*=%s*"([^"]+)"') or attr:match("name%s*=%s*'([^']+)'")
                local v=tonumber(body:match("<crewLimit>%s*(%d+)%s*</crewLimit>"))
                if key then limits[key]=v or false end
            end
            local defaults=xml:match("<customShip%s*>(.-)</customShip>")
            if defaults then
                limits.default=tonumber(defaults:match("<crewLimit>%s*(%d+)%s*</crewLimit>")) or 8
            end
            if next(limits) then MORPH.chatLimits=limits end
        end
    end
    local limits=MORPH.chatLimits
    if limits then
        return limits[name] or limits.default
    end
end
local function nativeLayout(ship)
    local function read(fn)
        local ok,v=pcall(fn)
        if ok then return v end
    end
    local function collect(list)
        local n=read(function() return list:size() end)
        if type(n)~="number" or n<0 or n>1024 then return end
        local order,used={},0
        for i=0,n-1 do
            local c=read(function() return list[i] end)
            local row=MORPH.chatIdentity(c)
            if row then
                local ext=read(function() return c.extend end)
                local def=read(function() return ext:GetDefinition() end)
                -- The native manifest tests the BOOL result of NO_SLOT.
                -- Older ports may expose only the definition/extension.
                local noSlot
                local ok,_,flag=pcall(function()
                    return ext:CalculateStat(Hyperspace.CrewStat.NO_SLOT)
                end)
                if ok and type(flag)=="boolean" then noSlot=flag end
                if noSlot==nil then noSlot=read(function() return ext.noSlot end) end
                if noSlot==nil then noSlot=read(function() return def.noSlot end) end
                if noSlot~=true and noSlot~=1 then
                    local slots=read(function() return ext:CalculateStat(Hyperspace.CrewStat.CREW_SLOTS) end)
                    if type(slots)~="number" or slots<0 or slots~=slots then
                        slots=read(function() return def.crewSlots end)
                    end
                    if type(slots)~="number" or slots<0 or slots~=slots then slots=1 end
                    used=used+slots
                    -- A real Morph retains the old exact-member checks.
                    local valid,member=pcall(getMember,c)
                    if valid and member then row.base=member.base end
                    order[#order+1]=row
                end
            end
        end
        return order,used
    end
    if not ship then return end
    -- Global is a SWIG class, not the live singleton. Passing the class
    -- itself to :GetCrewFactory() fails on desktop HS and quietly falls
    -- back to ShipManager.vCrewList, whose order does not follow portrait
    -- dragging. Read the native factory vector via the documented
    -- singleton (or its official shortcut) on every render.
    local factoryList=read(function()
        return Hyperspace.Global.GetInstance():GetCrewFactory().crewMembers
    end)
    local source="CrewMemberFactory singleton"
    if not factoryList then
        factoryList=read(function() return Hyperspace.CrewFactory.crewMembers end)
        source="CrewFactory shortcut"
    end
    -- Some older ports expose the instance directly under Global.
    if not factoryList then
        factoryList=read(function() return Hyperspace.Global:GetCrewFactory().crewMembers end)
        source="legacy Global instance"
    end
    local shipList=read(function() return ship.vCrewList end)
    local order,used
    if factoryList then order,used=collect(factoryList) end
    -- The native manifest reorders the actual CrewMemberFactory vector.
    -- Use ShipManager only when none of the factory bindings are usable.
    if not order or #order==0 then
        local alt,altUsed=collect(shipList)
        if alt then order,used=alt,altUsed; source="ShipManager compatibility fallback" end
    end
    if not order then return end
    if MORPH.chatOrderSource~=source then
        MORPH.chatOrderSource=source
        diagnostic("Crew manifest order: "..source)
    end
    local capacity=MORPH.chatShipCapacity(ship)
    if type(capacity)~="number" or capacity<0 then
        -- If the native getter is absent altogether, don't guess a
        -- custom ship limit. A full roster can still establish it.
        local full=read(function() return ship:IsCrewFull() end)
        if full==true and used>0 then capacity=math.ceil(used)
        else return end
    end
    if used>capacity+0.001 then return nil,nil,true end
    local total=#order+capacity-math.floor(used+0.001)
    if total<0 or total>256 or total~=math.floor(total) then return end
    return order,total
end
local function crewOverCapacity(ship)
    if not ship then return false end
    local ok,over=pcall(function() return ship:IsCrewOverFull() end)
    if ok and over==true then return true end
    -- Existing native manifest fallback respects fractional and no-slot crew,
    -- including a port whose native overfull query does not count queued crew.
    local _,_,excess=nativeLayout(ship)
    return excess==true
end
local function portraitArea(slot,slots)
    local row=math.floor(slot/3)
    local cols=math.min(3,slots-row*3)
    if cols<=0 then return end
    -- In HS the 1/2-card final rows are centered with offsets 170/86.
    return {x=MANIFEST.x+68+(cols==1 and 170 or (cols==2 and 86 or 0))+(slot%3)*170,
            y=MANIFEST.y+47+row*133,w=100,h=66}
end
-- CrewManifest's confirm window is not exposed to 1.23.2 Lua. Native
-- CustomCrewManifest anchors it at card.x-53, card.y+86, width 300.
-- Observe presses in the native dismiss rows, including the overflow box.
-- On ports without manifest bindings, test the possible centered rows.
local function dismissalCandidate(ship,x,y,excess)
    local order,total=nativeLayout(ship)
    local function candidate(slot,slots,row)
        local a=portraitArea(slot,slots)
        if a and inside(x,y,{x=a.x-5,y=a.y+61,w=a.w+10,h=31}) then
            return {x=a.x-60,y=a.y+82,w=314,count=#roster(ship),id=row and row.id,excess=excess}
        end
    end
    if order then
        local pages=math.max(1,math.ceil(total/8))
        for p=0,pages-1 do
            if nativePage==nil or nativePage==p then
                local slots=math.min(8,total-p*8)
                for slot=0,slots-1 do
                    local row=order[p*8+slot+1]
                    if row then
                        local c=candidate(slot,slots,row)
                        if c then return c end
                    end
                end
            end
        end
    else
        for slots=1,8 do
            for slot=0,slots-1 do
                local c=candidate(slot,slots)
                if c then return c end
            end
        end
    end
    -- Overflow box position depends on localized DropBox text height and
    -- platform; do not assume it has the ordinary manifest row geometry.
    local actualX=x+LOCALE_LAYOUT.x
    local desktopBox=actualX>=136 and actualX<=256 and y>=270
    local portBox=LOCALE_LAYOUT.profile=="mobile" and (x<MANIFEST.x-8 or x>MANIFEST.x+MANIFEST.w+8)
    if excess and y>=180 and y<=565 and (desktopBox or portBox) then
        return {x=x-210,y=y-6,w=420,count=#roster(ship),excess=true}
    end
end
local function refreshDismissGuard(ship)
    if not dismissGuard then return end
    local rows=roster(ship)
    if #rows<dismissGuard.count or (dismissGuard.id and not find(rows,dismissGuard.id))
        or (dismissGuard.excess and not crewOverCapacity(ship)) then
        dismissGuard=nil
    end
end
local function tooltipIdentity(rows)
    local ok,title,tip=pcall(function() return Hyperspace.Mouse.tooltipTitle,Hyperspace.Mouse.tooltip end)
    if not ok then return end
    local function firstLine(v)
        if type(v)=="string" then return v:match("^([^\r\n]+)") end
    end
    title,tip=firstLine(title),firstLine(tip)
    local match
    for _,r in ipairs(rows) do
        if r.name~="" and (r.name==title or r.name==tip) then
            if match then return end
            match=r
        end
    end
    if match then return match.id,nil end
    for k,label in pairs(familyNames) do
        local ok,translated=pcall(function()
            if familyTitleIds[k] then return Hyperspace.Text:GetText(familyTitleIds[k]) end
        end)
        if title==label or (ok and type(translated)=="string" and title==translated) then
            return nil,k
        end
    end
end
local function nativeHover(ship,rows,mouse)
    local order,total=nativeLayout(ship)
    if order then
        local pages=math.max(1,math.ceil(total/8))
        -- Native OnInit resets to page zero when its effective size changes.
        if nativeTotal~=total then nativePage=0 end
        nativeTotal,nativePages=total,pages
        if pages==1 then nativePage=0 end
    else
        nativePage,nativePages,nativeTotal=nil,nil,nil
    end
    if not inside(mouse.x,mouse.y,MANIFEST) then return end
    local id,family=tooltipIdentity(rows)
    if not order then
        -- Older ports without these bindings retain the safe tooltip fallback.
        if id then return find(rows,id) end
        if family then
            local match,index
            for i,r in ipairs(rows) do
                if r.base==family then
                    if match then return end
                    match,index=r,i
                end
            end
            return match,index
        end
        return
    end
    local pages=nativePages
    local candidates={}
    for p=0,pages-1 do
        local slots=math.min(8,total-p*8)
        for slot=0,slots-1 do
            local a=portraitArea(slot,slots)
            if inside(mouse.x,mouse.y,a) then
                candidates[#candidates+1]={page=p,row=order[p*8+slot+1]}
            end
        end
    end
    -- A unique native name can re-sync the page even after native scrolling.
    -- Without a name we never guess between multiple possible pages.
    if id then
        local match
        for _,c in ipairs(candidates) do
            if c.row and c.row.id==id then
                if match then return end
                match=c
            end
        end
        if match then nativePage=match.page; return find(rows,id) end
        return
    end
    if family then
        local match
        for _,c in ipairs(candidates) do
            if c.row and c.row.base==family then
                if match then match=false; break end
                match=c
            end
        end
        if match then nativePage=match.page; return find(rows,match.row.id) end
    end
    local match
    for _,c in ipairs(candidates) do
        if nativePage~=nil and c.page==nativePage then match=c; break end
    end
    -- With an unknown native page, only resolve a hit if every page points
    -- to the same member. Otherwise the explicit side selector is available.
    if not match and nativePage==nil and #candidates==pages then
        match=candidates[1]
        for _,c in ipairs(candidates) do
            if not match.row or not c.row or match.row.id~=c.row.id then match=nil; break end
        end
    end
    if match and match.row then
        if family and match.row.base~=family then return end
        return find(rows,match.row.id)
    end
end
local function changeNativePage(direction)
    if nativePages and nativePages>1 and nativePage~=nil then
        nativePage=(nativePage+direction)%nativePages
    end
end
function MORPH.resetNative()
    nativePage,nativePages,nativeTotal=0,nil,nil
end
function MORPH.scroll(direction)
    if dismissGuard or crewOverCapacity(Hyperspace.ships.player) then return Defines.Chain.CONTINUE end
    -- Observe native page navigation without consuming the scroll event.
    if direction==-1 or direction==1 then changeNativePage(direction) end
    return Defines.Chain.CONTINUE
end
local function crewArea(i)
    return {x=22+(i-1)*59,y=26,w=56,h=65}
end
local function cardArea(i)
    return {x=300+((i-1)%2)*139,y=25+math.floor((i-1)/2)*36,w=136,h=34}
end
local RPREV={x=3,y=44,w=18,h=29}
local RNEXT={x=257,y=44,w=18,h=29}
local PREV={x=279,y=44,w=20,h=29}
local NEXT={x=578,y=44,w=20,h=29}
local function fitName(font,text,width)
    if textWidth(font,text)<=width then return text end
    local trimmed=text
    -- Remove complete UTF-8 characters, not individual bytes.
    while #trimmed>0 and textWidth(font,trimmed.."...")>width do
        local pos=utf8.offset(trimmed,-1)
        trimmed=pos and trimmed:sub(1,pos-1) or ""
    end
    return trimmed.."..."
end
function MORPH.clearFrame()
    frameState=nil
    dismissGuard=nil
    selected,page,expanded=nil,0,false
end
function MORPH.cancelDismissGuard()
    dismissGuard=nil
    frameState=nil
end
function MORPH.close(accept)
    frameState=nil
    dismissGuard=nil
    selected,page,rosterPage,expanded=nil,0,0,false
    -- Like Crew Lab: actual close commits all reservations in selection order.
    -- Tab changes never call this function. A load/reset discards live
    -- identities; recover() refunds the persisted hold in the loaded run.
    if accept then
        if #order>0 then diagnostic("Morph selections confirmed on menu close: "..#order) end
        for _,id in ipairs(order) do pending[#pending+1]=records[id] end
    else pending={} end
    records,order={},{}
end
function MORPH.busy() return #pending>0 end
function MORPH.recover(ship)
    if not ship or #order>0 or #pending>0 then return end
    local held=math.max(0,Hyperspace.playerVariables[HOLD] or 0)
    if held>0 then
        adjustHold(ship,-held)
        diagnostic("Recovered unconfirmed Morph fuel")
    end
end
local function panelPlacement(excess)
    return {x=INTERACTION_DOCK.x,y=INTERACTION_DOCK.y-LOCALE_LAYOUT.y,scale=1,excess=excess}
end
local function panelMouse(mouse,placement)
    return {x=AREA.x+(mouse.x-placement.x)/placement.scale,
        y=AREA.y+(mouse.y-placement.y)/placement.scale}
end
local function drawMorph(ship,mouse,nativeMouse,placement)
    frameState=nil
    local rows=roster(ship)
    local visible={}
    for _,r in ipairs(rows) do if r.base then visible[#visible+1]=r end end
    if #visible==0 then return end
    local p=palette()
    local selectedRow=find(visible,selected)
    if not selectedRow then selected,page,expanded=nil,0,false end
    -- Synchronize the native manifest page, but do not select or expand
    -- on hover. Both native and side portraits require an explicit click.
    if not placement.excess then nativeHover(ship,rows,nativeMouse) end
    local rosterPages=math.max(1,math.ceil(#visible/4))
    rosterPage=math.max(0,math.min(rosterPage,rosterPages-1))
    local rosterSlots={}
    for i=1,4 do
        local row=visible[rosterPage*4+i]
        if row then
            local a=crewArea(i)
            rosterSlots[#rosterSlots+1]={area=a,row=row}
        end
    end
    skinPanel(expanded and AREA or SELECTOR,p)
    center(FONT_TITLE,139,6,"CREW INTERACTION",p.white)
    local hoverKey
    for _,item in ipairs(rosterSlots) do
        local a,r=item.area,item.row
        local over=inside(mouse.x,mouse.y,a)
        skinButton(a,true,over,p.edge,p.panel,selected==r.id)
        local tx=records[r.id]
        -- Preview the reserved form and distinguish members with a pending change.
        sprite(tx and tx.option.race or r.race,a.x+a.w/2,a.y+23,1)
        if tx then center(FONT_BOLD_COMPACT,a.x+a.w-9,a.y+3,"+",p.green) end
        center(FONT_BODY,a.x+a.w/2,a.y+45,fitName(FONT_BODY,r.name,a.w-8),p.white)
        if over then hoverKey="morph:crew:"..r.id end
    end
    if rosterPages>1 then
        drawArrow(RPREV,-1,true,mouse,p); drawArrow(RNEXT,1,true,mouse,p)
    end
    if not expanded then
        hoverSound(hoverKey)
        frameState={area=SELECTOR,row=selectedRow,slots={},roster=rosterSlots,pages=1,rosterPages=rosterPages}
        return
    end
    local current=byRace[selectedRow.race]
    local opts=availableOptions(ship,selectedRow)
    if #opts==0 then
        center(FONT_BOLD_COMPACT,439,50,"NO AVAILABLE TRANSFORMATIONS",p.muted)
    end
    local pages=math.max(1,math.ceil(#opts/ROWS))
    page=math.max(0,math.min(page,pages-1))
    local slots={}
    local hoveredWarning
    for i=1,ROWS do
        local o=opts[page*ROWS+i]
        if o then
            local a=cardArea(i)
            local over=inside(mouse.x,mouse.y,a)
            local tx=records[selectedRow.id]
            local enabled,reason=allowed(ship,selectedRow,o,tx and tx.option.fuel or 0)
            local reserved=tx and tx.option.race==o.race
            skinButton(a,enabled or reserved,over,p.edge,p.panel,reserved)
            sprite(o.race,a.x+18,a.y+17,0.95)
            -- A free form needs only its name; show a compact fuel cost
            -- exclusively for the forms that actually consume fuel.
            local name=o.name:upper()
            if o.fuel>0 then
                left(FONT_BOLD_COMPACT,a.x+34,a.y+3,fitName(FONT_BOLD_COMPACT,name,a.w-38),p.white)
                local c=enabled and p.white or p.muted
                local icon=nativeIcon("ui_icons/icon_fuel.png",16)
                if icon then
                    Graphics.CSurface.GL_SetColor(color(1,1,1))
                    renderIcon(icon,a.x+34,a.y+16)
                    left(FONT_BODY,a.x+52,a.y+18,tostring(o.fuel),c)
                else
                    left(FONT_BODY,a.x+34,a.y+18,tostring(o.fuel).." fuel",c)
                end
            else
                local lines=wrapBody(name,a.w-38)
                local y=a.y+(#lines>1 and 3 or 10)
                for n=1,math.min(2,#lines) do
                    left(FONT_BOLD_COMPACT,a.x+34,y+(n-1)*14,fitName(FONT_BOLD_COMPACT,lines[n],a.w-38),p.white)
                end
            end
            slots[#slots+1]={area=a,option=o}
            if over then
                hoverKey="morph:form:"..o.race
                if not enabled and not reserved then hoveredWarning=reason end
            end
        end
    end
    if pages>1 then
        drawArrow(PREV,-1,true,mouse,p); drawArrow(NEXT,1,true,mouse,p)
    end
    if hoveredWarning then
        center(FONT_BODY,439,6,fitName(FONT_BODY,hoveredWarning,292),p.red)
    else
        left(FONT_BOLD_COMPACT,300,6,fitName(FONT_BOLD_COMPACT,selectedRow.name,130),p.white)
        left(FONT_BODY,435,6,fitName(FONT_BODY,current and current.name or familyNames[selectedRow.base],pages>1 and 103 or 147),p.muted)
        if pages>1 then center(FONT_BODY,565,6,(page+1).."/"..pages,p.muted) end
    end
    hoverSound(hoverKey)
    frameState={area=AREA,row=selectedRow,slots=slots,roster=rosterSlots,pages=pages,rosterPages=rosterPages}
end
function MORPH.draw(ship,mouse)
    refreshDismissGuard(ship)
    local placement=panelPlacement(crewOverCapacity(ship))
    if dismissGuard then
        -- Keep the panel visible underneath the live native confirmation,
        -- but no hover sound or custom hit targets until it is answered.
        mouse={x=-10000,y=-10000}
    end
    local gl=Graphics.CSurface
    gl.GL_PushMatrix()
    gl.GL_Translate(placement.x,placement.y,0)
    gl.GL_Scale(placement.scale,placement.scale,1)
    gl.GL_Translate(-AREA.x,-AREA.y,0)
    local ok,err=pcall(drawMorph,ship,panelMouse(mouse,placement),mouse,placement)
    gl.GL_PopMatrix()
    if not ok then frameState=nil; error(err,0) end
    if frameState then frameState.placement=placement end
    if dismissGuard then frameState=nil; lastHoverKey=nil end
end
local applyTransformation
function MORPH.click(ship,x,y,isRefund)
    refreshDismissGuard(ship)
    local excess=crewOverCapacity(ship)
    if dismissGuard then
        -- Let native ConfirmWindow handle Yes/No, even in the dock.
        -- Button height is localized; allow the lower region of the
        -- anchored window to end the guard, with crew removal verified
        -- on subsequent frames. Never execute a dock edit on this click.
        if not isRefund and x>=dismissGuard.x and x<=dismissGuard.x+dismissGuard.w
            and y>=dismissGuard.y+52 and y<=dismissGuard.y+240 then
            dismissGuard=nil
        end
        frameState=nil
        return Defines.Chain.CONTINUE
    end
    if not isRefund then
        local candidate=dismissalCandidate(ship,x,y,excess)
        if candidate then
            dismissGuard=candidate; frameState=nil
            return Defines.Chain.CONTINUE
        end
    end
    -- Let Hyperspace process arrows, rename, dismiss, and crew reordering.
    if not isRefund and not excess then
        if inside(x,y,MANIFEST_PREV) then changeNativePage(-1)
        elseif inside(x,y,MANIFEST_NEXT) then changeNativePage(1) end
    end
    local f=frameState
    -- A modal can open/close between two renders. Never consume its click
    -- using hitboxes from the old interaction mode.
    if not f or f.placement.excess~=excess then
        frameState=nil; return Defines.Chain.CONTINUE
    end
    local mouse=panelMouse({x=x,y=y},f.placement)
    if not inside(mouse.x,mouse.y,f.area) then
        if not isRefund and not excess then
            local rows=roster(ship)
            local native=nativeHover(ship,rows,{x=x,y=y})
            if native and native.base then
                local visible={}
                for _,r in ipairs(rows) do if r.base then visible[#visible+1]=r end end
                local row,index=find(visible,native.id)
                if row then select(row,index); expanded=true end
            end
        end
        return Defines.Chain.CONTINUE
    end
    x,y=mouse.x,mouse.y
    if isRefund then
        -- Only refund a member actually targeted by this click.
        local id
        for _,slot in ipairs(f.roster) do if inside(x,y,slot.area) then id=slot.row.id; break end end
        if not id then
            for _,slot in ipairs(f.slots) do if inside(x,y,slot.area) then id=f.row.id; break end end
        end
        if id and refund(ship,id) then playNativeSound(SOUND_UNDO) end
        return Defines.Chain.PREEMPT
    end
    for _,slot in ipairs(f.roster) do
        if inside(x,y,slot.area) then select(slot.row); expanded=true; playNativeSound(SOUND_SELECT); return Defines.Chain.PREEMPT end
    end
    if f.rosterPages>1 and (inside(x,y,RPREV) or inside(x,y,RNEXT)) then
        rosterPage=(rosterPage+(inside(x,y,RPREV) and -1 or 1))%f.rosterPages
        playNativeSound(SOUND_SELECT)
    elseif f.pages>1 and (inside(x,y,PREV) or inside(x,y,NEXT)) then
        page=(page+(inside(x,y,PREV) and -1 or 1))%f.pages
        playNativeSound(SOUND_SELECT)
    else
        for _,slot in ipairs(f.slots) do
            if inside(x,y,slot.area) then
                local o=slot.option
                local old=records[f.row.id]
                if old and old.option.race==o.race and not excess then
                    refund(ship,f.row.id); playNativeSound(SOUND_UNDO)
                else
                    local rows=roster(ship)
                    local row=find(rows,f.row.id)
                    local credit=old and old.option.fuel or 0
                    if row and row.race==f.row.race and allowed(ship,row,o,credit) then
                        -- The new recruit can be the required sample. During
                        -- mandatory dismissal confirm immediately, before the
                        -- recruit can be dismissed and the sample lost.
                        if excess then
                            if old then refund(ship,row.id) end
                            adjustHold(ship,o.fuel)
                            local success=applyTransformation(ship,{id=row.id,source=row.race,option=o})
                            frameState=nil
                            playNativeSound(success and SOUND_SELECT or SOUND_FAIL)
                        else
                            adjustHold(ship,o.fuel-credit)
                            records[row.id]={id=row.id,source=row.race,option=o}
                            diagnostic("Morph selection: "..row.id.." "..row.race.." -> "..o.race)
                            if not old then order[#order+1]=row.id end
                            playNativeSound(SOUND_SELECT)
                        end
                    else playNativeSound(SOUND_FAIL) end
                end
                break
            end
        end
    end
    return Defines.Chain.PREEMPT
end
applyTransformation=function(ship,tx)
    local function settle(success)
        -- The price was reserved on click. Release its hold after success,
        -- or return the full price if the exact selected crew did not change.
        if success then
            local vars=Hyperspace.playerVariables
            vars[HOLD]=math.max(0,(vars[HOLD] or 0)-tx.option.fuel)
        else adjustHold(ship,-tx.option.fuel) end
    end
    local rows=roster(ship)
    local row=find(rows,tx.id)
    if not row or row.race~=tx.source or not allowed(ship,row,tx.option,tx.option.fuel) then
        settle(false)
        diagnostic("Morph transformation cancelled: requirements changed")
        return false
    end
    -- HS 1.23.2 exposes both ActivatedPower constructors and ActivatePower
    -- to Lua. The native method itself calls CrewMember_Extend::TransformRace
    -- on the power's owner, reinitializing its real blueprint, animation and
    -- stats. This deliberately avoids the race-based XML random selector.
    --
    -- Use a fresh, otherwise empty definition. Do not register it in the
    -- crew's real powers, run PreparePower, edit type/species, mask other
    -- crew, or fire a dialogue. Keep both Lua-owned objects alive until the
    -- synchronous call and verification finish.
    local target=row.crew
    local definition,power
    local ok,err=pcall(function()
        local room=target.iRoomId
        if type(room)~="number" or room<0 then error("crew has no valid room") end
        definition=Hyperspace.ActivatedPowerDefinition()
        definition.transformRace=tx.option.race
        -- Name the private power for other addons' ACTIVATE_POWER callbacks.
        pcall(function() definition.name="OUI_MORPH_TRANSFORM" end)
        power=Hyperspace.ActivatedPower(definition,target)
        power.powerShip=target.currentShipId
        power.powerRoom=room
        diagnostic("Morph native power dispatch: "..tx.id.." "..tx.source.." -> "..tx.option.race)
        power:ActivatePower()
    end)
    local verified,changed=pcall(function()
        return target.extend.selfId==tx.id and target.species==tx.option.race
            and (target.type==tx.option.race or target.extend.transformRace==tx.option.race)
    end)
    if verified and changed then
        settle(true)
        diagnostic("Morph transformed: "..tx.id.." -> "..tx.option.race)
        return true
    else
        settle(false)
        diagnostic("Morph transformation cancelled, fuel refunded: "..tostring(err or "native power did not change the crew")
            .." (call="..tostring(ok)..")")
        return false
    end
end
function MORPH.tick(ship)
    if #pending==0 then return end
    local gui=Hyperspace.App.gui
    if not ship then pending={}; return end
    if sessionOpen or gui.menu_pause or gui.choiceBoxOpen or gui.event_pause then return end
    applyTransformation(ship,table.remove(pending,1))
end

function MORPH.chatBlocked(ship)
    refreshDismissGuard(ship)
    return dismissGuard~=nil or crewOverCapacity(ship)
end
function MORPH.chatCards(ship)
    if MORPH.chatBlocked(ship) then return {} end
    local rows,total=nativeLayout(ship)
    if not rows then
        if not MORPH.chatLayoutWarned then
            MORPH.chatLayoutWarned=true
            diagnostic("Crew conversation manifest unavailable: no reliable crew order/capacity")
        end
        return {}
    end
    MORPH.chatLayoutWarned=false
    local pages=math.max(1,math.ceil(total/8))
    if nativeTotal~=total then nativePage=0 end
    nativeTotal,nativePages=total,pages
    if pages==1 then nativePage=0 end
    if nativePage==nil or nativePage>=pages then return {} end
    local slots=math.min(8,total-nativePage*8)
    local result={}
    for slot=0,slots-1 do
        local row=rows[nativePage*8+slot+1]
        if row and row.talkable then
            local a=portraitArea(slot,slots)
            if a then
                result[#result+1]={row=row,area={x=a.x+77,y=a.y-10,w=28,h=28}}
            end
        end
    end
    return result
end
-- Observe a native portrait press without swiping/dragging ourselves.
-- Exclude the native dismiss dialog and overflow; preserve its input.
function MORPH.chatNativePortrait(ship,x,y)
    refreshDismissGuard(ship)
    if dismissGuard or crewOverCapacity(ship) then return false end
    local rows,total=nativeLayout(ship)
    if not rows then return false end
    local pages=math.max(1,math.ceil(total/8))
    if nativeTotal~=total then nativePage=0 end
    nativeTotal,nativePages=total,pages
    if pages==1 then nativePage=0 end
    if nativePage==nil or nativePage>=pages then return false end
    local slots=math.min(8,total-nativePage*8)
    for slot=0,slots-1 do
        if rows[nativePage*8+slot+1] then
            local a=portraitArea(slot,slots)
            -- The native portrait (not the name/dismiss controls).
            if a and inside(x,y,{x=a.x,y=a.y,w=a.w,h=48}) then return true end
        end
    end
    return false
end
function MORPH.chatMember(ship,id)
    local ok,row=pcall(function()
        local list=ship.vCrewList
        for i=0,list:size()-1 do
            local r=MORPH.chatIdentity(list[i])
            if r and r.talkable and r.id==id then return r end
        end
    end)
    if ok then return row end
end
end

-- Chat buttons live on native crew portraits; reuse the manifest layout and
-- native page tracker. Keep the catalog strictly observational: the engine,
-- not this UI, resolves original MV lists, unique flags, rewards and quests.
function MORPH.initChat()
    local registry,observed={},{}
    local queue,pressed,hovered=nil,false,nil
    local nativeDrag=false
    local shownCards={}
    -- Scope native return-event routing to conversations started here.
    -- loc_ variables are reset by MV on jump; reset explicitly on load too.
    local returnKey="loc_oui_chat_active"
    local returnQuiet=nil
    -- Native modal route confirmed in-game. Start the selected native
    -- conversation directly: no introductory or test event. Never change
    -- bOpen, menu_pause, engine memory or native choice selection.
    -- Ports without native choice rendering (or which actually close the
    -- menu) keep the original ACCEPT path.
    local modalEnabled=not not Defines.RenderEvents.CHOICE_BOX
    local overlayActive,choiceRendered,choiceThisFrame=false,false,false
    local modalQuiet,modalMissTicks=0,0
    local overlayHiddenLogged=false
    local function clearReturn()
        Hyperspace.playerVariables[returnKey]=0
        returnQuiet=nil
    end
    local CHAT={}
    MORPH.chat=CHAT
    local function requirement(ship,req)
        if not req then return 1 end
        if req:sub(1,4)=="loc_" then
            return tonumber(Hyperspace.playerVariables[req]) or 0
        end
        local ok,v=pcall(function() return ship:HasEquipment(req,true) end)
        return ok and tonumber(v) or nil
    end
    local function eligible(ship,entry)
        if not entry.req then return true end
        local n=requirement(ship,entry.req)
        return n~=nil and n>=(entry.min or 1) and n<=(entry.max or 2147483647)
    end
    local function seenKey(event) return "oui_chat_seen_"..event end
    local function mark(event) Hyperspace.playerVariables[seenKey(event)]=1 end
    local function seen(event) return (Hyperspace.playerVariables[seenKey(event)] or 0)>0 end
    local function observe(event,fn)
        if type(script.on_game_event)=="function" then
            script.on_game_event(event,false,fn)
        end
    end
    -- OUI_CHAT_RETURN is a silent event, not another dialogue. The
    -- original native lists and every quest branch remain untouched.
    observe("OUI_CHAT_RETURN",clearReturn)
    -- A newly requested native Onboard menu must never inherit our scope.
    observe("STORAGE_CHECK_BUTTON",function()
        clearReturn()
        if CHAT.onStorageButton then CHAT.onStorageButton() end
    end)
    function CHAT.nativeModal()
        if not overlayActive then return false end
        local gui=Hyperspace.App.gui
        return gui.choiceBoxOpen or gui.event_pause or false
    end
    function CHAT.hideMenu()
        -- Hide only the actual tab renderer, only after the engine has
        -- drawn a native choice in this conversation. If choice rendering
        -- stops, reveal the menu again on the very next frame.
        local hide=overlayActive and modalEnabled and choiceRendered
            and Hyperspace.App.gui.menu_pause and Hyperspace.App.gui.choiceBoxOpen
        if hide and not overlayHiddenLogged then
            overlayHiddenLogged=true
            diagnostic("Chat modal: ship menu renderer suspended")
        end
        return hide
    end
    function CHAT.frameEnd()
        choiceRendered=choiceThisFrame
        choiceThisFrame=false
    end
    if Defines.RenderEvents.CHOICE_BOX then
        script.on_render_event(Defines.RenderEvents.CHOICE_BOX,function(choiceBox)
            if Hyperspace.App.gui.choiceBoxOpen then
                if overlayActive then choiceThisFrame=true end
            end
            return Defines.Chain.CONTINUE
        end,function(choiceBox) end)
    end
    function CHAT.update(ship)
        if overlayActive then
            local gui=Hyperspace.App.gui
            if not ship or ship.bJumping then
                overlayActive=false
                modalEnabled=false
                choiceRendered,choiceThisFrame=false,false
                queue=nil
            elseif CHAT.nativeModal() then
                modalQuiet=0
                -- Self-check the REAL native dialog silently. If a port
                -- never draws its open choice box, keep the native menu
                -- visible so ACCEPT remains accessible. Do not reload
                -- the event: it may already have awarded effects.
                if gui.menu_pause and gui.choiceBoxOpen
                    and not choiceRendered and not choiceThisFrame then
                    modalMissTicks=modalMissTicks+1
                    if modalEnabled and modalMissTicks>=60 then
                        modalEnabled=false
                        diagnostic("Chat modal: native dialog not rendered; using ACCEPT for subsequent conversations")
                    end
                else
                    modalMissTicks=0
                end
            else
                modalQuiet=modalQuiet+1
                modalMissTicks=0
                if modalQuiet>=30 then
                    diagnostic("Chat modal completed; native menu still open="..tostring(gui.menu_pause))
                    overlayActive=false
                    choiceRendered,choiceThisFrame=false,false
                end
            end
        end
        if returnQuiet==nil then return end
        if not ship or ship.bJumping or (Hyperspace.playerVariables[returnKey] or 0)==0 then
            clearReturn(); return
        end
        local gui=Hyperspace.App.gui
        if gui.event_pause or gui.choiceBoxOpen then
            returnQuiet=0
        else
            -- Some quest branches (e.g. accepted Ellie quests) have no
            -- storage return at all. Give the native queue time to run,
            -- then release the marker even when no return event occurred.
            returnQuiet=returnQuiet+1
            if returnQuiet>=30 then clearReturn() end
        end
    end
    local function watch(group)
        for _,entry in ipairs(group.entries) do
            local name=entry.event
            if not observed[name] then
                observed[name]=true
                observe(name,function() mark(name) end)
            end
        end
        if group.fallback then
            -- Native fallback means no currently eligible unique dialogue
            -- remains. This also catches an older save where previous
            -- conversations predate the UI; do not mark locked dialogues.
            observe(group.fallback,function()
                local ship=Hyperspace.ships.player
                if ship then
                    for _,entry in ipairs(group.entries) do
                        if eligible(ship,entry) then mark(entry.event) end
                    end
                end
            end)
        end
    end
    local function register(group)
        for _,race in ipairs(group.races) do registry[race]=group end
        watch(group)
    end
    -- Additional addons may opt in explicitly; no guesses from race names.
    EXT.api.registerCrewConversation=EXT.wrap(function(spec)
        EXT.check(type(spec)=="table","conversation must be a table")
        local g={event=EXT.id(spec.event,"conversation.event"),races=EXT.copyStrings(spec.races,"conversation.races",1,64,true),entries={}}
        if spec.fallback then g.fallback=EXT.id(spec.fallback,"conversation.fallback") end
        local claimed={}
        for _,race in ipairs(g.races) do
            EXT.check(not registry[race] and not claimed[race],"duplicate conversation race: "..race)
            claimed[race]=true
        end
        for _,entry in ipairs(EXT.sequence(spec.entries,"conversation.entries",0,256)) do
            EXT.check(type(entry)=="table","conversation entry must be a table")
            local row={event=EXT.id(entry.event,"entry.event")}
            if entry.req then row.req=EXT.id(entry.req,"entry.req") end
            row.min=EXT.integer(entry.min or 1,0,2147483647,"entry.min")
            row.max=EXT.integer(entry.max or 2147483647,row.min,2147483647,"entry.max")
            g.entries[#g.entries+1]=row
        end
        register(g)
    end)
    -- MV 5.5.1: exact active list entries and their original requirements.
    local catalog={
        {event="SOCIALIZE_TULLY_LIST",races={"unique_tully"},fallback="SOCIALIZE_TULLY_NOTHING",entries={
            {event="SOCIALIZE_TULLY_GENERIC_1"},
            {event="SOCIALIZE_TULLY_GENERIC_2"},
            {event="SOCIALIZE_TULLY_GENERIC_3"},
            {event="SOCIALIZE_TULLY_GENERIC_4"},
            {event="SOCIALIZE_TULLY_GENERIC_5"},
            {event="SOCIALIZE_TULLY_FREDDY_1",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_FREDDY_2",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_TURZIL_1",req="unique_turzil",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_TURZIL_2",req="unique_turzil",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_ALKRAM_1",req="unique_alkram",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_DEVORAK_1",req="unique_devorak",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_HAYNES_LIST",races={"unique_haynes"},fallback="SOCIALIZE_HAYNES_NOTHING",entries={
            {event="SOCIALIZE_HAYNES_GENERIC_1"},
            {event="SOCIALIZE_HAYNES_GENERIC_2"},
            {event="SOCIALIZE_HAYNES_GENERIC_3"},
            {event="SOCIALIZE_HAYNES_GENERIC_4"},
            {event="SOCIALIZE_HAYNES_GENERIC_5"},
            {event="SOCIALIZE_HAYNES_GENERIC_6"},
            {event="SOCIALIZE_HAYNES_GENERIC_7"},
            {event="SOCIALIZE_HAYNES_GENERIC_8"},
            {event="SOCIALIZE_HAYNES_GENERIC_9"},
            {event="SOCIALIZE_HAYNES_GENERIC_10"},
            {event="SOCIALIZE_HAYNES_FREDDY_1",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_HAYNES_FREDDY_2",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_HAYNES_KAZ_1",req="unique_kaz",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_JERRY_LIST",races={"unique_jerry","unique_jerry_gun","unique_jerry_pony","unique_jerry_pony_crystal"},fallback="SOCIALIZE_JERRY_NOTHING",entries={
            {event="SOCIALIZE_JERRY_GENERIC_1"},
            {event="SOCIALIZE_JERRY_GENERIC_2"},
            {event="SOCIALIZE_JERRY_GENERIC_3"},
            {event="SOCIALIZE_JERRY_GENERIC_4"},
            {event="SOCIALIZE_JERRY_GENERIC_5"},
            {event="SOCIALIZE_JERRY_GENERIC_6"},
            {event="SOCIALIZE_JERRY_GENERIC_7"},
            {event="SOCIALIZE_JERRY_TUCO_1",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_JERRY_IRWIN_1",req="unique_irwin",min=1,max=2147483647},
            {event="SOCIALIZE_JERRY_NIGHTS_1",req="unique_nights",min=1,max=2147483647},
            {event="SOCIALIZE_A55_JERRY_1",req="LIST_A55",min=1,max=2147483647},
            {event="SOCIALIZE_GUNTPUT_JERRY_1",req="unique_guntput",min=1,max=2147483647},
            {event="SOCIALIZE_ELLIE_JERRY_1",req="LIST_CREW_ELLIE_COSTUME",min=1,max=2147483647},
            {event="SOCIALIZE_STEPHAN_JERRY_1",req="unique_ellie_stephan",min=1,max=2147483647},
            {event="SOCIALIZE_OOJ_JERRY_1",req="unique_ooj",min=1,max=2147483647},
            {event="SOCIALIZE_TONY_JERRY_1",req="unique_tonysr",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_JERRY_1",req="unique_ivar",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_ELLIE_LIST",races={"unique_ellie","unique_ellie_lvl2","unique_ellie_lvl3","unique_ellie_lvl4","unique_ellie_lvl5","unique_ellie_lvl6"},fallback="SOCIALIZE_ELLIE_NOTHING",entries={
            {event="SOCIALIZE_ELLIE_GENERIC_1"},
            {event="SOCIALIZE_ELLIE_GENERIC_2"},
            {event="SOCIALIZE_ELLIE_GENERIC_3"},
            {event="SOCIALIZE_ELLIE_GENERIC_4"},
            {event="SOCIALIZE_ELLIE_GENERIC_5"},
            {event="SOCIALIZE_ALKALI_ELLIE_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_ELLIE_JERRY_1",req="LIST_CREW_JERRY",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_STEPHAN_LIST",races={"unique_ellie_stephan"},fallback="SOCIALIZE_STEPHAN_NOTHING",entries={
            {event="SOCIALIZE_STEPHAN_GENERIC_1"},
            {event="SOCIALIZE_STEPHAN_GENERIC_2"},
            {event="SOCIALIZE_STEPHAN_GENERIC_3"},
            {event="SOCIALIZE_STEPHAN_GENERIC_4"},
            {event="SOCIALIZE_STEPHAN_GENERIC_5"},
            {event="SOCIALIZE_STEPHAN_JERRY_1",req="LIST_CREW_JERRY",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_TURZIL_LIST",races={"unique_turzil"},fallback="SOCIALIZE_TURZIL_NOTHING",entries={
            {event="SOCIALIZE_TURZIL_GENERIC_1"},
            {event="SOCIALIZE_TURZIL_GENERIC_2"},
            {event="SOCIALIZE_TURZIL_GENERIC_3"},
            {event="SOCIALIZE_TURZIL_GENERIC_4"},
            {event="SOCIALIZE_TURZIL_GENERIC_5"},
            {event="SOCIALIZE_TURZIL_GENERIC_6"},
            {event="SOCIALIZE_TULLY_TURZIL_1",req="unique_tully",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_TURZIL_2",req="unique_tully",min=1,max=2147483647},
            {event="SOCIALIZE_TYRDEO_TURZIL_1",req="unique_tyrdeo",min=1,max=2147483647},
            {event="SOCIALIZE_RUWEN_TURZIL_1",req="unique_ruwen",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_TURZIL_1",req="unique_tyerel",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_TURZIL_1",req="unique_mayeb",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_ANURAK_LIST",races={"unique_anurak"},fallback="SOCIALIZE_ANURAK_NOTHING",entries={
            {event="SOCIALIZE_ANURAK_GENERIC_1"},
            {event="SOCIALIZE_ANURAK_GENERIC_2"},
            {event="SOCIALIZE_ANURAK_GENERIC_3"},
            {event="SOCIALIZE_ANURAK_GENERIC_4"},
            {event="SOCIALIZE_ANURAK_DEVORAK_1",req="unique_devorak",min=1,max=2147483647},
            {event="SOCIALIZE_ANURAK_DEVORAK_2",req="unique_devorak",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_ANURAK_1",req="unique_obyn",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_ANURAK_2",req="ANURAK_OBYN_NOSYLVAN",min=1,max=2147483647},
            {event="SOCIALIZE_SYLVAN_TRIO_1",req="SYLVAN_TRIO",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_ANURAK_1",req="unique_ivar",min=1,max=2147483647},
            {event="SOCIALIZE_ANURAK_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_DEVORAK_LIST",races={"unique_devorak"},fallback="SOCIALIZE_DEVORAK_NOTHING",entries={
            {event="SOCIALIZE_DEVORAK_GENERIC_1"},
            {event="SOCIALIZE_DEVORAK_GENERIC_2"},
            {event="SOCIALIZE_DEVORAK_GENERIC_3"},
            {event="SOCIALIZE_DEVORAK_GENERIC_4"},
            {event="SOCIALIZE_DEVORAK_GENERIC_5"},
            {event="SOCIALIZE_ANURAK_DEVORAK_1",req="unique_anurak",min=1,max=2147483647},
            {event="SOCIALIZE_ANURAK_DEVORAK_2",req="unique_anurak",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_DEVORAK_1",req="unique_tully",min=1,max=2147483647},
            {event="SOCIALIZE_DESSIUS_DEVORAK_1",req="unique_dessius",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_MAFAN_LIST",races={"unique_mafan"},fallback="SOCIALIZE_MAFAN_NOTHING",entries={
            {event="SOCIALIZE_MAFAN_GENERIC_1"},
            {event="SOCIALIZE_MAFAN_GENERIC_2"},
            {event="SOCIALIZE_MAFAN_GENERIC_3"},
            {event="SOCIALIZE_MAFAN_GENERIC_4"},
            {event="SOCIALIZE_MAFAN_GENERIC_5"},
            {event="SOCIALIZE_ANURAK_MAFAN_1",req="unique_anurak",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_MAFAN_1",req="unique_mayeb",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_MAFAN_1",req="unique_tyerel",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_MAFAN_1",req="unique_symbiote",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_MAFAN_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_KAZ_MAFAN_1",req="unique_kaz",min=1,max=2147483647},
            {event="SOCIALIZE_ARIADNE_MAFAN_1",req="unique_ariadne",min=1,max=2147483647},
            {event="SOCIALIZE_FREDDY_MAFAN_1",req="unique_freddy",min=1,max=2147483647},
            {event="SOCIALIZE_BREACH_TRIO",req="BREACH_TRIO",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_FREDDY_LIST",races={"unique_freddy","unique_freddy_sombrero","unique_freddy_jester","unique_freddy_fedora","unique_freddy_twohats"},fallback="SOCIALIZE_FREDDY_NOTHING",entries={
            {event="SOCIALIZE_FREDDY_GENERIC_1"},
            {event="SOCIALIZE_FREDDY_GENERIC_2"},
            {event="SOCIALIZE_FREDDY_GENERIC_3"},
            {event="SOCIALIZE_FREDDY_GENERIC_4"},
            {event="SOCIALIZE_FREDDY_GENERIC_5"},
            {event="SOCIALIZE_FREDDY_GENERIC_6"},
            {event="SOCIALIZE_FREDDY_GENERIC_HAT",req="unique_freddy",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_FREDDY_1",req="unique_tully",min=1,max=2147483647},
            {event="SOCIALIZE_TULLY_FREDDY_2",req="unique_tully",min=1,max=2147483647},
            {event="SOCIALIZE_HAYNES_FREDDY_1",req="unique_haynes",min=1,max=2147483647},
            {event="SOCIALIZE_HAYNES_FREDDY_2",req="unique_haynes",min=1,max=2147483647},
            {event="SOCIALIZE_FREDDY_KAZ_1",req="unique_kaz",min=1,max=2147483647},
            {event="SOCIALIZE_FREDDY_KAZ_2",req="unique_kaz",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_FREDDY_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_FREDDY_1",req="unique_tyerel",min=1,max=2147483647},
            {event="SOCIALIZE_FREDDY_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_KAZ_LIST",races={"unique_kaz"},fallback="SOCIALIZE_KAZ_NOTHING",entries={
            {event="SOCIALIZE_KAZ_GENERIC_1"},
            {event="SOCIALIZE_KAZ_GENERIC_2"},
            {event="SOCIALIZE_KAZ_GENERIC_3"},
            {event="SOCIALIZE_KAZ_GENERIC_4"},
            {event="SOCIALIZE_KAZ_GENERIC_5"},
            {event="SOCIALIZE_KAZ_GENERIC_6"},
            {event="SOCIALIZE_KAZ_GENERIC_7"},
            {event="SOCIALIZE_HAYNES_KAZ_1",req="unique_haynes",min=1,max=2147483647},
            {event="SOCIALIZE_FREDDY_KAZ_1",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_FREDDY_KAZ_2",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_KAZ_CLONEBAY_1",req="clonebay",min=1,max=2147483647},
            {event="SOCIALIZE_KAZ_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
            {event="SOCIALIZE_ARIADNE_KAZ_1",req="unique_ariadne",min=1,max=2147483647},
            {event="SOCIALIZE_BREACH_TRIO",req="BREACH_TRIO",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_TUCO_LIST",races={"unique_tuco"},fallback="SOCIALIZE_TUCO_NOTHING",entries={
            {event="SOCIALIZE_TUCO_GENERIC_1"},
            {event="SOCIALIZE_TUCO_GENERIC_2"},
            {event="SOCIALIZE_TUCO_GENERIC_3"},
            {event="SOCIALIZE_TUCO_GENERIC_4"},
            {event="SOCIALIZE_TUCO_GENERIC_5"},
            {event="SOCIALIZE_TUCO_NIGHTS_1",req="unique_nights",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_NIGHTS_2",req="unique_nights",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_NIGHTS_3",req="unique_nights",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_ARIADNE_1",req="unique_ariadne",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_ARIADNE_2",req="unique_ariadne",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_GUNTPUT_1",req="unique_guntput",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_TUCO_1",req="unique_obyn",min=1,max=2147483647},
            {event="SOCIALIZE_JERRY_TUCO_1",req="LIST_CREW_JERRY",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_TUCO_1",req="unique_tyerel",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_ARIADNE_LIST",races={"unique_ariadne"},fallback="SOCIALIZE_ARIADNE_NOTHING",entries={
            {event="SOCIALIZE_ARIADNE_GENERIC_1"},
            {event="SOCIALIZE_ARIADNE_GENERIC_2"},
            {event="SOCIALIZE_ARIADNE_GENERIC_3"},
            {event="SOCIALIZE_ARIADNE_GENERIC_4"},
            {event="SOCIALIZE_ARIADNE_GENERIC_5"},
            {event="SOCIALIZE_ARIADNE_GENERIC_6"},
            {event="SOCIALIZE_ALKALI_ARIADNE_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_ARIADNE_1",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_ARIADNE_2",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_DIANESH_ARIADNE_1",req="unique_dianesh",min=1,max=2147483647},
            {event="SOCIALIZE_ARIADNE_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
            {event="SOCIALIZE_ARIADNE_KAZ_1",req="unique_kaz",min=1,max=2147483647},
            {event="SOCIALIZE_BREACH_TRIO",req="BREACH_TRIO",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_VORTIGON_LIST",races={"unique_vortigon"},fallback="SOCIALIZE_VORTIGON_NOTHING",entries={
        }},
        {event="SOCIALIZE_SYMBIOTE_LIST",races={"unique_symbiote"},fallback="SOCIALIZE_SYMBIOTE_NOTHING",entries={
            {event="SOCIALIZE_SYMBIOTE_GENERIC_1"},
            {event="SOCIALIZE_SYMBIOTE_GENERIC_2"},
            {event="SOCIALIZE_SYMBIOTE_GENERIC_3"},
            {event="SOCIALIZE_SYMBIOTE_GENERIC_4"},
            {event="SOCIALIZE_SYMBIOTE_GENERIC_5"},
            {event="SOCIALIZE_SYMBIOTE_BILLY_1",req="unique_billy",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_TONY_1",req="unique_tonysr",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_TONY_2",req="unique_tonysr",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_SYMBIOTE_1",req="unique_mayeb",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_RUWEN_LIST",races={"unique_ruwen"},fallback="SOCIALIZE_RUWEN_NOTHING",entries={
            {event="SOCIALIZE_RUWEN_GENERIC_1"},
            {event="SOCIALIZE_RUWEN_GENERIC_2"},
            {event="SOCIALIZE_RUWEN_GENERIC_3"},
            {event="SOCIALIZE_RUWEN_GENERIC_4"},
            {event="SOCIALIZE_RUWEN_GENERIC_5"},
            {event="SOCIALIZE_RUWEN_TURZIL_1",req="unique_turzil",min=1,max=2147483647},
            {event="SOCIALIZE_RUWEN_DIANESH_1",req="unique_dianesh",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_RUWEN_1",req="unique_tyerel",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_DIANESH_LIST",races={"unique_dianesh"},fallback="SOCIALIZE_DIANESH_NOTHING",entries={
            {event="SOCIALIZE_DIANESH_GENERIC_1"},
            {event="SOCIALIZE_DIANESH_GENERIC_2"},
            {event="SOCIALIZE_DIANESH_GENERIC_3"},
            {event="SOCIALIZE_DIANESH_GENERIC_4"},
            {event="SOCIALIZE_DIANESH_GENERIC_5"},
            {event="SOCIALIZE_DIANESH_ARIADNE_1",req="unique_ariadne",min=1,max=2147483647},
            {event="SOCIALIZE_DIANESH_SLOCKNOG_1",req="unique_slocknog",min=1,max=2147483647},
            {event="SOCIALIZE_DIANESH_MISSILE_1",req="MISSILES_ROCK",min=1,max=2147483647},
            {event="SOCIALIZE_RUWEN_DIANESH_1",req="unique_ruwen",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_NIGHTS_LIST",races={"unique_nights"},fallback="SOCIALIZE_NIGHTS_NOTHING",entries={
            {event="SOCIALIZE_NIGHTS_GENERIC_1"},
            {event="SOCIALIZE_NIGHTS_GENERIC_2"},
            {event="SOCIALIZE_NIGHTS_GENERIC_3"},
            {event="SOCIALIZE_NIGHTS_GENERIC_4"},
            {event="SOCIALIZE_NIGHTS_GENERIC_5"},
            {event="SOCIALIZE_NIGHTS_GENERIC_6"},
            {event="SOCIALIZE_TUCO_NIGHTS_1",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_NIGHTS_2",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_NIGHTS_3",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_JERRY_NIGHTS_1",req="unique_jerry",min=1,max=2147483647},
            {event="SOCIALIZE_GUNTPUT_NIGHTS_1",req="unique_guntput",min=1,max=2147483647},
            {event="SOCIALIZE_NIGHTS_ALKALI_1",req="unique_alkali",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_SLOCKNOG_LIST",races={"unique_slocknog"},fallback="SOCIALIZE_SLOCKNOG_NOTHING",entries={
            {event="SOCIALIZE_SLOCKNOG_INSULT_1",req="loc_slocknog_insult",min=1,max=2147483647},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_1",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_2",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_3",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_4",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_5",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_6",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SLOCKNOG_GENERIC_7",req="loc_slocknog_insult",min=0,max=0},
            {event="SOCIALIZE_SYLVAN_SLOCKNOG_1",req="unique_sylvan",min=1,max=2147483647},
            {event="SOCIALIZE_DIANESH_SLOCKNOG_1",req="unique_dianesh",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_IRWIN_LIST",races={"unique_irwin"},fallback="SOCIALIZE_IRWIN_NOTHING",entries={
            {event="SOCIALIZE_IRWIN_GENERIC_1"},
            {event="SOCIALIZE_IRWIN_GENERIC_2"},
            {event="SOCIALIZE_IRWIN_GENERIC_3"},
            {event="SOCIALIZE_IRWIN_GENERIC_4"},
            {event="SOCIALIZE_IRWIN_GENERIC_5"},
            {event="SOCIALIZE_IRWIN_GENERIC_6"},
            {event="SOCIALIZE_IRWIN_GENERIC_7"},
            {event="SOCIALIZE_IRWIN_ALKALI_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_IRWIN_SYLVAN_1",req="unique_sylvan",min=1,max=2147483647},
            {event="SOCIALIZE_IRWIN_SYLVAN_2",req="unique_sylvan",min=1,max=2147483647},
            {event="SOCIALIZE_IRWIN_SYLVAN_3",req="unique_sylvan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_BILLY_LIST",races={"unique_billy"},fallback="SOCIALIZE_BILLY_NOTHING",entries={
            {event="SOCIALIZE_BILLY_GENERIC_1"},
            {event="SOCIALIZE_BILLY_GENERIC_2"},
            {event="SOCIALIZE_BILLY_GENERIC_3"},
            {event="SOCIALIZE_BILLY_GENERIC_4"},
            {event="SOCIALIZE_BILLY_GENERIC_5"},
            {event="SOCIALIZE_METYUNT_BILLY_1",req="unique_metyunt",min=1,max=2147483647},
            {event="SOCIALIZE_METYUNT_BILLY_2",req="unique_metyunt",min=1,max=2147483647},
            {event="SOCIALIZE_METYUNT_BILLY_3",req="unique_metyunt",min=1,max=2147483647},
            {event="SOCIALIZE_GUNTPUT_BILLY_1",req="unique_guntput",min=1,max=2147483647},
            {event="SOCIALIZE_TONY_BILLY_1",req="unique_tonysr",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_BILLY_1",req="unique_symbiote",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_SYLVAN_LIST",races={"unique_sylvan"},fallback="SOCIALIZE_SYLVAN_NOTHING",entries={
            {event="SOCIALIZE_SYLVAN_GENERIC_1"},
            {event="SOCIALIZE_SYLVAN_GENERIC_2"},
            {event="SOCIALIZE_SYLVAN_GENERIC_3"},
            {event="SOCIALIZE_SYLVAN_GENERIC_4"},
            {event="SOCIALIZE_SYLVAN_GENERIC_5"},
            {event="SOCIALIZE_SYLVAN_GENERIC_6"},
            {event="SOCIALIZE_SYLVAN_GENERIC_7"},
            {event="SOCIALIZE_SYLVAN_GENERIC_8"},
            {event="SOCIALIZE_SYLVAN_GENERIC_9"},
            {event="SOCIALIZE_SYLVAN_SLOCKNOG_1",req="unique_slocknog",min=1,max=2147483647},
            {event="SOCIALIZE_SYLVAN_DYLAN_1",req="dylan",min=1,max=2147483647},
            {event="SOCIALIZE_SYLVAN_TRIO_1",req="SYLVAN_TRIO",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_DESSIUS_LIST",races={"unique_dessius"},fallback="SOCIALIZE_DESSIUS_NOTHING",entries={
            {event="SOCIALIZE_DESSIUS_GENERIC_1"},
            {event="SOCIALIZE_DESSIUS_GENERIC_2"},
            {event="SOCIALIZE_DESSIUS_GENERIC_3"},
            {event="SOCIALIZE_DESSIUS_GENERIC_4"},
            {event="SOCIALIZE_DESSIUS_GENERIC_5"},
            {event="SOCIALIZE_DESSIUS_DEVORAK_1",req="unique_devorak",min=1,max=2147483647},
            {event="SOCIALIZE_DESSIUS_EATER_1",req="unique_eater",min=1,max=2147483647},
            {event="SOCIALIZE_DESSIUS_TONY_1",req="unique_tonysr",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_ANOINTED_LIST",races={"unique_anointed"},fallback="SOCIALIZE_ANOINTED_NOTHING",entries={
            {event="SOCIALIZE_ANOINTED_GENERIC_1"},
        }},
        {event="SOCIALIZE_EATER_LIST",races={"unique_eater"},fallback="SOCIALIZE_EATER_NOTHING",entries={
            {event="SOCIALIZE_EATER_GENERIC_1",req="SOCIALIZE_BEACON_REQS",min=1,max=2147483647},
            {event="SOCIALIZE_EATER_GENERIC_2",req="SOCIALIZE_BEACON_REQS",min=1,max=2147483647},
            {event="SOCIALIZE_EATER_GENERIC_3",req="SOCIALIZE_BEACON_REQS",min=1,max=2147483647},
            {event="SOCIALIZE_EATER_GENERIC_4",req="SOCIALIZE_BEACON_REQS",min=1,max=2147483647},
            {event="SOCIALIZE_EATER_GENERIC_5",req="SOCIALIZE_BEACON_REQS",min=1,max=2147483647},
            {event="SOCIALIZE_EATER_GENERIC_6",req="SOCIALIZE_BEACON_REQS",min=1,max=2147483647},
            {event="SOCIALIZE_EATER_NO_SOLUTION",req="SOCIALIZE_BEACON_REQS",min=0,max=0},
            {event="SOCIALIZE_DESSIUS_EATER_1",req="unique_dessius",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_MAYEB_LIST",races={"unique_mayeb"},fallback="SOCIALIZE_MAYEB_NOTHING",entries={
            {event="SOCIALIZE_MAYEB_GENERIC_1"},
            {event="SOCIALIZE_MAYEB_GENERIC_2"},
            {event="SOCIALIZE_MAYEB_GENERIC_3"},
            {event="SOCIALIZE_MAYEB_GENERIC_4"},
            {event="SOCIALIZE_MAYEB_GENERIC_5"},
            {event="SOCIALIZE_MAYEB_GENERIC_6"},
            {event="SOCIALIZE_MAYEB_TYEREL_1",req="unique_tyerel",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_TYRDEO_1",req="unique_tyrdeo",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_SYMBIOTE_1",req="unique_symbiote",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_MAYEB_1",req="unique_ivar",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_MAYEB_2",req="unique_ivar",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_TURZIL_1",req="unique_turzil",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_IVAR_LIST",races={"unique_ivar"},fallback="SOCIALIZE_IVAR_NOTHING",entries={
            {event="SOCIALIZE_IVAR_GENERIC_1",req="COUNT_ALL_CREW",min=2,max=2147483647},
            {event="SOCIALIZE_IVAR_GENERIC_2"},
            {event="SOCIALIZE_IVAR_GENERIC_3",req="COUNT_ALL_CREW",min=2,max=2147483647},
            {event="SOCIALIZE_IVAR_NO_CREW",req="COUNT_ALL_CREW",min=1,max=1},
            {event="SOCIALIZE_IVAR_GENERIC_4"},
            {event="SOCIALIZE_IVAR_GENERIC_5"},
            {event="SOCIALIZE_IVAR_MAYEB_1",req="unique_mayeb",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_MAYEB_2",req="unique_mayeb",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_TYEREL_1",req="unique_tyerel",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_ALKALI_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_ALKALI_2",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_JERRY_1",req="LIST_CREW_JERRY",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_ANURAK_1",req="unique_anurak",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_TYRDEO_1",req="unique_tyrdeo",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_TYEREL_LIST",races={"unique_tyerel"},fallback="SOCIALIZE_TYEREL_NOTHING",entries={
            {event="SOCIALIZE_TYEREL_GENERIC_1"},
            {event="SOCIALIZE_TYEREL_GENERIC_2"},
            {event="SOCIALIZE_TYEREL_GENERIC_3"},
            {event="SOCIALIZE_TYEREL_GENERIC_4"},
            {event="SOCIALIZE_TYEREL_FREDDY_1",req="unique_freddy",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_RUWEN_1",req="unique_ruwen",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_TURZIL_1",req="unique_turzil",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_TYEREL_1",req="unique_ivar",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_TYEREL_1",req="unique_mayeb",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_TUCO_1",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_TYEREL_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_ALKALI_LIST",races={"unique_alkali"},fallback="SOCIALIZE_ALKALI_NOTHING",entries={
            {event="SOCIALIZE_ALKALI_GENERIC_1"},
            {event="SOCIALIZE_ALKALI_GENERIC_2"},
            {event="SOCIALIZE_ALKALI_GENERIC_3"},
            {event="SOCIALIZE_ALKALI_GENERIC_4"},
            {event="SOCIALIZE_ALKALI_GENERIC_5"},
            {event="SOCIALIZE_ALKALI_OOJ_1",req="unique_ooj",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_OOJ_2",req="unique_ooj",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_FREDDY_1",req="LIST_CREW_FREDDY",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_ARIADNE_1",req="unique_ariadne",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_ELLIE_1",req="LIST_CREW_ELLIE_COSTUME",min=1,max=2147483647},
            {event="SOCIALIZE_IRWIN_ALKALI_1",req="unique_irwin",min=1,max=2147483647},
            {event="SOCIALIZE_NIGHTS_ALKALI_1",req="unique_nights",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_ALKALI_1",req="unique_ivar",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_ALKALI_2",req="unique_ivar",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_MAFAN_1",req="unique_mafan",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_TYRDEO_LIST",races={"unique_tyrdeo"},fallback="SOCIALIZE_TYRDEO_NOTHING",entries={
            {event="SOCIALIZE_TYRDEO_GENERIC_1"},
            {event="SOCIALIZE_TYRDEO_GENERIC_2"},
            {event="SOCIALIZE_TYRDEO_GENERIC_3"},
            {event="SOCIALIZE_TYRDEO_GENERIC_4"},
            {event="SOCIALIZE_TYRDEO_GENERIC_5"},
            {event="SOCIALIZE_TYRDEO_TURZIL_1",req="unique_turzil",min=1,max=2147483647},
            {event="SOCIALIZE_TYRDEO_OOJ_WEALSEY_1",req="OOJ_AND_BIRD",min=1,max=2147483647},
            {event="SOCIALIZE_MAYEB_TYRDEO_1",req="unique_mayeb",min=1,max=2147483647},
            {event="SOCIALIZE_IVAR_TYRDEO_1",req="unique_ivar",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_ALKRAM_LIST",races={"unique_alkram"},fallback="SOCIALIZE_ALKRAM_NOTHING",entries={
            {event="SOCIALIZE_ALKRAM_GENERIC_1"},
            {event="SOCIALIZE_ALKRAM_GENERIC_2"},
            {event="SOCIALIZE_ALKRAM_GENERIC_3"},
            {event="SOCIALIZE_ALKRAM_GENERIC_4"},
            {event="SOCIALIZE_ALKRAM_GENERIC_5"},
            {event="SOCIALIZE_ALKRAM_GENERIC_6"},
            {event="SOCIALIZE_TULLY_ALKRAM_1",req="unique_tully",min=1,max=2147483647},
            {event="SOCIALIZE_ALKRAM_ARIADNE_1",req="unique_ariadne",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_TONY_LIST",races={"unique_tonysr"},fallback="SOCIALIZE_TONY_NOTHING",entries={
            {event="SOCIALIZE_TONY_GENERIC_1"},
            {event="SOCIALIZE_TONY_GENERIC_2"},
            {event="SOCIALIZE_TONY_GENERIC_3"},
            {event="SOCIALIZE_TONY_GENERIC_4"},
            {event="SOCIALIZE_TONY_GENERIC_5"},
            {event="SOCIALIZE_TONY_GENERIC_6"},
            {event="SOCIALIZE_DESSIUS_TONY_1",req="unique_dessius",min=1,max=2147483647},
            {event="SOCIALIZE_TONY_BILLY_1",req="LIST_VARIANT_BILLY",min=1,max=2147483647},
            {event="SOCIALIZE_TONY_JERRY_1",req="unique_jerry",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_TONY_1",req="unique_symbiote",min=1,max=2147483647},
            {event="SOCIALIZE_SYMBIOTE_TONY_2",req="unique_symbiote",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_OOJ_LIST",races={"unique_ooj"},fallback="SOCIALIZE_OOJ_NOTHING",entries={
            {event="SOCIALIZE_OOJ_GENERIC_1"},
            {event="SOCIALIZE_OOJ_GENERIC_2"},
            {event="SOCIALIZE_OOJ_GENERIC_3"},
            {event="SOCIALIZE_OOJ_GENERIC_4"},
            {event="SOCIALIZE_OOJ_GENERIC_5"},
            {event="SOCIALIZE_OOJ_GENERIC_6"},
            {event="SOCIALIZE_TYRDEO_OOJ_WEALSEY_1",req="TYRDEO_AND_BIRD",min=1,max=2147483647},
            {event="SOCIALIZE_OOJ_MORPH_1",req="SOCIALIZE_OOJ_MORPH",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_OOJ_1",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_ALKALI_OOJ_2",req="unique_alkali",min=1,max=2147483647},
            {event="SOCIALIZE_OOJ_JERRY_1",req="unique_jerry",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_AENWITHE_LIST",races={"unique_wither"},fallback="SOCIALIZE_AENWITHE_NOTHING",entries={
        }},
        {event="SOCIALIZE_GUNTPUT_LIST",races={"unique_guntput"},fallback="SOCIALIZE_GUNTPUT_NOTHING",entries={
            {event="SOCIALIZE_GUNTPUT_GENERIC_1"},
            {event="SOCIALIZE_GUNTPUT_GENERIC_2"},
            {event="SOCIALIZE_GUNTPUT_GENERIC_3"},
            {event="SOCIALIZE_GUNTPUT_GENERIC_4"},
            {event="SOCIALIZE_GUNTPUT_GENERIC_5"},
            {event="SOCIALIZE_GUNTPUT_GENERIC_6"},
            {event="SOCIALIZE_GUNTPUT_JERRY_1",req="unique_jerry",min=1,max=2147483647},
            {event="SOCIALIZE_GUNTPUT_NIGHTS_1",req="unique_nights",min=1,max=2147483647},
            {event="SOCIALIZE_GUNTPUT_BILLY_1",req="LIST_VARIANT_BILLY",min=1,max=2147483647},
            {event="SOCIALIZE_TUCO_GUNTPUT_1",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_METYUNT_GUNTPUT_1",req="unique_metyunt",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_METYUNT_LIST",races={"unique_metyunt"},fallback="SOCIALIZE_METYUNT_NOTHING",entries={
            {event="SOCIALIZE_METYUNT_GENERIC_1"},
            {event="SOCIALIZE_METYUNT_GENERIC_2"},
            {event="SOCIALIZE_METYUNT_GENERIC_3"},
            {event="SOCIALIZE_METYUNT_GENERIC_4"},
            {event="SOCIALIZE_METYUNT_GENERIC_5"},
            {event="SOCIALIZE_METYUNT_BILLY_1",req="LIST_VARIANT_BILLY",min=1,max=2147483647},
            {event="SOCIALIZE_METYUNT_BILLY_2",req="LIST_VARIANT_BILLY",min=1,max=2147483647},
            {event="SOCIALIZE_METYUNT_BILLY_3",req="LIST_VARIANT_BILLY",min=1,max=2147483647},
            {event="SOCIALIZE_METYUNT_GUNTPUT_1",req="unique_guntput",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_METYUNT_1",req="unique_obyn",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_OBYN_LIST",races={"unique_obyn"},fallback="SOCIALIZE_OBYN_NOTHING",entries={
            {event="SOCIALIZE_OBYN_GENERIC_1"},
            {event="SOCIALIZE_OBYN_GENERIC_2"},
            {event="SOCIALIZE_OBYN_GENERIC_3"},
            {event="SOCIALIZE_OBYN_GENERIC_4"},
            {event="SOCIALIZE_OBYN_GENERIC_5"},
            {event="SOCIALIZE_OBYN_METYUNT_1",req="unique_metyunt",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_TUCO_1",req="unique_tuco",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_ANURAK_1",req="unique_anurak",min=1,max=2147483647},
            {event="SOCIALIZE_OBYN_ANURAK_2",req="ANURAK_OBYN_NOSYLVAN",min=1,max=2147483647},
            {event="SOCIALIZE_SYLVAN_TRIO_1",req="SYLVAN_TRIO",min=1,max=2147483647},
        }},
        {event="SOCIALIZE_QUEEN_LIST",races={"unique_queen","easter_angel"},fallback="SOCIALIZE_QUEEN_NOTHING",entries={
            {event="SOCIALIZE_QUEEN_GENERIC_1"},
            {event="SOCIALIZE_QUEEN_GENERIC_2"},
            {event="SOCIALIZE_QUEEN_GENERIC_3"},
        }},
        {event="SOCIALIZE_A55_LIST",races={"A55_BATTLE","A55_BOARDER"},fallback="SOCIALIZE_A55_NOTHING",entries={
            {event="SOCIALIZE_A55_GENERIC_1"},
            {event="SOCIALIZE_A55_GENERIC_2"},
            {event="SOCIALIZE_A55_GENERIC_3"},
            {event="SOCIALIZE_A55_GENERIC_4"},
            {event="SOCIALIZE_A55_GENERIC_5"},
            {event="SOCIALIZE_A55_GENERIC_6"},
            {event="SOCIALIZE_A55_JERRY_1",req="unique_jerry",min=1,max=2147483647},
            {event="SOCIALIZE_A55_DOCTOR_1",req="LIST_DOCTOR_DRONES",min=1,max=2147483647},
            {event="SOCIALIZE_A55_DOCTOR_2",req="LIST_DOCTOR_DRONES",min=1,max=2147483647},
            {event="SOCIALIZE_A55_DOCTOR_3",req="LIST_DOCTOR_DRONES",min=1,max=2147483647},
            {event="SOCIALIZE_A55_DOCTOR_4",req="LIST_DOCTOR_DRONES",min=1,max=2147483647},
            {event="SOCIALIZE_A55_DOCTOR_5",req="LIST_DOCTOR_DRONES",min=1,max=2147483647},
            {event="SOCIALIZE_A55_DOCTOR_AENWITHE_1",req="SOCIALIZE_A55_AENWITHE_DOCTOR",min=1,max=2147483647},
        }},
    }
    -- All native unique crew use the same direct modal route, including
    -- the four groups with roster/system effects. No Lua crew pointer is
    -- kept across the event. The native engine applies all consequences.
    -- Unknown external groups retain their existing ACCEPT fallback.
    local modalGroups={}
    for _,group in ipairs(catalog) do
        register(group)
        modalGroups[group]=true
    end
    -- A55 is an inventory drone with a crew shell, not a manifest
    -- member. Native STORAGE_CHECK_CREW_REAL uses LIST_A55 even when
    -- the drone is not deployed. Give it its own header access.
    local a55Group=registry.A55_BATTLE
    local function a55Present(ship)
        return (requirement(ship,"LIST_A55") or 0)>0
            or (requirement(ship,"A55_BATTLE") or 0)>0
            or (requirement(ship,"A55_BOARDER") or 0)>0
    end
    local gnomeGroup={event="GNOME_SHAKE",races={"gnome"},entries={},kind="gnome"}
    register(gnomeGroup)
    modalGroups[gnomeGroup]=true

    local function jerryActions(ship,race)
        if race=="unique_jerry_pony" or race=="unique_jerry_pony_crystal" then return true end
        if race~="unique_jerry_gun" then return false end
        return (requirement(ship,"JERRY_AND_HORSE") or 0)>0
            or (requirement(ship,"JERRY_AND_CRYSTAL") or 0)>0
    end
    local function questAvailable(ship)
        return (requirement(ship,"ELLIE_QUEST_CHECK") or 0)>0
            and (requirement(ship,"loc_ellie_fail") or 0)==0
            and (requirement(ship,"loc_ellie_quest_progress") or 0)==0
            and (requirement(ship,"loc_ellie_quest_count") or 0)<5
    end
    local function unread(ship,group)
        if group.kind=="gnome" then return true end
        if group.event=="SOCIALIZE_ELLIE_LIST" and questAvailable(ship) then return true end
        for _,entry in ipairs(group.entries) do
            if eligible(ship,entry) and not seen(entry.event) then return true end
        end
        return false
    end
    local function safe(ship)
        local gui=Hyperspace.App.gui
        return ship and not ship.bJumping and not gui.dangerLocation
            and not gui.event_pause and not gui.choiceBoxOpen
    end
    local function conversation(row)
        if not row then return end
        -- Crew definitions can report a base species as well as an
        -- exact custom blueprint. Never identify by the displayed name.
        for _,key in ipairs({row.race or "",row.species or "",row.blueprintRace or ""}) do
            if registry[key] then return registry[key],key end
        end
    end
    local function cards(ship)
        if not ship then return {} end
        local result={}
        local hasGnomeCard,hasA55Card=false,false
        for _,c in ipairs(MORPH.chatCards(ship)) do
            c.group,c.race=conversation(c.row)
            if c.group then
                result[#result+1]=c
                if c.group==gnomeGroup then hasGnomeCard=true end
                if c.group==a55Group then hasA55Card=true end
            end
        end
        -- MV's Gnome normally has NO_SLOT, so the native manifest has no
        -- portrait for it. Reserve header space left of the native page
        -- arrows, never assign it to another crew's portrait.
        local blocked=MORPH.chatBlocked(ship)
        if not hasA55Card and not blocked and a55Present(ship) then
            result[#result+1]={row={id="oui_a55",name="A5540L3"},group=a55Group,race="LIST_A55",
                header="A55",virtual=true,area={x=661,y=132,w=84,h=28}}
        end
        if not hasGnomeCard and not blocked and (requirement(ship,"gnome") or 0)>0 then
            local ok,row=pcall(function()
                local list=ship.vCrewList
                for i=0,list:size()-1 do
                    local r=MORPH.chatIdentity(list[i])
                    if r and r.talkable and conversation(r)==gnomeGroup then return r end
                end
            end)
            if ok and row then
                local group,race=conversation(row)
                result[#result+1]={row=row,group=group,race=race,header="GNOME",
                    area={x=748,y=132,w=89,h=28}}
            end
        end
        return result
    end
    function CHAT.draw(ship)
        -- The factory order changes on the native release, not on the
        -- initial drag. Do not leave buttons on source/drop portraits
        -- while the game is rearranging them.
        shownCards={}
        if nativeDrag then hovered=nil; return end
        local mouse=LOCALE_LAYOUT.mouse()
        local gl=Graphics.CSurface
        local over=nil
        gl.GL_PushMatrix()
        gl.GL_Translate(LOCALE_LAYOUT.x,LOCALE_LAYOUT.y,0)
        local ok,err=pcall(function()
            for _,c in ipairs(cards(ship)) do
                local r,a=c.row,c.area
                local hit=inside(mouse.x,mouse.y,a)
                local selected=queue and queue.id==r.id
                local path=unread(ship,c.group) and "chat" or "chat_not"
                if selected or hit then path=path.."_sel" end
                local iconArea=a
                if c.header then
                    iconArea={x=a.x+a.w-28,y=a.y,w=28,h=28}
                    center(FONT_BOLD_COMPACT,a.x+(a.w-28)/2,a.y+7,c.header,color(1,1,1))
                end
                if not drawSkin("buttons/"..path,iconArea) then
                    frame(iconArea,color(0.05,0.15,0.22),color(0.9,0.95,1))
                    center(FONT_BOLD_COMPACT,iconArea.x+14,iconArea.y+5,"...",color(1,1,1))
                end
                shownCards[#shownCards+1]=c
                if hit then
                    over=r.id
                    pcall(function()
                        Hyperspace.Mouse.tooltipTitle="Talk to "..r.name
                        local direct=modalGroups[c.group] and modalEnabled
                        if c.group==gnomeGroup then
                            Hyperspace.Mouse.tooltipTitle="Gnome"
                            Hyperspace.Mouse.tooltip=safe(ship) and "Shake the gnome." or "Requires a safe beacon."
                            return
                        end
                        if c.group.event=="SOCIALIZE_JERRY_LIST" and jerryActions(ship,c.race) then
                            Hyperspace.Mouse.tooltip=not safe(ship) and "Talk to your crew at a safe beacon."
                                or direct and "Talk to Jerry or manage his steed."
                                or "Select and close the ship menu to talk to Jerry or manage his steed."
                            return
                        end
                        Hyperspace.Mouse.tooltip=not safe(ship) and "Talk to your crew at a safe beacon."
                            or selected and (direct and "Opening conversation..." or "Close the ship menu to talk. Click again to cancel.")
                            or (direct and (unread(ship,c.group) and "New dialogue available. Click to talk." or "No new dialogue. Click to talk.")
                                or (unread(ship,c.group) and "New dialogue available. Select and close the ship menu."
                                or "No new dialogue. Select and close the ship menu to talk."))
                    end)
                end
            end
        end)
        gl.GL_PopMatrix()
        gl.GL_SetColor(color(1,1,1))
        if not ok then shownCards={}; diagnostic("Crew conversation render failed: "..tostring(err)); return end
        if over and over~=hovered then playNativeSound(SOUND_HOVER) end
        hovered=over
    end
    function CHAT.clear()
        hovered=nil
        nativeDrag=false
        shownCards={}
    end
    function CHAT.beginNativeDrag(ship,x,y)
        if not Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP then return end
        if MORPH.chatNativePortrait(ship,x,y) then
            nativeDrag=true
            shownCards={}
            hovered=nil
        end
    end
    function CHAT.click(ship,x,y,isRefund)
        if isRefund or nativeDrag then return false end
        -- A newly opened native confirmation may cover a previously
        -- drawn icon. Never consume its Yes/No, even before redraw.
        if MORPH.chatBlocked(ship) then shownCards={}; return false end
        -- The click must agree with BOTH the last drawn icon and the new
        -- factory order. If the native roster reordered between frames,
        -- consume the stale icon safely, never open another crew's chat.
        for _,shown in ipairs(shownCards) do
            if inside(x,y,shown.area) then
                local c
                for _,live in ipairs(cards(ship)) do
                    if live.row.id==shown.row.id and live.race==shown.race and live.group==shown.group
                        and live.area.x==shown.area.x and live.area.y==shown.area.y
                        and inside(x,y,live.area) then c=live; break end
                end
                if not c then
                    pressed=true
                    queue=nil
                    shownCards={}
                    diagnostic("Chat click ignored: portrait order changed before redraw")
                    return true
                end
                pressed=true
                if queue and queue.id==c.row.id then queue=nil
                elseif safe(ship) then
                    queue={id=c.row.id,race=c.race,group=c.group,virtual=c.virtual}
                    diagnostic("Chat selected: "..c.group.event.."; automatic="..tostring(c.group==gnomeGroup or (modalEnabled and modalGroups[c.group]) or false))
                else playNativeSound(SOUND_FAIL); return true end
                playNativeSound(SOUND_SELECT)
                return true
            end
        end
        return false
    end
    function CHAT.cancelNativeDrag()
        if nativeDrag then
            nativeDrag=false
            shownCards={}
            hovered=nil
        end
    end
    function CHAT.release()
        local was=pressed
        pressed=false
        -- Never swallow a native drag release. The next post-render
        -- reads the reordered live vector and recreates the hitboxes.
        CHAT.cancelNativeDrag()
        if was and queue then diagnostic("Chat: initiating click released") end
        return was
    end
    function CHAT.close(accept)
        CHAT.clear()
        pressed=false
        if not accept then
            queue=nil; clearReturn()
            overlayActive=false
            modalQuiet,modalMissTicks=0,0
            choiceRendered,choiceThisFrame=false,false
        elseif overlayActive then
            -- The engine genuinely closed the window. Do not touch a
            -- stale pointer or synthesize a click to reopen it.
            diagnostic("Chat native modal: actual ship menu closed; using ACCEPT fallback")
            modalEnabled=false
            overlayActive=false
            modalQuiet,modalMissTicks=0,0
            choiceRendered,choiceThisFrame=false,false
        end
    end
    function CHAT.externalReady(ship)
        if overlayActive or not safe(ship) then return false end
        if sessionOpen or Hyperspace.App.gui.menu_pause then
            return modalEnabled and sessionOpen and Hyperspace.App.gui.menu_pause
        end
        return true
    end
    function CHAT.dispatchExternal(ship,event)
        if not CHAT.externalReady(ship) then return false end
        local gui=Hyperspace.App.gui
        overlayActive=not not (sessionOpen and gui.menu_pause and modalEnabled)
        overlayHiddenLogged=false
        choiceRendered,choiceThisFrame=false,false
        modalQuiet,modalMissTicks=0,0
        Hyperspace.playerVariables[returnKey]=1
        returnQuiet=0
        local ok,err=pcall(function()
            Hyperspace.CustomEventsParser.GetInstance():LoadEvent(Hyperspace.App.world,event,false,-1)
        end)
        if not ok then
            clearReturn()
            if overlayActive then modalEnabled=false end
            overlayActive=false
        end
        diagnostic(ok and ("Equipment event dispatched: "..event) or ("Equipment event failed: "..tostring(err)))
        -- Even on error, never repeat a partially executed event.
        return true,ok
    end
    function CHAT.externalModalAvailable() return modalEnabled end
    function CHAT.tick(ship)
        if not queue or nativeDrag or overlayActive or LAB.busy() or MORPH.busy() then return false end
        local gui=Hyperspace.App.gui
        if gui.event_pause or gui.choiceBoxOpen then return false end
        local inMenu=sessionOpen or gui.menu_pause
        if inMenu then
            if not modalGroups[queue.group] then return false end
            if not sessionOpen or not gui.menu_pause or not MORPH.isCrewTab(currentTab)
                or (queue.group~=gnomeGroup and not modalEnabled) then return false end
            -- Wait until the initiating click/tap has been released.
            if Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP and pressed then return false end
        end
        local record=queue
        if not safe(ship) then queue=nil; return false end
        local row,group,race
        if record.virtual and record.group==a55Group and a55Present(ship) then
            row,group,race={id=record.id},a55Group,"LIST_A55"
        else
            row=MORPH.chatMember(ship,record.id)
            group,race=conversation(row)
        end
        if not row or race~=record.race or group~=record.group then
            queue=nil
            diagnostic("Crew conversation cancelled: crew changed")
            return false
        end
        queue=nil
        row=nil
        -- No raw crew userdata held by our frame caches may survive a
        -- native event which can remove or transform a crew member.
        CHAT.clear()
        MORPH.clearFrame()
        if group==gnomeGroup then
            -- Native GNOME_SHAKE has 15 equally weighted sound-only
            -- outcomes followed by an Onboard return. Play the same
            -- sound IDs, without loading the unrelated menu.
            if (requirement(ship,"gnome") or 0)>0 then
                playNativeSound("gm_shake_"..math.random(1,15))
                diagnostic("Gnome shaken")
            end
            return true
        end
        overlayActive=inMenu and modalEnabled
        overlayHiddenLogged=false
        choiceRendered,choiceThisFrame=false,false
        modalQuiet,modalMissTicks=0,0
        -- Ellie has a separate native quest branch. The bridge only
        -- presents the two original event entry points and native req.
        local event=record.group.event
        if event=="SOCIALIZE_ELLIE_LIST" and (requirement(ship,"ELLIE_QUEST_CHECK") or 0)>0 then
            event="OUI_CHAT_ELLIE"
        elseif event=="SOCIALIZE_JERRY_LIST" and jerryActions(ship,record.race) then
            -- The native conditions are checked again in the event.
            event="OUI_CHAT_JERRY"
        end
        -- Set before LoadEvent: some native branches synchronously load
        -- a storage return without displaying any intermediate choice.
        Hyperspace.playerVariables[returnKey]=1
        returnQuiet=0
        local ok,err=pcall(function()
            Hyperspace.CustomEventsParser.GetInstance():LoadEvent(Hyperspace.App.world,event,false,-1)
        end)
        if not ok then
            clearReturn()
            -- Never retry an event which may have partially executed.
            if overlayActive then modalEnabled=false end
            overlayActive=false
        end
        diagnostic(ok and ("Crew conversation dispatched: "..event.."; route="..(overlayActive and "modal" or "after ACCEPT")
            .."; menu_pause="..tostring(gui.menu_pause).."; choiceBoxOpen="..tostring(gui.choiceBoxOpen))
            or ("Crew conversation failed: "..tostring(err)))
        return true
    end
end
MORPH.initChat()
MORPH.initChat=nil



-- WEAPON INTERACTIONS: HEKTAR MODULES AND WEAPON/DRONE MODES (MV 5.5.1)
-- Native weapon variants and storage-module blueprints, NOT stat edits.
-- Equipment is a native window whose boxes are not exposed to Lua.
-- Keep a side selector independent of native slot counts/drag order.
-- Stage free edits, and commit after the entire native window closes.
local MODULAR={}
do
local A={"ACCURACY","FIRE","HULL","POWER"}
local S={"BIO","COOLDOWN","LOCKDOWN","PIERCE","STUN"}
local names={ACCURACY="ACCURACY",FIRE="FIRESTARTER",HULL="HULLBUSTER",POWER="POWER",
 BIO="RAD",COOLDOWN="COOLDOWN",LOCKDOWN="LOCKDOWN",PIERCE="PIERCE",STUN="NEURAL"}
local moduleIds,moduleById,moduleGroups,moduleIcons={},{},{},{}
for k in pairs(names) do
 moduleIds[k]="MODULE_"..k
 moduleById[moduleIds[k]]=k
 local stem=k=="HULL" and "hullbust" or k:lower()
 moduleIcons[k]="weapon_modular/module_"..stem..".png"
end
for _,k in ipairs(A) do moduleGroups[k]="attribute" end
for _,k in ipairs(S) do moduleGroups[k]="status" end
local families={
 {id="LASER",label="LASER",art="modular_laser",frames=13,fw=24,fh=65},
 {id="BEAM",label="BEAM",art="modular_beam",frames=10,fw=36,fh=49,no={ACCURACY=true,LOCKDOWN=true}},
 {id="MISSILE",label="MISSILE",art="modular_missiles",frames=3,fw=35,fh=59,no={PIERCE=true}},
 {id="ION",label="ION",art="modular_ion",frames=7,fw=33,fh=58},
 {id="CHARGE",label="CHARGER",art="modular_charger",frames=10,fw=42,fh=56,no={PIERCE=true},boss=true},
 {id="CHARGE_CHAOS",label="CHAOS CHARGER",art="modular_charger_chaos",frames=10,fw=42,fh=56,no={PIERCE=true},boss=true},
}
local byId,familiesByKey={},{}
local function combo(a,s) return (a or "")..":"..(s or "") end
for _,f in ipairs(families) do
 f.variants={}
 familiesByKey[f.id]=f
 for i=0,#A do for j=0,#S do
  local a,s=A[i],S[j]
  if not (f.no and ((a and f.no[a]) or (s and f.no[s]))) then
   local id="MODULAR_"..f.id.."_"..(a or "BASE")..(s and "_"..s or "")
   local v={id=id,f=f,a=a,s=s}
   byId[id]=v
   f.variants[combo(a,s)]=v
  end
 end end
end
-- MULTIVERSE 5.5.1: catalogue generated from COMBAT_CHECK_TOGGLE choices and their exact remove/reward events.
-- Groups are mutually reachable; do not infer modes from ID suffixes. Loot/chaos variants stay separate.
local modeGroups={
 {label="COMBAT DRONE",short="COMBAT I",kind="drone",modes={
  {id="COMBAT_1_LASER",mode="LASER",art="drone_combat_l"},
  {id="COMBAT_1_BEAM",mode="BEAM",art="drone_combat_b"},
 }},
 {label="COMBAT DRONE 2",short="COMBAT II",kind="drone",modes={
  {id="COMBAT_2_LASER",mode="LASER",art="drone_combat2_l"},
  {id="COMBAT_2_BEAM",mode="BEAM",art="drone_combat2_b"},
 }},
 {label="ASSAULT DRONE",short="ASSAULT",kind="drone",modes={
  {id="ASSAULT_PARTICLE",mode="PARTICLE",art="drone_particle_t"},
  {id="ASSAULT_PIERCE",mode="PIERCE",art="drone_particle_p"},
 }},
 {label="GUARDIAN DRONE I",short="GUARD I",kind="drone",modes={
  {id="GUARDIAN_1_MISSILE",mode="ANTI-MISSILE",art="drone_togguardian_m"},
  {id="GUARDIAN_1_DRONE",mode="ANTI-DRONE",art="drone_togguardian_d"},
 }},
 {label="GUARDIAN DRONE II",short="GUARD II",kind="drone",modes={
  {id="GUARDIAN_2_MISSILE",mode="ANTI-MISSILE",art="drone_togguardian2_m"},
  {id="GUARDIAN_2_DRONE",mode="ANTI-DRONE",art="drone_togguardian2_d"},
 }},
 {label="AMPHI-DRONE",short="AMPHI",kind="drone",modes={
  {id="AMPHI_COMBAT",mode="COMBAT",art="drone_amphi_c"},
  {id="AMPHI_DEFENSE",mode="DEFENSE",art="drone_amphi_d"},
 }},
 {label="LOOT AMPHI-DRONE",short="L. AMPHI",kind="drone",modes={
  {id="LOOT_ESTATE_1_COMBAT",mode="COMBAT",art="loot_estate_1_c"},
  {id="LOOT_ESTATE_1_DEFENSE",mode="DEFENSE",art="loot_estate_1_d"},
 }},
 {label="HELLRAISER DRONE",short="HELL",kind="drone",modes={
  {id="HELLRAISER_HULL",mode="ANTI-HULL",art="drone_hellraiser_h"},
  {id="HELLRAISER_FIRE",mode="FIRE",art="drone_hellraiser_f"},
 }},
 {label="HELLRAISER+ DRONE",short="HELL+",kind="drone",modes={
  {id="HELLRAISER_HULL_PLAYER",mode="ANTI-HULL",art="drone_hellraiser_h"},
  {id="HELLRAISER_FIRE_PLAYER",mode="FIRE",art="drone_hellraiser_f"},
 }},
 {label="PESTILENCE DRONE",short="PEST",kind="drone",modes={
  {id="PEST_RAD",mode="RAD",art="drone_pest_b"},
  {id="PEST_DEBUFF",mode="DEBUFF",art="drone_pest_s"},
 }},
 {label="CONSERV. DRONE",short="CONS.",kind="drone",modes={
  {id="COMBAT_CONSERVATIVE_LASER",mode="LASER",art="drone_conservative_l"},
  {id="COMBAT_CONSERVATIVE_BEAM",mode="BEAM",art="drone_conservative_b"},
 }},
 {label="AUTO CONSERV. DRONE",short="L. CONS.",kind="drone",modes={
  {id="LOOT_AUTO_1_LASER",mode="LASER",art="loot_auto_l"},
  {id="LOOT_AUTO_1_BEAM",mode="BEAM",art="loot_auto_b"},
 }},
 {label="BATTLE DRONE",short="BATTLE",kind="drone",modes={
  {id="BATTLETOG_DEFEND",mode="ANTI-PERSONNEL",crew="drone_battle"},
  {id="BATTLETOG_BOARDER",mode="BOARDING",crew="drone_battle"},
 }},
 {label="SEPARATIST BATTLE DRONE",short="L. BATTLE",kind="drone",modes={
  {id="LOOT_SEPARATIST_1_DEFEND",mode="ANTI-PERSONNEL",crew="loot_separatist_1"},
  {id="LOOT_SEPARATIST_1_BOARDER",mode="BOARDING",crew="loot_separatist_1"},
 }},
 {label="BATTLE DRONE II",short="BATTLE II",kind="drone",modes={
  {id="BATTLETOG2_DEFEND",mode="ANTI-PERSONNEL",crew="drone_battle2"},
  {id="BATTLETOG2_BOARDER",mode="BOARDING",crew="drone_battle2"},
 }},
 {label="RECON DRONE",short="RECON",kind="drone",modes={
  {id="RECON_DEFENSE",mode="DEFENSE",crew="drone_recon_defense"},
  {id="RECON_BOARDER",mode="BOARDING",crew="drone_recon_boarder"},
 }},
 {label="DR. DRONE",short="DOCTOR",kind="drone",modes={
  {id="DOCTOR_DEFENSE",mode="DEFENSE",crew="doctor"},
  {id="DOCTOR_BOARDER",mode="BOARDING",crew="doctor"},
 }},
 {label="GRAZIER DRONE",short="GRAZIER",kind="drone",modes={
  {id="GRAZIER_BATTLE",mode="ANTI-PERSONNEL",crew="drone_vamp_grazier"},
  {id="GRAZIER_BOARDER",mode="BOARDING",crew="drone_vamp_grazier"},
 }},
 {label="SURGEON",short="SURGEON",kind="drone",modes={
  {id="SURGEON_BATTLE",mode="DEFENSE",crew="surgeon"},
  {id="SURGEON_BOARDER",mode="BOARDING",crew="surgeon"},
 }},
 {label="CHAOS SURGEON",short="SURGEON*",kind="drone",modes={
  {id="SURGEON_BATTLE_CHAOS",mode="DEFENSE",crew="surgeon_chaos"},
  {id="SURGEON_BOARDER_CHAOS",mode="BOARDING",crew="surgeon_chaos"},
 }},
 {label="FOREMAN",short="FOREMAN",kind="drone",modes={
  {id="FOREMAN_BATTLE",mode="DEFENSE",crew="drone_vamp_foreman"},
  {id="FOREMAN_BOARDER",mode="BOARDING",crew="drone_vamp_foreman"},
 }},
 {label="CHAOTIC FOREMAN",short="FOREMAN*",kind="drone",modes={
  {id="FOREMAN_BATTLE_CHAOS",mode="DEFENSE",crew="drone_vamp_foreman_chaos"},
  {id="FOREMAN_BOARDER_CHAOS",mode="BOARDING",crew="drone_vamp_foreman_chaos"},
 }},
 {label="HOLO-DRONE",short="HOLO",kind="drone",modes={
  {id="HOLODRONE_BATTLE",mode="ASSIST",crew="drone_holodrone"},
  {id="HOLODRONE_BOARDER",mode="BOARDING",crew="drone_holodrone"},
 }},
 {label="CHAOS HOLO-DRONE",short="HOLO*",kind="drone",modes={
  {id="HOLODRONE_BATTLE_CHAOS",mode="ASSIST",crew="drone_holodrone_chaos"},
  {id="HOLODRONE_BOARDER_CHAOS",mode="BOARDING",crew="drone_holodrone_chaos"},
 }},
 {label="ATOM DRONE",short="ATOM",kind="drone",modes={
  {id="ATOM_DEFEND",mode="ANTI-PERSONNEL",crew="atom"},
  {id="ATOM_BOARDER",mode="BOARDING",crew="atom"},
 }},
 {label="ROYAL ATOM DRONE",short="R. ATOM",kind="drone",modes={
  {id="ATOMR_DEFEND",mode="ANTI-PERSONNEL",crew="atomr"},
  {id="ATOMR_BOARDER",mode="BOARDING",crew="atomr"},
 }},
 {label="ROOMBA",short="ROOMBA",kind="drone",modes={
  {id="ROOMBA_DEFEND",mode="ANTI-PERSONNEL",crew="roomba"},
  {id="ROOMBA_BOARDER",mode="BOARDING",crew="roomba"},
 }},
 {label="BUTLER",short="BUTLER",kind="drone",modes={
  {id="BUTLER_DEFENSE",mode="ANTI-PERSONNEL",crew="butler"},
  {id="BUTLER_BOARDER",mode="BOARDING",crew="butler"},
 }},
 {label="YINYANG DRONE",short="YY",kind="drone",modes={
  {id="YINYANG_BATTLE",mode="ANTI-PERSONNEL",crew="drone_yinyang"},
  {id="YINYANG_BOARDER",mode="BOARDING",crew="drone_yinyang_board"},
 }},
 {label="CHAOS YINYANG DRONE",short="YY*",kind="drone",modes={
  {id="YINYANG_BATTLE_CHAOS",mode="ANTI-PERSONNEL",crew="drone_yinyang_chaos"},
  {id="YINYANG_BOARDER_CHAOS",mode="BOARDING",crew="drone_yinyang_chaos"},
 }},
 {label="TRINITY",short="TRINITY",kind="drone",modes={
  {id="DEFENSE_TRINITY_MISSILE",mode="ANTI-MISSILE",art="boss_engic"},
  {id="DEFENSE_TRINITY_DRONE",mode="ANTI-DRONE",art="boss_engic"},
  {id="DEFENSE_TRINITY_PROJECTILE",mode="ANTI-PROJECTILE",art="boss_engic"},
 }},
 {label="A55",short="A5540L3",kind="drone",modes={
  {id="A55_BATTLE",mode="SHIPBOARD",crew="a55"},
  {id="A55_BOARDER",mode="BOARDING",crew="a55"},
 }},
 {label="GANA",short="GANA",kind="drone",modes={
  {id="GANA_BATTLE",mode="SHIPBOARD",crew="gana"},
  {id="GANA_BOARDER",mode="BOARDING",crew="gana"},
 }},
 {label="AMP ION",short="ION",kind="drone",modes={
  {id="ION_1_AMP2",mode="2 POWER",art="drone_ion1_a1"},
  {id="ION_1_AMP3",mode="3 POWER",art="drone_ion1_a2"},
  {id="ION_1_AMP4",mode="4 POWER",art="drone_ion1_a3"},
 }},
 {label="AMP ENERGY",short="ENERGY",kind="drone",modes={
  {id="ENERGY_1_AMP2",mode="2 POWER",art="drone_energy1_a1"},
  {id="ENERGY_1_AMP3",mode="3 POWER",art="drone_energy1_a2"},
  {id="ENERGY_1_AMP4",mode="4 POWER",art="drone_energy1_a3"},
 }},
 {label="AMP PINPOINT",short="PINPOINT",kind="drone",modes={
  {id="FOCUS_1_AMP2",mode="2 POWER",art="drone_focus_a1"},
  {id="FOCUS_1_AMP3",mode="3 POWER",art="drone_focus_a2"},
  {id="FOCUS_1_AMP4",mode="4 POWER",art="drone_focus_a3"},
 }},
 {label="AMP FLAK",short="FLAK",kind="drone",modes={
  {id="FLAK_1_AMP2",mode="2 POWER",art="drone_flak_a1"},
  {id="FLAK_1_AMP3",mode="3 POWER",art="drone_flak_a2"},
  {id="FLAK_1_AMP4",mode="4 POWER",art="drone_flak_a3"},
 }},
 {label="AUGMENTED AMP FLAK",short="L. FLAK",kind="drone",modes={
  {id="LOOT_AUG_1_AMP2",mode="2 POWER",art="loot_aug_a1"},
  {id="LOOT_AUG_1_AMP3",mode="3 POWER",art="loot_aug_a2"},
  {id="LOOT_AUG_1_AMP4",mode="4 POWER",art="loot_aug_a3"},
 }},
 {label="TOGGLE FLAK",short="TOGGLE",kind="weapon",modes={
  {id="SHOTGUN_TOGGLE_FIRE",mode="FIRE",art="weapon_bossloot/toggle_flak_fire.png",fw=67,fh=79,tw=1072,th=79},
  {id="SHOTGUN_TOGGLE_ION",mode="ELECTRIC",art="weapon_bossloot/toggle_flak_ion.png",fw=67,fh=79,tw=1072,th=79},
  {id="SHOTGUN_TOGGLE_TOXIC",mode="RAD",art="weapon_bossloot/toggle_flak_toxic.png",fw=67,fh=79,tw=1072,th=79},
 }},
 {label="PROJECTOR",short="PROJECTOR",kind="weapon",modes={
  {id="SCANNER_RECON",mode="RECON",art="weapon_misc/scanner.png",fw=40,fh=50,tw=1600,th=50},
  {id="SCANNER_BAIT",mode="BAIT",art="weapon_misc/scanner.png",fw=40,fh=50,tw=1600,th=50},
 }},
 {label="SYMBIONT",short="SYMBIONT",kind="mixed",modes={
  {id="SYMBIONT",mode="ORIGINAL",kind="weapon",art="weapon_bossloot/symbiont_container.png",fw=40,fh=46,tw=40,th=46,iconUpright=true},
  {id="SYMBIONT_DEFENSE",mode="DEFENSE II",kind="drone",art="boss_symbiont_defense_2"},
  {id="SYMBIONT_DEFENSE_MISSILE",mode="ANTI-MISSILE",kind="drone",art="boss_symbiont_togguardian2_m"},
  {id="SYMBIONT_DEFENSE_DRONE",mode="ANTI-DRONE",kind="drone",art="boss_symbiont_togguardian2_d"},
  {id="SYMBIONT_LASER",mode="LASER",kind="drone",art="boss_symbiont_combat2_l"},
  {id="SYMBIONT_BEAM",mode="BEAM",kind="drone",art="boss_symbiont_combat2_b"},
  {id="SYMBIONT_FIRE",mode="FIRE",kind="drone",art="boss_symbiont_hellraiser_f"},
  {id="SYMBIONT_HULL",mode="ANTI-HULL",kind="drone",art="boss_symbiont_hellraiser_h"},
  {id="SYMBIONT_ION",mode="AMP ION",kind="drone",art="boss_symbiont_ion1_a3"},
  {id="SYMBIONT_ENERGY",mode="AMP ENERGY",kind="drone",art="boss_symbiont_energy1_a3"},
  {id="SYMBIONT_FOCUS",mode="AMP PINPOINT",kind="drone",art="boss_symbiont_focus_a3"},
  {id="SYMBIONT_FLAK",mode="AMP FLAK",kind="drone",art="boss_symbiont_flak_a3"},
  {id="SYMBIONT_OMNI",mode="OMNI",kind="drone",art="boss_symbiont_omni"},
  {id="SYMBIONT_ANCIENT_LASER",mode="HARBINGER",kind="drone",art="boss_symbiont_ancient_laser2"},
  {id="SYMBIONT_ANCIENT_DEFENSE",mode="OVERWATCHER",kind="drone",art="boss_symbiont_ancient_defense1"},
  {id="SYMBIONT_ANCIENT_ION",mode="PLASMA",kind="drone",art="boss_symbiont_ancient_ion"},
  {id="SYMBIONT_ANCIENT_MISSILE",mode="CARNAGE",kind="drone",art="boss_symbiont_ancient_missiles"},
 }},
 {label="CHAOTIC SYMBIONT",short="CHAOS SYM.",kind="mixed",modes={
  {id="SYMBIONT_CHAOS",mode="ORIGINAL",kind="weapon",art="weapon_bossloot/symbiont_chaos_container.png",fw=40,fh=46,tw=40,th=46,iconUpright=true},
  {id="SYMBIONT_CHAOS_DEFENSE",mode="DEFENSE II",kind="drone",art="boss_symbiont_chaos_defense_2"},
  {id="SYMBIONT_CHAOS_DEFENSE_MISSILE",mode="ANTI-MISSILE",kind="drone",art="boss_symbiont_chaos_togguardian2_m"},
  {id="SYMBIONT_CHAOS_DEFENSE_DRONE",mode="ANTI-DRONE",kind="drone",art="boss_symbiont_chaos_togguardian2_d"},
  {id="SYMBIONT_CHAOS_LASER",mode="LASER",kind="drone",art="boss_symbiont_chaos_combat2_l"},
  {id="SYMBIONT_CHAOS_BEAM",mode="BEAM",kind="drone",art="boss_symbiont_chaos_combat2_b"},
  {id="SYMBIONT_CHAOS_FIRE",mode="FIRE",kind="drone",art="boss_symbiont_chaos_hellraiser_f"},
  {id="SYMBIONT_CHAOS_HULL",mode="ANTI-HULL",kind="drone",art="boss_symbiont_chaos_hellraiser_h"},
  {id="SYMBIONT_CHAOS_ION",mode="AMP ION",kind="drone",art="boss_symbiont_chaos_ion1_a3"},
  {id="SYMBIONT_CHAOS_ENERGY",mode="AMP ENERGY",kind="drone",art="boss_symbiont_chaos_energy1_a3"},
  {id="SYMBIONT_CHAOS_FOCUS",mode="AMP PINPOINT",kind="drone",art="boss_symbiont_chaos_focus_a3"},
  {id="SYMBIONT_CHAOS_FLAK",mode="AMP FLAK",kind="drone",art="boss_symbiont_chaos_flak_a3"},
  {id="SYMBIONT_CHAOS_OMNI",mode="OMNI",kind="drone",art="boss_symbiont_chaos_omni"},
  {id="SYMBIONT_CHAOS_ANCIENT_LASER",mode="HARBINGER",kind="drone",art="boss_symbiont_chaos_ancient_laser2"},
  {id="SYMBIONT_CHAOS_ANCIENT_DEFENSE",mode="OVERWATCHER",kind="drone",art="boss_symbiont_chaos_ancient_defense1"},
  {id="SYMBIONT_CHAOS_ANCIENT_ION",mode="PLASMA",kind="drone",art="boss_symbiont_chaos_ancient_ion"},
  {id="SYMBIONT_CHAOS_ANCIENT_MISSILE",mode="CARNAGE",kind="drone",art="boss_symbiont_chaos_ancient_missiles"},
 }},
 {label="CLONE CANNON",short="CLONER",kind="weapon",nativeAction=true,modes={
  {id="CLONE_CANNON",mode="EMPTY",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_BABYORCHID",mode="BABY",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_BIRD",mode="SONGBIRD",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ANCIENT",mode="OBELISK",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_AVATAR",mode="COGNITIVE",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_AVATAR_ROYAL",mode="ADVANCED COGNITIVE",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_AUGMENTED",mode="AUGMENTED",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_BISHOP",mode="BISHOP",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_CARETAKER",mode="CARETAKER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_CLAN",mode="CLANSMAN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_COMMANDO",mode="COMMANDO",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_CRUSADER",mode="CRUSADER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PALADIN",mode="PALADIN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_CRYSTAL",mode="CRYSTAL",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SSLG",mode="SSLG",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_CULTIST",mode="CULTIST",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_DEFEND",mode="DEFENDER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_DUSK",mode="DUSKBRINGER",art="weapon_misc/dusk_launcher.png",fw=54,fh=80,tw=1836,th=80},
  {id="CLONE_CANNON_ENGINEER",mode="ENGINEER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_TECHNICIAN",mode="TECHNICIAN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ENGI",mode="ENGI",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PHANTOM",mode="PHANTOM",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PHANTOM_ALPHA",mode="PHANTOM ALPHA",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_GOUL",mode="GOUL",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_GOUL_ALPHA",mode="GOUL ALPHA",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_MARE",mode="MARE",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_MARE_ALPHA",mode="MARE ALPHA",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_WRAITH",mode="WRAITH",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_WRAITH_ALPHA",mode="WRAITH ALPHA",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_HATCH",mode="HATCHLING",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PONY",mode="EQUINOID",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PONYC",mode="CRYSTAL EQUINOID",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_HUMAN",mode="HUMAN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_LANIUS",mode="LANIUS",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_LIZARD",mode="LIZARD",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_MANTIS",mode="MANTIS",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_FREEMANTIS",mode="FREE MANTIS",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_MEDIC",mode="MEDIC",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_MONK",mode="MONK",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_INFERNUM",mode="INFERNUM",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ORCHID",mode="ORCHID",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PRAETOR",mode="PRAETOR",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_OSMIAN",mode="OSMIAN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_OUTCAST",mode="OUTCAST",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_PEACE",mode="PEACEKEEPER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_QUEEN",mode="SPIDER QUEEN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_RADIANT",mode="RADIANT",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_RADICAL",mode="MARTYR",art="weapon_misc/dusk_launcher.png",fw=54,fh=80,tw=1836,th=80},
  {id="CLONE_CANNON_DEVORAK",mode="DEVORAK",art="weapon_misc/dusk_launcher.png",fw=54,fh=80,tw=1836,th=80},
  {id="CLONE_CANNON_ANURAK",mode="ANURAK",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ROCK",mode="ROCK",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ROYAL",mode="ROYAL OBELISK",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SABO",mode="SABOTEUR",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_KNIGHT",mode="KNIGHT",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_RANGER",mode="RANGER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SENTINEL",mode="SENTINEL",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SEPARATIST",mode="SEPARATIST",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SHELL",mode="SHELL",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SHELL_GUARDIAN",mode="SHELL GUARDIAN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SHELL_MECH",mode="SHELL MECHANIC",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SHELL_MEDIC",mode="SHELL SCIENTIST",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SLUG",mode="SLUG",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_HEKTAR",mode="HEKTAR",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SIREN",mode="SIREN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_HARPY",mode="HARPY",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SOLDIER",mode="SOLDIER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_MFK",mode="MFK ACE",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ANGEL",mode="ANGEL",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SPIDER",mode="SPIDER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_SUZERAIN",mode="SUZERAIN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_WARLORD",mode="WARLORD",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_WEAVER",mode="WEAVER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_WELDER",mode="WELDER",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_ZOLTAN",mode="ZOLTAN",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_VAMPWEED",mode="VAMPWEED",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_CULTIVATOR",mode="CULTIVATOR",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_LEECH",mode="LEECH",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
  {id="CLONE_CANNON_AMPERE",mode="AMPERE",art="weapon_misc/clone_launcher.png",fw=54,fh=80,tw=162,th=80},
 }},
}
MODULAR.cannonOptions={
 {id="CLONE_CANNON_BABYORCHID",req={"ORCHID_KIDS"}},
 {id="CLONE_CANNON_BIRD",req={"unique_tyrdeo_bird"}},
 {id="CLONE_CANNON_ANCIENT",req={"obelisk"}},
 {id="CLONE_CANNON_AVATAR",req={"LIST_VARIANT_COGNITIVE"}},
 {id="CLONE_CANNON_AVATAR_ROYAL",req={"LIST_CREW_RCOGNITIVE"}},
 {id="CLONE_CANNON_AUGMENTED",req={"lanius_augmented"}},
 {id="CLONE_CANNON_BISHOP",req={"mantis_bishop"}},
 {id="CLONE_CANNON_CARETAKER",req={"orchid_caretaker"}},
 {id="CLONE_CANNON_CLAN",req={"slug_clansman"}},
 {id="CLONE_CANNON_COMMANDO",req={"rock_commando"}},
 {id="CLONE_CANNON_CRUSADER",req={"rock_crusader"}},
 {id="CLONE_CANNON_PALADIN",req={"rock_paladin"}},
 {id="CLONE_CANNON_CRYSTAL",req={"crystal"}},
 {id="CLONE_CANNON_SSLG",req={"crystal_liberator"}},
 {id="CLONE_CANNON_CULTIST",req={"rock_cultist"}},
 {id="CLONE_CANNON_DEFEND",req={"engi_defender"}},
 {id="CLONE_CANNON_DUSK",req={"zoltan_devotee"}},
 {id="CLONE_CANNON_ENGINEER",req={"human_engineer","easter_bubby"}},
 {id="CLONE_CANNON_TECHNICIAN",req={"human_technician"}},
 {id="CLONE_CANNON_ENGI",req={"engi"}},
 {id="CLONE_CANNON_PHANTOM",req={"phantom"}},
 {id="CLONE_CANNON_PHANTOM_ALPHA",req={"phantom_alpha"}},
 {id="CLONE_CANNON_GOUL",req={"phantom_goul"}},
 {id="CLONE_CANNON_GOUL_ALPHA",req={"phantom_goul_alpha"}},
 {id="CLONE_CANNON_MARE",req={"phantom_mare"}},
 {id="CLONE_CANNON_MARE_ALPHA",req={"phantom_mare_alpha"}},
 {id="CLONE_CANNON_WRAITH",req={"phantom_wraith"}},
 {id="CLONE_CANNON_WRAITH_ALPHA",req={"phantom_wraith_alpha"}},
 {id="CLONE_CANNON_HATCH",req={"spider_hatch"}},
 {id="CLONE_CANNON_PONY",req={"pony","pony_tamed"}},
 {id="CLONE_CANNON_PONYC",req={"ponyc"}},
 {id="CLONE_CANNON_HUMAN",req={"human"}},
 {id="CLONE_CANNON_LANIUS",req={"lanius"}},
 {id="CLONE_CANNON_LIZARD",req={"lizard"}},
 {id="CLONE_CANNON_MANTIS",req={"mantis"}},
 {id="CLONE_CANNON_FREEMANTIS",req={"mantis_free"}},
 {id="CLONE_CANNON_MEDIC",req={"human_medic","easter_tommy"}},
 {id="CLONE_CANNON_MONK",req={"zoltan_monk"}},
 {id="CLONE_CANNON_INFERNUM",req={"zoltan_infernum"}},
 {id="CLONE_CANNON_ORCHID",req={"orchid"}},
 {id="CLONE_CANNON_PRAETOR",req={"orchid_praetor"}},
 {id="CLONE_CANNON_OSMIAN",req={"zoltan_osmian"}},
 {id="CLONE_CANNON_OUTCAST",req={"rock_outcast"}},
 {id="CLONE_CANNON_PEACE",req={"zoltan_peacekeeper"}},
 {id="CLONE_CANNON_QUEEN",req={"unique_queen","easter_angel"}},
 {id="CLONE_CANNON_RADIANT",req={"shell_radiant"}},
 {id="CLONE_CANNON_RADICAL",req={"zoltan_martyr"}},
 {id="CLONE_CANNON_DEVORAK",req={"unique_devorak"}},
 {id="CLONE_CANNON_ANURAK",req={"unique_anurak"}},
 {id="CLONE_CANNON_ROCK",req={"rock","easter_brick"}},
 {id="CLONE_CANNON_ROYAL",req={"obelisk_royal"}},
 {id="CLONE_CANNON_SABO",req={"slug_saboteur"}},
 {id="CLONE_CANNON_KNIGHT",req={"slug_knight"}},
 {id="CLONE_CANNON_RANGER",req={"slug_ranger"}},
 {id="CLONE_CANNON_SENTINEL",req={"crystal_sentinel"}},
 {id="CLONE_CANNON_SEPARATIST",req={"LIST_VARIANT_SEPARATIST"}},
 {id="CLONE_CANNON_SHELL",req={"shell"}},
 {id="CLONE_CANNON_SHELL_GUARDIAN",req={"shell_guardian"}},
 {id="CLONE_CANNON_SHELL_MECH",req={"shell_mechanic"}},
 {id="CLONE_CANNON_SHELL_MEDIC",req={"shell_scientist"}},
 {id="CLONE_CANNON_SLUG",req={"slug"}},
 {id="CLONE_CANNON_HEKTAR",req={"LIST_VARIANT_HEKTAR"}},
 {id="CLONE_CANNON_SIREN",req={"siren"}},
 {id="CLONE_CANNON_HARPY",req={"siren_harpy"}},
 {id="CLONE_CANNON_SOLDIER",req={"human_soldier","easter_coomer"}},
 {id="CLONE_CANNON_MFK",req={"human_mfk"}},
 {id="CLONE_CANNON_ANGEL",req={"human_angel"}},
 {id="CLONE_CANNON_SPIDER",req={"spider"}},
 {id="CLONE_CANNON_SUZERAIN",req={"mantis_suzerain"}},
 {id="CLONE_CANNON_WARLORD",req={"mantis_warlord"}},
 {id="CLONE_CANNON_WEAVER",req={"spider_weaver"}},
 {id="CLONE_CANNON_WELDER",req={"lanius_welder"}},
 {id="CLONE_CANNON_ZOLTAN",req={"zoltan"}},
 {id="CLONE_CANNON_VAMPWEED",req={"orchid_vampweed"}},
 {id="CLONE_CANNON_CULTIVATOR",req={"orchid_cultivator"}},
 {id="CLONE_CANNON_LEECH",req={"leech"}},
 {id="CLONE_CANNON_AMPERE",req={"leech_ampere"}},
}
MODULAR.cannonById={}
for _,option in ipairs(MODULAR.cannonOptions) do MODULAR.cannonById[option.id]=option end
local modeGroupsByKey={}
for _,group in ipairs(modeGroups) do
 group.key=group.modes[1].id
 modeGroupsByKey[group.key]=group
 for _,v in ipairs(group.modes) do
  v.group=group; v.kind=v.kind or group.kind; byId[v.id]=v
 end
end

-- Addon registrations use explicit blueprint IDs and combinations, not
-- suffix inference. All requests are validated atomically before publication.
local function uniqueItem(id,seen)
 EXT.check(not byId[id] and not moduleById[id] and not seen[id],"duplicate equipment blueprint: "..id)
 seen[id]=true
end
local function customWeaponArt(art)
 if art==nil then return {} end
 EXT.check(type(art)=="table","weapon art must be a table")
 local fw=EXT.integer(art.frameWidth,1,4096,"art.frameWidth")
 local fh=EXT.integer(art.frameHeight,1,4096,"art.frameHeight")
 return {art=EXT.text(art.path,"art.path"),fw=fw,fh=fh,
  tw=EXT.integer(art.sheetWidth,fw,16384,"art.sheetWidth"),
  th=EXT.integer(art.sheetHeight,fh,16384,"art.sheetHeight")}
end
EXT.api.registerModule=EXT.wrap(function(spec)
 EXT.check(type(spec)=="table","module must be a table")
 local k=EXT.id(spec.key,"module.key")
 local id=EXT.id(spec.id,"module.id")
 EXT.check(not moduleIds[k],"duplicate module key: "..k)
 uniqueItem(id,{})
 local name=EXT.text(spec.name,"module.name")
 local group=spec.group
 EXT.check(group=="attribute" or group=="status","module.group must be attribute or status")
 local path=spec.iconPath and EXT.text(spec.iconPath,"module.iconPath")
 moduleIds[k],moduleById[id],moduleGroups[k],names[k],moduleIcons[k]=id,k,group,name,path
 table.insert(group=="attribute" and A or S,k)
end)
local function prepareModular(f,entries)
 local additions,seen={},{}
 for _,spec in ipairs(EXT.sequence(entries,"variants",1,512)) do
  EXT.check(type(spec)=="table","variant must be a table")
  local id=EXT.id(spec.id,"variant.id")
  uniqueItem(id,seen)
  local a=spec.attribute and EXT.id(spec.attribute,"variant.attribute")
  local st=spec.status and EXT.id(spec.status,"variant.status")
  EXT.check(not a or moduleGroups[a]=="attribute","unknown attribute module: "..tostring(a))
  EXT.check(not st or moduleGroups[st]=="status","unknown status module: "..tostring(st))
  local key=combo(a,st)
  EXT.check(not f.variants[key] and not additions[key],"duplicate modular combination: "..key)
  local v=customWeaponArt(spec.art)
  v.id,v.f,v.a,v.s,v.custom=id,f,a,st,true
  additions[key]=v
 end
 local function has(a,st)
  local key=combo(a,st)
  return f.variants[key] or additions[key]
 end
 EXT.check(has(nil,nil),"modular family requires its base variant")
 for _,v in pairs(additions) do
  EXT.check(has(v.a,nil) and has(nil,v.s),"combined variant requires its single-module variants")
 end
 return additions
end
local function publishModular(f,additions)
 for key,v in pairs(additions) do f.variants[key]=v; byId[v.id]=v end
end
EXT.api.registerModularFamily=EXT.wrap(function(spec)
 EXT.check(type(spec)=="table","modular family must be a table")
 local key=EXT.id(spec.key,"family.key")
 EXT.check(not familiesByKey[key],"duplicate modular family: "..key)
 local f={id=key,label=EXT.text(spec.label,"family.label"),variants={}}
 local additions=prepareModular(f,spec.variants)
 familiesByKey[key]=f
 publishModular(f,additions)
end)
EXT.api.registerModularVariants=EXT.wrap(function(key,entries)
 EXT.id(key,"family.key")
 local f=familiesByKey[key]
 EXT.check(f,"unknown modular family: "..key)
 publishModular(f,prepareModular(f,entries))
end)
local function prepareModes(group,entries,min)
 local additions,seen={},{}
 for _,spec in ipairs(EXT.sequence(entries,"modes",min,64)) do
  EXT.check(type(spec)=="table","mode must be a table")
  local id=EXT.id(spec.id,"mode.id")
  uniqueItem(id,seen)
  local v
  if group.kind=="weapon" then
   v=customWeaponArt(spec.art)
  else
   v={imagePath=spec.art and EXT.text(spec.art,"mode.art"),
      crew=spec.crew and EXT.id(spec.crew,"mode.crew")}
   EXT.check(not (v.imagePath and v.crew),"choose either drone art or crew icon")
  end
  v.id,v.mode,v.kind,v.group,v.custom=id,EXT.text(spec.mode,"mode.mode"),group.kind,group,true
  additions[#additions+1]=v
 end
 return additions
end
local function publishModes(group,additions)
 for _,v in ipairs(additions) do
  byId[v.id]=v
  table.insert(group.modes,v)
 end
end
EXT.api.registerModeGroup=EXT.wrap(function(spec)
 EXT.check(type(spec)=="table","mode group must be a table")
 local key=EXT.id(spec.key,"group.key")
 EXT.check(not modeGroupsByKey[key],"duplicate mode group: "..key)
 EXT.check(spec.kind=="weapon" or spec.kind=="drone","group.kind must be weapon or drone")
 local group={key=key,label=EXT.text(spec.label,"group.label"),
  short=spec.short and EXT.text(spec.short,"group.short"),kind=spec.kind,modes={}}
 local additions=prepareModes(group,spec.modes,2)
 modeGroupsByKey[key]=group
 publishModes(group,additions)
end)
EXT.api.registerModeVariants=EXT.wrap(function(key,entries)
 EXT.id(key,"group.key")
 local group=modeGroupsByKey[key]
 EXT.check(group,"unknown mode group: "..key)
 EXT.check(group.kind~="mixed" and not group.nativeAction,"special native group cannot be extended as a free mode")
 publishModes(group,prepareModes(group,entries,1))
end)

local AREA={x=0,y=0,w=INTERACTION_DOCK.w,h=INTERACTION_DOCK.h}
local COMPACT={x=0,y=0,w=INTERACTION_DOCK.compact,h=INTERACTION_DOCK.h}
local PREV={x=3,y=44,w=18,h=29}
local NEXT={x=257,y=44,w=18,h=29}
local MOD_PREV={x=279,y=44,w=20,h=29}
local MOD_NEXT={x=578,y=44,w=20,h=29}
local selected,page,modulePage,frameState,records,pending=nil,0,0,nil,{},nil
local notice=nil
local cannonSelection,pendingCannon=nil,nil
MODULAR.gatlingQueued=nil
MODULAR.gatlingVariant={id="GATLING_VERSION1",kind="weapon",mode="ASSEMBLY",
 group={label="GATLING ASSEMBLY",short="GATLING",nativeAction=true,gatling=true},
 art="weapon_laser/gatling.png",fw=33,fh=89,tw=363,th=89}
function MODULAR.clearCannonScope()
 -- Clean a persisted v1.1.8 selection on upgrade; no new scope variables.
 Hyperspace.playerVariables.loc_oui_cannon_upload=0
 Hyperspace.playerVariables.loc_oui_cannon_extract=0
end
function MODULAR.gatlingAug(ship,id)
 local n=rawAugCount(id)
 if n~=nil then return n end
 local ok,v=pcall(function() return countInVector(ship:GetAugmentationList(),id) end)
 return ok and v or nil
end
function MODULAR.gatlingPart(state)
 if not state or (state.counts.PART_GATLING_BASE or 0)<1 or (state.counts.PART_GATLING_BARREL or 0)<1 then return nil end
 for _,id in ipairs({"PART_GATLING_AUGMENT","WEAPON_PREIGNITE"}) do
  local n=MODULAR.gatlingAug(state.ship,id)
  if n~=nil and n+(state.cargo[id] or 0)>0 then return id end
 end
end
local snapshotWarning=false
local blueprintKnown={}
local consumedLeft,consumedRight=false,false
local function bump(t,id,n) t[id]=(t[id] or 0)+n; if t[id]==0 then t[id]=nil end end
local function copy(t) local r={} for k,v in pairs(t) do r[k]=v end return r end
local function equal(a,b)
 for k,v in pairs(a) do if b[k]~=v then return false end end
 for k,v in pairs(b) do if a[k]~=v then return false end end
 return true
end
function MODULAR.isTab(tab)
 if type(tab)~="string" then return false end
 tab=tab:lower()
 return tab=="equipment" or tab=="equip" or tab=="cargo" or tab=="equipment_screen"
end
-- Count exact IDs from the engine, never HasEquipment aliases.
-- GetCargoHold is a compact list, not a reliable native slot index.
local function snapshot(ship)
 local ok,out=pcall(function()
  local equip=Hyperspace.App.gui.equipScreen
  local cargo=equip:GetCargoHold()
  local ws,ds=ship.weaponSystem,ship.droneSystem
  local cap=ws and ship.myBlueprint.weaponSlots or 0
  local dcap=ds and ship.myBlueprint.droneSlots or 0
  local function validCap(n) return type(n)=="number" and n>=0 and n%1==0 and n<=32 end
  if not validCap(cap) or not validCap(dcap) then return end
  local result={rows={},counts={},weapons={},droneCounts={},cargo={},droneEntries={},
    nw=0,nd=0,nc=0,cap=cap,dcap=dcap,equip=equip,ship=ship}
  local occurrences={}
  local function item(id,loc,slot)
   if type(id)~="string" or id=="" then error("unknown equipment blueprint") end
   bump(result.counts,id,1)
   local where=loc=="weapon" and result.weapons or loc=="drone" and result.droneCounts or result.cargo
   bump(where,id,1)
   if loc=="weapon" then result.nw=result.nw+1
   elseif loc=="drone" then result.nd=result.nd+1 else result.nc=result.nc+1 end
   local v=byId[id]
   if v then
    -- Mode changes distinguish a mounted copy from one in cargo, even
    -- with the same blueprint. Identical copies within one location
    -- are interchangeable, as in MV's original toggle event.
    local base=id..(v.group and (":"..loc) or "")
    bump(occurrences,base,1)
    result.rows[#result.rows+1]={key=base..":"..occurrences[base],v=v,loc=loc,slot=slot}
   end
  end
  if ws then
   local w=ws.weapons
   for i=0,w:size()-1 do item(w[i].blueprint.name,"weapon",i+1) end
  end
  if ds then
   local d=ds.drones
   for i=0,d:size()-1 do
    local drone=d[i]
    local id=drone.blueprint.name
    item(id,"drone",i+1)
    -- MV's toggle-exploit-fix preserves destroyedTimer. Capture it
    -- before any native deletion, not through a dangling drone pointer.
    local uidOK,uid=pcall(function() return drone.selfId end)
    local timerOK,timer=pcall(function() return drone.destroyedTimer end)
    local entry={id=id,uid=uidOK and uid or nil,timer=timerOK and timer or nil,obj=drone}
    result.droneEntries[#result.droneEntries+1]=entry
   end
  end
  for i=0,cargo:size()-1 do item(cargo[i],"cargo",nil) end
  if MODULAR.gatlingPart(result) then
   result.rows[#result.rows+1]={key="OUI_GATLING_ASSEMBLY",v=MODULAR.gatlingVariant,loc="assembly"}
  end
  return result
 end)
 if ok then return out end
end
local function located(state,loc)
 return loc=="weapon" and state.weapons or loc=="drone" and state.droneCounts or state.cargo
end
local function kindOf(id)
 return byId[id] and byId[id].kind=="drone" and "drone" or "weapon"
end
-- ShipManager:AddDrone(bp, -1) creates a drone in the ship's actual
-- DroneSystem (the same native entry point used by the HS ship generator).
-- Equipment:AddDrone is the reward/UI path; on some builds its mounted
-- result is not observable when called directly after Equipment closes.
-- Keep it as a compatibility fallback, not the primary mounted path.
function MODULAR.hasMethod(obj,name)
 local ok,fn=pcall(function() return obj and obj[name] end)
 return ok and type(fn)=="function"
end
function MODULAR.canAdd(state,id,loc)
 if kindOf(id)~="drone" then return MODULAR.hasMethod(state.equip,"AddWeapon") end
 if loc=="cargo" then
  return MODULAR.hasMethod(state.equip,"AddToCargo") or MODULAR.hasMethod(state.equip,"AddDrone")
 end
 return MODULAR.hasMethod(state.ship,"AddDrone") or MODULAR.hasMethod(state.equip,"AddDrone")
end
function MODULAR.canReplace(state,source,target,loc,targetLoc)
 if not MODULAR.canAdd(state,source.id,loc) or not MODULAR.canAdd(state,target.id,targetLoc or loc) then return false end
 -- A cargo removal can displace identical equipped drones. They must be
 -- restorable through the installed route before any item is removed.
 if loc=="cargo" and source.kind=="drone" and (state.droneCounts[source.id] or 0)>0
     and not MODULAR.canAdd(state,source.id,"drone") then return false end
 return true
end
function MODULAR.validTimer(value)
 return type(value)=="number" and value==value and value~=math.huge and value~=-math.huge
end
local function timerReadable(state,id)
 for _,entry in ipairs(state.droneEntries) do
  if entry.id==id and not MODULAR.validTimer(entry.timer) then return false end
 end
 return true
end
-- Some drones/ports may not provide a distinct selfId for every entry.
-- Verify the exact blueprint and the multiset of its destruction timers,
-- independently of the UID of unrelated drones. A single removal or add
-- must change exactly one timer; otherwise cancel and restore inventory.
function MODULAR.timerDifference(larger,smaller,id)
 if not timerReadable(larger,id) or not timerReadable(smaller,id) then return nil end
 local diff={}
 for _,d in ipairs(larger.droneEntries) do if d.id==id then bump(diff,d.timer,1) end end
 for _,d in ipairs(smaller.droneEntries) do if d.id==id then bump(diff,d.timer,-1) end end
 local value
 for timer,n in pairs(diff) do
  if n~=1 or value~=nil then return nil end
  value=timer
 end
 return value
end
-- ShipManager:AddDrone returns the newly constructed Drone*. Prefer it
-- after verifying the exact new inventory. Equipment reward APIs return
-- no pointer, so use a unique matching timer / blueprint-specific UID.
-- Never use a global UID map: another drone can share that identifier.
function MODULAR.newDroneObject(old,now,id,returned,freshTimer)
 if returned then
  local ok,matches=pcall(function()
   return returned.blueprint.name==id
       and (freshTimer==nil or returned.destroyedTimer==freshTimer)
  end)
  if ok and matches then return returned end
 end
 if freshTimer==nil then return nil end
 local candidates,unique={},{}
 local oldUIDs,newUIDs={},{}
 for _,d in ipairs(old.droneEntries) do
  if d.id==id and MODULAR.validTimer(d.uid) then bump(oldUIDs,d.uid,1) end
 end
 for _,d in ipairs(now.droneEntries) do
  if d.id==id then
   if MODULAR.validTimer(d.uid) then bump(newUIDs,d.uid,1) end
   if d.timer==freshTimer then candidates[#candidates+1]=d end
  end
 end
 if #candidates==1 then return candidates[1].obj end
 for _,d in ipairs(candidates) do
  if MODULAR.validTimer(d.uid) and not oldUIDs[d.uid] and newUIDs[d.uid]==1 then unique[#unique+1]=d end
 end
 if #unique==1 then return unique[1].obj end
 -- No ambiguous write into another already-owned duplicate.
 return nil
end
local function safe(ship)
 local g=Hyperspace.App.gui
 return ship and not ship.bJumping and not g.dangerLocation and not g.event_pause and not g.choiceBoxOpen
end
local function desired(row,rec) return rec and rec.target or row.v end
local function find(rows,key)
 for _,r in ipairs(rows) do if r.key==key then return r end end
end
local function deltaFor(state,plans)
 local delta,used,usedAt={},{},{}
 local projected={weapon=state.nw,drone=state.nd,cargo=state.nc}
 local caps={weapon=state.cap,drone=state.dcap,cargo=4}
 local mixed,destinations={},{}
 for _,r in pairs(plans) do
  local old,new=r.source,r.target
  if old.id~=new.id then
   bump(used,old.id,1)
   if used[old.id]>(state.counts[old.id] or 0) then return nil,"ITEM NO LONGER AVAILABLE" end
   if old.group then
    if old.group.nativeAction then return nil,"REQUIRES NATIVE CONFIGURATION" end
    if old.kind~=new.kind and r.loc~="cargo" then
     projected[r.loc]=projected[r.loc]-1
     mixed[#mixed+1]=r
    else destinations[r.key]=r.loc end
    local locKey=r.loc..":"..old.id
    bump(usedAt,locKey,1)
    if usedAt[locKey]>(located(state,r.loc)[old.id] or 0) then return nil,"ITEM MOVED OR REMOVED" end
    if old.kind=="drone" and not timerReadable(state,old.id) then return nil,"DRONE STATE UNAVAILABLE" end
   end
   for _,k in ipairs({ "a","s" }) do
    if old[k] then bump(delta,moduleIds[old[k]],1) end
    if new[k] then bump(delta,moduleIds[new[k]],-1) end
   end
  end
 end
 local net=0
 for id,n in pairs(delta) do
  if (state.counts[id] or 0)+n<0 then return nil,"MODULE NOT AVAILABLE" end
  net=net+n
 end
 -- All regular cargo panels in MV have four cargo slots. Count actual
 -- physical weapons and cargo, including unrelated weapons/drones/augs.
 -- Never trigger the native overflow dialog as a side effect of detach.
 if state.nw>state.cap or state.nd>state.dcap or state.nc>4 then return nil,"NO FREE EQUIPMENT SLOT" end
 table.sort(mixed,function(a,b) return a.key<b.key end)
 for _,r in ipairs(mixed) do
  -- Preserve the existing target area policy. Do not force overflow or
  -- rely on a module being removed from a particular slot.
  local loc=r.target.kind
  if projected[loc]>=caps[loc] then loc="cargo" end
  if projected[loc]>=caps[loc] then return nil,"NO FREE EQUIPMENT SLOT" end
  projected[loc]=projected[loc]+1
  destinations[r.key]=loc
 end
 if projected.weapon+projected.cargo+net>state.cap+4 then return nil,"NO FREE EQUIPMENT SLOT" end
 for _,r in pairs(plans) do
  if r.source.group and not MODULAR.canReplace(state,r.source,r.target,r.loc,destinations[r.key]) then
   return nil,"NATIVE EQUIPMENT API UNAVAILABLE"
  end
 end
 return delta,nil,destinations
end
local function getBlueprint(id)
 local ok,bp=pcall(function()
  if kindOf(id)=="drone" then return Hyperspace.Blueprints:GetDroneBlueprint(id) end
  return Hyperspace.Blueprints:GetWeaponBlueprint(id)
 end)
 if ok and bp and bp.name==id then return bp end
end
local function known(id)
 if blueprintKnown[id]==nil then blueprintKnown[id]=getBlueprint(id)~=nil end
 return blueprintKnown[id]
end
local function modularTarget(v,key)
 local a,st=v.a,v.s
 if moduleGroups[key]=="attribute" then
  if a==key then a=nil else a=key end
 elseif moduleGroups[key]=="status" then
  if st==key then st=nil else st=key end
 else return nil end
 return v.f.variants[combo(a,st)]
end
local function changePlan(state,row,key)
 if not safe(Hyperspace.ships.player) then return nil,"REQUIRES A SAFE BEACON" end
 local v=desired(row,records[row.key])
 local target
 if v.group then
  target=byId[key]
  if not target or target.group~=v.group then return nil,"INCOMPATIBLE MODE" end
  if v.group.nativeAction then return nil,"REQUIRES NATIVE CONFIGURATION" end
 else
  target=modularTarget(v,key)
  if not target then return nil,"INCOMPATIBLE MODULE" end
 end
 local plan=copy(records)
 if target.id==row.v.id then plan[row.key]=nil
 else plan[row.key]={source=row.v,target=target,loc=row.loc,key=row.key} end
 local delta,err=deltaFor(state,plan)
 if not delta then return nil,err end
 if not known(target.id) or not known(row.v.id) then return nil,"EQUIPMENT BLUEPRINT UNAVAILABLE" end
 for id in pairs(delta) do
  if not known(id) then return nil,"MODULE BLUEPRINT UNAVAILABLE" end
 end
 return plan
end
local function adjustModuleCount(state,key)
 local n=state.counts[moduleIds[key]] or 0
 for _,r in pairs(records) do
  for _,field in ipairs({"a","s"}) do
   if r.source[field]==key then n=n+1 end
   if r.target[field]==key then n=n-1 end
  end
 end
 return n
end
local function shorten(s,max)
 while #s>1 and textWidth(FONT_BOLD_COMPACT,s)>max do
  local ok,i=pcall(function() return utf8.offset(s,-1) end)
  s=s:sub(1,(ok and i or #s)-1)
 end
 return s
end
local modeArtCache={}
local function droneSprite(v,a)
 local gl=Graphics.CSurface
 if v.crew then
  local key="crew:"..v.crew
  if modeArtCache[key]==nil then
   local ok,bp=pcall(function() return Hyperspace.Blueprints:GetCrewBlueprint(v.crew) end)
   modeArtCache[key]=ok and bp or false
  end
  local bp=modeArtCache[key]
  if not bp then return false end
  gl.GL_PushMatrix()
  local ok=pcall(function()
   gl.GL_Translate(a.x+a.w/2,a.y+a.h/2)
   local scale=math.min(a.w/35,a.h/35,1)
   gl.GL_Scale(scale,scale,1)
   gl.GL_SetColor(color(1,1,1)); bp:RenderIcon(1.0)
  end)
  gl.GL_PopMatrix()
  return ok
 end
 if not v.art and not v.imagePath then return false end
 local key="drone:"..(v.imagePath or v.art)
 if modeArtCache[key]==nil then
  -- Native FTL resolves space-drone artwork under ship/drones/.
  -- The 1.23.2 binary also uses _off and _charged variants. Try base
  -- / normal first and support the resource prefixes used by ports.
  modeArtCache[key]=false
  local paths,verified,unverified={},{},{}
  if v.imagePath then paths[1]=v.imagePath
  else
   for _,folder in ipairs({"ship/drones/","drones/","drone/"}) do
    for _,suffix in ipairs({"_base.png",".png","_on.png","_off.png","_charged.png"}) do
     paths[#paths+1]=folder..v.art..suffix
    end
   end
  end
  local function exists(path)
   local ok,found=pcall(function() return Hyperspace.Resources:ImageExists(path) end)
   return ok and found==true
  end
  local function valid(path)
   local tex=loadTexture(path)
   if not tex then return nil end
   local ok,w,h=pcall(function() return tex.width,tex.height end)
   -- Prefer real textures; reject tiny missing-image placeholders and
   -- invalid handles. Logical atlas images need not have a GL id.
   if not ok or type(w)~="number" or type(h)~="number" or w<8 or h<8 or w>512 or h>512 then return nil end
   local idOK,id=pcall(function() return tex.id end)
   if idOK and type(id)=="number" and id<=0 then
    local logicalOK,logical=pcall(function() return tex.isLogical end)
    if not (logicalOK and logical) then return nil end
   end
   return tex
  end
  for _,path in ipairs(paths) do
   local found=exists(path) or (path:sub(1,4)~="img/" and exists("img/"..path))
   local list=found and verified or unverified
   list[#list+1]=path
  end
  local function try(list)
   for _,path in ipairs(list) do
    local tex=valid(path)
    if not tex then
     if path:sub(1,4)=="img/" then tex=valid(path:sub(5)) else tex=valid("img/"..path) end
    end
    if tex then return tex end
   end
  end
  -- Some builds do not index their atlased textures through ImageExists.
  modeArtCache[key]=try(verified) or try(unverified) or false
  if not modeArtCache[key] then diagnostic("Drone preview unavailable: "..v.id.." ("..tostring(v.imagePath or v.art)..")") end
 end
 local tex=modeArtCache[key]
 if not tex then return false end
 local ok=pcall(function()
  local w,h=tex.width,tex.height
  if type(w)~="number" or type(h)~="number" or w<=0 or h<=0 then error("unknown sprite dimensions") end
  local scale=math.min(a.w/w,a.h/h,1)
  w,h=w*scale,h*scale
  gl.GL_BlitImage(tex,a.x+(a.w-w)/2,a.y+(a.h-h)/2,w,h,0,color(1,1,1),false)
 end)
 return ok
end
local function weaponSprite(v,a)
 if v.kind=="drone" then return droneSprite(v,a) end
 local f=v.f
 local path,fw,fh,u,vh
 if v.group or v.custom then
  if not v.art then return false end
  path,fw,fh,u,vh=v.art,v.fw,v.fh,v.fw/v.tw,v.fh/v.th
 else
  path=(f.boss and "weapon_bossloot/" or "weapon_modular/")..f.art.."_"..(v.a or "BASE"):lower()..(v.s and "_"..v.s:lower() or "")..".png"
  fw,fh,u,vh=f.fw,f.fh,1/f.frames,1
 end
 local tex=loadTexture(path)
 if not tex then return false end
 if v.iconUpright then
  local scale=math.min(1,a.w/fw,a.h/fh)
  local w,h=fw*scale,fh*scale
  local ok=pcall(function()
   Graphics.CSurface.GL_BlitImage(tex,a.x+(a.w-w)/2,a.y+(a.h-h)/2,w,h,0,color(1,1,1),false)
  end)
  return ok
 end
 local scale=math.min(1,a.w/fh,a.h/fw)
 local w,h=fw*scale,fh*scale
 local white=color(1,1,1)
 local gl=Graphics.CSurface
 gl.GL_PushMatrix()
 local ok=pcall(function()
  gl.GL_SetColor(white)
  gl.GL_Translate(a.x+a.w/2,a.y+a.h/2)
  gl.GL_Scale(1,-1,1)
  gl.GL_Rotate(90,0,0,1)
  gl.GL_BlitImagePartial(tex,-w/2,-h/2,w,h,0,u,0,vh,1,white,false)
 end)
 gl.GL_PopMatrix()
 gl.GL_SetColor(white)
 return ok
end
local function moduleSprite(k,x,y)
 local path=moduleIcons[k]
 local icon=path and nativeIcon(path,43,30)
 if icon then Graphics.CSurface.GL_SetColor(color(1,1,1)); renderIcon(icon,x,y); return true end
 return false
end
local function placement()
 return {x=INTERACTION_DOCK.x,y=INTERACTION_DOCK.y-LOCALE_LAYOUT.y,scale=1}
end
local function localMouse(mouse,p)
 return {x=(mouse.x-p.x)/p.scale,y=(mouse.y-p.y)/p.scale}
end
local function weaponArea(i)
 return {x=22+(i-1)*79,y=26,w=76,h=65}
end
local function moduleArea(i)
 return {x=300+((i-1)%2)*139,y=25+math.floor((i-1)/2)*36,w=136,h=34}
end
function MODULAR.cannonEligible(ship,option)
 if not option or not known(option.id) then return false end
 for _,req in ipairs(option.req) do
  local ok,n=pcall(function() return ship:HasEquipment(req,true) end)
  if ok and type(n)=="number" and n>0 then return req end
 end
 return false
end
function MODULAR.cannonActionAllowed(ship,source,key)
 if not known(source.id) or not safe(ship) then return false end
 if source.group.gatling then return key=="OUI_GATLING_BUILD" and MODULAR.gatlingPart(snapshot(ship))~=nil end
 if source.id=="CLONE_CANNON" then return MODULAR.cannonEligible(ship,MODULAR.cannonById[key]) end
 return key=="OUI_CLONE_UNLOAD" and MODULAR.cannonById[source.id]~=nil
end
local function availableModules(state,v)
 local out={}
 if v.group and v.group.nativeAction then
  if v.group.gatling then
   if MODULAR.gatlingPart(state) and known(v.id) then
    out[1]={key="OUI_GATLING_BUILD",action=true,label="ASSEMBLE",preview=v}
   end
  elseif v.id=="CLONE_CANNON" then
   for _,option in ipairs(MODULAR.cannonOptions) do
    if MODULAR.cannonEligible(state.ship,option) then
     local target=byId[option.id]
     out[#out+1]={key=option.id,action=true,label=target.mode,preview=target}
    end
   end
  elseif known(v.id) then out[1]={key="OUI_CLONE_UNLOAD",action=true,label="UNLOAD",preview=byId.CLONE_CANNON} end
  return out
 end
 if v.group then
  for _,option in ipairs(v.group.modes) do
   if known(option.id) then out[#out+1]={key=option.id,mode=option} end
  end
  return out
 end
 for i,keys in ipairs({A,S}) do
  for _,k in ipairs(keys) do
   local target=modularTarget(v,k)
   if target and known(target.id) and known(moduleIds[k])
     and (v.a==k or v.s==k or adjustModuleCount(state,k)>0) then
    out[#out+1]={key=k,group=i==1 and "ATTRIBUTE" or "STATUS"}
   end
  end
 end
 return out
end
local function drawInner(ship,state,mouse,p)
 local colors=palette()
 local row=find(state.rows,selected)
 if not row then selected=nil;modulePage=0 end
 local v=row and desired(row,records[row.key])
 local opts=v and availableModules(state,v) or {}
 local modulePages=math.max(1,math.ceil(#opts/4))
 modulePage=math.max(0,math.min(modulePage,modulePages-1))
 local bounds=row and AREA or COMPACT
 skinPanel(bounds,colors)
 center(FONT_TITLE,139,6,"WEAPON INTERACTIONS",colors.white)
 local pages=math.max(1,math.ceil(#state.rows/3))
 page=math.max(0,math.min(page,pages-1))
 local slots,buttons={},{}
 local hover
 for i=1,3 do
  local r=state.rows[page*3+i]
  if r then
   local a=weaponArea(i)
   local over=inside(mouse.x,mouse.y,a)
   skinButton(a,true,over,colors.edge,colors.panel,r.key==selected)
   local preview=desired(r,records[r.key])
   if preview.group then
    local hasArt=weaponSprite(preview,{x=a.x+5,y=a.y+2,w=a.w-10,h=27})
    local label=preview.group.short or preview.group.label
    -- Family title also appears in full in the right panel; the small
    -- card uses the mode and real inventory location.
    if not hasArt then center(FONT_BODY,a.x+a.w/2,a.y+15,preview.kind=="drone" and "DRONE" or "WEAPON",colors.muted) end
    center(FONT_BOLD_COMPACT,a.x+a.w/2,a.y+29,shorten(label,a.w-6),colors.white)
    center(FONT_BODY,a.x+a.w/2,a.y+42,shorten(preview.mode,a.w-6),colors.white)

   else
    weaponSprite(preview,{x=a.x+5,y=a.y+3,w=a.w-10,h=36})
    center(FONT_BOLD_COMPACT,a.x+a.w/2,a.y+45,shorten(r.v.f.label,a.w-8),colors.white)
   end
   if records[r.key] or (cannonSelection and cannonSelection.key==r.key) then center(FONT_TITLE,a.x+a.w-9,a.y+3,"+",colors.green) end
   slots[#slots+1]={area=a,row=r}
   if over then hover="hek:weapon:"..r.key end
  end
 end
 if pages>1 then
  drawArrow(PREV,-1,true,mouse,colors); drawArrow(NEXT,1,true,mouse,colors)
 end
 if row then
  if #opts==0 then center(FONT_BODY,439,50,v.group and v.group.nativeAction and "NO ELIGIBLE CREW" or v.group and "NO AVAILABLE MODES" or "NO AVAILABLE MODULES",colors.muted) end
  for i=1,4 do
   local option=opts[modulePage*4+i]
   if option then
    local k=option.key
    local installed=option.action and cannonSelection and cannonSelection.key==row.key and cannonSelection.action==k or option.mode and v.id==k or v.a==k or v.s==k
    local a=moduleArea(i)
    local over=inside(mouse.x,mouse.y,a)
    local proposed,why
    if option.action then
     proposed=MODULAR.cannonActionAllowed(ship,v,k) and true or nil
     why="OPTION NO LONGER AVAILABLE"
    else proposed,why=changePlan(state,row,k) end
    local feasible=proposed~=nil
    skinButton(a,feasible,over,colors.edge,colors.panel,installed)
    if option.action then
     local hasArt=option.preview and weaponSprite(option.preview,{x=a.x+3,y=a.y+3,w=31,h=28})
     local tx=hasArt and a.x+37 or a.x+7
     left(FONT_BOLD_COMPACT,tx,a.y+4,shorten(option.label,a.x+a.w-tx-4),colors.white)
     left(FONT_BODY,tx,a.y+19,installed and "SELECTED" or (v.group.gatling and MORPH.chat.externalModalAvailable() and "NAME WEAPON" or "ON ACCEPT"),colors.muted)
    elseif option.mode then
     local hasArt=weaponSprite(option.mode,{x=a.x+3,y=a.y+3,w=31,h=28})
     local tx=hasArt and a.x+37 or a.x+7
     local label=option.mode.mode
     local maxW=a.x+a.w-tx-4
     if textWidth(FONT_BOLD_COMPACT,label)<=maxW then
      left(FONT_BOLD_COMPACT,tx,a.y+11,label,colors.white)
     else
      -- Long mode names use both lines instead of losing the suffix
      -- that distinguishes e.g. anti-missile from anti-projectile.
      local prefix,suffix=label:match("^(.-%-)(.+)$")
      if not prefix then prefix,suffix=label:match("^(.-) (.+)$") end
      if prefix and suffix then
       left(FONT_BOLD_COMPACT,tx,a.y+4,shorten(prefix,maxW),colors.white)
       left(FONT_BOLD_COMPACT,tx,a.y+18,shorten(suffix,maxW),colors.white)
      else left(FONT_BOLD_COMPACT,tx,a.y+11,shorten(label,maxW),colors.white) end
     end
    else
     local hasArt=moduleSprite(k,a.x+3,a.y+2)
     local inset=hasArt and 47 or 7
     left(FONT_BOLD_COMPACT,a.x+inset,a.y+3,shorten(names[k],a.w-inset-4),colors.white)
     left(FONT_BODY,a.x+inset,a.y+18,installed and "INSTALLED" or option.group,installed and colors.green or colors.muted)
    end
    if over then hover="hek:module:"..k; if not feasible then notice=why end end
    buttons[#buttons+1]={area=a,key=k,action=option.action}
   end
  end
  if modulePages>1 then
   drawArrow(MOD_PREV,-1,true,mouse,colors);drawArrow(MOD_NEXT,1,true,mouse,colors)
  end
  if not safe(ship) then notice="REQUIRES A SAFE BEACON" end
  if notice then
   center(FONT_BODY,439,6,shorten(notice,294),colors.red)
  else
   local warning=row.v.group and row.v.group.nativeAction and row.v.id=="CLONE_CANNON"
   center(FONT_BOLD_COMPACT,modulePages>1 and 420 or 439,6,shorten(warning and "LOADING CREW IS FATAL" or row.v.group and row.v.group.label or ("MODULAR "..row.v.f.label),modulePages>1 and 220 or 290),warning and colors.red or colors.white)
   if modulePages>1 then center(FONT_BODY,565,6,(modulePage+1).."/"..modulePages,colors.muted) end
  end
 end
 hoverSound(hover)
 frameState={p=p,bounds=bounds,slots=slots,buttons=buttons,row=row,pages=pages,modulePages=modulePages}
end
function MODULAR.draw(ship,mouse)
 frameState=nil
 local state=snapshot(ship)
 if not state then
  if not snapshotWarning then
   local ok,n=pcall(function() return ship:HasEquipment("HEKTAR_MODULAR_WEAPONS",true) end)
   if ok and type(n)=="number" and n>0 then
    diagnostic("Hektar weapon/cargo inventory unavailable on this port")
    snapshotWarning=true
   end
  end
  return
 end
 if pending or pendingCannon or #state.rows==0 then return end
 -- A different blueprint/inventory may replace a selected native weapon
 -- while the page is open. Keep only valid staged source identities.
 for key,r in pairs(records) do
  if not find(state.rows,key) then records[key]=nil end
 end
 if cannonSelection and not find(state.rows,cannonSelection.key) then cannonSelection=nil end
 local p=placement()
 if not p then return end
 local gl=Graphics.CSurface
 notice=nil
 gl.GL_PushMatrix()
 gl.GL_Translate(p.x,p.y,0); gl.GL_Scale(p.scale,p.scale,1); gl.GL_Translate(0,-AREA.y,0)
 local ok,err=pcall(drawInner,ship,state,localMouse(mouse,p),p)
 gl.GL_PopMatrix()
 if not ok then frameState=nil; diagnostic("Weapon Interactions panel unavailable: "..tostring(err)) end
end
function MODULAR.clearFrame()
 frameState=nil; selected=nil; page=0; modulePage=0
end
function MODULAR.click(ship,x,y,isRefund)
 local f=frameState
 if not f then return Defines.Chain.CONTINUE end
 local state=snapshot(ship)
 if not state then frameState=nil; return Defines.Chain.CONTINUE end
 local p=placement()
 if not p or p.x~=f.p.x or p.scale~=f.p.scale then
  -- Never use stale geometry after a profile/layout change.
  frameState=nil; return Defines.Chain.CONTINUE
 end
 local m=localMouse({x=x,y=y},f.p)
 if not inside(m.x,m.y,f.bounds) then return Defines.Chain.CONTINUE end
 if isRefund then consumedRight=true else consumedLeft=true end
 for _,slot in ipairs(f.slots) do
  if inside(m.x,m.y,slot.area) then
   local row=find(state.rows,slot.row.key)
   if row then
    if isRefund then
     records[row.key]=nil
     if cannonSelection and cannonSelection.key==row.key then cannonSelection=nil end
     playNativeSound(SOUND_UNDO)
    else if selected~=row.key then modulePage=0 end; selected=row.key; playNativeSound(SOUND_SELECT) end
   end
   return Defines.Chain.PREEMPT
  end
 end
 if not isRefund and f.pages>1 and (inside(m.x,m.y,PREV) or inside(m.x,m.y,NEXT)) then
  page=(page+(inside(m.x,m.y,PREV) and -1 or 1))%f.pages
  selected=nil; modulePage=0
  playNativeSound(SOUND_SELECT); return Defines.Chain.PREEMPT
 end
 if not isRefund and f.modulePages>1 and (inside(m.x,m.y,MOD_PREV) or inside(m.x,m.y,MOD_NEXT)) then
  modulePage=(modulePage+(inside(m.x,m.y,MOD_PREV) and -1 or 1))%f.modulePages
  playNativeSound(SOUND_SELECT); return Defines.Chain.PREEMPT
 end
 if f.row then
  local row=find(state.rows,f.row.key)
  for _,b in ipairs(f.buttons) do
   if inside(m.x,m.y,b.area) then
    if row then
     if b.action then
      if row.v.group and row.v.group.nativeAction then
       if row.v.group.gatling then
        if not isRefund and not MODULAR.gatlingQueued and MODULAR.cannonActionAllowed(ship,row.v,b.key) then
         MODULAR.gatlingQueued={part=MODULAR.gatlingPart(state)}
         playNativeSound(SOUND_SELECT)
        elseif isRefund then MODULAR.gatlingQueued=nil end
       elseif isRefund or (cannonSelection and cannonSelection.key==row.key and cannonSelection.action==b.key) then cannonSelection=nil; playNativeSound(SOUND_UNDO)
       elseif MODULAR.cannonActionAllowed(ship,row.v,b.key) then
        cannonSelection={key=row.key,id=row.v.id,loc=row.loc,action=b.key}
        playNativeSound(SOUND_SELECT)
       else playNativeSound(SOUND_FAIL) end
      end
     elseif isRefund then records[row.key]=nil; playNativeSound(SOUND_UNDO)
     else
      local plan,err=changePlan(state,row,b.key)
      if plan then
       records=plan
       if row.v.group then diagnostic("Equipment mode selection: "..row.v.id.." -> "..b.key.." ("..row.loc..")") end
       playNativeSound(SOUND_SELECT)
      else diagnostic("Equipment selection blocked: "..tostring(err)); playNativeSound(SOUND_FAIL) end
     end
    end
    return Defines.Chain.PREEMPT
   end
  end
 end
 return Defines.Chain.PREEMPT
end
function MODULAR.release(isRefund)
 local consumed=isRefund and consumedRight or (not isRefund and consumedLeft)
 if isRefund then consumedRight=false else consumedLeft=false end
 return consumed
end
function MODULAR.close(accept)
 MODULAR.clearFrame()
 consumedLeft,consumedRight=false,false
 if not accept then blueprintKnown={}; snapshotWarning=false; MODULAR.gatlingQueued=nil end
 if accept and next(records) then pending=records elseif not accept then pending=nil end
 if accept and cannonSelection then pendingCannon=cannonSelection elseif not accept then pendingCannon=nil; MODULAR.clearCannonScope() end
 records={}; cannonSelection=nil
end
function MODULAR.busy() return pending~=nil or pendingCannon~=nil or MODULAR.gatlingQueued~=nil end
-- The native reward path operates by blueprint ID. Identical weapons
-- (including identical cargo copies) are interchangeable, as in MV.
-- Revalidate at close and verify the complete inventory after every call.
local function applyBatch(ship,plans)
 local before=snapshot(ship)
 if not before or not safe(ship) then return false,"INVENTORY UNAVAILABLE" end
 local delta,err,destinations=deltaFor(before,plans)
 if not delta then return false,err end
 local jobs,consumed,gains={}, {}, {}
 for _,r in pairs(plans) do
  if r.source.id~=r.target.id then
   if r.source.group and not MODULAR.canReplace(before,r.source,r.target,r.loc,destinations[r.key]) then
    return false,"NATIVE EQUIPMENT API UNAVAILABLE: "..r.source.id.." -> "..r.target.id
   end
   jobs[#jobs+1]=r
   bump(consumed,r.source.id,1); bump(gains,r.target.id,1)
  end
 end
 -- Mounted jobs first: fewer identical copies need temporary relocation.
 table.sort(jobs,function(a,b)
  if (a.loc=="cargo")~=(b.loc=="cargo") then return b.loc=="cargo" end
  return a.key<b.key
 end)
 for id,n in pairs(delta) do
  if n<0 then bump(consumed,id,-n) elseif n>0 then bump(gains,id,n) end
 end
 local bps,ids={},{}
 for _,t in ipairs({consumed,gains}) do
  for id in pairs(t) do
   ids[id]=true
   bps[id]=getBlueprint(id)
   if not bps[id] then return false,"MISSING BLUEPRINT: "..id end
   if kindOf(id)=="weapon" and not MODULAR.canAdd(before,id,"weapon") then return false,"NATIVE ADD API UNAVAILABLE" end
   if kindOf(id)=="drone" and not timerReadable(before,id) then return false,"DRONE STATE UNAVAILABLE: "..id end
  end
 end
 local now=before
 local function read() now=snapshot(ship); return now end
 local function remove(id,preferred)
  local old=now
  local expected=copy(old.counts); bump(expected,id,-1)
  local installed=kindOf(id)
  local checkCargo=not (preferred==installed and (located(old,installed)[id] or 0)>0)
  local ok,err=pcall(function() ship:RemoveItem(id,checkCargo) end)
  if not ok then diagnostic("Equipment remove call failed: "..id.." ("..tostring(err)..")") end
  if not read() then return false end
  -- A port may require the cargo-aware overload even for crew drones.
  -- Retry only if no observable change and there is no matching cargo
  -- copy that could be consumed instead of the selected installed one.
  if installed=="drone" and not checkCargo and (old.cargo[id] or 0)==0
      and equal(old.counts,now.counts) and equal(old.weapons,now.weapons)
      and equal(old.droneCounts,now.droneCounts) and equal(old.cargo,now.cargo)
      and safe(ship) then
   diagnostic("Drone remove fallback: cargo-aware native call for "..id)
   ok,err=pcall(function() ship:RemoveItem(id,true) end)
   if not ok then diagnostic("Equipment remove fallback failed: "..id.." ("..tostring(err)..")") end
   if not read() then return false end
  end
  if not equal(expected,now.counts) then
   diagnostic("Equipment remove verification failed: "..id.." from "..preferred)
   return false
  end
  local loc
  for _,where in ipairs({"weapon","drone","cargo"}) do
   if (located(now,where)[id] or 0)<(located(old,where)[id] or 0) then
    if loc then return false end
    loc=where
   end
  end
  if not loc then return false end
  local timer
  if loc=="drone" then
   timer=MODULAR.timerDifference(old,now,id)
   if timer==nil then
    diagnostic("Drone removed timer unavailable: "..id)
    return false
   end
  end
  return true,loc,timer
 end
 local function add(id,preferred,timer,strict,newDrone)
  local old=now
  local expected=copy(old.counts); bump(expected,id,1)
  local kind=kindOf(id)
  local n,cap=kind=="drone" and old.nd or old.nw,kind=="drone" and old.dcap or old.cap
  local forceCargo
  if strict then forceCargo=preferred=="cargo"
  else forceCargo=(preferred=="cargo" and old.nc<4) or n>=cap end
  if (forceCargo and old.nc>=4) or (not forceCargo and n>=cap) then return false end
  local loc=forceCargo and "cargo" or kind
  local expectedLoc=copy(located(old,loc)); bump(expectedLoc,id,1)
  local function unchanged()
   return now and equal(old.counts,now.counts) and equal(old.weapons,now.weapons)
    and equal(old.droneCounts,now.droneCounts) and equal(old.cargo,now.cargo)
  end
  local returnedDrone
  local function call(label,fn)
   local ok,result=pcall(fn)
   if not ok then diagnostic("Equipment add call failed: "..label.." "..id.." ("..tostring(result)..")") end
   returnedDrone=ok and result or nil
   return read()~=nil
  end
  if kind=="drone" then
   -- Use the ship's native installation API for mounted drones. The
   -- actual game engine uses -1 for an automatically selected slot.
   -- For cargo use the named cargo route; never install it accidentally.
   local primary
   if loc=="drone" and MODULAR.hasMethod(ship,"AddDrone") then
    primary="ShipManager:AddDrone"
    if not call(primary,function() return ship:AddDrone(bps[id],-1) end) then return false end
   elseif loc=="cargo" and MODULAR.hasMethod(old.equip,"AddToCargo") then
    primary="Equipment:AddToCargo"
    if not call(primary,function() old.equip:AddToCargo(id) end) then return false end
   end
   -- Older ports may lack the preferred entry point or do nothing.
   -- Retry only if the complete inventory is still unchanged. Never
   -- add a second item after a partial/misplaced native mutation.
   if not primary or unchanged() then
    if not MODULAR.hasMethod(old.equip,"AddDrone") or not safe(ship) then return false end
    if primary then diagnostic("Drone add fallback: "..primary.." had no inventory effect for "..id) end
    if not call("Equipment:AddDrone",function() old.equip:AddDrone(bps[id],true,forceCargo) end) then return false end
   end
  else
   if not call("Equipment:AddWeapon",function() old.equip:AddWeapon(bps[id],true,forceCargo) end) then return false end
  end
  if not now or not equal(expected,now.counts) or not equal(expectedLoc,located(now,loc)) then
   diagnostic("Equipment add verification failed: "..id.." into "..loc)
   return false
  end
  if loc=="drone" and not newDrone then
   -- Same anti-exploit invariant as MV's toggle-exploit-fix.lua:
   -- preserve the destroyed cooldown of the actual removed drone.
   if not MODULAR.validTimer(timer) then return false end
   local freshTimer=MODULAR.timerDifference(now,old,id)
   -- Nothing to write when the engine already gave the correct cooldown.
   if freshTimer~=timer then
    local added=MODULAR.newDroneObject(old,now,id,returnedDrone,freshTimer)
    if not added then
     diagnostic("Drone timer identity unavailable: "..id)
     return false
    end
    local ok,err=pcall(function() added.destroyedTimer=timer end)
    if not ok then diagnostic("Drone timer write failed: "..id.." ("..tostring(err)..")"); return false end
    if not read() then return false end
   end
   if MODULAR.timerDifference(now,old,id)~=timer then
    diagnostic("Drone timer verification failed: "..id)
    return false
   end
  end
  return true
 end
 -- Hyperspace exposes removal by ID, not an exact cargo index. When an
 -- identical mounted copy is chosen by the native routine first, remove
 -- the cargo copy too, then restore the displaced mounted copies before
 -- adding the selected target. Timers accompany those mounted drones.
 local function removePreferred(id,preferred)
  if (located(now,preferred)[id] or 0)<1 then return false end
  local displaced={}
  local attempts=(now.counts[id] or 0)
  for _=1,attempts do
   local ok,loc,timer=remove(id,preferred)
   if not ok then return false end
   if loc==preferred then
    for _,d in ipairs(displaced) do
     if not add(id,d.loc,d.timer,true) then return false end
    end
    return true,loc,timer
   end
   if preferred~="cargo" or loc~=kindOf(id) then return false end
   displaced[#displaced+1]={loc=loc,timer=timer}
  end
  return false
 end
 local function restoreTimer(id)
  -- Recover the missing original timer multiset, including when native
  -- removal mistakenly deleted several copies with different timers.
  local missing={}
  for _,d in ipairs(before.droneEntries) do
   if d.id==id and MODULAR.validTimer(d.timer) then bump(missing,d.timer,1) end
  end
  for _,d in ipairs(now.droneEntries) do
   if d.id==id and MODULAR.validTimer(d.timer) and (missing[d.timer] or 0)>0 then bump(missing,d.timer,-1) end
  end
  local timer
  for t in pairs(missing) do timer=math.max(timer or t,t) end
  return timer
 end
 local function sameInventory(a,b)
  return equal(a.counts,b.counts) and equal(a.weapons,b.weapons)
    and equal(a.droneCounts,b.droneCounts) and equal(a.cargo,b.cargo)
 end
 local function rollback()
  if not now then return false end
  -- Recover both blueprint totals and their original inventory areas.
  -- Exact positions inside an area are owned by the engine.
  for id in pairs(ids) do
   for _,loc in ipairs({"weapon","drone","cargo"}) do
    while (located(now,loc)[id] or 0)>(located(before,loc)[id] or 0) do
     local prior=located(now,loc)[id] or 0
     removePreferred(id,loc)
     if not now or (located(now,loc)[id] or 0)>=prior then return false end
    end
   end
  end
  for id in pairs(ids) do
   for _,loc in ipairs({"weapon","drone","cargo"}) do
    while (located(now,loc)[id] or 0)<(located(before,loc)[id] or 0) do
     if not add(id,loc,loc=="drone" and restoreTimer(id) or nil,true) then return false end
    end
   end
  end
  return sameInventory(before,now)
 end
 local function fail(msg)
  local restored=rollback()
  return false,msg..(restored and " (inventory restored)" or " (inventory rollback incomplete — inspect save/log)")
 end
 for _,r in ipairs(jobs) do
  local ok,loc,timer
  if r.source.group then ok,loc,timer=removePreferred(r.source.id,r.loc)
  else ok,loc,timer=remove(r.source.id,r.loc) end
  if not ok then return fail("NATIVE EQUIPMENT REMOVAL FAILED") end
  r.removedLoc,r.removedTimer=loc,timer
 end
 for id,n in pairs(delta) do
  if n<0 then for _=1,-n do
   if not remove(id,"cargo") then return fail("NATIVE MODULE REMOVAL FAILED") end
  end end
 end
 for _,r in ipairs(jobs) do
  local dest=destinations[r.key] or r.removedLoc
  local newDrone=r.source.kind=="weapon" and r.target.kind=="drone"
  if not add(r.target.id,dest,r.removedTimer,r.source.group~=nil,newDrone) then return fail("NATIVE EQUIPMENT ADD FAILED") end
 end
 for id,n in pairs(delta) do
  if n>0 then for _=1,n do
   if not add(id,"cargo") then return fail("NATIVE MODULE RETURN FAILED") end
  end end
 end
 local expected=copy(before.counts)
 for id,n in pairs(consumed) do bump(expected,id,-n) end
 for id,n in pairs(gains) do bump(expected,id,n) end
 if not equal(expected,now.counts) then return fail("UNEXPECTED INVENTORY CHANGE") end
 for _,r in ipairs(jobs) do
  if r.source.kind=="drone" then
   diagnostic("Drone mode committed: "..r.source.id.." -> "..r.target.id
    .." ("..r.removedLoc..", cooldown="..tostring(r.removedTimer)..")")
  end
 end
 return true
end

function MODULAR.gatlingBuild(ship,part)
 local initial=snapshot(ship)
 if not initial or MODULAR.gatlingPart(initial)~=part or not safe(ship) or not known("GATLING_VERSION1") then return false end
 if initial.nw>initial.cap or initial.nd>initial.dcap or initial.nc>4 then return false end
 local ids={"PART_GATLING_BASE","PART_GATLING_BARREL",part}
 local bps={}
 for i=1,2 do
  bps[ids[i]]=getBlueprint(ids[i])
  if not bps[ids[i]] or not MODULAR.hasMethod(initial.equip,"AddWeapon") then return false end
 end
 if not MODULAR.hasMethod(ship,"RemoveItem") or not MODULAR.hasMethod(ship,"AddAugmentation") or not MODULAR.hasMethod(initial.equip,"AddToCargo") then return false end
 local aug=MODULAR.gatlingAug(ship,part)
 if aug==nil then return false end
 local parserOK,parser=pcall(function() return Hyperspace.CustomEventsParser.GetInstance() end)
 if not parserOK or not MODULAR.hasMethod(parser,"LoadEvent") or not Hyperspace.App.world then return false end
 local function restore()
  -- Restore only missing physical pieces, never manufacture a reward.
  local now=snapshot(ship)
  if not now then diagnostic("Gatling rollback: inventory unreadable");return end
  for i,id in ipairs(ids) do
   for _,loc in ipairs(i==3 and {"cargo"} or {"weapon","cargo"}) do
    local missing=(located(initial,loc)[id] or 0)-(located(now,loc)[id] or 0)
    for _=1,math.max(0,missing) do
     local before=now
     local ok=pcall(function()
      if i==3 then initial.equip:AddToCargo(id)
      else initial.equip:AddWeapon(bps[id],true,loc=="cargo") end
     end)
     now=snapshot(ship)
     if not now or not ok or (located(now,loc)[id] or 0)~=(located(before,loc)[id] or 0)+1 then
      diagnostic("Gatling rollback incomplete: "..id.." ("..loc..")");return
     end
    end
   end
  end
  local n=MODULAR.gatlingAug(ship,part)
  if n~=nil then
   for _=1,math.max(0,aug-n) do
    pcall(function() ship:AddAugmentation(part) end)
   end
  end
  local n2=MODULAR.gatlingAug(ship,part)
  now=snapshot(ship)
  local restored=now and n2==aug and equal(initial.counts,now.counts)
      and equal(initial.weapons,now.weapons) and equal(initial.cargo,now.cargo)
      and equal(initial.droneCounts,now.droneCounts)
  diagnostic(restored and "Gatling assembly cancelled; pieces restored" or "Gatling rollback incomplete: "..part)
 end
 local now=initial
 for i,id in ipairs(ids) do
  local prior=now
  local priorAug=MODULAR.gatlingAug(ship,part)
  if priorAug==nil then restore();return false end
  local loc=i==3 and (priorAug>0 and "aug" or "cargo") or ((prior.weapons[id] or 0)>0 and "weapon" or "cargo")
  local expected=copy(prior.counts)
  if loc~="aug" then bump(expected,id,-1) end
  local ok=pcall(function() ship:RemoveItem(id,loc=="cargo") end)
  now=snapshot(ship)
  local afterAug=MODULAR.gatlingAug(ship,part)
  if not ok or not now or not equal(expected,now.counts) or afterAug~=priorAug-(loc=="aug" and 1 or 0)
      or (loc~="aug" and (located(now,loc)[id] or 0)~=(located(prior,loc)[id] or 0)-1) then
   restore();return false
  end
 end
 -- Native naming/achievement/reward, including MV's custom-name script.
 -- The return scope also prevents any add-on's storage continuation.
 local attempted,success=MORPH.chat.dispatchExternal(ship,"OUI_GATLING_NAME")
 if not attempted then restore();return false end
 if not success then
  local after=snapshot(ship)
  local g=Hyperspace.App.gui
  -- Only roll back an evidently effect-free error; never duplicate a
  -- reward or interrupt a partially delivered native naming event.
  if not g.event_pause and not g.choiceBoxOpen and after and equal(now.counts,after.counts)
      and equal(now.weapons,after.weapons) and equal(now.cargo,after.cargo)
      and MODULAR.gatlingAug(ship,part)==aug-((initial.cargo[part] or 0)==(now.cargo[part] or 0) and 1 or 0) then
   restore()
  else diagnostic("Gatling naming dispatch uncertain; not replaying or refunding") end
  return false
 end
 diagnostic("Gatling assembly: three pieces consumed; native naming dispatched")
 return true
end
function MODULAR.tick(ship)
 if MODULAR.gatlingQueued then
  local g=Hyperspace.App.gui
  if consumedLeft and Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP then return end
  if sessionOpen and not MODULAR.isTab(currentTab) then MODULAR.gatlingQueued=nil;return end
  if g.choiceBoxOpen or g.event_pause or closeRequested then return end
  if not MORPH.chat.externalReady(ship) then
   if not ship or ship.bJumping or g.dangerLocation then MODULAR.gatlingQueued=nil end
   return
  end
  -- Do not mix a native modal with an uncommitted weapon inventory change.
  if pending or pendingCannon or next(records) or cannonSelection then
   MODULAR.gatlingQueued=nil;diagnostic("Gatling assembly cancelled: finish other weapon selections first");return
  end
  local q=MODULAR.gatlingQueued;MODULAR.gatlingQueued=nil
  local ok,result=pcall(MODULAR.gatlingBuild,ship,q.part)
  if not ok or not result then diagnostic("Gatling assembly unavailable: "..tostring(result)) end
  return
 end
 if not pending and not pendingCannon then return end
 local gui=Hyperspace.App.gui
 if sessionOpen or gui.menu_pause or gui.event_pause or gui.choiceBoxOpen then return end
 if pending then
  local plans=pending; pending=nil
  local count=0; for _ in pairs(plans) do count=count+1 end
  diagnostic("Weapon Interactions committing "..count.." selection(s)")
  local ok,success,err=pcall(applyBatch,ship,plans)
  diagnostic(ok and success and "Weapon Interactions configuration committed" or "Weapon Interactions configuration cancelled: "..tostring(ok and err or success))
  if not (ok and success) then pendingCannon=nil end
  return
 end
 local selection=pendingCannon; pendingCannon=nil
 local state=snapshot(ship)
 local source=state and find(state.rows,selection.key)
 if not safe(ship) or not source or not MODULAR.cannonActionAllowed(ship,source.v,selection.action) then
  diagnostic("Clone Cannon configuration cancelled: source, crew or safe beacon unavailable")
  return
 end
 -- Dispatch the exact native-effect bridge, not the generic storage menu.
 local event
 if source.v.id=="CLONE_CANNON" then
  local req=MODULAR.cannonEligible(ship,MODULAR.cannonById[selection.action])
  if not req then return end
  event="OUI_CANNON_LOAD_"..req
 else event="OUI_CANNON_UNLOAD_"..source.v.id end
 MORPH.chat.dispatchExternal(ship,event)
 diagnostic("Clone Cannon action dispatched: "..event)
end
end


-- EQUIPMENT: RESOURCE CRATES. Attach to the engine's visible augment list.
-- Native boxes are not exposed. Do not guess cargo positions or reordered slots.
local CRATE={}
do
local items={
 {id="CRATE_SCRAP",resource="scrap",min=30,max=45},
 {id="CRATE_SCRAP_HUGE",resource="scrap",min=175,max=175},
 {id="CRATE_FUEL",resource="fuel",min=5,max=10},
 {id="CRATE_MISSILES",resource="missiles",min=5,max=10},
 {id="CRATE_DRONES",resource="drones",min=5,max=10},
 {id="PANDORA_BOX",label="PANDORA",event="STORAGE_CHECK_AUG_PANDORA",risk=true},
 {id="PANDORA_BOX_ANCIENT",label="ANCIENT PANDORA",event="STORAGE_CHECK_AUG_PANDORA_ANCIENT",risk=true},
}
local shown,queued,pressed,hovered={},nil,false,nil
local locked={}
local dragLocked,dragStart=false,nil
local function installedCount(ship,item)
 local installed=rawAugCount(item.id)
 if installed==nil then
  local ok,n=pcall(function() return countInVector(ship:GetAugmentationList(),item.id) end)
  if not ok then return nil end
  installed=n
 end
 return installed
end
local function cargoCount(item)
 local ok,n=pcall(function() return countInVector(Hyperspace.App.gui.equipScreen:GetCargoHold(),item.id) end)
 return ok and n or nil
end
local function count(ship,item)
 return (installedCount(ship,item) or 0)+(cargoCount(item) or 0)
end
local function permitted(ship,item)
 local gui=Hyperspace.App.gui
 if not ship or ship.bJumping or gui.dangerLocation or gui.event_pause or gui.choiceBoxOpen then return false end
 if (installedCount(ship,item) or 0)<=0 then return false end
 if item.risk then
  local ok,n=pcall(function() return ship:HasEquipment("LIST_CHECK_ANY_CREW",true) end)
  if not ok or type(n)~="number" or n<=0 then return false end
 end
 return true
end
local function entries(ship)
 local out={}
 if dragLocked or dragStart then return out end
 local ok,slots=pcall(function()
  local v=ship:GetAugmentationList()
  local list={}
  for i=0,v:size()-1 do
   local id=v[i]
   if type(id)~="string" then return nil end
   if id:sub(1,7)~="HIDDEN " then list[#list+1]=id end
  end
  return list
 end)
 if not ok or not slots or #slots>3 then return out end
 for i,id in ipairs(slots) do
  for _,item in ipairs(items) do
   if item.id==id then
    local n=count(ship,item)
    local installed=rawAugCount(id)
    local visible=0
    for _,v in ipairs(slots) do if v==id then visible=visible+1 end end
    -- Avoid an ambiguous mapping if a port returns a partial list.
    if installed~=nil and visible~=installed then return {} end
    if locked[id] and n<locked[id] then locked[id]=nil end
    out[#out+1]={item=item,n=n,area={x=839,y=385+(i-1)*60,w=45,h=23}}
   end
  end
 end
 return out
end
function CRATE.draw(ship,mouse)
 shown={}
 if not ship or MORPH.chat.nativeModal() then return end
 local g=Hyperspace.App.gui
 if g.choiceBoxOpen or g.event_pause then return end
 local cards=entries(ship)
 if #cards==0 then hovered=nil; return end
 local gl=Graphics.CSurface
 gl.GL_PushMatrix()
 gl.GL_Translate(LOCALE_LAYOUT.x,LOCALE_LAYOUT.y,0)
 local ok,err=pcall(function()
  local p=palette()
  local hover
  for _,c in ipairs(cards) do
   local item,a=c.item,c.area
   local enabled=permitted(ship,item) and not locked[item.id] and not queued
   local over=inside(mouse.x,mouse.y,a)
   skinButton(a,enabled,over,p.edge,p.panel,queued and queued.item.id==item.id)
   center(FONT_BOLD_COMPACT,a.x+a.w/2,a.y+5,"OPEN",item.risk and p.red or p.white)
   if over then hover=item.id end
   shown[#shown+1]=c
  end
  if hover and hover~=hovered then playNativeSound(SOUND_HOVER) end
  hovered=hover
 end)
 gl.GL_PopMatrix()
 if not ok then shown={}; diagnostic("Crate controls unavailable: "..tostring(err)) end
end
function CRATE.clearFrame() shown={}; hovered=nil end
function CRATE.nativePress(x,y)
 -- A native drag in either augment or cargo region may reorder slots
 -- without changing ShipInfo. Until next menu session, hide the overlay.
 if x>=333 and x<=916 and y>=375 and y<=563 then
  if Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP then dragStart={x=x,y=y}
  else dragLocked=true end
  CRATE.clearFrame()
 end
end
function CRATE.click(ship,x,y,isRefund)
 local gui=Hyperspace.App.gui
 if gui.choiceBoxOpen or gui.event_pause then shown={};return false end
 for _,c in ipairs(shown) do
  if inside(x,y,c.area) then
   if isRefund then return true end
   pressed=true
   -- Re-read every card: no action against a stale/reordered button.
   local live
   for _,v in ipairs(entries(ship)) do
    if v.item.id==c.item.id and v.area.y==c.area.y then live=v;break end
   end
   if live and not queued and not locked[live.item.id] and permitted(ship,live.item) then
    queued={item=live.item,openedInMenu=true}
    playNativeSound(SOUND_SELECT)
   else playNativeSound(SOUND_FAIL) end
   return true
  end
 end
 return false
end
function CRATE.release()
 local was=pressed; pressed=false
 if dragStart then
  local m=LOCALE_LAYOUT.mouse()
  if math.abs(m.x-dragStart.x)+math.abs(m.y-dragStart.y)>8 then dragLocked=true end
  dragStart=nil
 end
 return was
end
function CRATE.close(accept)
 CRATE.clearFrame(); pressed=false; dragLocked=false; dragStart=nil
 if not accept then queued=nil;locked={} end
end
local function resourceCount(ship,kind)
 local ok,n=pcall(function()
  if kind=="scrap" then return ship.currentScrap end
  if kind=="fuel" then return ship.fuel_count end
  if kind=="missiles" then return ship:GetMissileCount() end
  if kind=="drones" then return ship:GetDroneCount() end
 end)
 return ok and type(n)=="number" and n or nil
end
local function rewardReady(ship,kind)
 local ok,available=pcall(function()
  if kind=="scrap" then return type(ship.ModifyScrapCount)=="function" end
  if kind=="missiles" then return type(ship.ModifyMissileCount)=="function" end
  if kind=="drones" then return type(ship.ModifyDroneCount)=="function" end
  return kind=="fuel" and type(ship.fuel_count)=="number"
 end)
 return ok and available
end
local function openResource(ship,item)
 local n,c,before=installedCount(ship,item),cargoCount(item),resourceCount(ship,item.resource)
 if not n or n<1 or c==nil or before==nil or not rewardReady(ship,item.resource) then return false end
 local okAPI,api=pcall(function() return type(ship.RemoveItem)=="function" and type(ship.AddAugmentation)=="function" end)
 if not okAPI or not api then return false end
 local function restore()
  local current=installedCount(ship,item)
  if current==nil or cargoCount(item)~=c then
   diagnostic("Crate rollback uncertain: "..item.id);return
  end
  for _=1,math.max(0,n-current) do
   local ok=pcall(function() ship:AddAugmentation(item.id) end)
   if not ok then break end
  end
  diagnostic(installedCount(ship,item)==n and "Crate restored: "..item.id or "Crate rollback incomplete: "..item.id)
 end
 -- Same native inventory removal routine used by successful Gatling assembly;
 -- installed-only so the button cannot consume a cargo duplicate.
 local ok=pcall(function() ship:RemoveItem(item.id,false) end)
 local after=installedCount(ship,item)
 if not ok or after~=n-1 or cargoCount(item)~=c then
  if after and after<n and cargoCount(item)==c then restore() end
  diagnostic("Crate consumption not verified: "..item.id);return false
 end
 local amount=math.random(item.min,item.max)
 local granted=pcall(function()
  if item.resource=="scrap" then ship:ModifyScrapCount(amount,false)
  elseif item.resource=="fuel" then ship.fuel_count=ship.fuel_count+amount
  elseif item.resource=="missiles" then ship:ModifyMissileCount(amount)
  elseif item.resource=="drones" then ship:ModifyDroneCount(amount) end
 end)
 local actual=resourceCount(ship,item.resource)
 if actual==before then
  restore()
  diagnostic("Crate reward not applied: "..item.id);return false
 end
 -- No retries or refunds following an ambiguous/partial reward; this
 -- prevents the same crate issuing its contents more than once.
 if not granted or not actual or actual~=before+amount then
  diagnostic("Crate reward result differs from requested: "..item.id);return false
 end
 diagnostic("Crate opened: "..item.id.." +"..amount.." "..item.resource)
 return true
end
function CRATE.tick(ship)
 if ship and next(locked) then
  for _,item in ipairs(items) do
   if locked[item.id] and count(ship,item)<locked[item.id] then locked[item.id]=nil end
  end
 end
 if not queued then return false end
 if pressed and Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP then return false end
 local gui=Hyperspace.App.gui
 if gui.event_pause or gui.choiceBoxOpen then return false end
 local r=queued
 if not permitted(ship,r.item) then queued=nil; return false end
 if gui.menu_pause or sessionOpen then
  if closeRequested or not gui.menu_pause then return false end
  if not sessionOpen or not MODULAR.isTab(currentTab) then queued=nil;return false end
  -- If the port cannot present a native modal, keep the selection until
  -- real ACCEPT; do not force a menu close or reload an event.
  if r.item.risk and not MORPH.chat.externalModalAvailable() then return false end
 end
 if not r.item.risk then
  local before=count(ship,r.item)
  queued=nil
  locked[r.item.id]=before
  local ok,success=pcall(openResource,ship,r.item)
  if not ok or not success then playNativeSound(SOUND_FAIL) end
  return true
 end
 -- Pandora is not a fixed resource reward. Keep its native consequence
 -- choices and the modal-return mechanism unchanged.
 if not MORPH.chat.externalReady(ship) then return false end
 queued=nil
 MORPH.chat.dispatchExternal(ship,r.item.event)
 return true
end
end

-- ANCIENT ACTIVATOR (MV 5.5.1 / HS 1.23.2)
-- customTabs is static in this build. Render a conditional seventh tab
-- using the same native TabbedWindow matrix as the registered tabs.
-- All artwork is loaded from the installed game or this addon's own skin.
local AETHER={}
do
local KEY="ANCIENT_ACTIVATOR"
local COST=5
local EVENT="OUI_AENWITHE_AWAKEN"
local WINDOW={x=326,y=82,w=601,h=478}
-- HS 1.23.2 starts custom tabs at relative x=240, step=77, y=-7.
-- v1.2.2: shift the complete Ancient tab one pixel right (+13 to +14).
-- Move icon, inactive/hover/selected art and hitbox together.
-- The pre-render matrix already includes the native -7 vertical offset.
local TAB_Y=WINDOW.y
local TAB_X=WINDOW.x+240+3*77+14
local TAB_ICON={x=TAB_X-10,y=TAB_Y,w=127,h=48}
local TAB_HIT={x=TAB_X+25,y=TAB_Y,w=75,h=38}
local USE={x=683,y=417,w=146,h=40}
-- ACCEPT belongs entirely to TabbedWindow, just as on Mission Report.
-- This hitbox only allows the native input to pass through our virtual tab.
local ACCEPT_HIT={x=751,y=550,w=165,h=53}
-- The native green/blue windows have the same 601x478 canvas.
-- Preserve the native flange above the button, not just the button face.
-- The connector extends 12 px into the bottom edge of the window. A
-- clip starting at y=560 cuts it off and leaves ACCEPT detached.
-- Expose only the native footer corner, not any of the underlying page.
local ACCEPT_CLIP={x=724,y=WINDOW.y+WINDOW.h-12,w=203,h=64}
local STENCIL_SET,STENCIL_USE,STENCIL_BIT=1,2,0x40
local stencilPushed,stencilWarning=false,false
local activeDrawnInPre=false
local DURATION=3.0
local CONTENT={x=326,y=121,w=601,h=439}
local active,baseTab=false,nil
local animation,activationQueued=nil,false
local tabVisible=false
local spriteFailed=false
local useHovered,tabHovered=false,false
local function equipment(ship,id)
    local ok,n=pcall(function() return ship:HasEquipment(id,true) end)
    return ok and type(n)=="number" and n or nil
end
local function inNexus(ship)
    local req=equipment(ship,"NEXUS_ACTIVATOR")
    local ok,sector=pcall(function() return Hyperspace.App.world.starMap.currentSector.description.type end)
    if ok and (sector=="SECRET_SYLVAN" or sector=="SECRET_HER") then return true end
    return req==nil and not ok or (req and req>0) or false
end
local function available(ship)
    if not ship then return false end
    local n=equipment(ship,KEY)
    if not n or n<=0 then return false end
    local hidden=rawAugCount("HIDDEN "..KEY)
    if hidden~=nil and hidden<=0 then return false end
    return not inNexus(ship)
end
local function allowed(ship)
    if not available(ship) then return false,"ANCIENT ACTIVATOR REQUIRED" end
    local gui=Hyperspace.App.gui
    if ship.bJumping or gui.dangerLocation or gui.event_pause or gui.choiceBoxOpen then
        return false,"REQUIRES A SAFE BEACON"
    end
    if type(ship.fuel_count)~="number" or ship.fuel_count<COST then return false,"NOT ENOUGH FUEL" end
    local ok,parser=pcall(function() return Hyperspace.CustomEventsParser.GetInstance() end)
    if not ok or not parser then return false,"NATIVE EVENT UNAVAILABLE" end
    return true
end
local function image(path,a)
    local primitive=nativeIcon(path,a.w,a.h)
    if not primitive then return false end
    Graphics.CSurface.GL_SetColor(color(1,1,1))
    renderIcon(primitive,a.x,a.y)
    return true
end
local function drawTab(selected,mouse)
    local p="upgradeUI/Equipment/tabButtons/"
    -- All three user-supplied states use the same 127x48 canvas.
    -- The active tab stays white; hover highlights the inactive tab.
    local hover=not selected and mouse and inside(mouse.x,mouse.y,TAB_HIT)
    local path=selected and "select_button_small.png" or (hover and "tab_small_selected.png" or "tab_small_off.png")
    if not image(p..path,TAB_ICON) then
        -- Compatibility fallback if the hover asset was not installed.
        if not image(p.."tab_small_off.png",TAB_ICON) and not image(p.."select_button_small.png",TAB_ICON) then
            frame(TAB_HIT,color(0.3,0.9,0.4),color(0.88,0.95,0.87))
        end
    end
    if not image(p.."icon_oui_aether.png",TAB_ICON) then
        center(FONT_TITLE,TAB_ICON.x+63,TAB_ICON.y+14,"!",color(0.08,0.35,0.13))
    end
end
local function drawStrip(mouse)
    -- Pixel-matched against both supplied 1:1 screenshots. The icon
    -- anchors already coincide: the native silhouettes use different
    -- widths from their icon canvases. Preserve each independently.
    local base="upgradeUI/Equipment/tabButtons/"
    local names={"upgrades","crew","equipment","oui_internal","oui_lab","oui_rep"}
    local offsets={0,82,163,240,317,403}
    local widths={109,127,123,123,123,123}
    for i,name in ipairs(names) do
        local x=WINDOW.x+offsets[i]
        local a={x=x,y=TAB_Y,w=i==1 and 109 or 127,h=48}
        local hit={x=x+25,y=TAB_Y,w=75,h=38}
        local hover=mouse and inside(mouse.x,mouse.y,hit)
        local state=hover and "select2" or "on"
        local art={x=x,y=TAB_Y,w=widths[i],h=48}
        if i==6 then
            -- Use the native end-tab silhouette mirrored toward the
            -- selected Ancient tab, not the generic left-tab arrow.
            -- The star's own anchor remains unchanged; hover uses the
            -- matching native end-tab state with identical geometry.
            art.x=WINDOW.x+394
            local tex=loadTexture(base.."right_end_"..state..".png")
            local ok,drawn=pcall(function()
                if not tex then return false end
                local white=color(1,1,1)
                Graphics.CSurface.GL_SetColor(white)
                return Graphics.CSurface.GL_BlitImagePartial(tex,art.x,art.y,art.w,art.h,
                    1,0,0,1,1,white,false)~=false
            end)
            if not ok or not drawn then image(base.."left_"..state..".png",art) end
        else
            image(base..(i==1 and "left_start_" or "left_")..state..".png",art)
        end
        image(base.."icon_"..name..".png",a)
    end
    drawTab(true,mouse)
end
local function drawClone(index,x,y,scale)
    -- User-selected strip: row 11 (1-indexed), columns 1..7, followed by
    -- the first default standing/down sprite from unique_wither_walk_down.
    -- MV's sheet declares 16 x 13 cells, 35x35 pixels each.
    index=math.max(0,math.min(7,index))
    local row,col=10,index
    if index==7 then row,col=12,0 end
    local tex=loadTexture("people/unique_wither_base.png")
    local side=35*scale
    local ok,drawn=pcall(function()
        if not tex then return false end
        local gl=Graphics.CSurface
        gl.GL_SetColor(color(1,1,1))
        return gl.GL_BlitImagePartial(tex,x-side/2,y-side/2,side,side,
            col/16,(col+1)/16,row/13,(row+1)/13,1,color(1,1,1),false)~=false
    end)
    if ok and drawn then return end
    -- Never substitute the unrelated death/clone strip on another port.
    if not spriteFailed then diagnostic("Aenwithe sprite sheet unavailable") end
    spriteFailed=true
    center(FONT_BOLD_COMPACT,x,y,"ANCIENT",color(0.65,0.95,0.65))
end
local function drawPanelBackground()
    if not image("onboard_ui/internal_window_aether.png",WINDOW) then
        frame(CONTENT,color(0.32,1,0.28),color(0.02,0.17,0.04))
    end
end
local function drawPanelContent(ship,transition,elapsed)
    local p=palette()
    center(FONT_TITLE,626,135,"ANCIENT ACTIVATOR",color(0.07,0.24,0.08))
    local capsule={x=360,y=174,w=244,h=342}
    local details={x=615,y=174,w=278,h=342}
    -- The same Aether nine-slice skin frames the sprite and description.
    skinButton(capsule,true,false,p.green,p.panel,false,true)
    skinButton(details,true,false,p.green,p.panel,false,true)
    local index=transition and math.min(7,math.floor(elapsed/(DURATION/8))) or 0
    drawClone(index,482,335,5)
    if not transition then center(FONT_BOLD_COMPACT,482,473,"HIBERNATING",p.green) end
    local lines=wrapBody("The Ancient Activator can awaken the Ancient in your cargo bay at an empty beacon.",248,FONT_BOLD_COMPACT)
    for i,line in ipairs(lines) do left(FONT_BOLD_COMPACT,630,210+(i-1)*21,line,p.white) end
    left(FONT_TITLE,630,340,"COST:",p.white)
    drawPrice({scrap=0,fuel=COST,missiles=0,drones=0},704,336,p.white)
    if not transition then
        local ok,reason=allowed(ship)
        local mouse=LOCALE_LAYOUT.mouse()
        local over=inside(mouse.x,mouse.y,USE)
        if over and not useHovered then playNativeSound(SOUND_HOVER) end
        useHovered=over
        skinButton(USE,ok,over,p.green,p.panel,false,true)
        center(FONT_TITLE,USE.x+USE.w/2,USE.y+12,"USE",ok and p.white or p.muted)
        if not ok then center(FONT_BOLD_COMPACT,754,480,reason,p.red) end
    end
end
local function drawPanel(ship,transition,elapsed)
    drawPanelBackground()
    drawPanelContent(ship,transition,elapsed)
end
function AETHER.active() return active end
function AETHER.animating() return animation~=nil end
-- Keep the engine's actual TabbedWindow::OnRender alive. A stencil
-- exposes only the native Accept footer instead of manufacturing a second
-- button. The same engine-owned art, font, localization and hover are
-- therefore used here as on Mission Report.
local function warnStencil(err)
    if not stencilWarning then
        diagnostic("Ancient Activator native footer clipping unavailable: "..tostring(err))
        stencilWarning=true
    end
end
local function releaseStencil()
    if not stencilPushed then return end
    stencilPushed=false
    local gl=Graphics.CSurface
    -- Clear only our scratch bit, then restore the previous stencil mode.
    -- The large rectangle also covers the translated pre-render origin.
    local ok,err=pcall(function()
        gl.GL_SetStencilMode(STENCIL_SET,0,STENCIL_BIT)
        rect(-1280,-720,3840,2160,color(1,1,1))
    end)
    local popped,popErr=pcall(gl.GL_PopStencilMode)
    if not ok then warnStencil(err) end
    if not popped then warnStencil(popErr) end
    gl.GL_SetColor(color(1,1,1))
end
local function beginNativeFooter()
    local gl=Graphics.CSurface
    local ok,err=pcall(function()
        gl.GL_PushStencilMode()
        stencilPushed=true
        gl.GL_SetStencilMode(STENCIL_SET,0,STENCIL_BIT)
        rect(-1280,-720,3840,2160,color(1,1,1))
        gl.GL_SetStencilMode(STENCIL_SET,STENCIL_BIT,STENCIL_BIT)
        rect(ACCEPT_CLIP.x,ACCEPT_CLIP.y,ACCEPT_CLIP.w,ACCEPT_CLIP.h,color(1,1,1))
        gl.GL_SetStencilMode(STENCIL_USE,STENCIL_BIT,STENCIL_BIT)
    end)
    if not ok then
        releaseStencil()
        warnStencil(err)
    end
    return ok
end
local function drawActiveShell()
    drawPanelBackground()
    drawStrip(LOCALE_LAYOUT.mouse())
    REPORT.drawTabBadge(0,true)
end
function AETHER.preRender(ship,tab)
    activeDrawnInPre=false
    tabVisible=available(ship)
    if not tabVisible then active,baseTab,useHovered,tabHovered=false,nil,false,false; return end
    if active and baseTab~=tab then active,baseTab,useHovered=false,nil,false end
    local mouse=LOCALE_LAYOUT.mouse()
    local over=inside(mouse.x,mouse.y,TAB_HIT)
    if over and not tabHovered then playNativeSound(SOUND_HOVER) end
    tabHovered=over
    local gl=Graphics.CSurface
    gl.GL_PushMatrix()
    -- Pre-render is relative to the actual native background origin.
    gl.GL_Translate(-WINDOW.x,-WINDOW.y,0)
    local ok,err=pcall(function()
        if active then
            -- Unlike absolute post-render coordinates, this matrix is the
            -- engine's real origin, the same for all tabs and locales.
            -- Draw the green window and strip here before exposing the
            -- native footer. Keep the content in the usual post-render
            -- coordinates so its titles, prices and hitboxes do not shift.
            drawActiveShell()
            activeDrawnInPre=beginNativeFooter()
        else
            -- The seventh tab is BEHIND the native tab strip. Native art
            -- covers the shared slope instead of our tab covering it.
            drawTab(false,mouse)
        end
    end)
    gl.GL_PopMatrix()
    gl.GL_SetColor(color(1,1,1))
    if not ok then
        releaseStencil()
        diagnostic("Ancient Activator render failed: "..tostring(err))
        active,baseTab=false,nil
    end
    -- Never PREEMPT the native renderer here: doing so removes ACCEPT.
end
function AETHER.finishNativeRender()
    releaseStencil()
end
function AETHER.drawActive(ship)
    pcall(function() Hyperspace.Mouse.tooltip=""; Hyperspace.Mouse.tooltipTitle="" end)
    local gl=Graphics.CSurface
    -- Only a port without the stencil API needs the old shell overlay
    -- fallback. On the recorded desktop menu the native origin was one
    -- pixel left and four up from the nominal logical origin.
    if not activeDrawnInPre then
        local dx,dy=0,0
        if LOCALE_LAYOUT.profile=="desktop" then dx,dy=-1,-4 end
        gl.GL_PushMatrix()
        gl.GL_Translate(LOCALE_LAYOUT.x+dx,LOCALE_LAYOUT.y+dy,0)
        local ok,err=pcall(drawActiveShell)
        gl.GL_PopMatrix()
        if not ok then diagnostic("Ancient Activator shell failed: "..tostring(err)) end
    end
    -- Like Mission Report, render its content in absolute logical space.
    -- The USE hitbox and all other content keep their v0.9.6 coordinates.
    gl.GL_PushMatrix()
    gl.GL_Translate(LOCALE_LAYOUT.x,LOCALE_LAYOUT.y,0)
    local ok,err=pcall(drawPanelContent,ship,animation~=nil,animation and animation.elapsed or 0)
    gl.GL_PopMatrix()
    gl.GL_SetColor(color(1,1,1))
    if not ok then
        diagnostic("Ancient Activator render failed: "..tostring(err))
        active,baseTab=false,nil
    end
end
local function endAnimation()
    local previous=animation
    animation=nil
    if previous and previous.pauseChanged then
        pcall(function() Hyperspace.App.gui.bPaused=previous.oldPause end)
    end
end
local function beginAnimation()
    animation={elapsed=0}
    local ok,old=pcall(function() return Hyperspace.App.gui.bPaused end)
    if ok and type(old)=="boolean" then
        animation.oldPause=old
        animation.pauseChanged=pcall(function() Hyperspace.App.gui.bPaused=true end)
    end
end
function AETHER.click(ship,tab,x,y,isRefund)
    if animation then
        -- USE confirms the activation immediately. The only enabled native
        -- action during playback is ACCEPT, which safely closes the menu.
        if active and not isRefund and inside(x,y,ACCEPT_HIT) then return Defines.Chain.CONTINUE end
        return Defines.Chain.PREEMPT
    end
    if activationQueued then return Defines.Chain.PREEMPT end
    if not tabVisible or not available(ship) then
        active,baseTab=false,nil
        return nil
    end
    if inside(x,y,TAB_HIT) then
        if not isRefund then active,baseTab,useHovered=true,tab,false end
        return Defines.Chain.PREEMPT
    end
    if not active then return nil end
    if inside(x,y,USE) then
        if not isRefund then
            if allowed(ship) then useHovered=false; beginAnimation(); playNativeSound(SOUND_BUY)
            else playNativeSound(SOUND_FAIL) end
        end
        return Defines.Chain.PREEMPT
    end
    if inside(x,y,ACCEPT_HIT) then
        return isRefund and Defines.Chain.PREEMPT or Defines.Chain.CONTINUE
    end
    if y>=TAB_Y and y<TAB_Y+40 and x<TAB_HIT.x then
        if not isRefund then active,baseTab,useHovered=false,nil,false end
        return Defines.Chain.CONTINUE
    end
    return Defines.Chain.PREEMPT
end
function AETHER.guiMove(rawX,rawY)
    if not active then
        return animation and Defines.Chain.PREEMPT or Defines.Chain.CONTINUE
    end
    local m=LOCALE_LAYOUT.mouse()
    if type(rawX)=="number" and type(rawY)=="number" then
        m={x=rawX-LOCALE_LAYOUT.x,y=rawY-LOCALE_LAYOUT.y}
    end
    if inside(m.x,m.y,ACCEPT_HIT) then return Defines.Chain.CONTINUE end
    if not animation and m.y>=TAB_Y and m.y<TAB_Y+40
        and m.x>=WINDOW.x and m.x<TAB_HIT.x then
        return Defines.Chain.CONTINUE
    end
    -- Prevent hidden systems, crew and equipment from updating their
    -- hover state or playing their sounds underneath the virtual panel.
    return Defines.Chain.PREEMPT
end
function AETHER.release()
    local m=LOCALE_LAYOUT.mouse()
    if animation then
        if active and inside(m.x,m.y,ACCEPT_HIT) then return Defines.Chain.CONTINUE end
        return Defines.Chain.PREEMPT
    end
    if active then
        if not inside(m.x,m.y,ACCEPT_HIT) and not (m.y>=TAB_Y and m.y<TAB_Y+40 and m.x<TAB_HIT.x) then
            return Defines.Chain.PREEMPT
        end
    end
    return Defines.Chain.CONTINUE
end
function AETHER.close(accept,ship)
    active,baseTab,tabVisible,useHovered,tabHovered=false,nil,false,false,false
    if not accept then endAnimation(); activationQueued=false end
    -- USE has already confirmed the choice. Keep playing any remaining
    -- frames after the real native menu closes. HS 1.23.2 does not expose
    -- the enclosing TabbedWindow or its Close method to Lua.
end
function AETHER.reset()
    endAnimation()
    active,baseTab,tabVisible,useHovered,tabHovered=false,nil,false,false,false
    activationQueued=false
    spriteFailed=false
end
function AETHER.drawTransition(ship)
    if not animation or sessionOpen or Hyperspace.App.gui.menu_pause then return end
    local gl=Graphics.CSurface
    rect(0,0,1280,720,color(0,0,0,0.70))
    gl.GL_PushMatrix()
    gl.GL_Translate(LOCALE_LAYOUT.x,LOCALE_LAYOUT.y,0)
    local ok,err=pcall(function()
        drawPanel(ship,true,animation.elapsed)
        drawStrip()
    end)
    gl.GL_PopMatrix()
    gl.GL_SetColor(color(1,1,1))
    if not ok then diagnostic("Aenwithe draw failed: "..tostring(err)) end
end
function AETHER.tick(ship)
    local gui=Hyperspace.App.gui
    if animation then
        if not ship or not allowed(ship) then
            endAnimation()
            diagnostic("Ancient activation cancelled: quest or resources changed")
            return false
        end
        local ok,fps=pcall(function() return Hyperspace.FPS.NumFrames end)
        local dt=ok and type(fps)=="number" and fps>0 and math.min(0.05,math.max(1/120,1/fps)) or 1/60
        animation.elapsed=math.min(DURATION,animation.elapsed+dt)
        if animation.elapsed<DURATION or gui.menu_pause or sessionOpen then return true end
        endAnimation()
        activationQueued=true
    end
    if not activationQueued then return false end
    -- Wait for confirmed Lab/Morph work and the native ship menu to finish.
    -- The final dialogue is never opened over another native dialogue.
    if LAB.busy() or MORPH.busy() or MODULAR.busy() or sessionOpen or gui.menu_pause or gui.event_pause or gui.choiceBoxOpen then return false end
    activationQueued=false
    if not allowed(ship) then diagnostic("Ancient activation cancelled: requirements changed"); return false end
    -- Original MV quest bridge owns the 5-fuel cost and activation event.
    local success,err=pcall(function()
        Hyperspace.CustomEventsParser.GetInstance():LoadEvent(Hyperspace.App.world,EVENT,false,-1)
    end)
    diagnostic(success and "Aenwithe awakening dispatched" or ("Aenwithe awakening failed: "..tostring(err)))
    return true
end
end


-- Lifecycle: CONFIRM also fires when changing tabs.
-- Do NOT clear the journal immediately. Rendering any new tab confirms
-- that the menu is still open. If no tab rendered before the cursor layer
-- and closing was requested, finish the session. Ordinary paid augments
-- are already installed, so confirmation ends their refund window;
-- reserved native upgrades, conversions and lab research commit on close.
local function finishSession(accept)
    local hadChanges=next(journal)~=nil or removedArm~=nil
    AETHER.close(accept,Hyperspace.ships.player)
    MORPH.chat.close(accept)
    CRATE.close(accept)
    if accept then
        local ship=Hyperspace.ships.player
        commitNativeUpgrades(ship)
        commitExternalConversions(ship)
        commitAetherAchievement(ship)
        LAB.commit(ship)
        MORPH.close(true)
        MODULAR.close(true)
    else
        LAB.reset()
        MORPH.close(false)
        MODULAR.close(false)
    end
    journal={}
    renderedConversionButtons={}
    REPORT.clearFrame()
    removedArm=nil
    currentTab=nil
    UNDO.area=nil
    UNDO.mobileUndoSource=nil
    sessionOpen=false
    closeRequested=false
    tabRendered=false
    closeTicks=0
    lastHoverKey=nil
    if hadChanges then diagnostic("Menu closed: purchases committed") end
end
local function reset()
    finishSession()
    LOCALE_LAYOUT.profile=nil
    LOCALE_LAYOUT.logged=nil
    UNDO.geometry=nil
    MORPH.resetNative()
    AETHER.reset()
    REPORT.reset()
    LAB.recover(Hyperspace.ships.player)
    MORPH.recover(Hyperspace.ships.player)
    selectedCategory="tech"
    categoryOffset=0
    recoverNativeReservations(Hyperspace.ships.player)
end
script.on_init(reset)
script.on_load(reset)
script.on_internal_event(Defines.InternalEvents.TABBED_WINDOW_CONFIRM,
    function(tab)
        currentTab=nil
        UNDO.area=nil
        UNDO.mobileUndoSource=nil
        REPORT.clearFrame()
        MORPH.clearFrame()
        MORPH.chat.clear()
        MODULAR.clearFrame()
        CRATE.clearFrame()
        lastHoverKey=nil
        if sessionOpen then
            closeRequested=true
            closeTicks=0
        end
        return Defines.Chain.CONTINUE
    end)
-- Each tab has its own Undo, with exactly one sound response.
function UNDO.perform(ship,tab,source)
    -- A touch port can forward the same tap through both the mouse hook
    -- and its native tab event. Consume that pair once per drawn frame.
    if LOCALE_LAYOUT.useNativeUndo then
        if UNDO.mobileUndoSource and UNDO.mobileUndoSource~=source then
            UNDO.mobileUndoSource=nil
            return
        end
        UNDO.mobileUndoSource=source
    end
    local success
    if tab==TAB_INTERNAL then success=undoAll(ship)
    elseif tab==TAB_LAB then success=LAB.undo(ship)
    else return end
    playNativeSound(success and SOUND_UNDO or SOUND_FAIL)
end
-- Retain the event listener for compatibility with older tab definitions.
-- The matching XML disables the desktop fixed-width Undo. The mobile
-- binary may still draw its built-in Undo; that native visual uses our
-- translated hitbox. The event remains a fallback for native dispatch.
script.on_internal_event(Defines.InternalEvents.TABBED_WINDOW_UNDO,
    function(tab)
        if (tab==TAB_INTERNAL or tab==TAB_LAB) and currentTab==tab
            and sessionOpen and not AETHER.active() and Hyperspace.ships.player then
            UNDO.perform(Hyperspace.ships.player,tab,"native")
        end
        return Defines.Chain.CONTINUE
    end)
script.on_render_event(Defines.RenderEvents.TABBED_WINDOW,
    function(tab)
        if MORPH.chat.hideMenu() then
            tabRendered=true
            closeRequested=false
            return Defines.Chain.PREEMPT
        end
        LOCALE_LAYOUT.refresh()
        local ship=Hyperspace.ships.player
        AETHER.preRender(ship,tab)
        -- Native Crew/Equipment, tooltips, ConfirmWindow and their
        -- controls must draw AFTER both docks. Do not draw again in post.
        if ship and not AETHER.active() then
            if MORPH.isCrewTab(tab) then INTERACTION_DOCK.preRender(MORPH.draw,ship)
            elseif MODULAR.isTab(tab) then
                INTERACTION_DOCK.preRender(MODULAR.draw,ship)
            end
        end
    end,
    function(tab)
        AETHER.finishNativeRender()
        if MORPH.chat.hideMenu() then
            tabRendered=true
            closeRequested=false
            return
        end
        EXT.closed=true
        local ship=Hyperspace.ships.player
        if not ship then
            finishSession()
            return
        end
        recoverNativeReservations(ship)
        LAB.recover(ship)
        -- Vanilla tabs also keep the same menu session alive.
        sessionOpen=true
        closeRequested=false
        closeTicks=0
        tabRendered=true
        currentTab=nil
        UNDO.area=nil
        UNDO.mobileUndoSource=nil
        -- Refresh only when drawing; clicks use the same offset as the
        -- latest visible frame, even if the language has just changed.
        LOCALE_LAYOUT.refresh()
        REPORT.refresh()
        if AETHER.active() then
            AETHER.drawActive(ship)
            currentTab=tab
            MORPH.clearFrame()
            MORPH.chat.clear()
            MODULAR.clearFrame()
            CRATE.clearFrame()
            REPORT.clearFrame()
            lastHoverKey=nil
            return
        end
        REPORT.drawTabBadge()
        currentTab=tab
        if not MORPH.isCrewTab(tab) then MORPH.clearFrame(); MORPH.chat.clear() end
        if not MODULAR.isTab(tab) then MODULAR.clearFrame(); CRATE.clearFrame() end
        if not MORPH.isCrewTab(tab) and not MODULAR.isTab(tab) and tab~=TAB_INTERNAL and tab~=TAB_LAB and tab~=TAB_REPORT then
            lastHoverKey=nil
            Graphics.CSurface.GL_SetColor(color(1,1,1))
            return -- Native buttons/tabs retain their own sounds.
        end
        currentTab=tab
        local layoutKey=LOCALE_LAYOUT.profile..":"..tostring(LOCALE_LAYOUT.language)
        if LOCALE_LAYOUT.logged~=layoutKey then
            LOCALE_LAYOUT.logged=layoutKey
            diagnostic("Layout "..layoutKey.." ("..LOCALE_LAYOUT.reason.."), offset "
                ..LOCALE_LAYOUT.x..","..LOCALE_LAYOUT.y
                .."; native Undo="..tostring(LOCALE_LAYOUT.useNativeUndo))
        end
        if MORPH.isCrewTab(tab) or MODULAR.isTab(tab) then
            if MORPH.isCrewTab(tab) and not MORPH.chat.nativeModal() then MORPH.chat.draw(ship)
            elseif MODULAR.isTab(tab) then CRATE.draw(ship,LOCALE_LAYOUT.mouse()) end
            Graphics.CSurface.GL_SetColor(color(1,1,1))
            return
        end
        local mouse=LOCALE_LAYOUT.mouse()
        local draw=tab==TAB_INTERNAL and drawInternal or (tab==TAB_LAB and LAB.draw or REPORT.draw)
        if LOCALE_LAYOUT.x~=0 or LOCALE_LAYOUT.y~=0 then
            local gl=Graphics.CSurface
            gl.GL_PushMatrix()
            gl.GL_Translate(LOCALE_LAYOUT.x,LOCALE_LAYOUT.y,0)
            local ok,err=pcall(draw,ship,mouse)
            gl.GL_PopMatrix()
            if not ok then error(err,0) end
        else
            draw(ship,mouse)
        end
        Graphics.CSurface.GL_SetColor(color(1,1,1))
    end)

-- MOUSE_CONTROL renders after the game UI.
-- On a tab change, TABBED_WINDOW runs again before this layer,
-- clearing closeRequested without touching purchases.
script.on_render_event(Defines.RenderEvents.MOUSE_CONTROL,
    function()
        -- One missing render without a close event is not enough:
        -- the cursor may render more than once.
        if sessionOpen and closeRequested and not tabRendered then
            finishSession(true)
        end
        tabRendered=false
        MORPH.chat.frameEnd()
        AETHER.drawTransition(Hyperspace.ships.player)
    end,
    function() end)
-- Some vanilla/mobile closes do not dispatch TABBED_WINDOW_CONFIRM.
-- Two ticks without the native menu pause (and without a fresh tab render)
-- confirm the entire session even when no notification arrived.
script.on_internal_event(Defines.InternalEvents.ON_TICK,function()
    recoverNativeReservations(Hyperspace.ships.player)
    LAB.recover(Hyperspace.ships.player)
    MORPH.recover(Hyperspace.ships.player)
    MORPH.chat.update(Hyperspace.ships.player)
    if not AETHER.tick(Hyperspace.ships.player) then
        if LAB.busy() then LAB.tick(Hyperspace.ships.player)
        elseif MORPH.busy() then MORPH.tick(Hyperspace.ships.player)
        elseif MODULAR.busy() then MODULAR.tick(Hyperspace.ships.player)
        elseif not CRATE.tick(Hyperspace.ships.player) then MORPH.chat.tick(Hyperspace.ships.player) end
    end
    if not sessionOpen then return end
    if not Hyperspace.ships.player then finishSession(); return end
    if Hyperspace.App.gui.menu_pause==false then
        closeTicks=closeTicks+1
        if closeTicks>=2 then finishSession(true) end
    else
        closeTicks=0
    end
end)

-- Share one hit-test between both mouse buttons. Do not use raw callback
-- coordinates: hover and clicks share Hyperspace.Mouse.position's
-- logical coordinate space at every screen resolution.
local function handleMouseDown(isRefund)
    if MORPH.chat.nativeModal() then return Defines.Chain.CONTINUE end
    local ship=Hyperspace.ships.player
    if AETHER.animating() and not AETHER.active() then return Defines.Chain.PREEMPT end
    if not currentTab or not ship or not sessionOpen then
        return Defines.Chain.CONTINUE
    end
    local mouse=LOCALE_LAYOUT.mouse()
    local x,y=mouse.x,mouse.y
    local handled=AETHER.click(ship,currentTab,x,y,isRefund)
    if handled~=nil then return handled end
    if MORPH.isCrewTab(currentTab) then
        -- A second down means the previous drag ended even on touch
        -- ports which occasionally fail to forward the release callback.
        if not isRefund then MORPH.chat.cancelNativeDrag() end
        if MORPH.chat.click(ship,x,y,isRefund) then return Defines.Chain.PREEMPT end
        if not isRefund then MORPH.chat.beginNativeDrag(ship,x,y) end
        MORPH.click(ship,x,y,isRefund)
        -- The native Crew confirmation must get every press. Its private
        -- modal flag is not exposed; never swallow a native Yes/No.
        return Defines.Chain.CONTINUE
    end
    if MODULAR.isTab(currentTab) then
        if CRATE.click(ship,x,y,isRefund) then return Defines.Chain.PREEMPT end
        local result=MODULAR.click(ship,x,y,isRefund)
        if result==Defines.Chain.CONTINUE and not isRefund then CRATE.nativePress(x,y) end
        return result
    end
    if currentTab==TAB_REPORT then
        return REPORT.click(ship,x,y,isRefund)
    end
    if UNDO.area and inside(x,y,UNDO.area) then
        if not isRefund then UNDO.perform(ship,currentTab,"mouse") end
        return Defines.Chain.PREEMPT
    end
    if currentTab==TAB_LAB then
        return LAB.click(ship,x,y,isRefund)
    end
    if currentTab~=TAB_INTERNAL then return Defines.Chain.CONTINUE end

    local visible=visibleCategories(ship)
    clampOffset(visible)
    if inside(x,y,PREV_CATEGORY) then
        if not isRefund and changePage(visible,-1) then playNativeSound(SOUND_SELECT) end
        return Defines.Chain.PREEMPT
    elseif inside(x,y,NEXT_CATEGORY) then
        if not isRefund and changePage(visible,1) then playNativeSound(SOUND_SELECT) end
        return Defines.Chain.PREEMPT
    end
    for slot=1,CATEGORY_SLOTS do
        local cat=visible[categoryOffset+slot]
        if not cat then break end
        if inside(x,y,categoryArea(slot)) then
            if not isRefund then
                selectedCategory=cat.key
                playNativeSound(SOUND_SELECT)
            end
            return Defines.Chain.PREEMPT
        end
    end
    local active=findCategory(visible,selectedCategory)
    -- If a system vanishes between render and click, do not accidentally
    -- purchase a card in the replacement category.
    if not active or pageForCategory(visible,selectedCategory)~=categoryOffset then
        return Defines.Chain.CONTINUE
    end
    for i,u in ipairs(active.items) do
        if inside(x,y,cardArea(i)) then
            local success,sound
            local conversionHit=inside(x,y,conversionArea(cardArea(i))) and
                (renderedConversionButtons[u.id] or conversionButtonVisible(ship,u))
            if conversionHit then
                -- Even if the augment vanished since the last frame, do not
                -- accidentally treat the click as a paid purchase.
                if isRefund then success=refund(ship,u,true); sound=SOUND_UNDO
                else success=purchase(ship,u,true); sound=SOUND_BUY end
            elseif isRemovedArm(u) and inside(x,y,dismantleArea(cardArea(i))) then
                success=restoreArm(ship,u)
                sound=SOUND_UNDO
            elseif isRefund then
                if isRemovedArm(u) then success=restoreArm(ship,u)
                else success=refund(ship,u) end
                sound=SOUND_UNDO
            elseif u.kind=="arm" and installedLevel(ship,u)>0 and provisionalCount(u)==0
                and inside(x,y,dismantleArea(cardArea(i))) then
                success=dismantleArm(ship,u)
                sound=SOUND_UNDO
            else
                success=purchase(ship,u)
                sound=SOUND_BUY
            end
            -- Play the sound only after checking the transaction.
            -- Failures must never sound like successful purchases or refunds.
            playNativeSound(success and sound or SOUND_FAIL)
            -- Even a blocked purchase or refund must not activate native
            -- controls behind the card.
            return Defines.Chain.PREEMPT
        end
    end
    -- Clicks on the detail panel, tabs, ACCEPT, UNDO and the rest of
    -- the game keep their native behavior.
    return Defines.Chain.CONTINUE
end

script.on_internal_event(Defines.InternalEvents.ON_MOUSE_L_BUTTON_DOWN,
    function(rawX,rawY)
        return handleMouseDown(false)
    end)
script.on_internal_event(Defines.InternalEvents.ON_MOUSE_R_BUTTON_DOWN,
    function(rawX,rawY)
        return handleMouseDown(true)
    end)

-- Shared namespace for compatibility scripts loaded after this file.
mods=mods or {}
mods.onboard_ui=EXT.api

-- Optional on older Hyperspace ports. Track native Crew Manifest navigation.
if Defines.InternalEvents.ON_MOUSE_SCROLL then
    script.on_internal_event(Defines.InternalEvents.ON_MOUSE_SCROLL,function(direction)
        if MORPH.chat.nativeModal() then return Defines.Chain.CONTINUE end
        if AETHER.animating() or AETHER.active() then return Defines.Chain.PREEMPT end
        if MORPH.isCrewTab(currentTab) then return MORPH.scroll(direction) end
        return Defines.Chain.CONTINUE
    end)
end

if Defines.InternalEvents.ON_KEY_DOWN then
    script.on_internal_event(Defines.InternalEvents.ON_KEY_DOWN,function(key)
        if MORPH.chat.nativeModal() then return Defines.Chain.CONTINUE end
        if AETHER.animating() and not AETHER.active() then return Defines.Chain.PREEMPT end
        if AETHER.active() and key~=27 then return Defines.Chain.PREEMPT end
        if key==27 and MORPH.isCrewTab(currentTab) then MORPH.cancelDismissGuard() end
        return Defines.Chain.CONTINUE
    end)
end

-- Block native GUI hover while the conditional Aether tab replaces the
-- vanilla page. Keep global cursor movement and native Accept/tab hover.
if Defines.InternalEvents.GUI_MOUSE_MOVE then
    -- Hyperspace rejects vararg internal event callbacks at registration.
    script.on_internal_event(Defines.InternalEvents.GUI_MOUSE_MOVE,function(rawX,rawY)
        if MORPH.chat.nativeModal() then return Defines.Chain.CONTINUE end
        return AETHER.guiMove(rawX,rawY)
    end)
end

-- Prevent a hidden native control from receiving a release after a blocked click.
if Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP then
    script.on_internal_event(Defines.InternalEvents.ON_MOUSE_L_BUTTON_UP,function(rawX,rawY)
        if CRATE.release() or MORPH.chat.release() then return Defines.Chain.PREEMPT end
        if MORPH.chat.nativeModal() then return Defines.Chain.CONTINUE end
        if MODULAR.release(false) then return Defines.Chain.PREEMPT end
        return AETHER.release()
    end)
end
if Defines.InternalEvents.ON_MOUSE_R_BUTTON_UP then
    script.on_internal_event(Defines.InternalEvents.ON_MOUSE_R_BUTTON_UP,function(rawX,rawY)
        if MORPH.chat.nativeModal() then return Defines.Chain.CONTINUE end
        if MODULAR.release(true) or AETHER.active() or AETHER.animating() then return Defines.Chain.PREEMPT end
        return Defines.Chain.CONTINUE
    end)
end

-- Only report successful initialization after registration of every hook.
diagnostic("Loaded. Hyperspace: "..tostring(Hyperspace.version).."; ship menu/input hooks registered")
