local ADDON_NAME, ns = ...
ns = ns or {}

local AH = C_AuctionHouse
local DISENCHANT_SPELL = 13262
local SALVAGER_AURA_SPELL = 1283701
local BUFF_CUTOFF_SEC = 150 -- 2:30 remaining cutoff for bulk mail

local CLASS_WEAPON = 2
local CLASS_ARMOR = 4
local COSMETIC_SUBCLASS = 5
local FISHING_POLE_SUBCLASS = 20
local NO_DE_EQUIPLOC = { INVTYPE_BODY = true, INVTYPE_TABARD = true }
local MAX_VISIBLE_ROWS = 8

local MAT_IDS = {
    SOUL_DUST     = 11083,
    VISION_DUST   = 11137,
    DREAM_DUST    = 11176,
    ILLUSION_DUST = 16204,
    G_MAGIC       = 10939,
    L_MAGIC       = 10938,
    G_ASTRAL      = 11082,
    L_MYSTIC      = 11134,
    G_MYSTIC      = 11135,
    L_NETHER      = 11174,
    G_NETHER      = 11175,
    L_ETERNAL     = 16202,
    G_ETERNAL     = 16203,
    LG_GLIMMERING = 11084,
    SM_GLOWING    = 11138,
    LG_GLOWING    = 11139,
    SM_RADIANT    = 11177,
    LG_RADIANT    = 11178,
    SM_BRILLIANT  = 14343,
    LG_BRILLIANT  = 14344,
}

-- Exact WoW: Forever uncommon armor & weapon yields (ilvl 26-65) matching _ref/DustFlip/Core/Data.lua
local DE_BRACKETS = {
    { minIlvl = 26, maxIlvl = 30, dust = { MAT_IDS.SOUL_DUST,     1, 2 }, ess = { MAT_IDS.G_ASTRAL,  1, 2 }, wEss = { MAT_IDS.G_MAGIC, 1, 2 }, shd = MAT_IDS.LG_GLIMMERING, odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 31, maxIlvl = 35, dust = { MAT_IDS.SOUL_DUST,     2, 5 }, ess = { MAT_IDS.L_MYSTIC,  1, 2 },                              shd = MAT_IDS.SM_GLOWING,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 36, maxIlvl = 40, dust = { MAT_IDS.VISION_DUST,   1, 2 }, ess = { MAT_IDS.G_MYSTIC,  1, 2 },                              shd = MAT_IDS.LG_GLOWING,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 41, maxIlvl = 45, dust = { MAT_IDS.VISION_DUST,   2, 5 }, ess = { MAT_IDS.L_NETHER,  1, 2 },                              shd = MAT_IDS.SM_RADIANT,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 46, maxIlvl = 50, dust = { MAT_IDS.DREAM_DUST,    1, 2 }, ess = { MAT_IDS.G_NETHER,  1, 2 },                              shd = MAT_IDS.LG_RADIANT,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 51, maxIlvl = 55, dust = { MAT_IDS.DREAM_DUST,    2, 5 }, ess = { MAT_IDS.L_ETERNAL, 1, 2 },                              shd = MAT_IDS.SM_BRILLIANT,  odds = { 75,   20, 5   }, wOdds = { 22,   75, 3   } },
    { minIlvl = 56, maxIlvl = 60, dust = { MAT_IDS.ILLUSION_DUST, 1, 2 }, ess = { MAT_IDS.G_ETERNAL, 1, 2 },                              shd = MAT_IDS.LG_BRILLIANT,  odds = { 77.5, 20, 2.5 }, wOdds = { 22.5, 75, 2.5 } },
    { minIlvl = 61, maxIlvl = 65, dust = { MAT_IDS.ILLUSION_DUST, 2, 5 }, ess = { MAT_IDS.G_ETERNAL, 2, 3 },                              shd = MAT_IDS.LG_BRILLIANT,  odds = { 77.5, 20, 2.5 }, wOdds = { 22.5, 75, 2.5 } },
}

local deState = {
    queue = {},
    doomed = {},
    noDE = {},
    casting = false,
    castStartedAt = 0,
    lastClick = nil,
    armed = nil,
    preferredGuid = nil,
    scrollOffset = 0,
    bindingActive = false,
    hoverAccum = 0,
    fighting = false,
}

local mailState = {
    open = false,
    running = false,
    windDown = false,
    windDownAlerted = false,
    buffExpiredStopped = false,
    pausedFull = false,
    waitingUpdate = false,
    inFlightUntil = 0,
    lastLootAt = 0,
    sawInboxUpdate = false,
    lootedCount = 0,
    timer = nil,
    statusNote = nil,
}

local ui = {
    rows = {},
    neverRows = {},
}

------------------------------------------------------------
-- 1. Safe Helpers & DB Initialization
------------------------------------------------------------
local function EnsureDEDB()
    SalvagerTrackerDB = SalvagerTrackerDB or {}
    if type(SalvagerTrackerDB.deNeverList) ~= "table" then
        SalvagerTrackerDB.deNeverList = {}
    end
    if SalvagerTrackerDB.deRequireBuff == nil then
        SalvagerTrackerDB.deRequireBuff = true
    end
    if SalvagerTrackerDB.deScrollToDE == nil then
        SalvagerTrackerDB.deScrollToDE = true
    end
    if type(SalvagerTrackerDB.deKeepFreeSlots) ~= "number" then
        SalvagerTrackerDB.deKeepFreeSlots = 3
    end
    SalvagerTrackerDB.deKeepFreeSlots = math.max(0, math.min(20, math.floor(SalvagerTrackerDB.deKeepFreeSlots + 0.5)))
end

local function IsSecret(val)
    return issecretvalue and issecretvalue(val) or false
end

local function InCombat()
    return deState.fighting or (InCombatLockdown and InCombatLockdown()) or false
end

local function SafeFormatMoney(copper)
    if ns and ns.FormatMoney then
        return ns.FormatMoney(copper)
    end
    copper = math.floor(math.abs(copper or 0) + 0.5)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local str = ""
    if g > 0 then str = str .. g .. "|cffffd700g|r " end
    if g > 0 or s > 0 then str = str .. s .. "|cffc7c7cfs|r " end
    str = str .. c .. "|cffeda55fc|r"
    return str
end

local function SafePlayAlert()
    if ns and ns.PlayAlertSound then
        ns.PlayAlertSound()
    elseif PlaySound then
        local sid = (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960
        local ok = pcall(PlaySound, sid, "Master")
        if not ok then pcall(PlaySound, sid) end
    end
end

local function SafeGetMatPrice(itemID)
    local p = (ns and ns.GetMaterialPrice and ns.GetMaterialPrice(itemID)) or 0
    if (not p or p == 0) and itemID == MAT_IDS.G_MAGIC and ns and ns.GetMaterialPrice then
        local lesser = ns.GetMaterialPrice(MAT_IDS.L_MAGIC)
        if lesser and lesser > 0 then
            p = lesser * 3
        end
    end
    return p or 0
end

local function SafeHasSalvagerBuff()
    if ns and ns.HasSalvagerBuff then
        return ns.HasSalvagerBuff()
    end
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, SALVAGER_AURA_SPELL)
        if ok and aura then return true end
    end
    for i = 1, 200 do
        local name
        if C_UnitAuras and C_UnitAuras.GetBuffDataByIndex then
            local aura = C_UnitAuras.GetBuffDataByIndex("player", i)
            if not aura then break end
            name = aura.name
        elseif UnitBuff then
            name = UnitBuff("player", i)
            if not name then break end
        else
            break
        end
        if type(name) == "string" and not IsSecret(name) then
            local lower = name:lower()
            if lower:find("boosted disenchanting", 1, true) or lower:find("arcane salvager", 1, true) then
                return true
            end
        end
    end
    return false
end

local function SafeGetSalvagerBuffRemaining()
    if ns and ns.GetSalvagerBuffRemaining then
        return ns.GetSalvagerBuffRemaining()
    end
    return nil
end

local function FormatClock(sec)
    sec = math.max(0, math.floor(sec or 0))
    return string.format("%02d:%02d", math.floor(sec / 60), sec % 60)
end

local function SafeGetBagNumSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        return C_Container.GetContainerNumSlots(bag) or 0
    elseif GetContainerNumSlots then
        return GetContainerNumSlots(bag) or 0
    end
    return 0
end

local function SafeGetBagSlotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info and info.itemID then
            return info.itemID, info.hyperlink, info.quality, info.isLocked and true or false
        end
        return nil
    elseif GetContainerItemInfo and GetContainerItemLink then
        local _, _, locked, quality, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
        link = link or GetContainerItemLink(bag, slot)
        itemID = itemID or (link and tonumber(link:match("item:(%d+)")))
        if itemID then
            return itemID, link, quality, locked and true or false
        end
    end
    return nil
end

local function SafeGetSlotGUID(bag, slot, itemID, link)
    if ItemLocation and ItemLocation.CreateFromBagAndSlot and C_Item and C_Item.GetItemGUID then
        local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
        if loc and loc.IsValid and loc:IsValid() then
            local ok, guid = pcall(C_Item.GetItemGUID, loc)
            if ok and type(guid) == "string" and guid ~= "" and not IsSecret(guid) then
                return guid
            end
        end
    end
    return string.format("slot:%d:%d:%d:%s", bag, slot, itemID or 0, tostring(link or ""))
end

local function IsInEquipmentSet(bag, slot)
    if C_Container and C_Container.GetContainerItemEquipmentSetInfo then
        local ok, inSet = pcall(C_Container.GetContainerItemEquipmentSetInfo, bag, slot)
        if ok and inSet == true then
            return true
        end
    end
    return false
end

local function SafeGetItemNameAndIcon(itemID, link)
    local name, icon
    if C_Item and C_Item.GetItemInfo then
        local n, _, _, _, _, _, _, _, _, tex = C_Item.GetItemInfo(link or itemID)
        name, icon = n, tex
    elseif GetItemInfo then
        local n, _, _, _, _, _, _, _, _, tex = GetItemInfo(link or itemID)
        name, icon = n, tex
    end
    if (not name or name == "") and C_Item and C_Item.GetItemNameByID and itemID then
        name = C_Item.GetItemNameByID(itemID)
    end
    if not icon and itemID then
        if C_Item and C_Item.GetItemIconByID then
            icon = C_Item.GetItemIconByID(itemID)
        elseif GetItemIcon then
            icon = GetItemIcon(itemID)
        end
    end
    return name, icon
end

local function SafeGetItemQualityAndIlvl(itemID, link, cachedQuality)
    local quality = cachedQuality
    local ilvl
    local getInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfoFn then
        local _, _, q, baseIlvl = getInfoFn(link or itemID)
        quality = quality or q
        ilvl = baseIlvl
    end
    local detailFn = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
    if detailFn and link then
        local ok, detIlvl = pcall(detailFn, link)
        if ok and type(detIlvl) == "number" and detIlvl > 0 then
            ilvl = detIlvl
        end
    end
    return quality, ilvl
end

local function GetBracketForIlvl(ilvl)
    if not ilvl or ilvl <= 0 then return nil end
    for _, b in ipairs(DE_BRACKETS) do
        if ilvl >= b.minIlvl and ilvl <= b.maxIlvl then
            return b
        end
    end
    return nil
end

local function ComputeExpectedDEValue(classID, ilvl, withSalvager)
    local b = GetBracketForIlvl(ilvl)
    if not b then return 0 end
    local isWeapon = (classID == CLASS_WEAPON)
    local odds = (isWeapon and b.wOdds) or b.odds
    local essSpec = (isWeapon and b.wEss) or b.ess

    local pDust = SafeGetMatPrice(b.dust[1])
    local pEss  = SafeGetMatPrice(essSpec[1])
    local pShd  = SafeGetMatPrice(b.shd)

    local avgDust = ((b.dust[2] + b.dust[3]) / 2) + (withSalvager and 0.5 or 0)
    local avgEss  = ((essSpec[2] + essSpec[3]) / 2) + (withSalvager and 0.5 or 0)

    local gross = ((odds[1] / 100) * avgDust * pDust)
                + ((odds[2] / 100) * avgEss * pEss)
                + ((odds[3] / 100) * pShd)

    return math.floor(gross * 0.95)
end

local function IsDisenchantableGear(itemID, link, cachedQuality)
    if not itemID then return false end
    local instantFn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not instantFn then return false end
    local _, _, _, equipLoc, _, classID, subclassID = instantFn(itemID)
    if classID ~= CLASS_ARMOR and classID ~= CLASS_WEAPON then return false end
    if classID == CLASS_ARMOR and subclassID == COSMETIC_SUBCLASS then return false end
    if classID == CLASS_WEAPON and subclassID == FISHING_POLE_SUBCLASS then return false end
    if equipLoc and NO_DE_EQUIPLOC[equipLoc] then return false end

    local quality, ilvl = SafeGetItemQualityAndIlvl(itemID, link, cachedQuality)
    if quality ~= 2 then return false end
    if not GetBracketForIlvl(ilvl) then return false end
    return true, classID, ilvl
end

------------------------------------------------------------
-- 2. Bag Disenchant Queue Scanner
------------------------------------------------------------
local function IsDoomed(guid)
    local t = guid and deState.doomed[guid]
    if t and (GetTime() - t) < 8.0 then
        return true
    end
    if guid then deState.doomed[guid] = nil end
    return false
end

local function IsSlotSafeTarget(bag, slot, guid)
    if type(bag) ~= "number" or type(slot) ~= "number" or bag < 0 or bag > 4 or slot < 1 then
        return false
    end
    local itemID, link, quality, locked = SafeGetBagSlotInfo(bag, slot)
    if not itemID or locked then return false end
    if guid and SafeGetSlotGUID(bag, slot, itemID, link) ~= guid then return false end
    EnsureDEDB()
    if SalvagerTrackerDB.deNeverList[itemID] or deState.noDE[itemID] then return false end
    if IsInEquipmentSet(bag, slot) then return false end
    local ok = IsDisenchantableGear(itemID, link, quality)
    return ok and true or false
end

local RefreshDEUI, RefreshNeverUI, RefreshMailUI, UpdateScrollBinding

local function ScanDisenchantQueue()
    EnsureDEDB()
    local q = {}
    local withSalv = SafeHasSalvagerBuff() or SalvagerTrackerDB.deRequireBuff
    for bag = 0, 4 do
        local numSlots = SafeGetBagNumSlots(bag)
        for slot = 1, numSlots do
            local itemID, link, quality, locked = SafeGetBagSlotInfo(bag, slot)
            if itemID and not locked
                and not SalvagerTrackerDB.deNeverList[itemID]
                and not deState.noDE[itemID]
                and not IsInEquipmentSet(bag, slot) then
                local ok, classID, ilvl = IsDisenchantableGear(itemID, link, quality)
                if ok then
                    local guid = SafeGetSlotGUID(bag, slot, itemID, link)
                    if not IsDoomed(guid) then
                        local name, icon = SafeGetItemNameAndIcon(itemID, link)
                        local ev = ComputeExpectedDEValue(classID, ilvl, withSalv)
                        table.insert(q, {
                            guid = guid,
                            bag = bag,
                            slot = slot,
                            id = itemID,
                            link = link,
                            name = name or ("Item #" .. itemID),
                            icon = icon,
                            classID = classID,
                            ilvl = ilvl,
                            ev = ev,
                        })
                    end
                end
            end
        end
    end

    if deState.preferredGuid then
        local moved = false
        for i, entry in ipairs(q) do
            if entry.guid == deState.preferredGuid then
                if i > 1 then
                    table.insert(q, 1, table.remove(q, i))
                end
                moved = true
                break
            end
        end
        if not moved then
            deState.preferredGuid = nil
        end
    end

    deState.queue = q
    local maxOffset = math.max(0, #q - MAX_VISIBLE_ROWS)
    if deState.scrollOffset > maxOffset then
        deState.scrollOffset = maxOffset
    end
end

------------------------------------------------------------
-- 3. Secure Disenchant Button & Override Wheel Binding
------------------------------------------------------------
local function DisarmButton(btn)
    if not btn or InCombat() then return end
    btn:SetAttribute("type", nil)
    btn:SetAttribute("target-slot", nil)
    btn:SetAttribute("target-bag", nil)
    btn:SetAttribute("spell", nil)
    btn:SetAttribute("macrotext", nil)
end

local function ArmButton(btn, bag, slot)
    if not btn or InCombat() then return end
    btn:SetAttribute("type", nil)
    btn:SetAttribute("macrotext", nil)
    btn:SetAttribute("target-bag", bag)
    btn:SetAttribute("target-slot", slot)
    btn:SetAttribute("spell", DISENCHANT_SPELL)
    btn:SetAttribute("type", "spell")
end

local function IsCastBusy()
    if deState.casting then
        if (GetTime() - (deState.castStartedAt or 0)) > 5.0
            and not (UnitCastingInfo and UnitCastingInfo("player"))
            and not (UnitChannelInfo and UnitChannelInfo("player")) then
            deState.casting = false
        else
            return true
        end
    end
    if UnitCastingInfo and UnitCastingInfo("player") then return true end
    if UnitChannelInfo and UnitChannelInfo("player") then return true end
    return false
end

local function UpdateSecureDEButton()
    local btn = ui.deBtn
    if not btn then return end

    EnsureDEDB()
    local count = #deState.queue
    local casting = IsCastBusy()

    if casting then
        if not InCombat() then
            DisarmButton(btn)
        end
        deState.armed = nil
        btn:SetText("Casting...")
        btn:Disable()
        return
    end

    if InCombat() then
        btn:SetText("Wait (In Combat)")
        btn:Disable()
        return
    end

    if count == 0 then
        DisarmButton(btn)
        deState.armed = nil
        btn:SetText("Queue is empty")
        btn:Disable()
        return
    end

    if SalvagerTrackerDB.deRequireBuff and not SafeHasSalvagerBuff() then
        DisarmButton(btn)
        deState.armed = nil
        btn:SetText("No Arcane Salvager buff")
        btn:Disable()
        return
    end

    local top = deState.queue[1]
    if not top or not IsSlotSafeTarget(top.bag, top.slot, top.guid) then
        ScanDisenchantQueue()
        top = deState.queue[1]
    end

    if top and IsSlotSafeTarget(top.bag, top.slot, top.guid) then
        ArmButton(btn, top.bag, top.slot)
        deState.armed = top
        btn:SetText(string.format("Disenchant (%d queued)", #deState.queue))
        btn:Enable()
    else
        DisarmButton(btn)
        deState.armed = nil
        btn:SetText("Queue is empty")
        btn:Disable()
    end
end

local bindOwner = CreateFrame("Frame", "SalvagerTrackerDEBindOwner", UIParent)

local function ClearScrollBinding()
    if not deState.bindingActive then return end
    if InCombat() then return end
    if ClearOverrideBindings then
        ClearOverrideBindings(bindOwner)
    end
    deState.bindingActive = false
end

UpdateScrollBinding = function()
    EnsureDEDB()
    local want = SalvagerTrackerDB.deScrollToDE
        and ui.frame and ui.frame:IsShown()
        and ui.frame:IsMouseOver()
        and not InCombat()
    if want then
        if not deState.bindingActive and SetOverrideBindingClick then
            SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELUP", "SalvagerTrackerDEButton")
            SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELDOWN", "SalvagerTrackerDEButton")
            deState.bindingActive = true
        end
    else
        ClearScrollBinding()
    end
end

------------------------------------------------------------
-- 4. Smart AH Mail Opener Helpers
------------------------------------------------------------
local function CountFreeNormalSlots()
    local free = 0
    for bag = 0, 4 do
        if C_Container and C_Container.GetContainerNumFreeSlots then
            local f, bagType = C_Container.GetContainerNumFreeSlots(bag)
            if (f or 0) > 0 and (bag == 0 or (bagType or 0) == 0) then
                free = free + f
            end
        elseif GetContainerNumFreeSlots then
            local f, bagType = GetContainerNumFreeSlots(bag)
            if (f or 0) > 0 and (bag == 0 or (bagType or 0) == 0) then
                free = free + f
            end
        end
    end
    return free
end

local function CountWaitingBoughtMail()
    if not mailState.open or not GetInboxNumItems then return 0 end
    local numItems = GetInboxNumItems() or 0
    local count = 0
    local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
    for i = 1, numItems do
        local invoiceType = GetInboxInvoiceInfo and GetInboxInvoiceInfo(i)
        if invoiceType == "buyer" and GetInboxItemLink then
            for a = 1, maxAttach do
                if GetInboxItemLink(i, a) then
                    count = count + 1
                    break
                end
            end
        end
    end
    return count
end

local function FindNextBoughtMail(preferGear)
    if not mailState.open or not GetInboxNumItems or not GetInboxInvoiceInfo or not GetInboxItemLink then
        return nil
    end
    local numItems = GetInboxNumItems() or 0
    local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
    local fallbackMail, fallbackAttach, fallbackLink = nil, nil, nil
    local instantFn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

    for i = 1, numItems do
        local invoiceType = GetInboxInvoiceInfo(i)
        if invoiceType == "buyer" then
            for a = 1, maxAttach do
                local link = GetInboxItemLink(i, a)
                if link then
                    if not preferGear then
                        return i, a, link
                    end
                    if not fallbackMail then
                        fallbackMail, fallbackAttach, fallbackLink = i, a, link
                    end
                    local itemID = tonumber(link:match("item:(%d+)"))
                    if itemID and instantFn then
                        local _, _, _, equipLoc, _, classID, subclassID = instantFn(itemID)
                        if (classID == CLASS_ARMOR and subclassID ~= COSMETIC_SUBCLASS and not (equipLoc and NO_DE_EQUIPLOC[equipLoc]))
                            or (classID == CLASS_WEAPON and subclassID ~= FISHING_POLE_SUBCLASS) then
                            return i, a, link
                        end
                    end
                end
            end
        end
    end
    return fallbackMail, fallbackAttach, fallbackLink
end

local function CancelMailTimer()
    if mailState.timer then
        mailState.timer:Cancel()
        mailState.timer = nil
    end
end

local function StopBulkMail(reasonNote, triggerAlert)
    CancelMailTimer()
    mailState.running = false
    mailState.windDown = false
    mailState.waitingUpdate = false
    mailState.pausedFull = false
    mailState.inFlightUntil = 0
    mailState.sawInboxUpdate = false
    if reasonNote then
        mailState.statusNote = reasonNote
    end
    if triggerAlert then
        SafePlayAlert()
    end
    if RefreshMailUI then RefreshMailUI() end
end

local ScheduleNextMailStep
local StepWindDownLoot

local function CheckMailBuffState()
    local hasBuff = SafeHasSalvagerBuff()
    local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil

    if hasBuff and rem ~= nil and rem > BUFF_CUTOFF_SEC then
        mailState.windDownAlerted = false
        if mailState.windDown then
            mailState.windDown = false
            if mailState.running and not mailState.timer and not mailState.waitingUpdate then
                ScheduleNextMailStep(0.15)
            end
        end
    end

    if not mailState.running then
        return false
    end

    if mailState.windDown and (not hasBuff or (rem ~= nil and rem <= 0)) then
        mailState.buffExpiredStopped = true
        StopBulkMail("|cffff4444Buff expired — mail stopped|r", false)
        print("|cffff4444[SalvagerTracker]|r Arcane Salvager buff expired — AH mail opener stopped.")
        return true
    end

    if not mailState.windDown and hasBuff and rem ~= nil and rem <= BUFF_CUTOFF_SEC then
        mailState.windDown = true
        CancelMailTimer()
        mailState.waitingUpdate = false
        if not mailState.windDownAlerted then
            mailState.windDownAlerted = true
            SafePlayAlert()
            print("|cffffaa00[SalvagerTracker]|r 2:30 left on Arcane Salvager — switched to 1-at-a-time wind-down mode.")
        end
        if RefreshMailUI then RefreshMailUI() end
        StepWindDownLoot()
    end

    return false
end

StepWindDownLoot = function()
    if not (mailState.running and mailState.windDown) then return end
    if not mailState.open or not (MailFrame and MailFrame:IsShown()) then
        StopBulkMail(nil, false)
        return
    end
    if CheckMailBuffState() then return end

    local hasBuff = SafeHasSalvagerBuff()
    local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil
    if not hasBuff or rem == nil or rem <= 3 then
        if RefreshMailUI then RefreshMailUI() end
        return
    end

    if (mailState.inFlightUntil or 0) > GetTime() then
        return
    end

    if #deState.queue > 1 then
        mailState.pausedFull = false
        if RefreshMailUI then RefreshMailUI() end
        return
    end

    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    local freeSlots = CountFreeNormalSlots()
    if freeSlots <= keepFree then
        mailState.pausedFull = true
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    mailState.pausedFull = false

    local mailIdx, attachIdx = FindNextBoughtMail(true)
    if not mailIdx or not TakeInboxItem then
        StopBulkMail("|cff00ff00Finished — no bought mail left|r", false)
        return
    end

    local now = GetTime()
    mailState.inFlightUntil = now + 1.5
    mailState.lastLootAt = now
    mailState.sawInboxUpdate = false
    TakeInboxItem(mailIdx, attachIdx)
    mailState.lootedCount = (mailState.lootedCount or 0) + 1
    if RefreshMailUI then RefreshMailUI() end

    CancelMailTimer()
    if C_Timer and C_Timer.NewTimer then
        mailState.timer = C_Timer.NewTimer(1.55, function()
            mailState.timer = nil
            mailState.inFlightUntil = 0
            if mailState.running and mailState.windDown then
                StepWindDownLoot()
            end
            if RefreshMailUI then RefreshMailUI() end
        end)
    end
end

local function StepBulkMailLoot()
    mailState.timer = nil
    if not mailState.running then return end
    if not mailState.open or not (MailFrame and MailFrame:IsShown()) then
        StopBulkMail(nil, false)
        return
    end
    if CheckMailBuffState() then return end
    if mailState.windDown then
        StepWindDownLoot()
        return
    end

    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    local freeSlots = CountFreeNormalSlots()
    if freeSlots <= keepFree then
        mailState.pausedFull = true
        mailState.waitingUpdate = false
        mailState.statusNote = string.format("|cffffaa00Paused (%d/%d free slots — DE items to resume)|r", freeSlots, keepFree)
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    mailState.pausedFull = false

    local mailIdx, attachIdx = FindNextBoughtMail(false)
    if not mailIdx or not TakeInboxItem then
        StopBulkMail("|cff00ff00Finished — no bought mail left|r", false)
        return
    end

    mailState.waitingUpdate = true
    mailState.statusNote = nil
    TakeInboxItem(mailIdx, attachIdx)
    mailState.lootedCount = (mailState.lootedCount or 0) + 1
    if RefreshMailUI then RefreshMailUI() end

    if C_Timer and C_Timer.NewTimer then
        mailState.timer = C_Timer.NewTimer(0.45, function()
            mailState.waitingUpdate = false
            StepBulkMailLoot()
        end)
    end
end

ScheduleNextMailStep = function(delaySec)
    CancelMailTimer()
    if not mailState.running or mailState.windDown then return end
    if C_Timer and C_Timer.NewTimer then
        mailState.timer = C_Timer.NewTimer(delaySec or 0.35, StepBulkMailLoot)
    else
        StepBulkMailLoot()
    end
end

local function TakeOneBoughtMailItem()
    if not mailState.open or not (MailFrame and MailFrame:IsShown()) then
        print("|cffffaa00[SalvagerTracker]|r Open the Mailbox first.")
        return
    end
    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    local freeSlots = CountFreeNormalSlots()
    if freeSlots <= keepFree then
        mailState.statusNote = string.format("|cffffaa00Need >%d free slots (%d free now)|r", keepFree, freeSlots)
        print(string.format("|cffffaa00[SalvagerTracker]|r Keeping %d free bag slots (%d free now) — DE an item first.", keepFree, freeSlots))
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    local mailIdx, attachIdx, link = FindNextBoughtMail(true)
    if not mailIdx or not TakeInboxItem then
        mailState.statusNote = "|cffaaaaaaNo bought AH mail waiting|r"
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    mailState.statusNote = "|cff00ff00Looted 1 item:|r " .. (link or "AH item")
    TakeInboxItem(mailIdx, attachIdx)
    if RefreshMailUI then RefreshMailUI() end
end

------------------------------------------------------------
-- 5. Panel Construction (SalvagerTrackerDEFrame & Never DE Popup)
------------------------------------------------------------
do
    local deFrame = CreateFrame("Frame", "SalvagerTrackerDEFrame", UIParent, "BackdropTemplate")
    deFrame:SetSize(446, 480)
    deFrame:SetPoint("CENTER")
    deFrame:SetFrameStrata("DIALOG")
    deFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    deFrame:SetMovable(true)
    deFrame:EnableMouse(true)
    deFrame:RegisterForDrag("LeftButton")
    deFrame:SetScript("OnDragStart", deFrame.StartMoving)
    deFrame:SetScript("OnDragStop", deFrame.StopMovingOrSizing)
    deFrame:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerDEFrame")
    end
    ui.frame = deFrame

    local closeBtn = CreateFrame("Button", nil, deFrame, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -4, -4)

    local titleFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    titleFS:SetPoint("TOP", 0, -14)
    titleFS:SetText("DE Queue & AH Mail")

    local buffStatusFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    buffStatusFS:SetPoint("TOP", 0, -36)
    buffStatusFS:SetText("Arcane Salvager: Checking...")
    ui.buffStatusText = buffStatusFS

    local buffLockCheck = CreateFrame("CheckButton", "SalvagerTrackerDEBuffLockCheck", deFrame, "UICheckButtonTemplate")
    buffLockCheck:SetPoint("TOPLEFT", 14, -56)
    local buffLockText = _G[buffLockCheck:GetName() .. "Text"]
    if buffLockText then
        buffLockText:SetText("Lock without Arcane Salvager buff")
    end
    ui.buffLockCheck = buffLockCheck

    local neverListBtn = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    neverListBtn:SetSize(96, 22)
    neverListBtn:SetPoint("TOPRIGHT", -16, -60)
    neverListBtn:SetText("Never List (0)")
    ui.neverListBtn = neverListBtn

    local scrollCheck = CreateFrame("CheckButton", "SalvagerTrackerDEScrollCheck", deFrame, "UICheckButtonTemplate")
    scrollCheck:SetPoint("TOPLEFT", 14, -82)
    local scrollCheckText = _G[scrollCheck:GetName() .. "Text"]
    if scrollCheckText then
        scrollCheckText:SetText("Scroll to Disenchant (mouse wheel over window)")
    end
    ui.scrollCheck = scrollCheck

    local function MakeColHeader(x, width, align, text)
        local fs = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", x, -114)
        fs:SetWidth(width)
        fs:SetJustifyH(align)
        fs:SetText(text)
        return fs
    end

    MakeColHeader(20,  250, "LEFT",  "Queued Item (R-Click = Never DE)")
    MakeColHeader(276, 42,  "RIGHT", "iLvl")
    MakeColHeader(324, 100, "RIGHT", "Est. DE")

    local listBg = CreateFrame("Frame", nil, deFrame, "BackdropTemplate")
    listBg:SetPoint("TOPLEFT", 14, -130)
    listBg:SetSize(418, 196)
    listBg:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    listBg:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
    listBg:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)
    listBg:EnableMouseWheel(true)
    listBg:SetScript("OnMouseWheel", function(_, delta)
        EnsureDEDB()
        if SalvagerTrackerDB.deScrollToDE then return end
        local maxOffset = math.max(0, #deState.queue - MAX_VISIBLE_ROWS)
        deState.scrollOffset = math.max(0, math.min(maxOffset, deState.scrollOffset - delta))
        RefreshDEUI()
    end)
    ui.listBg = listBg

    local emptyFS = listBg:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyFS:SetPoint("CENTER")
    emptyFS:SetText("No disenchantable Uncommon gear (ilvl 26-65) in bags.")
    ui.emptyText = emptyFS

    for i = 1, MAX_VISIBLE_ROWS do
        local rowBtn = CreateFrame("Button", nil, listBg)
        rowBtn:SetSize(404, 22)
        rowBtn:SetPoint("TOPLEFT", 7, -8 - ((i - 1) * 23))
        rowBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

        local hlTex = rowBtn:CreateTexture(nil, "HIGHLIGHT")
        hlTex:SetAllPoints()
        hlTex:SetColorTexture(1.0, 1.0, 1.0, 0.10)

        local nextTex = rowBtn:CreateTexture(nil, "BACKGROUND")
        nextTex:SetAllPoints()
        nextTex:SetColorTexture(0.2, 0.8, 0.2, 0.14)
        nextTex:Hide()
        rowBtn.nextTex = nextTex

        local iconTex = rowBtn:CreateTexture(nil, "ARTWORK")
        iconTex:SetSize(18, 18)
        iconTex:SetPoint("LEFT", 2, 0)
        rowBtn.iconTex = iconTex

        local nameFS = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nameFS:SetPoint("LEFT", iconTex, "RIGHT", 6, 0)
        nameFS:SetWidth(232)
        nameFS:SetJustifyH("LEFT")
        rowBtn.nameFS = nameFS

        local ilvlFS = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ilvlFS:SetPoint("LEFT", 262, 0)
        ilvlFS:SetWidth(42)
        ilvlFS:SetJustifyH("RIGHT")
        rowBtn.ilvlFS = ilvlFS

        local evFS = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        evFS:SetPoint("LEFT", 310, 0)
        evFS:SetWidth(92)
        evFS:SetJustifyH("RIGHT")
        rowBtn.evFS = evFS

        rowBtn:SetScript("OnEnter", function(self)
            UpdateScrollBinding()
            local d = self.entry
            if not d then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetBagItem then
                GameTooltip:SetBagItem(d.bag, d.slot)
            elseif d.link and GameTooltip.SetHyperlink then
                GameTooltip:SetHyperlink(d.link)
            end
            GameTooltip:Show()
        end)
        rowBtn:SetScript("OnLeave", function()
            GameTooltip:Hide()
            UpdateScrollBinding()
        end)
        rowBtn:SetScript("OnClick", function(self, mouseButton)
            local d = self.entry
            if not d then return end
            if mouseButton == "RightButton" then
                EnsureDEDB()
                SalvagerTrackerDB.deNeverList[d.id] = d.name or true
                if deState.preferredGuid == d.guid then
                    deState.preferredGuid = nil
                end
                print(string.format("|cffffaa00[SalvagerTracker]|r Added %s to Never DE list.", d.link or d.name or ("Item #" .. d.id)))
                ScanDisenchantQueue()
                UpdateSecureDEButton()
                RefreshDEUI()
                RefreshNeverUI()
            else
                deState.preferredGuid = d.guid
                ScanDisenchantQueue()
                UpdateSecureDEButton()
                RefreshDEUI()
            end
        end)

        rowBtn:Hide()
        ui.rows[i] = rowBtn
    end

    -- Secure Disenchant Button
    local deBtn = CreateFrame("Button", "SalvagerTrackerDEButton", deFrame, "SecureActionButtonTemplate, UIPanelButtonTemplate")
    deBtn:SetSize(418, 28)
    deBtn:SetPoint("TOPLEFT", listBg, "BOTTOMLEFT", 0, -8)
    deBtn:RegisterForClicks("AnyUp", "AnyDown")
    deBtn:SetAttribute("useOnKeyDown", false)
    deBtn:SetText("Queue is empty")
    deBtn:Disable()
    ui.deBtn = deBtn

    deBtn:SetScript("PreClick", function(self, _, down)
        if down then return end
        deState.preArmed = nil
        if InCombat() then return end
        if IsCastBusy() or (LootFrame and LootFrame:IsShown()) or (SpellIsTargeting and SpellIsTargeting()) then
            DisarmButton(self)
            return
        end
        if SalvagerTrackerDB.deRequireBuff and not SafeHasSalvagerBuff() then
            DisarmButton(self)
            return
        end
        local top = deState.armed or deState.queue[1]
        if not (top and IsSlotSafeTarget(top.bag, top.slot, top.guid)) then
            ScanDisenchantQueue()
            top = deState.queue[1]
        end
        if top and IsSlotSafeTarget(top.bag, top.slot, top.guid)
            and self:GetAttribute("type") == "spell"
            and self:GetAttribute("target-bag") == top.bag
            and self:GetAttribute("target-slot") == top.slot then
            deState.preArmed = top
        else
            DisarmButton(self)
        end
    end)

    deBtn:SetScript("PostClick", function(self, _, down)
        if down then return end
        if deState.preArmed then
            deState.lastClick = {
                guid = deState.preArmed.guid,
                bag = deState.preArmed.bag,
                slot = deState.preArmed.slot,
                id = deState.preArmed.id,
                link = deState.preArmed.link,
                at = GetTime(),
            }
            deState.preArmed = nil
        end
    end)

    deBtn:SetScript("OnEnter", function(self)
        UpdateScrollBinding()
        local top = deState.queue[1]
        if top then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Next Disenchant", 1, 1, 1)
            GameTooltip:AddLine(string.format("%s (iLvl %d) — Est. %s", top.link or top.name, top.ilvl or 0, SafeFormatMoney(top.ev or 0)), 0.85, 0.85, 0.85, true)
            GameTooltip:Show()
        end
    end)
    deBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
        UpdateScrollBinding()
    end)

    -- Divider above AH Mail Strip
    local mailDiv = deFrame:CreateTexture(nil, "ARTWORK")
    mailDiv:SetColorTexture(0.5, 0.5, 0.5, 0.35)
    mailDiv:SetSize(418, 1)
    mailDiv:SetPoint("TOPLEFT", deBtn, "BOTTOMLEFT", 0, -10)

    local mailTitle = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    mailTitle:SetPoint("TOPLEFT", mailDiv, "BOTTOMLEFT", 2, -8)
    mailTitle:SetText("AH Mail Opener")

    local mailStatusFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    mailStatusFS:SetPoint("LEFT", mailTitle, "RIGHT", 10, 0)
    mailStatusFS:SetWidth(300)
    mailStatusFS:SetJustifyH("LEFT")
    mailStatusFS:SetText("|cff888888Mailbox closed|r")
    ui.mailStatusText = mailStatusFS

    local openMailBtn = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    openMailBtn:SetSize(142, 24)
    openMailBtn:SetPoint("TOPLEFT", mailTitle, "BOTTOMLEFT", -2, -10)
    openMailBtn:SetText("Open Bought Mail")
    openMailBtn:Disable()
    ui.openMailBtn = openMailBtn

    local takeOneBtn = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    takeOneBtn:SetSize(74, 24)
    takeOneBtn:SetPoint("LEFT", openMailBtn, "RIGHT", 6, 0)
    takeOneBtn:SetText("Take 1")
    takeOneBtn:Disable()
    ui.takeOneBtn = takeOneBtn

    local keepLbl = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    keepLbl:SetPoint("LEFT", takeOneBtn, "RIGHT", 12, 0)
    keepLbl:SetText("Keep Free:")

    local keepMinus = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    keepMinus:SetSize(22, 22)
    keepMinus:SetPoint("LEFT", keepLbl, "RIGHT", 6, 0)
    keepMinus:SetText("-")

    local keepValFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    keepValFS:SetPoint("LEFT", keepMinus, "RIGHT", 4, 0)
    keepValFS:SetWidth(24)
    keepValFS:SetJustifyH("CENTER")
    keepValFS:SetText("3")
    ui.keepValFS = keepValFS

    local keepPlus = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    keepPlus:SetSize(22, 22)
    keepPlus:SetPoint("LEFT", keepValFS, "RIGHT", 4, 0)
    keepPlus:SetText("+")

    local mailHintFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    mailHintFS:SetPoint("TOPLEFT", openMailBtn, "BOTTOMLEFT", 2, -6)
    mailHintFS:SetWidth(414)
    mailHintFS:SetJustifyH("LEFT")
    mailHintFS:SetText("At 2:30 left switches to 1-at-a-time wind-down; stops on expiration.")

    -- Never DE List Modal Popup
    local nf = CreateFrame("Frame", "SalvagerTrackerDENeverFrame", UIParent, "BackdropTemplate")
    nf:SetSize(340, 290)
    nf:SetPoint("CENTER")
    nf:SetFrameStrata("FULLSCREEN_DIALOG")
    nf:SetFrameLevel(220)
    if nf.SetToplevel then nf:SetToplevel(true) end
    nf:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = false, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    nf:SetBackdropColor(0.06, 0.06, 0.08, 1.0)
    nf:SetMovable(true)
    nf:EnableMouse(true)
    nf:RegisterForDrag("LeftButton")
    nf:SetScript("OnDragStart", nf.StartMoving)
    nf:SetScript("OnDragStop", nf.StopMovingOrSizing)
    nf:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerDENeverFrame")
    end
    ui.neverFrame = nf

    local nfClose = CreateFrame("Button", nil, nf, "UIPanelCloseButton")
    nfClose:SetPoint("TOPRIGHT", -4, -4)

    local nfTitle = nf:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    nfTitle:SetPoint("TOP", 0, -14)
    nfTitle:SetText("Never Disenchant List")

    local nfEmpty = nf:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    nfEmpty:SetPoint("CENTER", 0, 6)
    nfEmpty:SetText("Never DE list is empty.\nRight-click any queued item to add it.")
    ui.neverEmpty = nfEmpty

    local neverScrollOffset = 0
    nf:EnableMouseWheel(true)
    nf:SetScript("OnMouseWheel", function(_, delta)
        local n = #ui.neverItems
        local maxOff = math.max(0, n - 7)
        neverScrollOffset = math.max(0, math.min(maxOff, neverScrollOffset - delta))
        RefreshNeverUI()
    end)

    for i = 1, 7 do
        local row = CreateFrame("Frame", nil, nf)
        row:SetSize(308, 22)
        row:SetPoint("TOPLEFT", 16, -46 - ((i - 1) * 24))

        local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", 2, 0)
        txt:SetWidth(232)
        txt:SetJustifyH("LEFT")
        row.txt = txt

        local remBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        remBtn:SetSize(64, 20)
        remBtn:SetPoint("RIGHT", 0, 0)
        remBtn:SetText("Remove")
        remBtn:SetScript("OnClick", function(self)
            if self.itemID and SalvagerTrackerDB and SalvagerTrackerDB.deNeverList then
                SalvagerTrackerDB.deNeverList[self.itemID] = nil
                ScanDisenchantQueue()
                UpdateSecureDEButton()
                RefreshDEUI()
                RefreshNeverUI()
            end
        end)
        row.remBtn = remBtn
        row:Hide()
        ui.neverRows[i] = row
    end

    local nfClearBtn = CreateFrame("Button", nil, nf, "UIPanelButtonTemplate")
    nfClearBtn:SetSize(96, 24)
    nfClearBtn:SetPoint("BOTTOMLEFT", 16, 14)
    nfClearBtn:SetText("Clear All")
    nfClearBtn:SetScript("OnClick", function()
        EnsureDEDB()
        SalvagerTrackerDB.deNeverList = {}
        neverScrollOffset = 0
        ScanDisenchantQueue()
        UpdateSecureDEButton()
        RefreshDEUI()
        RefreshNeverUI()
    end)

    local nfDoneBtn = CreateFrame("Button", nil, nf, "UIPanelButtonTemplate")
    nfDoneBtn:SetSize(84, 24)
    nfDoneBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    nfDoneBtn:SetText("Done")
    nfDoneBtn:SetScript("OnClick", function() nf:Hide() end)

    RefreshNeverUI = function()
        EnsureDEDB()
        local list = {}
        for id, name in pairs(SalvagerTrackerDB.deNeverList) do
            local resolved = (type(name) == "string" and name ~= "") and name or (SafeGetItemNameAndIcon(id) or ("Item #" .. tostring(id)))
            table.insert(list, { id = id, name = resolved })
        end
        table.sort(list, function(a, b) return a.name < b.name end)
        ui.neverItems = list

        if ui.neverListBtn then
            ui.neverListBtn:SetText(string.format("Never List (%d)", #list))
        end

        if not nf:IsShown() then return end
        local maxOff = math.max(0, #list - 7)
        if neverScrollOffset > maxOff then neverScrollOffset = maxOff end

        if #list == 0 then
            nfEmpty:Show()
        else
            nfEmpty:Hide()
        end
        for i = 1, 7 do
            local row = ui.neverRows[i]
            local entry = list[i + neverScrollOffset]
            if entry then
                row.txt:SetText(string.format("%s  |cff888888(#%d)|r", entry.name, entry.id))
                row.remBtn.itemID = entry.id
                row:Show()
            else
                row.remBtn.itemID = nil
                row:Hide()
            end
        end
    end

    -- Control Callbacks
    buffLockCheck:SetScript("OnClick", function(self)
        EnsureDEDB()
        SalvagerTrackerDB.deRequireBuff = self:GetChecked() and true or false
        UpdateSecureDEButton()
        RefreshDEUI()
    end)

    scrollCheck:SetScript("OnClick", function(self)
        EnsureDEDB()
        SalvagerTrackerDB.deScrollToDE = self:GetChecked() and true or false
        UpdateScrollBinding()
        RefreshDEUI()
    end)

    neverListBtn:SetScript("OnClick", function()
        if nf:IsShown() then
            nf:Hide()
        else
            RefreshNeverUI()
            nf:Show()
        end
    end)

    openMailBtn:SetScript("OnClick", function()
        if not mailState.open then return end
        if mailState.running then
            mailState.windDownAlerted = false
            mailState.buffExpiredStopped = false
            StopBulkMail("|cffffaa00Mail stopped|r", false)
            return
        end
        mailState.windDown = false
        mailState.windDownAlerted = false
        mailState.buffExpiredStopped = false
        mailState.statusNote = nil
        mailState.inFlightUntil = 0
        mailState.sawInboxUpdate = false
        mailState.running = true
        mailState.pausedFull = false
        mailState.waitingUpdate = false
        if CheckMailBuffState() then return end
        RefreshMailUI()
        StepBulkMailLoot()
    end)

    takeOneBtn:SetScript("OnClick", function()
        TakeOneBoughtMailItem()
    end)

    keepMinus:SetScript("OnClick", function()
        EnsureDEDB()
        SalvagerTrackerDB.deKeepFreeSlots = math.max(0, (SalvagerTrackerDB.deKeepFreeSlots or 3) - 1)
        RefreshMailUI()
    end)

    keepPlus:SetScript("OnClick", function()
        EnsureDEDB()
        SalvagerTrackerDB.deKeepFreeSlots = math.min(20, (SalvagerTrackerDB.deKeepFreeSlots or 3) + 1)
        if mailState.running and mailState.pausedFull then
            ScheduleNextMailStep(0.1)
        else
            RefreshMailUI()
        end
    end)

    deFrame:SetScript("OnEnter", UpdateScrollBinding)
    deFrame:SetScript("OnLeave", UpdateScrollBinding)
    deFrame:SetScript("OnShow", function()
        EnsureDEDB()
        buffLockCheck:SetChecked(SalvagerTrackerDB.deRequireBuff)
        scrollCheck:SetChecked(SalvagerTrackerDB.deScrollToDE)
        ScanDisenchantQueue()
        UpdateSecureDEButton()
        RefreshDEUI()
        RefreshNeverUI()
        RefreshMailUI()
        UpdateScrollBinding()
    end)
    deFrame:SetScript("OnHide", function()
        nf:Hide()
        ClearScrollBinding()
    end)

    deFrame:SetScript("OnUpdate", function(_, elapsed)
        deState.hoverAccum = (deState.hoverAccum or 0) + elapsed
        if deState.hoverAccum < 0.15 then return end
        deState.hoverAccum = 0

        if SalvagerTrackerDB and SalvagerTrackerDB.deScrollToDE then
            UpdateScrollBinding()
        end
        if mailState.running or mailState.windDownAlerted then
            CheckMailBuffState()
        end
        -- Refresh Salvager buff countdown header cleanly
        local hasBuff = SafeHasSalvagerBuff()
        local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil
        if hasBuff then
            if rem ~= nil then
                local col = (rem <= BUFF_CUTOFF_SEC) and "|cffffaa00" or "|cff00ff00"
                buffStatusFS:SetText(string.format("%sSalvager Buff: %s ACTIVE|r", col, FormatClock(rem)))
            else
                buffStatusFS:SetText("|cff00ff00Salvager Buff: ACTIVE|r")
            end
        else
            buffStatusFS:SetText("|cffff3333Salvager Buff: MISSING|r")
        end
    end)
end

RefreshDEUI = function()
    if not ui.frame then return end
    EnsureDEDB()

    if ui.buffLockCheck then ui.buffLockCheck:SetChecked(SalvagerTrackerDB.deRequireBuff) end
    if ui.scrollCheck then ui.scrollCheck:SetChecked(SalvagerTrackerDB.deScrollToDE) end

    local hasBuff = SafeHasSalvagerBuff()
    local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil
    if ui.buffStatusText then
        if hasBuff then
            if rem ~= nil then
                local col = (rem <= BUFF_CUTOFF_SEC) and "|cffffaa00" or "|cff00ff00"
                ui.buffStatusText:SetText(string.format("%sSalvager Buff: %s ACTIVE|r", col, FormatClock(rem)))
            else
                ui.buffStatusText:SetText("|cff00ff00Salvager Buff: ACTIVE|r")
            end
        else
            ui.buffStatusText:SetText("|cffff3333Salvager Buff: MISSING|r")
        end
    end

    local count = #deState.queue
    if count == 0 then
        ui.emptyText:Show()
    else
        ui.emptyText:Hide()
    end

    for i = 1, MAX_VISIBLE_ROWS do
        local rowBtn = ui.rows[i]
        local entry = deState.queue[i + deState.scrollOffset]
        if entry then
            rowBtn.entry = entry
            if entry.icon then
                rowBtn.iconTex:SetTexture(entry.icon)
                rowBtn.iconTex:Show()
            else
                rowBtn.iconTex:Hide()
            end
            rowBtn.nameFS:SetText("|cff1eff00" .. entry.name .. "|r")
            rowBtn.ilvlFS:SetText(tostring(entry.ilvl or ""))
            rowBtn.evFS:SetText(entry.ev > 0 and SafeFormatMoney(entry.ev) or "|cff888888-|r")
            if (i + deState.scrollOffset) == 1 then
                rowBtn.nextTex:Show()
            else
                rowBtn.nextTex:Hide()
            end
            rowBtn:Show()
        else
            rowBtn.entry = nil
            rowBtn:Hide()
        end
    end

    UpdateSecureDEButton()
    if RefreshNeverUI then RefreshNeverUI() end
end

RefreshMailUI = function()
    if not ui.frame then return end
    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    if ui.keepValFS then
        ui.keepValFS:SetText(tostring(keepFree))
    end

    local mailboxOpen = mailState.open and (MailFrame and MailFrame:IsShown())
    if not mailboxOpen then
        if ui.openMailBtn then
            ui.openMailBtn:Disable()
            ui.openMailBtn:SetText("Open Bought Mail")
        end
        if ui.takeOneBtn then ui.takeOneBtn:Disable() end
        if ui.mailStatusText then
            ui.mailStatusText:SetText(mailState.buffExpiredStopped and "|cffff4444Buff expired — mail stopped|r" or "|cff888888Mailbox closed|r")
        end
        return
    end

    if ui.openMailBtn then
        ui.openMailBtn:Enable()
        ui.openMailBtn:SetText(mailState.running and "Stop Mail" or "Open Bought Mail")
    end
    if ui.takeOneBtn then
        ui.takeOneBtn:Enable()
    end

    if ui.mailStatusText then
        local waiting = CountWaitingBoughtMail()
        local freeSlots = CountFreeNormalSlots()
        if mailState.buffExpiredStopped then
            ui.mailStatusText:SetText("|cffff4444Buff expired — mail stopped|r")
        elseif mailState.running and mailState.windDown then
            if mailState.pausedFull then
                ui.mailStatusText:SetText(string.format("|cffffaa002:30 wind-down paused (%d/%d free slots)|r", freeSlots, keepFree))
            else
                ui.mailStatusText:SetText("|cffffaa002:30 wind-down — waiting for <= 1 in queue|r")
            end
        elseif mailState.running and mailState.pausedFull then
            ui.mailStatusText:SetText(string.format("|cffffaa00Paused (%d/%d free slots · %d waiting)|r", freeSlots, keepFree, waiting))
        elseif mailState.running then
            ui.mailStatusText:SetText(string.format("|cff00ff00Looting (%d waiting · %d free slots)|r", waiting, freeSlots))
        elseif mailState.statusNote then
            ui.mailStatusText:SetText(mailState.statusNote)
        else
            ui.mailStatusText:SetText(string.format("|cff55ccffReady (%d bought waiting · %d free slots)|r", waiting, freeSlots))
        end
    end
end

function ns.ToggleDEFrame()
    if not ui.frame then return end
    if InCombat() then
        print("|cffffaa00[SalvagerTracker]|r Cannot toggle the DE window during combat.")
        return
    end
    if ui.frame:IsShown() then
        ui.frame:Hide()
    else
        ui.frame:Show()
    end
end

------------------------------------------------------------
-- 6. Event Dispatcher (Bags, Buffs, Spellcasts, Combat, Mail)
------------------------------------------------------------
local function IsPlayerDisenchantEvent(unit, spellID)
    if unit ~= "player" then return false end
    if IsSecret(spellID) then return deState.casting end
    if spellID == DISENCHANT_SPELL then return true end
    return false
end

local deEventFrame = CreateFrame("Frame")
for _, ev in ipairs({
    "PLAYER_LOGIN",
    "PLAYER_ENTERING_WORLD",
    "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED",
    "BAG_UPDATE_DELAYED",
    "ITEM_LOCK_CHANGED",
    "PLAYER_EQUIPMENT_CHANGED",
    "UNIT_AURA",
    "UNIT_SPELLCAST_START",
    "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_FAILED_QUIET",
    "UNIT_SPELLCAST_INTERRUPTED",
    "UI_ERROR_MESSAGE",
    "MAIL_SHOW",
    "MAIL_CLOSED",
    "MAIL_INBOX_UPDATE",
}) do
    if ev == "UNIT_AURA" or ev:find("^UNIT_SPELLCAST") then
        if deEventFrame.RegisterUnitEvent then
            pcall(deEventFrame.RegisterUnitEvent, deEventFrame, ev, "player")
        else
            pcall(deEventFrame.RegisterEvent, deEventFrame, ev)
        end
    else
        pcall(deEventFrame.RegisterEvent, deEventFrame, ev)
    end
end

deEventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "PLAYER_LOGIN" then
        EnsureDEDB()
        ScanDisenchantQueue()
        RefreshDEUI()
        RefreshMailUI()

    elseif event == "PLAYER_ENTERING_WORLD" then
        if C_Timer and C_Timer.After then
            C_Timer.After(1.0, function()
                ScanDisenchantQueue()
                RefreshDEUI()
            end)
        end

    elseif event == "PLAYER_REGEN_DISABLED" then
        deState.fighting = true
        ClearScrollBinding()
        if ClearOverrideBindings then
            ClearOverrideBindings(bindOwner)
        end
        if ui.deBtn and not (InCombatLockdown and InCombatLockdown()) then
            DisarmButton(ui.deBtn)
            ui.deBtn:SetText("Wait (In Combat)")
            ui.deBtn:Disable()
        end

    elseif event == "PLAYER_REGEN_ENABLED" then
        deState.fighting = false
        ScanDisenchantQueue()
        RefreshDEUI()
        UpdateScrollBinding()

    elseif event == "BAG_UPDATE_DELAYED" or event == "ITEM_LOCK_CHANGED" or event == "PLAYER_EQUIPMENT_CHANGED" then
        ScanDisenchantQueue()
        RefreshDEUI()
        if mailState.open then
            if event == "BAG_UPDATE_DELAYED" and mailState.running and mailState.windDown then
                if mailState.sawInboxUpdate or (GetTime() - (mailState.lastLootAt or 0)) >= 0.4 then
                    mailState.inFlightUntil = 0
                    CancelMailTimer()
                    StepWindDownLoot()
                end
            elseif mailState.running and not mailState.windDown and mailState.pausedFull
                and CountFreeNormalSlots() > (SalvagerTrackerDB.deKeepFreeSlots or 3) then
                mailState.pausedFull = false
                ScheduleNextMailStep(0.15)
            end
            RefreshMailUI()
        end

    elseif event == "UNIT_AURA" then
        if arg1 == "player" then
            if mailState.running or mailState.windDownAlerted then
                CheckMailBuffState()
            end
            if ui.frame and ui.frame:IsShown() then
                RefreshDEUI()
            end
        end

    elseif event == "UNIT_SPELLCAST_START" then
        if IsPlayerDisenchantEvent(arg1, arg3) then
            deState.casting = true
            deState.castStartedAt = GetTime()
            UpdateSecureDEButton()
        end

    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if IsPlayerDisenchantEvent(arg1, arg3) then
            deState.casting = false
            local c = deState.lastClick
            deState.lastClick = nil
            if c and (GetTime() - (c.at or 0)) <= 12.0 and c.guid then
                deState.doomed[c.guid] = GetTime()
                if deState.preferredGuid == c.guid then
                    deState.preferredGuid = nil
                end
            end
            ScanDisenchantQueue()
            RefreshDEUI()
            if mailState.open and mailState.running and mailState.windDown then
                StepWindDownLoot()
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.2, function()
                    ScanDisenchantQueue()
                    RefreshDEUI()
                    if mailState.open and mailState.running and mailState.windDown then
                        StepWindDownLoot()
                    end
                end)
            end
        end

    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED"
        or event == "UNIT_SPELLCAST_FAILED_QUIET" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if deState.casting or IsPlayerDisenchantEvent(arg1, arg3) then
            deState.casting = false
            ScanDisenchantQueue()
            RefreshDEUI()
        end

    elseif event == "UI_ERROR_MESSAGE" then
        local msg = arg2
        local c = deState.lastClick
        if type(msg) == "string" and not IsSecret(msg) and c and (GetTime() - (c.at or 0)) <= 3.0 then
            if SPELL_FAILED_CANT_BE_DISENCHANTED and msg == SPELL_FAILED_CANT_BE_DISENCHANTED and c.id then
                deState.lastClick = nil
                deState.noDE[c.id] = true
                print(string.format("|cffffaa00[SalvagerTracker]|r Skipped un-disenchantable item: %s.", c.link or ("Item #" .. c.id)))
                ScanDisenchantQueue()
                RefreshDEUI()
            end
        end

    elseif event == "MAIL_SHOW" then
        mailState.open = true
        mailState.buffExpiredStopped = false
        mailState.statusNote = nil
        RefreshMailUI()

    elseif event == "MAIL_CLOSED" then
        mailState.open = false
        StopBulkMail(nil, false)

    elseif event == "MAIL_INBOX_UPDATE" then
        if mailState.open then
            if mailState.running and mailState.windDown then
                mailState.sawInboxUpdate = true
            elseif mailState.running and mailState.waitingUpdate then
                mailState.waitingUpdate = false
                ScheduleNextMailStep(0.38)
            end
            RefreshMailUI()
        end
    end
end)

if ns and ns.sniperHooks then
    table.insert(ns.sniperHooks, function()
        if ui.frame and ui.frame:IsShown() then
            ScanDisenchantQueue()
            RefreshDEUI()
        end
    end)
end
