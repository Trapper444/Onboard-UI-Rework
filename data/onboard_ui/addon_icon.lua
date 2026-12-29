-- Onboard UI Rework 1.0.6: addon indicator compatibility.
-- MV 5.5.1 draws mods.multiverse.icons at slot 0 (x=115, y=5),
-- then its disabled entries. The legacy Fusion renderer draws mods.icons
-- at slot 1 (x=139, y=7). Never insert into either installed list:
-- that shifts existing icons, and the two renderers can overlap.
-- Only our own entry is ever added/removed. No dependency on Fusion.
local NAME,EVENT="ONBOARD_UI_REWORK","ADDON_ONBOARD_UI_REWORK"
local HOVER="ONBOARD UI REWORK\nCurrently Enabled.\nClick to see more info."
local BASE_X,WIDTH,HEIGHT,MAX_SLOTS=115,24,14,11
local own
local lastArea
local reportedFull=false
local legacyMode=false
local function log(message)
    if type(print)=="function" then print("[Onboard UI icon 1.0.6] "..message) end
end
local function makeIcon()
    if own then return own end
    local ok,result=pcall(function()
        local white=Graphics.GL_Color(1,1,1,1)
        local image=Hyperspace.Resources:CreateImagePrimitiveString("addons/onboard_ui_rework_on.png",0,0,0,white,1.0,false)
        local hover=Hyperspace.Resources:CreateImagePrimitiveString("addons/onboard_ui_rework_select2.png",0,0,0,white,1.0,false)
        if image and hover then return {name=NAME,event=EVENT,image=image,imageHover=hover,hover=false,hoverText=HOVER} end
    end)
    if ok and result then own=result end
    return own
end
local function ours(entry)
    return type(entry)=="table" and (entry.event==EVENT or entry.name==NAME)
end
local function removeOwnEntries(list,keepLast)
    if type(list)~="table" then return end
    for i=#list,1,-1 do
        if ours(list[i]) and not (keepLast and i==#list and list[i]==own) then
            list[i].hover=false
            table.remove(list,i)
        end
    end
end
local function legacyActive()
    return mods.iconsHooked==true and type(mods.icons)=="table"
end
local function modernLists()
    local mv=mods.multiverse
    if type(mv)=="table" and type(mv.icons)=="table" and type(mv.iconsUninstalled)=="table" then
        return mv.icons,mv.iconsUninstalled
    end
end
local function sync()
    local installed,trailing=modernLists()
    local useLegacy=legacyActive()
    legacyMode=useLegacy or not installed
    -- Remove a stale XML-registration entry if updating from 1.0.5.
    removeOwnEntries(installed,false)
    if not legacyMode then
        local entry=makeIcon()
        -- Native MV renders this secondary list after all enabled addons.
        -- The entry is enabled (normal event, normal art); the secondary
        -- list is used only for ordering and native scrolling, not status.
        -- Preserve every other entry's relative order and existing slot.
        removeOwnEntries(trailing,entry~=nil)
        if entry and trailing[#trailing]~=entry then
            entry.hover=false
            trailing[#trailing+1]=entry
        end
        lastArea=nil
    else
        -- Legacy and native lists render on top of one another. The OUI
        -- icon must not become a third conflicting entry in either list.
        removeOwnEntries(trailing,false)
    end
end

local function nativeCount()
    local installed,trailing=modernLists()
    if not installed then return 0 end
    local enabled,count={},0
    for _,entry in ipairs(installed) do
        if not ours(entry) then
            if type(entry.name)=="string" then enabled[entry.name.."_DISABLED"]=true end
            count=count+1
        end
    end
    for _,entry in ipairs(trailing) do
        if not ours(entry) and not enabled[entry.name] then count=count+1 end
    end
    -- MV's scrollShift is private. Conservatively reserve every visible
    -- slot the native renderer could use; never guess its current page.
    return math.min(MAX_SLOTS,count)
end
local function legacyCount()
    if not legacyActive() then return 0 end
    local installed,count={},0
    for id in pairs(mods.icons) do
        installed[id]=true
        count=count+1
    end
    if type(mods.iconsUninstalled)=="table" then
        for id in pairs(mods.iconsUninstalled) do
            if not installed[id] then count=count+1 end
        end
    end
    -- Fusion starts at 1 and stops before 11: at most ten slots.
    return math.min(MAX_SLOTS-1,count)
end
local function availableArea()
    local native,legacy=nativeCount(),legacyCount()
    local occupied={}
    for i=0,native-1 do occupied[i]=true end
    for i=1,legacy do occupied[i]=true end
    local last=-1
    for i=0,MAX_SLOTS-1 do if occupied[i] then last=i end end
    local slot
    if last+1<MAX_SLOTS then
        slot=last+1
    else
        -- Use a genuine gap only if the end is full (e.g. legacy begins
        -- at slot 1 and slot 0 is empty). Never overlap a previous icon.
        for i=0,MAX_SLOTS-1 do if not occupied[i] then slot=i;break end end
    end
    if slot==nil then
        if not reportedFull then log("No free addon icon slot in mixed legacy row; keeping other addons visible.");reportedFull=true end
        return nil
    end
    reportedFull=false
    return {x=BASE_X+slot*WIDTH,y=legacyActive() and 7 or 5}
end
local function started()
    local ok,value=pcall(function() return Hyperspace.App.world.bStartedGame end)
    return ok and value==true
end
local function inside(area)
    if not area then return false end
    local mouse=Hyperspace.Mouse.position
    -- Match native strict hitboxes (excluding shared boundaries).
    return mouse.x>area.x and mouse.x<area.x+WIDTH and mouse.y>area.y and mouse.y<area.y+HEIGHT
end
local function draw()
    lastArea=nil
    if not legacyMode or not started() then return end
    local entry=makeIcon()
    local area=availableArea()
    if not entry or not area then return end
    local hover=inside(area)
    if hover then Hyperspace.Mouse.tooltip=HOVER end
    local gl=Graphics.CSurface
    gl.GL_PushMatrix()
    gl.GL_Translate(area.x,area.y,0)
    gl.GL_RenderPrimitive(hover and entry.imageHover or entry.image)
    gl.GL_PopMatrix()
    lastArea=area
end
local function canClick()
    if not started() then return false end
    local ok,value=pcall(function()
        local mv=mods.multiverse
        local gui=Hyperspace.App.gui
        if not Hyperspace.ships.player or Hyperspace.ships.player.bJumping then return false end
        if type(mv)=="table" and type(mv.check_paused)=="function" and mv.check_paused() then return false end
        if gui.bPaused or gui.bAutoPaused or gui.menu_pause or gui.event_pause or gui.choiceBoxOpen then return false end
        local touchOK,touch=pcall(function() return gui.touch_pause end)
        return not (touchOK and touch)
    end)
    return ok and value==true
end
local function click()
    if not legacyMode or not lastArea or not canClick() then return Defines.Chain.CONTINUE end
    -- Recheck the free slot at click time: another addon registering
    -- since last frame may have changed the occupancy.
    local area=availableArea()
    if not area or area.x~=lastArea.x or area.y~=lastArea.y or not inside(area) then return Defines.Chain.CONTINUE end
    local ok=pcall(function()
        Hyperspace.CustomEventsParser.GetInstance():LoadEvent(Hyperspace.App.world,EVENT,false,-1)
    end)
    if ok then return Defines.Chain.PREEMPT end
    return Defines.Chain.CONTINUE
end
-- Init/load runs after addon scripts have registered; synchronize on tick
-- as well to support different patch order and late-loaded registries.
script.on_init(sync)
script.on_load(sync)
script.on_internal_event(Defines.InternalEvents.ON_TICK,sync)
script.on_render_event(Defines.RenderEvents.FTL_BUTTON,draw,function() end)
script.on_internal_event(Defines.InternalEvents.ON_MOUSE_L_BUTTON_DOWN,click)
