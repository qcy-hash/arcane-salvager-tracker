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
    return (type(ver) == "string" and ver ~= "") and ver or "4.3.2"
end

local GUIDE_VERSION = GetAddonVersion()

local GUIDE_SECTIONS = {
    {
        id = "start",
        label = "Quick Start",
        body =
[[|cffffd1001. Overview|r
|cffffffffArcane Salvager Tracker is a standalone addon for scanning live enchanting material prices at the Auction House, spotting [HOLD] and [SELL!] market opportunities, automating Uncommon gear disenchanting and AH mail looting, timing 15-minute Arcane Salvager batches, tracking real profit, and transferring banked mats.|r

|cffffd1002. Three-Step Setup|r
|cff00ff00Step 1 — Open the Window|r
Type |cffffd700/st|r or |cffffd700/salvager|r in chat (or |cffffd700Left-Click|r the floating |cffffffffSalvager Tracker|r button docked to the Auction House frame) to open or close the main tracker.

|cff00ff00Step 2 — Scan Live Material Prices (Scan Mats)|r
Open the Auction House and click |cffffd700Scan Mats|r in the top-right corner (or |cffffd700Right-Click|r the floating AH launcher button). This queries all 24 enchanting materials directly on the AH, populates Market Prices, feeds craft costs, and records price history.
  • If prices are missing or older than |cffffd7001 hour|r, |cffffd700Scan Mats|r pulses with a subtle gold glow as a reminder to re-scan.

|cff00ff00Step 3 — Sync Your Bank|r
Open your Bank (and Reagent Bank if available) once so Salvager Tracker caches your stored materials for |cffffffffBanked Mats Value|r, |cff00ff00BANK SELL REMINDER|r alerts, and two-way bank transfers.

|cffffd1003. Floating AH Launcher Button|r
When the Auction House frame opens, a draggable |cffffffffSalvager Tracker|r button docks along its edge (drag to move; position saves automatically):
  • |cffffd700Left-Click|r: Toggle the main Salvager Tracker window
  • |cffffd700Right-Click|r: Start or stop |cffffffffScan Mats|r

|cffffd1004. Optional Companion Addons|r
Everything works standalone without external addons, with optional integrations if installed:
  • |cffffffffAuctionator|r (optional): Fallback price source & daily Price History backfill
  • |cffffffffTradeSkillMaster / TSM|r (optional): 14-day |cffffffffdbmarket|r / |cffffffffdbhistorical|r baselines & TSM Mail compatibility
  • |cffffffffDisenchant Helper|r (optional): Compatible alongside bag-diff batch tracking]]
    },
    {
        id = "prices",
        label = "Prices",
        body =
[[|cffffd100Built-In 24-Material Scan (Scan Mats)|r
|cffffffffScan Mats|r queries all 24 enchanting materials directly from the Auction House and computes each item's price using the |cffffd700lowest 10% average|r while ignoring single-unit bait auctions. Auctionator or TSM prices act as optional fallbacks between scans.

|cffffd100Baseline Priority|r
Each material's live AH price is compared against the first available baseline:
  |cffffd7001.|r Custom |cffffffff/st target|r override
  |cffffd7002.|r TSM |cffffffffdbmarket|r (14-day)
  |cffffd7003.|r TSM |cffffffffdbhistorical|r
  |cffffd7004.|r Saved rolling average

|cffffd100AH Price Color Signals|r
  • |cffff3333Red   [HOLD -XX%]|r  (|cffffffff<= 85%|r of baseline): Consider banking mats and waiting for a rebound.
  • |cffffcc00Yellow|r            (|cffffffff86% – 99%|r): Below baseline.
  • |cffffffffWhite|r             (|cffffffff100% – 119%|r): At or above baseline.
  • |cff00ff00Green [SELL! +XX%]|r (|cffffffff>= 120%|r of baseline): Plays an alert sound and prints a spike alert in chat if you own that mat in your bags or bank.

|cffffd100Tooltips & Price History Graph|r
  • |cffffd700Material Row Hover|r: Shows |cff55ccffBaseline|r price, source label (TSM dbmarket / TSM dbhistorical / Rolling Avg / Custom), and signed |cffffffff% vs. Baseline|r (or |cff888888Baseline: N/A|r).
  • |cffffd700Signal Badge Hover|r: Shows live price vs. baseline, silver and % delta, trigger rule, and Bags/Bank owned counts.
  • |cffffd700Click Any Material Name|r: Opens the interactive |cffffffffPrice History Graph|r (|cffffd7007 days / 30 days / All|r, Auctionator daily backfill, Latest/Avg/Low/High/Change %, cyan baseline line, point hover values, and native WoW/TSM/Auctionator item tooltip on the header).

|cffffd100Right Column Summary & Bank Alerts|r
  • |cffffd700Craft Cost|r: Live Arcane Salvager cost (|cffffffff2x Vision Dust + 1x Lesser Nether Essence|r).
  • |cffffd700Banked Mats Value|r: Total gross and post-5% AH value of cached bank mats (hover for an itemized breakdown).
  • |cff00ff00BANK SELL REMINDER|r: Banner and login alert listing banked mats currently priced above baseline (displays |cff00ff00+<1%|r for small gains under 1%).]]
    },
    {
        id = "demail",
        label = "DE / Mail",
        body =
[[|cffffd100Opening DE / Mail|r
Click the |cffffd700DE / Mail|r button in the main tab bar or type |cffffd700/st de|r to open the standalone Disenchant Queue and Smart AH Mail Opener window.

|cffffd100Auto-Queue & Protections|r
  • |cffffd700Uncommon Gear Queue (iLvl 26–65)|r: Automatically scans your bags for disenchantable Uncommon Armor and Weapons, showing item name, iLvl, and estimated DE value.
  • |cffffd700Equipment Manager Protection|r: Any item saved in an Equipment Manager set is skipped automatically.
  • |cffffd700Built-In & Learned Blacklist|r: Known non-disenchantable items are skipped automatically, and any item that fails disenchanting is learned and saved permanently so it never clogs your queue again.
  • |cffffd700Never DE List|r: |cffffd700Right-Click|r any queued row to add it to your persistent Never DE list. Click |cffffffffNever List|r to review, remove, or clear entries.
  • |cffffd700Arcane Salvager Buff Lock|r: During an active |cffffffffBatch Session|r, keep |cffffffffLock without Arcane Salvager buff|r checked to disable the Disenchant button whenever the buff is missing (casual DE stays unlocked when Batch is off).
  • |cffffd700Click or Scroll to Disenchant|r: Click the Disenchant button or enable |cffffffffScroll to Disenchant|r to cast Disenchant by scrolling your mouse wheel over the window (extra ticks are ignored while casting).

|cffffd100Smart AH Mail Opener|r
|cffffd100Tip:|r Leave mailbox open, press |cffffd100Open Bought Mail|r, then disenchant.
  • |cffffd700Keep Free (default 3)|r: Reserves free normal bag slots; pauses automatically when bags reach the limit and resumes as disenchanting clears space. Use |cffffffffTake 1|r to pull a single item manually.
  • |cffffaa002:30 Wind-Down Mode|r: During an active |cffffffffBatch Session|r, at |cffffd7002:30|r remaining on Arcane Salvager, plays an alert and switches to |cffffffff1-at-a-time wind-down|r (only pulling 1 item whenever your DE queue has <= 1 item).
  • |cffff660010s Final Mail Stop|r: At |cffffd70010 seconds|r remaining on Arcane Salvager, mail looting halts completely while keeping Disenchant active so the last items already in your bags finish disenchanting before the buff expires.]]
    },
    {
        id = "batch",
        label = "Batch & Bank",
        body =
[[|cffffd100Running a 15-Minute Batch Session|r
  |cffffd7001.|r Keep |cffffffffInclude Salvager|r checked to factor in Salvager craft cost and arm the 15:00 countdown (uncheck for stopwatch mode).
  |cffffd7002.|r Click |cffffd700Start Batch|r |cffff3333BEFORE|r looting AH mail so buyout costs and item counts record into the session.
  |cffffd7003.|r Loot AH mail (manually, via TSM Mail, or with |cffffffffDE / Mail|r). The timer stays armed (|cffffffffWaiting for Arcane Salvager buff...|r) until first buff detection.
  |cffffd7004.|r Drop your Arcane Salvager and disenchant:
     • Buff checks, alarms, DE buff locking, and mail wind-down run only during an active |cffffffffBatch Session|r (timer starts once on first buff detection; walking out of range won't reset it).
     • Countdown warnings fire at |cffffd7002:00|r, |cffffd7001:00|r, and |cffffd7000:00|r.
     • Disenchanting without the buff—or buff expiration mid-batch—fires a loud Master-channel double-beep alarm and red chat warning.
     • Dropping a second Salvager in the same run? Click |cffffd700Reset Timer (15:00)|r to keep all items and spend in one batch.
  |cffffd7005.|r Click |cffffd700Stop Batch|r when done:
     • Snapshots current material prices into the |cffffffffHistory|r tab (12 batches per page) so past runs never drift.
     • Automatically opens |cffffd700Combine Lesser Essences|r if you hold 3+ of any Lesser Essence (click |cffffffffCombine|r or scroll your mouse wheel over the popup via |cffffffffScroll-to-Combine|r to convert 3 Lesser -> 1 Greater).

|cffffd100Google Sheets Export|r
Click |cffffd700Export Sheet|r (Batch Session), |cffffd700Export|r (single History row), or |cffffd700Export All|r (History tab) and choose |cffffd700TSV|r (direct Ctrl+C / Ctrl+V into Google Sheets starting at Column B) or |cffffd700CSV|r.

|cffffd100Two-Way Bank Transfer (DE Mats & Bank Transfer)|r
Opening your Bank automatically pops up |cffffffffDE Mats & Bank Transfer|r whenever eligible stacks exist, and automatically hides after a single click once 0 items remain:
  • |cffffd700Move to Bank|r: Deposits Dusts, Greater Essences, and Shards from bags and Reagent Bag while skipping Lesser Essences, sell-flagged mats, and items just withdrawn this visit.
  • |cff00ff00Ready to Sell in Bank|r: Lists |cff00ff00BANK SELL REMINDER|r mats in your bank/reagent bank with per-item checkboxes and paced |cffffd700Take Sell Mats|r withdrawal (checks free bag slots and partial-stack merges automatically).]]
    },
    {
        id = "cmds",
        label = "Commands",
        body =
[[|cffffd100Slash Commands Reference|r

|cffffd700/st|r  or  |cffffd700/salvager|r
  Open or close the main Salvager Tracker window.

|cffffd700/st de|r
  Open or close the |cffffffffDE Queue & AH Mail|r window.

|cffffd700/st guide|r  (alias |cffffd700/st help|r)
  Open or close this in-game Guide window.

|cffffd700/st low <percent>|r
  Set the |cffff3333[HOLD]|r threshold percentage (default: |cffffffff85|r). Must be below High %.

|cffffd700/st high <percent>|r
  Set the |cff00ff00[SELL!]|r threshold percentage and sound alert threshold (default: |cffffffff120|r). Must be above Low %.

|cffffd700/st target <name|id> <silver|clear>|r
  Set or clear a custom baseline target price in silver for a material.
  Examples:
    |cffaaaaaa/st target vision 8.5|r
    |cffaaaaaa/st target eternal 345|r
    |cffaaaaaa/st target vision clear|r

|cffffd700/st debug|r
  Print live session state, bag gear count, mail queue, DE queue, pending loot, and saved history diagnostics to chat.]]
    },
}

local guideUI = {
    tabBtns = {},
    activeSection = "start",
}

local function SelectGuideSection(sectionId)
    local chosen = GUIDE_SECTIONS[1]
    for _, sec in ipairs(GUIDE_SECTIONS) do
        if sec.id == sectionId then
            chosen = sec
            break
        end
    end
    guideUI.activeSection = chosen.id

    for _, sec in ipairs(GUIDE_SECTIONS) do
        local btn = guideUI.tabBtns[sec.id]
        if btn then
            if sec.id == chosen.id then
                btn:SetText("|cffffd700" .. sec.label .. "|r")
                if btn.LockHighlight then btn:LockHighlight() end
            else
                btn:SetText("|cffffffff" .. sec.label .. "|r")
                if btn.UnlockHighlight then btn:UnlockHighlight() end
            end
        end
    end

    if guideUI.bodyFS and guideUI.scrollChild and guideUI.scrollFrame then
        guideUI.bodyFS:SetText(chosen.body)
        if guideUI.scrollFrame.UpdateScrollChildRect then
            guideUI.scrollFrame:UpdateScrollChildRect()
        end
        local strH = guideUI.bodyFS:GetStringHeight() or 240
        guideUI.scrollChild:SetHeight(math.max(280, math.ceil(strH + 20)))
        if guideUI.scrollFrame.SetVerticalScroll then
            guideUI.scrollFrame:SetVerticalScroll(0)
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0, function()
                if guideUI.frame and guideUI.frame:IsShown() and guideUI.bodyFS and guideUI.scrollChild then
                    local h2 = guideUI.bodyFS:GetStringHeight() or 240
                    guideUI.scrollChild:SetHeight(math.max(280, math.ceil(h2 + 20)))
                    if guideUI.scrollFrame and guideUI.scrollFrame.UpdateScrollChildRect then
                        guideUI.scrollFrame:UpdateScrollChildRect()
                    end
                end
            end)
        end
    end
end

local function EnsureGuideFrame()
    if guideUI.frame then
        return guideUI.frame
    end

    local gf = CreateFrame("Frame", "SalvagerTrackerGuideFrame", UIParent, "BackdropTemplate")
    gf:SetSize(560, 440)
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
        table.insert(UISpecialFrames, "SalvagerTrackerGuideFrame")
    end
    guideUI.frame = gf

    local closeX = CreateFrame("Button", nil, gf, "UIPanelCloseButton")
    closeX:SetPoint("TOPRIGHT", -4, -4)

    local titleFS = gf:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    titleFS:SetPoint("TOP", 0, -14)
    titleFS:SetText("Arcane Salvager Tracker — Guide  |cff888888v" .. GUIDE_VERSION .. "|r")

    local prevBtn
    for idx, sec in ipairs(GUIDE_SECTIONS) do
        local btn = CreateFrame("Button", nil, gf, "UIPanelButtonTemplate")
        btn:SetSize(100, 24)
        if idx == 1 then
            btn:SetPoint("TOPLEFT", 18, -42)
        else
            btn:SetPoint("LEFT", prevBtn, "RIGHT", 6, 0)
        end
        btn:SetText(sec.label)
        btn:SetScript("OnClick", function()
            SelectGuideSection(sec.id)
        end)
        guideUI.tabBtns[sec.id] = btn
        prevBtn = btn
    end

    local bodyBg = CreateFrame("Frame", nil, gf, "BackdropTemplate")
    bodyBg:SetPoint("TOPLEFT", 16, -74)
    bodyBg:SetPoint("BOTTOMRIGHT", -16, 48)
    bodyBg:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    bodyBg:SetBackdropColor(0.05, 0.05, 0.05, 0.92)
    bodyBg:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)

    local scrollFrame = CreateFrame("ScrollFrame", "SalvagerTrackerGuideScrollFrame", bodyBg, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 10, -8)
    scrollFrame:SetPoint("BOTTOMRIGHT", -28, 8)
    guideUI.scrollFrame = scrollFrame

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(486, 300)
    scrollFrame:SetScrollChild(scrollChild)
    guideUI.scrollChild = scrollChild

    local bodyFS = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bodyFS:SetPoint("TOPLEFT", 2, -2)
    bodyFS:SetWidth(482)
    bodyFS:SetJustifyH("LEFT")
    bodyFS:SetJustifyV("TOP")
    bodyFS:SetSpacing(3)
    if bodyFS.SetWordWrap then bodyFS:SetWordWrap(true) end
    guideUI.bodyFS = bodyFS

    local openDEBtn = CreateFrame("Button", nil, gf, "UIPanelButtonTemplate")
    openDEBtn:SetSize(128, 24)
    openDEBtn:SetPoint("BOTTOMLEFT", 16, 14)
    openDEBtn:SetText("Open DE / Mail")
    openDEBtn:SetScript("OnClick", function()
        if ns.ToggleDEFrame then
            ns.ToggleDEFrame()
        else
            print("|cffff4444[SalvagerTracker]|r DE / Mail module is not loaded.")
        end
    end)

    local closeBtn = CreateFrame("Button", nil, gf, "UIPanelButtonTemplate")
    closeBtn:SetSize(88, 24)
    closeBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    closeBtn:SetText("Close")
    closeBtn:SetScript("OnClick", function()
        gf:Hide()
    end)

    gf:SetScript("OnShow", function()
        SelectGuideSection(guideUI.activeSection or "start")
    end)

    SelectGuideSection("start")
    return gf
end

function ns.ToggleGuideFrame()
    local gf = EnsureGuideFrame()
    if gf:IsShown() then
        gf:Hide()
    else
        gf:Show()
    end
end
