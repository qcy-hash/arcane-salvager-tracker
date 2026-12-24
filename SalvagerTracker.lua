local ADDON_NAME, ns = ...
ADDON_NAME = ADDON_NAME or "SalvagerTracker"
ns = ns or {}

local function GetAddonVersion()
    local ver
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        ver = C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
    elseif GetAddOnMetadata then
        ver = GetAddOnMetadata(ADDON_NAME, "Version")
    end
    return (type(ver) == "string" and ver ~= "") and ver or "5.0.4"
end

local ADDON_VERSION = GetAddonVersion()
local frame = CreateFrame("Frame", "SalvagerTrackerMainFrame", UIParent, "BackdropTemplate")
local timerTicker = CreateFrame("Frame") -- Always active for background 15m alerts

local SALVAGER_DURATION = 15 * 60 -- 15 minutes in seconds
local ACTIVE_DE_TIMEOUT = 6.0
local MULTI_DROP_WINDOW = 0.5 -- seconds after first drop for a 2nd mat from the same DE

------------------------------------------------------------
-- 1. Enchanting Material IDs & Price Lookup (Auctionator-First)
------------------------------------------------------------
local MATS = {
    -- Dusts
    SOUL_DUST       = 11083,
    VISION_DUST     = 11137,
    DREAM_DUST      = 11176,
    ILLUSION_DUST   = 16204,
    -- Essences (Greater & Lesser)
    L_MAGIC         = 10938,
    G_MAGIC         = 10939,
    L_ASTRAL        = 10998,
    G_ASTRAL        = 11082,
    L_MYSTIC        = 11134,
    G_MYSTIC        = 11135,
    L_NETHER        = 11174,
    G_NETHER        = 11175,
    L_ETERNAL       = 16202,
    G_ETERNAL       = 16203,
    -- Shards
    LG_GLIMMERING   = 11084,
    SM_GLOWING      = 11138,
    LG_GLOWING      = 11139,
    SM_RADIANT      = 11177,
    LG_RADIANT      = 11178,
    SM_BRILLIANT    = 14343,
    LG_BRILLIANT    = 14344,
}

-- Ordered list matching the Google Sheet price table (15 rows for iLvl 26-65 brackets).
-- G_MAGIC (10939) is intentionally excluded to keep the Market Prices table at 15 rows
-- within the 340px column divider; L_MAGIC/G_MAGIC (10938/10939) remain in MATS,
-- MAT_NAMES, LESSER_TO_GREATER, and matScan SCAN_IDS for scanning and valuation fallbacks.
local PRICE_DISPLAY_LIST = {
    { id = MATS.SOUL_DUST,     name = "Soul Dust",              color = "|cffffffff" },
    { id = MATS.VISION_DUST,   name = "Vision Dust",            color = "|cffffffff" },
    { id = MATS.DREAM_DUST,    name = "Dream Dust",             color = "|cffffffff" },
    { id = MATS.ILLUSION_DUST, name = "Illusion Dust",          color = "|cffffffff" },
    { id = MATS.G_ASTRAL,      name = "Greater Astral Ess.",    color = "|cff1eff00" },
    { id = MATS.G_MYSTIC,      name = "Greater Mystic Ess.",    color = "|cff1eff00" },
    { id = MATS.G_NETHER,      name = "Greater Nether Ess.",    color = "|cff1eff00" },
    { id = MATS.G_ETERNAL,     name = "Greater Eternal Ess.",   color = "|cff1eff00" },
    { id = MATS.LG_GLIMMERING, name = "Large Glimmering Shd",   color = "|cff0070dd" },
    { id = MATS.SM_GLOWING,    name = "Small Glowing Shard",    color = "|cff0070dd" },
    { id = MATS.LG_GLOWING,    name = "Large Glowing Shard",    color = "|cff0070dd" },
    { id = MATS.SM_RADIANT,    name = "Small Radiant Shard",    color = "|cff0070dd" },
    { id = MATS.LG_RADIANT,    name = "Large Radiant Shard",    color = "|cff0070dd" },
    { id = MATS.SM_BRILLIANT,  name = "Small Brilliant Shard",  color = "|cff0070dd" },
    { id = MATS.LG_BRILLIANT,  name = "Large Brilliant Shard",  color = "|cff0070dd" },
}

local MAT_NAMES = {
    [11083] = "Soul Dust",            [11137] = "Vision Dust",
    [11176] = "Dream Dust",           [16204] = "Illusion Dust",
    [10938] = "Lesser Magic Ess.",    [10939] = "Greater Magic Ess.",
    [10998] = "Lesser Astral Ess.",   [11082] = "Greater Astral Ess.",
    [11134] = "Lesser Mystic Ess.",   [11135] = "Greater Mystic Ess.",
    [11174] = "Lesser Nether Ess.",   [11175] = "Greater Nether Ess.",
    [16202] = "Lesser Eternal Ess.",  [16203] = "Greater Eternal Ess.",
    [11084] = "Large Glimmering Shd", [11138] = "Small Glowing Shard",
    [11139] = "Large Glowing Shard",  [11177] = "Small Radiant Shard",
    [11178] = "Large Radiant Shard",  [14343] = "Small Brilliant Shard",
    [14344] = "Large Brilliant Shard",
}

-- Lesser -> Greater fallback mapping (1 Lesser = 1/3 Greater)
local LESSER_TO_GREATER = {
    [10938] = 10939,
    [10998] = 11082,
    [11134] = 11135,
    [11174] = 11175,
    [16202] = 16203,
}

local LESSER_ESSENCE_LIST = {
    { id = MATS.L_MAGIC,   name = "Lesser Magic Ess." },
    { id = MATS.L_ASTRAL,  name = "Lesser Astral Ess." },
    { id = MATS.L_MYSTIC,  name = "Lesser Mystic Ess." },
    { id = MATS.L_NETHER,  name = "Lesser Nether Ess." },
    { id = MATS.L_ETERNAL, name = "Lesser Eternal Ess." },
}

-- Level Brackets for Disenchant Tracking
local BRACKETS = {
    { req = "21-25", minLvl = 21, maxLvl = 25, ilvl = "26-30" },
    { req = "26-30", minLvl = 26, maxLvl = 30, ilvl = "31-35" },
    { req = "31-35", minLvl = 31, maxLvl = 35, ilvl = "36-40" },
    { req = "36-40", minLvl = 36, maxLvl = 40, ilvl = "41-45" },
    { req = "41-45", minLvl = 41, maxLvl = 45, ilvl = "46-50" },
    { req = "46-50", minLvl = 46, maxLvl = 50, ilvl = "51-55" },
    { req = "51-55", minLvl = 51, maxLvl = 55, ilvl = "56-60" },
    { req = "56-60", minLvl = 56, maxLvl = 60, ilvl = "61-65" },
}

local BRACKET_ORDER = { "21-25", "26-30", "31-35", "36-40", "41-45", "46-50", "51-55", "56-60", "Other" }

local activePriceSource = "None"
local activeBaselineSource = "Rolling Avg"

local function EnsureDB()
    SalvagerTrackerDB = SalvagerTrackerDB or {}
    SalvagerTrackerDB.history = SalvagerTrackerDB.history or {}
    SalvagerTrackerDB.thresholds = SalvagerTrackerDB.thresholds or { low = 85, high = 120 }
    if not SalvagerTrackerDB.thresholds.low then SalvagerTrackerDB.thresholds.low = 85 end
    if not SalvagerTrackerDB.thresholds.high then SalvagerTrackerDB.thresholds.high = 120 end
    SalvagerTrackerDB.targets = SalvagerTrackerDB.targets or {}
    SalvagerTrackerDB.rollingAvg = SalvagerTrackerDB.rollingAvg or {}
    SalvagerTrackerDB.priceHistory = SalvagerTrackerDB.priceHistory or {}
    SalvagerTrackerDB.bankCache = SalvagerTrackerDB.bankCache or {}
    if type(SalvagerTrackerDB.ahMatPrices) ~= "table" then
        SalvagerTrackerDB.ahMatPrices = { items = {}, lastScan = 0 }
    end
    if type(SalvagerTrackerDB.ahMatPrices.items) ~= "table" then
        SalvagerTrackerDB.ahMatPrices.items = {}
    end
end

local isBankOpen = false

local function GetCharKey()
    local name = UnitName and UnitName("player") or "Unknown"
    local realm = GetRealmName and GetRealmName() or "Realm"
    return name .. "-" .. realm
end

local function SafeGetItemInfo(item)
    if not item then return nil end
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(item)
    elseif GetItemInfo then
        return GetItemInfo(item)
    end
    return nil
end

local function SafeGetItemIcon(itemID)
    if not itemID then return nil end
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    elseif GetItemIcon then
        return GetItemIcon(itemID)
    end
    return nil
end

local function QueryLiveItemCounts(itemID)
    if not itemID then return 0, 0 end
    local okBag, bCount = pcall(function()
        if C_Item and C_Item.GetItemCount then
            return C_Item.GetItemCount(itemID, false)
        elseif GetItemCount then
            return GetItemCount(itemID, false)
        end
        return 0
    end)
    local bagCount = (okBag and type(bCount) == "number") and bCount or 0

    local okTot, tCount = pcall(function()
        if C_Item and C_Item.GetItemCount then
            local ok4, res = pcall(C_Item.GetItemCount, itemID, true, false, true)
            if ok4 and type(res) == "number" then return res end
            return C_Item.GetItemCount(itemID, true)
        elseif GetItemCount then
            local ok4, res = pcall(GetItemCount, itemID, true, false, true)
            if ok4 and type(res) == "number" then return res end
            return GetItemCount(itemID, true)
        end
        return 0
    end)
    local liveTotal = (okTot and type(tCount) == "number") and tCount or 0
    return bagCount, math.max(0, liveTotal - bagCount)
end

local function UpdateBankCache()
    EnsureDB()
    local charKey = GetCharKey()
    SalvagerTrackerDB.bankCache[charKey] = SalvagerTrackerDB.bankCache[charKey] or {}
    local cache = SalvagerTrackerDB.bankCache[charKey]
    for itemID, _ in pairs(MAT_NAMES) do
        local _, liveBank = QueryLiveItemCounts(itemID)
        cache[itemID] = liveBank
    end
end

local function GetOwnedMatCounts(itemID)
    if not itemID then return 0, 0, 0 end
    EnsureDB()
    local bagCount, liveBank = QueryLiveItemCounts(itemID)
    local bankShowing = isBankOpen or (BankFrame and BankFrame:IsShown())
    local charKey = GetCharKey()
    local bankCount = liveBank

    if bankShowing then
        SalvagerTrackerDB.bankCache[charKey] = SalvagerTrackerDB.bankCache[charKey] or {}
        SalvagerTrackerDB.bankCache[charKey][itemID] = liveBank
    elseif bankCount == 0 then
        local charCache = SalvagerTrackerDB.bankCache[charKey]
        if type(charCache) == "table" and type(charCache[itemID]) == "number" then
            bankCount = charCache[itemID]
        end
    end

    return bagCount + bankCount, bagCount, bankCount
end

local function SafeGetItemCount(itemID)
    local totalCount = GetOwnedMatCounts(itemID)
    return totalCount
end

local function GetBracketFromReqLevel(reqLevel)
    if not reqLevel then return "Other" end
    for _, b in ipairs(BRACKETS) do
        if reqLevel >= b.minLvl and reqLevel <= b.maxLvl then
            return b.req
        end
    end
    return "Other"
end

local function GetBracketForItem(itemLinkOrID)
    if not itemLinkOrID then return "Other" end
    local ok, reqLevel = pcall(function()
        return select(5, SafeGetItemInfo(itemLinkOrID))
    end)
    if not ok then return "Other" end
    return GetBracketFromReqLevel(reqLevel)
end

local function SafeGetBagNumSlots(bag)
    local ok, n = pcall(function()
        if C_Container and C_Container.GetContainerNumSlots then
            return C_Container.GetContainerNumSlots(bag)
        elseif GetContainerNumSlots then
            return GetContainerNumSlots(bag)
        end
        return 0
    end)
    return (ok and type(n) == "number") and n or 0
end

local function SafeGetBagItemLink(bag, slot)
    local ok, link = pcall(function()
        if C_Container and C_Container.GetContainerItemLink then
            return C_Container.GetContainerItemLink(bag, slot)
        elseif C_Container and C_Container.GetContainerItemInfo then
            local info = C_Container.GetContainerItemInfo(bag, slot)
            return info and info.hyperlink or nil
        elseif GetContainerItemLink then
            return GetContainerItemLink(bag, slot)
        end
        return nil
    end)
    return (ok and type(link) == "string") and link or nil
end

local function SafeGetBagItemInfo(bag, slot)
    local ok, id, count, locked, link = pcall(function()
        if C_Container and C_Container.GetContainerItemInfo then
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if type(info) == "table" then
                local idStr = (type(info.hyperlink) == "string") and info.hyperlink:match("item:(%d+)") or nil
                local itemID = info.itemID or (idStr and tonumber(idStr) or nil)
                return itemID, info.stackCount or 1, info.isLocked and true or false, info.hyperlink
            end
        elseif GetContainerItemInfo then
            local _, itemCount, isLocked, _, _, _, itemLink, _, _, itemID = GetContainerItemInfo(bag, slot)
            if itemLink or itemID then
                local idStr = (type(itemLink) == "string") and itemLink:match("item:(%d+)") or nil
                local parsedID = itemID or (idStr and tonumber(idStr) or nil)
                return parsedID, itemCount or 1, isLocked and true or false, itemLink
            end
        end
        return nil, 0, false, nil
    end)
    if not ok then
        return nil, 0, false, nil
    end
    return id, count or 0, locked and true or false, link
end

local function SafeGetBagNumFreeSlots(bag)
    local ok, free, family = pcall(function()
        if C_Container and C_Container.GetContainerNumFreeSlots then
            return C_Container.GetContainerNumFreeSlots(bag)
        elseif GetContainerNumFreeSlots then
            return GetContainerNumFreeSlots(bag)
        end
        return 0, 0
    end)
    if not ok then return 0, 0 end
    return (type(free) == "number") and free or 0, (type(family) == "number") and family or 0
end

local function SafeUseContainerItem(bag, slot)
    pcall(function()
        if C_Container and C_Container.UseContainerItem then
            C_Container.UseContainerItem(bag, slot)
        elseif UseContainerItem then
            UseContainerItem(bag, slot)
        end
    end)
end

local GetMaterialSellStatus

local function GetBagDEMaterials(skipSellFlagged, excludedIDs)
    local list = {}
    local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or NUM_TOTAL_EQUIPPED_BAG_SLOTS or 5
    for bag = 0, maxBag do
        local numSlots = SafeGetBagNumSlots(bag)
        for slot = 1, numSlots do
            local link = SafeGetBagItemLink(bag, slot)
            if link then
                local idStr = link:match("item:(%d+)")
                local itemID = idStr and tonumber(idStr) or nil
                if itemID and MAT_NAMES[itemID] and not LESSER_TO_GREATER[itemID] then
                    local skip = (type(excludedIDs) == "table" and excludedIDs[itemID]) and true or false
                    if not skip and skipSellFlagged and GetMaterialSellStatus and GetMaterialSellStatus(itemID) then
                        skip = true
                    end
                    if not skip then
                        table.insert(list, {
                            bag = bag,
                            slot = slot,
                            itemID = itemID,
                            name = MAT_NAMES[itemID],
                        })
                    end
                end
            end
        end
    end
    return list
end

local function StripRandomSuffix(name)
    if not name or name == "" then return "" end
    return (name:gsub("%s+of%s+.*$", "")):lower()
end

local AH_MAT_FRESH_TTL = 24 * 3600

local function GetScannedMatPrice(itemID)
    if not itemID or type(SalvagerTrackerDB) ~= "table" then return 0 end
    local ahData = SalvagerTrackerDB.ahMatPrices
    if type(ahData) ~= "table" or type(ahData.items) ~= "table" then return 0 end
    local rec = ahData.items[itemID]
    if type(rec) == "table" and type(rec.price) == "number" and rec.price > 0
        and type(rec.t) == "number" and (time() - rec.t) < AH_MAT_FRESH_TTL then
        return math.floor(rec.price)
    end
    return 0
end

local function GetRawItemPrice(itemID)
    if not itemID then return 0 end

    local scanned = GetScannedMatPrice(itemID)
    if scanned > 0 then
        activePriceSource = "AH Mat Scan"
        return scanned
    end

    if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
        local price = Auctionator.API.v1.GetAuctionPriceByItemID(ADDON_NAME, itemID)
        if price and price > 0 then
            activePriceSource = "Auctionator"
            return math.floor(price)
        end
    end

    if Auctionator and Auctionator.Database and Auctionator.Database.GetPrice then
        local price = Auctionator.Database:GetPrice(tostring(itemID))
        if price and price > 0 then
            activePriceSource = "Auctionator DB"
            return math.floor(price)
        end
    end

    if Atr_GetAuctionBuyout then
        local itemName = SafeGetItemInfo(itemID)
        if itemName then
            local price = Atr_GetAuctionBuyout(itemName)
            if price and price > 0 then
                activePriceSource = "Auctionator (Legacy)"
                return math.floor(price)
            end
        end
    end

    if TSM_API and TSM_API.GetCustomPriceValue then
        local price = TSM_API.GetCustomPriceValue("DBMinBuyout", "i:" .. itemID)
            or TSM_API.GetCustomPriceValue("DBMarket", "i:" .. itemID)
        if price and price > 0 then
            activePriceSource = "TSM"
            return math.floor(price)
        end
    end

    return 0
end

local function GetMaterialPrice(itemID)
    local p = GetRawItemPrice(itemID)
    if p == 0 and LESSER_TO_GREATER[itemID] then
        p = math.floor(GetRawItemPrice(LESSER_TO_GREATER[itemID]) / 3)
    end
    return p
end

local function UpdateRollingAverage(itemID, currentPrice)
    if not currentPrice or currentPrice <= 0 then return end
    EnsureDB()
    local rec = SalvagerTrackerDB.rollingAvg[itemID]
    if type(rec) ~= "table" or not rec.avg or rec.avg <= 0 then
        SalvagerTrackerDB.rollingAvg[itemID] = { avg = currentPrice, samples = 1 }
    else
        local n = math.min((rec.samples or 1) + 1, 10)
        rec.avg = math.floor(((rec.avg * (n - 1)) + currentPrice) / n + 0.5)
        rec.samples = n
    end
end

local function RecordPriceHistory(itemID, price)
    if not itemID or not price or price <= 0 then return end
    EnsureDB()
    local list = SalvagerTrackerDB.priceHistory[itemID]
    if type(list) ~= "table" then
        list = {}
        SalvagerTrackerDB.priceHistory[itemID] = list
    end
    local now = time()
    local last = list[#list]
    if not last or last.p ~= price or (now - (last.t or 0)) >= 3600 then
        table.insert(list, { t = now, p = price })
        while #list > 500 do
            table.remove(list, 1)
        end
    end
end

local function ResolveAuctionatorDB()
    if Auctionator and Auctionator.Database and type(Auctionator.Database.db) == "table" then
        return Auctionator.Database.db
    end
    if type(AUCTIONATOR_PRICE_DATABASE) == "table" then
        local realm = GetRealmName and GetRealmName() or nil
        local faction = UnitFactionGroup and UnitFactionGroup("player") or nil
        if realm and faction and type(AUCTIONATOR_PRICE_DATABASE[realm .. " " .. faction]) == "table" then
            return AUCTIONATOR_PRICE_DATABASE[realm .. " " .. faction]
        end
        if realm and type(AUCTIONATOR_PRICE_DATABASE[realm]) == "table" then
            return AUCTIONATOR_PRICE_DATABASE[realm]
        end
        for k, v in pairs(AUCTIONATOR_PRICE_DATABASE) do
            if type(v) == "table" and k ~= "__dbversion" then
                if not realm or (type(k) == "string" and k:find(realm, 1, true)) then
                    return v
                end
            end
        end
    end
    return nil
end

local function SeedItemHistoryFromAtrDB(atrDB, itemID, now, scanDay0)
    local entry = atrDB[tostring(itemID)] or atrDB[itemID]
    if type(entry) ~= "table" or type(entry.h) ~= "table" then return end

    local list = SalvagerTrackerDB.priceHistory[itemID]
    if type(list) ~= "table" then
        list = {}
        SalvagerTrackerDB.priceHistory[itemID] = list
    end

    local existingDays = {}
    for _, pt in ipairs(list) do
        if type(pt) == "table" and pt.t then
            existingDays[date("%Y-%m-%d", pt.t)] = true
        end
    end

    local maxDay = nil
    for k, _ in pairs(entry.h) do
        local dayIdx = tonumber(k)
        if dayIdx and (not maxDay or dayIdx > maxDay) then
            maxDay = dayIdx
        end
    end
    if not maxDay then return end

    local added = false
    for k, price in pairs(entry.h) do
        local dayIdx = tonumber(k)
        if dayIdx and type(price) == "number" and price > 0 then
            local dayTs
            if dayIdx > 1000000000 then
                dayTs = dayIdx
            elseif scanDay0 then
                dayTs = math.min(scanDay0 + (dayIdx * 86400) + 43200, now)
            else
                dayTs = now - ((maxDay - dayIdx) * 86400)
            end
            local dayKey = date("%Y-%m-%d", dayTs)
            if not existingDays[dayKey] then
                existingDays[dayKey] = true
                table.insert(list, { t = dayTs, p = math.floor(price), source = "atr" })
                added = true
            end
        end
    end

    if added then
        table.sort(list, function(a, b)
            return (a.t or 0) < (b.t or 0)
        end)
        while #list > 500 do
            table.remove(list, 1)
        end
    end
end

local function SeedPriceHistoryFromAuctionator(targetItemID)
    pcall(function()
        EnsureDB()
        local atrDB = ResolveAuctionatorDB()
        if type(atrDB) ~= "table" then return end

        local now = time()
        local scanDay0 = Auctionator and Auctionator.Constants and type(Auctionator.Constants.SCAN_DAY_0) == "number"
            and Auctionator.Constants.SCAN_DAY_0 or nil

        if targetItemID then
            SeedItemHistoryFromAtrDB(atrDB, targetItemID, now, scanDay0)
        else
            for _, m in ipairs(PRICE_DISPLAY_LIST) do
                SeedItemHistoryFromAtrDB(atrDB, m.id, now, scanDay0)
            end
        end
    end)
end

local function GetMaterialBaseline(itemID)
    EnsureDB()

    -- 1. User-configured manual target price
    local manual = SalvagerTrackerDB.targets[itemID]
    if manual and manual > 0 then
        return manual, "Custom"
    end

    -- 2. TSM dbmarket (14-day), with dbhistorical fallback
    if TSM_API and TSM_API.GetCustomPriceValue then
        local market = TSM_API.GetCustomPriceValue("dbmarket", "i:" .. itemID)
        if market and market > 0 then
            activeBaselineSource = "TSM dbmarket"
            return math.floor(market), "TSM"
        end
        local hist = TSM_API.GetCustomPriceValue("dbhistorical", "i:" .. itemID)
        if hist and hist > 0 then
            activeBaselineSource = "TSM dbhistorical"
            return math.floor(hist), "TSM"
        end
    end

    -- 3. Saved rolling average
    local rec = SalvagerTrackerDB.rollingAvg[itemID]
    if type(rec) == "table" and rec.avg and rec.avg > 0 then
        return rec.avg, "Avg"
    end

    return 0, "None"
end

-- Shared BANK SELL REMINDER rule: live AH price is strictly above baseline
GetMaterialSellStatus = function(itemID)
    if not itemID then return false, 0, 0, 0, "None" end
    local p = GetMaterialPrice(itemID)
    if not p or p <= 0 then
        return false, 0, 0, 0, "None"
    end
    local baseline, baselineSrc = GetMaterialBaseline(itemID)
    if not baseline or baseline <= 0 or p <= baseline then
        return false, 0, p, baseline or 0, baselineSrc or "None"
    end
    local abovePct = math.floor((((p / baseline) * 100) - 100) + 0.5)
    return true, abovePct, p, baseline, baselineSrc
end

local function GetSalvagerCraftCost()
    local vision = GetMaterialPrice(MATS.VISION_DUST)
    local lNether = GetMaterialPrice(MATS.L_NETHER)
    return (2 * vision) + lNether
end

local function FormatMoney(copper)
    local neg = copper < 0
    copper = math.floor(math.abs(copper) + 0.5)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local str = ""
    if g > 0 then str = str .. g .. "|cffffd700g|r " end
    if g > 0 or s > 0 then str = str .. s .. "|cffc7c7cfs|r " end
    str = str .. c .. "|cffeda55fc|r"
    return (neg and "|cffff4444-" or "") .. str .. (neg and "|r" or "")
end

local function FormatSilver(copper)
    return string.format("%.2fs", copper / 100)
end

local function FormatSignedSilver(copper)
    local sign = copper >= 0 and "+" or "-"
    return string.format("%s%.2fs", sign, math.abs(copper) / 100)
end

local function FormatTime(seconds)
    seconds = math.max(0, math.floor(seconds + 0.5))
    local m = math.floor(seconds / 60)
    local s = seconds % 60
    return string.format("%02d:%02d", m, s)
end

local function PlayAlertSound()
    if PlaySound then
        pcall(PlaySound, 8959)
    end
end

local function PlaySoundMaster(soundID)
    if not PlaySound then return end
    local ok = pcall(PlaySound, soundID, "Master")
    if not ok then
        pcall(PlaySound, soundID)
    end
end

local function PlayMissingBuffAlarm()
    PlaySoundMaster(8959)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.35, function()
            PlaySoundMaster(8960)
        end)
    end
end

local session
local GetSessionElapsed

local function HasSalvagerBuff(forceCheck)
    if not forceCheck and not (session and session.active) then
        return false, false
    end
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
        local okSec, sec = pcall(C_Secrets.ShouldAurasBeSecret)
        if okSec and sec then
            return false, true
        end
    end

    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, 1283701)
        if not ok then
            return false, true
        end
        if aura ~= nil then
            if issecretvalue and issecretvalue(aura) then
                return false, true
            end
            if type(aura) == "table" then
                local spellId = aura.spellId
                if issecretvalue and issecretvalue(spellId) then
                    return false, true
                end
                if spellId == 1283701 then
                    return true, false
                end
            end
        end
    end

    local sawSecret = false
    for i = 1, 200 do
        local name, spellId
        if C_UnitAuras and C_UnitAuras.GetBuffDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetBuffDataByIndex, "player", i)
            if not ok then
                return false, true
            end
            if not aura then break end
            if issecretvalue and issecretvalue(aura) then
                sawSecret = true
                break
            end
            if type(aura) == "table" then
                name = aura.name
                spellId = aura.spellId
            end
        elseif UnitBuff then
            local ok, n = pcall(UnitBuff, "player", i)
            if not ok then
                return false, true
            end
            if not n then break end
            name = n
        else
            break
        end
        if not (issecretvalue and issecretvalue(spellId)) and spellId == 1283701 then
            return true, false
        end
        if issecretvalue and issecretvalue(name) then
            sawSecret = true
        elseif type(name) == "string" then
            local lower = name:lower()
            if lower:find("boosted disenchanting", 1, true) or lower:find("arcane salvager", 1, true) then
                return true, false
            end
        end
    end
    return false, sawSecret
end

local function GetSalvagerBuffRemaining(forceCheck)
    if not forceCheck and not (session and session.active) then
        return nil, false
    end
    local aurasUnreadable = false
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
        local okSec, sec = pcall(C_Secrets.ShouldAurasBeSecret)
        if okSec and sec then
            aurasUnreadable = true
        end
    end

    local function readExp(aura)
        if type(aura) ~= "table" or (issecretvalue and issecretvalue(aura)) then return nil end
        local exp = aura.expirationTime
        if type(exp) == "number" and not (issecretvalue and issecretvalue(exp)) and exp > 0 then
            return math.max(0, exp - GetTime())
        end
        return nil
    end

    if not aurasUnreadable and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, 1283701)
        if not ok then
            aurasUnreadable = true
        elseif aura then
            local rem = readExp(aura)
            if rem ~= nil then return rem end
        end
    end

    if not aurasUnreadable then
        for i = 1, 200 do
            local name, expTime, spellId
            if C_UnitAuras and C_UnitAuras.GetBuffDataByIndex then
                local ok, aura = pcall(C_UnitAuras.GetBuffDataByIndex, "player", i)
                if not ok then
                    aurasUnreadable = true
                    break
                end
                if not aura then break end
                if issecretvalue and issecretvalue(aura) then
                    aurasUnreadable = true
                    break
                end
                if type(aura) == "table" then
                    name = aura.name
                    expTime = aura.expirationTime
                    spellId = aura.spellId
                end
            elseif UnitBuff then
                local ok, n, _, _, _, _, e = pcall(UnitBuff, "player", i)
                if not ok then
                    aurasUnreadable = true
                    break
                end
                if not n then break end
                name = n
                expTime = e
            else
                break
            end
            local matched = false
            if not (issecretvalue and issecretvalue(spellId)) and spellId == 1283701 then
                matched = true
            elseif type(name) == "string" and not (issecretvalue and issecretvalue(name)) then
                local lower = name:lower()
                if lower:find("boosted disenchanting", 1, true) or lower:find("arcane salvager", 1, true) then
                    matched = true
                end
            end
            if matched then
                if type(expTime) == "number" and not (issecretvalue and issecretvalue(expTime)) and expTime > 0 then
                    return math.max(0, expTime - GetTime())
                end
                break
            end
        end
    end

    local hasBuff, unreadable = HasSalvagerBuff(forceCheck)
    if (hasBuff or (unreadable and session.hadSalvagerBuff)) and session.active and session.includeSalvager and session.startTime then
        return math.max(0, SALVAGER_DURATION - GetSessionElapsed())
    end
    return nil, false
end

local function CopyMatsTable(mats)
    local copy = {}
    if type(mats) == "table" then
        for k, v in pairs(mats) do
            copy[k] = v
        end
    end
    return copy
end

local function CopyBracketsTable(brackets)
    local copy = {}
    if type(brackets) == "table" then
        for k, bs in pairs(brackets) do
            if type(bs) == "table" then
                copy[k] = {
                    items = bs.items or 0,
                    spend = bs.spend or 0,
                    grossValue = bs.grossValue or 0,
                }
            end
        end
    end
    return copy
end

------------------------------------------------------------
-- 2. Session State, Unified FIFO Queue & Bracket Stats
------------------------------------------------------------
session = {
    active = false,
    itemsBought = 0,
    mailSpend = 0,
    salvagerCost = 0,
    includeSalvager = true,
    mats = {},
    mailQueue = {},    -- unified FIFO array of { itemID, name, baseName, cost, bracket }
    bracketStats = {}, -- bracketName -> { items, spend, grossValue }
    deQueue = {},      -- FIFO queue of { bracket, cost, timestamp, firstLootTime }
    pendingLoot = {},  -- buffer if CHAT_MSG_LOOT arrives before BAG_UPDATE_DELAYED
    startTime = nil,
    elapsed = 0,
    warned2m = false,
    warned1m = false,
    warned0m = false,
    hadSalvagerBuff = false,
    lastBuffSoundWarn = nil,
    lastBuffChatWarn = nil,
}

local BUFF_SOUND_THROTTLE = 2.5
local BUFF_CHAT_THROTTLE = 9.0

local function ResetSession()
    session.active = false
    session.itemsBought = 0
    session.mailSpend = 0
    session.salvagerCost = 0
    session.mats = {}
    session.mailQueue = {}
    session.bracketStats = {}
    session.deQueue = {}
    session.pendingLoot = {}
    session.startTime = nil
    session.elapsed = 0
    session.warned2m = false
    session.warned1m = false
    session.warned0m = false
    session.hadSalvagerBuff = false
    session.lastBuffSoundWarn = nil
    session.lastBuffChatWarn = nil
end

local function ResetTimerOnly()
    session.elapsed = 0
    session.warned2m = false
    session.warned1m = false
    session.warned0m = false
    if session.active then
        if session.includeSalvager then
            session.startTime = HasSalvagerBuff(true) and GetTime() or nil
        else
            session.startTime = GetTime()
        end
    else
        session.startTime = nil
    end
end

GetSessionElapsed = function()
    if session.active and session.startTime then
        return GetTime() - session.startTime
    end
    return session.elapsed or 0
end

local function GetTotalDisenchantedItems(bracketsTbl)
    local tbl = bracketsTbl or session.bracketStats
    local total = 0
    if type(tbl) == "table" then
        for _, bs in pairs(tbl) do
            total = total + (bs.items or 0)
        end
    end
    return total
end

local function GetBracketMetricsFromData(bracketsTbl, bracketName, totalDEItems, activeSalvCost)
    if type(bracketsTbl) ~= "table" then return nil end
    local bs = bracketsTbl[bracketName]
    if not bs or (bs.items or 0) <= 0 then return nil end

    local salvShare = (totalDEItems > 0) and math.floor(((activeSalvCost or 0) * (bs.items / totalDEItems)) + 0.5) or 0
    local spend = (bs.spend or 0) + salvShare
    local netReturn = math.floor((bs.grossValue or 0) * 0.95)
    local netProfit = netReturn - spend
    local spendPerItem = spend / bs.items
    local netPerItem = netReturn / bs.items
    local profitPerItem = netProfit / bs.items

    return {
        items = bs.items,
        spend = spend,
        grossValue = bs.grossValue or 0,
        netReturn = netReturn,
        netProfit = netProfit,
        spendPerItem = spendPerItem,
        netPerItem = netPerItem,
        profitPerItem = profitPerItem,
    }
end

local function GetBracketMetrics(bracketName, totalDEItems)
    local activeSalvCost = session.includeSalvager and session.salvagerCost or 0
    return GetBracketMetricsFromData(session.bracketStats, bracketName, totalDEItems, activeSalvCost)
end

local function DetectPrimaryBracketFromData(bracketsTbl, matsTbl)
    local bestBracket, bestCount = nil, 0
    if type(bracketsTbl) == "table" then
        for _, bName in ipairs(BRACKET_ORDER) do
            local bs = bracketsTbl[bName]
            if bs and (bs.items or 0) > bestCount then
                bestBracket = bName
                bestCount = bs.items
            end
        end
    end
    if bestBracket then return bestBracket end

    matsTbl = matsTbl or {}
    local soul = matsTbl[MATS.SOUL_DUST] or 0
    local vision = matsTbl[MATS.VISION_DUST] or 0
    local dream = matsTbl[MATS.DREAM_DUST] or 0
    local illusion = matsTbl[MATS.ILLUSION_DUST] or 0

    local best, count = "Mixed", 0
    if soul > count then best, count = "21-30", soul end
    if vision > count then
        best = (matsTbl[MATS.L_NETHER] or 0) > (matsTbl[MATS.G_MYSTIC] or 0) and "36-40" or "31-35"
        count = vision
    end
    if dream > count then
        best = (matsTbl[MATS.L_ETERNAL] or 0) > (matsTbl[MATS.G_NETHER] or 0) and "46-50" or "41-45"
        count = dream
    end
    if illusion > count then best, count = "51-60", illusion end
    return best
end

local function DetectPrimaryBracket()
    return DetectPrimaryBracketFromData(session.bracketStats, session.mats)
end

local function ComputeMatsGrossValue(matsTbl)
    local gross = 0
    if type(matsTbl) == "table" then
        for itemID, count in pairs(matsTbl) do
            gross = gross + (GetMaterialPrice(itemID) * count)
        end
    end
    return gross
end

local function ComputeBankedMatsValue()
    local grossTotal = 0
    local breakdown = {}
    for itemID, name in pairs(MAT_NAMES) do
        local _, _, bankCount = GetOwnedMatCounts(itemID)
        if bankCount > 0 then
            local unitPrice = GetMaterialPrice(itemID)
            local val = bankCount * unitPrice
            grossTotal = grossTotal + val
            table.insert(breakdown, {
                id = itemID,
                name = name,
                count = bankCount,
                value = val,
            })
        end
    end
    table.sort(breakdown, function(a, b)
        if a.value ~= b.value then
            return a.value > b.value
        end
        return (a.name or "") < (b.name or "")
    end)
    return grossTotal, math.floor(grossTotal * 0.95), breakdown
end

local function GetHistoryEntryMetrics(entry)
    local items = entry.items or 0
    local spend = entry.spend or 0
    local mailSpend = entry.mailSpend or spend
    local salvagerCost = entry.salvagerCost or 0
    local grossMats = entry.grossMats
    if not grossMats then
        grossMats = ComputeMatsGrossValue(entry.mats)
    end
    local netMats = entry.netMats or math.floor(grossMats * 0.95)
    local profit = netMats - spend
    local roi = (spend > 0) and ((profit / spend) * 100) or 0
    local bracket = entry.bracket or DetectPrimaryBracketFromData(entry.brackets, entry.mats)

    return {
        timestamp = entry.timestamp or "",
        duration = entry.duration or "--:--",
        bracket = bracket,
        items = items,
        mailSpend = mailSpend,
        salvagerCost = salvagerCost,
        spend = spend,
        grossMats = grossMats,
        netMats = netMats,
        profit = profit,
        roi = roi,
        mats = entry.mats or {},
        brackets = entry.brackets or {},
    }
end

------------------------------------------------------------
-- 3. UI Construction (Movable, 3 Tabs)
------------------------------------------------------------
frame:SetSize(800, 540)
frame:SetPoint("CENTER")
frame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 24,
    insets = { left = 6, right = 6, top = 6, bottom = 6 }
})
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:Hide()
if UISpecialFrames then
    local found = false
    for _, name in ipairs(UISpecialFrames) do
        if name == "SalvagerTrackerMainFrame" then
            found = true
            break
        end
    end
    if not found then
        table.insert(UISpecialFrames, "SalvagerTrackerMainFrame")
    end
end

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
title:SetPoint("TOP", 0, -14)
title:SetText("Disenchanting Suite  |cff888888v" .. ADDON_VERSION .. "|r")

local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", -4, -4)

-- Tab Buttons
local tabSniperBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
tabSniperBtn:SetSize(116, 24)
tabSniperBtn:SetPoint("TOPLEFT", 16, -40)
tabSniperBtn:SetText("Market Prices")

local tabSessionBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
tabSessionBtn:SetSize(116, 24)
tabSessionBtn:SetPoint("LEFT", tabSniperBtn, "RIGHT", 6, 0)
tabSessionBtn:SetText("Batch Session")

local tabHistoryBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
tabHistoryBtn:SetSize(78, 24)
tabHistoryBtn:SetPoint("LEFT", tabSessionBtn, "RIGHT", 6, 0)
tabHistoryBtn:SetText("History")

local deMailBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
deMailBtn:SetSize(82, 24)
deMailBtn:SetPoint("LEFT", tabHistoryBtn, "RIGHT", 6, 0)
deMailBtn:SetText("DE / Mail")

do
    local auctionsBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    auctionsBtn:SetSize(78, 24)
    auctionsBtn:SetPoint("LEFT", deMailBtn, "RIGHT", 6, 0)
    auctionsBtn:SetText("Auctions")
    auctionsBtn:SetScript("OnClick", function()
        if ns.ToggleAuctionFrame then
            ns.ToggleAuctionFrame()
        else
            print("[Disenchanting Suite] Auctioning module is not loaded.")
        end
    end)
end

local scanMatsBtn = CreateFrame("Button", "SalvagerTrackerScanMatsButton", frame, "UIPanelButtonTemplate")
scanMatsBtn:SetSize(106, 24)
scanMatsBtn:SetPoint("TOPRIGHT", -16, -40)
scanMatsBtn:SetText("Open AH")
scanMatsBtn:Disable()

local matScanAgeText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
matScanAgeText:SetPoint("RIGHT", scanMatsBtn, "LEFT", -8, 0)
matScanAgeText:SetWidth(114)
matScanAgeText:SetJustifyH("RIGHT")
matScanAgeText:SetText("")

-- Containers
local sniperPanel = CreateFrame("Frame", nil, frame)
sniperPanel:SetPoint("TOPLEFT", 16, -72)
sniperPanel:SetPoint("BOTTOMRIGHT", -16, 16)

local sessionPanel = CreateFrame("Frame", nil, frame)
sessionPanel:SetPoint("TOPLEFT", 16, -72)
sessionPanel:SetPoint("BOTTOMRIGHT", -16, 16)
sessionPanel:Hide()

local historyPanel = CreateFrame("Frame", nil, frame)
historyPanel:SetPoint("TOPLEFT", 16, -72)
historyPanel:SetPoint("BOTTOMRIGHT", -16, 16)
historyPanel:Hide()

-- Left Column: Live Material Prices + Alert Badge
local matHeaderName = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
matHeaderName:SetPoint("TOPLEFT", 4, 0)
matHeaderName:SetText("Enchanting Material")

local matHeaderPrice = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
matHeaderPrice:SetPoint("TOPLEFT", 164, 0)
matHeaderPrice:SetWidth(68)
matHeaderPrice:SetJustifyH("RIGHT")
matHeaderPrice:SetText("AH Price")

local matHeaderAlert = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
matHeaderAlert:SetPoint("TOPLEFT", 240, 0)
matHeaderAlert:SetWidth(92)
matHeaderAlert:SetJustifyH("LEFT")
matHeaderAlert:SetText("Signal")

local OpenPriceGraph
local matRows = {}
for i, m in ipairs(PRICE_DISPLAY_LIST) do
    local y = -20 * i - 2
    local nameFS = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nameFS:SetPoint("TOPLEFT", 4, y)
    nameFS:SetWidth(158)
    nameFS:SetJustifyH("LEFT")
    nameFS:SetText(m.color .. m.name .. "|r")

    local nameBtn = CreateFrame("Button", nil, sniperPanel)
    nameBtn:SetPoint("TOPLEFT", nameFS, "TOPLEFT", -2, 2)
    nameBtn:SetPoint("BOTTOMRIGHT", nameFS, "BOTTOMRIGHT", 2, -2)
    local hl = nameBtn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.12)
    nameBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(m.color .. m.name .. "|r", 1, 1, 1)

        local prevSrc = activeBaselineSource
        local baseline, baselineSrc = GetMaterialBaseline(m.id)
        local srcText
        if baselineSrc == "TSM" then
            srcText = activeBaselineSource
        elseif baselineSrc == "Avg" then
            srcText = "Rolling Avg"
        elseif baselineSrc == "Custom" then
            srcText = "Custom"
        end
        activeBaselineSource = prevSrc

        if type(baseline) == "number" and baseline > 0 and baseline == baseline and baseline ~= math.huge then
            local srcSuffix = srcText and ("  |cff888888(" .. srcText .. ")|r") or ""
            GameTooltip:AddLine("|cff55ccffBaseline:|r |cffffffff" .. FormatSilver(baseline) .. "|r" .. srcSuffix, 1, 1, 1)

            local currentPrice = GetMaterialPrice(m.id)
            if type(currentPrice) == "number" and currentPrice > 0 then
                local deltaPct = ((currentPrice - baseline) / baseline) * 100
                local pctStr
                if deltaPct > 0.05 then
                    pctStr = string.format("|cff00ff00+%.1f%%|r", deltaPct)
                elseif deltaPct < -0.05 then
                    pctStr = string.format("|cffff6666%.1f%%|r", deltaPct)
                else
                    pctStr = "|cffaaaaaa0.0%|r"
                end
                GameTooltip:AddLine("vs. Baseline: " .. pctStr, 0.85, 0.85, 0.85)
            end
        else
            GameTooltip:AddLine("Baseline: N/A", 0.6, 0.6, 0.6)
        end

        GameTooltip:AddLine("Click to view price history", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    nameBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    nameBtn:SetScript("OnClick", function()
        if OpenPriceGraph then
            OpenPriceGraph(m.id, m.name, m.color)
        end
    end)

    local priceFS = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    priceFS:SetPoint("TOPLEFT", 164, y)
    priceFS:SetWidth(68)
    priceFS:SetJustifyH("RIGHT")

    local alertFS = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    alertFS:SetPoint("TOPLEFT", 240, y)
    alertFS:SetWidth(92)
    alertFS:SetJustifyH("LEFT")

    local row = { id = m.id, name = m.name, color = m.color, priceFS = priceFS, alertFS = alertFS }

    local alertHover = CreateFrame("Frame", nil, sniperPanel)
    alertHover:SetPoint("TOPLEFT", alertFS, "TOPLEFT", -2, 2)
    alertHover:SetPoint("BOTTOMRIGHT", alertFS, "BOTTOMRIGHT", 2, -2)
    alertHover:EnableMouse(true)
    alertHover:SetScript("OnEnter", function(self)
        local info = row.signalInfo
        if not info or not info.kind then return end

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local kindLabel = (info.kind == "HOLD") and "|cffff3333HOLD Signal|r" or "|cff00ff00SELL Signal|r"
        GameTooltip:SetText(row.name .. " — " .. kindLabel, 1, 1, 1)
        GameTooltip:AddDoubleLine("Live AH Price:", FormatSilver(info.price), 0.85, 0.85, 0.85, 1, 1, 1)

        local srcLabel = (info.baselineSrc and info.baselineSrc ~= "") and ("Baseline (" .. info.baselineSrc .. "):") or "Baseline:"
        GameTooltip:AddDoubleLine(srcLabel, FormatSilver(info.baseline), 0.85, 0.85, 0.85, 1, 1, 1)

        local deltaCopper = info.price - info.baseline
        local diffStr
        if info.kind == "HOLD" then
            local belowPct = math.floor((100 - info.ratioPct) + 0.5)
            diffStr = string.format("|cffff3333-%d%% (%s)|r", belowPct, FormatSignedSilver(deltaCopper))
        else
            local abovePct = math.floor((info.ratioPct - 100) + 0.5)
            diffStr = string.format("|cff00ff00+%d%% (%s)|r", abovePct, FormatSignedSilver(deltaCopper))
        end
        GameTooltip:AddDoubleLine("Difference:", diffStr, 0.85, 0.85, 0.85, 1, 1, 1)

        if info.kind == "HOLD" then
            GameTooltip:AddLine(string.format("Triggered: <= %d%% of baseline (Wait for rebound)", info.lowPct), 1, 0.5, 0.5, true)
        else
            GameTooltip:AddLine(string.format("Triggered: >= %d%% of baseline (Good time to sell)", info.highPct), 0.5, 1, 0.5, true)
        end
        local totalOwned, bagOwned, bankOwned = GetOwnedMatCounts(row.id)
        if totalOwned > 0 then
            GameTooltip:AddDoubleLine("Owned:", string.format("%d (Bags: %d, Bank: %d)", totalOwned, bagOwned, bankOwned), 0.85, 0.85, 0.85, 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    alertHover:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    matRows[i] = row
end

-- Vertical Divider
local divider = sniperPanel:CreateTexture(nil, "ARTWORK")
divider:SetColorTexture(0.5, 0.5, 0.5, 0.35)
divider:SetSize(1, 340)
divider:SetPoint("TOPLEFT", 336, 0)

-- Right Column: Summary Footer & Banked Value (Optional modules may populate above)
local sniperFooter = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
sniperFooter:SetPoint("TOPLEFT", 350, -4)
sniperFooter:SetWidth(410)
sniperFooter:SetJustifyH("LEFT")

local bankValueText = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
bankValueText:SetPoint("TOPLEFT", sniperFooter, "BOTTOMLEFT", 0, -8)
bankValueText:SetWidth(410)
bankValueText:SetJustifyH("LEFT")

local bankValueHover = CreateFrame("Frame", nil, sniperPanel)
bankValueHover:SetPoint("TOPLEFT", bankValueText, "TOPLEFT", -2, 2)
bankValueHover:SetPoint("BOTTOMRIGHT", bankValueText, "BOTTOMRIGHT", 2, -2)
bankValueHover:EnableMouse(true)
bankValueHover:SetScript("OnEnter", function(self)
    local grossTotal, netTotal, breakdown = ComputeBankedMatsValue()
    if #breakdown == 0 then return end

    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Banked Enchanting Materials", 1, 0.82, 0)
    for _, item in ipairs(breakdown) do
        GameTooltip:AddDoubleLine(
            string.format("%dx %s", item.count, item.name),
            FormatMoney(item.value),
            0.85, 0.85, 0.85, 1, 1, 1
        )
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Gross Total:", FormatMoney(grossTotal), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine("Net (Post-5%):", FormatMoney(netTotal), 0.3, 1, 0.3, 1, 1, 1)
    GameTooltip:Show()
end)
bankValueHover:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

local bottomHint = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
bottomHint:SetPoint("BOTTOMLEFT", 4, 2)
bottomHint:SetWidth(694)
bottomHint:SetJustifyH("LEFT")
if bottomHint.SetWordWrap then bottomHint:SetWordWrap(false) end
bottomHint:SetText("/ds low 85 | /ds high 120 | /ds target <name> <silver|clear>  (or /st)  •  Alerts >= High% (bags/bank)")

do
    local guideBtn = CreateFrame("Button", nil, sniperPanel, "UIPanelButtonTemplate")
    guideBtn:SetSize(58, 24)
    guideBtn:SetPoint("BOTTOMRIGHT", sniperPanel, "BOTTOMRIGHT", -4, 4)
    guideBtn:SetText("Guide")
    guideBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:SetText("In-Game Guide", 1, 1, 1)
        GameTooltip:AddLine("Open the step-by-step Disenchanting Suite guide (/ds guide or /st guide).", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    guideBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    guideBtn:SetScript("OnClick", function()
        if ns.ToggleGuideFrame then
            ns.ToggleGuideFrame()
        else
            print("|cffff4444[Disenchanting Suite]|r Guide module is not loaded.")
        end
    end)
end

local bankAlertText = sniperPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
bankAlertText:SetPoint("BOTTOMLEFT", 4, 32)
bankAlertText:SetWidth(756)
bankAlertText:SetJustifyH("LEFT")
bankAlertText:Hide()

-- Internal extension hooks for optional local modules
ns.MATS = MATS
ns.PRICE_DISPLAY_LIST = PRICE_DISPLAY_LIST
ns.MAT_NAMES = MAT_NAMES
ns.LESSER_TO_GREATER = LESSER_TO_GREATER
ns.sniperPanel = sniperPanel
ns.sniperFooter = sniperFooter
ns.tabSniperBtn = tabSniperBtn
ns.GetMaterialPrice = GetMaterialPrice
ns.GetMaterialBaseline = GetMaterialBaseline
ns.GetMaterialSellStatus = GetMaterialSellStatus
ns.GetOwnedMatCounts = GetOwnedMatCounts
ns.GetCharKey = GetCharKey
ns.FormatSilver = FormatSilver
ns.FormatMoney = FormatMoney
ns.HasSalvagerBuff = HasSalvagerBuff
ns.GetSalvagerBuffRemaining = GetSalvagerBuffRemaining
ns.IsBatchSessionActive = function()
    return (session and session.active) and true or false
end
ns.PlayAlertSound = PlayAlertSound
ns.sniperHooks = {}
ns.matScanHooks = {}

-- Session Panel Controls
local startBtn = CreateFrame("Button", nil, sessionPanel, "UIPanelButtonTemplate")
startBtn:SetSize(95, 26)
startBtn:SetPoint("TOPLEFT", 4, 0)
startBtn:SetText("Start Batch")

local stopBtn = CreateFrame("Button", nil, sessionPanel, "UIPanelButtonTemplate")
stopBtn:SetSize(95, 26)
stopBtn:SetPoint("LEFT", startBtn, "RIGHT", 6, 0)
stopBtn:SetText("Stop Batch")
stopBtn:Disable()

local resetBtn = CreateFrame("Button", nil, sessionPanel, "UIPanelButtonTemplate")
resetBtn:SetSize(68, 26)
resetBtn:SetPoint("LEFT", stopBtn, "RIGHT", 6, 0)
resetBtn:SetText("Reset")

local exportBtn = CreateFrame("Button", nil, sessionPanel, "UIPanelButtonTemplate")
exportBtn:SetSize(105, 26)
exportBtn:SetPoint("LEFT", resetBtn, "RIGHT", 6, 0)
exportBtn:SetText("Export Sheet")

local salvCheck = CreateFrame("CheckButton", "SalvagerTrackerSalvCheck", sessionPanel, "UICheckButtonTemplate")
salvCheck:SetPoint("LEFT", exportBtn, "RIGHT", 12, 0)
salvCheck:SetChecked(true)
local salvCheckText = _G[salvCheck:GetName() .. "Text"]
if salvCheckText then
    salvCheckText:SetText("Include Salvager")
end

local statusText = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
statusText:SetPoint("TOPLEFT", 4, -34)

local buffStatusText = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
buffStatusText:SetPoint("TOPRIGHT", -6, -34)
buffStatusText:SetJustifyH("RIGHT")

local statsText = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
statsText:SetPoint("TOPLEFT", 4, -56)
statsText:SetWidth(350)
statsText:SetJustifyH("LEFT")

local matsText = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
matsText:SetPoint("TOPLEFT", 380, -56)
matsText:SetWidth(370)
matsText:SetJustifyH("LEFT")

-- Per-Bracket Profit Breakdown Section
local bracketUI = {}
bracketUI.divider = sessionPanel:CreateTexture(nil, "ARTWORK")
bracketUI.divider:SetColorTexture(0.5, 0.5, 0.5, 0.35)
bracketUI.divider:SetSize(758, 1)
bracketUI.divider:SetPoint("TOPLEFT", 4, -184)

bracketUI.title = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
bracketUI.title:SetPoint("TOPLEFT", 4, -194)
bracketUI.title:SetText("Profit by Bracket")

local function MakeBracketHeader(x, width, align, label)
    local fs = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("TOPLEFT", x, -212)
    fs:SetWidth(width)
    fs:SetJustifyH(align)
    fs:SetText(label)
    return fs
end

bracketUI.headers = {
    MakeBracketHeader(4,   56,  "LEFT",  "Bracket"),
    MakeBracketHeader(64,  44,  "RIGHT", "Items"),
    MakeBracketHeader(116, 206, "RIGHT", "Spend (Per Item)"),
    MakeBracketHeader(330, 206, "RIGHT", "Net Post-5% (Per Item)"),
    MakeBracketHeader(544, 218, "RIGHT", "Net Profit (Per Item)"),
}

bracketUI.emptyText = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
bracketUI.emptyText:SetPoint("TOPLEFT", 4, -230)
bracketUI.emptyText:SetText("No disenchants recorded yet. Loot AH mail & start disenchanting to populate per-bracket profit.")

bracketUI.rows = {}
for i = 1, #BRACKET_ORDER do
    local y = -214 - (15 * i)
    local row = {}

    row.bracket = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.bracket:SetPoint("TOPLEFT", 4, y)
    row.bracket:SetWidth(56)
    row.bracket:SetJustifyH("LEFT")

    row.items = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.items:SetPoint("TOPLEFT", 64, y)
    row.items:SetWidth(44)
    row.items:SetJustifyH("RIGHT")

    row.spend = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.spend:SetPoint("TOPLEFT", 116, y)
    row.spend:SetWidth(206)
    row.spend:SetJustifyH("RIGHT")

    row.net = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.net:SetPoint("TOPLEFT", 330, y)
    row.net:SetWidth(206)
    row.net:SetJustifyH("RIGHT")

    row.profit = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.profit:SetPoint("TOPLEFT", 544, y)
    row.profit:SetWidth(218)
    row.profit:SetJustifyH("RIGHT")

    bracketUI.rows[i] = row
end

-- Horizontal Divider above Timer (Anchored to Bottom of sessionPanel)
local timerDivider = sessionPanel:CreateTexture(nil, "ARTWORK")
timerDivider:SetColorTexture(0.5, 0.5, 0.5, 0.35)
timerDivider:SetSize(758, 1)
timerDivider:SetPoint("BOTTOMLEFT", 4, 92)

-- Timer / Stopwatch Section
local timerHeaderLeft = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
timerHeaderLeft:SetPoint("BOTTOMLEFT", 4, 72)
timerHeaderLeft:SetText("Arcane Salvager Timer (15:00)")

local timerHeaderRight = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
timerHeaderRight:SetPoint("BOTTOMRIGHT", -6, 72)
timerHeaderRight:SetText("Elapsed: 00:00  |  Remaining: 15:00")

local timerBarBg = CreateFrame("Frame", nil, sessionPanel, "BackdropTemplate")
timerBarBg:SetSize(758, 26)
timerBarBg:SetPoint("BOTTOMLEFT", 4, 38)
timerBarBg:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = false, edgeSize = 12,
    insets = { left = 2, right = 2, top = 2, bottom = 2 }
})
timerBarBg:SetBackdropColor(0.08, 0.08, 0.08, 0.9)
timerBarBg:SetBackdropBorderColor(0.45, 0.45, 0.45, 0.9)

local timerBar = CreateFrame("StatusBar", nil, timerBarBg)
timerBar:SetPoint("TOPLEFT", 3, -3)
timerBar:SetPoint("BOTTOMRIGHT", -3, 3)
timerBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
timerBar:SetMinMaxValues(0, SALVAGER_DURATION)
timerBar:SetValue(SALVAGER_DURATION)
timerBar:SetStatusBarColor(0.15, 0.75, 0.25)

local timerBarText = timerBar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
timerBarText:SetPoint("CENTER")
timerBarText:SetText("Ready — Click Start Batch when you drop your Salvager")

local paceText = sessionPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
paceText:SetPoint("BOTTOMLEFT", 4, 10)
paceText:SetWidth(580)
paceText:SetJustifyH("LEFT")
paceText:SetText("Pace: -- items/min  |  Alerts at 2:00, 1:00, and 0:00")

local resetTimerBtn = CreateFrame("Button", nil, sessionPanel, "UIPanelButtonTemplate")
resetTimerBtn:SetSize(150, 24)
resetTimerBtn:SetPoint("BOTTOMRIGHT", -6, 4)
resetTimerBtn:SetText("Reset Timer (15:00)")

------------------------------------------------------------
-- 3B. History Panel UI (Grouped in one table for clean locals)
------------------------------------------------------------
local historyUI = {
    page = 1,
    perPage = 12,
    rows = {},
}

historyUI.summaryText = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
historyUI.summaryText:SetPoint("TOPLEFT", 4, 0)
historyUI.summaryText:SetWidth(635)
historyUI.summaryText:SetJustifyH("LEFT")

historyUI.exportAllBtn = CreateFrame("Button", nil, historyPanel, "UIPanelButtonTemplate")
historyUI.exportAllBtn:SetSize(108, 24)
historyUI.exportAllBtn:SetPoint("TOPRIGHT", -4, -2)
historyUI.exportAllBtn:SetText("Export All")

historyUI.topDivider = historyPanel:CreateTexture(nil, "ARTWORK")
historyUI.topDivider:SetColorTexture(0.5, 0.5, 0.5, 0.35)
historyUI.topDivider:SetSize(758, 1)
historyUI.topDivider:SetPoint("TOPLEFT", 4, -40)

local function MakeHistoryHeader(x, width, align, label)
    local fs = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("TOPLEFT", x, -48)
    fs:SetWidth(width)
    fs:SetJustifyH(align)
    fs:SetText(label)
    return fs
end

historyUI.headers = {
    idx     = MakeHistoryHeader(4,   28,  "LEFT",   "#"),
    date    = MakeHistoryHeader(34,  112, "LEFT",   "Date / Time"),
    bracket = MakeHistoryHeader(150, 48,  "LEFT",   "Bracket"),
    items   = MakeHistoryHeader(200, 42,  "RIGHT",  "Items"),
    spend   = MakeHistoryHeader(248, 96,  "RIGHT",  "Spend"),
    net     = MakeHistoryHeader(350, 96,  "RIGHT",  "Net Return"),
    profit  = MakeHistoryHeader(452, 186, "RIGHT",  "Net Profit (ROI)"),
    actions = MakeHistoryHeader(646, 114, "CENTER", "Actions"),
}

historyUI.emptyText = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
historyUI.emptyText:SetPoint("TOPLEFT", 4, -74)
historyUI.emptyText:SetText("No saved batches yet. Click 'Stop Batch' on the Batch Session tab to save a run to history.")

for i = 1, historyUI.perPage do
    local y = -48 - (26 * i)
    local row = {}

    row.idx = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.idx:SetPoint("TOPLEFT", 4, y)
    row.idx:SetWidth(28)
    row.idx:SetJustifyH("LEFT")

    row.date = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.date:SetPoint("TOPLEFT", 34, y)
    row.date:SetWidth(112)
    row.date:SetJustifyH("LEFT")

    row.bracket = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.bracket:SetPoint("TOPLEFT", 150, y)
    row.bracket:SetWidth(48)
    row.bracket:SetJustifyH("LEFT")

    row.items = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.items:SetPoint("TOPLEFT", 200, y)
    row.items:SetWidth(42)
    row.items:SetJustifyH("RIGHT")

    row.spend = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.spend:SetPoint("TOPLEFT", 248, y)
    row.spend:SetWidth(96)
    row.spend:SetJustifyH("RIGHT")

    row.net = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.net:SetPoint("TOPLEFT", 350, y)
    row.net:SetWidth(96)
    row.net:SetJustifyH("RIGHT")

    row.profit = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.profit:SetPoint("TOPLEFT", 452, y)
    row.profit:SetWidth(186)
    row.profit:SetJustifyH("RIGHT")

    row.exportBtn = CreateFrame("Button", nil, historyPanel, "UIPanelButtonTemplate")
    row.exportBtn:SetSize(60, 20)
    row.exportBtn:SetPoint("TOPLEFT", 648, y + 4)
    row.exportBtn:SetText("Export")

    row.delBtn = CreateFrame("Button", nil, historyPanel, "UIPanelButtonTemplate")
    row.delBtn:SetSize(46, 20)
    row.delBtn:SetPoint("LEFT", row.exportBtn, "RIGHT", 4, 0)
    row.delBtn:SetText("Del")

    historyUI.rows[i] = row
end

historyUI.bottomDivider = historyPanel:CreateTexture(nil, "ARTWORK")
historyUI.bottomDivider:SetColorTexture(0.5, 0.5, 0.5, 0.35)
historyUI.bottomDivider:SetSize(758, 1)
historyUI.bottomDivider:SetPoint("BOTTOMLEFT", 4, 38)

historyUI.hintText = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
historyUI.hintText:SetPoint("BOTTOMLEFT", 4, 10)
historyUI.hintText:SetText("Saved automatically when clicking Stop Batch. Newest runs shown first.")

historyUI.nextBtn = CreateFrame("Button", nil, historyPanel, "UIPanelButtonTemplate")
historyUI.nextBtn:SetSize(72, 24)
historyUI.nextBtn:SetPoint("BOTTOMRIGHT", -4, 4)
historyUI.nextBtn:SetText("Next >")

historyUI.pageText = historyPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
historyUI.pageText:SetPoint("RIGHT", historyUI.nextBtn, "LEFT", -10, 0)
historyUI.pageText:SetText("Page 1 / 1")

historyUI.prevBtn = CreateFrame("Button", nil, historyPanel, "UIPanelButtonTemplate")
historyUI.prevBtn:SetSize(72, 24)
historyUI.prevBtn:SetPoint("RIGHT", historyUI.pageText, "LEFT", -10, 0)
historyUI.prevBtn:SetText("< Prev")

------------------------------------------------------------
-- 3C. Export Popup Window (TSV / CSV for Google Sheets)
------------------------------------------------------------
local exportFrame = CreateFrame("Frame", "SalvagerTrackerExportFrame", UIParent, "BackdropTemplate")
exportFrame:SetSize(560, 240)
exportFrame:SetPoint("CENTER")
exportFrame:SetFrameStrata("DIALOG")
exportFrame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 24,
    insets = { left = 6, right = 6, top = 6, bottom = 6 }
})
exportFrame:SetMovable(true)
exportFrame:EnableMouse(true)
exportFrame:RegisterForDrag("LeftButton")
exportFrame:SetScript("OnDragStart", exportFrame.StartMoving)
exportFrame:SetScript("OnDragStop", exportFrame.StopMovingOrSizing)
exportFrame:Hide()
if UISpecialFrames then
    local found = false
    for _, name in ipairs(UISpecialFrames) do
        if name == "SalvagerTrackerExportFrame" then
            found = true
            break
        end
    end
    if not found then
        table.insert(UISpecialFrames, "SalvagerTrackerExportFrame")
    end
end

local exportTitle = exportFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
exportTitle:SetPoint("TOP", 0, -14)
exportTitle:SetText("Export Batch for Google Sheet")

local exportHint = exportFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
exportHint:SetPoint("TOPLEFT", 18, -40)
exportHint:SetWidth(524)
exportHint:SetJustifyH("LEFT")
exportHint:SetText("Press Ctrl+C to copy. Click Column B (Date) on the next blank row of 'Batch Tracker' and press Ctrl+V.")

local exportBoxBg = CreateFrame("Frame", nil, exportFrame, "BackdropTemplate")
exportBoxBg:SetPoint("TOPLEFT", 16, -72)
exportBoxBg:SetPoint("BOTTOMRIGHT", -16, 48)
exportBoxBg:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8x8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = false, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 }
})
exportBoxBg:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
exportBoxBg:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)

local exportEditBox = CreateFrame("EditBox", nil, exportBoxBg)
exportEditBox:SetPoint("TOPLEFT", 8, -8)
exportEditBox:SetPoint("BOTTOMRIGHT", -8, 8)
exportEditBox:SetMultiLine(true)
exportEditBox:SetFontObject("ChatFontNormal")
exportEditBox:SetAutoFocus(false)
exportEditBox:SetScript("OnEscapePressed", function() exportFrame:Hide() end)

local exportUseCSV = false
local exportState = { mode = "session", historyIndex = nil }

local exportFormatBtn = CreateFrame("Button", nil, exportFrame, "UIPanelButtonTemplate")
exportFormatBtn:SetSize(195, 24)
exportFormatBtn:SetPoint("BOTTOMLEFT", 16, 14)
exportFormatBtn:SetText("Format: TSV (Direct Paste)")

local exportCloseBtn = CreateFrame("Button", nil, exportFrame, "UIPanelButtonTemplate")
exportCloseBtn:SetSize(90, 24)
exportCloseBtn:SetPoint("BOTTOMRIGHT", -16, 14)
exportCloseBtn:SetText("Close")
exportCloseBtn:SetScript("OnClick", function() exportFrame:Hide() end)

local function BuildBracketSummaryFromData(bracketsTbl, activeSalvCost)
    local totalDE = GetTotalDisenchantedItems(bracketsTbl)
    local parts = {}
    for _, bName in ipairs(BRACKET_ORDER) do
        local m = GetBracketMetricsFromData(bracketsTbl, bName, totalDE, activeSalvCost)
        if m then
            local sign = m.netProfit >= 0 and "+" or "-"
            table.insert(parts, string.format("%s: %d items (%s%.2fg)", bName, m.items, sign, math.abs(m.netProfit) / 10000))
        end
    end
    return table.concat(parts, " | ")
end

local function BuildExportLine(rec)
    local noteParts = {}
    if type(rec.mats) == "table" then
        for itemID, count in pairs(rec.mats) do
            table.insert(noteParts, string.format("%dx %s", count, MAT_NAMES[itemID] or itemID))
        end
    end
    table.sort(noteParts)

    local totalSpend = rec.mailSpend + rec.salvagerCost
    local profit = rec.netMats - totalSpend
    local roi = (totalSpend > 0) and ((profit / totalSpend) * 100) or 0

    local bracketSummary = ns.isPro and BuildBracketSummaryFromData(rec.brackets, rec.salvagerCost) or ""
    local matSummary = (#noteParts > 0) and table.concat(noteParts, ", ") or "No mats"
    local elapsedStr = rec.duration or "--:--"

    local notes
    if bracketSummary ~= "" then
        notes = string.format("%s (%s); %s", bracketSummary, elapsedStr, matSummary)
    else
        notes = string.format("%d items (%s); %s", rec.items, elapsedStr, matSummary)
    end

    if exportUseCSV then
        notes = '"' .. notes:gsub('"', '""') .. '"'
    end

    local dateStr = rec.dateStr or date("%Y-%m-%d")
    local bracketField = ns.isPro and (rec.bracket or "Mixed") or ""
    local fields = {
        dateStr,
        bracketField,
        tostring(rec.items or 0),
        string.format("%.2f", (rec.mailSpend or 0) / 10000),
        string.format("%.2f", (rec.salvagerCost or 0) / 10000),
        string.format("%.2f", (rec.grossMats or 0) / 10000),
        string.format("%.2f", (rec.netMats or 0) / 10000),
        string.format("%.2f", profit / 10000),
        string.format("%.1f%%", roi),
        "",
        notes,
    }

    local sep = exportUseCSV and "," or "\t"
    return table.concat(fields, sep)
end

local function BuildExportString()
    EnsureDB()
    if exportState.mode == "history" and exportState.historyIndex then
        local entry = SalvagerTrackerDB.history[exportState.historyIndex]
        if not entry then return "" end
        local m = GetHistoryEntryMetrics(entry)
        m.dateStr = (m.timestamp ~= "" and m.timestamp:sub(1, 10)) or date("%Y-%m-%d")
        return BuildExportLine(m)

    elseif exportState.mode == "history_all" then
        local lines = {}
        for _, entry in ipairs(SalvagerTrackerDB.history) do
            local m = GetHistoryEntryMetrics(entry)
            m.dateStr = (m.timestamp ~= "" and m.timestamp:sub(1, 10)) or date("%Y-%m-%d")
            table.insert(lines, BuildExportLine(m))
        end
        return table.concat(lines, "\n")
    end

    -- Default: live Batch Session
    local grossMats = ComputeMatsGrossValue(session.mats)
    local activeSalvCost = session.includeSalvager and session.salvagerCost or 0
    local exportedItems = GetTotalDisenchantedItems()
    if exportedItems <= 0 then
        exportedItems = session.itemsBought
    end

    return BuildExportLine({
        dateStr = date("%Y-%m-%d"),
        duration = FormatTime(GetSessionElapsed()),
        bracket = DetectPrimaryBracket(),
        items = exportedItems,
        mailSpend = session.mailSpend,
        salvagerCost = activeSalvCost,
        grossMats = grossMats,
        netMats = math.floor(grossMats * 0.95),
        mats = session.mats,
        brackets = session.bracketStats,
    })
end

local function RefreshExportBox()
    if exportState.mode == "history_all" then
        exportTitle:SetText("Export All Saved Batches")
    elseif exportState.mode == "history" and exportState.historyIndex then
        exportTitle:SetText("Export Saved Batch #" .. exportState.historyIndex)
    else
        exportTitle:SetText("Export Batch for Google Sheet")
    end
    local str = BuildExportString()
    exportEditBox:SetText(str)
    exportEditBox:SetFocus()
    exportEditBox:HighlightText()
    exportFormatBtn:SetText(exportUseCSV and "Format: CSV (Comma)" or "Format: TSV (Direct Paste)")
end

exportFormatBtn:SetScript("OnClick", function()
    exportUseCSV = not exportUseCSV
    RefreshExportBox()
end)

------------------------------------------------------------
-- 3D. Price History Graph Popup
------------------------------------------------------------
local graphUI = {
    rangeDays = 7,
    itemID = nil,
    matName = "",
    matColor = "|cffffffff",
    yLabels = {},
    gridLines = {},
    xLabels = {},
    lines = {},
    dots = {},
    rangeBtns = {},
}

do
    local gf = CreateFrame("Frame", "SalvagerTrackerGraphFrame", UIParent, "BackdropTemplate")
    gf:SetSize(560, 360)
    gf:SetPoint("CENTER")
    gf:SetFrameStrata("DIALOG")
    gf:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    gf:SetMovable(true)
    gf:EnableMouse(true)
    gf:RegisterForDrag("LeftButton")
    gf:SetScript("OnDragStart", gf.StartMoving)
    gf:SetScript("OnDragStop", gf.StopMovingOrSizing)
    gf:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerGraphFrame")
    end
    graphUI.frame = gf

    local gCloseBtn = CreateFrame("Button", nil, gf, "UIPanelCloseButton")
    gCloseBtn:SetPoint("TOPRIGHT", -4, -4)

    local iconTex = gf:CreateTexture(nil, "ARTWORK")
    iconTex:SetSize(24, 24)
    iconTex:SetPoint("TOPLEFT", 16, -14)
    iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    graphUI.icon = iconTex

    local titleFS = gf:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    titleFS:SetPoint("LEFT", iconTex, "RIGHT", 8, 0)
    titleFS:SetWidth(260)
    titleFS:SetJustifyH("LEFT")
    graphUI.titleText = titleFS

    local ranges = {
        { label = "All",     days = 0,  width = 50 },
        { label = "30 days", days = 30, width = 64 },
        { label = "7 days",  days = 7,  width = 60 },
    }
    local prevAnchor = gCloseBtn
    for _, r in ipairs(ranges) do
        local btn = CreateFrame("Button", nil, gf, "UIPanelButtonTemplate")
        btn:SetSize(r.width, 22)
        btn:SetPoint("RIGHT", prevAnchor, "LEFT", -4, 0)
        btn:SetText(r.label)
        btn.days = r.days
        btn.baseLabel = r.label
        table.insert(graphUI.rangeBtns, btn)
        prevAnchor = btn
    end

    local headerHover = CreateFrame("Frame", nil, gf)
    headerHover:SetPoint("TOPLEFT", iconTex, "TOPLEFT", -2, 2)
    headerHover:SetPoint("BOTTOM", iconTex, "BOTTOM", 0, -2)
    headerHover:SetPoint("RIGHT", prevAnchor, "LEFT", -8, 0)
    headerHover:EnableMouse(true)
    headerHover:RegisterForDrag("LeftButton")
    headerHover:SetScript("OnDragStart", function() gf:StartMoving() end)
    headerHover:SetScript("OnDragStop", function() gf:StopMovingOrSizing() end)
    headerHover:SetScript("OnEnter", function(self)
        if not graphUI.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetItemByID then
            GameTooltip:SetItemByID(graphUI.itemID)
        elseif GameTooltip.SetHyperlink then
            GameTooltip:SetHyperlink("item:" .. graphUI.itemID)
        end
        GameTooltip:Show()
    end)
    headerHover:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    local statsFS = gf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    statsFS:SetPoint("TOPLEFT", 16, -46)
    statsFS:SetWidth(528)
    statsFS:SetJustifyH("LEFT")
    graphUI.statsText = statsFS

    local plotBg = CreateFrame("Frame", nil, gf, "BackdropTemplate")
    plotBg:SetPoint("TOPLEFT", 70, -70)
    plotBg:SetPoint("BOTTOMRIGHT", -18, 34)
    plotBg:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    plotBg:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
    plotBg:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)
    graphUI.plotBg = plotBg

    local canvas = CreateFrame("Frame", nil, plotBg)
    canvas:SetPoint("TOPLEFT", 12, -12)
    canvas:SetPoint("BOTTOMRIGHT", -12, 12)
    graphUI.canvas = canvas

    for i = 1, 4 do
        local gl = canvas:CreateTexture(nil, "BACKGROUND")
        gl:SetColorTexture(1, 1, 1, 0.08)
        gl:SetHeight(1)
        graphUI.gridLines[i] = gl

        local yl = gf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        yl:SetWidth(60)
        yl:SetJustifyH("RIGHT")
        graphUI.yLabels[i] = yl

        local xl = gf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        xl:SetWidth(56)
        xl:SetJustifyH("CENTER")
        graphUI.xLabels[i] = xl
    end

    local emptyFS = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyFS:SetPoint("CENTER")
    emptyFS:SetText("Scan AH over time to build price history.")
    emptyFS:Hide()
    graphUI.emptyText = emptyFS

    local hintFS = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hintFS:SetPoint("BOTTOM", 0, 8)
    hintFS:SetText("Scan AH over time to build price history.")
    hintFS:Hide()
    graphUI.singleHintText = hintFS

    local baseLine = canvas:CreateTexture(nil, "ARTWORK")
    baseLine:SetHeight(1)
    baseLine:SetColorTexture(0.25, 0.78, 0.95, 0.75)
    baseLine:Hide()
    graphUI.baselineLine = baseLine

    local baseLabel = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    baseLabel:SetJustifyH("RIGHT")
    baseLabel:Hide()
    graphUI.baselineLabel = baseLabel
end

local function GetOrCreateGraphLine(index)
    local line = graphUI.lines[index]
    if not line and graphUI.canvas.CreateLine then
        line = graphUI.canvas:CreateLine(nil, "ARTWORK")
        line:SetThickness(2)
        line:SetColorTexture(1.0, 0.82, 0.0, 0.9)
        graphUI.lines[index] = line
    end
    return line
end

local function GetOrCreateGraphDot(index)
    local dot = graphUI.dots[index]
    if not dot then
        dot = CreateFrame("Button", nil, graphUI.canvas)
        dot:SetSize(6, 6)
        dot:SetFrameLevel(graphUI.canvas:GetFrameLevel() + 2)

        local tex = dot:CreateTexture(nil, "OVERLAY")
        tex:SetAllPoints()
        tex:SetColorTexture(1.0, 0.85, 0.1, 1.0)
        dot.tex = tex

        local hl = dot:CreateTexture(nil, "HIGHLIGHT")
        hl:SetPoint("TOPLEFT", -2, 2)
        hl:SetPoint("BOTTOMRIGHT", 2, -2)
        hl:SetColorTexture(1, 1, 1, 0.45)

        dot:SetScript("OnEnter", function(self)
            if not self.pt then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(date("%d %b %H:%M", self.pt.t), 1, 0.82, 0)
            GameTooltip:AddLine(FormatSilver(self.pt.p), 1, 1, 1)
            GameTooltip:Show()
        end)
        dot:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)

        graphUI.dots[index] = dot
    end
    return dot
end

local function RefreshPriceGraph()
    EnsureDB()
    for _, btn in ipairs(graphUI.rangeBtns) do
        if btn.days == graphUI.rangeDays then
            btn:LockHighlight()
            btn:SetText("|cffffd700" .. btn.baseLabel .. "|r")
        else
            btn:UnlockHighlight()
            btn:SetText(btn.baseLabel)
        end
    end

    local canvas = graphUI.canvas
    local w = canvas:GetWidth()
    local h = canvas:GetHeight()
    if not w or w <= 0 then w = 448 end
    if not h or h <= 0 then h = 230 end

    for i = 1, 4 do
        local frac = (i - 1) / 3
        local yOff = frac * h
        local gl = graphUI.gridLines[i]
        gl:ClearAllPoints()
        gl:SetPoint("LEFT", canvas, "BOTTOMLEFT", 0, yOff)
        gl:SetPoint("RIGHT", canvas, "BOTTOMRIGHT", 0, yOff)
        gl:Show()

        graphUI.yLabels[i]:Hide()
        graphUI.xLabels[i]:Hide()
    end

    for _, line in ipairs(graphUI.lines) do
        line:Hide()
    end
    for _, dot in ipairs(graphUI.dots) do
        dot.pt = nil
        dot:Hide()
    end
    graphUI.baselineLine:Hide()
    graphUI.baselineLabel:Hide()

    local allPts = graphUI.itemID and SalvagerTrackerDB.priceHistory[graphUI.itemID]
    local filtered = {}
    if type(allPts) == "table" then
        local cutoff = (graphUI.rangeDays and graphUI.rangeDays > 0) and (time() - (graphUI.rangeDays * 86400)) or 0
        for _, pt in ipairs(allPts) do
            if type(pt) == "table" and pt.t and pt.p and pt.p > 0 and pt.t >= cutoff then
                table.insert(filtered, pt)
            end
        end
    end

    local count = #filtered
    if count == 0 then
        graphUI.statsText:SetText("Latest: |cff888888--|r   |   Avg: |cff888888--|r   |   Low: |cff888888--|r   |   High: |cff888888--|r   |   Change: |cff888888--|r")
        graphUI.emptyText:Show()
        graphUI.singleHintText:Hide()
        return
    end

    graphUI.emptyText:Hide()
    if count == 1 then
        graphUI.singleHintText:Show()
    else
        graphUI.singleHintText:Hide()
    end

    local minP, maxP = filtered[1].p, filtered[1].p
    local minT, maxT = filtered[1].t, filtered[1].t
    local sumP = 0
    for _, pt in ipairs(filtered) do
        if pt.p < minP then minP = pt.p end
        if pt.p > maxP then maxP = pt.p end
        if pt.t < minT then minT = pt.t end
        if pt.t > maxT then maxT = pt.t end
        sumP = sumP + pt.p
    end

    local firstP = filtered[1].p
    local latestP = filtered[count].p
    local avgP = math.floor(sumP / count + 0.5)
    local changeStr = "|cff888888--|r"
    if count >= 2 and firstP > 0 then
        local pct = ((latestP - firstP) / firstP) * 100
        if pct >= 0 then
            changeStr = string.format("|cff00ff00+%.1f%%|r", pct)
        else
            changeStr = string.format("|cffff4444%.1f%%|r", pct)
        end
    end

    graphUI.statsText:SetText(string.format(
        "Latest: |cffffffff%s|r   |   Avg: |cffffffff%s|r   |   Low: |cffffffff%s|r   |   High: |cffffffff%s|r   |   Change: %s",
        FormatSilver(latestP), FormatSilver(avgP), FormatSilver(minP), FormatSilver(maxP), changeStr
    ))

    local baseline = graphUI.itemID and GetMaterialBaseline(graphUI.itemID) or 0
    local yMin, yMax = minP, maxP
    if baseline > 0 then
        if baseline < yMin then yMin = baseline end
        if baseline > yMax then yMax = baseline end
    end

    -- Y-axis price labels
    if yMax > yMin then
        for i = 1, 4 do
            local frac = (i - 1) / 3
            local val = yMin + (yMax - yMin) * frac
            local yl = graphUI.yLabels[i]
            yl:ClearAllPoints()
            yl:SetPoint("RIGHT", canvas, "BOTTOMLEFT", -16, frac * h)
            yl:SetText(FormatSilver(val))
            yl:Show()
        end
    else
        local yl = graphUI.yLabels[2]
        yl:ClearAllPoints()
        yl:SetPoint("RIGHT", canvas, "BOTTOMLEFT", -16, 0.5 * h)
        yl:SetText(FormatSilver(yMin))
        yl:Show()
    end

    if baseline > 0 then
        local bFrac = (yMax > yMin) and ((baseline - yMin) / (yMax - yMin)) or 0.5
        local bY = bFrac * h
        local bl = graphUI.baselineLine
        bl:ClearAllPoints()
        bl:SetPoint("LEFT", canvas, "BOTTOMLEFT", 0, bY)
        bl:SetPoint("RIGHT", canvas, "BOTTOMRIGHT", 0, bY)
        bl:Show()

        local blText = graphUI.baselineLabel
        blText:ClearAllPoints()
        if bFrac > 0.88 then
            blText:SetPoint("TOPRIGHT", canvas, "BOTTOMRIGHT", -2, bY - 3)
        else
            blText:SetPoint("BOTTOMRIGHT", canvas, "BOTTOMRIGHT", -2, bY + 3)
        end
        blText:SetText(string.format("|cff55ccffBaseline: %s|r", FormatSilver(baseline)))
        blText:Show()
    end

    -- X-axis date labels
    if maxT > minT then
        for i = 1, 4 do
            local frac = (i - 1) / 3
            local ts = math.floor(minT + (maxT - minT) * frac + 0.5)
            local xl = graphUI.xLabels[i]
            xl:ClearAllPoints()
            xl:SetPoint("TOP", canvas, "BOTTOMLEFT", frac * w, -16)
            xl:SetText(date("%d %b", ts))
            xl:Show()
        end
    else
        local xl = graphUI.xLabels[1]
        xl:ClearAllPoints()
        xl:SetPoint("TOP", canvas, "BOTTOMLEFT", 0.5 * w, -16)
        xl:SetText(date("%d %b", minT))
        xl:Show()
    end

    local prevX, prevY
    for i, pt in ipairs(filtered) do
        local xFrac = (maxT > minT) and ((pt.t - minT) / (maxT - minT)) or 0.5
        local yFrac = (yMax > yMin) and ((pt.p - yMin) / (yMax - yMin)) or 0.5
        local x = xFrac * w
        local y = yFrac * h

        if i > 1 then
            local line = GetOrCreateGraphLine(i - 1)
            if line then
                line:ClearAllPoints()
                line:SetStartPoint("BOTTOMLEFT", canvas, prevX, prevY)
                line:SetEndPoint("BOTTOMLEFT", canvas, x, y)
                line:Show()
            end
        end

        local dot = GetOrCreateGraphDot(i)
        dot.pt = pt
        dot:ClearAllPoints()
        dot:SetPoint("CENTER", canvas, "BOTTOMLEFT", x, y)
        dot:Show()

        prevX, prevY = x, y
    end
end

for _, btn in ipairs(graphUI.rangeBtns) do
    btn:SetScript("OnClick", function(self)
        graphUI.rangeDays = self.days
        RefreshPriceGraph()
    end)
end

OpenPriceGraph = function(itemID, matName, matColor)
    SeedPriceHistoryFromAuctionator(itemID)
    graphUI.itemID = itemID
    graphUI.matName = matName or (MAT_NAMES[itemID] or tostring(itemID))
    graphUI.matColor = matColor or "|cffffffff"

    local icon = SafeGetItemIcon(itemID)
    graphUI.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    graphUI.titleText:SetText(graphUI.matColor .. graphUI.matName .. "|r")

    graphUI.frame:Show()
    RefreshPriceGraph()
end

local UpdateSniperUI
------------------------------------------------------------
-- 3E. DE Mats & Bank Transfer Popup (Deposit + Sell-Mat Withdraw)
------------------------------------------------------------
local bankMoveUI = { rows = {} }
do
    local bmFrame = CreateFrame("Frame", "SalvagerTrackerBankMoveFrame", UIParent, "BackdropTemplate")
    bmFrame:SetSize(344, 150)
    bmFrame:SetPoint("TOP", 0, -140)
    bmFrame:SetFrameStrata("DIALOG")
    bmFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    bmFrame:SetMovable(true)
    bmFrame:EnableMouse(true)
    bmFrame:RegisterForDrag("LeftButton")
    bmFrame:SetScript("OnDragStart", bmFrame.StartMoving)
    bmFrame:SetScript("OnDragStop", bmFrame.StopMovingOrSizing)
    bmFrame:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerBankMoveFrame")
    end
    bankMoveUI.frame = bmFrame

    local bmState = {
        transferRunning = false,
        pendingPostRefresh = false,
        sawTransferEvent = false,
        postRefreshToken = 0,
        dismissedThisVisit = false,
        suppressedDeposit = false,
        withdrawnIDs = {},
        selected = {},
        depositList = {},
        sellGroups = {},
    }
    bankMoveUI.state = bmState

    local bmClose = CreateFrame("Button", nil, bmFrame, "UIPanelCloseButton")
    bmClose:SetPoint("TOPRIGHT", -4, -4)
    bmClose:SetScript("OnClick", function()
        bmState.dismissedThisVisit = true
        bmState.suppressedDeposit = true
        bmFrame:Hide()
    end)

    local bmTitle = bmFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bmTitle:SetPoint("TOP", 0, -14)
    bmTitle:SetText("DE Mats & Bank Transfer")

    local bmSummary = bmFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bmSummary:SetPoint("TOPLEFT", 16, -38)
    bmSummary:SetWidth(312)
    bmSummary:SetJustifyH("LEFT")
    bankMoveUI.summaryText = bmSummary

    local moveBtn = CreateFrame("Button", nil, bmFrame, "UIPanelButtonTemplate")
    moveBtn:SetSize(136, 24)
    moveBtn:SetText("Move to Bank")
    moveBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Move to Bank", 1, 1, 1)
        GameTooltip:AddLine("Deposits DE mats to bank (skips mats flagged to sell).", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    moveBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    bankMoveUI.moveBtn = moveBtn

    local divider = bmFrame:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(0.5, 0.5, 0.5, 0.35)
    divider:SetSize(312, 1)
    divider:Hide()

    local withdrawHeader = bmFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    withdrawHeader:SetWidth(312)
    withdrawHeader:SetJustifyH("LEFT")
    withdrawHeader:SetText("|cff00ff00Ready to sell in bank:|r")
    withdrawHeader:Hide()

    local withdrawBtn = CreateFrame("Button", nil, bmFrame, "UIPanelButtonTemplate")
    withdrawBtn:SetSize(164, 24)
    withdrawBtn:SetPoint("BOTTOMLEFT", 16, 14)
    withdrawBtn:SetText("Take Sell Mats")
    withdrawBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Take Selected Sell Mats", 1, 1, 1)
        GameTooltip:AddLine("Withdraws checked BANK SELL REMINDER stacks from your bank using paced container moves (stops if bags fill).", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    withdrawBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    withdrawBtn:Hide()
    bankMoveUI.withdrawBtn = withdrawBtn

    local dismissBtn = CreateFrame("Button", nil, bmFrame, "UIPanelButtonTemplate")
    dismissBtn:SetSize(96, 24)
    dismissBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    dismissBtn:SetText("Dismiss")
    dismissBtn:SetScript("OnClick", function()
        bmState.dismissedThisVisit = true
        bmState.suppressedDeposit = true
        bmFrame:Hide()
    end)
    bankMoveUI.dismissBtn = dismissBtn

    local function UpdateWithdrawActionButton()
        if not (#bmState.sellGroups > 0) then
            withdrawBtn:Hide()
            return
        end
        withdrawBtn:Show()
        local selGroups, selStacks = 0, 0
        for _, grp in ipairs(bmState.sellGroups) do
            if bmState.selected[grp.id] then
                selGroups = selGroups + 1
                selStacks = selStacks + #grp.stacks
            end
        end
        if bmState.transferRunning then
            withdrawBtn:Disable()
            withdrawBtn:SetText("Moving...")
        elseif selStacks > 0 then
            withdrawBtn:Enable()
            withdrawBtn:SetText(string.format("Take Sell Mats (%d)", selGroups))
        else
            withdrawBtn:Disable()
            withdrawBtn:SetText("Take Sell Mats (0)")
        end
    end

    for i = 1, #PRICE_DISPLAY_LIST do
        local row = CreateFrame("Frame", nil, bmFrame)
        row:SetSize(312, 20)

        local chk = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
        chk:SetSize(20, 20)
        chk:SetPoint("LEFT", 0, 0)
        chk:SetChecked(true)

        local lbl = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", chk, "RIGHT", 4, 0)
        lbl:SetSize(286, 18)
        lbl:SetJustifyH("LEFT")
        if lbl.SetWordWrap then lbl:SetWordWrap(false) end

        chk:SetScript("OnClick", function(self)
            if row.itemID then
                bmState.selected[row.itemID] = self:GetChecked() and true or false
            end
            UpdateWithdrawActionButton()
        end)

        row.chk = chk
        row.lbl = lbl
        row:Hide()
        bankMoveUI.rows[i] = row
    end

    local function GetBankContainerIndices()
        local indices = {}
        local mainBank = (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or BANK_CONTAINER or -1
        table.insert(indices, mainBank)

        local reagentBank = (Enum and Enum.BagIndex and Enum.BagIndex.Reagentbank) or REAGENTBANK_CONTAINER or -3
        if reagentBank and SafeGetBagNumSlots(reagentBank) > 0 then
            table.insert(indices, reagentBank)
        end

        local firstBankBag = (Enum and Enum.BagIndex and Enum.BagIndex.BankBag_1)
            or ((NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1)
        local numBankBags = NUM_BANKBAGSLOTS or 7
        for bag = firstBankBag, firstBankBag + numBankBags - 1 do
            table.insert(indices, bag)
        end
        return indices
    end

    local function GetBankSellMaterials()
        local byID = {}
        local ordered = {}
        for _, m in ipairs(PRICE_DISPLAY_LIST) do
            local isSell, abovePct = GetMaterialSellStatus(m.id)
            if isSell then
                local grp = {
                    id = m.id,
                    name = m.name,
                    color = m.color or "|cffffffff",
                    abovePct = abovePct or 0,
                    totalCount = 0,
                    stacks = {},
                }
                byID[m.id] = grp
                table.insert(ordered, grp)
            end
        end
        if #ordered == 0 then
            return {}
        end

        for _, bag in ipairs(GetBankContainerIndices()) do
            local numSlots = SafeGetBagNumSlots(bag)
            for slot = 1, numSlots do
                local itemID, count, locked = SafeGetBagItemInfo(bag, slot)
                if itemID and byID[itemID] and (count or 0) > 0 then
                    local grp = byID[itemID]
                    grp.totalCount = grp.totalCount + count
                    table.insert(grp.stacks, {
                        bag = bag,
                        slot = slot,
                        count = count,
                        itemID = itemID,
                        name = grp.name,
                        locked = locked,
                    })
                end
            end
        end

        local active = {}
        for _, grp in ipairs(ordered) do
            if #grp.stacks > 0 then
                table.insert(active, grp)
            end
        end
        return active
    end

    local function HasPlayerBagSpaceForItem(itemID, neededCount)
        local maxBag = (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or NUM_TOTAL_EQUIPPED_BAG_SLOTS or 5
        local itemFamily = 0
        if GetItemFamily then
            local okFam, fam = pcall(GetItemFamily, itemID)
            if okFam and type(fam) == "number" then itemFamily = fam end
        end
        local isReagent = false
        local okR, rFlag = pcall(function() return select(17, SafeGetItemInfo(itemID)) end)
        if okR and rFlag then isReagent = true end

        local maxStack = 20
        local okS, sCount = pcall(function() return select(8, SafeGetItemInfo(itemID)) end)
        if okS and type(sCount) == "number" and sCount > 0 then
            maxStack = sCount
        end

        local partialRoom = 0
        for bag = 0, maxBag do
            local free, bagFamily = SafeGetBagNumFreeSlots(bag)
            if free > 0 then
                if bag == 0 then
                    return true
                elseif Enum and Enum.BagIndex and bag == Enum.BagIndex.ReagentBag then
                    if isReagent then return true end
                elseif bagFamily == 0 then
                    return true
                elseif itemFamily ~= 0 and bit and bit.band and bit.band(bagFamily, itemFamily) ~= 0 then
                    return true
                end
            end

            local numSlots = SafeGetBagNumSlots(bag)
            for slot = 1, numSlots do
                local sID, sQty = SafeGetBagItemInfo(bag, slot)
                if sID == itemID and (sQty or 0) < maxStack then
                    partialRoom = partialRoom + (maxStack - sQty)
                    if partialRoom >= (neededCount or 1) then
                        return true
                    end
                end
            end
        end
        return false
    end

    local function SetTransferControlsEnabled(enabled)
        if enabled then
            moveBtn:SetText("Move to Bank")
            if #bmState.depositList > 0 then moveBtn:Enable() else moveBtn:Disable() end
            for _, row in ipairs(bankMoveUI.rows) do
                if row:IsShown() then row.chk:Enable() end
            end
            UpdateWithdrawActionButton()
        else
            moveBtn:Disable()
            if bmState.transferRunning then
                moveBtn:SetText("Moving...")
            end
            withdrawBtn:Disable()
            for _, row in ipairs(bankMoveUI.rows) do
                row.chk:Disable()
            end
        end
    end

    local function BankStillOpen()
        return isBankOpen or (BankFrame and BankFrame:IsShown())
    end

    local function RefreshBankMovePopup(allowShow)
        if not BankStillOpen() then
            bmFrame:Hide()
            return
        end
        if allowShow and bmState.dismissedThisVisit then
            bmFrame:Hide()
            return
        end

        local bagMats = bmState.suppressedDeposit and {} or GetBagDEMaterials(true, bmState.withdrawnIDs)
        local sellGroups = GetBankSellMaterials()
        bmState.depositList = bagMats
        bmState.sellGroups = sellGroups

        if #bagMats == 0 and #sellGroups == 0 then
            bmFrame:Hide()
            return
        end
        if not allowShow and not bmFrame:IsShown() then
            return
        end

        for _, grp in ipairs(sellGroups) do
            if bmState.selected[grp.id] == nil then
                bmState.selected[grp.id] = true
            end
        end

        local hasDeposit = (#bagMats > 0)
        local hasWithdraw = (#sellGroups > 0)
        local y = -38

        if hasDeposit then
            local seen, names = {}, {}
            for _, entry in ipairs(bagMats) do
                if entry.name and not seen[entry.name] then
                    seen[entry.name] = true
                    table.insert(names, entry.name)
                end
            end
            local detail = ""
            if #names > 0 then
                if #names <= 3 then
                    detail = " |cffaaaaaa(" .. table.concat(names, ", ") .. ")|r"
                else
                    detail = string.format(" |cffaaaaaa(%s, %s, +%d more)|r", names[1], names[2], #names - 2)
                end
            end
            bmSummary:ClearAllPoints()
            bmSummary:SetPoint("TOPLEFT", 16, y)
            bmSummary:SetText(string.format("To deposit: |cffffffff%d|r stack(s)%s", #bagMats, detail))
            bmSummary:Show()
            local textH = math.max(14, math.ceil(bmSummary:GetStringHeight() or 14))
            y = y - textH - 8

            moveBtn:ClearAllPoints()
            if hasWithdraw then
                moveBtn:SetPoint("TOPLEFT", 16, y)
                y = y - 24 - 10

                divider:ClearAllPoints()
                divider:SetPoint("TOPLEFT", 16, y)
                divider:Show()
                y = y - 10
            else
                moveBtn:SetPoint("BOTTOMLEFT", 16, 14)
                divider:Hide()
            end
            moveBtn:Show()
        else
            bmSummary:Hide()
            moveBtn:Hide()
            divider:Hide()
        end

        if hasWithdraw then
            withdrawHeader:ClearAllPoints()
            withdrawHeader:SetPoint("TOPLEFT", 16, y)
            withdrawHeader:Show()
            y = y - 20

            for idx, row in ipairs(bankMoveUI.rows) do
                local grp = sellGroups[idx]
                if grp then
                    row.itemID = grp.id
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", 16, y)
                    row.chk:SetChecked(bmState.selected[grp.id] and true or false)
                    local pctLabel = (grp.abovePct and grp.abovePct > 0) and ("+" .. grp.abovePct .. "%") or "+<1%"
                    row.lbl:SetText(string.format("%s%dx %s|r |cff00ff00(%s)|r", grp.color, grp.totalCount, grp.name, pctLabel))
                    row:Show()
                    y = y - 22
                else
                    row.itemID = nil
                    row:Hide()
                end
            end
        else
            withdrawHeader:Hide()
            for _, row in ipairs(bankMoveUI.rows) do
                row.itemID = nil
                row:Hide()
            end
        end

        local totalHeight = math.max(114, math.abs(y) + 46)
        bmFrame:SetSize(344, totalHeight)
        SetTransferControlsEnabled(not bmState.transferRunning)
        bmFrame:Show()
    end

    local function CompletePostRefresh()
        bmState.pendingPostRefresh = false
        bmState.sawTransferEvent = false
        bmState.transferRunning = false
        bmState.postRefreshToken = (bmState.postRefreshToken or 0) + 1
        if not BankStillOpen() then
            SetTransferControlsEnabled(true)
            bmFrame:Hide()
            return
        end
        UpdateBankCache()
        if frame:IsShown() then
            UpdateSniperUI(false)
        end
        RefreshBankMovePopup(false)
    end

    local function ScheduleDelayedBankRescan()
        bmState.bankRescanToken = (bmState.bankRescanToken or 0) + 1
        local token = bmState.bankRescanToken
        if not (C_Timer and C_Timer.After) then return end
        for _, delay in ipairs({ 0.35, 1.0 }) do
            C_Timer.After(delay, function()
                if bmState.bankRescanToken ~= token or not BankStillOpen() then return end
                UpdateBankCache()
                if frame:IsShown() then
                    UpdateSniperUI(false)
                end
                if bmFrame:IsShown() then
                    RefreshBankMovePopup(false)
                end
            end)
        end
    end

    local function SchedulePostTransferRefresh(movedAny)
        bmState.pendingPostRefresh = true
        bmState.postRefreshToken = (bmState.postRefreshToken or 0) + 1
        local token = bmState.postRefreshToken

        if not BankStillOpen() or not movedAny or not (C_Timer and C_Timer.After) then
            CompletePostRefresh()
            return
        end

        ScheduleDelayedBankRescan()
        local delay = bmState.sawTransferEvent and 0.05 or 0.25
        C_Timer.After(delay, function()
            if bmState.pendingPostRefresh and bmState.postRefreshToken == token then
                CompletePostRefresh()
            end
        end)
    end

    bmFrame:RegisterEvent("BAG_UPDATE_DELAYED")
    pcall(bmFrame.RegisterEvent, bmFrame, "PLAYERBANKSLOTS_CHANGED")
    pcall(bmFrame.RegisterEvent, bmFrame, "PLAYERREAGENTBANKSLOTS_CHANGED")
    bmFrame:SetScript("OnEvent", function(_, event)
        if bmState.pendingPostRefresh then
            if event == "BAG_UPDATE_DELAYED" or not (C_Timer and C_Timer.After) then
                CompletePostRefresh()
            else
                bmState.sawTransferEvent = true
            end
        elseif bmState.transferRunning then
            bmState.sawTransferEvent = true
        elseif bmFrame:IsShown() and BankStillOpen() then
            if event == "PLAYERBANKSLOTS_CHANGED" or event == "PLAYERREAGENTBANKSLOTS_CHANGED" then
                UpdateBankCache()
            end
            RefreshBankMovePopup(false)
        end
    end)

    function bankMoveUI.SnapshotBeforeClose()
        -- Preserve untouched cached bank counts if the client already dropped bank access on close.
        EnsureDB()
        local charKey = GetCharKey()
        SalvagerTrackerDB.bankCache[charKey] = SalvagerTrackerDB.bankCache[charKey] or {}
        local cache = SalvagerTrackerDB.bankCache[charKey]
        local liveMap = {}
        local anyLiveBank = false
        for itemID, _ in pairs(MAT_NAMES) do
            local _, liveBank = QueryLiveItemCounts(itemID)
            liveMap[itemID] = liveBank
            if liveBank > 0 then
                anyLiveBank = true
            end
        end
        for itemID, liveBank in pairs(liveMap) do
            local prev = cache[itemID]
            if anyLiveBank or liveBank > 0 or bmState.withdrawnIDs[itemID] or (prev == nil or prev == 0) then
                cache[itemID] = liveBank
            end
        end
    end

    function bankMoveUI.OnBankOpened()
        bmState.transferRunning = false
        bmState.pendingPostRefresh = false
        bmState.sawTransferEvent = false
        bmState.postRefreshToken = (bmState.postRefreshToken or 0) + 1
        bmState.bankRescanToken = (bmState.bankRescanToken or 0) + 1
        bmState.dismissedThisVisit = false
        bmState.suppressedDeposit = false
        wipe(bmState.withdrawnIDs)
        wipe(bmState.selected)
        RefreshBankMovePopup(true)
    end

    function bankMoveUI.OnBankClosed()
        bmState.transferRunning = false
        bmState.pendingPostRefresh = false
        bmState.sawTransferEvent = false
        bmState.postRefreshToken = (bmState.postRefreshToken or 0) + 1
        bmState.bankRescanToken = (bmState.bankRescanToken or 0) + 1
        bmState.dismissedThisVisit = false
        bmState.suppressedDeposit = false
        wipe(bmState.withdrawnIDs)
        wipe(bmState.selected)
        SetTransferControlsEnabled(true)
        bmFrame:Hide()
    end

    moveBtn:SetScript("OnClick", function()
        if bmState.transferRunning or bmState.pendingPostRefresh then return end
        local list = GetBagDEMaterials(true, bmState.withdrawnIDs)
        if #list == 0 then
            RefreshBankMovePopup(false)
            return
        end
        bmState.transferRunning = true
        bmState.pendingPostRefresh = false
        bmState.sawTransferEvent = false
        bmState.postRefreshToken = (bmState.postRefreshToken or 0) + 1
        bmState.bankRescanToken = (bmState.bankRescanToken or 0) + 1
        SetTransferControlsEnabled(false)

        local movedCount = 0
        local function TryMoveEntry(entry)
            local itemID, _, locked = SafeGetBagItemInfo(entry.bag, entry.slot)
            if not itemID or locked then return false end
            if MAT_NAMES[itemID] and not LESSER_TO_GREATER[itemID]
                and not bmState.withdrawnIDs[itemID]
                and not GetMaterialSellStatus(itemID) then
                bmState.sawTransferEvent = false
                SafeUseContainerItem(entry.bag, entry.slot)
                movedCount = movedCount + 1
                return true
            end
            return false
        end

        local function FinishMove()
            if movedCount > 0 then
                print(string.format("|cff00ff00[Disenchanting Suite]|r Moved %d stack(s) of DE materials to bank.", movedCount))
            end
            SchedulePostTransferRefresh(movedCount > 0)
        end

        if not (C_Timer and C_Timer.After) then
            for _, entry in ipairs(list) do
                if not BankStillOpen() then break end
                TryMoveEntry(entry)
            end
            FinishMove()
            return
        end

        local function MoveStep(idx)
            if not BankStillOpen() or idx > #list then
                FinishMove()
                return
            end
            TryMoveEntry(list[idx])
            if idx < #list then
                C_Timer.After(0.10, function() MoveStep(idx + 1) end)
            else
                C_Timer.After(0.12, FinishMove)
            end
        end
        MoveStep(1)
    end)

    withdrawBtn:SetScript("OnClick", function()
        if bmState.transferRunning or bmState.pendingPostRefresh then return end
        local queue = {}
        local labelByID = {}
        for _, grp in ipairs(bmState.sellGroups) do
            if bmState.selected[grp.id] then
                labelByID[grp.id] = grp.name
                for _, st in ipairs(grp.stacks) do
                    table.insert(queue, st)
                end
            end
        end
        if #queue == 0 then
            UpdateWithdrawActionButton()
            return
        end

        bmState.transferRunning = true
        bmState.pendingPostRefresh = false
        bmState.sawTransferEvent = false
        bmState.postRefreshToken = (bmState.postRefreshToken or 0) + 1
        bmState.bankRescanToken = (bmState.bankRescanToken or 0) + 1
        SetTransferControlsEnabled(false)

        local withdrewStacks = 0
        local withdrewCounts = {}
        local orderedIDs = {}
        local stoppedFull = false
        local remainingStacks = 0

        local function FinishWithdraw()
            if withdrewStacks > 0 then
                local parts = {}
                for _, id in ipairs(orderedIDs) do
                    table.insert(parts, string.format("%dx %s", withdrewCounts[id] or 0, labelByID[id] or MAT_NAMES[id] or ("Item #" .. id)))
                end
                local summaryStr = table.concat(parts, ", ")
                if stoppedFull and remainingStacks > 0 then
                    print(string.format("|cff00ff00[Disenchanting Suite]|r Withdrew %d stack(s) (%s); bags full, %d stack(s) remain in bank.", withdrewStacks, summaryStr, remainingStacks))
                else
                    print(string.format("|cff00ff00[Disenchanting Suite]|r Withdrew %d stack(s) (%s).", withdrewStacks, summaryStr))
                end
            elseif stoppedFull and remainingStacks > 0 then
                print(string.format("|cffffaa00[Disenchanting Suite]|r Player bags are full; %d stack(s) remain in bank.", remainingStacks))
            end

            SchedulePostTransferRefresh(withdrewStacks > 0)
        end

        local function ProcessWithdrawIdx(idx, lockRetries)
            if not BankStillOpen() or idx > #queue then
                FinishWithdraw()
                return
            end

            local entry = queue[idx]
            local curID, curCount, locked = SafeGetBagItemInfo(entry.bag, entry.slot)
            if curID ~= entry.itemID or (curCount or 0) <= 0 then
                C_Timer.After(0.05, function() ProcessWithdrawIdx(idx + 1, 0) end)
                return
            end

            if locked then
                if (lockRetries or 0) < 2 and C_Timer and C_Timer.After then
                    C_Timer.After(0.15, function() ProcessWithdrawIdx(idx, (lockRetries or 0) + 1) end)
                    return
                end
                C_Timer.After(0.05, function() ProcessWithdrawIdx(idx + 1, 0) end)
                return
            end

            if not HasPlayerBagSpaceForItem(entry.itemID, curCount) then
                stoppedFull = true
                remainingStacks = (#queue - idx) + 1
                FinishWithdraw()
                return
            end

            bmState.withdrawnIDs[entry.itemID] = true
            bmState.sawTransferEvent = false
            SafeUseContainerItem(entry.bag, entry.slot)
            withdrewStacks = withdrewStacks + 1
            if not withdrewCounts[entry.itemID] then
                withdrewCounts[entry.itemID] = 0
                table.insert(orderedIDs, entry.itemID)
            end
            withdrewCounts[entry.itemID] = withdrewCounts[entry.itemID] + curCount

            if idx < #queue then
                C_Timer.After(0.12, function() ProcessWithdrawIdx(idx + 1, 0) end)
            else
                C_Timer.After(0.14, FinishWithdraw)
            end
        end

        if not (C_Timer and C_Timer.After) then
            for idx, entry in ipairs(queue) do
                if not BankStillOpen() then break end
                local curID, curCount, locked = SafeGetBagItemInfo(entry.bag, entry.slot)
                if curID == entry.itemID and (curCount or 0) > 0 and not locked then
                    if not HasPlayerBagSpaceForItem(entry.itemID, curCount) then
                        stoppedFull = true
                        remainingStacks = (#queue - idx) + 1
                        break
                    end
                    bmState.withdrawnIDs[entry.itemID] = true
                    bmState.sawTransferEvent = false
                    SafeUseContainerItem(entry.bag, entry.slot)
                    withdrewStacks = withdrewStacks + 1
                    if not withdrewCounts[entry.itemID] then
                        withdrewCounts[entry.itemID] = 0
                        table.insert(orderedIDs, entry.itemID)
                    end
                    withdrewCounts[entry.itemID] = withdrewCounts[entry.itemID] + curCount
                end
            end
            FinishWithdraw()
            return
        end

        ProcessWithdrawIdx(1, 0)
    end)
end

------------------------------------------------------------
-- 3F. Combine Lesser Essences Popup
------------------------------------------------------------
local combineUI = { rows = {} }
do
    local cf = CreateFrame("Frame", "SalvagerTrackerCombineFrame", UIParent, "BackdropTemplate")
    cf:SetSize(360, 140)
    cf:SetPoint("CENTER", 0, 80)
    cf:SetFrameStrata("DIALOG")
    cf:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    cf:SetMovable(true)
    cf:EnableMouse(true)
    cf:RegisterForDrag("LeftButton")
    cf:SetScript("OnDragStart", cf.StartMoving)
    cf:SetScript("OnDragStop", cf.StopMovingOrSizing)
    cf:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerCombineFrame")
    end
    combineUI.frame = cf

    local cfClose = CreateFrame("Button", nil, cf, "UIPanelCloseButton")
    cfClose:SetPoint("TOPRIGHT", -4, -4)

    local cfTitle = cf:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    cfTitle:SetPoint("TOP", 0, -14)
    cfTitle:SetText("Combine Lesser Essences")

    local cfSub = cf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    cfSub:SetPoint("TOPLEFT", 16, -34)
    cfSub:SetWidth(328)
    cfSub:SetJustifyH("CENTER")
    cfSub:SetText("Click Combine or scroll here (3 Lesser -> 1 Greater).")

    for i, ess in ipairs(LESSER_ESSENCE_LIST) do
        local icon = cf:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        icon:SetTexture(SafeGetItemIcon(ess.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
        icon:Hide()

        local label = cf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetWidth(210)
        label:SetJustifyH("LEFT")
        label:Hide()

        local btn = CreateFrame("Button", nil, cf, "SecureActionButtonTemplate, UIPanelButtonTemplate")
        btn:SetSize(82, 22)
        btn:RegisterForClicks("AnyDown", "AnyUp")
        btn:SetAttribute("type", "macro")
        btn:SetAttribute("macrotext", "/use item:" .. ess.id)
        btn:SetText("Combine")
        btn:Hide()

        combineUI.rows[i] = {
            id = ess.id,
            name = ess.name,
            icon = icon,
            label = label,
            btn = btn,
        }
    end

    local cfDismiss = CreateFrame("Button", nil, cf, "UIPanelButtonTemplate")
    cfDismiss:SetSize(86, 24)
    cfDismiss:SetPoint("BOTTOMRIGHT", -16, 14)
    cfDismiss:SetText("Dismiss")
    cfDismiss:SetScript("OnClick", function()
        if not (InCombatLockdown and InCombatLockdown()) then
            cf:Hide()
        end
    end)

    local scrollBtn = CreateFrame("Button", "SalvagerTrackerCombineScrollBtn", cf, "SecureActionButtonTemplate")
    scrollBtn:SetSize(1, 1)
    scrollBtn:SetPoint("BOTTOMLEFT", 0, 0)
    scrollBtn:EnableMouse(false)
    scrollBtn:RegisterForClicks("AnyDown", "AnyUp")
    scrollBtn:SetAttribute("useOnKeyDown", false)
    scrollBtn:SetAttribute("type", nil)
    scrollBtn:SetAttribute("macrotext", nil)
    combineUI.scrollBtn = scrollBtn
    combineUI.scrollTargetID = nil

    local bindOwner = CreateFrame("Frame", "SalvagerTrackerCombineBindOwner", UIParent)
    local bindingActive = false
    local hoverAccum = 0

    local function ClearCombineBinding()
        if bindingActive and not (InCombatLockdown and InCombatLockdown()) then
            if ClearOverrideBindings then
                ClearOverrideBindings(bindOwner)
            end
            bindingActive = false
        end
    end

    local function UpdateCombineScrollBinding()
        local want = cf:IsShown()
            and cf:IsMouseOver()
            and not (cfClose:IsMouseOver() or cfDismiss:IsMouseOver())
            and (combineUI.scrollTargetID ~= nil)
            and not (InCombatLockdown and InCombatLockdown())
        if want then
            if not bindingActive and SetOverrideBindingClick then
                SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELUP", "SalvagerTrackerCombineScrollBtn")
                SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELDOWN", "SalvagerTrackerCombineScrollBtn")
                bindingActive = true
            end
        else
            ClearCombineBinding()
        end
    end
    combineUI.UpdateScrollBinding = UpdateCombineScrollBinding

    cf:SetScript("OnEnter", UpdateCombineScrollBinding)
    cf:SetScript("OnLeave", UpdateCombineScrollBinding)
    cfClose:SetScript("OnEnter", UpdateCombineScrollBinding)
    cfClose:SetScript("OnLeave", UpdateCombineScrollBinding)
    cfDismiss:SetScript("OnEnter", UpdateCombineScrollBinding)
    cfDismiss:SetScript("OnLeave", UpdateCombineScrollBinding)
    cf:SetScript("OnShow", function()
        hoverAccum = 0
        UpdateCombineScrollBinding()
    end)
    cf:SetScript("OnHide", function()
        hoverAccum = 0
        ClearCombineBinding()
    end)
    cf:SetScript("OnUpdate", function(_, elapsed)
        hoverAccum = hoverAccum + (elapsed or 0)
        if hoverAccum < 0.15 then return end
        hoverAccum = 0
        UpdateCombineScrollBinding()
    end)

    bindOwner:RegisterEvent("PLAYER_REGEN_DISABLED")
    bindOwner:RegisterEvent("PLAYER_REGEN_ENABLED")
    bindOwner:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_REGEN_DISABLED" then
            if not (InCombatLockdown and InCombatLockdown()) and ClearOverrideBindings then
                ClearOverrideBindings(bindOwner)
                bindingActive = false
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            UpdateCombineScrollBinding()
        end
    end)
end

local function RefreshCombinePopup(showIfFound, autoHideIfEmpty)
    if InCombatLockdown and InCombatLockdown() then return end

    local cf = combineUI.frame
    local visibleCount = 0
    local firstID = nil

    for _, row in ipairs(combineUI.rows) do
        local bagCount = QueryLiveItemCounts(row.id)
        if bagCount >= 3 then
            if not firstID then
                firstID = row.id
            end
            visibleCount = visibleCount + 1
            local y = -58 - ((visibleCount - 1) * 28)
            local combines = math.floor(bagCount / 3)

            row.icon:ClearAllPoints()
            row.icon:SetPoint("TOPLEFT", cf, "TOPLEFT", 16, y)
            row.icon:SetTexture(SafeGetItemIcon(row.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.icon:Show()

            row.label:ClearAllPoints()
            row.label:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
            row.label:SetText(string.format("|cff1eff00%s|r  (%d in bags -> %dx)", row.name, bagCount, combines))
            row.label:Show()

            row.btn:ClearAllPoints()
            row.btn:SetPoint("RIGHT", cf, "TOPRIGHT", -16, y - 10)
            row.btn:Show()
        else
            row.icon:Hide()
            row.label:Hide()
            row.btn:Hide()
        end
    end

    combineUI.scrollTargetID = firstID
    if combineUI.scrollBtn then
        if firstID then
            combineUI.scrollBtn:SetAttribute("type", "macro")
            combineUI.scrollBtn:SetAttribute("macrotext", "/use item:" .. firstID)
        else
            combineUI.scrollBtn:SetAttribute("type", nil)
            combineUI.scrollBtn:SetAttribute("macrotext", nil)
        end
    end

    if visibleCount > 0 then
        cf:SetHeight(58 + (visibleCount * 28) + 46)
        if showIfFound then
            cf:Show()
        end
    elseif autoHideIfEmpty then
        cf:Hide()
    end

    if combineUI.UpdateScrollBinding then
        combineUI.UpdateScrollBinding()
    end
end

------------------------------------------------------------
-- 4. Refresh UI, History & Timer Logic
------------------------------------------------------------
local function FreezeLegacyHistory()
    EnsureDB()
    local frozen = 0
    for _, entry in ipairs(SalvagerTrackerDB.history) do
        if not entry.grossMats and entry.mats then
            local g = ComputeMatsGrossValue(entry.mats)
            if g > 0 then
                entry.grossMats = g
                entry.netMats = math.floor(g * 0.95)
                frozen = frozen + 1
            end
        end
    end
    if frozen > 0 then
        print("|cff00ff00[Disenchanting Suite]|r Permanently locked prices for " .. frozen .. " legacy batch(es).")
    end
end

local function ApplyHistoryColumnLayout()
    local cols
    if ns.isPro then
        historyUI.headers.bracket:Show()
        cols = {
            idx     = { x = 4,   w = 28  },
            date    = { x = 34,  w = 112 },
            items   = { x = 200, w = 42  },
            spend   = { x = 248, w = 96  },
            net     = { x = 350, w = 96  },
            profit  = { x = 452, w = 186 },
            actions = { x = 646, w = 114 },
        }
    else
        historyUI.headers.bracket:Hide()
        cols = {
            idx     = { x = 4,   w = 28  },
            date    = { x = 34,  w = 116 },
            items   = { x = 156, w = 46  },
            spend   = { x = 210, w = 108 },
            net     = { x = 326, w = 108 },
            profit  = { x = 442, w = 196 },
            actions = { x = 646, w = 114 },
        }
    end

    for key, cfg in pairs(cols) do
        local hdr = historyUI.headers[key]
        if hdr then
            hdr:ClearAllPoints()
            hdr:SetPoint("TOPLEFT", cfg.x, -48)
            hdr:SetWidth(cfg.w)
        end
    end

    for i, row in ipairs(historyUI.rows) do
        local y = -48 - (26 * i)
        if not ns.isPro then
            row.bracket:Hide()
        end
        for _, key in ipairs({ "idx", "date", "items", "spend", "net", "profit" }) do
            local fs = row[key]
            local cfg = cols[key]
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", cfg.x, y)
            fs:SetWidth(cfg.w)
        end
    end
end

local function UpdateHistoryUI()
    EnsureDB()
    FreezeLegacyHistory()
    ApplyHistoryColumnLayout()
    local hist = SalvagerTrackerDB.history
    local totalBatches = #hist

    local totalItems, totalSpend, totalNet = 0, 0, 0
    for i = 1, totalBatches do
        local m = GetHistoryEntryMetrics(hist[i])
        totalItems = totalItems + m.items
        totalSpend = totalSpend + m.spend
        totalNet = totalNet + m.netMats
    end

    local totalProfit = totalNet - totalSpend
    local totalROI = (totalSpend > 0) and ((totalProfit / totalSpend) * 100) or 0
    local profitColor = totalProfit >= 0 and "|cff00ff00" or "|cffff4444"

    historyUI.summaryText:SetText(string.format(
        "Saved Batches: |cffffffff%d|r   |   Total Items: |cffffffff%d|r   |   Total Spend: %s\n" ..
        "Total Net Return: %s   |   Cumulative Profit: %s%s (%.1f%% ROI)|r",
        totalBatches, totalItems, FormatMoney(totalSpend),
        FormatMoney(totalNet), profitColor, FormatMoney(totalProfit), totalROI
    ))

    local totalPages = math.max(1, math.ceil(totalBatches / historyUI.perPage))
    if historyUI.page > totalPages then historyUI.page = totalPages end
    if historyUI.page < 1 then historyUI.page = 1 end

    historyUI.pageText:SetText(string.format("Page %d / %d", historyUI.page, totalPages))
    if historyUI.page > 1 then historyUI.prevBtn:Enable() else historyUI.prevBtn:Disable() end
    if historyUI.page < totalPages then historyUI.nextBtn:Enable() else historyUI.nextBtn:Disable() end
    if totalBatches > 0 then historyUI.exportAllBtn:Enable() else historyUI.exportAllBtn:Disable() end

    if totalBatches == 0 then
        historyUI.emptyText:Show()
    else
        historyUI.emptyText:Hide()
    end

    local startOffset = (historyUI.page - 1) * historyUI.perPage
    for i = 1, historyUI.perPage do
        local row = historyUI.rows[i]
        local realIdx = totalBatches - startOffset - (i - 1)
        if realIdx >= 1 and hist[realIdx] then
            local m = GetHistoryEntryMetrics(hist[realIdx])
            local pColor = m.profit >= 0 and "|cff00ff00" or "|cffff4444"

            row.idx:SetText("#" .. realIdx)
            row.date:SetText(m.timestamp ~= "" and m.timestamp or "--")
            if ns.isPro then
                row.bracket:SetText(m.bracket)
            end
            row.items:SetText(tostring(m.items))
            row.spend:SetText(FormatMoney(m.spend))
            row.net:SetText(FormatMoney(m.netMats))
            row.profit:SetText(string.format("%s%s (%.1f%%)|r", pColor, FormatMoney(m.profit), m.roi))

            row.exportBtn:SetScript("OnClick", function()
                exportState.mode = "history"
                exportState.historyIndex = realIdx
                RefreshExportBox()
                exportFrame:Show()
            end)

            row.delBtn:SetScript("OnClick", function()
                EnsureDB()
                if SalvagerTrackerDB.history[realIdx] then
                    table.remove(SalvagerTrackerDB.history, realIdx)
                    print("|cffffaa00[Disenchanting Suite]|r Deleted batch #" .. realIdx .. " from history.")
                    UpdateHistoryUI()
                end
            end)

            row.idx:Show()
            row.date:Show()
            if ns.isPro then
                row.bracket:Show()
            else
                row.bracket:Hide()
            end
            row.items:Show()
            row.spend:Show()
            row.net:Show()
            row.profit:Show()
            row.exportBtn:Show()
            row.delBtn:Show()
        else
            row.idx:Hide()
            row.date:Hide()
            row.bracket:Hide()
            row.items:Hide()
            row.spend:Hide()
            row.net:Hide()
            row.profit:Hide()
            row.exportBtn:Hide()
            row.delBtn:Hide()
        end
    end
end

historyUI.prevBtn:SetScript("OnClick", function()
    historyUI.page = math.max(1, historyUI.page - 1)
    UpdateHistoryUI()
end)

historyUI.nextBtn:SetScript("OnClick", function()
    historyUI.page = historyUI.page + 1
    UpdateHistoryUI()
end)

historyUI.exportAllBtn:SetScript("OnClick", function()
    exportState.mode = "history_all"
    exportState.historyIndex = nil
    RefreshExportBox()
    exportFrame:Show()
end)

local function UpdateBracketTableUI()
    if not ns.isPro then
        bracketUI.divider:Hide()
        bracketUI.title:Hide()
        bracketUI.emptyText:Hide()
        for _, hdr in ipairs(bracketUI.headers) do
            hdr:Hide()
        end
        for _, row in ipairs(bracketUI.rows) do
            row.bracket:Hide()
            row.items:Hide()
            row.spend:Hide()
            row.net:Hide()
            row.profit:Hide()
        end
        return
    end

    bracketUI.divider:Show()
    bracketUI.title:Show()
    for _, hdr in ipairs(bracketUI.headers) do
        hdr:Show()
    end

    local totalDE = GetTotalDisenchantedItems()
    local rowIdx = 0

    for _, bName in ipairs(BRACKET_ORDER) do
        local m = GetBracketMetrics(bName, totalDE)
        if m then
            rowIdx = rowIdx + 1
            local row = bracketUI.rows[rowIdx]
            if row then
                local color = m.netProfit >= 0 and "|cff00ff00" or "|cffff4444"
                row.bracket:SetText(bName)
                row.items:SetText(tostring(m.items))
                row.spend:SetText(string.format("%s (%s/ea)", FormatMoney(m.spend), FormatSilver(m.spendPerItem)))
                row.net:SetText(string.format("%s (%s/ea)", FormatMoney(m.netReturn), FormatSilver(m.netPerItem)))
                row.profit:SetText(string.format("%s%s (%s/ea)|r", color, FormatMoney(m.netProfit), FormatSignedSilver(m.profitPerItem)))
                row.bracket:Show()
                row.items:Show()
                row.spend:Show()
                row.net:Show()
                row.profit:Show()
            end
        end
    end

    for i = rowIdx + 1, #bracketUI.rows do
        local row = bracketUI.rows[i]
        row.bracket:Hide()
        row.items:Hide()
        row.spend:Hide()
        row.net:Hide()
        row.profit:Hide()
    end

    if rowIdx == 0 then
        bracketUI.emptyText:Show()
    else
        bracketUI.emptyText:Hide()
    end
end

local function UpdateBuffStatusUI()
    if not (session and session.active) then
        buffStatusText:SetText("|cff888888Salvager Buff: Batch off|r")
        return
    end
    local hasBuff, aurasUnreadable = HasSalvagerBuff()
    if hasBuff then
        buffStatusText:SetText("|cff00ff00Salvager Buff: ACTIVE|r")
    elseif aurasUnreadable then
        buffStatusText:SetText("|cffffaa00Salvager Buff: Restricted|r")
    elseif session.includeSalvager then
        buffStatusText:SetText("|cffff2222Salvager Buff: MISSING!|r")
    else
        buffStatusText:SetText("|cff888888Salvager Buff: Disabled|r")
    end
end

local function UpdateTimerUI()
    local elapsed = GetSessionElapsed()
    local rem = SALVAGER_DURATION - elapsed

    if not session.includeSalvager then
        timerHeaderLeft:SetText("Session Stopwatch (No Salvager)")
        timerHeaderRight:SetText("Elapsed: |cffffffff" .. FormatTime(elapsed) .. "|r")
        timerBar:SetValue(SALVAGER_DURATION)
        timerBar:SetStatusBarColor(0.25, 0.55, 0.85)
        timerBarText:SetText(session.active and ("Stopwatch Running: " .. FormatTime(elapsed)) or ("Stopped at " .. FormatTime(elapsed)))
        resetTimerBtn:SetText("Reset Stopwatch")
    else
        timerHeaderLeft:SetText("Arcane Salvager Timer (15:00)")
        resetTimerBtn:SetText("Reset Timer (15:00)")
        if rem > 0 then
            timerHeaderRight:SetText(string.format("Elapsed: |cffffffff%s|r  |  Remaining: |cffffffff%s|r", FormatTime(elapsed), FormatTime(rem)))
            timerBar:SetValue(rem)
            if rem <= 60 then
                timerBar:SetStatusBarColor(0.85, 0.15, 0.15)
            elseif rem <= 180 then
                timerBar:SetStatusBarColor(0.90, 0.65, 0.10)
            else
                timerBar:SetStatusBarColor(0.15, 0.75, 0.25)
            end

            if session.active then
                if not session.startTime then
                    timerBarText:SetText("Waiting for Arcane Salvager buff...")
                else
                    timerBarText:SetText(FormatTime(rem) .. " remaining")
                end
            elseif elapsed > 0 then
                timerBarText:SetText("Stopped — " .. FormatTime(elapsed) .. " elapsed")
            else
                timerBarText:SetText("Ready — Click Start Batch when you drop your Salvager")
            end
        else
            local over = math.abs(rem)
            timerHeaderRight:SetText(string.format("Elapsed: |cffffffff%s|r  |  |cffff4444EXPIRED (+%s)|r", FormatTime(elapsed), FormatTime(over)))
            timerBar:SetValue(0)
            timerBar:SetStatusBarColor(0.85, 0.15, 0.15)
            timerBarText:SetText("|cffff4444SALVAGER EXPIRED (+" .. FormatTime(over) .. ")|r")
        end
    end

    local countForPace = math.max(GetTotalDisenchantedItems(), session.itemsBought)
    if elapsed >= 5 and countForPace > 0 then
        local perMin = countForPace / (elapsed / 60)
        local proj15 = math.floor(perMin * 15 + 0.5)
        paceText:SetText(string.format("Pace: |cffffffff%.1f/min|r  |  Est. 15m: |cffffffff~%d items|r  |  Alerts: 2m, 1m, 0m", perMin, proj15))
    else
        paceText:SetText("Pace: -- items/min  |  Alerts at 2:00, 1:00, and 0:00")
    end
end

local function SyncSalvagerBuffState()
    if not (session.active and session.includeSalvager) then return end

    local hasBuff, aurasUnreadable = HasSalvagerBuff()
    if aurasUnreadable then return end

    if hasBuff then
        session.hadSalvagerBuff = true
        if not session.startTime then
            session.startTime = GetTime()
            if frame:IsShown() and sessionPanel:IsShown() then
                UpdateTimerUI()
            end
            print("|cff00ff00[Disenchanting Suite]|r Arcane Salvager buff detected — 15:00 timer started!")
        end
    elseif session.hadSalvagerBuff then
        session.hadSalvagerBuff = false
        local now = GetTime()
        session.lastBuffSoundWarn = now
        session.lastBuffChatWarn = now
        PlayMissingBuffAlarm()
        print("|cffff2222[Disenchanting Suite] WARNING: Arcane Salvager buff EXPIRED! Stop disenchanting!|r")
    end
end

local function CheckMissingSalvagerBuff()
    if not (session.active and session.includeSalvager) then return end
    SyncSalvagerBuffState()
    local hasBuff, aurasUnreadable = HasSalvagerBuff()
    if hasBuff or aurasUnreadable then return end

    local now = GetTime()
    if not session.lastBuffSoundWarn or (now - session.lastBuffSoundWarn) >= BUFF_SOUND_THROTTLE then
        session.lastBuffSoundWarn = now
        PlayMissingBuffAlarm()
    end
    if not session.lastBuffChatWarn or (now - session.lastBuffChatWarn) >= BUFF_CHAT_THROTTLE then
        session.lastBuffChatWarn = now
        print("|cffff2222[Disenchanting Suite] WARNING: Arcane Salvager buff is MISSING! Check range or drop a new Salvager.|r")
    end
end

local tickAccum = 0
timerTicker:SetScript("OnUpdate", function(_, dt)
    if not session.active then return end
    tickAccum = tickAccum + dt
    if tickAccum < 0.25 then return end
    tickAccum = 0

    SyncSalvagerBuffState()

    local elapsed = GetSessionElapsed()
    local rem = SALVAGER_DURATION - elapsed

    if session.includeSalvager and session.startTime then
        if rem <= 120 and not session.warned2m then
            session.warned2m = true
            PlayAlertSound()
            print("|cffffcc00[Disenchanting Suite]|r 2 minutes left on Arcane Salvager!")
        elseif rem <= 60 and not session.warned1m then
            session.warned1m = true
            PlayAlertSound()
            print("|cffff5500[Disenchanting Suite]|r 1 minute left on Arcane Salvager!")
        elseif rem <= 0 and not session.warned0m then
            session.warned0m = true
            PlayAlertSound()
            print("|cffff2222[Disenchanting Suite]|r 15:00 reached — Arcane Salvager has expired!")
        end
    end

    if frame:IsShown() and sessionPanel:IsShown() then
        UpdateTimerUI()
        UpdateBuffStatusUI()
    end
end)

UpdateSniperUI = function(allowSpikeAlert)
    EnsureDB()
    local priceSrcCounts = {}
    local baseSrcCounts = {}

    local lowPct = SalvagerTrackerDB.thresholds.low or 85
    local highPct = SalvagerTrackerDB.thresholds.high or 120
    local ownedSpikes = {}
    local bankSellAlerts = {}

    for _, row in ipairs(matRows) do
        row.bankSellAlert = nil
        activePriceSource = "None"
        local p = GetMaterialPrice(row.id)
        if p > 0 then
            if activePriceSource ~= "None" then
                priceSrcCounts[activePriceSource] = (priceSrcCounts[activePriceSource] or 0) + 1
            end
            if allowSpikeAlert or not SalvagerTrackerDB.rollingAvg[row.id] then
                UpdateRollingAverage(row.id, p)
            end
            local ph = SalvagerTrackerDB.priceHistory[row.id]
            if allowSpikeAlert or type(ph) ~= "table" or #ph == 0 then
                RecordPriceHistory(row.id, p)
            end

            activeBaselineSource = "None"
            local baseline, baselineSrc = GetMaterialBaseline(row.id)
            if baseline > 0 then
                local bLabel = "None"
                if baselineSrc == "TSM" and activeBaselineSource ~= "None" then
                    bLabel = activeBaselineSource
                elseif baselineSrc == "Avg" then
                    bLabel = "Rolling Avg"
                elseif baselineSrc and baselineSrc ~= "" then
                    bLabel = baselineSrc
                end
                if bLabel ~= "None" then
                    baseSrcCounts[bLabel] = (baseSrcCounts[bLabel] or 0) + 1
                end
            end
            local ratioPct = (baseline > 0) and ((p / baseline) * 100) or 100

            local isSellFlagged, abovePct = GetMaterialSellStatus(row.id)
            if isSellFlagged then
                local _, _, bankOwned = GetOwnedMatCounts(row.id)
                if bankOwned > 0 then
                    row.bankSellAlert = { bankCount = bankOwned, abovePct = abovePct }
                    local pctLabel = (abovePct > 0) and ("+" .. abovePct .. "%") or "+<1%"
                    table.insert(bankSellAlerts, string.format("%dx %s (%s)", bankOwned, row.name, pctLabel))
                end
            end

            if baseline > 0 and ratioPct <= lowPct then
                local belowPct = math.floor((100 - ratioPct) + 0.5)
                row.priceFS:SetText("|cffff6666" .. FormatSilver(p) .. "|r")
                row.alertFS:SetText(string.format("|cffff3333[HOLD -%d%%]|r", belowPct))
                row.signalInfo = {
                    kind = "HOLD",
                    price = p,
                    baseline = baseline,
                    baselineSrc = baselineSrc,
                    ratioPct = ratioPct,
                    lowPct = lowPct,
                    highPct = highPct,
                }
            elseif baseline > 0 and ratioPct >= highPct then
                local abovePct = math.floor((ratioPct - 100) + 0.5)
                local totalOwned, bagOwned, bankOwned = GetOwnedMatCounts(row.id)
                row.priceFS:SetText("|cff00ff00" .. FormatSilver(p) .. "|r")
                row.alertFS:SetText(string.format("|cff00ff00[SELL! +%d%%]|r", abovePct))
                row.signalInfo = {
                    kind = "SELL",
                    price = p,
                    baseline = baseline,
                    baselineSrc = baselineSrc,
                    ratioPct = ratioPct,
                    lowPct = lowPct,
                    highPct = highPct,
                    abovePct = abovePct,
                    totalCount = totalOwned,
                    bagCount = bagOwned,
                    bankCount = bankOwned,
                }

                if allowSpikeAlert and totalOwned > 0 then
                    local now = GetTime()
                    ns.lastSellSpikeAlert = ns.lastSellSpikeAlert or {}
                    local lastAt = ns.lastSellSpikeAlert[row.id]
                    if not lastAt or (now - lastAt) >= 60 then
                        ns.lastSellSpikeAlert[row.id] = now
                        if bankOwned > 0 and bagOwned > 0 then
                            table.insert(ownedSpikes, string.format("%dx %s (+%d%%, %d in Bags / %d in Bank)", totalOwned, row.name, abovePct, bagOwned, bankOwned))
                        elseif bankOwned > 0 then
                            table.insert(ownedSpikes, string.format("%dx %s (+%d%%, %d in Bank)", totalOwned, row.name, abovePct, bankOwned))
                        else
                            table.insert(ownedSpikes, string.format("%dx %s (+%d%%)", totalOwned, row.name, abovePct))
                        end
                    end
                end
            else
                if baseline > 0 and p < baseline then
                    row.priceFS:SetText("|cffffcc00" .. FormatSilver(p) .. "|r")
                else
                    row.priceFS:SetText("|cffffffff" .. FormatSilver(p) .. "|r")
                end
                row.alertFS:SetText("")
                row.signalInfo = nil
            end
        else
            row.priceFS:SetText("|cffff44440.00s|r")
            row.alertFS:SetText("")
            row.signalInfo = nil
        end
    end

    if #bankSellAlerts > 0 then
        bankAlertText:SetText("|cff00ff00BANK SELL REMINDER:|r " .. table.concat(bankSellAlerts, ", "))
        bankAlertText:Show()
    else
        bankAlertText:SetText("")
        bankAlertText:Hide()
    end

    if allowSpikeAlert and #ownedSpikes > 0 then
        PlayAlertSound()
        print("|cff00ff00[Disenchanting Suite] SELL SPIKE:|r " .. table.concat(ownedSpikes, ", "))
    end

    local function pickPrimary(counts)
        local bestKey, bestCnt = "None", 0
        for k, cnt in pairs(counts) do
            if cnt > bestCnt or (cnt == bestCnt and k < bestKey) then
                bestKey, bestCnt = k, cnt
            end
        end
        return bestKey
    end
    activePriceSource = pickPrimary(priceSrcCounts)
    activeBaselineSource = pickPrimary(baseSrcCounts)

    local salvCost = GetSalvagerCraftCost()
    sniperFooter:SetText(
        "Arcane Salvager Craft Cost: " .. FormatMoney(salvCost) .. "  |cffaaaaaa(2x Vision Dust + 1x L. Nether)|r\n" ..
        "Price Source: |cffffffff" .. activePriceSource .. "|r   |   Baseline: |cffffffff" .. activeBaselineSource .. "|r\n" ..
        "Alerts: |cffff3333[HOLD]|r <= " .. lowPct .. "%   |   |cff00ff00[SELL!]|r >= " .. highPct .. "%"
    )

    local bankGross, bankNet = ComputeBankedMatsValue()
    if bankGross > 0 then
        bankValueText:SetText("Banked Mats Value: " .. FormatMoney(bankGross) .. "  |cffaaaaaa(Post-5%: " .. FormatMoney(bankNet) .. ")|r")
    else
        bankValueText:SetText("Banked Mats Value: |cff8888880c (Open bank once to sync)|r")
    end

    if ns and ns.sniperHooks then
        for _, fn in ipairs(ns.sniperHooks) do
            if type(fn) == "function" then
                fn(sniperFooter)
            end
        end
    end

    if graphUI.frame and graphUI.frame:IsShown() then
        RefreshPriceGraph()
    end

    if ns and ns.UpdateMatScanUI then
        ns.UpdateMatScanUI()
    end
end

local function UpdateSessionUI()
    local stateStr = session.active and "|cff00ff00RECORDING (Open AH Mail & Disenchant)|r" or "|cffffaa00STOPPED|r"
    statusText:SetText("Status: " .. stateStr)

    local grossMats = 0
    local matLines = { "|cffffd700Materials Looted:|r" }
    for itemID, count in pairs(session.mats) do
        local price = GetMaterialPrice(itemID)
        local val = price * count
        grossMats = grossMats + val
        table.insert(matLines, string.format("  %dx %s  (%s)", count, MAT_NAMES[itemID] or itemID, FormatMoney(val)))
    end
    if #matLines == 1 then
        table.insert(matLines, "  None yet.")
    end

    local activeSalvCost = session.includeSalvager and session.salvagerCost or 0
    local netMats = math.floor(grossMats * 0.95)
    local totalSpend = session.mailSpend + activeSalvCost
    local profit = netMats - totalSpend
    local roi = (totalSpend > 0) and ((profit / totalSpend) * 100) or 0
    local profitColor = profit >= 0 and "|cff00ff00" or "|cffff4444"

    statsText:SetText(string.format(
        "Items Looted from AH Mail:  |cffffffff%d|r\n" ..
        "AH Mail Buyout Spend:       %s\n" ..
        "Arcane Salvager Cost:       %s\n" ..
        "Total Batch Spend:          %s\n\n" ..
        "Gross Mats Value:           %s\n" ..
        "Net Mats (After 5%% Cut):    %s\n" ..
        "Net Profit:                 %s%s (%.1f%% ROI)|r",
        session.itemsBought,
        FormatMoney(session.mailSpend),
        FormatMoney(activeSalvCost),
        FormatMoney(totalSpend),
        FormatMoney(grossMats),
        FormatMoney(netMats),
        profitColor, FormatMoney(profit), roi
    ))

    matsText:SetText(table.concat(matLines, "\n"))
    UpdateBracketTableUI()
    UpdateTimerUI()
    UpdateBuffStatusUI()
end

------------------------------------------------------------
-- 4F. Built-in Enchanting Material AH Scanner
------------------------------------------------------------
local matScan = {
    scanning = false,
    ahOpen = false,
    done = 0,
    total = 0,
    found = 0,
    misses = 0,
    seq = 0,
    startedAt = 0,
    pending = {},
    updatedIds = {},
    queue = {},
    busy = nil,
    blockedAt = nil,
    dropRestUntil = 0,
    lastDropAt = 0,
    polling = false,
}

do
    local AH = C_AuctionHouse
    local PROBE_WAIT = 0.5
    local RETRY_WAITS = { 1.5, 3.0, 4.5 }
    local READY_POLL = 0.5
    local READY_MAX = 10.0
    local MISS_MAX = 4
    local PRICE_SORT = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
    local MAT_SORTS = { { sortOrder = PRICE_SORT, reverseSort = false } }

    local SCAN_IDS = {}
    do
        local seen = {}
        local function addId(id)
            if id and not seen[id] then
                seen[id] = true
                table.insert(SCAN_IDS, id)
            end
        end
        for _, m in ipairs(PRICE_DISPLAY_LIST) do addId(m.id) end
        for _, m in ipairs(LESSER_ESSENCE_LIST) do addId(m.id) end
        for _, id in ipairs({ 10940, 10938, 10939, 10978, 20725 }) do addId(id) end
    end

    local function IsAHOpen()
        return matScan.ahOpen
            or (AuctionFrame and AuctionFrame:IsShown())
            or (AuctionHouseFrame and AuctionHouseFrame:IsShown())
            or false
    end

    local function FormatScanAge(ts)
        if not ts or ts <= 0 then
            return "Never scanned"
        end
        local diff = math.max(0, time() - ts)
        if diff < 60 then
            return "Scanned <1m ago"
        elseif diff < 3600 then
            return string.format("Scanned %dm ago", math.floor(diff / 60))
        elseif diff < 86400 then
            return string.format("Scanned %dh ago", math.floor(diff / 3600))
        else
            return string.format("Scanned %dd ago", math.floor(diff / 86400))
        end
    end

    local function NotifyMatScanHooks(phase)
        if ns and ns.matScanHooks then
            for _, fn in ipairs(ns.matScanHooks) do
                if type(fn) == "function" then
                    local ok, err = pcall(fn, phase, matScan)
                    if not ok and geterrorhandler then geterrorhandler()(err) end
                end
            end
        end
    end

    local STALE_PRICE_SECONDS = 3600

    local function AreMatPricesStale()
        local lastTs = (type(SalvagerTrackerDB) == "table" and type(SalvagerTrackerDB.ahMatPrices) == "table")
            and tonumber(SalvagerTrackerDB.ahMatPrices.lastScan) or 0
        if not lastTs or lastTs <= 0 then
            return true
        end
        return (time() - lastTs) > STALE_PRICE_SECONDS
    end
    ns.AreMatPricesStale = AreMatPricesStale

    local function EnsureScanButtonGlow(btn)
        if not btn or btn._stGlow then
            return btn and btn._stGlow or nil
        end
        local tex = btn:CreateTexture(nil, "OVERLAY", nil, 7)
        tex:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        tex:SetTexCoord(0.16, 0.84, 0.22, 0.78)
        tex:SetBlendMode("ADD")
        tex:SetVertexColor(1, 0.82, 0.15, 1)
        tex:SetAlpha(1)
        tex:SetPoint("TOPLEFT", btn, "TOPLEFT", -10, 5)
        tex:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 10, -5)
        tex:Hide()

        local ag = tex:CreateAnimationGroup()
        ag:SetLooping("BOUNCE")
        local alphaAnim = ag:CreateAnimation("Alpha")
        alphaAnim:SetFromAlpha(0.25)
        alphaAnim:SetToAlpha(0.90)
        alphaAnim:SetDuration(0.9)
        alphaAnim:SetSmoothing("IN_OUT")

        btn._stGlow = { tex = tex, ag = ag }
        return btn._stGlow
    end

    local function UpdateScanButtonGlow(btn)
        local glow = EnsureScanButtonGlow(btn)
        if not glow then
            return
        end
        local shouldGlow = AreMatPricesStale() and not matScan.scanning
        if shouldGlow then
            glow.tex:Show()
            if not glow.ag:IsPlaying() then
                glow.ag:Play()
            end
        else
            if glow.ag:IsPlaying() then
                glow.ag:Stop()
            end
            glow.tex:Hide()
        end
    end
    ns.UpdateScanButtonGlow = UpdateScanButtonGlow

    local function UpdateMatScanUI()
        local ahOpen = IsAHOpen()
        if scanMatsBtn then
            if not ahOpen then
                scanMatsBtn:Disable()
                scanMatsBtn:SetText("Open AH")
            elseif matScan.scanning then
                scanMatsBtn:Enable()
                scanMatsBtn:SetText(string.format("|cffffd700Scan %d/%d|r", matScan.done, matScan.total))
            else
                scanMatsBtn:Enable()
                scanMatsBtn:SetText("Scan Mats")
            end
            UpdateScanButtonGlow(scanMatsBtn)
        end
        if matScanAgeText then
            local lastTs = (type(SalvagerTrackerDB) == "table" and type(SalvagerTrackerDB.ahMatPrices) == "table")
                and SalvagerTrackerDB.ahMatPrices.lastScan or 0
            matScanAgeText:SetText(FormatScanAge(lastTs))
        end
    end
    ns.UpdateMatScanUI = UpdateMatScanUI

    local function ComputeLow10Price(allRows, nonBaitRows, allUnits, nonBaitUnits, baitUnits, totalMine, itemID)
        if #allRows == 0 then return nil end
        table.sort(allRows, function(a, b) return a[1] < b[1] end)
        table.sort(nonBaitRows, function(a, b) return a[1] < b[1] end)

        local rows, poolUnits
        if nonBaitUnits >= 2 then
            rows = nonBaitRows
            poolUnits = nonBaitUnits
            if AH and AH.GetCommoditySearchResultsQuantity then
                local ok, fullQty = pcall(AH.GetCommoditySearchResultsQuantity, itemID)
                local secret = issecretvalue and issecretvalue(fullQty)
                if ok and type(fullQty) == "number" and not secret then
                    local fullAvail = math.max(0, fullQty - totalMine - baitUnits)
                    if fullAvail > poolUnits then poolUnits = fullAvail end
                end
            end
        else
            rows = allRows
            poolUnits = allUnits
            if #rows >= 3 and rows[1][2] == 1 and rows[1][1] < (rows[2][1] * 0.70) then
                table.remove(rows, 1)
                poolUnits = math.max(1, poolUnits - 1)
            end
            if AH and AH.GetCommoditySearchResultsQuantity then
                local ok, fullQty = pcall(AH.GetCommoditySearchResultsQuantity, itemID)
                local secret = issecretvalue and issecretvalue(fullQty)
                if ok and type(fullQty) == "number" and not secret then
                    local fullAvail = math.max(0, fullQty - totalMine)
                    if fullAvail > poolUnits then poolUnits = fullAvail end
                end
            end
        end

        if #rows == 0 or poolUnits <= 0 then return nil end
        local targetUnits = math.max(1, math.floor((poolUnits * 10 + 99) / 100))

        local taken, sum, lo, hi = 0, 0, nil, nil
        for _, r in ipairs(rows) do
            if taken >= targetUnits then break end
            local takeQty = math.min(r[2], targetUnits - taken)
            if takeQty > 0 then
                taken = taken + takeQty
                sum = sum + (takeQty * r[1])
                lo = lo or r[1]
                hi = r[1]
            end
        end
        if taken == 0 then return nil end

        local avgPrice
        if hi <= (lo * 1.5) then
            avgPrice = math.floor((sum / taken) + 0.5)
        else
            local mid = math.ceil(taken / 2)
            local counted = 0
            for _, r in ipairs(rows) do
                counted = counted + r[2]
                if counted >= mid then
                    avgPrice = r[1]
                    break
                end
            end
            avgPrice = avgPrice or math.floor((sum / taken) + 0.5)
        end

        return {
            price = avgPrice,
            lo = rows[1][1],
            units = poolUnits,
            t = time(),
        }
    end

    local function MakeMatItemKey(itemID)
        if AH and AH.MakeItemKey then
            return AH.MakeItemKey(itemID, 0, 0, 0)
        end
        return { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
    end

    local function ReadScannedMatResult(itemID)
        if not AH then return nil end
        local allRows, nonBaitRows = {}, {}
        local allUnits, nonBaitUnits, baitUnits, totalMine = 0, 0, 0, 0

        if AH.GetNumCommoditySearchResults and AH.GetCommoditySearchResultInfo then
            local n = AH.GetNumCommoditySearchResults(itemID) or 0
            for i = 1, n do
                local r = AH.GetCommoditySearchResultInfo(itemID, i)
                local price = r and r.unitPrice
                local qty = tonumber(r and r.quantity) or 0
                if type(price) == "number" and price > 0 and qty > 0 then
                    local own = math.min(qty, tonumber(r.numOwnerItems) or 0)
                    local avail = qty - own
                    totalMine = totalMine + own
                    if avail > 0 then
                        table.insert(allRows, { price, avail })
                        allUnits = allUnits + avail
                        if avail > 1 then
                            table.insert(nonBaitRows, { price, avail })
                            nonBaitUnits = nonBaitUnits + avail
                        else
                            baitUnits = baitUnits + 1
                        end
                    end
                end
            end
        end

        if #allRows == 0 and AH.GetNumItemSearchResults and AH.GetItemSearchResultInfo then
            local key = MakeMatItemKey(itemID)
            local n = AH.GetNumItemSearchResults(key) or 0
            for i = 1, n do
                local r = AH.GetItemSearchResultInfo(key, i)
                if r and type(r.buyoutAmount) == "number" and r.buyoutAmount > 0 then
                    local qty = math.max(1, tonumber(r.quantity) or 1)
                    if r.containsOwnerItem then
                        totalMine = totalMine + qty
                    else
                        local unitPrice = math.floor((r.buyoutAmount / qty) + 0.5)
                        table.insert(allRows, { unitPrice, qty })
                        allUnits = allUnits + qty
                        if qty > 1 then
                            table.insert(nonBaitRows, { unitPrice, qty })
                            nonBaitUnits = nonBaitUnits + qty
                        else
                            baitUnits = baitUnits + 1
                        end
                    end
                end
            end
        end

        return ComputeLow10Price(allRows, nonBaitRows, allUnits, nonBaitUnits, baitUnits, totalMine, itemID)
    end

    local function ClearMatQueue()
        if matScan.busy and matScan.busy.timer then
            matScan.busy.timer:Cancel()
        end
        matScan.busy = nil
        matScan.queue = {}
        matScan.blockedAt = nil
        matScan.dropRestUntil = 0
        matScan.lastDropAt = 0
    end

    local function CancelMatTasksForItem(itemID)
        local kept = {}
        for _, t in ipairs(matScan.queue) do
            if t.itemID ~= itemID then
                table.insert(kept, t)
            end
        end
        matScan.queue = kept
        if matScan.busy and matScan.busy.itemID == itemID then
            if matScan.busy.timer then matScan.busy.timer:Cancel() end
            matScan.busy = nil
        end
    end

    local PumpMatQueue

    local function FinishMatTask(ok)
        local t = matScan.busy
        matScan.busy = nil
        if t then
            if t.timer then t.timer:Cancel() end
            local cb = ok and t.onDone or t.onFail
            if cb then
                local fine, err = pcall(cb, t)
                if not fine and geterrorhandler then geterrorhandler()(err) end
            end
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0.05, PumpMatQueue)
        else
            PumpMatQueue()
        end
    end

    local function SendMatTask(t)
        t.tries = (t.tries or 0) + 1
        local ok = pcall(t.send)
        if not ok then
            FinishMatTask(false)
            return
        end
        if t.timer then t.timer:Cancel() end
        local waits = t.waits or RETRY_WAITS
        local waitTime = waits[math.min(t.tries, #waits)]
        if C_Timer and C_Timer.NewTimer then
            t.timer = C_Timer.NewTimer(waitTime, function()
                if matScan.busy ~= t then return end
                if t.check and t.check() then
                    FinishMatTask(true)
                    return
                end
                if t.tries < #waits then
                    SendMatTask(t)
                else
                    FinishMatTask(false)
                end
            end)
        end
    end

    local function PollMatReadySoon()
        if matScan.polling or not (C_Timer and C_Timer.After) then return end
        matScan.polling = true
        C_Timer.After(READY_POLL, function()
            matScan.polling = false
            PumpMatQueue()
        end)
    end

    PumpMatQueue = function()
        if matScan.busy or #matScan.queue == 0 then
            matScan.blockedAt = nil
            return
        end
        if not matScan.scanning or not IsAHOpen() then
            ClearMatQueue()
            return
        end
        local now = GetTime()
        if now < (matScan.dropRestUntil or 0) then
            PollMatReadySoon()
            return
        end
        local ready = AH and AH.IsThrottledMessageSystemReady and AH.IsThrottledMessageSystemReady()
        if AH and AH.IsThrottledMessageSystemReady and not ready then
            matScan.blockedAt = matScan.blockedAt or now
            if (now - matScan.blockedAt) < READY_MAX then
                PollMatReadySoon()
                return
            end
        end
        local t = table.remove(matScan.queue, 1)
        matScan.blockedAt = nil
        matScan.busy = t
        SendMatTask(t)
    end

    local function FinishMatScan(reason)
        ClearMatQueue()
        if not matScan.scanning then return end
        matScan.scanning = false
        matScan.pending = {}

        EnsureDB()
        local recordedCount = 0
        if matScan.found > 0 then
            SalvagerTrackerDB.ahMatPrices.lastScan = time()
            for id, price in pairs(matScan.updatedIds) do
                if price and price > 0 then
                    RecordPriceHistory(id, price)
                    recordedCount = recordedCount + 1
                end
            end
        end

        local elapsed = math.max(0.1, GetTime() - (matScan.startedAt or GetTime()))
        if reason == "complete" then
            print(string.format("|cff00ff00[Disenchanting Suite]|r Mat scan complete: %d/%d materials updated in %.1fs.", matScan.found, matScan.total, elapsed))
        elseif reason == "stalled" then
            print(string.format("|cffffaa00[Disenchanting Suite]|r Mat scan paused (AH stopped responding): %d/%d materials updated.", matScan.found, matScan.total))
        elseif reason == "stopped" then
            print(string.format("|cffffaa00[Disenchanting Suite]|r Mat scan stopped: %d/%d materials updated.", matScan.found, matScan.total))
        end

        UpdateSniperUI(matScan.found > 0)
        UpdateSessionUI()
        if historyPanel:IsShown() then
            UpdateHistoryUI()
        end
        UpdateMatScanUI()
        NotifyMatScanHooks("done")
    end

    local function StepMatProgress(answered)
        if not matScan.scanning then return end
        matScan.done = matScan.done + 1
        matScan.misses = answered and 0 or (matScan.misses + 1)

        if matScan.misses >= MISS_MAX and matScan.done < matScan.total then
            FinishMatScan("stalled")
            return
        end
        if matScan.done >= matScan.total then
            FinishMatScan("complete")
            return
        end

        UpdateMatScanUI()
        NotifyMatScanHooks("progress")
    end

    local function CollectScannedMat(itemID)
        if not (matScan.scanning and matScan.pending[itemID]) then return end
        matScan.pending[itemID] = nil

        local rec = ReadScannedMatResult(itemID)
        if rec and rec.price and rec.price > 0 then
            EnsureDB()
            SalvagerTrackerDB.ahMatPrices.items[itemID] = rec
            matScan.updatedIds[itemID] = rec.price
            matScan.found = matScan.found + 1
        end
        StepMatProgress(true)
    end

    local function EnqueueMatSearch(itemID, seq, waits, onFail)
        local key = MakeMatItemKey(itemID)
        table.insert(matScan.queue, {
            itemID = itemID,
            waits = waits,
            send = function()
                AH.SendSearchQuery(key, MAT_SORTS, true)
            end,
            check = function()
                if AH.GetNumCommoditySearchResults and (AH.GetNumCommoditySearchResults(itemID) or 0) > 0 then
                    return true
                end
                if AH.HasSearchResults and AH.HasSearchResults(key) then
                    return true
                end
                return false
            end,
            onDone = function()
                if matScan.seq == seq then
                    CollectScannedMat(itemID)
                end
            end,
            onFail = onFail,
        })
    end

    function matScan.Start()
        if matScan.scanning then return false end
        if not IsAHOpen() then
            print("|cffffaa00[Disenchanting Suite]|r Please open the Auction House before scanning materials.")
            UpdateMatScanUI()
            return false
        end
        if not (AH and AH.SendSearchQuery) then
            print("|cffff4444[Disenchanting Suite]|r Auction House search API is unavailable on this client.")
            return false
        end

        ClearMatQueue()
        matScan.seq = matScan.seq + 1
        local seq = matScan.seq
        matScan.scanning = true
        matScan.done = 0
        matScan.total = #SCAN_IDS
        matScan.found = 0
        matScan.misses = 0
        matScan.startedAt = GetTime()
        matScan.pending = {}
        matScan.updatedIds = {}

        NotifyMatScanHooks("start")
        UpdateMatScanUI()

        for _, id in ipairs(SCAN_IDS) do
            matScan.pending[id] = true
            EnqueueMatSearch(id, seq, { PROBE_WAIT }, function()
                if matScan.seq ~= seq or not matScan.scanning or not matScan.pending[id] then return end
                EnqueueMatSearch(id, seq, RETRY_WAITS, function()
                    if matScan.seq ~= seq or not matScan.scanning or not matScan.pending[id] then return end
                    matScan.pending[id] = nil
                    StepMatProgress(false)
                end)
                PumpMatQueue()
            end)
        end

        print(string.format("|cff00ff00[Disenchanting Suite]|r Scanning %d enchanting materials on the AH...", matScan.total))
        PumpMatQueue()
        return true
    end

    function matScan.Stop()
        if not matScan.scanning then return end
        FinishMatScan("stopped")
    end

    function matScan.IsRunning()
        return matScan.scanning and true or false
    end

    function matScan.GetProgress()
        local lastTs = (type(SalvagerTrackerDB) == "table" and type(SalvagerTrackerDB.ahMatPrices) == "table")
            and SalvagerTrackerDB.ahMatPrices.lastScan or 0
        return matScan.done, matScan.total, lastTs
    end

    ns.StartMatScan = matScan.Start
    ns.StopMatScan = matScan.Stop
    ns.IsMatScanRunning = matScan.IsRunning
    ns.GetMatScanProgress = matScan.GetProgress

    local function ToggleMainWindow()
        if frame:IsShown() then
            frame:Hide()
        else
            UpdateSniperUI(false)
            UpdateSessionUI()
            UpdateHistoryUI()
            frame:Show()
        end
    end
    ns.ToggleMainWindow = ToggleMainWindow

    local ahLaunchBtn = nil
    local function GetSavedAHBtnPosition()
        EnsureDB()
        local x = SalvagerTrackerDB and SalvagerTrackerDB.ahBtnX
        local y = SalvagerTrackerDB and SalvagerTrackerDB.ahBtnY
        if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge
            or type(y) ~= "number" or y ~= y or y == math.huge or y == -math.huge then
            return 8, 4
        end
        return x, y
    end

    local function EnsureAHLaunchButton()
        if not AuctionHouseFrame then return nil end
        if not ahLaunchBtn then
            local btn = CreateFrame("Button", "SalvagerTrackerAHButton", AuctionHouseFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
            btn:SetSize(140, 24)
            if btn.SetBackdrop then
                btn:SetBackdrop({
                    bgFile = "Interface\\Buttons\\WHITE8x8",
                    edgeFile = "Interface\\Buttons\\WHITE8x8",
                    tile = false, edgeSize = 1,
                    insets = { left = 1, right = 1, top = 1, bottom = 1 },
                })
                btn:SetBackdropColor(0.08, 0.14, 0.17, 0.94)
                btn:SetBackdropBorderColor(0.18, 0.62, 0.66, 0.85)
            end

            local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            lbl:SetPoint("CENTER")
            lbl:SetText("Disenchanting Suite")
            btn:SetSize(math.max(140, math.ceil((lbl:GetStringWidth() or 116) + 24)), 24)

            btn:SetMovable(true)
            btn:SetClampedToScreen(true)
            btn:RegisterForDrag("LeftButton")
            btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

            btn:SetScript("OnDragStart", function(self)
                self.isDragging = true
                self:StartMoving()
            end)

            btn:SetScript("OnDragStop", function(self)
                self:StopMovingOrSizing()
                self.isDragging = false
                self.suppressClick = true
                if C_Timer and C_Timer.After then
                    C_Timer.After(0.05, function()
                        self.suppressClick = false
                    end)
                else
                    self.suppressClick = false
                end
                local bLeft, bBottom = self:GetLeft(), self:GetBottom()
                local ahLeft = AuctionHouseFrame and AuctionHouseFrame:GetLeft()
                local ahTop = AuctionHouseFrame and AuctionHouseFrame:GetTop()
                if bLeft and bBottom and ahLeft and ahTop then
                    local x = bLeft - ahLeft
                    local y = bBottom - ahTop
                    EnsureDB()
                    SalvagerTrackerDB.ahBtnX = x
                    SalvagerTrackerDB.ahBtnY = y
                    self:ClearAllPoints()
                    self:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "TOPLEFT", x, y)
                end
            end)

            btn:SetScript("OnHide", function(self)
                if self.isDragging then
                    self:StopMovingOrSizing()
                    self.isDragging = false
                end
            end)

            btn:SetScript("OnEnter", function(self)
                if self.SetBackdropColor then
                    self:SetBackdropColor(0.12, 0.21, 0.25, 0.98)
                    self:SetBackdropBorderColor(0.28, 0.80, 0.84, 1.0)
                end
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText("Disenchanting Suite", 1, 1, 1)
                GameTooltip:AddLine("Left-Click: Toggle Tracker", 0.9, 0.9, 0.9)
                if type(ns.onAHButtonRightClick) == "function" then
                    if type(ns.onAHButtonRightClickLabel) == "string" and ns.onAHButtonRightClickLabel ~= "" then
                        GameTooltip:AddLine("Right-Click: " .. ns.onAHButtonRightClickLabel, 0.25, 0.9, 0.9)
                    end
                elseif ns.StartMatScan then
                    GameTooltip:AddLine("Right-Click: Scan Mat Prices", 0.25, 0.9, 0.9)
                end
                GameTooltip:AddLine("Drag: Move button", 0.65, 0.65, 0.65)
                GameTooltip:Show()
            end)

            btn:SetScript("OnLeave", function(self)
                if self.SetBackdropColor then
                    self:SetBackdropColor(0.08, 0.14, 0.17, 0.94)
                    self:SetBackdropBorderColor(0.18, 0.62, 0.66, 0.85)
                end
                GameTooltip:Hide()
            end)

            btn:SetScript("OnClick", function(self, button)
                if self.isDragging or self.suppressClick then return end
                if button == "RightButton" then
                    if type(ns.onAHButtonRightClick) == "function" then
                        ns.onAHButtonRightClick()
                    elseif ns.StartMatScan then
                        if ns.IsMatScanRunning and ns.IsMatScanRunning() then
                            if ns.StopMatScan then ns.StopMatScan() end
                        else
                            ns.StartMatScan()
                        end
                    end
                    return
                end
                ToggleMainWindow()
            end)

            ahLaunchBtn = btn
        end

        ahLaunchBtn:SetFrameLevel((AuctionHouseFrame:GetFrameLevel() or 1) + 10)
        local x, y = GetSavedAHBtnPosition()
        ahLaunchBtn:ClearAllPoints()
        ahLaunchBtn:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "TOPLEFT", x, y)
        return ahLaunchBtn
    end

    if AuctionHouseFrame then
        EnsureAHLaunchButton()
    end

    scanMatsBtn:SetScript("OnClick", function()
        if matScan.scanning then
            matScan.Stop()
        else
            matScan.Start()
        end
    end)
    scanMatsBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
        GameTooltip:SetText("Scan Enchanting Materials", 1, 1, 1)
        GameTooltip:AddLine("Queries live AH commodity prices (lowest 10% avg, ignoring single-unit bait) and feeds Market Prices, Price History & Deal caps.", 1, 0.82, 0, true)
        local lastTs = (type(SalvagerTrackerDB) == "table" and type(SalvagerTrackerDB.ahMatPrices) == "table")
            and SalvagerTrackerDB.ahMatPrices.lastScan or 0
        GameTooltip:AddLine("Status: " .. FormatScanAge(lastTs), 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    scanMatsBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    if frame and frame.HookScript then
        frame:HookScript("OnShow", function()
            UpdateMatScanUI()
        end)
    end
    if sniperPanel then
        local ageCheckAccum = 0
        sniperPanel:SetScript("OnUpdate", function(_, elapsed)
            ageCheckAccum = ageCheckAccum + (elapsed or 0)
            if ageCheckAccum < 30 then
                return
            end
            ageCheckAccum = 0
            if frame and frame:IsShown() and sniperPanel:IsShown() and not matScan.scanning then
                UpdateMatScanUI()
            end
        end)
    end

    local matEventFrame = CreateFrame("Frame")
    for _, ev in ipairs({
        "PLAYER_LOGIN",
        "AUCTION_HOUSE_SHOW",
        "AUCTION_HOUSE_CLOSED",
        "COMMODITY_SEARCH_RESULTS_UPDATED",
        "COMMODITY_SEARCH_RESULTS_ADDED",
        "ITEM_SEARCH_RESULTS_UPDATED",
        "ITEM_SEARCH_RESULTS_ADDED",
        "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
        "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
    }) do
        pcall(matEventFrame.RegisterEvent, matEventFrame, ev)
    end

    matEventFrame:SetScript("OnEvent", function(_, event, arg)
        if event == "PLAYER_LOGIN" then
            EnsureDB()
            UpdateMatScanUI()
            if AuctionHouseFrame then
                EnsureAHLaunchButton()
            end
        elseif event == "AUCTION_HOUSE_SHOW" then
            matScan.ahOpen = true
            EnsureAHLaunchButton()
            UpdateMatScanUI()
        elseif event == "AUCTION_HOUSE_CLOSED" then
            matScan.ahOpen = false
            ns.lastSellSpikeAlert = {}
            if matScan.scanning then
                FinishMatScan("closed")
            else
                UpdateMatScanUI()
            end
        elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
            if (matScan.dropRestUntil or 0) > 0 and (GetTime() - (matScan.lastDropAt or 0)) >= 0.8 then
                matScan.dropRestUntil = 0
            end
            PumpMatQueue()
        elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
            local t = matScan.busy
            if t then
                if t.timer then
                    t.timer:Cancel()
                    t.timer = nil
                end
                matScan.busy = nil
                if (t.tries or 0) < #(t.waits or RETRY_WAITS) then
                    table.insert(matScan.queue, 1, t)
                    local now = GetTime()
                    matScan.lastDropAt = now
                    matScan.dropRestUntil = now + 1.5
                    PollMatReadySoon()
                else
                    local cb = t.onFail
                    if cb then
                        local fine, err = pcall(cb, t)
                        if not fine and geterrorhandler then geterrorhandler()(err) end
                    end
                    PollMatReadySoon()
                end
            end
        elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED"
            or event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
            if not matScan.scanning then return end
            local id = (type(arg) == "table" and arg.itemID) or (type(arg) == "number" and arg) or nil
            if id and matScan.pending[id] then
                if matScan.busy and matScan.busy.itemID == id then
                    FinishMatTask(true)
                else
                    CancelMatTasksForItem(id)
                    CollectScannedMat(id)
                    if matScan.scanning then
                        PumpMatQueue()
                    end
                end
            elseif matScan.busy and matScan.busy.check and matScan.busy.check() then
                FinishMatTask(true)
            end
        end
    end)
end

------------------------------------------------------------
-- 5. Proven AH Mail Tracking + Zero-Drop FIFO Bag-Diff Disenchant Tracking
------------------------------------------------------------
local prevInbox = {}
local prevInboxMeta = {}
local prevTotalItems = 0
local inboxInitialized = false

local prevBagGear = {}

local function SafeGetMailAttachment(mailIndex)
    if not GetInboxItemLink then return nil end
    local ok, link = pcall(function()
        local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
        for slot = 1, maxAttach do
            local l = GetInboxItemLink(mailIndex, slot)
            if l then return l end
        end
        return nil
    end)
    return (ok and type(link) == "string") and link or nil
end

local function BuildInboxSnapshot()
    local snap = {}
    local meta = {}
    local numItems, totalItems = GetInboxNumItems()
    for i = 1, numItems do
        local invoiceType, itemName, _, bid, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
        if invoiceType == "buyer" and bid and bid > 0 then
            local _, _, _, subject, _, _, _, itemCount = GetInboxHeaderInfo(i)
            local qty = count or itemCount or 1
            local nameKey = itemName or subject or "AH"
            local sig = string.format("%s|%d|%d", nameKey, bid, qty)
            snap[sig] = (snap[sig] or 0) + 1

            if not meta[sig] then
                local link = SafeGetMailAttachment(i)
                local idStr = link and link:match("item:(%d+)") or nil
                local itemID = (idStr and tonumber(idStr)) or 0
                local bracket = link and GetBracketForItem(link) or "Other"
                meta[sig] = { itemID = itemID, bracket = bracket, name = nameKey }
            end
        end
    end
    return snap, meta, totalItems or numItems
end

local function SafeBuildBagGearSnapshot()
    local ok, snap = pcall(function()
        local result = {}
        for bag = 0, 4 do
            local numSlots = SafeGetBagNumSlots(bag)
            for slot = 1, numSlots do
                local link = SafeGetBagItemLink(bag, slot)
                if link then
                    local idStr = link:match("item:(%d+)")
                    local itemID = idStr and tonumber(idStr) or nil
                    if itemID and not MAT_NAMES[itemID] then
                        local name, _, quality, _, _, itemType, _, _, equipLoc = SafeGetItemInfo(link)
                        local isGear = quality and (quality >= 2 and quality <= 4)
                            and ((equipLoc and equipLoc ~= "") or itemType == "Armor" or itemType == "Weapon")
                        if isGear then
                            if not result[itemID] then
                                result[itemID] = { count = 0, link = link, name = name or "" }
                            end
                            result[itemID].count = result[itemID].count + 1
                        end
                    end
                end
            end
        end
        return result
    end)
    return (ok and type(snap) == "table") and snap or {}
end

local function PopQueuedCost(itemID, itemName)
    local q = session.mailQueue
    -- 1. Exact itemID match
    if itemID and itemID > 0 then
        for i, entry in ipairs(q) do
            if entry.itemID == itemID then
                return table.remove(q, i)
            end
        end
    end
    -- 2. Exact name match
    if itemName and itemName ~= "" then
        local lowerName = itemName:lower()
        for i, entry in ipairs(q) do
            if entry.name and entry.name:lower() == lowerName then
                return table.remove(q, i)
            end
        end
        -- 3. Base name match (ignoring random "of the ..." suffixes)
        local base = StripRandomSuffix(itemName)
        if base ~= "" then
            for i, entry in ipairs(q) do
                if entry.baseName == base then
                    return table.remove(q, i)
                end
            end
        end
    end
    return nil
end

local function PruneExpiredDEQueue()
    local now = GetTime()
    while #session.deQueue > 0 do
        local head = session.deQueue[1]
        local expired = (now - head.timestamp) > ACTIVE_DE_TIMEOUT
        local multiDone = head.firstLootTime and (now - head.firstLootTime) > MULTI_DROP_WINDOW
        if expired or multiDone then
            table.remove(session.deQueue, 1)
        else
            break
        end
    end
end

local function CreditMaterialToActiveDE(itemID, qty)
    PruneExpiredDEQueue()
    local activeDE = session.deQueue[1]
    if not activeDE then return false end

    local bName = activeDE.bracket or "Other"
    local bs = session.bracketStats[bName]
    if not bs then
        bs = { items = 0, spend = 0, grossValue = 0 }
        session.bracketStats[bName] = bs
    end
    if not activeDE.firstLootTime then
        activeDE.firstLootTime = GetTime()
    end
    local matPrice = GetMaterialPrice(itemID)
    bs.grossValue = bs.grossValue + (qty * matPrice)
    return true
end

local function FlushPendingLoot()
    if #session.pendingLoot == 0 or #session.deQueue == 0 then return false end
    local flushed = false
    local remaining = {}
    for _, drop in ipairs(session.pendingLoot) do
        if CreditMaterialToActiveDE(drop.itemID, drop.qty) then
            flushed = true
        else
            table.insert(remaining, drop)
        end
    end
    session.pendingLoot = remaining
    return flushed
end

local function SafeDetectDisenchantedGear()
    local detected = false
    pcall(function()
        local currBags = SafeBuildBagGearSnapshot()
        local removedList = {}

        -- Collect EVERY removed item and EVERY count delta (no early break)
        for itemID, oldInfo in pairs(prevBagGear) do
            local currInfo = currBags[itemID]
            local currCount = currInfo and currInfo.count or 0
            local diff = oldInfo.count - currCount
            for _ = 1, diff do
                table.insert(removedList, {
                    itemID = itemID,
                    link = oldInfo.link,
                    name = oldInfo.name,
                })
            end
        end

        prevBagGear = currBags

        for _, removedItem in ipairs(removedList) do
            local entry = PopQueuedCost(removedItem.itemID, removedItem.name)
            local cost = entry and entry.cost or 0
            local bracket = GetBracketForItem(removedItem.link)
            if bracket == "Other" and entry and entry.bracket then
                bracket = entry.bracket
            end

            -- Credit item count & buyout spend immediately on bag removal
            local bs = session.bracketStats[bracket]
            if not bs then
                bs = { items = 0, spend = 0, grossValue = 0 }
                session.bracketStats[bracket] = bs
            end
            bs.items = bs.items + 1
            bs.spend = bs.spend + cost

            -- Advance past any previous DE that already received loot
            if #session.deQueue > 0 and session.deQueue[1].firstLootTime then
                table.remove(session.deQueue, 1)
            end

            table.insert(session.deQueue, {
                bracket = bracket,
                cost = cost,
                timestamp = GetTime(),
                firstLootTime = nil,
            })
            detected = true
        end

        if detected then
            FlushPendingLoot()
        end
    end)
    if detected then
        CheckMissingSalvagerBuff()
    end
    return detected
end

frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_LOOT")
frame:RegisterEvent("MAIL_SHOW")
frame:RegisterEvent("MAIL_CLOSED")
frame:RegisterEvent("MAIL_INBOX_UPDATE")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
if frame.RegisterUnitEvent then
    frame:RegisterUnitEvent("UNIT_AURA", "player")
else
    frame:RegisterEvent("UNIT_AURA")
end
pcall(frame.RegisterEvent, frame, "BANKFRAME_OPENED")
pcall(frame.RegisterEvent, frame, "BANKFRAME_CLOSED")
pcall(frame.RegisterEvent, frame, "PLAYERBANKSLOTS_CHANGED")
pcall(frame.RegisterEvent, frame, "PLAYERREAGENTBANKSLOTS_CHANGED")

frame:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_LOGIN" then
        EnsureDB()
        SeedPriceHistoryFromAuctionator()

        if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.RegisterForDBUpdate then
            Auctionator.API.v1.RegisterForDBUpdate(ADDON_NAME, function()
                UpdateSniperUI(true)
                UpdateSessionUI()
                if historyPanel:IsShown() then
                    UpdateHistoryUI()
                end
            end)
        end

        prevBagGear = SafeBuildBagGearSnapshot()
        ApplyHistoryColumnLayout()
        UpdateSniperUI(false)
        UpdateSessionUI()
        UpdateHistoryUI()
        print("|cff00ff00[Disenchanting Suite]|r v" .. ADDON_VERSION .. " loaded. Type |cffffd700/ds|r (or |cffffd700/st|r) to open or |cffffd700/ds guide|r for help.")

        local loginBankAlerts = {}
        for _, row in ipairs(matRows) do
            local alert = row.bankSellAlert
            if alert and (alert.bankCount or 0) > 0 then
                local pctVal = alert.abovePct or 0
                local pctLabel = (pctVal > 0) and ("+" .. pctVal .. "%") or "+<1%"
                table.insert(loginBankAlerts, string.format("%dx %s (%s)", alert.bankCount, row.name, pctLabel))
            end
        end
        if #loginBankAlerts > 0 then
            PlayAlertSound()
            print("|cff00ff00[Disenchanting Suite] BANK SELL REMINDER:|r " .. table.concat(loginBankAlerts, ", "))
        end

    elseif event == "MAIL_SHOW" then
        prevInbox, prevInboxMeta, prevTotalItems = BuildInboxSnapshot()
        inboxInitialized = true

    elseif event == "MAIL_CLOSED" then
        inboxInitialized = false

    elseif event == "MAIL_INBOX_UPDATE" then
        local currInbox, currMeta, currTotalItems = BuildInboxSnapshot()

        if session.active and inboxInitialized and currTotalItems < prevTotalItems then
            local changed = false
            for sig, oldCount in pairs(prevInbox) do
                local newCount = currInbox[sig] or 0
                if newCount < oldCount then
                    local delta = oldCount - newCount
                    local nameKey, bidStr, qtyStr = strsplit("|", sig)
                    local bid = tonumber(bidStr) or 0
                    local qty = tonumber(qtyStr) or 1
                    local unitCost = (qty > 0) and math.floor(bid / qty) or bid

                    session.mailSpend = session.mailSpend + (bid * delta)
                    session.itemsBought = session.itemsBought + (qty * delta)

                    local m = prevInboxMeta[sig]
                    local itemID = m and m.itemID or 0
                    local bracket = m and m.bracket or "Other"
                    local baseName = StripRandomSuffix(nameKey)

                    for _ = 1, (qty * delta) do
                        table.insert(session.mailQueue, {
                            itemID = itemID,
                            name = nameKey,
                            baseName = baseName,
                            cost = unitCost,
                            bracket = bracket,
                        })
                    end
                    changed = true
                end
            end
            if changed then
                UpdateSessionUI()
            end
        end

        prevInbox = currInbox
        prevInboxMeta = currMeta
        prevTotalItems = currTotalItems
        inboxInitialized = true

    elseif event == "BAG_UPDATE_DELAYED" then
        if session.active then
            if SafeDetectDisenchantedGear() then
                UpdateSessionUI()
            end
        else
            prevBagGear = SafeBuildBagGearSnapshot()
        end
        if combineUI.frame and combineUI.frame:IsShown() then
            RefreshCombinePopup(false, true)
        end

    elseif event == "CHAT_MSG_LOOT" and session.active then
        local msg = ...
        if msg and (msg:find("You receive loot:") or msg:find("You receive item:")) then
            local idStr = msg:match("item:(%d+)")
            local itemID = idStr and tonumber(idStr) or nil
            if itemID and MAT_NAMES[itemID] then
                local qtyStr = msg:match("|r%s*x(%d+)") or msg:match("x(%d+)%.?$")
                local qty = (qtyStr and tonumber(qtyStr)) or 1
                session.mats[itemID] = (session.mats[itemID] or 0) + qty

                -- Always check if a new gear piece just disappeared from bags
                SafeDetectDisenchantedGear()
                CheckMissingSalvagerBuff()

                -- If the head of deQueue already received loot AND another item is queued behind it,
                -- advance to the next queued item
                if #session.deQueue > 1 and session.deQueue[1].firstLootTime then
                    table.remove(session.deQueue, 1)
                end

                if not CreditMaterialToActiveDE(itemID, qty) then
                    -- Loot arrived before bag slot cleared; buffer until BAG_UPDATE_DELAYED
                    table.insert(session.pendingLoot, { itemID = itemID, qty = qty })
                end

                UpdateSessionUI()
            end
        end

    elseif event == "UNIT_AURA" then
        local unit = ...
        if unit == "player" and session.active then
            SyncSalvagerBuffState()
            if frame:IsShown() and sessionPanel:IsShown() then
                UpdateBuffStatusUI()
            end
        end

    elseif event == "BANKFRAME_OPENED" then
        isBankOpen = true
        UpdateBankCache()
        if frame:IsShown() and sniperPanel:IsShown() then
            UpdateSniperUI(false)
        end
        if bankMoveUI.OnBankOpened then
            bankMoveUI.OnBankOpened()
        end

    elseif event == "BANKFRAME_CLOSED" then
        if bankMoveUI.SnapshotBeforeClose then
            bankMoveUI.SnapshotBeforeClose()
        end
        isBankOpen = false
        if bankMoveUI.OnBankClosed then
            bankMoveUI.OnBankClosed()
        end
        if frame:IsShown() then
            UpdateSniperUI(false)
        end

    elseif event == "PLAYERBANKSLOTS_CHANGED" or event == "PLAYERREAGENTBANKSLOTS_CHANGED" then
        if isBankOpen or (BankFrame and BankFrame:IsShown()) then
            UpdateBankCache()
            if frame:IsShown() and sniperPanel:IsShown() then
                UpdateSniperUI(false)
            end
        end
    end
end)

------------------------------------------------------------
-- 6. Button Handlers & Slash Commands
------------------------------------------------------------
local function ShowTab(tabName)
    sniperPanel:Hide()
    sessionPanel:Hide()
    historyPanel:Hide()

    if tabName == "sniper" then
        sniperPanel:Show()
        scanMatsBtn:Show()
        matScanAgeText:Show()
        UpdateSniperUI(false)
    elseif tabName == "session" then
        sessionPanel:Show()
        scanMatsBtn:Hide()
        matScanAgeText:Hide()
        UpdateSessionUI()
    elseif tabName == "history" then
        historyPanel:Show()
        scanMatsBtn:Hide()
        matScanAgeText:Hide()
        UpdateHistoryUI()
    end
end

tabSniperBtn:SetScript("OnClick", function() ShowTab("sniper") end)
tabSessionBtn:SetScript("OnClick", function() ShowTab("session") end)
tabHistoryBtn:SetScript("OnClick", function() ShowTab("history") end)
deMailBtn:SetScript("OnClick", function()
    if ns.ToggleDEFrame then
        ns.ToggleDEFrame()
    end
end)

salvCheck:SetScript("OnClick", function(self)
    session.includeSalvager = self:GetChecked() and true or false
    if session.includeSalvager then
        if session.salvagerCost == 0 then
            session.salvagerCost = GetSalvagerCraftCost()
        end
        if session.active then
            session.hadSalvagerBuff = HasSalvagerBuff(true)
        end
    elseif session.active and not session.startTime then
        session.startTime = GetTime()
    end
    UpdateSessionUI()
end)

startBtn:SetScript("OnClick", function()
    ResetSession()
    session.active = true
    session.includeSalvager = salvCheck:GetChecked() and true or false
    session.salvagerCost = GetSalvagerCraftCost()
    if session.includeSalvager then
        if HasSalvagerBuff(true) then
            session.startTime = GetTime()
            session.hadSalvagerBuff = true
        else
            session.startTime = nil
            session.hadSalvagerBuff = false
        end
    else
        session.startTime = GetTime()
    end
    startBtn:Disable()
    stopBtn:Enable()
    UpdateSessionUI()
    if ns.OnBatchSessionChanged then
        ns.OnBatchSessionChanged()
    end
    prevBagGear = SafeBuildBagGearSnapshot()
    if session.includeSalvager and not session.startTime then
        print("|cff00ff00[Disenchanting Suite]|r Batch started. Loot AH mail freely — 15:00 timer will start automatically when Arcane Salvager buff is detected.")
    else
        print("|cff00ff00[Disenchanting Suite]|r Batch started (15:00 timer running). Open your AH mail and start disenchanting!")
    end
end)

stopBtn:SetScript("OnClick", function()
    EnsureDB()
    session.elapsed = GetSessionElapsed()
    session.active = false
    startBtn:Enable()
    stopBtn:Disable()
    UpdateSessionUI()
    if ns.OnBatchSessionChanged then
        ns.OnBatchSessionChanged()
    end

    local activeSalvCost = session.includeSalvager and session.salvagerCost or 0
    local grossMats = ComputeMatsGrossValue(session.mats)
    local netMats = math.floor(grossMats * 0.95)
    local savedItems = GetTotalDisenchantedItems()
    if savedItems <= 0 then
        savedItems = session.itemsBought
    end

    table.insert(SalvagerTrackerDB.history, {
        timestamp = date("%Y-%m-%d %H:%M"),
        duration = FormatTime(session.elapsed),
        bracket = DetectPrimaryBracket(),
        items = savedItems,
        mailSpend = session.mailSpend,
        salvagerCost = activeSalvCost,
        spend = session.mailSpend + activeSalvCost,
        grossMats = grossMats,
        netMats = netMats,
        mats = CopyMatsTable(session.mats),
        brackets = CopyBracketsTable(session.bracketStats),
    })

    historyUI.page = 1
    if historyPanel:IsShown() then
        UpdateHistoryUI()
    end
    print("|cffffaa00[Disenchanting Suite]|r Batch stopped at " .. FormatTime(session.elapsed) .. " and saved to history (#" .. #SalvagerTrackerDB.history .. ").")
    RefreshCombinePopup(true, false)
end)

resetBtn:SetScript("OnClick", function()
    ResetSession()
    prevBagGear = SafeBuildBagGearSnapshot()
    startBtn:Enable()
    stopBtn:Disable()
    UpdateSessionUI()
    if ns.OnBatchSessionChanged then
        ns.OnBatchSessionChanged()
    end
end)

resetTimerBtn:SetScript("OnClick", function()
    ResetTimerOnly()
    UpdateTimerUI()
    if session.active then
        if session.includeSalvager and not session.startTime then
            print("|cff00ff00[Disenchanting Suite]|r Timer reset to 15:00 — waiting for Arcane Salvager buff (batch items & spend kept).")
        else
            print("|cff00ff00[Disenchanting Suite]|r Arcane Salvager timer reset to 15:00 (batch items & spend kept).")
        end
    else
        print("|cffffaa00[Disenchanting Suite]|r Timer cleared to 00:00.")
    end
end)

exportBtn:SetScript("OnClick", function()
    exportState.mode = "session"
    exportState.historyIndex = nil
    RefreshExportBox()
    exportFrame:Show()
end)

local function FindMaterialByQuery(query)
    if not query or query == "" then return nil end
    local q = query:lower()
    local idNum = tonumber(q)
    for _, m in ipairs(PRICE_DISPLAY_LIST) do
        if idNum and m.id == idNum then
            return m
        elseif m.name:lower():find(q, 1, true) then
            return m
        end
    end
    return nil
end

SLASH_SALVAGERTRACKER1 = "/st"
SLASH_SALVAGERTRACKER2 = "/salvager"
SLASH_SALVAGERTRACKER3 = "/ds"
SLASH_SALVAGERTRACKER4 = "/desuite"
SlashCmdList["SALVAGERTRACKER"] = function(msg)
    EnsureDB()
    local trimmed = (msg or ""):match("^%s*(.-)%s*$")
    local cmd, arg1, arg2 = trimmed:match("^(%S+)%s*(%S*)%s*(%S*)$")
    cmd = cmd and cmd:lower() or ""

    if cmd == "low" then
        local val = tonumber(arg1)
        if val and val >= 10 and val < SalvagerTrackerDB.thresholds.high then
            SalvagerTrackerDB.thresholds.low = math.floor(val + 0.5)
            UpdateSniperUI(false)
            print(string.format("|cff00ff00[Disenchanting Suite]|r Low [HOLD] threshold set to |cffff3333<= %d%%|r.", SalvagerTrackerDB.thresholds.low))
        else
            print("|cffff4444[Disenchanting Suite]|r Usage: /st low <percent> (e.g., /st low 85; must be below High %).")
        end
        return

    elseif cmd == "high" then
        local val = tonumber(arg1)
        if val and val > SalvagerTrackerDB.thresholds.low and val <= 500 then
            SalvagerTrackerDB.thresholds.high = math.floor(val + 0.5)
            UpdateSniperUI(false)
            print(string.format("|cff00ff00[Disenchanting Suite]|r High [SELL!] threshold set to |cff00ff00>= %d%%|r.", SalvagerTrackerDB.thresholds.high))
        else
            print("|cffff4444[Disenchanting Suite]|r Usage: /st high <percent> (e.g., /st high 120; must be above Low %).")
        end
        return

    elseif cmd == "target" then
        local mat = FindMaterialByQuery(arg1)
        if not mat then
            print("|cffff4444[Disenchanting Suite]|r Material not found. Usage: /st target <name|id> <silver|clear> (e.g., /st target vision 8.5)")
            return
        end
        if arg2 and arg2:lower() == "clear" then
            SalvagerTrackerDB.targets[mat.id] = nil
            UpdateSniperUI(false)
            print("|cffffaa00[Disenchanting Suite]|r Cleared custom target for " .. mat.name .. " (using dbmarket / rolling avg).")
        else
            local silver = tonumber(arg2)
            if silver and silver > 0 then
                SalvagerTrackerDB.targets[mat.id] = math.floor(silver * 100 + 0.5)
                UpdateSniperUI(false)
                print(string.format("|cff00ff00[Disenchanting Suite]|r Target baseline for %s set to %.2fs.", mat.name, silver))
            else
                print("|cffff4444[Disenchanting Suite]|r Usage: /st target <name|id> <silver|clear> (e.g., /st target eternal 345)")
            end
        end
        return

    elseif cmd == "de" then
        if ns.ToggleDEFrame then
            ns.ToggleDEFrame()
        else
            print("|cffff4444[Disenchanting Suite]|r DE / Mail module is not loaded.")
        end
        return

    elseif cmd == "guide" or cmd == "help" then
        if ns.ToggleGuideFrame then
            ns.ToggleGuideFrame()
        else
            print("|cffff4444[Disenchanting Suite]|r Guide module is not loaded.")
        end
        return

    elseif cmd == "debug" then
        local bagCount = 0
        for _, info in pairs(prevBagGear) do bagCount = bagCount + (info.count or 0) end
        local head = session.deQueue[1]
        local deStr = head and (head.bracket .. " (" .. FormatMoney(head.cost) .. ")") or "none"
        print(string.format("|cffffd700[ST Debug]|r Active=%s | BagGear=%d | MailQueue=%d | DEQueue=%d | PendingLoot=%d | Saved=%d | HeadDE=%s",
            tostring(session.active), bagCount, #session.mailQueue, #session.deQueue, #session.pendingLoot, #SalvagerTrackerDB.history, deStr))
        return
    end

    if ns.ToggleMainWindow then
        ns.ToggleMainWindow()
    elseif frame:IsShown() then
        frame:Hide()
    else
        UpdateSniperUI(false)
        UpdateSessionUI()
        UpdateHistoryUI()
        frame:Show()
    end
end

------------------------------------------------------------
-- 8. Enchanting Material Item Tooltip Block
------------------------------------------------------------
do
    ns.matTooltipHooks = ns.matTooltipHooks or {}

    local function IsSecretVal(v)
        return issecretvalue and issecretvalue(v) or false
    end

    local function ResolveTooltipItemID(tooltip, data)
        if type(data) == "table" and not IsSecretVal(data) then
            local id = data.id
            if type(id) == "number" and not IsSecretVal(id) and id > 0 then
                return id
            end
            local link = data.hyperlink
            if type(link) == "string" and not IsSecretVal(link) then
                local idStr = link:match("item:(%d+)")
                if idStr then
                    return tonumber(idStr)
                end
            end
        end
        if tooltip and tooltip.GetItem then
            local ok, _, link = pcall(tooltip.GetItem, tooltip)
            if ok and type(link) == "string" and not IsSecretVal(link) then
                local idStr = link:match("item:(%d+)")
                if idStr then
                    return tonumber(idStr)
                end
            end
        end
        return nil
    end

    local function OnMatTooltipItem(tooltip, data, resize)
        if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
        pcall(function()
            local itemID = ResolveTooltipItemID(tooltip, data)
            if not (itemID and MAT_NAMES[itemID]) then return end

            EnsureDB()
            local scannedPrice = GetScannedMatPrice(itemID) or 0

            local prevBaseSrc = activeBaselineSource
            activeBaselineSource = "None"
            local baseline, baselineSrc = GetMaterialBaseline(itemID)
            local srcText = "None"
            if type(baseline) == "number" and baseline > 0 and baseline == baseline and baseline ~= math.huge then
                if baselineSrc == "TSM" and activeBaselineSource ~= "None" then
                    srcText = activeBaselineSource
                elseif baselineSrc == "Avg" then
                    srcText = "Rolling Avg"
                elseif baselineSrc == "Custom" then
                    srcText = "Custom"
                else
                    srcText = baselineSrc or "None"
                end
            else
                baseline = 0
            end
            activeBaselineSource = prevBaseSrc

            local prevPriceSrc = activePriceSource
            local currentPrice = GetMaterialPrice(itemID) or 0
            activePriceSource = prevPriceSrc

            if baseline > 0 or scannedPrice > 0 then
                tooltip:AddLine(" ")
                tooltip:AddLine("Disenchanting Suite", 0.61, 0.48, 1.0)

                if baseline > 0 then
                    tooltip:AddDoubleLine("Baseline (" .. srcText .. ")", FormatSilver(baseline), 0.78, 0.82, 0.88, 1, 1, 1)
                end

                if currentPrice > 0 then
                    local label = (scannedPrice > 0) and "AH Mat Scan" or "Price vs. Base"
                    if baseline > 0 then
                        local ratioPct = (currentPrice / baseline) * 100
                        local deltaPct = ratioPct - 100
                        local lowPct = (SalvagerTrackerDB and SalvagerTrackerDB.thresholds and SalvagerTrackerDB.thresholds.low) or 85
                        local highPct = (SalvagerTrackerDB and SalvagerTrackerDB.thresholds and SalvagerTrackerDB.thresholds.high) or 120
                        local signalText
                        if ratioPct <= lowPct then
                            signalText = string.format("|cffff4444[HOLD -%d%%]|r", math.floor((100 - ratioPct) + 0.5))
                        elseif ratioPct >= highPct then
                            signalText = string.format("|cff00ff00[SELL! +%d%%]|r", math.floor((ratioPct - 100) + 0.5))
                        elseif deltaPct > 0.05 then
                            signalText = string.format("|cff00ff00+%.1f%%|r", deltaPct)
                        elseif deltaPct < -0.05 then
                            signalText = string.format("|cffffcc00%.1f%%|r", deltaPct)
                        else
                            signalText = "|cffaaaaaa0.0%|r"
                        end
                        local rightText = (scannedPrice > 0) and (FormatSilver(currentPrice) .. "  " .. signalText) or signalText
                        tooltip:AddDoubleLine(label, rightText, 0.78, 0.82, 0.88, 1, 1, 1)
                    elseif scannedPrice > 0 then
                        tooltip:AddDoubleLine("AH Mat Scan", FormatSilver(currentPrice), 0.78, 0.82, 0.88, 1, 1, 1)
                    end
                end
            end

            if type(ns.matTooltipHooks) == "table" then
                for _, fn in ipairs(ns.matTooltipHooks) do
                    if type(fn) == "function" then
                        pcall(fn, tooltip, itemID)
                    end
                end
            end

            if resize and tooltip.Show then
                tooltip:Show()
            end
        end)
    end

    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            OnMatTooltipItem(tooltip, data, false)
        end)
    else
        if GameTooltip and GameTooltip.HookScript then
            GameTooltip:HookScript("OnTooltipSetItem", function(tooltip)
                OnMatTooltipItem(tooltip, nil, true)
            end)
        end
        if ItemRefTooltip and ItemRefTooltip.HookScript then
            ItemRefTooltip:HookScript("OnTooltipSetItem", function(tooltip)
                OnMatTooltipItem(tooltip, nil, true)
            end)
        end
    end
end