# Disenchanting Suite (formerly Arcane Salvager Tracker)

A lightweight World of Warcraft Forever addon for tracking disenchanting sessions, scanning enchanting material prices, posting and canceling DE mat auctions, automating your DE & AH mail workflow, and monitoring your 15-minute Arcane Salvager buff. Built to track real gold profit (after the 5% AH cut and Salvager craft cost) without manually logging everything in a spreadsheet.

---

## Market Prices & Built-In AH Mat Scanner

- **Built-in `Scan Mats` Scanner:** Scans all enchanting materials (including **Lesser** and **Greater Magic Essences**) directly at the Auction House with no external addons required. Uses a **lowest-10% average** (ignoring single-unit bait auctions) to keep prices accurate, and automatically falls back to **Auctionator** or **TSM** if you haven't scanned recently. Also adds a floating, dynamically sized, draggable **Disenchanting Suite** button docked to the Auction House frame (Left-Click toggles the tracker, Right-Click starts/stops `Scan Mats`) and a 1-hour pulsing gold stale-price glow on `Scan Mats`.
- Compares live prices against **TSM `dbmarket`** (or a built-in rolling average if you don't use TSM), and hovering any material row—or hovering an enchanting material item tooltip anywhere in your UI—shows its baseline price, source, and `% vs. Baseline` delta.
- Flags dips and spikes with **`[HOLD]`** (default `<= 85%`) and **`[SELL!]`** (default `>= 120%`), with optional sound alerts when mats in your bags or bank hit your sell threshold.
- Shows live **Arcane Salvager craft cost** (`2x Vision Dust + 1x Lesser Nether Essence`) and total **Banked Mats Value** (both gross and post-5% AH cut), plus bank sell reminders when banked mats are priced above baseline.
- Click any material in the list to open its **Price History Graph** (`7 days`, `30 days`, or `All`) with Auctionator history backfill and a baseline reference line. Press `Escape` to close the main window or export dialog.
- Click the **Guide** button in the bottom-right of the Market Prices tab (or type `/ds guide` / `/st guide`) to open the 6-tab in-game reference guide (`Quick Start`, `Prices`, `DE / Mail`, `Batch & Bank`, `Auctioning`, `Commands`).

---

## DE Suite Auctioning (`POST` / `CANCEL`)

Open the Auctioning panel via `/dsa` (`/dsah` or `/sta`) at the Auction House to manage enchanting material listings with AH throttle-lock coordination alongside `Scan Mats`:

- **`POST` Tab:** Lists in-bag DE materials with `MATCH` / `-1c` pricing, a baseline floor toggle, manual holds / auto-hold below floor, **Scroll-to-Post** mouse-wheel posting, and a 2-line bag/posted value summary.
- **`CANCEL` Tab:** Scans your active owned DE mat listings with `Undercut` / `All` scope and `All Mats` / `Bags = 0` filters, **Scroll-to-Cancel** stepping through the **Cancel Log**, and an **All Auctions** list showing active listings plus pending-mail `SOLD` rows (`TOTAL SOLD` net after the 5% AH cut).

---

## DE Queue & Smart AH Mail Opener (`DE / Mail`)

Open the standalone disenchanting and mail panel via the **DE / Mail** button or `/ds de` (`/st de`):

- **Auto-Queue:** Automatically scans your bags for disenchantable Uncommon Armor and Weapons (`iLvl 26–65`), showing each item's iLvl and estimated DE value. Automatically protects Equipment Manager sets.
- **Click or Scroll to Disenchant:** Click the Disenchant button or enable **Scroll to Disenchant** to spin your mouse wheel over the window—no macros needed. Extra scroll ticks are automatically ignored while a cast is in progress.
- **Bag Space Full Warnings:** Shows a floating banner, raid-warning flash, throttled chime, and an inline strip when bags are full (expanding the panel cleanly in a combat-safe way so all 8 queue rows remain visible).
- **Arcane Salvager Buff Lock:** During an active **Batch Session**, optionally locks the Disenchant button whenever the Arcane Salvager buff is missing so you never disenchant unbuffed by accident (casual DE outside a batch remains unlocked).
- **Never DE List:** Right-click any queued item to permanently exclude it (manage or clear entries anytime via **Never List**).
- **Smart AH Mail Opener:** Click **Open Bought Mail** at a mailbox to loot AH-won items while keeping a configurable number of bag slots free (default `3`). Automatically pauses when bags hit the free-slot limit and resumes as disenchanting frees up space.
- **2:30 Wind-Down Mode:** During an active **Batch Session**, when your Arcane Salvager buff drops to `2:30` remaining, bulk looting automatically alerts and switches to **1-at-a-time wind-down mode** (pulling a single item whenever your queue drops to 1 or fewer), then halts mail completely at `10s` remaining so items already in your bags can finish disenchanting. Also includes a manual **Take 1** button.

---

## Batch Session Tracking

- Tracks your **AH mail buyout spend** automatically as you loot mail.
- Uses **bag-diff tracking** to log every dust, essence, and shard from disenchanting (works seamlessly with both the built-in DE Queue and external addons like **Disenchant Helper**).
- Calculates gross value, post-5% AH cut value, Salvager cost, net profit, and ROI%.
- Includes a **15:00 Arcane Salvager timer** triggered by the buff (Arcane Salvager buff checks, locks, and missing-buff alarms run only while a **Batch Session** is active), with alerts at `2m`, `1m`, and `0m` and a live items/min pace counter.

---

## Quality of Life Popups

- **DE Mats & Bank Transfer:** Pops up when you open your bank to deposit DE mats from your bags/Reagent Bag (skipping sell-flagged mats) and withdraw `BANK SELL REMINDER` materials from your bank with per-item checkboxes and bag-space safety checks; settles container updates and automatically hides after a single click once `0` items remain.
- **Combine Lesser Essences:** Lets you quickly convert stacks of 3 Lesser Essences into Greater Essences after a session—click **Combine** or use **Scroll-to-Combine** (scroll your mouse wheel over the popup).

---

## History & Sheets Export

- Saves past batches in a paginated **History** tab with locked price snapshots, so old runs stay accurate even when market prices change.
- Click **Export Sheet** to copy TSV/CSV data straight into Google Sheets (`Escape` closes the export window).

---

## Slash Commands

- `/ds`, `/st`, `/salvager`, or `/desuite` — Open or close the main Disenchanting Suite window (all subcommands below work with any alias)
- `/ds de` (or `/st de`) — Open or close the **DE Queue & AH Mail** window
- `/ds guide` (or `/ds help`, `/st guide`) — Open or close the 6-tab in-game **Guide** window
- `/st low <percent>` — Set the `[HOLD]` threshold (default: `85`)
- `/st high <percent>` — Set the `[SELL!]` threshold and sound alert (default: `120`)
- `/st target <name|id> <silver|clear>` — Set or clear a custom target price in silver for a material
- `/st debug` — Print live session, bag gear count, mail queue, DE queue, and history diagnostics to chat
- `/dsa`, `/dsah`, or `/sta` — Open or close the **DE Suite Auctioning** window
- `/dsa post` — Open directly to the **POST** tab
- `/dsa cancel` — Open directly to the **CANCEL** tab
- `/dsa reset` — Reset the session cancel counter to `0`

---

## Optional Addons

Disenchanting Suite works completely standalone, with optional integrations if you use them:

- **Auctionator** *(optional)* — Fallback price source and historical price graph backfill
- **TradeSkillMaster / TSM** *(optional)* — Used for `dbmarket` / `dbhistorical` baseline comparisons

---

## Installation

Install through the **CurseForge** app, or download and extract into your `Interface/AddOns/` folder so the path is:

```text
Interface/AddOns/SalvagerTracker/SalvagerTracker.toc
```
