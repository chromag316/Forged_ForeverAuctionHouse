# Forged Forever Auction House

Market data, price suggestions and your own trading results inside Blizzard's
auction house window on WoW Forever. There is no separate window: everything is
added to Blizzard's auction house UI, in its own look.

## Install

Copy the `Forged_ForeverAuctionHouse` folder to
`World of Warcraft\_forever_\Interface\AddOns\`. Restart the client (a new addon
folder needs a full restart) and enable the addon at character select.

Settings are in Esc > Options > AddOns > **Forever Auction House** (see
[Settings](#settings)). Commands start with `/fah` (`/fah` alone lists them).

## Pages

The addon adds three tabs after Blizzard's Buy, Sell and Auctions: **Sell From
Bags**, **Market** and **Ledger**, and adds to Blizzard's Buy and Sell pages.

### Buy page

![Buy page](screenshots/screenshot-1.jpg)

- **Full Scan**: a button at the bottom right, on every page except an opened item
  and Auctions (Blizzard's own buttons are there). It searches the whole auction house
  (an empty search) and loads every page as fast as the server's rate limit allows.
  Every item's lowest price goes into the price history, and the pages show up in
  Blizzard's results list as they arrive. Progress is shown at the bottom, right
  after your money; the end message is printed in chat.
- **Bottom bar**: while no scan runs it sums up the market data: items tracked,
  listed, with sales data, and the time of the last full scan.
  - While starting: `Rate limited. Waiting before starting...` (the server's rate
    limit isn't ready yet), then `Waiting for server response...` until the first page.
  - Progress: `Scanning... (1,180 of ~1,830 items)`. The total is an estimate from the
    last completed scan on this realm and faction (the server doesn't say how many items
    a search returns); before the first completed scan it shows
    `Scanning... (1,180 items)`.
  - End messages: `Scan complete: 4,210 items (95s)` (auto scan),
    `Full scan complete: 4,210 items (95s)`, `Stopped by user: 1,180 items (30s)`,
    `Stopped: New search started`,
    `Stopped: Server timeout`, `Stopped: Server error`.
  - It stops when the list is complete, when you click **Stop Scan** or start your
    own search, or when the auction house closes. It keeps going when you open an
    item or change tabs, and its progress shows in the bottom bar there too.
  - It pauses while an item is in the Sell form ("Scan paused while you sell"), so
    Blizzard's **Create Auction** button doesn't flicker while the scan asks the
    server for pages, and goes on once the form is empty or you leave Sell.
  - A scan only gives the lowest price per item, not every auction. Forever's
    `ReplicateItems` ("get all") does nothing, so a paged search is the only way.
- **Auto scan**: a scan also starts by itself shortly after the auction house opens
  on the Buy page, if the last completed scan finished at least the interval ago
  (5, 10 or 15 minutes; 10 by default), and keeps going if you open an item or
  change tabs. Your own search, Stop, a server error or timeout, or one completed
  auto scan end auto scanning until you open the auction house again. Turn it on or
  off and pick the interval on the settings page, or with `/fah autoscan on`, `off`
  or `/fah autoscan 15` (on by default, saved); turning it off also stops a running
  auto scan. There's no 15-minute wait as for retail's "get all" scan: Forever
  doesn't have that one, and a paged search can run at any time.
- **% of market value**: every price in the auction house lists also shows its
  percentage of the item's market value, colored as in aux: blue under 50%, green
  under 80%, yellow under 110%, orange under 135%, red above. Nothing is shown for
  items without a market value yet. Turn it on or off on the settings page or with
  `/fah percent`.
  - Browse results: the lowest price, in the left part of the Price column.
  - Commodity auctions: right after the unit price, right-aligned so the numbers line
    up. Item auctions: right after the buyout, which is the price of one item (the
    quantity beside it is how many are listed at that price).
- **Experimental: sortable % column.** The settings page or `/fah percent column`
  (then `/reload`) moves the % into its own column (header "%") right after Price in
  the browse results, as in the screenshot. Click its header to sort by % (low to
  high, high to low, back to the server's order). Pages that arrive later are sorted
  in; a new search or a click on one of Blizzard's headers ends the % sort. Off by
  default: it writes into Blizzard's own table and results, which can make the client
  block buying ("Interface action failed because of an AddOn"). If buying fails, turn
  it off again (settings page or `/fah percent column`) and `/reload`.

### Sell page

![Sell page with the % of market value](screenshots/screenshot-2.jpg)

- Right of the Unit Price input: the price you entered as a % of the item's market
  value, colored like the lists. Nothing is added to Blizzard's form itself (it posts
  auctions, a restricted call): the text is on the addon's own frame and only reads
  the form.
- The auctions of the item you're posting (the list on the right) show their % of
  market value too.

### Sell From Bags

![Sell From Bags](screenshots/screenshot-3.jpg)

Price suggestions for what's in your bags.

- **Columns**:
  - Quantity: all unbound stacks of the item in your bags.
  - Price: the suggested price per item, 1 copper under the lowest listing (or the
    market value when nothing is listed).
  - %: that price as a % of the market value, colored as on the Buy page.
  - Estimated Value: what they all bring at that price after the 5% cut. The deposit
    isn't counted: it's refunded when an auction sells.
  - Notes (untitled), explained beside the portrait: **high** (the lowest listing is
    10% or more above market value), **rising** (the 24-hour price trend is up 5% or
    more), **few data** (little price history behind the numbers).
- The list starts with the highest Estimated Value. Click a column header to sort by
  it (once ascending, again descending, with Blizzard's sort arrow); rows without a
  value go last, and the sort is kept until you reload.
- Hover a row for the item tooltip and how old its price is ("Price from scan 6 min
  ago" or "Price checked just now"). Click a row to open Blizzard's Sell page with the
  item in it.
- It refreshes when opened, when your bags change and after each scan. The refresh
  button recalculates from your bags and the stored prices; it doesn't ask the server.
- Item names are shown as in Blizzard's Buy list: items with a random suffix have
  their full name ("Birchwood Maul of the Eagle"), gear has its level, so each variant
  is its own row. An item the client hasn't loaded yet shows as a gray `item:ID` until
  its name arrives.
- `/fah strategy` prints the top 5 in chat.

### Market

![Market page: Price History](screenshots/screenshot-4.jpg)

Everything about one item. Search for it with the search box at the top left (with
several matches, click one in the list). Only items a scan has seen can be found.
As on the Buy page, shift-click an item (in your bags, on the character sheet or a
link in chat) while the search box has focus to put its name in the box.

- **Left panel**, in three groups:
  - **Price**: list price (the lowest listing) and how many are listed, market value, the 24-hour trend.
  - **Demand**:
    - Sales: estimated sold per day. "Sold" means listings that disappeared between
      scans, which includes auctions that expired or were cancelled, so it's an upper
      bound. Its color is the data confidence: green high (8+ scans in the last 3 days
      and 3+ days of data), yellow medium, gray low (no market value yet, under 3
      scans or under a day of data). Hover it for the scans and days behind it. With
      low confidence the other figures that rest on the history are grayed too.
    - Days of supply: how long what's listed would last at that pace ("1.9 days"),
      marked green "(fast)" under 2 days and red "(slow)" over 14.
  - **Competition**: when an item is shown, the page asks the server for its listings
    (the same search Blizzard's Buy page sends; it waits for the rate limit, and not
    while a scan runs). Opening the item in Blizzard's Buy page updates it too.
    - Wall: the first price with at least 10% (and 20+) of the listed quantity, where
      a new listing would end up.
    - Your listings: how many you have at your lowest price, and whether that's the
      cheapest (green; a tie counts) or undercut (red) by how many of others' units.
    - Wall and Your listings are grayed when the listings are over 5 minutes old or
      only partly loaded.
    - Supply: the quantity listed now vs. the time-weighted average over the last 7
      days, with the difference in %.
- **Right panel**, two tabs:
  - **Timing** (shown first; below).
  - **Price History**: a 30-day graph of the daily lowest price (gold), daily highest
    (gray), the market value (blue) and estimated sales per day (gray bars). Older
    days come from the daily summaries, the last 3 from the scan detail; between
    changes the last price carries over.
  - The refresh button above the panel asks the server for the item's listings again.
- **Profit after costs** (under both tabs):
  - Flip margin: buying at the lowest price and reselling at market value, after the
    5% cut, per item and in % of the buy price (green a profit, red a loss).
  - Deposit: per item, from the client's own calculation for the duration Blizzard's
    Sell page has selected (other items than stackables only while you have one in
    your bags). With sales data, the expected loss: the deposit is refunded on a sale,
    so what's lost is the deposit times the chance the auction doesn't sell.
  - Vendor: only when a vendor beats the auction house: it pays more than the lowest
    listing, or sells it for less (vendor prices are learned at merchants).

![Market page: Timing](screenshots/screenshot-5.jpg)

- **Timing**:
  - The lowest price by time of day (3-hour blocks, your local time) and by day of
    week, as bars around the item's usual level: green above it (pricier than usual,
    a time to sell), red below (cheaper, a time to buy); faint with fewer than 2 scans
    behind them. Each bar is labeled with its block's start (00:00 to 21:00, hh:mm).
    Below, in larger text, the best times, one per line ("Best to buy: 00:00-03:00,
    Fri." / "Best to sell: 12:00-15:00, Mon."). It's built from listings, not sales: a pricier
    time means the cheap listings were gone or fewer were selling.
  - Collected by every scan: the price relative to the market value (so a trend
    doesn't look like a time pattern) and the quantity. Older scans count less (half
    every 10 days); nothing older than 30 days.

### Ledger

![Ledger: Sales](screenshots/screenshot-6.jpg)

Your own results, for all your characters on the realm and faction, kept 90 days.

- **Sales**: Quantity, Total Price (sold for, after the 5% cut), Unit Price.
- **Purchases**: Quantity, Total Price (bought for, in total), Unit Price.
- **Expired**: expired and cancelled auctions (the row tooltip says which), with an
  estimate of the Deposit Loss (the deposit for the Sell page's selected duration).
- Each list ends with how long ago, right-aligned. Click a header to sort; click a
  row to open the item in Blizzard's Buy page.
- Below the list: the last 30 days' sales and spending.
- Recorded: purchases when they go through in Blizzard's Buy page (stackable items
  when the server confirms, other items when a buyout completes; bids aren't
  purchases); sales and expired or cancelled auctions from their mails, read when
  you open your mailbox (a sale whose mail you never open isn't seen). Nothing is
  bought, posted or taken from the mail.

![Ledger: Purchases](screenshots/screenshot-7.jpg)

![Ledger: Expired](screenshots/screenshot-8.jpg)

## Tooltip lines

Price lines on every item tooltip: label on the left, price on the right, in the
tooltip's standard font and Blizzard's coins. Prices are for one item, also when the
tooltip is for a stack.

- **Vendor**: Blizzard's own "Sell Price:" line, relabeled "Vendor:" with one item's
  sell price (on by default).
- **Market**: the market value from the price history (on by default).
- **Today**: today's lowest price and its % of the market value.
- **Vendor Buy**: the vendor buy price, learned when you open a merchant window
  ("limited" if the merchant's stock is limited).
- **In mailbox**: how many you bought that wait in the mailbox (on by default; shown
  only when there are some). Your other characters on the realm and faction are added
  in parentheses ("3 (+2 on other characters)"). A purchase counts at once; when you
  open the mailbox the "Auction won" mails take over, and taking the item clears it.
  A purchase never seen in the mailbox is dropped after an hour.
- Turn each line on or off on the settings page. `/fah tooltip` lists the lines with
  their on/off state; `/fah tooltip <line>` toggles one (`sell price` for the Vendor
  relabel, `market`, `daily`, `vendor buy`, `mailbox`).

## Settings

Esc > Options > AddOns > **Forever Auction House** (or `/fah settings`), in
Blizzard's own checkboxes:
- **Scanning**: auto scan on or off, and its interval (5, 10 or 15 minutes,
  greyed out while auto scan is off).
- **Auction lists**: the % of market value, and the experimental sortable % column
  (needs `/reload`).
- **Item tooltips**: each of the tooltip lines above.

The `/fah` commands change the same settings, and the page shows them when opened.

## Market data

- **Price history**: while you use Blizzard's auction house, the lowest unit buyout
  of every item that appears in a search is recorded for the day: browse results, and
  the individual auctions when you open an item. At midnight the day's minimum becomes
  a data point (up to 11 are kept). An item's **market value** is the weighted median
  of those points, newer days weighing more (as in aux). Kept per realm and faction.
  - `/fah value <item>`: shift-click an item (or give an item ID) to see its value,
    today's minimum and days of history.
  - `/fah history`: how many items are recorded; `/fah history clear` clears them.
- **Scan data**: every scan stores, per item, the lowest price and quantity available
  (only when something changed). After a completed scan, items that disappeared get
  quantity 0. Detail is kept for 3 days, then folded into daily summaries kept for 30
  days. From it: the current price and quantity, estimated sales per day (quantity
  drops between scans; at least 6 hours of data), the price trend (last 24 hours vs.
  the two days before) and volatility.
- **Checked prices**: a scan's prices get old fast (cheap listings are bought within
  minutes). When you open an item in Blizzard's Buy page, its exact lowest price and
  quantity replace the scan's until the next scan sees the item. Sales, trend and
  volatility still come from scans only.

## Development notes

- Forever uses the modern `C_AuctionHouse` API and Lua 5.1, not the 1.12 API.
- Blizzard's UI (`Blizzard_AuctionHouseUI`) is load-on-demand. Features hook it on
  the `AUCTION_UI_LOADED` message from `Core.lua`.
- Hook Blizzard's frames with `hooksecurefunc` / `HookScript` only. Replacing its
  functions, or showing and hiding its panels from addon code, taints them.
- The addon's tabs are added the way LibAHTab (used by Auctionator) does it, which
  avoids taint: they aren't added to Blizzard's tab list (`Tabs.lua`). With
  Auctionator installed, they're created through LibAHTab so the tabs line up.
- Buying, bidding, posting and cancelling are restricted calls and must come from
  a click.
- Use the client's default look: Blizzard templates and font objects, no custom themes.
- **Tests** (`tests/`, needs Node.js): `cd tests`, `npm install` once, then `npm test`.
  It checks that every file in the .toc parses (Lua 5.1, well-formed XML) and uses
  no unknown globals (the allowed WoW globals are listed in `tests/check.js`; add new
  ones there), then runs the specs in `tests/spec/` in a Lua 5.1 interpreter
  (fengari) with stubs for the client. `npm test history tabs` runs only those
  specs. The tests can't replace checking in game: layout, taint and the real
  server aren't covered. The `tests` folder isn't needed in the installed addon.
- Blizzard's Forever UI source: [Gethe/wow-ui-source, branch `forever`](https://github.com/Gethe/wow-ui-source/tree/forever/Interface/AddOns/Blizzard_AuctionHouseUI).

## Author

Developed by Chromag316. Questions, bugs and ideas: open an issue on
[GitHub](https://github.com/chromag316/Forged_ForeverAuctionHouse/issues).

## License

[MIT](LICENSE), © 2026 Chromag316.

## Credits

Inspired by [aux](https://github.com/shirsig/aux-addon) by shirsig and the Turtle WoW fork
[OldManAlpha/aux-addon](https://github.com/OldManAlpha/aux-addon), via Forged Auction House:
the market value method and the % colors follow aux. The code is this addon's own.
