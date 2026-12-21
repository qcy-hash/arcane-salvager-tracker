-- =============================================================================
-- Disenchanting Suite (SalvagerTracker) — Auctioning.lua
-- Cleanly separated POST and CANCEL (fast
-- Cancel Queue + All Auctions sub-view) using WoW Forever (16001) C_AuctionHouse.
-- Hardware-event only for all posting and canceling calls.
-- =============================================================================

local ADDON_NAME, ns = ...
if not ns then return end

-- Avoid exceeding Lua 5.1's 200 top-level local cap by keeping state in tables.
local A = {}
local util = {}
local ah = {}
local post = {}
local trickle = {}
local cancel = {}
local ui = {}

local state = {
    ahOpen = false,
    activeTab = "post",       -- "post" | "trickle" | "cancel"
    cancelSubTab = "log",     -- "log" | "all"
    market = {},              -- [itemID] = { low, seller, totalUnits, tiers, at, full }
    refreshSentAt = {},       -- [itemID] = GetTime() when RefreshCommoditySearchResults sent
    searchQueue = {},         -- array of { kind="commodity"|"owned", itemID, reason, fresh, tries }
    searchQueued = {},        -- [key] = true ("c:<id>" or "owned")
    searchInflight = nil,     -- { kind, itemID, reason, fresh, sentAt, tries, timer }
    notReadySince = nil,
    stuckWait = 1.2,
    dropRestUntil = 0,
    lastDropAt = 0,
    throttleRetryAt = nil,
    postReadPauseUntil = 0,
    postStatusMsg = nil,
    postStatusUntil = 0,
    scanTotal = 0,
    scanDone = 0,
    lastScanCompletedAt = nil,
    lastScanError = nil,
    ownedLoaded = false,
    ownedFull = false,
    ownedReadAt = 0,
    ownedActive = {},         -- deduplicated active owned rows
    ownedActiveByID = {},     -- [auctionID] = active row (O(1) lookup)
    ownedSold = {},           -- sold rows for TOTAL SOLD summary
    ownedByItem = {},         -- [itemID] = { active rows }
    dirtyTabs = { post = false, trickle = false, cancel = false },
    ownedFullTimer = nil,
    cancelSettleTimer = nil,
    pendingPost = nil,        -- { itemID, bag, slot, loc, duration, qty, unitPrice, deposit, link, at, needsConfirm }
    postBusyUntil = 0,
    postRows = {},
    postSelected = nil,
    postAutoScanned = false,  -- true once POST auto-scanned this AH visit
    postQtyOverride = {},     -- ephemeral [itemID] = reduced qty on POST tab (never touches cfg.chunkSize)
    postAutoHeld = {},        -- ephemeral [itemID] = true while auto-held this visit (never mutates cfg.hold)
    postAutoHoldEvaluated = {}, -- ephemeral [itemID] = true once checked against a valid price this visit
    postManualUnhold = {},    -- ephemeral [itemID] = true once user clicks HELD to unhold this visit
    lastPostedAt = {},        -- [itemID] = GetTime() for strict round-robin rotation
    justPosted = {},          -- [itemID] = { price, qty, at, gotOwned, gotMarket }
    skippedTrickle = {},      -- [itemID] = GetTime() when user clicks Skip on TRICKLE
    trickleSessionItems = {}, -- [itemID] = true for items seen in TRICKLE this session
    trickleRows = {},
    trickleAutoTimer = nil,
    trickleNextAt = 0,
    trickleScrollOn = true,
    lastUndercutState = {},   -- [itemID] = bool (for gentle audio cue on transition)
    lastBelowFloorState = {}, -- [itemID] = bool (for gentle recovery chime)
    cancelQueue = {},         -- ordered Cancel Queue rows
    cancelPointer = 1,        -- current head row index in cancelQueue
    cancelTotalInitial = 0,
    cancelDoneCount = 0,
    cancelScanActive = false,
    cancelScanPhase = nil,    -- "owned" | "items" | nil
    cancelScanCompletedAt = nil,
    cancelScanFilteredOut = 0,
    cancelScanPending = {},   -- [itemID] = true
    cancelScanTotal = 0,
    cancelScanDone = 0,
    lastCancelSent = 0,
    sessionCancels = 0,
    inflightCancels = {},     -- FIFO array of { auctionID, itemID, row, at }
    cancelStatusMsg = nil,    -- temporary message ("Throttled — click again", etc.)
    cancelStatusUntil = 0,
    allSelectedID = nil,
    allScrollOffset = 0,
    depositCache = {},        -- ["id:dur:qty"] = copper
    overrideActive = false,
    hoverAccum = 0,
    postScrollOn = false,
    cancelScrollOn = false,
    launchBtn = nil,
    frame = nil,
}

-- Constants
A.STUCK_FIRST = 1.2
A.STUCK_MAX = 4.0
A.DROP_REST_SEC = 1.5
A.DROP_REST_ESCALATED_SEC = 3.0
A.DROP_ESCALATE_WINDOW_SEC = 4.0
A.DROP_CLEAR_MIN_SEC = 0.8
A.POST_READ_PAUSE_SEC = 0.5
A.FRESH_MIN = 0.1
A.REPLY_TIMEOUT = 2.0
A.POST_BUSY_TIMEOUT = 3.5
A.VERIFY_TIMEOUT = 6.0
A.CANCEL_FRESH_SEC = 10.0
A.CANCEL_SETTLE_DELAY_SEC = 1.35
A.OWNED_FULL_FALLBACK_SEC = 1.0
A.DEFAULT_DEPOSIT_RATIOS = { [1] = 0.05, [2] = 0.15, [3] = 0.30 }
A.DURATION_LABELS = { [1] = "2h", [2] = "8h", [3] = "24h" }
A.TIME_BAND_LABELS = { [0] = "<30m", [1] = "30m-2h", [2] = "2-12h", [3] = "12-48h" }
A.ITEM_NOT_FOUND_ERR = (Enum and Enum.AuctionHouseError and Enum.AuctionHouseError.ItemNotFound) or 4
A.SOLD_STATUS = (Enum and Enum.AuctionHouseStatus and Enum.AuctionHouseStatus.Sold) or 1
A.PRICE_SORT = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
A.COMMODITY_SORTS = { { sortOrder = A.PRICE_SORT, reverseSort = false } }
A.OWNED_SORTS = { { sortOrder = A.PRICE_SORT, reverseSort = false } }

-- Default chunk sizes: Dusts = 50, Essences = 5, Shards = 5
A.DEFAULT_CHUNKS = {
    [11083] = 50, -- Soul Dust
    [11137] = 50, -- Vision Dust
    [11176] = 50, -- Dream Dust
    [16204] = 50, -- Illusion Dust
    [10939] = 5,  -- Greater Magic Essence
    [11082] = 5,  -- Greater Astral Essence
    [11135] = 5,  -- Greater Mystic Essence
    [11175] = 5,  -- Greater Nether Essence
    [16203] = 5,  -- Greater Eternal Essence
    [10938] = 5,  -- Lesser Magic Essence
    [10998] = 5,  -- Lesser Astral Essence
    [11134] = 5,  -- Lesser Mystic Essence
    [11174] = 5,  -- Lesser Nether Essence
    [16202] = 5,  -- Lesser Eternal Essence
    [11084] = 5,  -- Large Glimmering Shard
    [11138] = 5,  -- Small Glowing Shard
    [11139] = 5,  -- Large Glowing Shard
    [11177] = 5,  -- Small Radiant Shard
    [11178] = 5,  -- Large Radiant Shard
    [14343] = 5,  -- Small Brilliant Shard
    [14344] = 5,  -- Large Brilliant Shard
}

ns.Auctioning = A

-- =============================================================================
-- SavedVariables & Utilities
-- =============================================================================
do
    function util.EnsureDB()
        SalvagerTrackerDB = SalvagerTrackerDB or {}
        if type(SalvagerTrackerDB.auctioning) ~= "table" then
            SalvagerTrackerDB.auctioning = {}
        end
        local db = SalvagerTrackerDB.auctioning
        if db.enabled == nil then db.enabled = true end
        if db.defaultDuration ~= 1 and db.defaultDuration ~= 2 and db.defaultDuration ~= 3 then
            db.defaultDuration = 2
        end
        if db.defaultFloorMode ~= "pct" and db.defaultFloorMode ~= "copper" then
            db.defaultFloorMode = "pct"
        end
        if type(db.defaultFloorPct) ~= "number" or db.defaultFloorPct < 0 then
            db.defaultFloorPct = 100
        end
        if db.enforceFloor == nil then db.enforceFloor = true end
        if type(db.postAutoHoldPct) ~= "number" or db.postAutoHoldPct < 0 or db.postAutoHoldPct > 100 then
            db.postAutoHoldPct = 90
        end
        if db.matchMode ~= "match" and db.matchMode ~= "undercut" then
            db.matchMode = "match"
        end
        if type(db.maxDepositPct) ~= "number" or db.maxDepositPct < 1 then
            db.maxDepositPct = 25
        end
        if type(db.maxSessionCancels) ~= "number" or db.maxSessionCancels < 1 then
            db.maxSessionCancels = 20
        end
        if db.cancelScope ~= "undercut" and db.cancelScope ~= "all" then
            db.cancelScope = "undercut"
        end
        if db.cancelFilter ~= "all" and db.cancelFilter ~= "depleted" then
            db.cancelFilter = "all"
        end
        if type(db.autoCheckSec) ~= "number" or db.autoCheckSec < 5 then
            db.autoCheckSec = 12
        end
        if db.trickleInterval ~= 10 and db.trickleInterval ~= 15 and db.trickleInterval ~= 20 then
            db.trickleInterval = 15
        end
        if type(db.trickleCheckLast) ~= "number" or db.trickleCheckLast < 1 then
            db.trickleCheckLast = 3
        end
        if db.trickleEnforceFloor == nil then db.trickleEnforceFloor = true end
        if db.trickleFloorPct ~= 100 and db.trickleFloorPct ~= 105 and db.trickleFloorPct ~= 110 and db.trickleFloorPct ~= 120 then
            db.trickleFloorPct = 100
        end
        if db.trickleMatchMode ~= "match" and db.trickleMatchMode ~= "undercut" then
            db.trickleMatchMode = "match"
        end
        if db.trickleAutoCheck == nil then db.trickleAutoCheck = true end
        if db.trickleScroll == nil then db.trickleScroll = true end
        if db.postLoopEnabled == nil then db.postLoopEnabled = false end
        if db.autoOpenOnAH == nil then db.autoOpenOnAH = false end
        if type(db.items) ~= "table" then db.items = {} end
        return db
    end

    function util.DefaultChunkSize(itemID)
        return A.DEFAULT_CHUNKS[itemID] or 20
    end

    function util.GetItemConfig(itemID)
        local db = util.EnsureDB()
        local cfg = db.items[itemID]
        if type(cfg) ~= "table" then
            cfg = {
                chunkSize = util.DefaultChunkSize(itemID),
                floorMode = db.defaultFloorMode,
                floorPct = db.defaultFloorPct,
                floorCopper = 0,
                hold = false,
                holdUntil = 0,
                duration = nil,
                trickleEnabled = false,
                trickleMinCopper = 0,
            }
            db.items[itemID] = cfg
        end
        if type(cfg.chunkSize) ~= "number" or cfg.chunkSize < 1 then
            cfg.chunkSize = util.DefaultChunkSize(itemID)
        end
        if cfg.floorMode ~= "pct" and cfg.floorMode ~= "copper" then
            cfg.floorMode = db.defaultFloorMode
        end
        if type(cfg.floorPct) ~= "number" or cfg.floorPct < 0 then
            cfg.floorPct = db.defaultFloorPct
        end
        if type(cfg.floorCopper) ~= "number" or cfg.floorCopper < 0 then
            cfg.floorCopper = 0
        end
        if type(cfg.holdUntil) ~= "number" then
            cfg.holdUntil = 0
        end
        if cfg.hold == nil then cfg.hold = false end
        if cfg.trickleEnabled == nil then cfg.trickleEnabled = false end
        if type(cfg.trickleMinCopper) ~= "number" or cfg.trickleMinCopper < 0 then
            cfg.trickleMinCopper = 0
        end
        return cfg
    end

    function util.IsHeld(itemID)
        local cfg = util.GetItemConfig(itemID)
        if cfg.hold then return true, "manual" end
        local now = time()
        if cfg.holdUntil and cfg.holdUntil > now then
            return true, cfg.holdUntil - now
        elseif cfg.holdUntil and cfg.holdUntil > 0 and cfg.holdUntil <= now then
            cfg.holdUntil = 0
        end
        return false, nil
    end

    function util.GetItemDuration(itemID)
        local db = util.EnsureDB()
        local cfg = util.GetItemConfig(itemID)
        local d = cfg.duration or db.defaultDuration or 2
        if d ~= 1 and d ~= 2 and d ~= 3 then d = 2 end
        return d
    end

    function util.FormatCount(n)
        n = tonumber(n) or 0
        if n >= 10000 then
            return string.format("%dK", math.floor(n / 1000))
        elseif n >= 1000 then
            return string.format("%.1fK", n / 1000)
        end
        return tostring(n)
    end

    function util.FormatMoney(copper)
        copper = math.floor(tonumber(copper) or 0)
        if ns.FormatMoney then
            return ns.FormatMoney(copper)
        end
        local neg = copper < 0
        copper = math.abs(copper)
        local g = math.floor(copper / 10000)
        local s = math.floor((copper % 10000) / 100)
        local c = copper % 100
        local out = ""
        if g > 0 then out = out .. g .. "|cffffd700g|r " end
        if g > 0 or s > 0 then out = out .. s .. "|cffc7c7cfs|r " end
        out = out .. c .. "|cffeda55fc|r"
        return (neg and "|cffff4444-" or "") .. out .. (neg and "|r" or "")
    end

    function util.FormatMoneyPlain(copper)
        copper = math.floor(tonumber(copper) or 0)
        if copper < 0 then
            return "-" .. util.FormatMoneyPlain(-copper)
        end
        local g = math.floor(copper / 10000)
        local s = math.floor((copper % 10000) / 100)
        local c = copper % 100
        if g > 0 then
            return string.format("%dg %ds %dc", g, s, c)
        elseif s > 0 then
            return string.format("%ds %dc", s, c)
        end
        return string.format("%dc", c)
    end

    function util.FormatMoneyCompact(copper)
        copper = math.floor(tonumber(copper) or 0)
        if copper <= 0 then return "" end
        local g = math.floor(copper / 10000)
        local s = math.floor((copper % 10000) / 100)
        local c = copper % 100
        local parts = {}
        if g > 0 then table.insert(parts, g .. "g") end
        if s > 0 then table.insert(parts, s .. "s") end
        if c > 0 or #parts == 0 then table.insert(parts, c .. "c") end
        return table.concat(parts, " ")
    end

    -- Flexible WoW money parser (zero 0-arg tonumber() traps).
    -- Returns: copper integer (>= 0), or nil if unparseable.
    -- Blank string or "0" returns 0 (clears custom Min Price).
    function util.ParseMoney(text)
        if type(text) ~= "string" then return nil end
        local s = text:gsub("^%s+", ""):gsub("%s+$", ""):lower()
        if s == "" or s == "0" then return 0 end
        local plainInt = s:match("^(%d+)$")
        if plainInt then
            local val = tonumber(plainInt)
            if not val or val < 0 then return nil end
            return math.floor(val)
        end
        if s:match("[^%d%.gsc%s]") then
            return nil
        end
        local total = 0
        local matchedAny = false
        local seenUnit = {}
        local stripped = s:gsub("(%d+%.?%d*)%s*([gsc])", function(numStr, unit)
            if seenUnit[unit] then return "INVALID" end
            local num = tonumber(numStr)
            if not num or num < 0 then return "INVALID" end
            seenUnit[unit] = true
            matchedAny = true
            if unit == "g" then
                total = total + (num * 10000)
            elseif unit == "s" then
                total = total + (num * 100)
            else
                total = total + num
            end
            return ""
        end)
        if not matchedAny then return nil end
        local rem = stripped:gsub("%s+", "")
        if rem ~= "" then return nil end
        return math.floor(total + 0.5)
    end

    function util.FormatAge(getTimeAt)
        if not getTimeAt or getTimeAt <= 0 then
            return "never"
        end
        local d = math.max(0, math.floor(GetTime() - getTimeAt))
        if d < 1 then return "just now" end
        if d < 60 then return d .. "s ago" end
        return math.floor(d / 60) .. "m ago"
    end

    function util.FormatTimeLeft(sec, band)
        sec = tonumber(sec)
        if sec and sec > 0 then
            if sec >= 3600 then
                return string.format("%dh %dm", math.floor(sec / 3600), math.floor((sec % 3600) / 60))
            elseif sec >= 60 then
                return string.format("%dm", math.floor(sec / 60))
            end
            return string.format("%ds", math.floor(sec))
        end
        return A.TIME_BAND_LABELS[band] or "?"
    end

    function util.SafeItemInfo(itemID)
        if not itemID then return nil end
        if C_Item and C_Item.GetItemInfo then
            return C_Item.GetItemInfo(itemID)
        elseif GetItemInfo then
            return GetItemInfo(itemID)
        end
        return nil
    end

    function util.SafeItemIcon(itemID)
        if not itemID then return "Interface\\Icons\\INV_Misc_QuestionMark" end
        local icon
        if C_Item and C_Item.GetItemIconByID then
            icon = C_Item.GetItemIconByID(itemID)
        elseif GetItemIcon then
            icon = GetItemIcon(itemID)
        end
        return icon or "Interface\\Icons\\INV_Misc_QuestionMark"
    end

    function util.GetMatMeta(itemID)
        if ns.PRICE_DISPLAY_LIST then
            for _, m in ipairs(ns.PRICE_DISPLAY_LIST) do
                if m.id == itemID then return m end
            end
        end
        local name = (ns.MAT_NAMES and ns.MAT_NAMES[itemID]) or util.SafeItemInfo(itemID) or ("Item " .. tostring(itemID))
        return { id = itemID, name = name, color = "|cffffffff" }
    end

    function util.IsTrackedMat(itemID)
        if not itemID then return false end
        if ns.LESSER_TO_GREATER and ns.LESSER_TO_GREATER[itemID] then return false end
        if ns.MAT_NAMES and ns.MAT_NAMES[itemID] then return true end
        return false
    end

    function util.InCombat()
        return (InCombatLockdown and InCombatLockdown()) and true or false
    end

    function util.PlayGentleAlert()
        if ns.PlayAlertSound then
            pcall(ns.PlayAlertSound)
        elseif PlaySound then
            pcall(PlaySound, 8959)
        end
    end

    function util.Print(msg)
        if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
            DEFAULT_CHAT_FRAME:AddMessage("|cff2dd4bf[DE Suite Auctioning]|r " .. tostring(msg))
        end
    end
end

-- =============================================================================
-- WoW Forever (16001) C_AuctionHouse Layer
-- =============================================================================
do
    function ah.API()
        return C_AuctionHouse
    end

    function ah.IsOpen()
        return state.ahOpen
            or (AuctionHouseFrame and AuctionHouseFrame:IsShown())
            or (AuctionFrame and AuctionFrame:IsShown())
            or false
    end

    function ah.MakeKey(itemID)
        local api = ah.API()
        if api and api.MakeItemKey then
            local ok, key = pcall(api.MakeItemKey, itemID, 0, 0, 0)
            if ok and type(key) == "table" then return key end
        end
        return { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
    end

    function ah.SupportsCopper()
        local api = ah.API()
        if api and api.SupportsCopperValues then
            local ok, res = pcall(api.SupportsCopperValues)
            if ok then return res and true or false end
        end
        return true
    end

    function ah.SmallestStep()
        return ah.SupportsCopper() and 1 or 100
    end

    function ah.ComputeFloor(itemID, baseline)
        local cfg = util.GetItemConfig(itemID)
        if cfg.floorMode == "copper" and cfg.floorCopper > 0 then
            return math.floor(cfg.floorCopper)
        end
        local b = tonumber(baseline) or 0
        if b <= 0 then return 0 end
        local pct = tonumber(cfg.floorPct) or util.EnsureDB().defaultFloorPct or 100
        return math.floor((b * (pct / 100)) + 0.5)
    end

    function ah.CalcDeposit(itemID, duration, qty)
        qty = math.max(1, math.floor(tonumber(qty) or 1))
        duration = (duration == 1 or duration == 2 or duration == 3) and duration or 2
        local cacheKey = tostring(itemID) .. ":" .. tostring(duration) .. ":" .. tostring(qty)
        if state.depositCache[cacheKey] ~= nil then
            return state.depositCache[cacheKey]
        end
        local api = ah.API()
        local dep
        local fromAPI = false
        if ah.IsOpen() and api and api.CalculateCommodityDeposit then
            local ok, val = pcall(api.CalculateCommodityDeposit, itemID, duration, qty)
            if ok and type(val) == "number" and val >= 0 then
                dep = math.floor(val + 0.5)
                fromAPI = true
            end
        end
        if dep == nil then
            local rawVendor = (select(11, util.SafeItemInfo(itemID)))
            local vendor = tonumber(rawVendor) or 0
            local ratio = A.DEFAULT_DEPOSIT_RATIOS[duration] or 0.15
            dep = math.floor((vendor * ratio) + 0.5) * qty
        end
        if fromAPI then
            state.depositCache[cacheKey] = dep
        end
        return dep
    end

    function ah.ClearDepositCacheForItem(itemID)
        if not itemID then return end
        local prefix = tostring(itemID) .. ":"
        local plen = #prefix
        for k in pairs(state.depositCache) do
            if type(k) == "string" and k:sub(1, plen) == prefix then
                state.depositCache[k] = nil
            end
        end
    end

    function ah.SnapshotBagCounts()
        local counts = {}
        local scannedContainer = false
        local maxBag = math.max(4, (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 0)
        if C_Container and C_Container.GetContainerNumSlots and (C_Container.GetContainerItemInfo or C_Container.GetContainerItemID) then
            scannedContainer = true
            for bag = 0, maxBag do
                local slots = C_Container.GetContainerNumSlots(bag) or 0
                for slot = 1, slots do
                    local id, count
                    if C_Container.GetContainerItemInfo then
                        local info = C_Container.GetContainerItemInfo(bag, slot)
                        if info then
                            id = info.itemID
                            count = tonumber(info.stackCount) or 1
                        end
                    else
                        id = C_Container.GetContainerItemID(bag, slot)
                        count = 1
                    end
                    if id then
                        counts[id] = (counts[id] or 0) + count
                    end
                end
            end
        end
        return { counts = counts, scanned = scannedContainer, resolved = {} }
    end

    function ah.GetBagCountFromSnapshot(snapshot, itemID)
        if not itemID then return 0 end
        if not snapshot then return ah.GetBagCount(itemID) end
        local cached = snapshot.resolved[itemID]
        if cached ~= nil then return cached end
        local total = snapshot.counts[itemID] or 0
        local apiCount = 0
        if C_Item and C_Item.GetItemCount then
            local ok, n = pcall(C_Item.GetItemCount, itemID, false)
            if ok and type(n) == "number" then apiCount = n end
        elseif GetItemCount then
            local ok, n = pcall(GetItemCount, itemID, false)
            if ok and type(n) == "number" then apiCount = n end
        end
        local res = snapshot.scanned and math.max(total, apiCount) or apiCount
        snapshot.resolved[itemID] = res
        return res
    end

    function ah.GetBagCount(itemID)
        if not itemID then return 0 end
        local total = 0
        local scannedContainer = false
        local maxBag = math.max(4, (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 0)
        if C_Container and C_Container.GetContainerNumSlots and (C_Container.GetContainerItemInfo or C_Container.GetContainerItemID) then
            scannedContainer = true
            for bag = 0, maxBag do
                local slots = C_Container.GetContainerNumSlots(bag) or 0
                for slot = 1, slots do
                    local id, count
                    if C_Container.GetContainerItemInfo then
                        local info = C_Container.GetContainerItemInfo(bag, slot)
                        if info then
                            id = info.itemID
                            count = tonumber(info.stackCount) or 1
                        end
                    else
                        id = C_Container.GetContainerItemID(bag, slot)
                        count = 1
                    end
                    if id == itemID then
                        total = total + count
                    end
                end
            end
        end
        local apiCount = 0
        if C_Item and C_Item.GetItemCount then
            local ok, n = pcall(C_Item.GetItemCount, itemID, false)
            if ok and type(n) == "number" then apiCount = n end
        elseif GetItemCount then
            local ok, n = pcall(GetItemCount, itemID, false)
            if ok and type(n) == "number" then apiCount = n end
        end
        if scannedContainer then
            return math.max(total, apiCount)
        end
        return apiCount
    end

    function ah.FindUnlockedBagSlot(itemID)
        local maxBag = math.max(4, (Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag) or 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 0)
        local bestBag, bestSlot, bestCount = nil, nil, 0
        for bag = 0, maxBag do
            local slots = 0
            if C_Container and C_Container.GetContainerNumSlots then
                slots = C_Container.GetContainerNumSlots(bag) or 0
            elseif GetContainerNumSlots then
                slots = GetContainerNumSlots(bag) or 0
            end
            for slot = 1, slots do
                local id, count, locked
                if C_Container and C_Container.GetContainerItemInfo then
                    local info = C_Container.GetContainerItemInfo(bag, slot)
                    if info then
                        id = info.itemID
                        count = info.stackCount or 1
                        locked = info.isLocked
                    end
                elseif C_Container and C_Container.GetContainerItemID then
                    id = C_Container.GetContainerItemID(bag, slot)
                    count = 1
                    locked = false
                end
                if id == itemID and not locked then
                    if count > bestCount then
                        bestBag, bestSlot, bestCount = bag, slot, count
                    end
                end
            end
        end
        return bestBag, bestSlot, bestCount
    end

    function ah.VerifySlotItem(bag, slot, itemID)
        if not (bag and slot and itemID) then return false end
        if C_Container and C_Container.GetContainerItemID then
            local ok, id = pcall(C_Container.GetContainerItemID, bag, slot)
            return ok and id == itemID
        end
        if C_Container and C_Container.GetContainerItemLink then
            local ok, link = pcall(C_Container.GetContainerItemLink, bag, slot)
            if ok and type(link) == "string" then
                local idStr = link:match("item:(%d+)")
                return (idStr and tonumber(idStr)) == itemID
            end
        end
        return false
    end

    function ah.ThrottleReady(allowForce)
        local api = ah.API()
        local now = GetTime()
        if state.dropRestUntil and now < state.dropRestUntil then
            state.throttleRetryAt = state.dropRestUntil
            return false
        end
        if not (api and api.IsThrottledMessageSystemReady) then
            state.throttleRetryAt = nil
            return true
        end
        local ok, ready = pcall(api.IsThrottledMessageSystemReady)
        if not ok or ready then
            state.notReadySince = nil
            state.stuckWait = A.STUCK_FIRST
            state.throttleRetryAt = nil
            return true
        end
        state.notReadySince = state.notReadySince or now
        local waitTarget = state.stuckWait or A.STUCK_FIRST
        state.throttleRetryAt = nil
        if allowForce and (now - state.notReadySince) >= waitTarget then
            state.notReadySince = now
            state.stuckWait = math.min(A.STUCK_MAX, (waitTarget < 2) and 2 or (waitTarget * 2))
            return true
        end
        return false
    end

    function ah.IsCancelThrottleReady()
        local api = ah.API()
        if not (api and api.IsThrottledMessageSystemReady) then
            return true
        end
        local ok, ready = pcall(api.IsThrottledMessageSystemReady)
        return (not ok) or (ready and true or false)
    end

    local function QueueKey(kind, itemID)
        return (kind == "owned") and "owned" or ("c:" .. tostring(itemID))
    end

    function ah.QueueSearch(itemID, reason, fresh, urgent, source)
        if not itemID or not ah.IsOpen() then return end
        local src = source or ((reason == "trickle") and "trickle" or ((reason == "cancel") and "cancel" or "post"))
        if src == "trickle" and state.activeTab ~= "trickle" then return end
        local qk = QueueKey("commodity", itemID)
        if state.searchInflight and state.searchInflight.kind == "commodity" and state.searchInflight.itemID == itemID then
            if fresh then state.searchInflight.fresh = true end
            return
        end
        if state.searchQueued[qk] then
            if urgent then
                for i, entry in ipairs(state.searchQueue) do
                    if entry.kind == "commodity" and entry.itemID == itemID then
                        if fresh then entry.fresh = true end
                        entry.source = src
                        table.remove(state.searchQueue, i)
                        table.insert(state.searchQueue, 1, entry)
                        break
                    end
                end
            end
            return
        end
        local entry = { kind = "commodity", itemID = itemID, reason = reason or "post", source = src, fresh = fresh and true or false, tries = 0 }
        state.searchQueued[qk] = true
        if urgent then
            table.insert(state.searchQueue, 1, entry)
        else
            table.insert(state.searchQueue, entry)
        end
        if state.scanTotal == 0 then
            state.scanTotal = 1
            state.scanDone = 0
        else
            state.scanTotal = state.scanTotal + 1
        end
        ah.PumpSearchQueue()
    end

    function ah.QueueOwned(reason, urgent, source)
        if not ah.IsOpen() then return end
        local src = source or ((reason == "trickle") and "trickle" or ((reason == "cancel" or reason == "cancel_open") and "cancel" or "post"))
        if src == "trickle" and state.activeTab ~= "trickle" then return end
        local qk = QueueKey("owned", 0)
        if state.searchInflight and state.searchInflight.kind == "owned" then
            return
        end
        if state.searchQueued[qk] then
            if urgent then
                for i, entry in ipairs(state.searchQueue) do
                    if entry.kind == "owned" then
                        entry.source = src
                        table.remove(state.searchQueue, i)
                        table.insert(state.searchQueue, 1, entry)
                        break
                    end
                end
            end
            return
        end
        local entry = { kind = "owned", itemID = 0, reason = reason or "owned", source = src, fresh = true, tries = 0 }
        state.searchQueued[qk] = true
        if urgent then
            table.insert(state.searchQueue, 1, entry)
        else
            table.insert(state.searchQueue, entry)
        end
        state.scanTotal = (state.scanTotal or 0) + 1
        ah.PumpSearchQueue()
    end

    function ah.PurgeSource(source)
        if not source then return 0 end
        local kept = {}
        local removed = 0
        for _, entry in ipairs(state.searchQueue) do
            if entry.source == source then
                state.searchQueued[QueueKey(entry.kind, entry.itemID)] = nil
                removed = removed + 1
            else
                table.insert(kept, entry)
            end
        end
        state.searchQueue = kept
        if #kept == 0 and not state.searchInflight then
            state.scanTotal = 0
            state.scanDone = 0
            state.throttleRetryAt = nil
            if state.frame and state.frame:IsShown() and state.activeTab == "post" then
                ui.RefreshPost()
            end
        end
        return removed
    end

    function ah.ClearSearchQueue()
        if state.searchInflight and state.searchInflight.timer then
            state.searchInflight.timer:Cancel()
        end
        state.searchInflight = nil
        state.searchQueue = {}
        state.searchQueued = {}
        state.notReadySince = nil
        state.throttleRetryAt = nil
        state.scanTotal = 0
        state.scanDone = 0
    end

    function ah.ResetBackoffAndScan(itemIDs, includeOwned, reason)
        if not ah.IsOpen() then return end
        local src = (reason == "trickle") and "trickle" or ((reason == "cancel") and "cancel" or "post")
        if src == "trickle" and state.activeTab ~= "trickle" then return end
        state.dropRestUntil = 0
        state.stuckWait = A.STUCK_FIRST
        state.notReadySince = nil
        state.throttleRetryAt = nil
        state.lastScanError = nil
        ah.ClearSearchQueue()
        local seen = {}
        for _, id in ipairs(itemIDs or {}) do
            if id and not seen[id] then
                seen[id] = true
                local qk = QueueKey("commodity", id)
                state.searchQueued[qk] = true
                table.insert(state.searchQueue, { kind = "commodity", itemID = id, reason = reason or "manual", source = src, fresh = true, tries = 0 })
            end
        end
        if includeOwned then
            state.searchQueued[QueueKey("owned", 0)] = true
            local ownedEntry = { kind = "owned", itemID = 0, reason = reason or "manual", source = src, fresh = true, tries = 0 }
            if src == "trickle" then
                table.insert(state.searchQueue, 1, ownedEntry)
            else
                table.insert(state.searchQueue, ownedEntry)
            end
        end
        state.scanTotal = #state.searchQueue
        state.scanDone = 0
        ah.PumpSearchQueue()
    end

    function ah.SendSingleCommoditySearch(entry)
        local api = ah.API()
        if not api or not ah.IsOpen() then return false end
        if entry.kind == "owned" then
            return ah.QueryOwned()
        end
        local key = ah.MakeKey(entry.itemID)
        local hasResults = false
        if api.HasSearchResults then
            local ok, has = pcall(api.HasSearchResults, key)
            hasResults = ok and has and true or false
        end
        if hasResults and api.RefreshCommoditySearchResults then
            state.refreshSentAt[entry.itemID] = GetTime()
            local ok = pcall(api.RefreshCommoditySearchResults, entry.itemID)
            return ok
        elseif api.SendSearchQuery then
            state.refreshSentAt[entry.itemID] = nil
            local ok = pcall(api.SendSearchQuery, key, A.COMMODITY_SORTS, true)
            return ok
        end
        return false
    end

    function ah.FinishInflight(itemID, gotAnswer, kind)
        local cur = state.searchInflight
        local match = cur and (
            (kind and cur.kind == kind)
            or (not kind and cur.kind == "commodity" and (not itemID or cur.itemID == itemID))
            or (not kind and not itemID)
        )
        if match then
            if cur.timer then cur.timer:Cancel() end
            state.searchInflight = nil
            state.scanDone = (state.scanDone or 0) + 1
            if gotAnswer then
                state.stuckWait = A.STUCK_FIRST
                state.throttleRetryAt = nil
                state.lastScanError = nil
            end
            if cur.kind == "commodity" and state.cancelScanActive and state.cancelScanPending[cur.itemID] then
                state.cancelScanPending[cur.itemID] = nil
                state.cancelScanDone = state.cancelScanDone + 1
                if not next(state.cancelScanPending) then
                    state.cancelScanActive = false
                    state.cancelScanPhase = nil
                    state.cancelScanCompletedAt = GetTime()
                    cancel.RebuildQueue()
                end
            elseif cur.kind == "owned" and state.cancelScanActive and state.cancelScanPhase == "owned" and not gotAnswer then
                if state.ownedLoaded then
                    cancel.QueueOwnedRefreshes()
                else
                    state.cancelScanActive = false
                    state.cancelScanPhase = nil
                end
            end
            if not state.searchInflight and #state.searchQueue == 0 then
                state.lastScanCompletedAt = GetTime()
                state.scanTotal = 0
                state.scanDone = 0
                state.throttleRetryAt = nil
                if state.frame and state.frame:IsShown() and state.activeTab == "post" then
                    ui.RefreshPost()
                end
            end
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0.05, ah.PumpSearchQueue)
        end
    end

    function ah.PumpSearchQueue()
        if not ah.IsOpen() then
            ah.ClearSearchQueue()
            return
        end
        if state.searchInflight then return end
        if state.activeTab ~= "trickle" then
            ah.PurgeSource("trickle")
        end
        if #state.searchQueue == 0 then return end
        -- Coordinate AH read locks with main mat scan and pro module
        if ns.IsMatScanRunning and ns.IsMatScanRunning() then
            if C_Timer and C_Timer.After then
                C_Timer.After(0.3, ah.PumpSearchQueue)
            end
            return
        end
        -- Defer background reads while a hardware POST is in flight or just sent (never block explicit CANCEL scans)
        local nextEntry = state.searchQueue[1]
        if nextEntry and nextEntry.source == "trickle" and ns.IsProAHBusy and ns.IsProAHBusy() then
            if C_Timer and C_Timer.After then
                C_Timer.After(0.3, ah.PumpSearchQueue)
            end
            return
        end
        local isCancelEntry = (nextEntry and nextEntry.source == "cancel") and true or false
        local postInFlight = state.pendingPost and not state.pendingPost.needsConfirm
        if not isCancelEntry and (postInFlight or GetTime() < (state.postReadPauseUntil or 0)) then
            if C_Timer and C_Timer.After then
                C_Timer.After(0.1, ah.PumpSearchQueue)
            end
            return
        end
        if not ah.ThrottleReady(true) then
            ui.RefreshStatusOnly()
            if C_Timer and C_Timer.After then
                C_Timer.After(0.1, ah.PumpSearchQueue)
            end
            return
        end
        local entry = table.remove(state.searchQueue, 1)
        state.searchQueued[QueueKey(entry.kind, entry.itemID)] = nil
        entry.sentAt = GetTime()
        entry.tries = (entry.tries or 0) + 1
        state.searchInflight = entry
        local ok = ah.SendSingleCommoditySearch(entry)
        if not ok then
            state.lastScanError = (entry.kind == "owned") and "Owned query failed" or ("Query failed: " .. util.GetMatMeta(entry.itemID).name)
            ah.FinishInflight(entry.itemID, false, entry.kind)
            ui.RefreshAll()
            return
        end
        ui.RefreshStatusOnly()
        if C_Timer and C_Timer.NewTimer then
            entry.timer = C_Timer.NewTimer(A.REPLY_TIMEOUT, function()
                if state.searchInflight ~= entry then return end
                state.stuckWait = math.min(A.STUCK_MAX, ((state.stuckWait or A.STUCK_FIRST) < 2) and 2 or ((state.stuckWait or A.STUCK_FIRST) * 2))
                if entry.tries < 2 and ah.IsOpen() and not (entry.source == "trickle" and state.activeTab ~= "trickle") then
                    state.searchInflight = nil
                    entry.sentAt = nil
                    state.searchQueued[QueueKey(entry.kind, entry.itemID)] = true
                    table.insert(state.searchQueue, entry)
                    ah.PumpSearchQueue()
                else
                    state.lastScanError = (entry.kind == "owned") and "Owned query timed out" or ("Timed out: " .. util.GetMatMeta(entry.itemID).name)
                    ah.FinishInflight(entry.itemID, false, entry.kind)
                    ui.RefreshAll()
                end
            end)
        end
    end

    function ah.ReadCommodityResults(itemID)
        local api = ah.API()
        if not (api and api.GetNumCommoditySearchResults and api.GetCommoditySearchResultInfo) then
            return nil
        end
        -- Ignore immediate local-cache echo right after a RefreshCommoditySearchResults
        local refAt = state.refreshSentAt[itemID]
        if refAt and (GetTime() - refAt) < A.FRESH_MIN then
            return nil, "echo"
        end
        if api.HasFullCommoditySearchResults then
            local okF, full = pcall(api.HasFullCommoditySearchResults, itemID)
            if okF and not full then
                return nil, "partial"
            end
        end
        local n = api.GetNumCommoditySearchResults(itemID) or 0
        if n <= 0 then
            return nil, "empty"
        end
        local tiers = {}
        local low, seller, totalUnits = nil, "?", 0
        local hasOwn = false
        for i = 1, n do
            local r = api.GetCommoditySearchResultInfo(itemID, i)
            if r and type(r.unitPrice) == "number" and r.unitPrice > 0 then
                local unitPrice = math.floor(r.unitPrice + 0.5)
                local qty = tonumber(r.quantity) or 0
                local ownRaw = tonumber(r.numOwnerItems)
                local own = 0
                if ownRaw ~= nil then
                    own = math.min(qty, math.max(0, ownRaw))
                elseif r.containsOwnerItem then
                    own = qty
                end
                local theirs = math.max(0, qty - own)
                if own > 0 or r.containsOwnerItem then hasOwn = true end
                if theirs > 0 then
                    local ownerName = (r.owners and type(r.owners[1]) == "string" and r.owners[1] ~= "") and r.owners[1] or "?"
                    if not low or unitPrice < low then
                        low = unitPrice
                        seller = ownerName
                    end
                    totalUnits = totalUnits + theirs
                    table.insert(tiers, { unitPrice = unitPrice, theirs = theirs, seller = ownerName })
                end
            end
        end
        if not low and not hasOwn then
            return nil, "empty"
        end
        local snap = {
            low = low,
            seller = low and seller or "?",
            totalUnits = totalUnits,
            tiers = tiers,
            at = GetTime(),
            ts = time(),
            hasOwn = hasOwn,
        }
        state.market[itemID] = snap
        state.refreshSentAt[itemID] = nil
        return snap, "ok"
    end

    function ah.GetCheaperCount(itemID, myUnitPrice)
        local snap = state.market[itemID]
        if not snap or not snap.tiers or not myUnitPrice then return 0 end
        local myInt = math.floor((tonumber(myUnitPrice) or 0) + 0.5)
        local sum = 0
        for _, t in ipairs(snap.tiers) do
            if t.unitPrice and math.floor(t.unitPrice + 0.5) < myInt then
                sum = sum + (t.theirs or 0)
            end
        end
        return sum
    end

    function ah.QueryOwned()
        local api = ah.API()
        if not (api and api.QueryOwnedAuctions and ah.IsOpen()) then return false end
        local ok = pcall(api.QueryOwnedAuctions, A.OWNED_SORTS)
        return ok
    end

    -- O(1) check against cached state.ownedActiveByID (falls back to true until owned data loads).
    function ah.StillListed(auctionID)
        if not auctionID then
            return true
        end
        if not state.ownedLoaded then
            return true
        end
        if state.ownedActiveByID and state.ownedActiveByID[auctionID] then
            return true
        end
        local foundSold = false
        for _, s in ipairs(state.ownedSold or {}) do
            if type(s) == "table" and s.auctionID == auctionID then
                foundSold = true
                break
            end
        end
        return false, foundSold and "sold" or "gone"
    end

    -- Locally drop a confirmed canceled auctionID from owned indices without a full QueryOwned round-trip.
    function ah.RemoveOwnedLocal(auctionID)
        if not auctionID then return false end
        local byID = state.ownedActiveByID
        local removedRow = byID and byID[auctionID] or nil
        if byID then
            byID[auctionID] = nil
        end
        local removedAny = (removedRow ~= nil)
        local active = state.ownedActive
        if active then
            for i = #active, 1, -1 do
                local r = active[i]
                if r and r.auctionID == auctionID then
                    if not removedRow then removedRow = r end
                    table.remove(active, i)
                    removedAny = true
                end
            end
        end
        local itemID = removedRow and removedRow.itemID or nil
        if itemID and state.ownedByItem and state.ownedByItem[itemID] then
            local list = state.ownedByItem[itemID]
            for i = #list, 1, -1 do
                if list[i] and list[i].auctionID == auctionID then
                    table.remove(list, i)
                end
            end
            if #list == 0 then
                state.ownedByItem[itemID] = nil
            end
        elseif state.ownedByItem then
            for id, list in pairs(state.ownedByItem) do
                for i = #list, 1, -1 do
                    if list[i] and list[i].auctionID == auctionID then
                        table.remove(list, i)
                    end
                end
                if #list == 0 then
                    state.ownedByItem[id] = nil
                end
            end
        end
        return removedAny
    end

    function ah.RebuildOwned()
        local api = ah.API()
        if not (api and api.GetNumOwnedAuctions and api.GetOwnedAuctionInfo) then return end
        local n = api.GetNumOwnedAuctions() or 0
        local full = true
        if api.HasFullOwnedAuctionResults then
            local okF, v = pcall(api.HasFullOwnedAuctionResults)
            if okF then full = v and true or false end
        end
        local activeByID = {}
        local active = {}
        local sold = {}
        local byItem = {}
        for i = 1, n do
            local r = api.GetOwnedAuctionInfo(i)
            if type(r) == "table" then
                local linkIDStr = (type(r.itemLink) == "string") and r.itemLink:match("item:(%d+)") or nil
                local itemID = (r.itemKey and r.itemKey.itemID) or (linkIDStr and tonumber(linkIDStr)) or nil
                local qty = math.max(1, tonumber(r.quantity) or 1)
                local isSold = (r.status == A.SOLD_STATUS)
                if isSold then
                    -- On SOLD commodity rows, buyoutAmount is total sale price.
                    local total = tonumber(r.buyoutAmount) or tonumber(r.bidAmount) or 0
                    local net = math.floor((total * 0.95) + 0.5)
                    table.insert(sold, {
                        auctionID = r.auctionID,
                        itemID = itemID,
                        link = r.itemLink,
                        quantity = qty,
                        total = total,
                        unit = total / qty,
                        net = net,
                        timeLeftSeconds = r.timeLeftSeconds,
                        timeLeft = r.timeLeft,
                    })
                else
                    -- Dedupe duplicate active auctionID rows cleanly.
                    local aid = r.auctionID
                    if aid and not activeByID[aid] then
                        -- On active commodity rows, buyoutAmount is unit price.
                        local unit = tonumber(r.buyoutAmount)
                        local row = {
                            auctionID = aid,
                            itemID = itemID,
                            link = r.itemLink,
                            quantity = qty,
                            buyoutAmount = unit,
                            unit = unit,
                            bidAmount = r.bidAmount,
                            timeLeftSeconds = r.timeLeftSeconds,
                            timeLeft = r.timeLeft,
                            tracked = util.IsTrackedMat(itemID),
                        }
                        activeByID[aid] = row
                        table.insert(active, row)
                        if itemID then
                            byItem[itemID] = byItem[itemID] or {}
                            table.insert(byItem[itemID], row)
                        end
                    end
                end
            end
        end
        state.ownedLoaded = true
        state.ownedFull = full
        state.ownedReadAt = GetTime()
        state.ownedActive = active
        state.ownedActiveByID = activeByID
        state.ownedSold = sold
        state.ownedByItem = byItem
    end

    function ah.IsVerifying(itemID)
        local jp = state.justPosted[itemID]
        if not jp then return false, nil end
        if (GetTime() - jp.at) >= A.VERIFY_TIMEOUT or (jp.gotOwned and jp.gotMarket) then
            state.justPosted[itemID] = nil
            return false, nil
        end
        return true, jp
    end

    function ah.GetOwnedStatusForItem(itemID, checkLast)
        local verifying, jp = ah.IsVerifying(itemID)
        local snap = state.market[itemID]
        local lowInt = (snap and type(snap.low) == "number" and snap.low > 0) and math.floor(snap.low + 0.5) or nil
        -- Read active listings directly from state.ownedByItem[itemID] so Your Low always reflects real active prices.
        local rows = {}
        local itemRows = state.ownedByItem and state.ownedByItem[itemID]
        if itemRows then
            for _, r in ipairs(itemRows) do
                if type(r) == "table" and r.status ~= A.SOLD_STATUS and type(r.unit) == "number" and r.unit > 0 then
                    table.insert(rows, r)
                end
            end
        end
        if #rows == 0 then
            if verifying and jp then
                local jpInt = (type(jp.price) == "number" and jp.price > 0) and math.floor(jp.price + 0.5) or jp.price
                return true, false, jp.qty or 0, jpInt, true, 0, 0, false
            end
            return false, false, 0, nil, false, 0, 0, false
        end
        -- Sort active rows newest-first (auctionID desc; fallback to timeLeftSeconds desc)
        table.sort(rows, function(a, b)
            local aid = tonumber(a.auctionID)
            local bid = tonumber(b.auctionID)
            if aid and bid and aid ~= bid then
                return aid > bid
            end
            return (tonumber(a.timeLeftSeconds) or 0) > (tonumber(b.timeLeftSeconds) or 0)
        end)
        local db = util.EnsureDB()
        local limit = math.max(1, tonumber(checkLast) or tonumber(db.trickleCheckLast) or 3)
        local checkedCount = math.min(#rows, limit)
        local ignoredCount = math.max(0, #rows - checkedCount)
        local totalQty = 0
        for _, r in ipairs(rows) do
            totalQty = totalQty + (r.quantity or 0)
        end
        local recentLow = nil
        for i = 1, checkedCount do
            local u = rows[i].unit and math.floor(rows[i].unit + 0.5) or nil
            if u and (not recentLow or u < recentLow) then
                recentLow = u
            end
        end
        local hasOlderUndercut = false
        if lowInt ~= nil and ignoredCount > 0 then
            for i = checkedCount + 1, #rows do
                local u = rows[i].unit and math.floor(rows[i].unit + 0.5) or nil
                if u and u > lowInt then
                    hasOlderUndercut = true
                    break
                end
            end
        end
        if verifying and jp and type(jp.price) == "number" and jp.price > 0 then
            local jpInt = math.floor(jp.price + 0.5)
            if not recentLow or jpInt < recentLow then
                recentLow = jpInt
            end
        end
        -- Strict integer-copper '>': any >=1c undercut (e.g. 1g 98s 94c > 1g 98s 93c) triggers undercut.
        -- Only checks newest N active stacks for posting; reports hasOlderUndercut separately for status honesty.
        local isUndercut = (not verifying) and (lowInt ~= nil) and (recentLow ~= nil) and (recentLow > lowInt)
        return true, isUndercut, totalQty, recentLow, verifying, checkedCount, ignoredCount, hasOlderUndercut
    end

    function ah.GetOwnedValueSummary()
        local activeCount = 0
        local activeGross = 0
        local deCount, deNet = 0, 0
        local otherCount, otherNet = 0, 0
        local unpricedCount = 0
        for _, r in ipairs(state.ownedActive or {}) do
            if type(r) == "table" and r.status ~= A.SOLD_STATUS then
                activeCount = activeCount + 1
                local unit = tonumber(r.unit)
                local qty = math.max(1, tonumber(r.quantity) or 1)
                if not unit or unit <= 0 then
                    unpricedCount = unpricedCount + 1
                else
                    local gross = unit * qty
                    local net = math.floor((gross * 0.95) + 0.5)
                    activeGross = activeGross + gross
                    if r.tracked then
                        deCount = deCount + 1
                        deNet = deNet + net
                    else
                        otherCount = otherCount + 1
                        otherNet = otherNet + net
                    end
                end
            end
        end
        local activeNet = deNet + otherNet

        local soldCount = 0
        local soldNet = 0
        for _, s in ipairs(state.ownedSold or {}) do
            if type(s) == "table" then
                soldCount = soldCount + 1
                soldNet = soldNet + (tonumber(s.net) or 0)
            end
        end

        return {
            loaded = state.ownedLoaded and true or false,
            activeCount = activeCount,
            activeGross = activeGross,
            activeNet = activeNet,
            deCount = deCount,
            deNet = deNet,
            otherCount = otherCount,
            otherNet = otherNet,
            unpricedCount = unpricedCount,
            soldCount = soldCount,
            soldNet = soldNet,
        }
    end
end

-- =============================================================================
-- Tab 1 Logic: POST (Above-Baseline Bank Scan + Pure Trickle Posting)
-- =============================================================================
do
    function post.ComputeTargetPrice(itemID, baseline, livePrice, modeOverride)
        local db = util.EnsureDB()
        local mode = modeOverride or db.matchMode or "match"
        local snap = state.market[itemID]
        local step = ah.SmallestStep()
        local low = snap and snap.low or nil
        local hasOwn, _, _, myUnit = ah.GetOwnedStatusForItem(itemID)
        local ref = low or (livePrice and livePrice > 0 and livePrice) or (baseline and baseline > 0 and baseline) or 0
        if ref <= 0 then
            return 0, nil, "no_price"
        end
        if mode == "undercut" and low then
            -- Own listings never undercut themselves: only undercut a competitor.
            if hasOwn and myUnit and low >= myUnit then
                return myUnit, low, "match_self"
            end
            return math.max(step, low - step), low, "undercut"
        end
        return ref, low, "match"
    end

    function post.ResetAutoHold()
        state.postAutoHeld = {}
        state.postAutoHoldEvaluated = {}
        state.postManualUnhold = {}
    end

    function post.ReevaluateAutoHold(itemID, freshPrice)
        if not itemID or state.postManualUnhold[itemID] then return end
        if type(freshPrice) ~= "number" or freshPrice <= 0 then return end
        local baseline = 0
        if ns.GetMaterialBaseline then
            local b = ns.GetMaterialBaseline(itemID)
            baseline = tonumber(b) or 0
        end
        if baseline <= 0 then return end
        local db = util.EnsureDB()
        local pct = tonumber(db.postAutoHoldPct) or 90
        local threshold = math.floor((baseline * (pct / 100)) + 0.5)
        state.postAutoHoldEvaluated[itemID] = true
        if freshPrice <= threshold then
            state.postAutoHeld[itemID] = true
        else
            state.postAutoHeld[itemID] = nil
        end
    end

    function post.RebuildRows()
        local db = util.EnsureDB()
        local list = ns.PRICE_DISPLAY_LIST or {}
        local rows = {}
        local totalGrossNet = 0
        local totalDep = 0
        local readyCount = 0
        local bagAllCount = 0
        local bagAllGross = 0
        local bagAllNet = 0
        local heldCount = 0
        local heldNet = 0
        local blockedCount = 0
        local blockedNet = 0
        local unscannedCount = 0
        local sessionCancels = state.sessionCancels or 0
        local depCapHitGlobal = false
        local enforceFloor = db.enforceFloor ~= false
        local anyHeldOrBlocked = false

        local bagCounts = ah.SnapshotBagCounts()
        for _, m in ipairs(list) do
            local itemID = m.id
            if itemID and not (ns.LESSER_TO_GREATER and ns.LESSER_TO_GREATER[itemID]) then
                -- Bags ONLY: never check bankCache or bankCount on POST.
                local bagCount = ah.GetBagCountFromSnapshot(bagCounts, itemID)
                if bagCount > 0 then
                    local cfg = util.GetItemConfig(itemID)
                    local isSell, abovePct, livePrice, baseline, baselineSrc = false, 0, 0, 0, "None"
                    if ns.GetMaterialSellStatus then
                        isSell, abovePct, livePrice, baseline, baselineSrc = ns.GetMaterialSellStatus(itemID)
                    elseif ns.GetMaterialPrice and ns.GetMaterialBaseline then
                        livePrice = ns.GetMaterialPrice(itemID) or 0
                        baseline, baselineSrc = ns.GetMaterialBaseline(itemID)
                        baseline = baseline or 0
                        isSell = (livePrice > 0 and baseline > 0 and livePrice > baseline)
                        if isSell then
                            abovePct = math.floor((((livePrice / baseline) * 100) - 100) + 0.5)
                        end
                    end
                    local floorCopper = ah.ComputeFloor(itemID, baseline)
                    local snap = state.market[itemID]
                    local hasLivePrice = (snap and snap.low and snap.low > 0) or (livePrice and livePrice > 0)
                    local manualHeld, holdInfo = util.IsHeld(itemID)

                    -- Initial session-scoped auto-hold check (POST only; never mutates cfg.hold or affects TRICKLE).
                    local checkPrice = (snap and snap.low and snap.low > 0 and snap.low)
                        or (livePrice and livePrice > 0 and livePrice) or 0
                    if baseline and baseline > 0 and checkPrice > 0
                        and not state.postManualUnhold[itemID]
                        and not state.postAutoHoldEvaluated[itemID] then
                        state.postAutoHoldEvaluated[itemID] = true
                        local threshold = math.floor((baseline * ((db.postAutoHoldPct or 90) / 100)) + 0.5)
                        if checkPrice <= threshold then
                            state.postAutoHeld[itemID] = true
                        end
                    end
                    local autoHeld = (not manualHeld) and (state.postAutoHeld[itemID] == true)
                    local held = manualHeld or autoHeld

                    local dur = util.GetItemDuration(itemID)
                    local unitPrice, compLow, priceKind = post.ComputeTargetPrice(itemID, baseline, livePrice)
                    -- POST Qty defaults to FULL bagCount; manual edits live in ephemeral postQtyOverride (decoupled from TRICKLE chunkSize).
                    local ov = state.postQtyOverride[itemID]
                    local postQty = bagCount
                    if type(ov) == "number" and ov >= 1 then
                        postQty = math.min(bagCount, math.floor(ov))
                    end
                    local deposit = ah.CalcDeposit(itemID, dur, postQty)
                    local chunkGross = unitPrice * postQty
                    local chunkNet = math.floor((chunkGross * 0.95) + 0.5)
                    local depPct = (chunkGross > 0) and ((deposit / chunkGross) * 100) or 0
                    local refCheckPrice = compLow or (livePrice and livePrice > 0 and livePrice) or unitPrice or 0
                    local pctOfBaseline = (baseline and baseline > 0 and refCheckPrice > 0)
                        and math.floor(((refCheckPrice / baseline) * 100) + 0.5) or nil
                    local deltaPct = (baseline and baseline > 0 and refCheckPrice > 0)
                        and math.floor((((refCheckPrice / baseline) - 1) * 100) + 0.5) or nil
                    local belowFloor = (hasLivePrice and floorCopper > 0 and ((compLow and compLow < floorCopper) or unitPrice < floorCopper))
                    local belowBaseline = (hasLivePrice and baseline and baseline > 0 and refCheckPrice < baseline)
                    local depWarn = (depPct >= (db.maxDepositPct or 25)) or (chunkNet > 0 and deposit * 2 >= chunkNet)
                    local depCapBlock = (depPct > (db.maxDepositPct or 25) and db.maxDepositPct < 100)

                    -- POST is completely standalone: NEVER gated by TRICKLE's WAITING / UNDERCUT / VERIFYING... or owned checks.
                    local status, statusColor, canPost = "READY", "|cff4ade80", false
                    if manualHeld then
                        status = (type(holdInfo) == "number") and ("HELD " .. util.FormatTimeLeft(holdInfo)) or "HELD"
                        statusColor = "|cff999999"
                        anyHeldOrBlocked = true
                    elseif autoHeld then
                        status = pctOfBaseline and ("HELD (" .. pctOfBaseline .. "%)") or "HELD"
                        statusColor = "|cffffb84d"
                        anyHeldOrBlocked = true
                    elseif not hasLivePrice or unitPrice <= 0 then
                        status = "UNSCANNED"
                        statusColor = "|cff9ca3af"
                    elseif belowFloor and enforceFloor then
                        status = pctOfBaseline and ("BELOW (" .. pctOfBaseline .. "%)") or "BELOW FLOOR"
                        statusColor = "|cffff5555"
                        anyHeldOrBlocked = true
                    elseif depCapBlock then
                        status = "DEPOSIT CAP"
                        statusColor = "|cffff5555"
                        depCapHitGlobal = true
                        anyHeldOrBlocked = true
                    else
                        status = "READY"
                        statusColor = "|cff4ade80"
                        canPost = true
                    end

                    if cfg.trickleEnabled then
                        state.trickleSessionItems[itemID] = true
                    end

                    if canPost and postQty > 0 then
                        totalGrossNet = totalGrossNet + math.floor((unitPrice * postQty * 0.95) + 0.5)
                        totalDep = totalDep + deposit
                        readyCount = readyCount + 1
                    end

                    -- Full in-bag DE mat valuation (ignores holds, floor blocks, and manual Qty reductions)
                    if hasLivePrice and unitPrice > 0 then
                        local fullGross = unitPrice * bagCount
                        local fullNet = math.floor((fullGross * 0.95) + 0.5)
                        bagAllCount = bagAllCount + 1
                        bagAllGross = bagAllGross + fullGross
                        bagAllNet = bagAllNet + fullNet
                        if held then
                            heldCount = heldCount + 1
                            heldNet = heldNet + fullNet
                        elseif (belowFloor and enforceFloor) or depCapBlock then
                            blockedCount = blockedCount + 1
                            blockedNet = blockedNet + fullNet
                        end
                    else
                        unscannedCount = unscannedCount + 1
                    end

                    table.insert(rows, {
                        itemID = itemID,
                        name = m.name,
                        color = m.color or "|cffffffff",
                        cfg = cfg,
                        bagCount = bagCount,
                        baseline = baseline,
                        baselineSrc = baselineSrc,
                        livePrice = livePrice,
                        hasLivePrice = hasLivePrice,
                        compLow = compLow,
                        compSeller = (snap and snap.seller) or "?",
                        checkedAt = snap and snap.at or nil,
                        abovePct = abovePct,
                        pctOfBaseline = pctOfBaseline,
                        deltaPct = deltaPct,
                        floorCopper = floorCopper,
                        belowFloor = belowFloor,
                        belowBaseline = belowBaseline,
                        enforceFloor = enforceFloor,
                        unitPrice = unitPrice,
                        priceKind = priceKind,
                        duration = dur,
                        postQty = postQty,
                        deposit = deposit,
                        depPct = depPct,
                        depWarn = depWarn,
                        held = held,
                        manualHeld = manualHeld,
                        autoHeld = autoHeld,
                        status = status,
                        statusColor = statusColor,
                        canPost = canPost,
                    })
                else
                    state.postQtyOverride[itemID] = nil
                end
            end
        end

        state.postRows = rows
        state.postSummary = {
            count = #rows,
            readyCount = readyCount,
            estNet = totalGrossNet,
            estDep = totalDep,
            bagAllCount = bagAllCount,
            bagAllGross = bagAllGross,
            bagAllNet = bagAllNet,
            heldCount = heldCount,
            heldNet = heldNet,
            blockedCount = blockedCount,
            blockedNet = blockedNet,
            unscannedCount = unscannedCount,
            sessionCancels = sessionCancels,
            depCapHit = depCapHitGlobal,
            anyHeldOrBlocked = anyHeldOrBlocked,
        }
        return rows
    end

    function post.PeekNextRow()
        if state.pendingPost then
            return nil
        end
        -- Round-robin selection across all unheld ready rows on POST
        local best, bestScore = nil, nil
        for _, r in ipairs(state.postRows) do
            if r.canPost and r.postQty > 0 and not r.held then
                local score = state.lastPostedAt[r.itemID] or 0
                if not best or score < bestScore then
                    best = r
                    bestScore = score
                end
            end
        end
        return best
    end

    local function SchedulePendingPostTimeout(p)
        if not p or not (C_Timer and C_Timer.NewTimer) then return end
        C_Timer.NewTimer(A.POST_BUSY_TIMEOUT, function()
            if state.pendingPost == p and not p.needsConfirm then
                state.pendingPost = nil
                state.postBusyUntil = 0
                state.postReadPauseUntil = 0
                if state.activeTab == "trickle" then
                    trickle.RebuildRows()
                elseif state.activeTab == "post" then
                    post.RebuildRows()
                end
                ui.RefreshAll()
            end
        end)
    end

    function post.IsScanBusy()
        return (state.searchInflight ~= nil) or (#(state.searchQueue or {}) > 0)
    end

    function post.ExecuteRowPost(row)
        -- Hardware event ONLY (called from OnClick or Scroll-to-Act click binding).
        if not ah.IsOpen() then
            util.Print("Open the Auction House before posting.")
            return false
        end
        if post.IsScanBusy() then
            return false
        end
        if GetTime() < (state.postBusyUntil or 0) then
            return false
        end
        local api = ah.API()
        if not (api and api.PostCommodity) then
            util.Print("C_AuctionHouse.PostCommodity is unavailable.")
            return false
        end

        -- Handle pending confirmation first (send immediately on hardware click; busy guard prevents overlap)
        if state.pendingPost and state.pendingPost.needsConfirm then
            local p = state.pendingPost
            state.pendingPost = nil
            if not ah.VerifySlotItem(p.bag, p.slot, p.itemID) then
                util.Print("Item moved in bags before confirm — post aborted.")
                ui.RefreshAll()
                return false
            end
            if not p.loc or not p.loc:IsValid() then
                util.Print("Invalid bag slot before confirm — post aborted.")
                ui.RefreshAll()
                return false
            end
            state.pendingPost = p
            p.needsConfirm = false
            -- Re-verify TRICKLE floor right before ConfirmPostCommodity
            if p.fromTab == "trickle" then
                local curDb = util.EnsureDB()
                local curCfg = util.GetItemConfig(p.itemID)
                local checkFloor = nil
                if curCfg.trickleMinCopper and curCfg.trickleMinCopper > 0 then
                    checkFloor = curCfg.trickleMinCopper
                elseif curDb.trickleEnforceFloor ~= false and p.baseline and p.baseline > 0 then
                    checkFloor = math.floor((p.baseline * ((curDb.trickleFloorPct or 100) / 100)) + 0.5)
                end
                if checkFloor and p.unitPrice < checkFloor then
                    state.pendingPost = nil
                    util.Print("Confirm aborted: price fell below TRICKLE Min Price (" .. util.FormatMoneyPlain(checkFloor) .. ").")
                    ui.RefreshAll()
                    return false
                end
            end
            state.postStatusMsg = nil
            state.postStatusUntil = 0
            state.postBusyUntil = GetTime() + A.POST_BUSY_TIMEOUT
            state.postReadPauseUntil = GetTime() + A.POST_READ_PAUSE_SEC
            local ok = pcall(api.ConfirmPostCommodity, p.loc, p.duration, p.qty, p.unitPrice)
            if not ok then
                state.pendingPost = nil
                state.postBusyUntil = 0
                state.postReadPauseUntil = 0
                util.Print("ConfirmPostCommodity failed.")
            else
                SchedulePendingPostTimeout(p)
            end
            ui.RefreshAll()
            return ok
        end

        local target = row or post.PeekNextRow()
        if not target then
            return false
        end
        if not target.canPost or (target.postQty or 0) <= 0 then
            util.Print(target.name .. ": " .. target.status)
            return false
        end
        local floorActive
        if state.activeTab == "trickle" then
            floorActive = (target.activeFloor ~= nil)
        else
            floorActive = (util.EnsureDB().enforceFloor ~= false)
        end
        if state.activeTab == "trickle" then
            -- Re-verify effective TRICKLE Min Price / Floor directly from saved config before sending PostCommodity
            local tDb = util.EnsureDB()
            local tCfg = util.GetItemConfig(target.itemID)
            local liveFloor = nil
            local liveSrc = nil
            if tCfg.trickleMinCopper and tCfg.trickleMinCopper > 0 then
                liveFloor = tCfg.trickleMinCopper
                liveSrc = "custom"
            elseif tDb.trickleEnforceFloor ~= false and target.baseline and target.baseline > 0 then
                liveFloor = math.floor((target.baseline * ((tDb.trickleFloorPct or 100) / 100)) + 0.5)
                liveSrc = "pct"
            elseif tDb.trickleEnforceFloor ~= false then
                util.Print(target.name .. " has no baseline — set a custom Min Price or cycle TRICKLE Floor to OFF.")
                return false
            end
            if liveFloor and (math.floor(target.unitPrice) < liveFloor or (target.compLow and target.compLow < liveFloor)) then
                util.Print(target.name .. " is below " .. (liveSrc == "custom" and "Min Price (" or "TRICKLE Floor (") .. util.FormatMoneyPlain(liveFloor) .. ") — blocked.")
                return false
            end
        elseif floorActive and target.belowFloor then
            util.Print(target.name .. " is below floor price — blocked (Floor is ON).")
            return false
        end
        local bag, slot = ah.FindUnlockedBagSlot(target.itemID)
        if not bag or not slot then
            util.Print("No unlocked bag slot found for " .. target.name .. ".")
            return false
        end
        if not (ItemLocation and ItemLocation.CreateFromBagAndSlot) then
            util.Print("ItemLocation API unavailable.")
            return false
        end
        local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
        if not (loc and loc:IsValid()) then
            util.Print("Bag slot became invalid for " .. target.name .. ".")
            return false
        end
        local qty = target.postQty
        local unitPrice = math.floor(target.unitPrice)
        local dur = target.duration
        local dep = ah.CalcDeposit(target.itemID, dur, qty)

        state.postStatusMsg = nil
        state.postStatusUntil = 0
        state.postReadPauseUntil = GetTime() + A.POST_READ_PAUSE_SEC
        local ok, needsConfirm = pcall(api.PostCommodity, loc, dur, qty, unitPrice)
        if not ok then
            state.postReadPauseUntil = 0
            util.Print("PostCommodity error for " .. target.name .. ": " .. tostring(needsConfirm))
            return false
        end
        state.pendingPost = {
            itemID = target.itemID,
            name = target.name,
            bag = bag,
            slot = slot,
            loc = loc,
            duration = dur,
            qty = qty,
            unitPrice = unitPrice,
            baseline = target.baseline,
            deposit = dep,
            fromTab = state.activeTab,
            at = GetTime(),
            needsConfirm = needsConfirm and true or false,
        }
        if needsConfirm then
            -- Waiting on user confirmation click, not the server — don't stall background reads.
            state.postReadPauseUntil = 0
            util.Print("Click POST NEXT again to confirm " .. target.name .. " x" .. qty .. ".")
            ui.RefreshAll()
            return true
        end
        state.postBusyUntil = GetTime() + A.POST_BUSY_TIMEOUT
        SchedulePendingPostTimeout(state.pendingPost)
        ui.RefreshAll()
        return true
    end

    function post.ScanAndRefresh()
        post.RebuildRows()
        if ah.IsOpen() then
            local ids = {}
            for _, r in ipairs(state.postRows) do
                if r.bagCount > 0 then
                    table.insert(ids, r.itemID)
                end
            end
            ah.ResetBackoffAndScan(ids, true, "post")
        end
        ui.RefreshAll()
    end

    function post.EnsureAutoScanOnOpen()
        if ah.IsOpen() and not state.postAutoScanned then
            local busy = state.searchInflight or #(state.searchQueue or {}) > 0
                or state.cancelScanActive
                or (ns.IsMatScanRunning and ns.IsMatScanRunning())
            if not busy then
                state.postAutoScanned = true
                post.ScanAndRefresh()
                return true
            end
        end
        post.RebuildRows()
        if ah.IsOpen() and not state.ownedLoaded then
            ah.QueueOwned("post_open", false, "post")
        end
        return false
    end
end

-- =============================================================================
-- Tab 2 Logic: TRICKLE (Dedicated Auto-Polling Round-Robin Trickle Posting)
-- =============================================================================
do
    function trickle.FormatScanStatus(compact)
        local now = GetTime()
        -- Reserve amber "Throttled" strictly for actual AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED rests
        if state.dropRestUntil and now < state.dropRestUntil then
            local rem = math.max(1, math.ceil(state.dropRestUntil - now))
            return string.format("|cffffb84dThrottled — retrying in %ds|r", rem)
        end
        if state.searchInflight then
            local cur = state.searchInflight
            local done = math.min((state.scanDone or 0) + 1, math.max(1, state.scanTotal or 1))
            local total = math.max(1, state.scanTotal or 1)
            local lbl = (cur.kind == "owned") and "Owned Auctions" or util.GetMatMeta(cur.itemID).name
            return string.format("|cff38bdf8Checking %s (%d/%d)...|r", lbl, done, total)
        end
        if ah.IsOpen() and not ah.IsCancelThrottleReady() then
            return "|cff9ca3afWaiting for AH...|r"
        end
        local lastStr = state.lastScanCompletedAt and ("Last check: " .. util.FormatAge(state.lastScanCompletedAt)) or "Not checked yet"
        if compact then
            if state.lastScanError then
                return "|cffff5555" .. state.lastScanError .. "|r"
            end
            return "|cff9ca3af" .. lastStr .. "|r"
        end
        local db = util.EnsureDB()
        local parts = { lastStr }
        if state.activeTab == "trickle" and db.trickleAutoCheck and ah.IsOpen() then
            local rem = math.max(0, math.ceil((state.trickleNextAt or now) - now))
            table.insert(parts, "Next check in " .. rem .. "s")
        elseif not db.trickleAutoCheck then
            table.insert(parts, "Auto-Check: PAUSED")
        end
        table.insert(parts, "Owned: " .. tostring(#(state.ownedActive or {})) .. " active")
        local out = "|cffcbd5e1" .. table.concat(parts, "  ·  ") .. "|r"
        if state.lastScanError then
            out = out .. "  |cffff5555(" .. state.lastScanError .. ")|r"
        end
        return out
    end

    function trickle.RebuildRows()
        local db = util.EnsureDB()
        local list = ns.PRICE_DISPLAY_LIST or {}
        -- TRICKLE uses its own dedicated Floor & Match Mode settings (completely decoupled from POST).
        local enforceFloor = db.trickleEnforceFloor ~= false
        local trickleFloorPct = db.trickleFloorPct or 100
        local trickleMode = db.trickleMatchMode or "match"
        local rows = {}

        local bagCounts = ah.SnapshotBagCounts()
        for _, m in ipairs(list) do
            local itemID = m.id
            if itemID and not (ns.LESSER_TO_GREATER and ns.LESSER_TO_GREATER[itemID]) then
                local cfg = util.GetItemConfig(itemID)
                if cfg.trickleEnabled then
                    local bagCount = ah.GetBagCountFromSnapshot(bagCounts, itemID)
                    if bagCount > 0 then
                        state.trickleSessionItems[itemID] = true
                        local livePrice, baseline, baselineSrc = 0, 0, "None"
                        if ns.GetMaterialPrice then livePrice = ns.GetMaterialPrice(itemID) or 0 end
                        if ns.GetMaterialBaseline then
                            baseline, baselineSrc = ns.GetMaterialBaseline(itemID)
                            baseline = baseline or 0
                        end
                        local hasBase = (baseline and baseline > 0) and true or false
                        local customMin = (cfg.trickleMinCopper and cfg.trickleMinCopper > 0) and math.floor(cfg.trickleMinCopper) or 0
                        -- Floor precedence: per-item custom Min Price ALWAYS overrides global TRICKLE Floor % (and works with no baseline).
                        local activeFloor, floorSource = nil, "none"
                        if customMin > 0 then
                            activeFloor = customMin
                            floorSource = "custom"
                        elseif enforceFloor and hasBase then
                            activeFloor = math.floor((baseline * (trickleFloorPct / 100)) + 0.5)
                            floorSource = "pct"
                        end
                        local floorCopper = activeFloor or 0
                        local snap = state.market[itemID]
                        local hasLivePrice = (snap and snap.low and snap.low > 0) or (livePrice and livePrice > 0)
                        local held, holdInfo = util.IsHeld(itemID)
                        local dur = util.GetItemDuration(itemID)
                        local unitPrice, compLow = post.ComputeTargetPrice(itemID, baseline, livePrice, trickleMode)
                        local marketRef = compLow or (livePrice and livePrice > 0 and livePrice) or 0
                        local belowFloor = (hasLivePrice and activeFloor ~= nil and marketRef > 0 and marketRef < activeFloor)
                        local atMin = false
                        -- Clamp undercut target so it NEVER drops below activeFloor (holds/matches at Min Price).
                        if activeFloor and not belowFloor and unitPrice > 0 and unitPrice < activeFloor then
                            unitPrice = activeFloor
                            atMin = true
                        elseif activeFloor and not belowFloor and compLow and compLow == activeFloor and trickleMode == "undercut" then
                            atMin = true
                        end
                        local postQty = (bagCount > 0) and math.min(bagCount, cfg.chunkSize) or 0
                        local deposit = ah.CalcDeposit(itemID, dur, math.max(1, postQty > 0 and postQty or cfg.chunkSize))
                        local hasOwn, isUndercut, ownQty, ownLow, isVerifying, checkedCount, ignoredCount, hasOlderUndercut = ah.GetOwnedStatusForItem(itemID, db.trickleCheckLast)
                        local ownLowInt = (ownLow and ownLow > 0) and math.floor(ownLow + 0.5) or nil
                        local compLowInt = (compLow and compLow > 0) and math.floor(compLow + 0.5) or nil
                        if not isVerifying and hasOwn and ownLowInt and compLowInt and ownLowInt > compLowInt then
                            isUndercut = true
                        end
                        local refCheckPrice = compLow or (livePrice and livePrice > 0 and livePrice) or unitPrice or 0
                        local pctOfBaseline = (hasBase and refCheckPrice > 0)
                            and math.floor(((refCheckPrice / baseline) * 100) + 0.5) or nil
                        local belowBaseline = (hasLivePrice and hasBase and refCheckPrice < baseline)
                        local cheaperCount = (isUndercut and ownLow) and ah.GetCheaperCount(itemID, ownLow) or 0
                        local isChecking = state.searchInflight and state.searchInflight.kind == "commodity" and state.searchInflight.itemID == itemID

                        local status, statusColor, canPost = "READY", "|cff4ade80", false
                        if held then
                            status = (type(holdInfo) == "number") and ("HELD " .. util.FormatTimeLeft(holdInfo)) or "HELD"
                            statusColor = "|cff999999"
                        elseif isVerifying then
                            status = "VERIFYING..."
                            statusColor = "|cff38bdf8"
                        elseif not hasLivePrice or unitPrice <= 0 then
                            status = "UNSCANNED"
                            statusColor = "|cff9ca3af"
                        elseif floorSource == "none" and not hasBase and enforceFloor then
                            -- Safe default: block unbaselined items while TRICKLE Floor is ON unless custom Min Price is set
                            status = "NO BASE"
                            statusColor = "|cffffb84d"
                        elseif belowFloor then
                            if floorSource == "custom" then
                                status = "BELOW MIN"
                            else
                                status = pctOfBaseline and ("BELOW (" .. pctOfBaseline .. "%)") or "WAIT HIGH"
                            end
                            statusColor = "|cffff5555"
                        elseif not hasOwn then
                            if atMin then
                                status = "READY (AT MIN)"
                                statusColor = "|cffffd700"
                            elseif not hasBase and floorSource == "none" then
                                status = "READY (NO BASE)"
                                statusColor = "|cffffb84d"
                            else
                                status = "READY"
                                statusColor = "|cff4ade80"
                            end
                            canPost = true
                        elseif isUndercut then
                            if atMin then
                                status = "UNDERCUT -> MIN"
                                statusColor = "|cffff9f43"
                            else
                                status = (cheaperCount > 0) and ("UNDERCUT (" .. util.FormatCount(cheaperCount) .. ")") or "UNDERCUT"
                                statusColor = "|cffff9f43"
                            end
                            canPost = true
                        elseif hasOlderUndercut then
                            status = "OLD UNDERCUT"
                            statusColor = "|cffff9f43"
                        else
                            status = atMin and "WAITING (AT MIN)" or "WAITING"
                            statusColor = "|cff4ade80"
                        end

                        -- Gentle audio cues:
                        -- 1) Transition from BELOW MIN / BELOW FLOOR back to >= activeFloor (price recovery chime)
                        -- 2) Transition into UNDERCUT while >= activeFloor (never during VERIFYING...)
                        local prevBelow = state.lastBelowFloorState[itemID]
                        if not isVerifying and not held and bagCount > 0 and hasLivePrice and activeFloor ~= nil then
                            if prevBelow == true and not belowFloor then
                                util.PlayGentleAlert()
                            end
                            state.lastBelowFloorState[itemID] = belowFloor and true or false
                        elseif activeFloor == nil then
                            state.lastBelowFloorState[itemID] = nil
                        end

                        local prev = state.lastUndercutState[itemID]
                        if not isVerifying and not held and bagCount > 0 then
                            local floorAllows = (activeFloor ~= nil and not belowFloor) or (activeFloor == nil and (not enforceFloor or hasBase))
                            if isUndercut and prev == false and hasLivePrice and floorAllows then
                                util.PlayGentleAlert()
                            end
                            state.lastUndercutState[itemID] = isUndercut and true or false
                        elseif isVerifying then
                            state.lastUndercutState[itemID] = nil
                        end

                        table.insert(rows, {
                            itemID = itemID,
                            name = m.name,
                            color = m.color or "|cffffffff",
                            cfg = cfg,
                            bagCount = bagCount,
                            baseline = baseline,
                            baselineSrc = baselineSrc,
                            hasBase = hasBase,
                            pctOfBaseline = pctOfBaseline,
                            activeFloor = activeFloor,
                            floorSource = floorSource,
                            floorCopper = floorCopper,
                            customMin = customMin,
                            atMin = atMin,
                            trickleFloorPct = trickleFloorPct,
                            belowFloor = belowFloor,
                            belowBaseline = belowBaseline,
                            enforceFloor = enforceFloor,
                            hasLivePrice = hasLivePrice,
                            unitPrice = unitPrice,
                            compLow = compLow,
                            compSeller = (snap and snap.seller) or "?",
                            checkedAt = snap and snap.at or nil,
                            isChecking = isChecking,
                            duration = dur,
                            postQty = postQty,
                            deposit = deposit,
                            held = held,
                            hasOwn = hasOwn,
                            ownQty = ownQty,
                            ownLow = ownLow,
                            checkedCount = checkedCount or 0,
                            ignoredCount = ignoredCount or 0,
                            isUndercut = isUndercut,
                            hasOlderUndercut = hasOlderUndercut and true or false,
                            isVerifying = isVerifying,
                            cheaperCount = cheaperCount,
                            status = status,
                            statusColor = statusColor,
                            canPost = canPost,
                        })
                    end
                end
            end
        end

        state.trickleRows = rows
        return rows
    end

    function trickle.PeekNextRow()
        if state.pendingPost then return nil end
        -- Strict round-robin: least recently posted/skipped eligible item goes first.
        local best, bestScore = nil, nil
        for _, r in ipairs(state.trickleRows) do
            if r.canPost and r.postQty > 0 and not r.held and not r.isVerifying then
                local score = math.max(state.lastPostedAt[r.itemID] or 0, state.skippedTrickle[r.itemID] or 0)
                if not best or score < bestScore then
                    best = r
                    bestScore = score
                end
            end
        end
        return best
    end

    function trickle.SkipCurrent()
        local cur = trickle.PeekNextRow()
        if not cur then return false end
        state.skippedTrickle[cur.itemID] = GetTime()
        ui.RefreshAll()
        return true
    end

    function trickle.ExecuteNext()
        local cur = trickle.PeekNextRow()
        if state.pendingPost and state.pendingPost.needsConfirm then
            return post.ExecuteRowPost(nil)
        end
        if not cur then return false end
        return post.ExecuteRowPost(cur)
    end

    function trickle.CheckNow(resetBackoff)
        trickle.RebuildRows()
        if not ah.IsOpen() or state.activeTab ~= "trickle" then
            ui.RefreshAll()
            return
        end
        local ids = {}
        for _, r in ipairs(state.trickleRows) do
            if not r.held and r.bagCount > 0 then
                table.insert(ids, r.itemID)
            end
        end
        local db = util.EnsureDB()
        state.trickleNextAt = GetTime() + (db.trickleInterval or 15)
        if resetBackoff then
            ah.ResetBackoffAndScan(ids, true, "trickle")
        else
            for _, id in ipairs(ids) do
                ah.QueueSearch(id, "trickle", true, false, "trickle")
            end
            if #ids > 0 then
                ah.QueueOwned("trickle", true, "trickle")
            end
        end
        ui.RefreshAll()
    end

    function trickle.FormatBottomHint()
        local db = util.EnsureDB()
        if not db.trickleAutoCheck then
            return "|cff9ca3afWaiting — Auto-Check is PAUSED.|r"
        end
        local rem = math.max(0, math.ceil((state.trickleNextAt or GetTime()) - GetTime()))
        local undercutCount, olderUndercutCount = 0, 0
        local belowFloorCount, noBaseCount, unscannedCount, verifyingCount, waitingCount, heldCount = 0, 0, 0, 0, 0, 0
        for _, r in ipairs(state.trickleRows or {}) do
            if r.held then
                heldCount = heldCount + 1
            elseif r.isVerifying then
                verifyingCount = verifyingCount + 1
            elseif not r.hasLivePrice or (r.unitPrice or 0) <= 0 then
                unscannedCount = unscannedCount + 1
            elseif r.floorSource == "none" and not r.hasBase and r.enforceFloor then
                noBaseCount = noBaseCount + 1
                if r.isUndercut then undercutCount = undercutCount + 1 end
            elseif r.belowFloor then
                belowFloorCount = belowFloorCount + 1
                if r.isUndercut then undercutCount = undercutCount + 1 end
            elseif r.isUndercut then
                undercutCount = undercutCount + 1
            elseif r.hasOlderUndercut then
                olderUndercutCount = olderUndercutCount + 1
            else
                waitingCount = waitingCount + 1
            end
        end
        if undercutCount > 0 then
            local why = {}
            if belowFloorCount > 0 then table.insert(why, belowFloorCount .. " below floor/min") end
            if noBaseCount > 0 then table.insert(why, noBaseCount .. " no base/min") end
            local tail = (#why > 0) and (" (" .. table.concat(why, ", ") .. ")") or ""
            return string.format("|cffff9f43%d undercut%s — next check in %ds|r", undercutCount, tail, rem)
        end
        if olderUndercutCount > 0 then
            return string.format("|cffff9f43%d older stack(s) undercut (see CANCEL) — next check in %ds|r", olderUndercutCount, rem)
        end
        if belowFloorCount > 0 or noBaseCount > 0 then
            local parts = {}
            if belowFloorCount > 0 then table.insert(parts, belowFloorCount .. " below floor/min") end
            if noBaseCount > 0 then table.insert(parts, noBaseCount .. " no base/min") end
            return string.format("|cffffb84dWaiting (%s) — next check in %ds|r", table.concat(parts, ", "), rem)
        end
        if unscannedCount > 0 then
            return string.format("|cff9ca3af%d unscanned — waiting (next check in %ds)|r", unscannedCount, rem)
        end
        if verifyingCount > 0 then
            return string.format("|cff38bdf8Verifying %d post(s) — next check in %ds|r", verifyingCount, rem)
        end
        if waitingCount > 0 then
            return string.format("|cff4ade80All matched — waiting (next check in %ds)|r", rem)
        end
        if heldCount > 0 then
            return string.format("|cff9ca3afAll items held — next check in %ds|r", rem)
        end
        return string.format("|cff9ca3afWaiting — next check in %ds|r", rem)
    end

    function trickle.StartAutoTimer()
        if state.trickleAutoTimer then return end
        if not (C_Timer and C_Timer.NewTicker) then return end
        local db = util.EnsureDB()
        -- Kick off an immediate read-only check if stale, never checked, or owned not yet loaded
        local age = state.lastScanCompletedAt and (GetTime() - state.lastScanCompletedAt) or 999
        if db.trickleAutoCheck and ah.IsOpen() and (age >= (db.trickleInterval or 15) or not state.ownedLoaded) then
            trickle.CheckNow(false)
        else
            state.trickleNextAt = GetTime() + (db.trickleInterval or 15)
        end
        state.trickleAutoTimer = C_Timer.NewTicker(1.0, function()
            if not ah.IsOpen() or state.activeTab ~= "trickle" or not (state.frame and state.frame:IsShown()) then
                trickle.StopAutoTimer()
                return
            end
            -- Clear stale busy state after 6s fallback
            if state.pendingPost and not state.pendingPost.needsConfirm and GetTime() >= (state.postBusyUntil or 0) then
                state.pendingPost = nil
                state.postBusyUntil = 0
                trickle.RebuildRows()
            end
            -- Expire any justPosted verification after VERIFY_TIMEOUT
            for id, jp in pairs(state.justPosted) do
                if (GetTime() - jp.at) >= A.VERIFY_TIMEOUT then
                    state.justPosted[id] = nil
                    trickle.RebuildRows()
                end
            end
            local curDb = util.EnsureDB()
            if curDb.trickleAutoCheck and GetTime() >= (state.trickleNextAt or 0) then
                if not state.searchInflight and #state.searchQueue == 0 and not (ns.IsMatScanRunning and ns.IsMatScanRunning()) then
                    trickle.CheckNow(false)
                else
                    -- Retry soon instead of skipping an entire interval
                    state.trickleNextAt = GetTime() + 2
                end
            end
            ui.RefreshStatusOnly()
        end)
    end

    function trickle.StopAutoTimer()
        if state.trickleAutoTimer then
            state.trickleAutoTimer:Cancel()
            state.trickleAutoTimer = nil
        end
        state.trickleNextAt = nil
    end
end

-- =============================================================================
-- Tab 2 Logic: CANCEL (Fast Cancel Queue + All Auctions Sub-View)
-- =============================================================================
do
    function cancel.SetTempStatus(msg, durationSec)
        state.cancelStatusMsg = msg
        state.cancelStatusUntil = GetTime() + (durationSec or 2.5)
    end

    function cancel.CancelSettleTimer()
        if state.cancelSettleTimer then
            state.cancelSettleTimer:Cancel()
            state.cancelSettleTimer = nil
        end
    end

    function cancel.ScheduleSettleRefresh()
        if not ah.IsOpen() then return end
        cancel.CancelSettleTimer()
        if C_Timer and C_Timer.NewTimer then
            state.cancelSettleTimer = C_Timer.NewTimer(A.CANCEL_SETTLE_DELAY_SEC, function()
                state.cancelSettleTimer = nil
                if ah.IsOpen() and not state.cancelScanActive then
                    ah.QueueOwned("cancel_settle", false, "cancel")
                end
            end)
        elseif not state.cancelScanActive then
            ah.QueueOwned("cancel_settle", false, "cancel")
        end
    end

    function cancel.StartScan()
        if not ah.IsOpen() then
            util.Print("Open the Auction House before scanning cancels.")
            return
        end
        -- Reset stale backoff/pauses and purge any leftover TRICKLE reads
        cancel.CancelSettleTimer()
        if state.ownedFullTimer then
            state.ownedFullTimer:Cancel()
            state.ownedFullTimer = nil
        end
        state.dropRestUntil = 0
        state.postReadPauseUntil = 0
        state.stuckWait = A.STUCK_FIRST
        state.notReadySince = nil
        state.throttleRetryAt = nil
        state.lastScanError = nil
        ah.PurgeSource("trickle")
        ah.ClearSearchQueue()

        state.cancelScanPending = {}
        state.cancelScanTotal = 0
        state.cancelScanDone = 0
        state.cancelScanActive = true
        state.cancelScanPhase = "owned"
        ah.QueueOwned("cancel", true, "cancel")
        ui.RefreshAll()
    end

    function cancel.QueueOwnedRefreshes()
        if state.ownedFullTimer then
            state.ownedFullTimer:Cancel()
            state.ownedFullTimer = nil
        end
        state.cancelScanPending = {}
        state.cancelScanTotal = 0
        state.cancelScanDone = 0
        state.cancelScanPhase = "items"
        local seen = {}
        for _, r in ipairs(state.ownedActive) do
            if r.tracked and r.itemID and not seen[r.itemID] then
                seen[r.itemID] = true
                state.cancelScanPending[r.itemID] = true
                state.cancelScanTotal = state.cancelScanTotal + 1
                ah.QueueSearch(r.itemID, "cancel", true, true, "cancel")
            end
        end
        if state.cancelScanTotal == 0 then
            state.cancelScanActive = false
            state.cancelScanPhase = nil
            state.cancelScanCompletedAt = GetTime()
            cancel.RebuildQueue()
        else
            ui.RefreshAll()
        end
    end

    function cancel.RebuildQueue()
        local db = util.EnsureDB()
        local scope = db.cancelScope or "undercut"
        local filter = db.cancelFilter or "all"
        local queue = {}
        local filteredOut = 0
        -- Check EVERY active owned listing individually (never limited by db.trickleCheckLast).
        local bagCounts = (filter == "depleted") and ah.SnapshotBagCounts() or nil
        for _, r in ipairs(state.ownedActive) do
            if r.tracked and r.itemID and r.unit then
                local bagCount = bagCounts and ah.GetBagCountFromSnapshot(bagCounts, r.itemID) or 0
                local passFilter = (filter == "all") or (bagCount == 0)
                if not passFilter then
                    filteredOut = filteredOut + 1
                else
                    local snap = state.market[r.itemID]
                    local low = snap and snap.low or nil
                    local seller = (snap and snap.seller) or "?"
                    local isUndercut = (low ~= nil and low < r.unit)
                    local cheaper = isUndercut and ah.GetCheaperCount(r.itemID, r.unit) or 0
                    local include = (scope == "all") or isUndercut
                    if include then
                        local meta = util.GetMatMeta(r.itemID)
                        table.insert(queue, {
                            auctionID = r.auctionID,
                            itemID = r.itemID,
                            name = meta.name,
                            color = meta.color or "|cffffffff",
                            link = r.link,
                            qty = r.quantity,
                            unit = r.unit,
                            timeLeftSeconds = r.timeLeftSeconds,
                            timeLeft = r.timeLeft,
                            compLow = low,
                            seller = isUndercut and seller or (low and seller or "?"),
                            cheaperCount = cheaper,
                            isUndercut = isUndercut,
                            state = "pending", -- "pending" | "canceling" | "canceled" | "skipped" | "sold"
                            info = isUndercut and "You've been undercut." or "Queued (cancel all).",
                        })
                    end
                end
            end
        end
        state.cancelScanFilteredOut = filteredOut
        -- Sort undercut first, then by item name, then highest price first
        table.sort(queue, function(a, b)
            if a.isUndercut ~= b.isUndercut then return a.isUndercut end
            if a.name ~= b.name then return a.name < b.name end
            return (a.unit or 0) > (b.unit or 0)
        end)
        state.cancelQueue = queue
        state.cancelPointer = 1
        state.cancelTotalInitial = #queue
        state.cancelDoneCount = 0
        ui.RefreshAll()
    end

    function cancel.CurrentRow()
        local q = state.cancelQueue
        local idx = state.cancelPointer or 1
        while idx <= #q do
            local r = q[idx]
            if r.state == "pending" then
                state.cancelPointer = idx
                return r, idx
            end
            idx = idx + 1
        end
        state.cancelPointer = #q + 1
        return nil, nil
    end

    function cancel.SkipCurrent()
        local r = cancel.CurrentRow()
        if not r then return false end
        r.state = "skipped"
        r.info = "Skipped."
        state.cancelDoneCount = state.cancelDoneCount + 1
        state.cancelPointer = state.cancelPointer + 1
        cancel.CurrentRow()
        ui.RefreshAll()
        return true
    end

    function cancel.ExecuteCancel(targetRow, advanceQueue)
        -- Hardware event ONLY (called from Cancel button, Cancel Selected, or Scroll-to-Act).
        if not ah.IsOpen() then
            util.Print("Open the Auction House before canceling.")
            return false
        end
        local row = targetRow
        if not row then
            row = cancel.CurrentRow()
        end
        if not row or not row.auctionID then
            return false
        end
        local api = ah.API()
        if not (api and api.CancelAuction) then
            util.Print("C_AuctionHouse.CancelAuction unavailable.")
            return false
        end
        local still, why = ah.StillListed(row.auctionID)
        if not still then
            row.state = (why == "sold") and "sold" or "canceled"
            row.info = (why == "sold") and "Already sold." or "Already gone."
            if advanceQueue ~= false then
                state.cancelDoneCount = state.cancelDoneCount + 1
                state.cancelPointer = state.cancelPointer + 1
                cancel.CurrentRow()
            end
            ah.QueueOwned("cancel_refresh", true, "cancel")
            ui.RefreshAll()
            return false
        end
        if api.CanCancelAuction then
            local okC, can = pcall(api.CanCancelAuction, row.auctionID)
            if okC and not can then
                cancel.SetTempStatus("Cannot cancel yet — click again", 2.0)
                ui.RefreshAll()
                return false
            end
        end
        -- Throttle gate: never advance past an unsent cancel
        if not ah.IsCancelThrottleReady() then
            cancel.SetTempStatus("Syncing AH — scroll/click again", 1.5)
            ui.RefreshAll()
            return false
        end

        state.lastCancelSent = GetTime()
        local ok = pcall(api.CancelAuction, row.auctionID)
        if not ok then
            cancel.SetTempStatus("Cancel failed — try again", 2.0)
            ui.RefreshAll()
            return false
        end

        -- Clear any prior lock-wait notice immediately on a successful send
        state.cancelStatusMsg = nil
        state.cancelStatusUntil = 0

        state.sessionCancels = (state.sessionCancels or 0) + 1
        row.state = "canceling"
        row.info = row.isUndercut and "Canceling auction you've undercut." or "Canceling..."
        table.insert(state.inflightCancels, {
            auctionID = row.auctionID,
            itemID = row.itemID,
            row = row,
            at = GetTime(),
        })
        if advanceQueue ~= false then
            state.cancelDoneCount = state.cancelDoneCount + 1
            state.cancelPointer = state.cancelPointer + 1
            cancel.CurrentRow()
        end
        ui.RefreshAll()
        return true
    end
end

-- =============================================================================
-- UI Construction (SalvagerTrackerAuctionFrame + AH-edge launcher button)
-- =============================================================================
do
    local FRAME_W, FRAME_H = 872, 542
    local POST_ROW_H = 32
    local POST_VISIBLE = 11
    local LOG_ROW_H = 22
    local LOG_VISIBLE = 12
    local ALL_ROW_H = 22
    local ALL_VISIBLE = 13

    local function MakeDarkBackdrop(frame, bgR, bgG, bgB, bgA, brR, brG, brB, brA)
        if frame and frame.SetBackdrop then
            frame:SetBackdrop({
                bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 12,
                insets = { left = 3, right = 3, top = 3, bottom = 3 },
            })
            frame:SetBackdropColor(bgR or 0.06, bgG or 0.08, bgB or 0.10, bgA or 0.96)
            frame:SetBackdropBorderColor(brR or 0.18, brG or 0.62, brB or 0.66, brA or 0.85)
        end
    end

    local function CreateBackdropFrame(frameType, name, parent)
        if BackdropTemplateMixin then
            return CreateFrame(frameType, name, parent, "BackdropTemplate")
        end
        return CreateFrame(frameType, name, parent)
    end

    local function UpdateScrollOverride()
        local f = state.frame
        if not f then return end
        local scrollBtn = ui.scrollBtn
        local bindOwner = ui.bindOwner
        if not (scrollBtn and bindOwner) then return end

        local wantTab = (state.activeTab == "post" and state.postScrollOn)
            or (state.activeTab == "trickle" and state.trickleScrollOn)
            or (state.activeTab == "cancel" and state.cancelSubTab == "log" and state.cancelScrollOn)

        local overExcluded = false
        if ui.excludedWidgets then
            for _, w in ipairs(ui.excludedWidgets) do
                if w and w:IsShown() and w:IsMouseOver() then
                    overExcluded = true
                    break
                end
            end
        end
        -- Also exclude focused/hovered editboxes and Max buttons on POST and TRICKLE rows
        if not overExcluded and ui.postRowFrames then
            for _, rf in ipairs(ui.postRowFrames) do
                if rf:IsShown() then
                    if rf.qtyBox and rf.qtyBox:IsShown() and (rf.qtyBox:IsMouseOver() or rf.qtyBox:HasFocus()) then
                        overExcluded = true
                        break
                    end
                    if rf.maxBtn and rf.maxBtn:IsShown() and rf.maxBtn:IsMouseOver() then
                        overExcluded = true
                        break
                    end
                end
            end
        end
        if not overExcluded and ui.trickleRowFrames then
            for _, rf in ipairs(ui.trickleRowFrames) do
                if rf:IsShown() then
                    if rf.qtyBox and rf.qtyBox:IsShown() and (rf.qtyBox:IsMouseOver() or rf.qtyBox:HasFocus()) then
                        overExcluded = true
                        break
                    end
                    if rf.minBox and rf.minBox:IsShown() and (rf.minBox:IsMouseOver() or rf.minBox:HasFocus()) then
                        overExcluded = true
                        break
                    end
                end
            end
        end

        local want = wantTab
            and f:IsShown()
            and f:IsMouseOver()
            and not overExcluded
            and ah.IsOpen()
            and not util.InCombat()

        if want then
            if not state.overrideActive and SetOverrideBindingClick then
                SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELUP", "SalvagerTrackerAuctionScrollBtn")
                SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELDOWN", "SalvagerTrackerAuctionScrollBtn")
                state.overrideActive = true
            end
        else
            ui.ClearScrollOverride()
        end
    end

    function ui.ClearScrollOverride()
        if state.overrideActive and ui.bindOwner and not util.InCombat() then
            if ClearOverrideBindings then
                ClearOverrideBindings(ui.bindOwner)
            end
            state.overrideActive = false
        end
    end
    ui.UpdateScrollOverride = UpdateScrollOverride

    function ui.SetTab(tab)
        if tab ~= "post" and tab ~= "trickle" and tab ~= "cancel" and tab ~= "myauctions" then return end
        if tab ~= "trickle" then
            trickle.StopAutoTimer()
            ah.PurgeSource("trickle")
            ui.ClearScrollOverride()
        else
            ui.ClearScrollOverride()
        end
        if tab == "myauctions" then
            state.activeTab = "cancel"
            state.cancelSubTab = "all"
            if ah.IsOpen() and not state.ownedLoaded then
                ah.QueueOwned("myauctions_open", true, "cancel")
            end
        elseif tab == "cancel" then
            state.activeTab = "cancel"
            state.cancelSubTab = "log"
            if ah.IsOpen() and not state.cancelScanActive then
                cancel.StartScan()
                return
            end
        else
            state.activeTab = tab
            if tab == "post" then
                if post.EnsureAutoScanOnOpen() then
                    state.dirtyTabs.post = false
                    return
                end
                state.dirtyTabs.post = false
            elseif tab == "trickle" then
                state.dirtyTabs.trickle = false
                trickle.RebuildRows()
                if ah.IsOpen() and state.frame and state.frame:IsShown() then
                    trickle.StartAutoTimer()
                end
            end
        end
        ui.RefreshAll()
    end

    function ui.BuildFrame()
        if state.frame then return state.frame end

        local f = CreateBackdropFrame("Frame", "SalvagerTrackerAuctionFrame", UIParent)
        f:SetSize(FRAME_W, FRAME_H)
        f:SetPoint("CENTER", 0, 20)
        f:SetFrameStrata("HIGH")
        f:SetClampedToScreen(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", function(self) self:StartMoving() end)
        f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
        MakeDarkBackdrop(f, 0.05, 0.07, 0.09, 0.96, 0.18, 0.62, 0.66, 0.9)
        f:Hide()
        state.frame = f
        table.insert(UISpecialFrames, "SalvagerTrackerAuctionFrame")

        -- Header
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", 14, -11)
        title:SetText("|cff2dd4bfDE Suite Auctioning|r")

        local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", -4, -4)
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        -- Main tabs (strictly separated POST | TRICKLE | CANCEL | My Auctions)
        local tabPost = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        tabPost:SetSize(88, 24)
        tabPost:SetPoint("TOPLEFT", 215, -9)
        tabPost:SetText("POST")
        tabPost:SetScript("OnClick", function() ui.SetTab("post") end)

        local tabTrickle = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        tabTrickle:SetSize(88, 24)
        tabTrickle:SetPoint("LEFT", tabPost, "RIGHT", 6, 0)
        tabTrickle:SetText("TRICKLE")
        tabTrickle:SetScript("OnClick", function() ui.SetTab("trickle") end)

        local tabCancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        tabCancel:SetSize(88, 24)
        tabCancel:SetPoint("LEFT", tabTrickle, "RIGHT", 6, 0)
        tabCancel:SetText("CANCEL")
        tabCancel:SetScript("OnClick", function() ui.SetTab("cancel") end)

        local tabMyAuctions = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        tabMyAuctions:SetSize(108, 24)
        tabMyAuctions:SetPoint("LEFT", tabCancel, "RIGHT", 6, 0)
        tabMyAuctions:SetText("My Auctions")
        tabMyAuctions:SetScript("OnClick", function() ui.SetTab("myauctions") end)

        local autoOpenCheck = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
        autoOpenCheck:SetSize(22, 22)
        autoOpenCheck:SetPoint("RIGHT", closeBtn, "LEFT", -68, 0)
        autoOpenCheck:SetChecked(util.EnsureDB().autoOpenOnAH and true or false)
        autoOpenCheck:SetScript("OnClick", function(self)
            util.EnsureDB().autoOpenOnAH = self:GetChecked() and true or false
        end)
        autoOpenCheck:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:SetText("Auto-Open on AH", 1, 1, 1)
            GameTooltip:AddLine("Automatically open DE Suite Auctioning when the Auction House opens (out of combat).", 0.85, 0.85, 0.85, true)
            GameTooltip:Show()
        end)
        autoOpenCheck:SetScript("OnLeave", function() GameTooltip:Hide() end)
        local autoOpenLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        autoOpenLbl:SetPoint("LEFT", autoOpenCheck, "RIGHT", 2, 0)
        autoOpenLbl:SetText("Auto-Open")

        ui.tabPost = tabPost
        ui.tabTrickle = tabTrickle
        ui.tabCancel = tabCancel
        ui.tabMyAuctions = tabMyAuctions
        ui.autoOpenCheck = autoOpenCheck
        ui.excludedWidgets = { closeBtn, tabPost, tabTrickle, tabCancel, tabMyAuctions, autoOpenCheck }

        -- Scroll-to-Act invisible click target & override owner
        local scrollBtn = CreateFrame("Button", "SalvagerTrackerAuctionScrollBtn", f)
        scrollBtn:SetSize(1, 1)
        scrollBtn:SetPoint("BOTTOMLEFT", 0, 0)
        scrollBtn:EnableMouse(false)
        scrollBtn:RegisterForClicks("AnyDown")
        scrollBtn:SetScript("OnClick", function()
            if not f:IsShown() or not ah.IsOpen() or util.InCombat() then return end
            if state.activeTab == "post" and state.postScrollOn then
                if post.IsScanBusy() then return end
                post.ExecuteRowPost(nil)
            elseif state.activeTab == "trickle" and state.trickleScrollOn then
                trickle.ExecuteNext()
            elseif state.activeTab == "cancel" and state.cancelSubTab == "log" and state.cancelScrollOn then
                cancel.ExecuteCancel(nil, true)
            end
        end)
        ui.scrollBtn = scrollBtn
        ui.bindOwner = CreateFrame("Frame", "SalvagerTrackerAuctionBindOwner", UIParent)

        f:SetScript("OnShow", function()
            state.hoverAccum = 0
            local db = util.EnsureDB()
            state.trickleScrollOn = db.trickleScroll ~= false
            if ui.autoOpenCheck then
                ui.autoOpenCheck:SetChecked(db.autoOpenOnAH and true or false)
            end
            post.ResetAutoHold()
            if state.activeTab == "trickle" then
                state.dirtyTabs.trickle = false
                trickle.RebuildRows()
                if ah.IsOpen() then
                    trickle.StartAutoTimer()
                end
            elseif state.activeTab == "post" then
                if post.EnsureAutoScanOnOpen() then
                    state.dirtyTabs.post = false
                    return
                end
                state.dirtyTabs.post = false
            elseif state.activeTab == "cancel" and state.dirtyTabs.cancel then
                state.dirtyTabs.cancel = false
            end
            ui.RefreshAll()
        end)
        f:SetScript("OnHide", function()
            trickle.StopAutoTimer()
            ah.PurgeSource("trickle")
            ui.ClearScrollOverride()
        end)
        f:SetScript("OnUpdate", function(_, elapsed)
            state.hoverAccum = state.hoverAccum + elapsed
            if state.hoverAccum >= 0.12 then
                state.hoverAccum = 0
                UpdateScrollOverride()
            end
        end)

        -- =====================================================================
        -- TAB 1: POST (Pure Trickle Posting)
        -- =====================================================================
        local postPanel = CreateFrame("Frame", nil, f)
        postPanel:SetPoint("TOPLEFT", 10, -40)
        postPanel:SetPoint("BOTTOMRIGHT", -10, 10)
        ui.postPanel = postPanel

        local scanBtn = CreateFrame("Button", nil, postPanel, "UIPanelButtonTemplate")
        scanBtn:SetSize(98, 24)
        scanBtn:SetPoint("TOPLEFT", 2, -2)
        scanBtn:SetText("Scan / Refresh")
        scanBtn:SetScript("OnClick", function() post.ScanAndRefresh() end)

        -- Duration buttons (2h / 8h / 24h)
        local durBtns = {}
        local prevAnchor = scanBtn
        for d = 1, 3 do
            local b = CreateFrame("Button", nil, postPanel, "UIPanelButtonTemplate")
            b:SetSize(34, 24)
            b:SetPoint("LEFT", prevAnchor, "RIGHT", (d == 1) and 8 or 2, 0)
            b:SetText(A.DURATION_LABELS[d])
            b:SetScript("OnClick", function()
                util.EnsureDB().defaultDuration = d
                wipe(state.depositCache)
                post.RebuildRows()
                ui.RefreshAll()
            end)
            durBtns[d] = b
            prevAnchor = b
        end
        ui.durBtns = durBtns

        local matchModeBtn = CreateFrame("Button", nil, postPanel, "UIPanelButtonTemplate")
        matchModeBtn:SetSize(106, 24)
        matchModeBtn:SetPoint("LEFT", prevAnchor, "RIGHT", 6, 0)
        matchModeBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            db.matchMode = (db.matchMode == "match") and "undercut" or "match"
            post.RebuildRows()
            ui.RefreshAll()
        end)
        ui.matchModeBtn = matchModeBtn

        local floorBtn = CreateFrame("Button", nil, postPanel, "UIPanelButtonTemplate")
        floorBtn:SetSize(84, 24)
        floorBtn:SetPoint("LEFT", matchModeBtn, "RIGHT", 6, 0)
        floorBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            db.enforceFloor = not (db.enforceFloor ~= false)
            post.RebuildRows()
            ui.RefreshAll()
        end)
        floorBtn:SetScript("OnEnter", function(self)
            local db = util.EnsureDB()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Baseline Floor Toggle", 1, 1, 1)
            GameTooltip:AddLine("ON: Blocks posting when lowest price is below " .. (db.defaultFloorPct or 100) .. "% of baseline.", 0.85, 0.85, 0.85, true)
            GameTooltip:AddLine("OFF: Shows < baseline warning while allowing POST, TRICKLE, and POST NEXT.", 1, 0.8, 0.35, true)
            GameTooltip:Show()
        end)
        floorBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        ui.floorBtn = floorBtn

        local postScrollBtn = CreateFrame("Button", nil, postPanel, "UIPanelButtonTemplate")
        postScrollBtn:SetSize(84, 24)
        postScrollBtn:SetPoint("LEFT", floorBtn, "RIGHT", 6, 0)
        postScrollBtn:SetScript("OnClick", function()
            state.postScrollOn = not state.postScrollOn
            UpdateScrollOverride()
            ui.RefreshAll()
        end)
        ui.postScrollBtn = postScrollBtn

        table.insert(ui.excludedWidgets, scanBtn)
        table.insert(ui.excludedWidgets, matchModeBtn)
        table.insert(ui.excludedWidgets, floorBtn)
        table.insert(ui.excludedWidgets, postScrollBtn)
        for d = 1, 3 do
            table.insert(ui.excludedWidgets, durBtns[d])
        end

        -- Line 1: ForeverForge-style value summary strip (BAGS + LISTED after 5% AH cut)
        local valueStrip = CreateBackdropFrame("Frame", nil, postPanel)
        valueStrip:SetPoint("TOPLEFT", 0, -30)
        valueStrip:SetPoint("TOPRIGHT", 0, -30)
        valueStrip:SetHeight(20)
        valueStrip:EnableMouse(true)
        MakeDarkBackdrop(valueStrip, 0.06, 0.11, 0.14, 0.92, 0.16, 0.48, 0.56, 0.78)
        valueStrip:SetScript("OnEnter", function(self)
            local sum = state.postSummary or {}
            local owned = ah.GetOwnedValueSummary()
            local bagGross = sum.bagAllGross or 0
            local bagNet = sum.bagAllNet or 0
            local bagCut = math.max(0, bagGross - bagNet)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:SetText("DE Value Breakdown (After 5% AH Cut)", 0.18, 0.83, 0.75)

            GameTooltip:AddLine("In Bags (full bagCount, after 5% cut)", 0.9, 0.95, 1.0)
            GameTooltip:AddDoubleLine("  Gross:", util.FormatMoneyPlain(bagGross), 0.75, 0.8, 0.85, 1, 1, 1)
            GameTooltip:AddDoubleLine("  5% AH Cut:", "-" .. util.FormatMoneyPlain(bagCut), 0.75, 0.8, 0.85, 1, 0.55, 0.55)
            GameTooltip:AddDoubleLine("  Net:", util.FormatMoneyPlain(bagNet), 0.75, 0.8, 0.85, 0.18, 0.83, 0.75)
            GameTooltip:AddDoubleLine(
                string.format("  Ready to Post (%d):", sum.readyCount or 0),
                util.FormatMoneyPlain(sum.estNet or 0),
                0.75, 0.8, 0.85, 0.30, 0.87, 0.50
            )
            if (sum.heldCount or 0) > 0 then
                GameTooltip:AddDoubleLine(
                    string.format("  Held / Auto-Held (%d):", sum.heldCount),
                    util.FormatMoneyPlain(sum.heldNet or 0),
                    0.75, 0.8, 0.85, 1.0, 0.72, 0.30
                )
            end
            if (sum.blockedCount or 0) > 0 then
                GameTooltip:AddDoubleLine(
                    string.format("  Below Floor / Blocked (%d):", sum.blockedCount),
                    util.FormatMoneyPlain(sum.blockedNet or 0),
                    0.75, 0.8, 0.85, 1.0, 0.35, 0.35
                )
            end
            if (sum.unscannedCount or 0) > 0 then
                GameTooltip:AddDoubleLine("  Unscanned:", tostring(sum.unscannedCount), 0.75, 0.8, 0.85, 0.65, 0.70, 0.76)
            end
            GameTooltip:AddLine("Tracked DE mats only (lesser essences excluded).", 0.55, 0.60, 0.68, true)

            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Already Posted (Active Listings)", 0.9, 0.95, 1.0)
            if owned.loaded then
                local actCut = math.max(0, owned.activeGross - owned.activeNet)
                GameTooltip:AddDoubleLine("  Active Listings:", tostring(owned.activeCount), 0.75, 0.8, 0.85, 1, 1, 1)
                GameTooltip:AddDoubleLine("  Gross:", util.FormatMoneyPlain(owned.activeGross), 0.75, 0.8, 0.85, 1, 1, 1)
                GameTooltip:AddDoubleLine("  5% AH Cut:", "-" .. util.FormatMoneyPlain(actCut), 0.75, 0.8, 0.85, 1, 0.55, 0.55)
                GameTooltip:AddDoubleLine("  Net:", util.FormatMoneyPlain(owned.activeNet), 0.75, 0.8, 0.85, 0.22, 0.74, 0.97)
                if owned.otherCount > 0 then
                    GameTooltip:AddDoubleLine(
                        string.format("    Tracked DE Mats (%d):", owned.deCount),
                        util.FormatMoneyPlain(owned.deNet),
                        0.68, 0.74, 0.82, 0.18, 0.83, 0.75
                    )
                    GameTooltip:AddDoubleLine(
                        string.format("    Other Items (%d):", owned.otherCount),
                        util.FormatMoneyPlain(owned.otherNet),
                        0.68, 0.74, 0.82, 0.82, 0.86, 0.92
                    )
                end
                if owned.unpricedCount > 0 then
                    GameTooltip:AddDoubleLine("    Unpriced:", tostring(owned.unpricedCount), 0.68, 0.74, 0.82, 0.65, 0.70, 0.76)
                end
                if owned.soldCount > 0 then
                    GameTooltip:AddDoubleLine(
                        string.format("  Sold (Pending Mail, %d):", owned.soldCount),
                        util.FormatMoneyPlain(owned.soldNet),
                        0.75, 0.8, 0.85, 0.30, 0.87, 0.50
                    )
                end

                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine(
                    "Combined Total (Bags + Listed, net):",
                    "~" .. util.FormatMoneyPlain(bagNet + owned.activeNet),
                    0.95, 0.95, 1.0, 1.0, 0.84, 0.20
                )
            else
                GameTooltip:AddLine("Open POST at AH or click Scan / Refresh to load active listings.", 0.65, 0.70, 0.76, true)
            end
            GameTooltip:Show()
        end)
        valueStrip:SetScript("OnLeave", function() GameTooltip:Hide() end)
        table.insert(ui.excludedWidgets, valueStrip)
        ui.postValueStrip = valueStrip

        local valueFS = valueStrip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        valueFS:SetPoint("LEFT", 8, 0)
        valueFS:SetPoint("RIGHT", -8, 0)
        valueFS:SetJustifyH("LEFT")
        valueFS:SetWordWrap(false)
        ui.postValueFS = valueFS

        -- Line 2: Operational summary bar
        local summaryFS = postPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        summaryFS:SetPoint("TOPLEFT", 4, -53)
        summaryFS:SetPoint("TOPRIGHT", -4, -53)
        summaryFS:SetJustifyH("LEFT")
        summaryFS:SetWordWrap(false)
        ui.postSummaryFS = summaryFS

        -- Column Headers
        local pHead = CreateBackdropFrame("Frame", nil, postPanel)
        pHead:SetPoint("TOPLEFT", 0, -69)
        pHead:SetPoint("TOPRIGHT", 0, -69)
        pHead:SetHeight(20)
        MakeDarkBackdrop(pHead, 0.09, 0.13, 0.16, 0.95, 0.18, 0.45, 0.50, 0.8)

        local function AddColHeader(parent, x, w, text, align)
            local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            fs:SetPoint("LEFT", x, 0)
            fs:SetWidth(w)
            fs:SetJustifyH(align or "LEFT")
            fs:SetWordWrap(false)
            fs:SetText(text)
            return fs
        end
        AddColHeader(pHead, 8, 170, "Item / Bags")
        AddColHeader(pHead, 182, 42, "Hold", "CENTER")
        AddColHeader(pHead, 228, 46, "Trickle", "CENTER")
        AddColHeader(pHead, 278, 74, "Qty", "CENTER")
        AddColHeader(pHead, 356, 56, "Mode", "CENTER")
        AddColHeader(pHead, 416, 92, "Price Each", "RIGHT")
        AddColHeader(pHead, 514, 90, "Baseline", "RIGHT")
        AddColHeader(pHead, 610, 86, "Deposit", "RIGHT")
        AddColHeader(pHead, 702, 96, "Status", "LEFT")
        AddColHeader(pHead, 802, 46, "", "CENTER")

        -- Post rows container
        local postList = CreateFrame("Frame", nil, postPanel)
        postList:SetPoint("TOPLEFT", 0, -91)
        postList:SetPoint("TOPRIGHT", 0, -91)
        postList:SetHeight(POST_ROW_H * POST_VISIBLE)
        ui.postRowFrames = {}

        for i = 1, POST_VISIBLE do
            local rf = CreateBackdropFrame("Button", nil, postList)
            rf:SetHeight(POST_ROW_H)
            rf:SetPoint("TOPLEFT", 0, -(i - 1) * POST_ROW_H)
            rf:SetPoint("TOPRIGHT", 0, -(i - 1) * POST_ROW_H)
            MakeDarkBackdrop(rf, (i % 2 == 0) and 0.08 or 0.06, 0.10, 0.13, 0.85, 0.12, 0.20, 0.24, 0.5)
            rf:Hide()

            rf.icon = rf:CreateTexture(nil, "ARTWORK")
            rf.icon:SetSize(22, 22)
            rf.icon:SetPoint("LEFT", 6, 0)

            rf.name = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.name:SetPoint("TOPLEFT", 32, -4)
            rf.name:SetWidth(146)
            rf.name:SetHeight(12)
            rf.name:SetJustifyH("LEFT")
            rf.name:SetWordWrap(false)

            rf.sub = rf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            rf.sub:SetPoint("BOTTOMLEFT", 32, 4)
            rf.sub:SetWidth(146)
            rf.sub:SetHeight(11)
            rf.sub:SetJustifyH("LEFT")
            rf.sub:SetWordWrap(false)

            rf.holdBtn = CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
            rf.holdBtn:SetSize(42, 20)
            rf.holdBtn:SetPoint("LEFT", 182, 0)
            rf.holdBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            rf.holdBtn:SetScript("OnClick", function(_, btn)
                if not rf.row then return end
                local itemID = rf.row.itemID
                local cfg = util.GetItemConfig(itemID)
                local now = time()
                local hasTimedHold = (cfg.holdUntil or 0) > now
                if btn == "RightButton" or IsShiftKeyDown() then
                    state.postAutoHeld[itemID] = nil
                    cfg.hold = false
                    if hasTimedHold then
                        cfg.holdUntil = 0
                        state.postManualUnhold[itemID] = true
                    else
                        cfg.holdUntil = now + 24 * 3600
                        state.postManualUnhold[itemID] = nil
                    end
                elseif rf.row.autoHeld and not rf.row.manualHeld then
                    state.postAutoHeld[itemID] = nil
                    state.postManualUnhold[itemID] = true
                elseif cfg.hold or hasTimedHold then
                    state.postAutoHeld[itemID] = nil
                    cfg.hold = false
                    cfg.holdUntil = 0
                    state.postManualUnhold[itemID] = true
                else
                    state.postAutoHeld[itemID] = nil
                    cfg.hold = true
                    cfg.holdUntil = 0
                    state.postManualUnhold[itemID] = nil
                end
                post.RebuildRows()
                ui.RefreshAll()
            end)
            rf.holdBtn:SetScript("OnEnter", function(self)
                if not rf.row then return end
                local cfg = util.GetItemConfig(rf.row.itemID)
                local hasTimedHold = (cfg.holdUntil or 0) > time()
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                if rf.row.autoHeld and not rf.row.manualHeld then
                    local pct = util.EnsureDB().postAutoHoldPct or 90
                    GameTooltip:SetText("Auto-Held (This Visit)", 1, 0.78, 0.28)
                    GameTooltip:AddLine(string.format("Auto-held: price is <= %d%% of baseline (%d%%+ below). Left-click HELD to unhold for this visit. Right/Shift-click for 24h timed hold (also pauses TRICKLE).", pct, 100 - pct), 0.9, 0.9, 0.9, true)
                elseif rf.row.manualHeld then
                    if hasTimedHold then
                        GameTooltip:SetText("Timed Hold (" .. util.FormatTimeLeft(cfg.holdUntil - time()) .. ")", 1, 1, 1)
                        GameTooltip:AddLine("Left-click or Right/Shift-click to clear this 24h hold (also pauses TRICKLE).", 0.85, 0.85, 0.85, true)
                    else
                        GameTooltip:SetText("Manually Held", 1, 1, 1)
                        GameTooltip:AddLine("Left-click to unhold. Right/Shift-click to switch to a 24h timed hold (also pauses TRICKLE).", 0.85, 0.85, 0.85, true)
                    end
                else
                    GameTooltip:SetText("Hold Item", 1, 1, 1)
                    GameTooltip:AddLine("Left-click: manual hold. Right/Shift-click: 24h timed hold (also pauses TRICKLE).", 0.85, 0.85, 0.85, true)
                end
                GameTooltip:Show()
            end)
            rf.holdBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

            rf.trickleBtn = CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
            rf.trickleBtn:SetSize(46, 20)
            rf.trickleBtn:SetPoint("LEFT", 228, 0)
            rf.trickleBtn:SetScript("OnClick", function()
                if not rf.row then return end
                local cfg = util.GetItemConfig(rf.row.itemID)
                cfg.trickleEnabled = not cfg.trickleEnabled
                post.RebuildRows()
                ui.RefreshAll()
            end)

            -- POST Qty is decoupled from TRICKLE chunkSize (defaults to full bagCount)
            rf.qtyBox = CreateFrame("EditBox", nil, rf, "InputBoxTemplate")
            rf.qtyBox:SetSize(38, 18)
            rf.qtyBox:SetPoint("LEFT", 280, 0)
            rf.qtyBox:SetAutoFocus(false)
            rf.qtyBox:SetNumeric(true)
            rf.qtyBox:SetMaxLetters(5)
            rf.qtyBox:SetJustifyH("CENTER")
            local function CommitPostQty(box)
                if not rf.row then return end
                local itemID = rf.row.itemID
                local raw = tonumber(box:GetText())
                local prevOv = state.postQtyOverride[itemID]
                local newOv = nil
                if raw and raw >= 1 and raw < rf.row.bagCount then
                    newOv = math.floor(raw)
                end
                state.postQtyOverride[itemID] = newOv
                if newOv ~= prevOv then
                    ah.ClearDepositCacheForItem(itemID)
                end
                post.RebuildRows()
                ui.RefreshAll()
            end
            rf.qtyBox:SetScript("OnEditFocusGained", function(self)
                self._escaped = nil
                self._skipBlur = nil
            end)
            rf.qtyBox:SetScript("OnEnterPressed", function(self)
                self._skipBlur = true
                self:ClearFocus()
                if not self._escaped then
                    CommitPostQty(self)
                end
                self._skipBlur = nil
            end)
            rf.qtyBox:SetScript("OnEditFocusLost", function(self)
                if self._escaped or self._skipBlur then
                    self._escaped = nil
                    self._skipBlur = nil
                    return
                end
                CommitPostQty(self)
            end)
            rf.qtyBox:SetScript("OnEscapePressed", function(self)
                self._escaped = true
                self._skipBlur = nil
                if rf.row then
                    self:SetText(tostring(rf.row.postQty))
                end
                self:ClearFocus()
            end)

            rf.maxBtn = CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
            rf.maxBtn:SetSize(32, 18)
            rf.maxBtn:SetPoint("LEFT", rf.qtyBox, "RIGHT", 2, 0)
            rf.maxBtn:SetText("Max")
            rf.maxBtn:SetScript("OnClick", function()
                if not rf.row then return end
                state.postQtyOverride[rf.row.itemID] = nil
                wipe(state.depositCache)
                post.RebuildRows()
                ui.RefreshAll()
            end)

            rf.modeBtn = CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
            rf.modeBtn:SetSize(56, 20)
            rf.modeBtn:SetPoint("LEFT", 356, 0)
            rf.modeBtn:SetScript("OnClick", function()
                local db = util.EnsureDB()
                db.matchMode = (db.matchMode == "match") and "undercut" or "match"
                post.RebuildRows()
                ui.RefreshAll()
            end)
            rf.modeBtn:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText("Global POST Mode", 1, 1, 1)
                GameTooltip:AddLine("Toggles global POST mode (MATCH vs -1c) across all POST rows. Independent of TRICKLE.", 0.85, 0.85, 0.85, true)
                GameTooltip:Show()
            end)
            rf.modeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

            rf.priceFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.priceFS:SetPoint("LEFT", 416, 0)
            rf.priceFS:SetWidth(92)
            rf.priceFS:SetHeight(14)
            rf.priceFS:SetJustifyH("RIGHT")
            rf.priceFS:SetWordWrap(false)

            rf.baselineFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.baselineFS:SetPoint("LEFT", 514, 0)
            rf.baselineFS:SetWidth(90)
            rf.baselineFS:SetHeight(14)
            rf.baselineFS:SetJustifyH("RIGHT")
            rf.baselineFS:SetWordWrap(false)

            rf.depFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.depFS:SetPoint("LEFT", 610, 0)
            rf.depFS:SetWidth(86)
            rf.depFS:SetHeight(14)
            rf.depFS:SetJustifyH("RIGHT")
            rf.depFS:SetWordWrap(false)

            rf.statusFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.statusFS:SetPoint("LEFT", 702, 0)
            rf.statusFS:SetWidth(96)
            rf.statusFS:SetHeight(14)
            rf.statusFS:SetJustifyH("LEFT")
            rf.statusFS:SetWordWrap(false)

            rf.postBtn = CreateFrame("Button", nil, rf, "UIPanelButtonTemplate")
            rf.postBtn:SetSize(46, 20)
            rf.postBtn:SetPoint("LEFT", 802, 0)
            rf.postBtn:SetText("POST")
            rf.postBtn:SetScript("OnClick", function()
                if rf.row then
                    state.postSelected = rf.row.itemID
                    post.ExecuteRowPost(rf.row)
                end
            end)

            rf:SetScript("OnClick", function()
                if rf.row then
                    state.postSelected = rf.row.itemID
                    ui.RefreshPost()
                end
            end)
            rf:SetScript("OnEnter", function(self)
                if not self.row then return end
                local r = self.row
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(r.color .. r.name .. "|r")
                if r.baseline and r.baseline > 0 then
                    GameTooltip:AddDoubleLine("Baseline:", util.FormatMoneyPlain(r.baseline), 0.8, 0.8, 0.8, 0.85, 0.90, 0.95)
                    if r.baselineSrc and r.baselineSrc ~= "" and r.baselineSrc ~= "None" then
                        GameTooltip:AddDoubleLine("Source:", r.baselineSrc, 0.8, 0.8, 0.8, 0.75, 0.80, 0.88)
                    end
                    if r.deltaPct ~= nil then
                        local sign = (r.deltaPct >= 0) and "+" or ""
                        local isNeg = r.deltaPct < 0
                        GameTooltip:AddDoubleLine("Live vs Baseline:", string.format("%s%d%%", sign, r.deltaPct), 0.8, 0.8, 0.8, isNeg and 1 or 0.3, isNeg and 0.65 or 0.9, isNeg and 0.2 or 0.45)
                    end
                else
                    GameTooltip:AddLine("No baseline set", 0.65, 0.70, 0.76)
                end
                GameTooltip:AddDoubleLine("Floor (" .. (r.enforceFloor and "ON" or "OFF") .. "):", util.FormatMoneyPlain(r.floorCopper), 0.8, 0.8, 0.8, 1, 0.82, 0.2)
                if r.compLow then
                    GameTooltip:AddDoubleLine("Competitor Low:", util.FormatMoneyPlain(r.compLow), 0.8, 0.8, 0.8, 0.3, 0.9, 0.9)
                end
                GameTooltip:AddDoubleLine("Bags:", tostring(r.bagCount), 0.8, 0.8, 0.8, 1, 1, 1)
                GameTooltip:AddDoubleLine("Deposit (" .. A.DURATION_LABELS[r.duration] .. "):", string.format("%s (%.1f%% of chunk)", util.FormatMoneyPlain(r.deposit), r.depPct), 0.8, 0.8, 0.8, r.depWarn and 1 or 0.9, r.depWarn and 0.65 or 0.9, r.depWarn and 0.2 or 0.9)
                GameTooltip:AddLine("Hold: Left=Hold/Unhold, Right/Shift=Toggle 24h (also pauses TRICKLE)", 0.6, 0.6, 0.6)
                if r.autoHeld and not r.manualHeld then
                    local pct = util.EnsureDB().postAutoHoldPct or 90
                    GameTooltip:AddLine(string.format("Auto-held: price is <= %d%% of baseline (%d%%+ below). Left-click HELD to unhold for this visit.", pct, 100 - pct), 1, 0.78, 0.28, true)
                end
                GameTooltip:Show()
            end)
            rf:SetScript("OnLeave", function() GameTooltip:Hide() end)

            ui.postRowFrames[i] = rf
        end

        -- Post bottom action bar (strictly POST NEXT — never flips to CANCEL NEXT)
        local pBot = CreateBackdropFrame("Frame", nil, postPanel)
        pBot:SetPoint("BOTTOMLEFT", 0, 0)
        pBot:SetPoint("BOTTOMRIGHT", 0, 0)
        pBot:SetHeight(42)
        MakeDarkBackdrop(pBot, 0.08, 0.11, 0.14, 0.95, 0.18, 0.50, 0.56, 0.85)

        local pHint = pBot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        pHint:SetPoint("LEFT", 10, 0)
        pHint:SetWidth(540)
        pHint:SetJustifyH("LEFT")
        ui.postHintFS = pHint

        local postNextBtn = CreateFrame("Button", nil, pBot, "UIPanelButtonTemplate")
        postNextBtn:SetSize(160, 28)
        postNextBtn:SetPoint("RIGHT", -10, 0)
        postNextBtn:SetText("POST NEXT")
        postNextBtn:SetScript("OnClick", function() post.ExecuteRowPost(nil) end)
        ui.postNextBtn = postNextBtn

        -- =====================================================================
        -- TAB 2: TRICKLE (Auto-Polling Round-Robin Trickle Posting)
        -- =====================================================================
        local tricklePanel = CreateFrame("Frame", nil, f)
        tricklePanel:SetPoint("TOPLEFT", 10, -40)
        tricklePanel:SetPoint("BOTTOMRIGHT", -10, 10)
        tricklePanel:Hide()
        ui.tricklePanel = tricklePanel

        local tAutoBtn = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
        tAutoBtn:SetSize(96, 24)
        tAutoBtn:SetPoint("TOPLEFT", 2, -2)
        tAutoBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            db.trickleAutoCheck = not db.trickleAutoCheck
            if db.trickleAutoCheck and ah.IsOpen() then
                state.trickleNextAt = GetTime() + 1
                trickle.StartAutoTimer()
            end
            ui.RefreshAll()
        end)
        ui.tAutoBtn = tAutoBtn

        local tIntBtns = {}
        local tPrev = tAutoBtn
        for _, sec in ipairs({ 10, 15, 20 }) do
            local b = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
            b:SetSize(38, 24)
            b:SetPoint("LEFT", tPrev, "RIGHT", (sec == 10) and 6 or 2, 0)
            b:SetText(sec .. "s")
            b:SetScript("OnClick", function()
                util.EnsureDB().trickleInterval = sec
                state.trickleNextAt = GetTime() + sec
                ui.RefreshAll()
            end)
            tIntBtns[sec] = b
            tPrev = b
            table.insert(ui.excludedWidgets, b)
        end
        ui.tIntBtns = tIntBtns

        local tCheckBtn = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
        tCheckBtn:SetSize(84, 24)
        tCheckBtn:SetPoint("LEFT", tPrev, "RIGHT", 6, 0)
        tCheckBtn:SetText("Check Now")
        tCheckBtn:SetScript("OnClick", function() trickle.CheckNow(true) end)
        ui.tCheckBtn = tCheckBtn

        local tScrollBtn = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
        tScrollBtn:SetSize(80, 24)
        tScrollBtn:SetPoint("LEFT", tCheckBtn, "RIGHT", 6, 0)
        tScrollBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            state.trickleScrollOn = not state.trickleScrollOn
            db.trickleScroll = state.trickleScrollOn
            UpdateScrollOverride()
            ui.RefreshAll()
        end)
        ui.tScrollBtn = tScrollBtn

        local tDurBtns = {}
        local tDurPrev = tScrollBtn
        for d = 1, 3 do
            local b = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
            b:SetSize(32, 24)
            b:SetPoint("LEFT", tDurPrev, "RIGHT", (d == 1) and 8 or 2, 0)
            b:SetText(A.DURATION_LABELS[d])
            b:SetScript("OnClick", function()
                util.EnsureDB().defaultDuration = d
                wipe(state.depositCache)
                post.RebuildRows()
                trickle.RebuildRows()
                ui.RefreshAll()
            end)
            tDurBtns[d] = b
            tDurPrev = b
            table.insert(ui.excludedWidgets, b)
        end
        ui.tDurBtns = tDurBtns

        local tMatchModeBtn = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
        tMatchModeBtn:SetSize(110, 24)
        tMatchModeBtn:SetPoint("LEFT", tDurPrev, "RIGHT", 6, 0)
        tMatchModeBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            db.trickleMatchMode = (db.trickleMatchMode == "match") and "undercut" or "match"
            trickle.RebuildRows()
            ui.RefreshAll()
        end)
        tMatchModeBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("TRICKLE Match Mode (Independent of POST)", 1, 1, 1)
            GameTooltip:AddLine("MATCH: LIFO match at lowest competitor price (recommended so prices stay high).", 0.85, 0.85, 0.85, true)
            GameTooltip:AddLine("UNDERCUT (-1c): Steps price down by 1c (amber warning).", 1, 0.8, 0.35, true)
            GameTooltip:Show()
        end)
        tMatchModeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        ui.tMatchModeBtn = tMatchModeBtn

        local tFloorBtn = CreateFrame("Button", nil, tricklePanel, "UIPanelButtonTemplate")
        tFloorBtn:SetSize(92, 24)
        tFloorBtn:SetPoint("TOPRIGHT", -2, -2)
        tFloorBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            -- Cycle: 100% -> 105% -> 110% -> 120% -> OFF -> 100% (independent of POST's Floor)
            if db.trickleEnforceFloor == false then
                db.trickleEnforceFloor = true
                db.trickleFloorPct = 100
            elseif db.trickleFloorPct == 100 then
                db.trickleFloorPct = 105
            elseif db.trickleFloorPct == 105 then
                db.trickleFloorPct = 110
            elseif db.trickleFloorPct == 110 then
                db.trickleFloorPct = 120
            else
                db.trickleEnforceFloor = false
            end
            trickle.RebuildRows()
            ui.RefreshAll()
        end)
        tFloorBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("TRICKLE Floor (Independent of POST)", 1, 1, 1)
            GameTooltip:AddLine("Click to cycle: 100% -> 105% -> 110% -> 120% -> OFF.", 0.85, 0.85, 0.85, true)
            GameTooltip:AddLine("Skips items below threshold while continuing passive checks for recovery.", 0.75, 0.9, 0.85, true)
            GameTooltip:Show()
        end)
        tFloorBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        ui.tFloorBtn = tFloorBtn

        table.insert(ui.excludedWidgets, tAutoBtn)
        table.insert(ui.excludedWidgets, tCheckBtn)
        table.insert(ui.excludedWidgets, tScrollBtn)
        table.insert(ui.excludedWidgets, tMatchModeBtn)
        table.insert(ui.excludedWidgets, tFloorBtn)

        -- Live scan & queue status bar
        local tStatusBar = CreateBackdropFrame("Frame", nil, tricklePanel)
        tStatusBar:SetPoint("TOPLEFT", 0, -30)
        tStatusBar:SetPoint("TOPRIGHT", 0, -30)
        tStatusBar:SetHeight(22)
        MakeDarkBackdrop(tStatusBar, 0.07, 0.11, 0.15, 0.95, 0.18, 0.45, 0.52, 0.85)
        local tStatusFS = tStatusBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        tStatusFS:SetPoint("LEFT", 10, 0)
        tStatusFS:SetPoint("RIGHT", -10, 0)
        tStatusFS:SetJustifyH("LEFT")
        tStatusFS:SetWordWrap(false)
        ui.tStatusFS = tStatusFS

        -- Columns header
        local tHead = CreateBackdropFrame("Frame", nil, tricklePanel)
        tHead:SetPoint("TOPLEFT", 0, -56)
        tHead:SetPoint("TOPRIGHT", 0, -56)
        tHead:SetHeight(20)
        MakeDarkBackdrop(tHead, 0.09, 0.13, 0.16, 0.95, 0.18, 0.45, 0.50, 0.8)
        AddColHeader(tHead, 8, 168, "Item / Bags")
        AddColHeader(tHead, 182, 44, "Qty", "CENTER")
        AddColHeader(tHead, 232, 100, "Your Low", "RIGHT")
        AddColHeader(tHead, 338, 100, "AH Low", "RIGHT")
        AddColHeader(tHead, 444, 96, "Min Price", "CENTER")
        AddColHeader(tHead, 546, 58, "vs Base", "RIGHT")
        AddColHeader(tHead, 610, 72, "Checked", "RIGHT")
        AddColHeader(tHead, 688, 156, "Status", "LEFT")

        local tList = CreateFrame("Frame", nil, tricklePanel)
        tList:SetPoint("TOPLEFT", 0, -78)
        tList:SetPoint("TOPRIGHT", 0, -78)
        tList:SetHeight(POST_ROW_H * POST_VISIBLE)
        ui.trickleRowFrames = {}

        for i = 1, POST_VISIBLE do
            local rf = CreateBackdropFrame("Button", nil, tList)
            rf:SetHeight(POST_ROW_H)
            rf:SetPoint("TOPLEFT", 0, -(i - 1) * POST_ROW_H)
            rf:SetPoint("TOPRIGHT", 0, -(i - 1) * POST_ROW_H)
            MakeDarkBackdrop(rf, (i % 2 == 0) and 0.08 or 0.06, 0.10, 0.13, 0.85, 0.12, 0.20, 0.24, 0.5)
            rf:Hide()

            rf.icon = rf:CreateTexture(nil, "ARTWORK")
            rf.icon:SetSize(22, 22)
            rf.icon:SetPoint("LEFT", 6, 0)

            rf.name = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.name:SetPoint("TOPLEFT", 34, -4)
            rf.name:SetWidth(142)
            rf.name:SetHeight(12)
            rf.name:SetJustifyH("LEFT")
            rf.name:SetWordWrap(false)

            rf.sub = rf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            rf.sub:SetPoint("BOTTOMLEFT", 34, 4)
            rf.sub:SetWidth(142)
            rf.sub:SetHeight(11)
            rf.sub:SetJustifyH("LEFT")
            rf.sub:SetWordWrap(false)

            rf.qtyBox = CreateFrame("EditBox", nil, rf, "InputBoxTemplate")
            rf.qtyBox:SetSize(40, 18)
            rf.qtyBox:SetPoint("LEFT", 184, 0)
            rf.qtyBox:SetAutoFocus(false)
            rf.qtyBox:SetNumeric(true)
            rf.qtyBox:SetMaxLetters(4)
            rf.qtyBox:SetJustifyH("CENTER")
            local function CommitTrickleQty(box)
                if not rf.row then return end
                local itemID = rf.row.itemID
                local cfg = util.GetItemConfig(itemID)
                local raw = tonumber(box:GetText())
                local prevChunk = cfg.chunkSize
                local newChunk = prevChunk
                if raw and raw >= 1 then
                    newChunk = math.min(2000, math.floor(raw))
                end
                cfg.chunkSize = newChunk
                box:SetText(tostring(cfg.chunkSize))
                if newChunk ~= prevChunk then
                    ah.ClearDepositCacheForItem(itemID)
                end
                post.RebuildRows()
                trickle.RebuildRows()
                ui.RefreshAll()
            end
            rf.qtyBox:SetScript("OnEditFocusGained", function(self)
                self._escaped = nil
                self._skipBlur = nil
            end)
            rf.qtyBox:SetScript("OnEnterPressed", function(self)
                self._skipBlur = true
                self:ClearFocus()
                if not self._escaped then
                    CommitTrickleQty(self)
                end
                self._skipBlur = nil
            end)
            rf.qtyBox:SetScript("OnEditFocusLost", function(self)
                if self._escaped or self._skipBlur then
                    self._escaped = nil
                    self._skipBlur = nil
                    return
                end
                CommitTrickleQty(self)
            end)
            rf.qtyBox:SetScript("OnEscapePressed", function(self)
                self._escaped = true
                self._skipBlur = nil
                if rf.row then
                    self:SetText(tostring(util.GetItemConfig(rf.row.itemID).chunkSize))
                end
                self:ClearFocus()
            end)

            rf.mineFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.mineFS:SetPoint("LEFT", 232, 0)
            rf.mineFS:SetWidth(100)
            rf.mineFS:SetHeight(14)
            rf.mineFS:SetJustifyH("RIGHT")
            rf.mineFS:SetWordWrap(false)

            rf.lowFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.lowFS:SetPoint("LEFT", 338, 0)
            rf.lowFS:SetWidth(100)
            rf.lowFS:SetHeight(14)
            rf.lowFS:SetJustifyH("RIGHT")
            rf.lowFS:SetWordWrap(false)

            rf.minBox = CreateFrame("EditBox", nil, rf, "InputBoxTemplate")
            rf.minBox:SetSize(92, 18)
            rf.minBox:SetPoint("LEFT", 446, 0)
            rf.minBox:SetAutoFocus(false)
            rf.minBox:SetMaxLetters(24)
            rf.minBox:SetJustifyH("CENTER")
            local function CommitMinPrice(box)
                if not rf.row then return end
                local parsed = util.ParseMoney(box:GetText() or "")
                local cfg = util.GetItemConfig(rf.row.itemID)
                if parsed ~= nil then
                    cfg.trickleMinCopper = parsed
                else
                    util.Print("Invalid Min Price format. Use e.g. 1g 65s, 70s, 7s 50c, or 0 to clear.")
                end
                box:SetText((cfg.trickleMinCopper and cfg.trickleMinCopper > 0) and util.FormatMoneyCompact(cfg.trickleMinCopper) or "")
                trickle.RebuildRows()
                ui.RefreshAll()
            end
            rf.minBox:SetScript("OnEditFocusGained", function(self)
                self._escaped = nil
                self._skipBlur = nil
            end)
            rf.minBox:SetScript("OnEnterPressed", function(self)
                self._skipBlur = true
                self:ClearFocus()
                if not self._escaped then
                    CommitMinPrice(self)
                end
                self._skipBlur = nil
            end)
            rf.minBox:SetScript("OnEditFocusLost", function(self)
                if self._escaped or self._skipBlur then
                    self._escaped = nil
                    self._skipBlur = nil
                    return
                end
                CommitMinPrice(self)
            end)
            rf.minBox:SetScript("OnEscapePressed", function(self)
                self._escaped = true
                self._skipBlur = nil
                if rf.row then
                    local cfg = util.GetItemConfig(rf.row.itemID)
                    self:SetText((cfg.trickleMinCopper and cfg.trickleMinCopper > 0) and util.FormatMoneyCompact(cfg.trickleMinCopper) or "")
                end
                self:ClearFocus()
            end)
            rf.minBox:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText("Custom Min Price (TRICKLE)", 1, 1, 1)
                GameTooltip:AddLine("Custom lowest price for this item (overrides Floor %). Accepts e.g. 1g 65s, 70s, 7s 50c, or 0 to clear. Switch Mode to -1c to undercut down to this price.", 0.85, 0.85, 0.85, true)
                GameTooltip:Show()
            end)
            rf.minBox:SetScript("OnLeave", function() GameTooltip:Hide() end)

            rf.vsBaseFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.vsBaseFS:SetPoint("LEFT", 546, 0)
            rf.vsBaseFS:SetWidth(58)
            rf.vsBaseFS:SetHeight(14)
            rf.vsBaseFS:SetJustifyH("RIGHT")
            rf.vsBaseFS:SetWordWrap(false)

            rf.checkedFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.checkedFS:SetPoint("LEFT", 610, 0)
            rf.checkedFS:SetWidth(72)
            rf.checkedFS:SetHeight(14)
            rf.checkedFS:SetJustifyH("RIGHT")
            rf.checkedFS:SetWordWrap(false)

            rf.statusFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.statusFS:SetPoint("LEFT", 688, 0)
            rf.statusFS:SetWidth(156)
            rf.statusFS:SetHeight(14)
            rf.statusFS:SetJustifyH("LEFT")
            rf.statusFS:SetWordWrap(false)

            rf:SetScript("OnEnter", function(self)
                if not self.row then return end
                local r = self.row
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(r.color .. r.name .. "|r")
                GameTooltip:AddDoubleLine("Bags:", tostring(r.bagCount), 0.8, 0.8, 0.8, 1, 1, 1)
                if r.compLow then
                    GameTooltip:AddDoubleLine("AH Low (" .. (r.compSeller or "?") .. "):", util.FormatMoneyPlain(r.compLow), 0.8, 0.8, 0.8, 0.3, 0.9, 0.9)
                end
                if r.floorSource == "custom" then
                    GameTooltip:AddDoubleLine("Min Price (custom):", util.FormatMoneyPlain(r.activeFloor), 0.8, 0.8, 0.8, r.belowFloor and 1 or 1, r.belowFloor and 0.45 or 0.82, r.belowFloor and 0.35 or 0.25)
                elseif r.floorSource == "pct" then
                    GameTooltip:AddDoubleLine("Floor: " .. (r.trickleFloorPct or 100) .. "%:", util.FormatMoneyPlain(r.activeFloor), 0.8, 0.8, 0.8, r.belowFloor and 1 or 0.3, r.belowFloor and 0.45 or 0.9, r.belowFloor and 0.35 or 0.45)
                else
                    GameTooltip:AddDoubleLine("Min Price / Floor:", "OFF", 0.8, 0.8, 0.8, 1, 0.75, 0.25)
                end
                if r.hasBase then
                    GameTooltip:AddDoubleLine("Baseline (" .. r.baselineSrc .. "):", util.FormatMoneyPlain(r.baseline), 0.8, 0.8, 0.8, 0.85, 0.90, 0.95)
                    if r.pctOfBaseline then
                        local diff = r.pctOfBaseline - 100
                        local lbl = (diff > 0) and ("+" .. diff .. "%") or (tostring(r.pctOfBaseline) .. "%")
                        GameTooltip:AddDoubleLine("vs Base:", lbl, 0.8, 0.8, 0.8, r.belowBaseline and 1 or 0.3, r.belowBaseline and 0.5 or 0.9, r.belowBaseline and 0.3 or 0.45)
                    end
                elseif r.floorSource ~= "custom" then
                    GameTooltip:AddLine("No baseline set (blocked while TRICKLE Floor is ON).", 1, 0.75, 0.25, true)
                end
                if r.hasOwn and r.ownLow then
                    GameTooltip:AddDoubleLine("Your Low (active qty " .. r.ownQty .. "):", util.FormatMoneyPlain(r.ownLow), 0.8, 0.8, 0.8, 1, 1, 1)
                    GameTooltip:AddLine(string.format("Checked newest %d active stack(s); %d older ignored.", r.checkedCount or 0, r.ignoredCount or 0), 0.65, 0.8, 0.9, true)
                end
                GameTooltip:AddDoubleLine("Chunk Deposit (" .. A.DURATION_LABELS[r.duration] .. "):", util.FormatMoneyPlain(r.deposit), 0.8, 0.8, 0.8, 0.9, 0.9, 0.9)
                GameTooltip:Show()
            end)
            rf:SetScript("OnLeave", function() GameTooltip:Hide() end)

            ui.trickleRowFrames[i] = rf
        end

        -- Trickle bottom bar
        local tBot = CreateBackdropFrame("Frame", nil, tricklePanel)
        tBot:SetPoint("BOTTOMLEFT", 0, 0)
        tBot:SetPoint("BOTTOMRIGHT", 0, 0)
        tBot:SetHeight(42)
        MakeDarkBackdrop(tBot, 0.08, 0.11, 0.14, 0.95, 0.18, 0.50, 0.56, 0.85)

        local tHint = tBot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        tHint:SetPoint("LEFT", 10, 0)
        tHint:SetWidth(490)
        tHint:SetJustifyH("LEFT")
        tHint:SetWordWrap(false)
        ui.tHintFS = tHint

        local tSkipBtn = CreateFrame("Button", nil, tBot, "UIPanelButtonTemplate")
        tSkipBtn:SetSize(84, 28)
        tSkipBtn:SetPoint("RIGHT", -176, 0)
        tSkipBtn:SetText("Skip")
        tSkipBtn:SetScript("OnClick", function() trickle.SkipCurrent() end)
        ui.tSkipBtn = tSkipBtn
        table.insert(ui.excludedWidgets, tSkipBtn)

        local tPostNextBtn = CreateFrame("Button", nil, tBot, "UIPanelButtonTemplate")
        tPostNextBtn:SetSize(160, 28)
        tPostNextBtn:SetPoint("RIGHT", -10, 0)
        tPostNextBtn:SetText("POST NEXT")
        tPostNextBtn:SetScript("OnClick", function() trickle.ExecuteNext() end)
        ui.tPostNextBtn = tPostNextBtn

        -- =====================================================================
        -- TAB 2: CANCEL (Fast Cancel Queue + All Auctions Sub-View)
        -- =====================================================================
        local cancelPanel = CreateFrame("Frame", nil, f)
        cancelPanel:SetPoint("TOPLEFT", 10, -40)
        cancelPanel:SetPoint("BOTTOMRIGHT", -10, 10)
        cancelPanel:Hide()
        ui.cancelPanel = cancelPanel

        local scanCancelsBtn = CreateFrame("Button", nil, cancelPanel, "UIPanelButtonTemplate")
        scanCancelsBtn:SetSize(100, 24)
        scanCancelsBtn:SetPoint("TOPLEFT", 2, -2)
        scanCancelsBtn:SetText("Scan Cancels")
        scanCancelsBtn:SetScript("OnClick", function() cancel.StartScan() end)

        local scopeBtn = CreateFrame("Button", nil, cancelPanel, "UIPanelButtonTemplate")
        scopeBtn:SetSize(104, 24)
        scopeBtn:SetPoint("LEFT", scanCancelsBtn, "RIGHT", 6, 0)
        scopeBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            db.cancelScope = (db.cancelScope == "undercut") and "all" or "undercut"
            cancel.RebuildQueue()
        end)
        ui.scopeBtn = scopeBtn

        local filterBtn = CreateFrame("Button", nil, cancelPanel, "UIPanelButtonTemplate")
        filterBtn:SetSize(100, 24)
        filterBtn:SetPoint("LEFT", scopeBtn, "RIGHT", 6, 0)
        filterBtn:SetScript("OnClick", function()
            local db = util.EnsureDB()
            db.cancelFilter = (db.cancelFilter == "all") and "depleted" or "all"
            cancel.RebuildQueue()
        end)
        ui.filterBtn = filterBtn

        local cancelScrollBtn = CreateFrame("Button", nil, cancelPanel, "UIPanelButtonTemplate")
        cancelScrollBtn:SetSize(80, 24)
        cancelScrollBtn:SetPoint("LEFT", filterBtn, "RIGHT", 6, 0)
        cancelScrollBtn:SetScript("OnClick", function()
            state.cancelScrollOn = not state.cancelScrollOn
            UpdateScrollOverride()
            ui.RefreshAll()
        end)
        ui.cancelScrollBtn = cancelScrollBtn

        local resetCancelsBtn = CreateFrame("Button", nil, cancelPanel, "UIPanelButtonTemplate")
        resetCancelsBtn:SetSize(92, 24)
        resetCancelsBtn:SetPoint("LEFT", cancelScrollBtn, "RIGHT", 6, 0)
        resetCancelsBtn:SetText("Reset Cancels")
        resetCancelsBtn:SetScript("OnClick", function()
            state.sessionCancels = 0
            ui.RefreshAll()
            util.Print("Session cancel counter reset to 0.")
        end)
        resetCancelsBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Reset Cancel Counter", 1, 1, 1)
            GameTooltip:AddLine("Zeroes the soft session cancel count.", 0.85, 0.85, 0.85, true)
            GameTooltip:Show()
        end)
        resetCancelsBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        ui.resetCancelsBtn = resetCancelsBtn
        table.insert(ui.excludedWidgets, resetCancelsBtn)

        table.insert(ui.excludedWidgets, scanCancelsBtn)
        table.insert(ui.excludedWidgets, scopeBtn)
        table.insert(ui.excludedWidgets, filterBtn)
        table.insert(ui.excludedWidgets, cancelScrollBtn)

        -- Active-item preview banner
        local banner = CreateBackdropFrame("Frame", nil, cancelPanel)
        banner:SetPoint("TOPLEFT", 0, -32)
        banner:SetPoint("TOPRIGHT", 0, -32)
        banner:SetHeight(42)
        MakeDarkBackdrop(banner, 0.08, 0.11, 0.15, 0.96, 0.25, 0.45, 0.55, 0.9)
        ui.cancelBanner = banner

        banner.icon = banner:CreateTexture(nil, "ARTWORK")
        banner.icon:SetSize(30, 30)
        banner.icon:SetPoint("LEFT", 8, 0)

        banner.name = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        banner.name:SetPoint("LEFT", 46, 0)
        banner.name:SetWidth(240)
        banner.name:SetJustifyH("LEFT")

        banner.details = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        banner.details:SetPoint("LEFT", 292, 0)
        banner.details:SetPoint("RIGHT", -10, 0)
        banner.details:SetJustifyH("RIGHT")

        -- Sub-view: Cancel Log
        local logView = CreateFrame("Frame", nil, cancelPanel)
        logView:SetPoint("TOPLEFT", 0, -80)
        logView:SetPoint("BOTTOMRIGHT", 0, 48)
        ui.logView = logView

        local lHead = CreateBackdropFrame("Frame", nil, logView)
        lHead:SetPoint("TOPLEFT", 0, 0)
        lHead:SetPoint("TOPRIGHT", 0, 0)
        lHead:SetHeight(20)
        MakeDarkBackdrop(lHead, 0.09, 0.13, 0.16, 0.95, 0.18, 0.45, 0.50, 0.8)
        AddColHeader(lHead, 24, 178, "Item")
        AddColHeader(lHead, 206, 98, "Your Buyout", "RIGHT")
        AddColHeader(lHead, 310, 42, "Qty", "CENTER")
        AddColHeader(lHead, 358, 120, "Seller", "LEFT")
        AddColHeader(lHead, 484, 256, "Info", "LEFT")

        ui.logRowFrames = {}
        for i = 1, LOG_VISIBLE do
            local rf = CreateBackdropFrame("Frame", nil, logView)
            rf:SetHeight(LOG_ROW_H)
            rf:SetPoint("TOPLEFT", 0, -22 - (i - 1) * LOG_ROW_H)
            rf:SetPoint("TOPRIGHT", 0, -22 - (i - 1) * LOG_ROW_H)
            MakeDarkBackdrop(rf, 0.06, 0.08, 0.11, 0.85, 0.12, 0.20, 0.24, 0.4)
            rf:Hide()

            rf.dot = rf:CreateTexture(nil, "ARTWORK")
            rf.dot:SetSize(8, 8)
            rf.dot:SetPoint("LEFT", 8, 0)
            rf.dot:SetTexture("Interface\\Buttons\\WHITE8X8")

            rf.itemFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.itemFS:SetPoint("LEFT", 24, 0)
            rf.itemFS:SetWidth(178)
            rf.itemFS:SetJustifyH("LEFT")

            rf.buyoutFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.buyoutFS:SetPoint("LEFT", 206, 0)
            rf.buyoutFS:SetWidth(98)
            rf.buyoutFS:SetJustifyH("RIGHT")

            rf.qtyFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.qtyFS:SetPoint("LEFT", 310, 0)
            rf.qtyFS:SetWidth(42)
            rf.qtyFS:SetJustifyH("CENTER")

            rf.sellerFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.sellerFS:SetPoint("LEFT", 358, 0)
            rf.sellerFS:SetWidth(120)
            rf.sellerFS:SetJustifyH("LEFT")

            rf.infoFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.infoFS:SetPoint("LEFT", 484, 0)
            rf.infoFS:SetWidth(256)
            rf.infoFS:SetJustifyH("LEFT")

            ui.logRowFrames[i] = rf
        end

        -- Sub-view: All Auctions
        local allView = CreateFrame("Frame", nil, cancelPanel)
        allView:SetPoint("TOPLEFT", 0, -80)
        allView:SetPoint("BOTTOMRIGHT", 0, 48)
        allView:EnableMouseWheel(true)
        allView:SetScript("OnMouseWheel", function(_, delta)
            local total = #(state.ownedActive or {}) + #(state.ownedSold or {})
            local maxOffset = math.max(0, total - ALL_VISIBLE)
            local cur = state.allScrollOffset or 0
            state.allScrollOffset = math.max(0, math.min(maxOffset, cur - delta))
            ui.RefreshCancel()
        end)
        allView:Hide()
        ui.allView = allView

        local soldSummaryFS = allView:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        soldSummaryFS:SetPoint("TOPLEFT", 4, 0)
        soldSummaryFS:SetPoint("TOPRIGHT", -4, 0)
        soldSummaryFS:SetJustifyH("LEFT")
        ui.soldSummaryFS = soldSummaryFS

        local aHead = CreateBackdropFrame("Frame", nil, allView)
        aHead:SetPoint("TOPLEFT", 0, -18)
        aHead:SetPoint("TOPRIGHT", 0, -18)
        aHead:SetHeight(20)
        MakeDarkBackdrop(aHead, 0.09, 0.13, 0.16, 0.95, 0.18, 0.45, 0.50, 0.8)
        AddColHeader(aHead, 8, 198, "Item")
        AddColHeader(aHead, 210, 44, "Qty", "CENTER")
        AddColHeader(aHead, 258, 110, "Your Price", "RIGHT")
        AddColHeader(aHead, 372, 120, "Cheapest / You Get", "RIGHT")
        AddColHeader(aHead, 496, 86, "Time Left", "CENTER")
        AddColHeader(aHead, 586, 154, "Status", "LEFT")

        ui.allRowFrames = {}
        for i = 1, ALL_VISIBLE do
            local rf = CreateBackdropFrame("Button", nil, allView)
            rf:SetHeight(ALL_ROW_H)
            rf:SetPoint("TOPLEFT", 0, -40 - (i - 1) * ALL_ROW_H)
            rf:SetPoint("TOPRIGHT", 0, -40 - (i - 1) * ALL_ROW_H)
            MakeDarkBackdrop(rf, 0.06, 0.08, 0.11, 0.85, 0.12, 0.20, 0.24, 0.4)
            rf:Hide()

            rf.itemFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.itemFS:SetPoint("LEFT", 8, 0)
            rf.itemFS:SetWidth(198)
            rf.itemFS:SetJustifyH("LEFT")

            rf.qtyFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.qtyFS:SetPoint("LEFT", 210, 0)
            rf.qtyFS:SetWidth(44)
            rf.qtyFS:SetJustifyH("CENTER")

            rf.mineFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.mineFS:SetPoint("LEFT", 258, 0)
            rf.mineFS:SetWidth(110)
            rf.mineFS:SetJustifyH("RIGHT")

            rf.lowFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.lowFS:SetPoint("LEFT", 372, 0)
            rf.lowFS:SetWidth(120)
            rf.lowFS:SetJustifyH("RIGHT")

            rf.timeFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.timeFS:SetPoint("LEFT", 496, 0)
            rf.timeFS:SetWidth(86)
            rf.timeFS:SetJustifyH("CENTER")

            rf.statusFS = rf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rf.statusFS:SetPoint("LEFT", 586, 0)
            rf.statusFS:SetWidth(154)
            rf.statusFS:SetJustifyH("LEFT")

            rf:SetScript("OnClick", function()
                if rf.row and not rf.row.isSold then
                    state.allSelectedID = rf.row.auctionID
                    ui.RefreshCancel()
                end
            end)
            ui.allRowFrames[i] = rf
        end

        -- Fixed bottom cancel action bar
        local cBot = CreateBackdropFrame("Frame", nil, cancelPanel)
        cBot:SetPoint("BOTTOMLEFT", 0, 0)
        cBot:SetPoint("BOTTOMRIGHT", 0, 0)
        cBot:SetHeight(42)
        MakeDarkBackdrop(cBot, 0.08, 0.11, 0.14, 0.95, 0.18, 0.50, 0.56, 0.85)
        ui.cancelBottomBar = cBot

        local progBar = CreateFrame("StatusBar", nil, cBot)
        progBar:SetSize(410, 22)
        progBar:SetPoint("LEFT", 12, 0)
        progBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
        progBar:SetStatusBarColor(0.18, 0.62, 0.66, 0.85)
        progBar:SetMinMaxValues(0, 1)
        progBar:SetValue(0)
        local progBG = progBar:CreateTexture(nil, "BACKGROUND")
        progBG:SetAllPoints()
        progBG:SetTexture("Interface\\Buttons\\WHITE8X8")
        progBG:SetVertexColor(0.03, 0.05, 0.07, 0.9)
        local progText = progBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        progText:SetPoint("CENTER")
        ui.cancelProgBar = progBar
        ui.cancelProgText = progText

        local skipBtn = CreateFrame("Button", nil, cBot, "UIPanelButtonTemplate")
        skipBtn:SetSize(96, 28)
        skipBtn:SetPoint("RIGHT", -156, 0)
        skipBtn:SetText("Skip")
        skipBtn:SetScript("OnClick", function() cancel.SkipCurrent() end)
        ui.skipBtn = skipBtn
        table.insert(ui.excludedWidgets, skipBtn)

        local cancelBtn = CreateFrame("Button", nil, cBot, "UIPanelButtonTemplate")
        cancelBtn:SetSize(136, 28)
        cancelBtn:SetPoint("RIGHT", -10, 0)
        cancelBtn:SetText("Cancel")
        cancelBtn:SetScript("OnClick", function()
            if state.cancelSubTab == "all" then
                if state.allSelectedID then
                    for _, r in ipairs(state.ownedActive) do
                        if r.auctionID == state.allSelectedID then
                            cancel.ExecuteCancel({
                                auctionID = r.auctionID,
                                itemID = r.itemID,
                                isUndercut = false,
                                state = "pending",
                            }, false)
                            break
                        end
                    end
                end
            else
                cancel.ExecuteCancel(nil, true)
            end
        end)
        ui.cancelBtn = cancelBtn

        return f
    end

    function ui.RefreshPost()
        local f = state.frame
        if not f or not f:IsShown() then return end
        local db = util.EnsureDB()
        local rows = state.postRows or {}
        local sum = state.postSummary or { count = 0, estNet = 0, estDep = 0, sessionCancels = 0 }

        for d = 1, 3 do
            local b = ui.durBtns[d]
            if b then
                if db.defaultDuration == d then b:LockHighlight() else b:UnlockHighlight() end
            end
        end
        ui.matchModeBtn:SetText(db.matchMode == "match" and "Mode: MATCH" or "Mode: -1c")
        if ui.floorBtn then
            if db.enforceFloor ~= false then
                ui.floorBtn:SetText("|cff4ade80Floor: " .. (db.defaultFloorPct or 100) .. "%|r")
            else
                ui.floorBtn:SetText("|cffffb84dFloor: OFF|r")
            end
        end
        ui.postScrollBtn:SetText(state.postScrollOn and "Scroll: ON" or "Scroll: OFF")

        local sessionCancels = state.sessionCancels or 0
        -- Only show [mat scan >1h stale] if there are rows, mat scan is stale, AND not all in-bag rows have a fresh live check (<1h)
        local allLiveFresh = (#rows > 0)
        for _, r in ipairs(rows) do
            if not r.checkedAt or (GetTime() - r.checkedAt) > 3600 then
                allLiveFresh = false
                break
            end
        end
        local staleTag = (#rows > 0 and ns.AreMatPricesStale and ns.AreMatPricesStale() and not allLiveFresh) and "  |cffffb84d[mat scan >1h stale]|r" or ""

        if ui.postValueFS then
            local bagAllCount = sum.bagAllCount or 0
            local bagAllNet = sum.bagAllNet or 0
            local estNet = sum.estNet or 0
            local heldCount = sum.heldCount or 0
            local blockedCount = sum.blockedCount or 0
            local unscannedCount = sum.unscannedCount or 0
            local owned = ah.GetOwnedValueSummary()

            local function BuildValueLine(sellPhrase)
                local bagsSeg
                if bagAllNet > 0 and (heldCount > 0 or blockedCount > 0 or estNet ~= bagAllNet) then
                    bagsSeg = string.format(
                        "|cffcbd5e1BAGS:|r %d mats · |cff2dd4bf~%s|r %s  |cff9ca3af(Ready: %s)|r",
                        bagAllCount,
                        util.FormatMoneyPlain(bagAllNet),
                        sellPhrase,
                        util.FormatMoneyPlain(estNet)
                    )
                elseif bagAllNet > 0 then
                    bagsSeg = string.format(
                        "|cffcbd5e1BAGS:|r %d mats · |cff2dd4bf~%s|r %s",
                        bagAllCount,
                        util.FormatMoneyPlain(bagAllNet),
                        sellPhrase
                    )
                elseif unscannedCount > 0 then
                    bagsSeg = string.format("|cffcbd5e1BAGS:|r |cff9ca3af%d unscanned|r", unscannedCount)
                else
                    bagsSeg = "|cffcbd5e1BAGS:|r 0c"
                end
                if bagAllNet > 0 and unscannedCount > 0 then
                    bagsSeg = bagsSeg .. string.format(" |cff9ca3af(+%d unscanned)|r", unscannedCount)
                end

                local listedSeg
                if not owned.loaded then
                    listedSeg = "|cff9ca3afLISTED: not scanned|r"
                elseif owned.activeCount == 0 then
                    listedSeg = "|cff9ca3afLISTED: 0 active|r"
                else
                    listedSeg = string.format(
                        "|cffcbd5e1LISTED:|r %d active · |cff38bdf8~%s|r %s",
                        owned.activeCount,
                        util.FormatMoneyPlain(owned.activeNet),
                        sellPhrase
                    )
                end
                return bagsSeg .. "   |cff475569|||r   " .. listedSeg
            end

            local valueLine = BuildValueLine("if all sell")
            local plainLine = valueLine:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            if #plainLine > 96 then
                valueLine = BuildValueLine("net")
            end
            ui.postValueFS:SetText(valueLine)
        end

        ui.postSummaryFS:SetText(string.format(
            "dep: %s · Cancels: %d · %s%s",
            util.FormatMoneyPlain(sum.estDep or 0),
            sessionCancels,
            trickle.FormatScanStatus(true),
            staleTag
        ))

        local scanBusy = post.IsScanBusy()
        for i = 1, POST_VISIBLE do
            local rf = ui.postRowFrames[i]
            local r = rows[i]
            if r then
                rf.row = r
                rf.icon:SetTexture(util.SafeItemIcon(r.itemID))
                rf.name:SetText(r.color .. r.name .. "|r")
                local warnTag = ""
                if r.belowBaseline and not (r.belowFloor and r.enforceFloor) then
                    warnTag = r.pctOfBaseline and (" |cffffb84d(<" .. r.pctOfBaseline .. "%)|r") or " |cffffb84d(< base)|r"
                end
                rf.sub:SetText(string.format("Bags: %d%s", r.bagCount, warnTag))
                rf.holdBtn:SetText(r.autoHeld and "|cffffb84dHELD|r" or (r.manualHeld and "HELD" or "Hold"))
                rf.trickleBtn:SetText(r.cfg.trickleEnabled and "|cff4ade80ON|r" or "OFF")
                if not rf.qtyBox:HasFocus() then
                    rf.qtyBox:SetText(tostring(r.postQty))
                end
                rf.modeBtn:SetText(db.matchMode == "match" and "MATCH" or "UNDER")
                local pColor = "|cffffffff"
                if not r.hasLivePrice or r.unitPrice <= 0 then
                    pColor = "|cff9ca3af"
                elseif r.belowFloor and r.enforceFloor then
                    pColor = "|cffff5555"
                elseif r.belowBaseline then
                    pColor = "|cffffb84d"
                elseif r.baseline and r.baseline > 0 then
                    pColor = "|cff4ade80"
                end
                rf.priceFS:SetText((r.hasLivePrice and r.unitPrice > 0) and (pColor .. util.FormatMoneyPlain(r.unitPrice) .. "|r") or "|cff9ca3af--|r")
                if r.baseline and r.baseline > 0 then
                    rf.baselineFS:SetText("|cff94a3b8" .. util.FormatMoneyPlain(r.baseline) .. "|r")
                else
                    rf.baselineFS:SetText("|cff64748b--|r")
                end
                local dColor = r.depWarn and "|cffffb84d" or "|cffcbd5e1"
                rf.depFS:SetText((r.hasLivePrice and r.unitPrice > 0)
                    and string.format("%s%s (%.0f%%)|r", dColor, util.FormatMoneyPlain(r.deposit), r.depPct)
                    or ("|cff9ca3af" .. util.FormatMoneyPlain(r.deposit) .. "|r"))
                rf.statusFS:SetText(r.statusColor .. r.status .. "|r")
                rf.postBtn:SetEnabled(r.canPost and r.postQty > 0 and ah.IsOpen() and not state.pendingPost and not scanBusy)
                if state.postSelected == r.itemID then
                    rf:SetBackdropBorderColor(0.28, 0.85, 0.88, 1.0)
                else
                    rf:SetBackdropBorderColor(0.12, 0.20, 0.24, 0.5)
                end
                rf:Show()
            else
                rf.row = nil
                rf:Hide()
            end
        end

        if state.pendingPost and state.pendingPost.needsConfirm then
            ui.postNextBtn:SetText("CONFIRM POST")
            ui.postNextBtn:SetEnabled(ah.IsOpen() and not scanBusy)
            local pMsg = (state.postStatusMsg and GetTime() < (state.postStatusUntil or 0))
                and ("|cff9ca3af" .. state.postStatusMsg .. "|r")
                or ("|cffffd700Confirm pending:|r " .. state.pendingPost.name .. " x" .. state.pendingPost.qty .. " @ " .. util.FormatMoneyPlain(state.pendingPost.unitPrice))
            ui.postHintFS:SetText(pMsg)
        elseif state.pendingPost then
            ui.postNextBtn:SetText("POST NEXT")
            ui.postNextBtn:SetEnabled(false)
            ui.postHintFS:SetText("Posting " .. state.pendingPost.name .. " x" .. state.pendingPost.qty .. "...")
        else
            local nxt = post.PeekNextRow()
            if scanBusy then
                ui.postNextBtn:SetText("SCANNING...")
                ui.postNextBtn:SetEnabled(false)
            else
                ui.postNextBtn:SetText("POST NEXT")
                ui.postNextBtn:SetEnabled(nxt ~= nil and ah.IsOpen())
            end
            if state.postStatusMsg and GetTime() < (state.postStatusUntil or 0) then
                ui.postHintFS:SetText("|cff9ca3af" .. state.postStatusMsg .. "|r")
            elseif scanBusy then
                ui.postHintFS:SetText(trickle.FormatScanStatus(true))
            elseif nxt then
                ui.postHintFS:SetText(string.format("Next: %s%s|r x%d @ %s (dep %s)", nxt.color, nxt.name, nxt.postQty, util.FormatMoneyPlain(nxt.unitPrice), util.FormatMoneyPlain(nxt.deposit)))
            elseif not ah.IsOpen() then
                ui.postHintFS:SetText("|cff9ca3afOpen the Auction House to post.|r")
            elseif #rows == 0 then
                ui.postHintFS:SetText("|cff9ca3afNo DE materials in bags.|r")
            elseif state.postSummary and state.postSummary.anyHeldOrBlocked then
                ui.postHintFS:SetText("|cff9ca3afAll in-bag items are held or below floor.|r")
            else
                ui.postHintFS:SetText("|cff9ca3afClick Scan / Refresh to fetch live prices.|r")
            end
        end
    end

    function ui.RefreshTrickle()
        local f = state.frame
        if not f or not f:IsShown() then return end
        local db = util.EnsureDB()
        local rows = state.trickleRows or {}

        ui.tAutoBtn:SetText(db.trickleAutoCheck and "|cff4ade80Auto: ON|r" or "|cffffb84dAuto: PAUSED|r")
        for _, sec in ipairs({ 10, 15, 20 }) do
            local b = ui.tIntBtns[sec]
            if b then
                if db.trickleInterval == sec then b:LockHighlight() else b:UnlockHighlight() end
            end
        end
        ui.tScrollBtn:SetText(state.trickleScrollOn and "|cff4ade80Scroll: ON|r" or "Scroll: OFF")
        for d = 1, 3 do
            local b = ui.tDurBtns[d]
            if b then
                if db.defaultDuration == d then b:LockHighlight() else b:UnlockHighlight() end
            end
        end
        ui.tMatchModeBtn:SetText((db.trickleMatchMode or "match") == "match" and "Mode: MATCH" or "|cffffb84dMode: -1c|r")
        if db.trickleEnforceFloor ~= false then
            ui.tFloorBtn:SetText("|cff4ade80Floor: " .. (db.trickleFloorPct or 100) .. "%|r")
        else
            ui.tFloorBtn:SetText("|cffffb84dFloor: OFF|r")
        end

        ui.tStatusFS:SetText(trickle.FormatScanStatus(false))
        local nxt = trickle.PeekNextRow()

        for i = 1, POST_VISIBLE do
            local rf = ui.trickleRowFrames[i]
            local r = rows[i]
            if r then
                rf.row = r
                rf.icon:SetTexture(util.SafeItemIcon(r.itemID))
                rf.name:SetText(r.color .. r.name .. "|r")
                local warnTag = ""
                if r.belowBaseline and not (r.belowFloor and r.activeFloor ~= nil) then
                    warnTag = r.pctOfBaseline and (" |cffffb84d(<" .. r.pctOfBaseline .. "%)|r") or " |cffffb84d(< base)|r"
                end
                rf.sub:SetText(string.format("Bags: %d%s", r.bagCount, warnTag))
                if not rf.qtyBox:HasFocus() then
                    rf.qtyBox:SetText(tostring(r.cfg.chunkSize))
                end
                if r.isVerifying and r.ownLow then
                    rf.mineFS:SetText("|cff38bdf8just posted @ " .. util.FormatMoneyPlain(r.ownLow) .. "|r")
                elseif r.hasOwn and r.ownLow then
                    rf.mineFS:SetText(util.FormatMoneyPlain(r.ownLow))
                else
                    rf.mineFS:SetText("|cff9ca3afNone|r")
                end
                if r.compLow then
                    local lCol = (r.belowFloor and r.activeFloor ~= nil) and "|cffff5555" or (r.belowBaseline and "|cffffb84d" or "|cffffffff")
                    rf.lowFS:SetText(lCol .. util.FormatMoneyPlain(r.compLow) .. "|r")
                else
                    rf.lowFS:SetText("|cff9ca3af--|r")
                end
                if not rf.minBox:HasFocus() then
                    if r.customMin and r.customMin > 0 then
                        rf.minBox:SetText(util.FormatMoneyCompact(r.customMin))
                        rf.minBox:SetTextColor(1.0, 0.84, 0.35)
                    else
                        rf.minBox:SetText("")
                        rf.minBox:SetTextColor(0.65, 0.70, 0.76)
                    end
                end
                if r.hasBase and r.pctOfBaseline then
                    local diff = r.pctOfBaseline - 100
                    local vCol
                    if r.belowFloor and r.activeFloor ~= nil then
                        vCol = "|cffff5555"
                    elseif diff > 0 then
                        vCol = "|cff4ade80"
                    elseif diff == 0 then
                        vCol = "|cffcbd5e1"
                    else
                        vCol = "|cffffb84d"
                    end
                    local vTxt = (diff > 0) and ("+" .. diff .. "%") or (tostring(r.pctOfBaseline) .. "%")
                    rf.vsBaseFS:SetText(vCol .. vTxt .. "|r")
                else
                    rf.vsBaseFS:SetText("|cff64748b--|r")
                end
                if r.isChecking then
                    rf.checkedFS:SetText("|cff38bdf8checking...|r")
                elseif r.checkedAt then
                    local age = GetTime() - r.checkedAt
                    local cCol = (age > ((db.trickleInterval or 15) * 2)) and "|cffffb84d" or "|cffcbd5e1"
                    rf.checkedFS:SetText(cCol .. util.FormatAge(r.checkedAt) .. "|r")
                else
                    rf.checkedFS:SetText("|cff9ca3afstale|r")
                end
                rf.statusFS:SetText(r.statusColor .. r.status .. "|r")
                if nxt and nxt.itemID == r.itemID then
                    rf:SetBackdropBorderColor(0.28, 0.85, 0.88, 1.0)
                else
                    rf:SetBackdropBorderColor(0.12, 0.20, 0.24, 0.5)
                end
                rf:Show()
            else
                rf.row = nil
                rf:Hide()
            end
        end

        if state.pendingPost and state.pendingPost.needsConfirm then
            ui.tPostNextBtn:SetText("CONFIRM POST")
            ui.tPostNextBtn:SetEnabled(ah.IsOpen())
            ui.tSkipBtn:SetEnabled(false)
            local pMsg = (state.postStatusMsg and GetTime() < (state.postStatusUntil or 0))
                and ("|cff9ca3af" .. state.postStatusMsg .. "|r")
                or ("|cffffd700Confirm pending:|r " .. state.pendingPost.name .. " x" .. state.pendingPost.qty .. " @ " .. util.FormatMoneyPlain(state.pendingPost.unitPrice))
            ui.tHintFS:SetText(pMsg)
        elseif state.pendingPost then
            ui.tPostNextBtn:SetText("POST NEXT")
            ui.tPostNextBtn:SetEnabled(false)
            ui.tSkipBtn:SetEnabled(false)
            ui.tHintFS:SetText("Posting " .. state.pendingPost.name .. " x" .. state.pendingPost.qty .. "...")
        else
            ui.tPostNextBtn:SetText("POST NEXT")
            ui.tPostNextBtn:SetEnabled(nxt ~= nil and ah.IsOpen())
            ui.tSkipBtn:SetEnabled(nxt ~= nil)
            if state.postStatusMsg and GetTime() < (state.postStatusUntil or 0) then
                ui.tHintFS:SetText("|cff9ca3af" .. state.postStatusMsg .. "|r")
            elseif nxt then
                ui.tHintFS:SetText(string.format("Next: %s%s|r x%d @ %s (dep %s)", nxt.color, nxt.name, nxt.postQty, util.FormatMoneyPlain(nxt.unitPrice), util.FormatMoneyPlain(nxt.deposit)))
            elseif #rows == 0 then
                ui.tHintFS:SetText("|cff9ca3afNo items in TRICKLE pool. Enable TRICKLE ON on the POST tab.|r")
            elseif not ah.IsOpen() then
                ui.tHintFS:SetText("|cff9ca3afOpen the Auction House to trickle post.|r")
            else
                ui.tHintFS:SetText(trickle.FormatBottomHint())
            end
        end
    end

    function ui.RefreshStatusOnly()
        local f = state.frame
        if not f or not f:IsShown() then return end
        if state.activeTab == "trickle" and ui.tStatusFS then
            ui.tStatusFS:SetText(trickle.FormatScanStatus(false))
            if not (state.pendingPost) and not trickle.PeekNextRow() and #(state.trickleRows or {}) > 0 and ah.IsOpen() then
                ui.tHintFS:SetText(trickle.FormatBottomHint())
            end
        elseif state.activeTab == "post" and ui.postSummaryFS then
            local rows = state.postRows or {}
            local sum = state.postSummary or { estDep = 0 }
            local allLiveFresh = (#rows > 0)
            local now = GetTime()
            for _, r in ipairs(rows) do
                if not r.checkedAt or (now - r.checkedAt) > 3600 then
                    allLiveFresh = false
                    break
                end
            end
            local staleTag = (#rows > 0 and ns.AreMatPricesStale and ns.AreMatPricesStale() and not allLiveFresh) and "  |cffffb84d[mat scan >1h stale]|r" or ""
            ui.postSummaryFS:SetText(string.format(
                "dep: %s · Cancels: %d · %s%s",
                util.FormatMoneyPlain(sum.estDep or 0),
                state.sessionCancels or 0,
                trickle.FormatScanStatus(true),
                staleTag
            ))
            local scanBusy = post.IsScanBusy()
            if ui.postHintFS and not state.pendingPost then
                if state.postStatusMsg and now < (state.postStatusUntil or 0) then
                    ui.postHintFS:SetText("|cff9ca3af" .. state.postStatusMsg .. "|r")
                elseif scanBusy then
                    ui.postHintFS:SetText(trickle.FormatScanStatus(true))
                end
            end
            if ui.postNextBtn and not state.pendingPost then
                if scanBusy then
                    ui.postNextBtn:SetText("SCANNING...")
                    ui.postNextBtn:SetEnabled(false)
                end
            end
        end
    end

    function ui.RefreshCancel()
        local f = state.frame
        if not f or not f:IsShown() then return end
        local db = util.EnsureDB()
        local sessionCancels = state.sessionCancels or 0

        ui.scopeBtn:SetText(db.cancelScope == "undercut" and "Scope: Undercut" or "Scope: All")
        ui.filterBtn:SetText(db.cancelFilter == "depleted" and "Filter: Bags = 0" or "Filter: All Mats")
        ui.cancelScrollBtn:SetText(state.cancelScrollOn and "Scroll: ON" or "Scroll: OFF")

        if state.cancelSubTab == "all" then
            ui.logView:Hide()
            ui.allView:Show()
            ui.skipBtn:Hide()
            ui.cancelBtn:SetText("Cancel Selected")
        else
            ui.allView:Hide()
            ui.logView:Show()
            ui.skipBtn:Show()
            ui.cancelBtn:SetText("Cancel")
        end

        -- Active-item preview banner
        local cur = cancel.CurrentRow()
        local b = ui.cancelBanner
        if state.cancelSubTab == "all" then
            local sel = nil
            if state.allSelectedID then
                for _, r in ipairs(state.ownedActive or {}) do
                    if r.auctionID == state.allSelectedID then
                        sel = r
                        break
                    end
                end
            end
            if sel then
                local meta = sel.itemID and util.GetMatMeta(sel.itemID) or { name = sel.link or "Item", color = "|cffffffff" }
                local snap = sel.itemID and state.market[sel.itemID] or nil
                local low = snap and snap.low or nil
                local lowStr = low and ("  |  Cheapest: " .. util.FormatMoneyPlain(low)) or ""
                b.icon:SetTexture(sel.itemID and util.SafeItemIcon(sel.itemID) or "Interface\\Icons\\INV_Misc_Coin_01")
                b.name:SetText(sel.link or (meta.color .. meta.name .. "|r"))
                b.details:SetText(string.format("Buyout: %s  |  Qty: %d  |  Time: %s%s",
                    util.FormatMoneyPlain(sel.unit), sel.quantity or 1, util.FormatTimeLeft(sel.timeLeftSeconds, sel.timeLeft), lowStr))
            else
                b.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
                b.name:SetText("|cffcbd5e1My Auctions|r")
                if not ah.IsOpen() then
                    b.details:SetText("|cff9ca3afOpen the Auction House to view owned auctions.|r")
                elseif state.cancelScanActive and state.cancelScanPhase == "owned" then
                    b.details:SetText("|cff38bdf8Scanning owned auctions...|r")
                elseif #(state.ownedActive or {}) > 0 then
                    b.details:SetText(string.format("Select an active auction below (%d active, %d sold).",
                        #(state.ownedActive or {}), #(state.ownedSold or {})))
                elseif state.ownedLoaded then
                    b.details:SetText(string.format("|cff9ca3afNo active auctions (%d sold pending mail).|r",
                        #(state.ownedSold or {})))
                else
                    b.details:SetText("|cff9ca3afLoading owned auctions...|r")
                end
            end
        elseif cur then
            b.icon:SetTexture(util.SafeItemIcon(cur.itemID))
            b.name:SetText(cur.link or (cur.color .. cur.name .. "|r"))
            local lowStr = cur.compLow and ("  |  Cheapest: " .. util.FormatMoneyPlain(cur.compLow)) or ""
            b.details:SetText(string.format("Buyout: %s  |  Qty: %d  |  Time: %s%s",
                util.FormatMoneyPlain(cur.unit), cur.qty, util.FormatTimeLeft(cur.timeLeftSeconds, cur.timeLeft), lowStr))
        else
            b.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
            b.name:SetText("|cff9ca3afNo active cancel row|r")
            if state.cancelScanActive then
                if state.cancelScanPhase == "owned" then
                    b.details:SetText("|cff38bdf8Scanning owned auctions...|r")
                elseif state.searchInflight and state.searchInflight.kind == "commodity" then
                    b.details:SetText(string.format("|cff38bdf8Checking %s (%d/%d)...|r",
                        util.GetMatMeta(state.searchInflight.itemID).name,
                        math.min((state.cancelScanDone or 0) + 1, math.max(1, state.cancelScanTotal or 1)),
                        math.max(1, state.cancelScanTotal or 1)))
                else
                    b.details:SetText(string.format("|cff38bdf8Scanning %d/%d...|r", state.cancelScanDone or 0, state.cancelScanTotal or 0))
                end
            elseif state.lastScanError and state.activeTab == "cancel" then
                b.details:SetText("|cffff5555" .. state.lastScanError .. " — click Scan Cancels to retry.|r")
            elseif state.cancelScanCompletedAt then
                local activeCount = #(state.ownedActive or {})
                local scopeStr = (db.cancelScope == "all") and "queued" or "undercut"
                local extra = ""
                if db.cancelFilter == "depleted" and (state.cancelScanFilteredOut or 0) > 0 then
                    extra = string.format("; %d hidden by Bags = 0", state.cancelScanFilteredOut)
                end
                b.details:SetText(string.format("|cff4ade80Scan complete — 0 %s found (%d active%s)|r", scopeStr, activeCount, extra))
            else
                b.details:SetText("Click Scan Cancels to check undercut mats.")
            end
        end

        -- Cancel Log rows
        if state.cancelSubTab == "log" then
            local startIdx = math.max(1, (state.cancelPointer or 1) - 3)
            for i = 1, LOG_VISIBLE do
                local rf = ui.logRowFrames[i]
                local qIdx = startIdx + i - 1
                local r = state.cancelQueue[qIdx]
                if r then
                    if r.state == "canceling" or (r.state == "pending" and r.isUndercut) then
                        rf.dot:SetVertexColor(0.95, 0.30, 0.30, 1)
                    elseif r.state == "pending" then
                        rf.dot:SetVertexColor(1.0, 0.72, 0.20, 1)
                    else
                        rf.dot:SetVertexColor(0.50, 0.54, 0.58, 0.8)
                    end
                    rf.itemFS:SetText(r.color .. r.name .. "|r")
                    rf.buyoutFS:SetText(util.FormatMoneyPlain(r.unit))
                    rf.qtyFS:SetText(tostring(r.qty))
                    rf.sellerFS:SetText(r.seller or "?")
                    local infoCol = "|cffcbd5e1"
                    if r.state == "canceling" then infoCol = "|cffff5555"
                    elseif r.state == "canceled" then infoCol = "|cff4ade80"
                    elseif r.state == "skipped" or r.state == "sold" then infoCol = "|cff9ca3af"
                    elseif r.isUndercut then infoCol = "|cffff9f43" end
                    rf.infoFS:SetText(infoCol .. r.info .. "|r")
                    if cur == r then
                        rf:SetBackdropColor(0.18, 0.14, 0.12, 0.96)
                        rf:SetBackdropBorderColor(0.95, 0.45, 0.28, 0.95)
                    else
                        rf:SetBackdropColor((i % 2 == 0) and 0.08 or 0.06, 0.09, 0.12, 0.85)
                        rf:SetBackdropBorderColor(0.12, 0.20, 0.24, 0.4)
                    end
                    rf:Show()
                else
                    rf:Hide()
                end
            end
        else
            -- My Auctions view (reuses POST's owned value summary after 5% AH cut)
            local owned = ah.GetOwnedValueSummary()

            local combined = {}
            for _, r in ipairs(state.ownedActive) do
                table.insert(combined, r)
            end
            for _, s in ipairs(state.ownedSold) do
                table.insert(combined, {
                    auctionID = s.auctionID,
                    itemID = s.itemID,
                    link = s.link,
                    quantity = s.quantity,
                    unit = s.unit,
                    net = s.net,
                    timeLeftSeconds = s.timeLeftSeconds,
                    timeLeft = s.timeLeft,
                    isSold = true,
                })
            end
            local maxOffset = math.max(0, #combined - ALL_VISIBLE)
            local offset = math.max(0, math.min(maxOffset, state.allScrollOffset or 0))
            state.allScrollOffset = offset
            local scrollHint = ""
            if #combined > ALL_VISIBLE then
                scrollHint = string.format("  ·  showing %d-%d of %d", offset + 1, math.min(#combined, offset + ALL_VISIBLE), #combined)
            end
            ui.soldSummaryFS:SetText(string.format(
                "TOTAL SOLD: |cff4ade80%s|r (%d sold)  ·  ACTIVE: |cff38bdf8~%s|r (%d active)  |cff9ca3af(after 5%% cut)|r%s",
                util.FormatMoneyPlain(owned.soldNet), owned.soldCount,
                util.FormatMoneyPlain(owned.activeNet), owned.activeCount,
                scrollHint
            ))

            for i = 1, ALL_VISIBLE do
                local rf = ui.allRowFrames[i]
                local r = combined[offset + i]
                if r then
                    rf.row = r
                    local meta = r.itemID and util.GetMatMeta(r.itemID) or { name = r.link or "Item", color = "|cffffffff" }
                    rf.itemFS:SetText(r.link or (meta.color .. meta.name .. "|r"))
                    rf.qtyFS:SetText(tostring(r.quantity or 1))
                    if r.isSold then
                        rf.mineFS:SetText(util.FormatMoneyPlain(r.unit))
                        rf.lowFS:SetText("|cff4ade80+" .. util.FormatMoneyPlain(r.net) .. "|r")
                        rf.timeFS:SetText(util.FormatTimeLeft(r.timeLeftSeconds, r.timeLeft))
                        rf.statusFS:SetText("|cff4ade80SOLD|r")
                    else
                        local snap = r.itemID and state.market[r.itemID] or nil
                        local low = snap and snap.low or nil
                        rf.mineFS:SetText(util.FormatMoneyPlain(r.unit))
                        rf.lowFS:SetText(low and util.FormatMoneyPlain(low) or "|cff9ca3af...|r")
                        rf.timeFS:SetText(util.FormatTimeLeft(r.timeLeftSeconds, r.timeLeft))
                        if low and r.unit and low < r.unit then
                            local cnt = ah.GetCheaperCount(r.itemID, r.unit)
                            rf.statusFS:SetText("|cffff5555UNDERCUT (" .. util.FormatCount(cnt) .. ")|r")
                        elseif low then
                            rf.statusFS:SetText("|cff4ade80cheapest|r")
                        elseif state.cancelScanActive then
                            rf.statusFS:SetText("|cff9ca3afchecking...|r")
                        else
                            rf.statusFS:SetText("|cff9ca3afnot checked|r")
                        end
                    end
                    if not r.isSold and state.allSelectedID == r.auctionID then
                        rf:SetBackdropBorderColor(0.28, 0.85, 0.88, 1.0)
                    else
                        rf:SetBackdropBorderColor(0.12, 0.20, 0.24, 0.4)
                    end
                    rf:Show()
                else
                    rf.row = nil
                    rf:Hide()
                end
            end
        end

        -- Progress bar & session cancels
        local totalInit = state.cancelTotalInitial or 0
        local done = state.cancelDoneCount or 0
        local left = math.max(0, totalInit - done)
        ui.cancelProgBar:SetMinMaxValues(0, math.max(1, totalInit))
        ui.cancelProgBar:SetValue(math.min(done, math.max(1, totalInit)))
        local msg
        if state.cancelStatusMsg and GetTime() < (state.cancelStatusUntil or 0) then
            msg = "|cffffd700" .. state.cancelStatusMsg .. "|r"
        elseif state.cancelScanActive then
            if state.cancelScanPhase == "owned" then
                msg = "Scanning owned auctions..."
            else
                msg = string.format("Scanning %d / %d...", state.cancelScanDone, state.cancelScanTotal)
            end
        elseif totalInit == 0 then
            msg = string.format("Ready: 0 left  ·  Session Cancels: %d", sessionCancels)
        elseif left > 0 then
            msg = string.format("Canceling %d / %d (%d left)  ·  Session Cancels: %d", done, totalInit, left, sessionCancels)
        else
            msg = string.format("Done — 0 left  ·  Session Cancels: %d", sessionCancels)
        end
        ui.cancelBottomBar:SetBackdropBorderColor(0.18, 0.50, 0.56, 0.85)
        ui.cancelProgText:SetText(msg)

        ui.skipBtn:SetEnabled(cur ~= nil and state.cancelSubTab == "log")
        local cancelLockReady = (not ah.IsOpen()) or ah.IsCancelThrottleReady()
        if state.cancelSubTab == "all" then
            ui.cancelBtn:SetText((state.allSelectedID and not cancelLockReady) and "Wait..." or "Cancel Selected")
            ui.cancelBtn:SetEnabled(state.allSelectedID ~= nil and ah.IsOpen())
        else
            ui.cancelBtn:SetText((cur and not cancelLockReady) and "Wait..." or "Cancel")
            ui.cancelBtn:SetEnabled(cur ~= nil and ah.IsOpen())
        end
    end

    function ui.RefreshAll()
        local f = state.frame
        if not f or not f:IsShown() then return end
        if ui.autoOpenCheck then
            ui.autoOpenCheck:SetChecked(util.EnsureDB().autoOpenOnAH and true or false)
        end
        ui.tabPost:UnlockHighlight()
        ui.tabTrickle:UnlockHighlight()
        ui.tabCancel:UnlockHighlight()
        ui.tabMyAuctions:UnlockHighlight()
        ui.postPanel:Hide()
        ui.tricklePanel:Hide()
        ui.cancelPanel:Hide()
        if state.activeTab == "cancel" then
            if state.cancelSubTab == "all" then
                ui.tabMyAuctions:LockHighlight()
            else
                ui.tabCancel:LockHighlight()
            end
            ui.cancelPanel:Show()
            ui.RefreshCancel()
        elseif state.activeTab == "trickle" then
            ui.tabTrickle:LockHighlight()
            ui.tricklePanel:Show()
            ui.RefreshTrickle()
        else
            ui.tabPost:LockHighlight()
            ui.postPanel:Show()
            ui.RefreshPost()
        end
        UpdateScrollOverride()
    end

    function ui.ToggleWindow(tab)
        local f = ui.BuildFrame()
        if tab == "post" or tab == "trickle" or tab == "cancel" or tab == "myauctions" then
            if not f:IsShown() then
                if tab == "myauctions" then
                    state.activeTab = "cancel"
                    state.cancelSubTab = "all"
                elseif tab == "cancel" then
                    state.activeTab = "cancel"
                    state.cancelSubTab = "log"
                else
                    state.activeTab = tab
                end
                if tab ~= "trickle" then
                    trickle.StopAutoTimer()
                    ah.PurgeSource("trickle")
                end
                f:Show()
            else
                ui.SetTab(tab)
            end
            return
        end
        if f:IsShown() then
            f:Hide()
        else
            f:Show()
        end
    end
    ns.ToggleAuctionFrame = ui.ToggleWindow

    function ui.EnsureAHButton()
        if not AuctionHouseFrame then return end
        if not state.launchBtn then
            local btn = CreateBackdropFrame("Button", "SalvagerTrackerAuctionEdgeBtn", AuctionHouseFrame)
            btn:SetSize(84, 22)
            MakeDarkBackdrop(btn, 0.08, 0.14, 0.17, 0.94, 0.18, 0.62, 0.66, 0.9)
            local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            lbl:SetPoint("CENTER")
            lbl:SetText("|cff2dd4bfAuctioning|r")
            btn:SetScript("OnClick", function() ui.ToggleWindow() end)
            btn:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText("DE Suite Auctioning", 1, 1, 1)
                GameTooltip:AddLine("Click: Toggle POST / TRICKLE / CANCEL window", 0.9, 0.9, 0.9)
                GameTooltip:AddLine("Slash: /dsa or /sta [post||trickle||cancel||reset]", 0.7, 0.7, 0.7)
                GameTooltip:Show()
            end)
            btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
            state.launchBtn = btn
        end
        state.launchBtn:ClearAllPoints()
        state.launchBtn:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", -34, 2)
        state.launchBtn:SetFrameLevel((AuctionHouseFrame:GetFrameLevel() or 1) + 10)
        state.launchBtn:Show()
    end
end

-- =============================================================================
-- Event Wiring & Public Hooks
-- =============================================================================
do
    ns.IsAuctioningBusy = function()
        return (state.searchInflight ~= nil or state.pendingPost ~= nil or #state.inflightCancels > 0) and true or false
    end

    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGIN")
    ev:RegisterEvent("AUCTION_HOUSE_SHOW")
    ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
    ev:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
    ev:RegisterEvent("OWNED_AUCTIONS_UPDATED")
    ev:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
    ev:RegisterEvent("AUCTION_HOUSE_POST_ERROR")
    ev:RegisterEvent("AUCTION_CANCELED")
    ev:RegisterEvent("AUCTION_HOUSE_SHOW_ERROR")
    ev:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    ev:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    ev:RegisterEvent("BAG_UPDATE_DELAYED")
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")

    ev:SetScript("OnEvent", function(_, event, arg1)
        if event == "PLAYER_LOGIN" then
            util.EnsureDB()
            if ns.matScanHooks then
                table.insert(ns.matScanHooks, function(reason)
                    if reason == "start" then
                        if state.activeTab == "trickle" and state.trickleNextAt then
                            state.trickleNextAt = math.max(state.trickleNextAt, GetTime() + 2)
                        end
                        ui.RefreshStatusOnly()
                    elseif reason == "done" then
                        if state.frame and state.frame:IsShown() then
                            if state.activeTab == "trickle" then
                                state.dirtyTabs.trickle = false
                                state.dirtyTabs.post = true
                                trickle.RebuildRows()
                            elseif state.activeTab == "post" then
                                state.dirtyTabs.post = false
                                state.dirtyTabs.trickle = true
                                post.RebuildRows()
                            else
                                state.dirtyTabs.post = true
                                state.dirtyTabs.trickle = true
                            end
                        else
                            state.dirtyTabs.post = true
                            state.dirtyTabs.trickle = true
                        end
                        if state.activeTab == "trickle" and util.EnsureDB().trickleAutoCheck and ah.IsOpen() and state.frame and state.frame:IsShown() then
                            if not state.trickleAutoTimer then
                                trickle.StartAutoTimer()
                            elseif not state.searchInflight and #state.searchQueue == 0 and (state.trickleNextAt or 0) <= GetTime() then
                                state.trickleNextAt = GetTime() + 1
                            end
                        end
                        ui.RefreshAll()
                        ah.PumpSearchQueue()
                    end
                end)
            end
        elseif event == "AUCTION_HOUSE_SHOW" then
            state.ahOpen = true
            post.ResetAutoHold()
            wipe(state.depositCache)
            ui.EnsureAHButton()
            local wasShown = state.frame and state.frame:IsShown()
            if util.EnsureDB().autoOpenOnAH and not util.InCombat() and not wasShown then
                ui.BuildFrame():Show()
            elseif wasShown then
                if state.activeTab == "trickle" then
                    state.dirtyTabs.trickle = false
                    state.dirtyTabs.post = true
                    trickle.RebuildRows()
                    trickle.StartAutoTimer()
                    ui.RefreshAll()
                elseif state.activeTab == "post" then
                    state.dirtyTabs.trickle = true
                    if not post.EnsureAutoScanOnOpen() then
                        state.dirtyTabs.post = false
                        ui.RefreshAll()
                    else
                        state.dirtyTabs.post = false
                    end
                else
                    state.dirtyTabs.post = true
                    state.dirtyTabs.trickle = true
                    ui.RefreshAll()
                end
            end
        elseif event == "AUCTION_HOUSE_CLOSED" then
            state.ahOpen = false
            state.postAutoScanned = false
            ah.ClearSearchQueue()
            trickle.StopAutoTimer()
            ui.ClearScrollOverride()
            if state.postOwnedTimer then
                state.postOwnedTimer:Cancel()
                state.postOwnedTimer = nil
            end
            cancel.CancelSettleTimer()
            if state.ownedFullTimer then
                state.ownedFullTimer:Cancel()
                state.ownedFullTimer = nil
            end
            state.dirtyTabs = { post = false, trickle = false, cancel = false }
            state.pendingPost = nil
            state.postBusyUntil = 0
            state.postReadPauseUntil = 0
            state.postQtyOverride = {}
            post.ResetAutoHold()
            state.justPosted = {}
            state.trickleSessionItems = {}
            state.cancelScanActive = false
            state.cancelScanPhase = nil
            state.cancelScanPending = {}
            state.inflightCancels = {}
            state.ownedLoaded = false
            state.ownedFull = false
            state.ownedReadAt = 0
            state.ownedActive = {}
            state.ownedActiveByID = {}
            state.ownedSold = {}
            state.ownedByItem = {}
            state.cancelQueue = {}
            state.cancelPointer = 1
            state.cancelTotalInitial = 0
            state.cancelDoneCount = 0
            state.cancelScanCompletedAt = nil
            state.cancelScanFilteredOut = 0
            state.allSelectedID = nil
            state.allScrollOffset = 0
            state.sessionCancels = 0
            if state.launchBtn then state.launchBtn:Hide() end
            if state.frame and state.frame:IsShown() then
                state.frame:Hide()
            else
                ui.RefreshAll()
            end
        elseif event == "PLAYER_REGEN_DISABLED" then
            trickle.StopAutoTimer()
            ah.PurgeSource("trickle")
            ui.ClearScrollOverride()
        elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
            local now = GetTime()
            state.notReadySince = nil
            state.stuckWait = A.STUCK_FIRST
            -- Clear drop rest if at least DROP_CLEAR_MIN_SEC has passed since last drop
            if state.dropRestUntil and state.dropRestUntil > 0 then
                if (now - (state.lastDropAt or 0)) >= A.DROP_CLEAR_MIN_SEC then
                    state.dropRestUntil = 0
                    state.throttleRetryAt = nil
                end
            else
                state.throttleRetryAt = nil
            end
            -- Clear transient lock-wait notices immediately so progress text restores cleanly
            if state.cancelStatusMsg then
                state.cancelStatusMsg = nil
                state.cancelStatusUntil = 0
            end
            if state.postStatusMsg then
                state.postStatusMsg = nil
                state.postStatusUntil = 0
            end
            -- Never pump leftover TRICKLE reads when not on TRICKLE tab
            if state.activeTab ~= "trickle" then
                ah.PurgeSource("trickle")
            end
            if #state.searchQueue > 0 then
                ah.PumpSearchQueue()
            end
            if state.frame and state.frame:IsShown() then
                if state.activeTab == "cancel" then
                    ui.RefreshCancel()
                else
                    ui.RefreshAll()
                end
            end
        elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
            local now = GetTime()
            local backToBack = (now - (state.lastDropAt or 0)) < A.DROP_ESCALATE_WINDOW_SEC
            local rest = backToBack and A.DROP_REST_ESCALATED_SEC or A.DROP_REST_SEC
            state.lastDropAt = now
            state.dropRestUntil = now + rest
            state.throttleRetryAt = state.dropRestUntil
            state.stuckWait = math.min(A.STUCK_MAX, ((state.stuckWait or A.STUCK_FIRST) < 2) and 2 or ((state.stuckWait or A.STUCK_FIRST) * 2))
            ui.RefreshStatusOnly()
        elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
            local itemID = arg1
            if not itemID then return end
            if not util.IsTrackedMat(itemID) and not (state.searchInflight and state.searchInflight.kind == "commodity" and state.searchInflight.itemID == itemID) then
                return
            end
            local snap, status = ah.ReadCommodityResults(itemID)
            if status == "ok" and snap then
                if snap.low and snap.low > 0 then
                    post.ReevaluateAutoHold(itemID, snap.low)
                end
                local jp = state.justPosted[itemID]
                if jp and (GetTime() - jp.at) >= A.FRESH_MIN then
                    jp.gotMarket = true
                    if jp.gotOwned then
                        state.justPosted[itemID] = nil
                        if state.activeTab == "trickle" then
                            -- Push next auto-check forward by a full interval once verify completes
                            state.trickleNextAt = GetTime() + (util.EnsureDB().trickleInterval or 15)
                        end
                    end
                end
                ah.FinishInflight(itemID, true, "commodity")
                if state.frame and state.frame:IsShown() then
                    if state.activeTab == "post" then
                        state.dirtyTabs.post = false
                        state.dirtyTabs.trickle = true
                        post.RebuildRows()
                    elseif state.activeTab == "trickle" then
                        state.dirtyTabs.trickle = false
                        state.dirtyTabs.post = true
                        trickle.RebuildRows()
                    else
                        state.dirtyTabs.post = true
                        state.dirtyTabs.trickle = true
                        if not state.cancelScanActive then
                            -- Keep Cancel Log prices updated without resetting user pointer
                            for _, r in ipairs(state.cancelQueue) do
                                if r.itemID == itemID and r.state == "pending" then
                                    r.compLow = snap.low
                                    r.seller = snap.seller or "?"
                                    r.isUndercut = (snap.low ~= nil and r.unit ~= nil and snap.low < r.unit)
                                    r.cheaperCount = r.isUndercut and ah.GetCheaperCount(itemID, r.unit) or 0
                                    r.info = r.isUndercut and "You've been undercut." or "Lowest (not undercut)."
                                end
                            end
                        end
                    end
                else
                    state.dirtyTabs.post = true
                    state.dirtyTabs.trickle = true
                end
                ui.RefreshAll()
            elseif status == "empty" then
                state.market[itemID] = {
                    low = nil,
                    seller = "?",
                    totalUnits = 0,
                    tiers = {},
                    at = GetTime(),
                    ts = time(),
                    hasOwn = false,
                }
                state.refreshSentAt[itemID] = nil
                local jp = state.justPosted[itemID]
                if jp and (GetTime() - jp.at) >= A.FRESH_MIN then
                    jp.gotMarket = true
                    if jp.gotOwned then
                        state.justPosted[itemID] = nil
                        if state.activeTab == "trickle" then
                            state.trickleNextAt = GetTime() + (util.EnsureDB().trickleInterval or 15)
                        end
                    end
                end
                ah.FinishInflight(itemID, true, "commodity")
                if state.frame and state.frame:IsShown() then
                    if state.activeTab == "post" then
                        state.dirtyTabs.post = false
                        state.dirtyTabs.trickle = true
                        post.RebuildRows()
                    elseif state.activeTab == "trickle" then
                        state.dirtyTabs.trickle = false
                        state.dirtyTabs.post = true
                        trickle.RebuildRows()
                    else
                        state.dirtyTabs.post = true
                        state.dirtyTabs.trickle = true
                        if not state.cancelScanActive then
                            for _, r in ipairs(state.cancelQueue) do
                                if r.itemID == itemID and r.state == "pending" then
                                    r.compLow = nil
                                    r.seller = "?"
                                    r.isUndercut = false
                                    r.cheaperCount = 0
                                    r.info = "Lowest (not undercut)."
                                end
                            end
                        end
                    end
                else
                    state.dirtyTabs.post = true
                    state.dirtyTabs.trickle = true
                end
                ui.RefreshAll()
            end
        elseif event == "OWNED_AUCTIONS_UPDATED" then
            ah.RebuildOwned()
            local anyVerifyDone = false
            for id, jp in pairs(state.justPosted) do
                if (GetTime() - jp.at) >= A.FRESH_MIN then
                    jp.gotOwned = true
                    if jp.gotMarket then
                        state.justPosted[id] = nil
                        anyVerifyDone = true
                    end
                end
            end
            if anyVerifyDone then
                state.trickleNextAt = GetTime() + (util.EnsureDB().trickleInterval or 15)
            end
            if state.searchInflight and state.searchInflight.kind == "owned" then
                ah.FinishInflight(nil, true, "owned")
            end
            if state.cancelScanActive and (state.cancelScanPhase == "owned" or not next(state.cancelScanPending)) then
                if state.ownedFull then
                    cancel.QueueOwnedRefreshes()
                elseif C_Timer and C_Timer.NewTimer then
                    if not state.ownedFullTimer then
                        state.ownedFullTimer = C_Timer.NewTimer(A.OWNED_FULL_FALLBACK_SEC, function()
                            state.ownedFullTimer = nil
                            if ah.IsOpen() and state.cancelScanActive and (state.cancelScanPhase == "owned" or not next(state.cancelScanPending)) then
                                cancel.QueueOwnedRefreshes()
                            end
                        end)
                    end
                else
                    cancel.QueueOwnedRefreshes()
                end
            elseif state.ownedFull and #(state.ownedActive or {}) == 0 and #state.cancelQueue > 0 then
                local kept = {}
                for _, r in ipairs(state.cancelQueue) do
                    if r.state ~= "canceling" then
                        table.insert(kept, r)
                    end
                end
                state.cancelQueue = kept
                state.cancelPointer = math.min(state.cancelPointer or 1, math.max(1, #kept + 1))
                state.cancelTotalInitial = #kept
                state.cancelDoneCount = math.min(state.cancelDoneCount or 0, #kept)
            end
            if state.frame and state.frame:IsShown() then
                if state.activeTab == "post" then
                    state.dirtyTabs.post = false
                    state.dirtyTabs.trickle = true
                    post.RebuildRows()
                elseif state.activeTab == "trickle" then
                    state.dirtyTabs.trickle = false
                    state.dirtyTabs.post = true
                    trickle.RebuildRows()
                else
                    state.dirtyTabs.post = true
                    state.dirtyTabs.trickle = true
                end
            else
                state.dirtyTabs.post = true
                state.dirtyTabs.trickle = true
            end
            ui.RefreshAll()
        elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
            local p = state.pendingPost
            state.pendingPost = nil
            state.postBusyUntil = 0
            state.postReadPauseUntil = 0
            state.postStatusMsg = nil
            state.postStatusUntil = 0
            if p and p.itemID then
                local now = GetTime()
                state.lastPostedAt[p.itemID] = now
                state.justPosted[p.itemID] = {
                    price = p.unitPrice,
                    qty = p.qty,
                    at = now,
                    gotOwned = false,
                    gotMarket = false,
                }
                -- Push next background cycle forward by a full trickleInterval (only if on TRICKLE)
                if state.activeTab == "trickle" then
                    state.trickleNextAt = now + (util.EnsureDB().trickleInterval or 15)
                end
                if state.postSelected == p.itemID then state.postSelected = nil end
                if p.fromTab == "post" then
                    state.postQtyOverride[p.itemID] = nil
                end
                if ah.IsOpen() and state.activeTab == "trickle" then
                    -- Serialize commodity refresh + owned query through the single throttle lock
                    ah.QueueSearch(p.itemID, "verify", true, true, "trickle")
                    ah.QueueOwned("verify", true, "trickle")
                elseif p.fromTab == "post" and ah.IsOpen() and C_Timer and C_Timer.NewTimer then
                    -- Debounce owned refresh after POST bursts so rapid clicks aren't stalled by the AH lock
                    if state.postOwnedTimer then state.postOwnedTimer:Cancel() end
                    state.postOwnedTimer = C_Timer.NewTimer(1.5, function()
                        state.postOwnedTimer = nil
                        if ah.IsOpen() and not state.pendingPost and not state.cancelScanActive then
                            ah.QueueOwned("post_refresh", false, "post")
                        end
                    end)
                end
            end
            if state.activeTab == "trickle" then
                trickle.RebuildRows()
            elseif state.activeTab == "post" then
                post.RebuildRows()
            end
            ui.RefreshAll()
        elseif event == "AUCTION_HOUSE_POST_ERROR" then
            if state.pendingPost then
                state.pendingPost = nil
                state.postBusyUntil = 0
                state.postReadPauseUntil = 0
                state.postStatusMsg = nil
                state.postStatusUntil = 0
                if state.activeTab == "trickle" then
                    trickle.RebuildRows()
                elseif state.activeTab == "post" then
                    post.RebuildRows()
                end
                ui.RefreshAll()
            end
        elseif event == "AUCTION_CANCELED" then
            local canceledID = (type(arg1) == "number" and arg1 > 0) and arg1 or nil
            local matched = false
            local removedID = nil
            if canceledID then
                -- Strictly match inflightCancels & cancelQueue by auctionID (never index/price/qty)
                for i = #state.inflightCancels, 1, -1 do
                    local entry = state.inflightCancels[i]
                    if entry.auctionID == canceledID then
                        table.remove(state.inflightCancels, i)
                        if entry.row and entry.row.state == "canceling" then
                            entry.row.state = "canceled"
                            entry.row.info = "Canceled."
                        end
                        matched = true
                        removedID = canceledID
                        break
                    end
                end
                if not matched then
                    for _, r in ipairs(state.cancelQueue) do
                        if r.auctionID == canceledID and r.state == "canceling" then
                            r.state = "canceled"
                            r.info = "Canceled."
                            matched = true
                            removedID = canceledID
                            break
                        end
                    end
                end
            elseif (GetTime() - (state.lastCancelSent or 0)) < A.CANCEL_FRESH_SEC and #state.inflightCancels > 0 then
                -- Defensive fallback only if event supplies no auctionID
                local entry = table.remove(state.inflightCancels, 1)
                if entry then
                    removedID = entry.auctionID
                    if entry.row and entry.row.state == "canceling" then
                        entry.row.state = "canceled"
                        entry.row.info = "Canceled."
                    end
                end
            end
            -- Guard Forever 16001 false-positive AUCTION_CANCELED from commodity buys
            local ours = matched or ((GetTime() - (state.lastCancelSent or 0)) < A.CANCEL_FRESH_SEC)
            local cancelVisible = state.frame and state.frame:IsShown() and state.activeTab == "cancel"
            if ours then
                -- Update owned rows locally and debounce a single settle refresh instead of querying per cancel
                if removedID then
                    ah.RemoveOwnedLocal(removedID)
                elseif canceledID and matched then
                    ah.RemoveOwnedLocal(canceledID)
                end
                state.dirtyTabs.post = true
                state.dirtyTabs.trickle = true
                cancel.ScheduleSettleRefresh()
            elseif cancelVisible and ah.IsOpen() then
                cancel.CancelSettleTimer()
                ah.QueueOwned("cancel_refresh", true, "cancel")
            end
            ui.RefreshAll()
        elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
            local errCode = arg1
            if state.pendingPost then
                state.pendingPost = nil
                state.postBusyUntil = 0
                state.postReadPauseUntil = 0
            end
            if errCode == A.ITEM_NOT_FOUND_ERR and #state.inflightCancels > 0 then
                -- Only mark an inflight entry whose auctionID is confirmed gone (never blind FIFO pop)
                for i = #state.inflightCancels, 1, -1 do
                    local entry = state.inflightCancels[i]
                    local still, why = ah.StillListed(entry.auctionID)
                    if not still then
                        table.remove(state.inflightCancels, i)
                        ah.RemoveOwnedLocal(entry.auctionID)
                        if entry.row then
                            entry.row.state = (why == "sold") and "sold" or "canceled"
                            entry.row.info = (why == "sold") and "Already sold." or "Already gone."
                        end
                        break
                    end
                end
                cancel.CancelSettleTimer()
                if ah.IsOpen() then ah.QueueOwned("cancel_refresh", true, "cancel") end
            end
            ui.RefreshAll()
        elseif event == "BAG_UPDATE_DELAYED" then
            if state.frame and state.frame:IsShown() then
                if state.activeTab == "post" then
                    state.dirtyTabs.post = false
                    state.dirtyTabs.trickle = true
                    post.RebuildRows()
                elseif state.activeTab == "trickle" then
                    state.dirtyTabs.trickle = false
                    state.dirtyTabs.post = true
                    trickle.RebuildRows()
                else
                    state.dirtyTabs.post = true
                    state.dirtyTabs.trickle = true
                end
                ui.RefreshAll()
            else
                state.dirtyTabs.post = true
                state.dirtyTabs.trickle = true
            end
        end
    end)

    -- Expose slash command /sta
    SLASH_SALVAGERAUCTION1 = "/sta"
    SLASH_SALVAGERAUCTION2 = "/dsa"
    SLASH_SALVAGERAUCTION3 = "/dsah"
    SlashCmdList["SALVAGERAUCTION"] = function(msg)
        local cmd = (tostring(msg or ""):match("^%s*(%S+)") or ""):lower()
        if cmd == "post" then
            ui.ToggleWindow("post")
        elseif cmd == "trickle" then
            ui.ToggleWindow("trickle")
        elseif cmd == "cancel" then
            ui.ToggleWindow("cancel")
        elseif cmd == "reset" then
            state.sessionCancels = 0
            ui.RefreshAll()
            util.Print("Session cancel counter reset.")
        else
            ui.ToggleWindow()
        end
    end
end
