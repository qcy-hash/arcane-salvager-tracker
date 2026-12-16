# Arcane Salvager Tracker

A lightweight World of Warcraft addon for tracking disenchanting sessions, enchanting material prices, and your 15-minute Arcane Salvager buff. Built to track real gold profit (after the 5% AH cut and Salvager craft cost) without manually logging everything in a spreadsheet.

---

## Market Prices & Signals

![Market Prices](PASTE_URL_FOR_s1.jpg_HERE)

- Pulls live enchanting material prices from **Auctionator** and compares them against **TSM `dbmarket`** (or a rolling average if you don't use TSM).
- Flags dips and spikes with **`[HOLD]`** (default `<= 85%`) and **`[SELL!]`** (default `>= 120%`), with optional sound alerts when mats in your bags or bank hit your sell threshold.
- Shows live **Arcane Salvager craft cost** (`2x Vision Dust + 1x Lesser Nether Essence`) and total **Banked Mats Value** (both gross and post-5% AH cut), plus bank sell reminders when banked mats are priced above baseline.
- Click any material in the list to open its **Price History Graph** (`7 days`, `30 days`, or `All`) with Auctionator history backfill and a baseline reference line.

![Price History Graph](PASTE_URL_FOR_s2.5.jpg_HERE)

---

## Batch Session Tracking

![Batch Session](PASTE_URL_FOR_s3.jpg_HERE)

- Tracks your **AH mail buyout spend** automatically as you loot mail.
- Uses **bag-diff tracking** to log every dust, essence, and shard from disenchanting (works alongside **Disenchant Helper**).
- Calculates gross value, post-5% AH cut value, Salvager cost, net profit, and ROI%.
- Includes a **15:00 Arcane Salvager timer** triggered by the buff, with alerts at `2m`, `1m`, and `0m`, a missing-buff alarm, and a live items/min pace counter.

---

## Quality of Life Popups

- **Move DE Mats to Bank:** Pops up when you open your bank if you have enchanting mats in your bags or Reagent Bag, letting you deposit them in one click.

![Move DE Mats to Bank](PASTE_URL_FOR_s2.6.jpg_HERE)

- **Combine Lesser Essences:** Lets you quickly convert stacks of 3 Lesser Essences into Greater Essences after a session.

![Combine Lesser Essences](PASTE_URL_FOR_s2.7.png_HERE)

---

## History & Sheets Export

- Saves past batches in a paginated **History** tab with locked price snapshots, so old runs stay accurate even when market prices change.
- Click **Export Sheet** to copy TSV/CSV data straight into Google Sheets.

---

## Slash Commands

- `/st` or `/salvager` — Open or close the window
- `/st low <percent>` — Set the `[HOLD]` threshold (default: `85`)
- `/st high <percent>` — Set the `[SELL!]` threshold and sound alert (default: `120`)
- `/st target <name> <silver|clear>` — Set or clear a custom target price for a specific material

---

## Recommended Addons

- **Auctionator** *(recommended)* — Live prices and price history backfill
- **TradeSkillMaster / TSM** *(optional)* — Used for `dbmarket` / `dbhistorical` baseline
- **Disenchant Helper** *(optional)* — Works cleanly with batch bag-diff tracking

---

## Installation

Install through the **CurseForge** app, or download and extract into your `Interface/AddOns/` folder so the path is:

Interface/AddOns/SalvagerTracker/SalvagerTracker.toc
