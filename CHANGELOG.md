# Changelog

All notable changes to **Disenchanting Suite** (formerly **Arcane Salvager Tracker**) will be documented in this file.

## v5.0.4 (2026-12-24)

- **AH Mail Opener Stall Hardening (`Disenchant.lua`):**
  - Fixed an infinite `0.15s` `"Looting (N waiting)"` loop when opening bought AH mail outside an active Batch Session so bulk looting runs normally whenever no batch is active.
  - Added a bounded per-mail timeout and retry-skip guard (`3` attempts, `3.5s` bulk / `4.5s` wind-down timeout) tracked by attachment signature and occurrence count so inbox index shifts and duplicate items never falsely skip healthy mail.
  - Automatically skips COD (`CODAmount > 0`), expired (`daysLeft <= 0`), and `ERR_ITEM_MAX_COUNT` (unique/max carry) attachments, pauses cleanly on `ERR_INV_FULL` (resuming on the first freed slot), wraps `TakeInboxItem` calls in `pcall` with guaranteed watchdog timers, and surfaces skipped/retry counts in status text and completion notes.
  - Hardened wind-down transitions and `Stop Mail` / `MAIL_CLOSED` / `PLAYER_LOGOUT` cleanup to reset in-flight and skipped mail state cleanly, and added a `"Wind-down paused (auras restricted)"` status note when auras are unreadable.
- **Comment Cleanup (`Disenchant.lua`):** Cleaned up and neutralized descriptive comments for the disenchant yield table and built-in un-disenchantable item list.

## v5.0.3 (2026-12-21)

- **Once-per-AH-Visit `POST` Auto-Scan & Scan-Lock Guard (`Auctioning.lua`):** Runs a single automatic `POST` market scan once per Auction House visit when idle, while disabling `POST` action buttons during active scans so clicks cannot overlap a running scan.
- **Mode Button Sizing (`Auctioning.lua`):** Sized the `Mode: MATCH` button so its label fits cleanly inside its border without clipping.
- **Integer-Copper Undercut & Direct Owned-Listing Comparisons (`Auctioning.lua`):** Standardized undercut checks to strict integer-copper comparisons (`>=1c`) and read active listings directly from indexed owned-auction data for accurate `Your Low` and undercut status reporting.
- **`SELL SPIKE` 60s Alert Cooldown (`SalvagerTracker.lua`):** Added a 60-second cooldown on `SELL SPIKE` chat/sound alerts to prevent repeated alerts across rapid refreshes.
- **Two-Way Bank Transfer Rescans & `BANKFRAME_CLOSED` Snapshot (`SalvagerTracker.lua`):** Added delayed rescans after bank deposits/withdrawals and snapshotted bank contents on `BANKFRAME_CLOSED` (`bankMoveUI.SnapshotBeforeClose()`) so cached bank counts and sell reminders stay accurate after closing the bank.
- **Faster Cancel Queue, Indexed Lookups & Scoped Rebuilds (`Auctioning.lua`):**
  - Replaced per-cancel owned-auction re-queries with immediate local removal (`ah.RemoveOwnedLocal`) and a single debounced settle refresh (`1.35s` after the last cancel in a burst), preserving the false-positive guard for commodity buys and immediate refresh on `ITEM_NOT_FOUND` errors.
  - Persisted `state.ownedActiveByID` for O(1) `ah.StillListed()` lookups and switched `ah.GetOwnedStatusForItem()` to read `state.ownedByItem[itemID]` instead of scanning all owned listings.
  - Added single-pass `ah.SnapshotBagCounts()` / `ah.GetBagCountFromSnapshot()` memoization across rebuild passes, gated `COMMODITY_SEARCH_RESULTS_UPDATED` / `OWNED_AUCTIONS_UPDATED` / `BAG_UPDATE_DELAYED` rebuilds to the active visible tab with `state.dirtyTabs`, and made `ui.RefreshStatusOnly()` update only `POST` summary/status text instead of triggering a full `ui.RefreshPost()`.
  - Waited for `state.ownedFull` (`HasFullOwnedAuctionResults`) before starting cancel item refreshes, with a `1.0s` fallback timer so scans never hang.
  - Neutralized descriptive comments in `Auctioning.lua`.

## v5.0.2 (2026-12-20)

- **Main Window `Auctions` Button (`SalvagerTracker.lua`, `Auctioning.lua`):** Added an **Auctions** button beside **DE / Mail** on the top row of `SalvagerTrackerMainFrame`, calling `ns.ToggleAuctionFrame()` (with a fallback chat notice if the module is unavailable).
- **My Auctions Top Tab & Active Value Summary (`Auctioning.lua`):** Moved **All Auctions** to the top tab bar as **My Auctions** (keeping Scroll-to-Act disabled while viewing it), removed the secondary sub-tab buttons from the cancel panel, updated the top banner to preview the selected active auction (or a neutral summary when none is selected), and reused `ah.GetOwnedValueSummary()` to show both `TOTAL SOLD` and `ACTIVE` net values (after the 5% AH cut) alongside `showing X-Y of Z`.
- **Auto-Open on AH (`Auctioning.lua`):** Added an **Auto-Open** checkbox (`SalvagerTrackerDB.auctioning.autoOpenOnAH`, default `false`) in the top-right header of `SalvagerTrackerAuctionFrame` to automatically open the Auctioning window when the Auction House opens out of combat.
- **CANCEL Tab Auto-Scan & POST Toolbar Polish (`Auctioning.lua`):** Switching to **CANCEL** now automatically starts the owned and commodity cancel scan when the Auction House is open and no scan is already running (keeping **Scan Cancels** for manual re-scans), and widened the **POST** toolbar `Mode` button (`84` -> `106px`) so `"Mode: MATCH"` fits cleanly inside its border.
- **Faster Posting Responsiveness (`Auctioning.lua`):** Removed the blocking throttle-ready check before hardware-event `PostCommodity` and `ConfirmPostCommodity` calls (preserving the in-flight busy guard, two-step confirmation, floor checks, and bag-slot verification), registered `AUCTION_HOUSE_POST_ERROR` for immediate recovery, tightened read-pause/retry/timeout windows (`POST_READ_PAUSE_SEC` `1.5s` -> `0.5s` and `0s` after creation or while awaiting confirmation; `REPLY_TIMEOUT` `2.5s` -> `2.0s`; `POST_BUSY_TIMEOUT` `6.0s` -> `3.5s`; queue pump retry `0.25s` -> `0.1s`), debounced **POST**-tab owned refreshes (`1.5s`) after posting bursts, and restricted post-event row rebuilds to the active tab.

## v5.0.1 (2026-12-20)

- **Disenchanting Suite Rebrand:** Updated `.toc` title, main window header, draggable AH launcher button (dynamic width), Guide header/text, and 48 `[Disenchanting Suite]` chat prefixes (folder, `SalvagerTracker.toc`, `SalvagerTrackerDB`, and `Arcane Salvager` buff/timer/craft-cost names preserved).
- **Slash Command Aliases:** Added `/ds` and `/desuite` alongside `/st` and `/salvager` (plus `/dsa` and `/dsah` alongside `/sta` for Auctioning).
- **DE Suite Auctioning (`Auctioning.lua`):** Included as a public module with `POST` (in-bag DE mats, `MATCH`/`-1c`, baseline floor toggle, holds/auto-hold, Scroll-to-Post, 2-line value summary) and `CANCEL` (Cancel Log, All Auctions with pending-mail sold totals, Scroll-to-Cancel); removed unused `Reset Ledger` / `db.ledger` tracking in favor of visit-scoped cancels; added AH lock coordination with `Scan Mats`, proper `empty` commodity handling, API-only deposit caching, EditBox Escape/double-commit fixes, and AH-close state resets.
- **In-Game Guide (`Guide.lua`):** Added the 6th **Auctioning** help tab (resized all 6 tabs to fit cleanly across `560px`), fixed escaped pipes on `/st target`, and updated **Commands** with all new aliases.
- **Bag Space Full Warnings (`Disenchant.lua`):** Added floating banner, raid-warning flash, throttled chime, and `bagFullStrip` anchored cleanly below `listBg` (combat-safe height toggle `492` -> `518`, all 8 rows visible); narrowed `ERR_INV_FULL` trigger, removed redundant `keepPlus` mail step, and trimmed idle `CountWaitingBoughtMail()` scans.
- **Magic Essences (`SalvagerTracker.lua`):** Added Lesser (`10938`) and Greater (`10939`) Magic Essences to `MATS`, `MAT_NAMES`, `LESSER_TO_GREATER`, and `LESSER_ESSENCE_LIST`.
- **Enchanting Material Item Tooltips (`SalvagerTracker.lua`):** Added compact **Disenchanting Suite** item tooltip lines (`Baseline` + source and `AH Mat Scan` / `Price vs. Base` with `%` delta or `[HOLD]` / `[SELL!]` tag) for `MAT_NAMES[itemID]` materials with `ns.matTooltipHooks` extensibility.
- **Scanner, UI & Safety Fixes (`SalvagerTracker.lua`, `Disenchant.lua`):** Fixed `matScan` throttle-drop retry handling via `IsThrottledMessageSystemReady()`, tallied primary footer source labels instead of overwriting per row, added `Escape`-to-close on `SalvagerTrackerMainFrame` and `SalvagerTrackerExportFrame`, tightened `CHAT_MSG_LOOT` quantity parsing, and captured `:match()` strings into locals before `tonumber()`.

## v4.3.2 (2026-12-18)

- **Scroll-to-Combine (`SalvagerTracker.lua`):** Added mouse-wheel support to the **Combine Lesser Essences** popup using a reusable secure button (`SalvagerTrackerCombineScrollBtn`) and temporary override bindings while hovering out of combat (excluding `Close` and `Dismiss`), converting the top visible stack (`3 Lesser -> 1 Greater`) per scroll tick.
- **Bank Transfer Auto-Hide (`SalvagerTracker.lua`):** Updated **DE Mats & Bank Transfer** (`Move to Bank` and `Take Sell Mats`) to lock buttons (`Moving...`) during paced moves, wait for `BAG_UPDATE_DELAYED` / bank-slot events (with a `0.25s` fallback) to settle, refresh the bank cache and **Market Prices** UI, and automatically hide the popup on a single click once `0` items remain (or resize to show only what is left).
- **Secret-Aura Guards (`SalvagerTracker.lua`, `Disenchant.lua`):** Guarded Arcane Salvager aura lookups with `C_Secrets.ShouldAurasBeSecret()`, `pcall`, and `issecretvalue` checks across `HasSalvagerBuff()`, `GetSalvagerBuffRemaining()`, and `Disenchant.lua`'s fallback helper to prevent `GetBuffDataByIndex()` Lua errors when auras turn restricted (e.g., quest items or instances). Displays `Salvager Buff: Restricted` instead of triggering false missing-buff alarms, timer resets, or mail-stop warnings.
- **Batch-Only Buff Detection & Polling Fix (`SalvagerTracker.lua`, `Disenchant.lua`):** Restricted Arcane Salvager buff checks, missing-buff alarms, `deRequireBuff` locking, and mailbox wind-down checks to active **Batch Sessions** (plus explicit `Start Batch` / toggle clicks), showing `Salvager Buff: Batch off` outside a batch. Cleared stale wind-down alert state on `MAIL_CLOSED` and gated background DE queue/mail polling so idle gameplay triggers zero aura queries.

## v4.3.1 (2026-12-18)

- **In-Game Guide (`Guide.lua`):** Added a scrollable **Guide** window (`SalvagerTrackerGuideFrame`, 560 x 440, Escape-to-close) with 5 section tabs (`Quick Start`, `Prices`, `DE / Mail`, `Batch & Bank`, `Commands`) and an `Open DE / Mail` footer button. Open it from the new bottom-right **Guide** button on the **Market Prices** tab or via `/st guide` (`/st help`).
- **Removed `GETTING_STARTED.txt`:** Replaced the standalone root text file with the in-game Guide and removed it from the addon package.
- **Bank Transfer Fix (`SalvagerTracker.lua`):** Fixed a Lua 5.1 forward-local bug (`UpdateSniperUI`) that could throw a `nil` error when clicking **Move to Bank** or **Take Sell Mats** with the main window open.
- **DE / Mail & Buff Guards (`Disenchant.lua`, `SalvagerTracker.lua`):** Added a throttled background mail watcher (`SyncMailWatch`) so the 10-second wind-down cutoff and buff-expiry stop still fire when the **DE / Mail** window is hidden while the mailbox is open, and added a secret-value guard (`issecretvalue`) inside `HasSalvagerBuff()`.
- **UI & Docs Polish:** Formatted sub-1% bank sell premiums as `(+<1%)` instead of `(+0%)` in the sell reminder banner, login alert, and bank withdrawal list; shortened the Market Prices footer hint to fit the **Guide** button cleanly; updated the login chat banner to mention `/st guide`; and updated `README.md` with the floating AH launcher button, 1-hour stale-price glow, baseline hover tooltip, **Guide** button, `/st guide`, and `/st debug`.

## v4.2.1 (2026-12-18)

- **Market Prices Tooltip Baseline:** Hovering any material row on the **Market Prices** tab now displays its baseline price (with source label such as `TSM dbmarket`, `Rolling Avg`, or `Custom`) and the signed percentage difference vs. the current AH price (or `Baseline: N/A` when unavailable).
- **DE Queue & AH Mail:** Added a concise bottom tip ("Tip: Leave mailbox open, press Open Bought Mail, then disenchant.") and nudged window height to 446 x 492 for clean spacing.

## v4.2.0 (2026-12-18)

- **Two-Way Bank Transfer & Sell-Mat Withdrawal:** Expanded the bank transfer popup (`DE Mats & Bank Transfer`) so opening the bank now detects both depositable DE mats in your bags and `BANK SELL REMINDER` mats sitting in your bank/reagent bank.
  - Added a `Ready to sell in bank:` section with per-item checkboxes (e.g., `174x Vision Dust (+3%)`) and a `Take Sell Mats` button.
  - Added paced stack withdrawals (`0.12s` per stack) with item-lock checks, bag free-slot / partial-stack merge guards, completion summaries in chat, and per-visit re-prompt protection.
  - Updated `Move to Bank` to skip materials currently flagged to sell so newly withdrawn or sell-flagged stacks are not accidentally re-deposited.

## v4.1.1 (2026-12-17)

- **DE / Mail 10-Second Wind-Down Cutoff:** Stopped the AH mail opener (`Open Bought Mail` / `Take 1`) completely once **10 seconds** remain on the Arcane Salvager buff (`MAIL_STOP_REMAINING_SEC = 10`), keeping bag disenchanting enabled so remaining items in bags finish disenchanting and resetting cleanly when the buff expires or is refreshed above 10s.

## v4.1.0 (2026-12-17)

- **Floating AH Launcher Button:** Added a draggable `Salvager Tracker` button (`SalvagerTrackerAHButton`) docked to `AuctionHouseFrame` with persistent saved coordinates (`Left-Click` toggles the main window, `Right-Click` starts or stops `Scan Mats`).
- **Scan Mats Progress & Stale-Price Glow:** Compacted in-progress text to `Scan X/Y`, adjusted button sizing, and added a pulsing gold glow whenever material prices are missing or older than 1 hour (`> 3600s`) with automatic UI/age refreshes.
- **Un-Disenchantable Blacklist (`Disenchant.lua`):** Added a built-in un-disenchantable item table (`BUILTIN_NO_DE`) and persistent auto-learning (`SalvagerTrackerDB.noDE` on `SPELL_FAILED_CANT_BE_DISENCHANTED`) so non-disenchantable gear is skipped automatically by the DE queue.

## v4.0 (2026-12-17)

- **Built-in Enchanting Material AH Scanner:** Added a standalone `Scan Mats` scanner (lowest-10% average, bait-resistant) that updates Market Prices, Price History, and craft costs directly from the AH without requiring Auctionator. Removed the redundant `Refresh AH` button.
- **Standalone DE Queue & Smart AH Mail Opener (`Disenchant.lua`):** Added a new `DE / Mail` panel (`/st de`) with auto-queuing for Uncommon gear (iLvl 26–65), a persistent `Never DE` list, Arcane Salvager buff lock, Click/Scroll-to-Disenchant, and an automated AH Mail opener with a configurable free-slot guard and 2:30 1-at-a-time wind-down mode.
- **Bug Fixes:** Fixed a Lua scoping issue in `GetSalvagerBuffRemaining()`.

## v3.1.3 (2026-12-16)

- Updated **BANK SELL REMINDER** (banner and login alert) to trigger whenever a banked material's live AH price is above its baseline.

## v3.1.2 (2026-12-16)

- Standardized the first tab label to **Market Prices** and updated addon metadata and documentation.

## v3.1.1 (2026-12-16)

- Streamlined the **Batch Session** and **History** tab layouts with rebalanced column spacing for cleaner readability.

## v3.1.0 (2026-12-16)

- Streamlined the **Market Prices** tab layout with a cleaner summary panel alignment.

## v3.0.2 (2026-12-16)

- Fixed **Combine Lesser Essences** popup buttons not firing on click by registering both `"AnyDown"` and `"AnyUp"` clicks and switching to secure `/use item:<id>` macro attributes.

## v3.0.1 (2026-12-16)

- Added per-item averages in brackets (`XX.XXs/ea`) to the **Spend** and **Net (Post-5%)** columns in the Batch Session **Profit by Bracket** table and rebalanced column widths.

## v3.0.0 (2026-12-16)

- **Market Prices Tab:** Auctionator-first pricing with `LESSER_TO_GREATER` 1/3 fallback, TSM `dbmarket` / `dbhistorical` / rolling average / `/st target` baselines, 4-tier AH price coloring (Red `[HOLD -XX%]`, Yellow below baseline, White neutral, Green `[SELL! +XX%]`), signal breakdown hover tooltips, and `Refresh AH` live `MultiSearchExact` scan.
- **Price History Graph:** Persistent `SalvagerTrackerDB.priceHistory` tracking, clickable material names opening `SalvagerTrackerGraphFrame` (`7d / 30d / All`, Latest/Avg/Low/High/Change %, hover point tooltips), Auctionator daily history backfill, horizontal baseline reference line, and native item tooltip on header hover for TSM/Auctionator data.
- **Bank & Reagent Bank Automation:** Per-character `SalvagerTrackerDB.bankCache` tracking bags, bank, and reagent bank; **Banked Mats Value** summary (gross & post-5% with itemized hover tooltip); persistent **BANK SELL REMINDER** banner + login/spike alerts; and **Move DE Mats to Bank** popup on `BANKFRAME_OPENED` (scans regular bags + Reagent Bag, leaves Lesser Essences in bags).
- **Batch Session & Salvager Safety:** 3-part AH inbox diff tracking (`mailQueue`), Disenchant Helper-compatible bag-diff disenchant tracking (`SafeDetectDisenchantedGear`, `deQueue`, `pendingLoot`), Profit by Bracket breakdown, 15:00 Arcane Salvager auto-start countdown timer with Master-channel missing/expired buff double-beep alarm, and **Combine Lesser Essences** `SecureActionButtonTemplate` popup on Stop Batch.
- **History & Export:** Paginated History tab (`SalvagerTrackerDB.history`) with locked price snapshots on Stop Batch, legacy history freezing, and TSV/CSV Google Sheets export.
- **Documentation:** Added `GETTING_STARTED.txt` beginner setup and workflow guide in the addon root folder.
