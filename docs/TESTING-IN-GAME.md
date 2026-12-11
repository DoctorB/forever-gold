# ForeverGold — in-game tests

The offline tests use mocks and do **not** prove the server's behavior.
This checklist turns the entries in `docs/API-AUDIT.md` into evidence. No
test needs real purchases except session 3, which spends a small amount of
gold and only on your clicks.

## One round for everything not yet seen in game (2026-11-07)

Everything since the last check at 12:44 (commits `0168fd3` to `3fd76eb`)
in one visit to the auction house, about 20 minutes. Only step R8 spends
gold, and only on your clicks; skip it if you prefer. One screenshot per
step is enough; `/reload` once at the end so the evidence is saved.

Before: have in the bags at least 5 different sellable, unbound items
(cloth, bars, food, gear) and a few reagents of a known recipe (e.g.
Copper Bars for Copper Rod).

| # | Where | Action | Expected | Feature |
| --- | --- | --- | --- | --- |
| R1 | AH | Open the AH (auto-scan on) | within ~15 min an automatic scan; if it finds offers: chat "automatic scan: N offers ..." and a sound | auto-scan, alert |
| R2 | AH | Wait 3 s after opening | nothing visible (deposit quotes are read for items in the bags) | deposit check |
| R3 | `/fg` → Crafting | Look at the known recipes | "To spend" column; in green when reagents come from your bags | owned reagents |
| R4 | Crafting | Hover Copper Rod | reagents with "(N in your bags)", "gold to spend now ...", "AH deposit about ... (8 h)", estimated or "formula checked on your items" | owned reagents, deposit |
| R5 | Bags | Hover a Copper Rod, a Copper Bar, a Weak Flux | "craft: +X for N (your recipe ...)" on the rod, "sold by a merchant for 1s 0c" on the flux | tooltips |
| R6 | `/fg` → History | Click an item in the prices table, then click the chart | bars per scan with dates and low/high; the click goes back to the scans | price chart |
| R7 | Crafting | Buy or loot a reagent, wait 10 s | the Crafting tab updates "To spend" by itself | bag refresh |
| R8 | Opportunities (optional) | "Buy all" with a small limit, at a quiet hour | each search/quote answered or the run stops after two silences with "the server stopped answering" | Buy all (open since 2026-11-06) |
| R10 | Trainer of a profession you have | Open the trainer window, then `/fg` → Crafting | hovering a recipe to learn shows "Requires <profession> N (read at the trainer)" and the cost; the summary says how many recipes need more skill | trainer requirements (D53) |
| R11 | AH open, crafted items in the bags | `/fg` → Sell, check the row (price under the lowest, quantity, deposit), click "Sell ..." once | the auction appears in the AH Auctions tab; next to the button "on the AH" (or the server's refusal) | assisted selling (D54) |
| R12 | `/fg` | Open the window | the "To do" screen: title, gold, how fresh the prices are, actions with one button each; "Advanced" shows the old tabs | simple view (D56) |
| R13 | AH open, auto-scan on, 1-2 h | Leave the AH open; then hover Linen Cloth or Copper Ore in the bags | "sells about N an hour, at about P each (watched H h)"; Advanced > History: "Sales watched: N items" | sell-through (D58) |
| R14 | after R13 | `/fg` → To do, then Advanced → Opportunities | buy rows marked "(still there since the last scan)" come first; resale rows only for items whose tooltip shows a sales rate; Opportunities footer may count "no sales seen yet" | sales evidence (D59) |
| R15 | AH open twice within 30 min, both scans left to finish | Log in, open the AH and wait for the scan to end, close, reopen within 30 min and wait again; then `/fg` → Advanced → History | the summary names the realm (not "?"), the price history of earlier days is there; next to it "Sales watched: N items"; closing the AH in the middle of a scan does not add sales | realm fallback and cut-short scans (D60) |
| R16 | AH open, vendor offers on the "To do" screen | Advanced → Opportunities → "Buy all"; at each "Get price N/M" click once, at "Buy N/M: spend X" click to buy (or Cancel) | the button never stays grey for 30 s; after each price click "Buy N/M: spend ..." within a few seconds; no `action_blocked` in the trace | quotes only from a click (D62) |
| R17 | AH open, a scan finished, offers on the "To do" screen | Buy one offer (or let one fail), post one item, then check how long the list takes to update; `/reload` and read `timings` | after a purchase or post the list updates within a second or two; in `timings` `evaluate_items` after each attempt, a full `evaluate` only after a scan (wall about 4-5 s); purchases start with a browse (`purchase_no_answer next=browse`), no 30 s `no_response`; a dearer lot gives `purchase_price_moved`; History shows "read in full, N without item data" | speed and purchases (D63) |
| R18 | after a full scan (AH may be closed), character with some gear | Advanced → Settings → "Equipment test", read the lines in the window, then `/reload` or log out | round 1 done 2026-11-21 10:14 (only C_ functions, stats per variant OK). Round 2: talent points per tree; equipped items usable; sample items at or under your level usable, above not (plate, wands...); after 2 s the items asked for are loaded with stats | APIs for the equipment-upgrade plan (STATUS.md) |
| R19 | AH open, a full scan finished | Look at the bottom of the "To do" screen while it searches, then hover the rows; swap one item and wait a few seconds | "Equipment upgrades (protection, AH items up to 1g): checking N of M..." then up to 3 rows "slot: item +stats" with the price, usable items at your level only; the tooltip shows score, changes and what it replaces; "Buy" then "Buy ... spend X" buys the item (it leaves the list); after the swap it searches again | equipment upgrades (D65, D66) |
| R20 | AH open, then stay until the next automatic scan (about 15 min) | Watch the second line of the "To do" screen after the first scan; stay for the second scan; then Advanced > History; `/reload` | after the first scan "next update in N min · stay at the AH until then to measure what sells"; after the second the hint is gone and History says "Last comparison: N items"; in `timings` the `evaluate_items` passes stop within a minute or so of the scan instead of running every 6 s until the AH closes (D67) | evidence |
| R21 | a merchant, Blinding Powder or another item bought through ForeverGold that merchants refuse | Try to sell it to the merchant (right click), close the merchant, `/reload` | Blinding Powder is never a merchant offer; for another refused item: the trace has `no_vendor` with source `refused` (or `merchant_refused` with the candidates, or `no_money` after a sale for nothing) and its merchant offer is gone; the "Merchants do not buy it" button removes a merchant offer at once (D68) | evidence |
| R22 | AH scan finished (any place afterwards), Warrior with Mining | "What to gather" on the "To do" screen (or `/fg gather`); hover Silver Ore and Iron Ore | the Gathering tab: Mining skill on top, ores/stones/gems and cloth with AH price, on sale, sold/h; Silver Ore "Smelt: Silver Bar", Iron Ore "Sell as it is"; out-of-reach rows grey with (+N); tabs and button readable at the minimum width (D69) | evidence |
| R23 | away from the AH, then at the AH with ore or cloth in the bags | `/fg`; "Set a goal"/"Edit", type `100 Riding`, Enter; then open the AH and wait for the prices | dark flat window like the approved mock-up: coin, name, gear, close; goal card with gold, bar and what is missing; away: "Go to the auction house" card and 4 gathering rows with item icons; at the AH: "What to do now" with up to 3 cards (icon, sentence, reason, green gain, one button) and the gathering line; the gear opens the tabs and goes back; nothing overlapping (D71) | evidence |
| R24 | AH open, a full scan finished, then `/reload` | After the scan `/reload`; read `ForeverGoldDB.diagnostics.gearFinder` | `candidates` and `results` are those of the scan, not 0 after the reload (D72) | SavedVariables |
| R25 | AH open, a full scan finished, a recipe with a margin on the main page or in Crafting | Click the recipe row (Crafting) or "See the recipe"/"Buy materials" on its card; read the materials; if the button shows, click it, then once per purchase ("Get the price", "Buy") | page with one row per material: needed, in bags, missing, where (Auction house / Merchant / Make it / In bags) and "you can also gather it" for ore, stone, leather, cloth; after the purchases the rows say "Bought", the bags hold the missing units, the chat says how much was spent; "< Back" returns to the list (D73) | screenshot + SavedVariables |
| R26 | a full scan finished, then `/reload` within 2 h | `/fg` at the AH and away; Crafting tab | the main page and Crafting show the recipes at once with "prices N min ago"; `ForeverGoldDB.lastView.saved` lists keys and listings; ForeverGold.lua size noted (D74) | SavedVariables |
| R27 | window open, gear (advanced view) | Open every tab: Actions, Opportunities (and an offer's details), Crafting, History, Settings | buttons flat like the main page (grey; gold for Buy, Buy all, Sell); check boxes are dark squares with a gold mark and toggle also by clicking the label; Settings boxes and the goal box accept typing; the details window is flat with its own close (D75) | screenshot |
| R28 | AH open, a recipe with "Buy materials" | Click "Buy materials", then "Buy" when the price shows; if refused, also Opportunities -> an offer's details -> get the price | the price arrives within a few seconds and the purchase completes; if the game refuses, the page says so at once (no 30 s wait) and the chat line says "the game blocked the request"; `ForeverGold.lua` back near 6-7 MB after a scan and `/reload` (D76) | SavedVariables |
| R29 | AH open, the recipe page of a recipe with AH materials | "Search X": then press the AH's Search, pick X, set the quantity shown and buy with the game's button; then "Next material" | the name appears in the AH search box; the game's purchase works (no "action failed because of an addon"); the page's "in bags" column follows the bags and the material turns "In bags" (D77) | screenshot |
| R30 | AH open, recipe page with AH materials | "Search X": click the only result, set the quantity shown, Buy Now; wait for the bags | the AH lists only X (exact match works with quotes on Forever); the purchase goes through with no "action failed because of an addon"; the next material is searched by itself (D78) | verified 2026-12-10 10:57-11:00 (Mac, build 71346): exact search listed only Coarse Stone, owner bought with the game's button without errors, crafted and posted 20 Coarse Grinding Stone through Forever Gold (11:00:26). Auto-next not yet seen (one-material recipe) |
| R31 | client restarted (new file), go to the auctioneer | Open the AH; read the panel on its right; "Shop" on a recipe, buy with the game's button; ">" and "FG"; close the AH | the panel opens with the AH, same height, at its right edge; goal, price age, three actions, shopping list; in shopping the exact name is searched, after the purchase the next material is searched by itself; the arrow leaves a small FG tab; the panel and the tab close with the AH; no "action failed because of an addon" (D79) | verified 2026-12-10 11:16-11:30 (Mac, build 71346): panel docked at the AH's right edge, same height (screenshot); shopping for Silver Rod searched Silver Bar (2842), then by itself Rough Grinding Stone (3470) when the AH was reopened; owner bought with the game's button, no block; 8 Silver Rod (6338) posted through Forever Gold at 13s 43c, one per click. Found and fixed (114e61b): material names cut by the recipe suffix, hidden rows not counted |
| R32 | AH open with a Copper Shortsword or another item listed far above the merchant price; then an automatic scan | Look at the panel and the Sell tab; during the scan look at the "Post" buttons | the item is not offered for sale (Sell tab: "with a suspicious AH price"); during the scan the buttons read "Scanning..." and are disabled, then come back; no "no answer" posts in the trace (D82) | screenshot + SavedVariables |
| R33 | ARIANOLOVER, client restarted with this build; a battleground with Forever Gold loaded but not used | Play the battleground, then `/reload` or log out | no error window from Forever Gold; `ForeverGoldDB.diagnostics.errors` lists what failed, if anything, with `instance = "pvp"` (D84) | SavedVariables |
| R34 | Mac, AH open, crafted First Aid Kit (or another stackable crafted item) in the bags | "Sell" from the panel or the Sell tab | the auction is created (`posted`); `ForeverGoldDB.posts` shows `commodity = true` (D85) | SavedVariables |
| R9 | anywhere | `/reload` | — (saves deposit checks, auto-scan and Buy all traces) | evidence |

## Installing the alpha

1. Close the game or stay at the character screen.
2. Back up `World of Warcraft\_forever_\WTF\Account\<account>\SavedVariables\ForeverGold.lua` if it exists.
3. Extract `release\ForeverGold-0.1.0-alpha.3.zip` into
   `World of Warcraft\_forever_\Interface\AddOns\` (the result must be
   `AddOns\ForeverGold\ForeverGold.toc`).
4. Launch, enable **ForeverGold** in the addon list, log in with a character.

**Rollback:** close the game, delete `Interface\AddOns\ForeverGold\` and, if
you want to go back to the previous data, restore the backup of `ForeverGold.lua`
(or delete it to start from scratch).

## Session 1 — loading and diagnostics (no AH)

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 1.0 | Full client restart, AddOns list at character selection | "Forever Gold" with the gold infinity icon instead of the question mark | screenshot |
| 1.1 | Login | no Lua errors | any errors (with `/console scriptErrors 1`) |
| 1.2 | `/fg diagnostics` | summary in chat: build, symbols present, events registered/rejected | chat text (or screenshot) |
| 1.3 | `/fg` | window with 5 tabs; resizable; ESC closes it | screenshot at two resolutions/UI scales |
| 1.4 | `/fg demo` | table with data labelled DEMO; clicking a row opens the detail view | screenshot |
| 1.5 | `/reload`, then `/fg diagnostics` | "Loads of saved data" increases by 1 | number |
| 1.6 | Logout/login and full restart, then `/fg diagnostics` | the counter keeps growing | numbers → flag `persistence` |

After the session: send `WTF\...\SavedVariables\ForeverGold.lua` (it contains
only build, symbols, events, counts and trace; no seller names).

## Session 2 — read-only AH

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 2.1 | Open the AH, `/fg scan` | state: requested → receiving → reading → "partial observation (completeness not yet verified)" | total time, rows, keys, units shown in the status bar |
| 2.2 | During the scan | no noticeable game freeze | FPS before/during (even approximate); `/reload` then read `diagnostics.timings` (longest frame per phase) |

Live server 1.60.1.70790, 2026-11-06 (API-AUDIT rows 19–21): 2.1 passed
three times with the AH kept open (answers after 171–203 s, about 158,000
rows, read in 35 s). 2.2 measured: replica read and grouping stay at most
11 ms per frame; one or two frames of 50–70 ms remain per scan on the items
with 3,000–4,500 auctions.
| 2.3 | `/fg scan` right after | refusal or `no_response`: shows whether a cooldown exists | message and elapsed time |
| 2.4 | After the scan, `/reload` | every scan saves 8 multi-unit rows and 6 raw item strings with the snapshot | compare 2–3 rows (which I will point out from the file) with the AH window: total or per-unit price? → flag `replicateBuyoutIsTotal` |
| 2.5 | Search a material by hand in the native AH | the Opportunities tab updates the item (passive observation) | whether the item is a commodity or an individual auction |
| 2.6 | Close the AH during a scan | state cancelled or partial "AH closed", no errors | screenshot |
| 2.7 | Detail view of a vendor opportunity | expanded formula; compare the vendor price with the merchant's real one | real price → flag `sellPrice` |
| 2.8 | Detail view → "Refresh quote" | "quote still valid/changed" | result |
| 2.9 | With a popular AH addon active (e.g. Auctionator), repeat 2.1 and 2.5 | no errors; possible `search_changed` suspension | result |

## Required measurements

- Frame time during reading with a 2 ms budget (Settings does not expose it
  yet: default value).
- Addon memory after a scan (`/run UpdateAddOnMemoryUsage() print(GetAddOnMemoryUsage("ForeverGold"))`, if available on Forever).
- Size of `ForeverGold.lua` after 1, 3 and 7 days.

## Not required for the alpha

Purchases, auctions, cancellations: not implemented. The mutating checks of
phase 6 will use a cheap item chosen by the owner.

## Session 3 — assisted purchase with a small budget

Requires `0.1.0-alpha.2`. Spends real gold, but only with your click.

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 3.1 | Settings: tick "Assisted purchases (experimental, one click per purchase)", cap per purchase 20 (silver), Save | — | — |
| 3.2 | AH open, scan (if the cooldown allows it) | "Probable gain" banner if there are vendor margins | banner text |
| 3.3 | Click the cheapest vendor row | detail view with "How to:" and "Plan: buy N x … for …" | screenshot |
| 3.4 | "1. Get quote" (commodity) or "1. Find auction" | quote within the plan, "2. Buy: spend X" button active; if the price went up: "Stopped:" and nothing spent | text |
| 3.5 | "2. Buy: spend X" | in chat "bought N x …"; items in bags | gold before/after |
| 3.6 | Go to any merchant, sell **only** those items, close the merchant window | in chat "merchant: gained …" and "Matches: realised gain …"; the first time "Vendor price now verified" | text |
| 3.7 | Reopen `/fg` | the vendor opportunities switch to "VERIFIED" and the banner turns green | screenshot |

Do not sell anything else during the same merchant visit and do not repair: the
gold comparison must be exact.

## Session 4 — AH fee and deposit (guided)

Uses an item the owner chooses (default: 20 Copper Bars). ForeverGold does
not post: you post from the native AH window.

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 4.1 | AH open, Settings → "Fee and deposit test" (or `/fg feetest`) | chat: deposit quoted for 2/8/24 h and a suggested price (indicative: only the quote at posting is reliable) | quotes |
| 4.2 | Post **all** the bars from the AH window (Sell tab), any duration (2/8/24 h, default 8 h) | chat: "Deposit paid: X … It matches the N h quote: deposit verified" | deposit and duration |
| 4.3 | Wait for the sale (may take hours; `/fg feetest status` shows the stage) | — | — |
| 4.4 | Open any mailbox (no need to take the mail) | chat: "Sale invoices read … fee X%. Fee verified" | fee |
| 4.5 | `/reload`, then send the file for the audit | fee and deposit recorded in `ForeverGoldDB.verifiedRuntime` | — |

## Session 5 — Crafting tab (read-only)

Nothing is crafted, learned or changed. Character professions: Mining
(Smelting window), Blacksmithing, Cooking, First Aid. The recipes are read
once per window and kept; after that the tab needs no command.

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 5.1 | First time only: open each profession window once | nothing visible | — |
| 5.2 | Scan the AH, then open `/fg` → **Crafting** | professions with skill; "N recipes, M priced"; two tables: recipes you know, recipes you could learn | screenshot |
| 5.3 | Hover a row | reagents with their cost, exits, listings already on the AH | — |
| 5.4 | Open a few merchant windows (trade goods, general goods, cooking and blacksmithing suppliers), then the Crafting tab | "Merchant prices known: N items" grows; recipes with thread, flux or spices appear, hovering shows "(merchant)" on those reagents | screenshot |
| 5.5 | Learn a recipe from a trainer (optional) | the recipe moves to "recipes you know" by itself | — |


## Session 6 — automatic scan (read-only)

Whether the game accepts the AH request without a click is not known on
Forever: this session is the test. Nothing is bought.

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 6.1 | Settings: tick "Scan the AH by itself when the cooldown ends", open the AH window | status line: "auto-scan in N min" (or a scan starts at once if the cooldown is over) | screenshot |
| 6.2 | Stay at the auctioneer until the countdown ends | chat: scan finished, as with the button; or status "auto-scan off: the game blocked the request" | screenshot |
| 6.3 | Stay away for a while (optional) | further scans every cooldown until the game disconnects for inactivity | time of the disconnect |


## Session 7 — deposit check (read-only, automatic)

Needs at least 5 different sellable, unbound items in the bags (trade
goods, cloth, food, gear). Nothing is posted.

| # | Action | Expected result | To record |
| --- | --- | --- | --- |
| 7.1 | Open the AH and wait 3 s | nothing visible; `ForeverGoldDB.depositChecks` gets up to 8 items with the quotes for 2/8/24 h | `/reload` when asked |
| 7.2 | Crafting tab, hover a row sold on the AH | "AH deposit about X (8 h) ... (formula checked on your items)" once 5 items matched, "(estimated)" before | screenshot |
