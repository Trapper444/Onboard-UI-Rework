-- Onboard UI Rework 0.6.0
-- Multiverse 5.5.1 / Hyperspace 1.23.2
-- Hover for side-panel details. Left click purchases; right click refunds.
-- Aether Tech, large resource icons, dependencies and global Undo.
-- Free [X] conversions use their own button; reservations last until ACCEPT.
-- Full Crew Lab: facility, species, primary, secondary and transformation research.
-- The original MV events are not replaced.

local TAB_INTERNAL = "oui_internal"
local TAB_LAB = "oui_lab"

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
-- mods.onboard_ui.registerSystem / registerUpgrade / registerSpecies /
-- registerResearch during script loading. The registration window closes at
-- the first ship-menu render so that live transactions cannot shift cards.
-- Each function returns true on success, or false and a readable error.
-- The examples in COMPATIBILITY_v0.5.7.md use fictional blueprint IDs.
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
local function changePage(visible,direction)
    local n=math.floor(maxOffset(visible)/CATEGORY_SLOTS)+1
    if n<=1 then return false end
    local page=math.floor(categoryOffset/CATEGORY_SLOTS)
    -- Lua modulo: left from the first page wraps to the last;
    -- right from the last page wraps to the first.
    categoryOffset=((page+direction)%n)*CATEGORY_SLOTS
    selectedCategory=visible[categoryOffset+1].key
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
    local line = "[Onboard UI 0.6.0] " .. value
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
local function incompatibilityReason(ship,u)
    if u.kind=="arm" and installedLevel(ship,u)==0 and armOccupied(ship) then
        return "ARM SLOT OCCUPIED"
    end
    if u.conflicts then
        for _,id in ipairs(u.conflicts) do
            local pending=journal[id]
            if hasEquipment(ship,id) or (pending and (pending.externalCount or 0)>0) then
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
    local conflict=incompatibilityReason(ship,upgrade)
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
            if before==u.required and not incompatibilityReason(ship,u) then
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
    if sourceBefore<=0 or before>=u.max or incompatibilityReason(ship,u)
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
local function wrapBody(value,width)
    local lines={}
    local line=""
    for word in value:gmatch("%S+") do
        local nextLine=line=="" and word or line.." "..word
        if line~="" and textWidth(FONT_BODY,nextLine)>width then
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
local function button(a,title,enabled,mouse,p,accent)
    local hover = enabled and inside(mouse.x,mouse.y,a)
    frame(a,enabled and accent or p.edge,
        enabled and (hover and p.hover or p.blue) or p.dim)
    center(FONT_BODY,a.x+a.w/2,a.y+10,title,enabled and p.white or p.muted)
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
-- These coordinates match the original English button. The surrounding
-- render translation and inverse mouse mapping also apply to this button.
local UNDO={x=358,y=558,h=32,minW=97,maxW=330,padding=24}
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
    return label,font,{x=UNDO.x,y=UNDO.y,w=w,h=UNDO.h}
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
    if UNDO.cachedLabel==label and UNDO.cachedFont==font and UNDO.cachedWidth==a.w then return end
    UNDO.cachedLabel,UNDO.cachedFont,UNDO.cachedWidth=label,font,a.w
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
    clampOffset(visible)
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
    local n=math.floor(maxOffset(visible)/CATEGORY_SLOTS)+1
    if n<=1 then return false end
    offset=((math.floor(offset/CATEGORY_SLOTS)+direction)%n)*CATEGORY_SLOTS
    selected=visible[offset+1].key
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

-- Lifecycle: CONFIRM also fires when changing tabs.
-- Do NOT clear the journal immediately. Rendering any new tab confirms
-- that the menu is still open. If no tab rendered before the cursor layer
-- and closing was requested, finish the session. Ordinary paid augments
-- are already installed, so confirmation ends their refund window;
-- reserved native upgrades, conversions and lab research commit on close.
local function finishSession(accept)
    local hadChanges=next(journal)~=nil or removedArm~=nil
    if accept then
        local ship=Hyperspace.ships.player
        commitNativeUpgrades(ship)
        commitExternalConversions(ship)
        commitAetherAchievement(ship)
        LAB.commit(ship)
    else
        LAB.reset()
    end
    journal={}
    renderedConversionButtons={}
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
    LAB.reset()
    LAB.recover(Hyperspace.ships.player)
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
        if currentTab==tab and sessionOpen and Hyperspace.ships.player then
            UNDO.perform(Hyperspace.ships.player,tab,"native")
        end
        return Defines.Chain.CONTINUE
    end)
script.on_render_event(Defines.RenderEvents.TABBED_WINDOW,
    function() end,
    function(tab)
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
        if tab~=TAB_INTERNAL and tab~=TAB_LAB then
            lastHoverKey=nil
            return -- Native buttons/tabs retain their own sounds.
        end
        currentTab=tab
        -- Refresh only when drawing; clicks use the same offset as the
        -- latest visible frame, even if the language has just changed.
        LOCALE_LAYOUT.refresh()
        local layoutKey=LOCALE_LAYOUT.profile..":"..tostring(LOCALE_LAYOUT.language)
        if LOCALE_LAYOUT.logged~=layoutKey then
            LOCALE_LAYOUT.logged=layoutKey
            diagnostic("Layout "..layoutKey.." ("..LOCALE_LAYOUT.reason.."), offset "
                ..LOCALE_LAYOUT.x..","..LOCALE_LAYOUT.y
                .."; native Undo="..tostring(LOCALE_LAYOUT.useNativeUndo))
        end
        local mouse=LOCALE_LAYOUT.mouse()
        local draw=tab==TAB_INTERNAL and drawInternal or LAB.draw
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
    end,
    function() end)
-- Fallback for closes with no cursor render (e.g. transitions).
-- Confirm only after two ticks without menu pause and a close notification;
-- rendering another tab cancels the wait.
script.on_internal_event(Defines.InternalEvents.ON_TICK,function()
    recoverNativeReservations(Hyperspace.ships.player)
    LAB.recover(Hyperspace.ships.player)
    LAB.tick(Hyperspace.ships.player)
    if not sessionOpen then return end
    if not Hyperspace.ships.player then finishSession(); return end
    if closeRequested and not Hyperspace.App.gui.menu_pause then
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
    local ship=Hyperspace.ships.player
    if not currentTab or not ship or not sessionOpen then
        return Defines.Chain.CONTINUE
    end
    local mouse=LOCALE_LAYOUT.mouse()
    local x,y=mouse.x,mouse.y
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

diagnostic("Loaded. Hyperspace: "..tostring(Hyperspace.version))

-- Shared namespace for compatibility scripts loaded after this file.
mods=mods or {}
mods.onboard_ui=EXT.api
