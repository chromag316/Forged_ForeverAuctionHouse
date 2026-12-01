local _, ns = ...

-- "Market" tab in Blizzard's auction house window
--
-- Laid out like Blizzard's Sell view: statistics in the left panel (where
-- the Sell view has its item and price inputs), the 30-day graph in the
-- right panel (where it has its list of auctions, same background).
--
-- Pick an item with the search box (the only way to pick one); the left
-- panel shows its current price, market value, volatility, sales velocity,
-- trend and order book (OrderBook.lua); the right panel a 30-day graph:
--   gold line   daily lowest price
--   gray line   daily highest price
--   blue line   market value (price history)
--   gray bars   estimated sales per day
-- or (its "Timing" tab) the 7- and 30-day averages and the price by time of
-- day and weekday (Market.Timing);
-- and under the graph, profit after costs: flip margin, deposit and its
-- expected loss, break-even buy price and vendor prices.
-- Data: Market.lua (daily summaries for 30 days, scan snapshots for 3 days)
-- and the price history. The graph is drawn with the client's own line and
-- texture widgets. The tab itself is added by Tabs.lua.

local MarketTab = {}
ns.MarketTab = MarketTab

local TAB_ID = "Market"
local TAB_TEXT = "Market"
local DAYS = 30
local MAX_MATCHES = 8

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant

-- Colors (r, g, b)
local LOW_COLOR = { 1, .82, 0 }
local HIGH_COLOR = { .6, .6, .6 }
local VALUE_COLOR = { .3, .6, 1 }
local BAR_COLOR = { .5, .5, .5 }

local panel, selectedKey

local function Money(c) return c and ns.FormatMoney(c) or "---" end
local function Count(n) return ns.FullScan and ns.FullScan.Count(n) or tostring(n) end
local function Hex(c)
    local function byte(v) return math.floor(v * 255 + .5) end
    return ("|cff%02x%02x%02x"):format(byte(c[1]), byte(c[2]), byte(c[3]))
end

------------------------------------------------------------------------
-- Search
------------------------------------------------------------------------

-- Tracked items whose name contains `text` (exact name match first).
function MarketTab.Find(text)
    text = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return {} end
    local exact, partial = {}, {}
    for _, key in ipairs(ns.Market.Keys()) do
        local itemID = tonumber(key:match("^(%d+)"))
        -- Suffixed items ("of the Eagle"): only their full stored name.
        local name = itemID and (ns.Market.Name(key) or (not ns.Market.Suffixed(key) and GetItemInfo(itemID)) or nil)
        if name then
            local lower = name:lower()
            if lower == text then
                exact[#exact + 1] = { key = key, itemID = itemID, name = name }
            elseif lower:find(text, 1, true) then
                partial[#partial + 1] = { key = key, itemID = itemID, name = name }
            end
        end
    end
    table.sort(partial, function(a, b) return a.name < b.name end)
    for _, m in ipairs(partial) do exact[#exact + 1] = m end
    return exact
end

------------------------------------------------------------------------
-- Graph
------------------------------------------------------------------------

local function Pool(list, create)
    local used = 0
    return function()
        used = used + 1
        local obj = list[used]
        if not obj then
            obj = create()
            list[used] = obj
        end
        obj:Show()
        return obj
    end, function()
        for i = used + 1, #list do list[i]:Hide() end
    end
end

local function DrawGraph(key)
    local g = panel.graph
    local plot = g.plot
    local width, height = plot:GetWidth(), plot:GetHeight()
    local series = ns.Market.DailySeries(key, DAYS)
    local value = ns.History.Value(key)

    local lo, hi, maxSold = nil, nil, 0
    for _, e in ipairs(series) do
        if e.min then lo = lo and math.min(lo, e.min) or e.min end
        if e.max then hi = hi and math.max(hi, e.max) or e.max end
        maxSold = math.max(maxSold, e.sold or 0)
    end
    if value then
        lo = lo and math.min(lo, value) or value
        hi = hi and math.max(hi, value) or value
    end

    local nextLine, doneLines = Pool(g.lines, function() return plot:CreateLine(nil, "ARTWORK") end)
    local nextTex, doneTex = Pool(g.textures, function() return plot:CreateTexture(nil, "BORDER") end)
    local nextLabel, doneLabels = Pool(g.labels, function()
        return g:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    end)

    if not lo then
        g.empty:Show()
        doneLines(); doneTex(); doneLabels()
        return
    end
    g.empty:Hide()
    if hi <= lo then hi = lo + math.max(1, lo * .1) end
    local pad = (hi - lo) * .08
    lo, hi = math.max(0, lo - pad), hi + pad

    local function X(i) return (i - 1) / (DAYS - 1) * width end
    local function Y(price) return (price - lo) / (hi - lo) * height end

    -- Price gridlines and labels
    for i = 0, 4 do
        local price = lo + (hi - lo) * i / 4
        local y = Y(price)
        local line = nextLine()
        line:SetThickness(1)
        line:SetColorTexture(1, 1, 1, .08)
        line:SetStartPoint("BOTTOMLEFT", plot, 0, y)
        line:SetEndPoint("BOTTOMLEFT", plot, width, y)
        local label = nextLabel()
        label:ClearAllPoints()
        label:SetPoint("RIGHT", plot, "BOTTOMLEFT", -6, y)
        label:SetText(Money(price))
    end
    -- Day labels: the first starts at the graph's left edge and the last
    -- ends at its right edge (centered, they'd run into the price labels and
    -- past the border); the middle one is centered on its day.
    for _, mark in ipairs({ { 1, DAYS .. " days ago", "TOPLEFT" }, { 16, "15 days ago", "TOP" },
                            { DAYS, "today", "TOPRIGHT" } }) do
        local label = nextLabel()
        label:ClearAllPoints()
        label:SetPoint(mark[3], plot, "BOTTOMLEFT", X(mark[1]), -4)
        label:SetText(mark[2])
    end

    -- Sales bars (bottom quarter of the plot)
    if maxSold > 0 then
        local barWidth = math.max(2, width / DAYS - 3)
        for i, e in ipairs(series) do
            if (e.sold or 0) > 0 then
                local bar = nextTex()
                bar:SetColorTexture(BAR_COLOR[1], BAR_COLOR[2], BAR_COLOR[3], .5)
                bar:ClearAllPoints()
                bar:SetPoint("BOTTOM", plot, "BOTTOMLEFT", X(i), 0)
                bar:SetSize(barWidth, math.max(1, e.sold / maxSold * height * .25))
            end
        end
    end

    -- Market value line
    if value then
        local line = nextLine()
        line:SetThickness(1.5)
        line:SetColorTexture(VALUE_COLOR[1], VALUE_COLOR[2], VALUE_COLOR[3], .8)
        line:SetStartPoint("BOTTOMLEFT", plot, 0, Y(value))
        line:SetEndPoint("BOTTOMLEFT", plot, width, Y(value))
    end

    -- Lowest / highest price lines; gaps where the item wasn't listed, a dot
    -- for a lone day.
    local function Series(field, color, thickness)
        for i, e in ipairs(series) do
            local v = e[field]
            if v then
                local nextE = series[i + 1]
                local prevE = series[i - 1]
                if nextE and nextE[field] then
                    local line = nextLine()
                    line:SetThickness(thickness)
                    line:SetColorTexture(color[1], color[2], color[3], 1)
                    line:SetStartPoint("BOTTOMLEFT", plot, X(i), Y(v))
                    line:SetEndPoint("BOTTOMLEFT", plot, X(i + 1), Y(nextE[field]))
                elseif not (prevE and prevE[field]) then
                    local dot = nextTex()
                    dot:SetColorTexture(color[1], color[2], color[3], 1)
                    dot:ClearAllPoints()
                    dot:SetPoint("CENTER", plot, "BOTTOMLEFT", X(i), Y(v))
                    dot:SetSize(4, 4)
                end
            end
        end
    end
    Series("max", HIGH_COLOR, 1.5)
    Series("min", LOW_COLOR, 2)

    doneLines(); doneTex(); doneLabels()
end

------------------------------------------------------------------------
-- Item view: statistics in the left panel
------------------------------------------------------------------------

local function Pct(x, signed)
    if not x then return "---" end
    local v = math.floor(x + .5)
    return ((signed and v > 0) and "+" or "") .. v .. "%"
end

-- The left panel's rows: { key, label }; false = a small gap. (No "cost to
-- buy N" rows: Forever's commodity purchase already shows the exact price
-- for any quantity in Blizzard's buy view.)
local ROWS = {
    { "price", "Lowest now" }, { "value", "Market value" }, { "today", "Today's lowest" },
    { "volatility", "Volatility" }, { "trend", "Trend (24 h)" },
    false,
    { "sales", "Sales" }, { "sellthrough", "Sell-through" }, { "dayssupply", "Days of supply" },
    { "data", "Data" },
    false,
    { "below", "Below value" }, { "wall", "Wall" },
    false,
    { "sellers", "Sellers" }, { "own", "Your listings" }, { "supply", "Supply" },
}
local ROW_TOP = -96    -- first row, below the item display (12 + 72 + 8 + 4)
local ROW_STEP = 21
local ROW_GAP = 8
local LABEL_WIDTH = 110

-- Confidence (Market.Confidence) as shown after the Data row's text.
local CONFIDENCE_COLORS = { low = "|cffff5050", medium = "|cffffff00", high = "|cff40c040" }
function MarketTab.ConfidenceText(level)
    return ("%s(%s)|r"):format(CONFIDENCE_COLORS[level] or "", level)
end

-- With low confidence, the figures that rest on the history are grayed.
local DIM = "|cff808080"
local LOW_DATA_ROWS = { "volatility", "trend", "sales", "sellthrough", "dayssupply", "supply" }

-- Values for the rows (OrderBook.lua for below / wall / sellers / own),
-- and the order book's note. Without a book, the Below value row says why.
function MarketTab.RowValues(key)
    local s = ns.Market.Stats(key)
    local confidence = ns.Market.Confidence(s)
    local v = {
        price = s.listed and ("%s (%s listed)"):format(Money(s.price), Count(s.quantity or 0)) or "not listed",
        value = Money(s.value),
        today = Money(s.today),
        volatility = s.volatility and Pct(s.volatility * 100) or "---",
        sales = s.salesPerDay and ("~%s sold/day"):format(MarketTab.Decimal(s.salesPerDay)) or "---",
        trend = Pct(s.trend, true),
        data = MarketTab.DataText(s.scans, s.days),
        below = "---", wall = "---",
        sellers = "---", own = "---", supply = MarketTab.SupplyText(key, s.quantity),
    }
    v.sellthrough, v.dayssupply = MarketTab.DemandText(s.salesPerDay, s.quantity)
    if s.days then v.data = v.data .. " " .. MarketTab.ConfidenceText(confidence) end
    if confidence == "low" then
        for _, row in ipairs(LOW_DATA_ROWS) do
            if v[row] ~= "---" then v[row] = DIM .. v[row] .. "|r" end
        end
    end
    local OB = ns.OrderBook
    local book = OB.Get(key)
    if not book then
        if OB.IsLoading(key) then
            v.below = "loading..."
        elseif OB.Failed(key) then
            v.below = "no answer; try again in a minute"
        else
            v.below = "not loaded (not during a scan)"
        end
        return v, ""
    end
    local age = time() - book.t
    local note = "Order book: " .. (age < 60 and "just now" or (math.floor(age / 60) .. " min ago"))
        .. (book.complete and "" or ", partly loaded")
    if #book.levels == 0 then
        v.below = "nothing listed with a buyout"
        return v, note
    end
    if s.value then
        local below, cost = OB.BelowValue(book, s.value)
        v.below = below > 0 and ("%s for %s"):format(Count(below), Money(cost)) or "none"
    end
    local wallPrice, wallQuantity = OB.Wall(book)
    v.wall = wallPrice and ("%s at %s"):format(Count(wallQuantity), Money(wallPrice)) or "none"
    v.sellers, v.own = MarketTab.CompetitionText(book.competition, book.commodity)
    return v, note
end

local GOOD, BAD = "|cff40c040", "|cffff5050"
local FAST_DAYS, SLOW_DAYS = 2, 14

-- 1 decimal, with thousands separators: 2186.5 -> "2,186.5"
function MarketTab.Decimal(x)
    local whole = math.floor(x)
    local tenth = math.floor((x - whole) * 10 + .5)
    if tenth == 10 then whole, tenth = whole + 1, 0 end
    return Count(whole) .. "." .. tenth
end

-- Sell-through: share of what's listed that sells per day ("54% per day");
-- days of supply: how long what's listed lasts at that pace ("1.9 days",
-- fast under 2, slow over 14). "Sold" = listings that disappeared between
-- scans, which includes expired and cancelled ones.
function MarketTab.DemandText(salesPerDay, quantity)
    if not salesPerDay then return "---", "---" end
    if not quantity or quantity <= 0 then return "nothing listed", "---" end
    if salesPerDay <= 0 then return "0% per day", "no sales seen" end
    local through = salesPerDay / quantity * 100
    local throughText = (through < 1 and "<1" or tostring(math.floor(through + .5))) .. "% per day"
    local days = quantity / salesPerDay
    local daysText = MarketTab.Decimal(days) .. " days"
    if days < FAST_DAYS then
        daysText = daysText .. " " .. GOOD .. "(fast)|r"
    elseif days > SLOW_DAYS then
        daysText = daysText .. " " .. BAD .. "(slow)|r"
    end
    return throughText, daysText
end

-- What the figures rest on: "6 scans, 2.0 days" (scans of the last 3 days
-- since the item was first seen; days of data in all).
function MarketTab.DataText(scans, days)
    if not days then return "---" end
    local n = scans or 0
    return ("%s %s, %s days"):format(Count(n), n == 1 and "scan" or "scans", MarketTab.Decimal(days))
end

-- Sellers: exact, or "4 to 23" when the server names only some of a row's
-- owners (OrderBook.Competition); for commodities "at N prices" (the server
-- sends one row per price), for other items "(N auctions)". And your
-- listings: cheapest (or tied), or undercut by how many cheaper units of
-- others.
function MarketTab.CompetitionText(c, commodity)
    if not c then return "---", "---" end
    local sellers = c.sellersLow == c.sellersHigh and Count(c.sellersLow)
        or ("%s to %s"):format(Count(c.sellersLow), Count(c.sellersHigh))
    local auctions
    if commodity then
        auctions = ("%s at %s %s"):format(sellers, Count(c.auctions), c.auctions == 1 and "price" or "prices")
    else
        auctions = ("%s (%s %s)"):format(sellers, Count(c.auctions), c.auctions == 1 and "auction" or "auctions")
    end
    local own = c.own
    if not own then return auctions, "none" end
    local mine = ("%s at %s"):format(Count(own.quantity), Money(own.price))
    if not c.otherLowest or own.price <= c.otherLowest then
        return auctions, GOOD .. "cheapest|r: " .. mine
    end
    -- (the value column is ~214 px: keep it short)
    return auctions, ("%sundercut|r by %s: %s"):format(BAD, Count(c.cheaperUnits), mine)
end

-- Quantity listed now vs. the average over the last 7 days (Market.lua).
function MarketTab.SupplyText(key, quantity)
    if not quantity then return "---" end
    local avg, days = ns.Market.AverageQuantity(key, 7)
    if not avg then return Count(quantity) .. " (no average yet)" end
    local text = ("%s vs %s avg"):format(Count(quantity), Count(math.floor(avg + .5)))
    if avg > 0 then text = text .. " (" .. Pct((quantity - avg) / avg * 100, true) .. ")" end
    -- (with less than 7 days of data the average covers what there is; the
    -- Sales row shows how many days that is)
    return text
end

------------------------------------------------------------------------
-- Profit after costs: the box under the graph
------------------------------------------------------------------------

local PROFIT_ROWS = {
    { "flip", "Flip margin" }, { "deposit", "Deposit" }, { "breakeven", "Break-even buy" },
    { "vendor", "Vendor" },
}
local PROFIT_STEP = 20
local PROFIT_HEIGHT = #PROFIT_ROWS * PROFIT_STEP + 22
local DURATION_HOURS = { 12, 24, 48 }   -- if the duration's text has no number
local DEPOSIT_QUANTITY = 100            -- commodities: per unit from 100 (rounding)

local function SignedMoney(c)
    if c < 0 then return "-" .. Money(-c) end
    return "+" .. Money(c)
end

-- The duration Blizzard's sell view posts with (its saved choice, the
-- auctionHouseDurationDropdown setting): index 1-3, hours, its text.
function MarketTab.Duration()
    local ok, cvar = pcall(GetCVar, "auctionHouseDurationDropdown")
    local index = ok and tonumber(cvar) or 2
    if index < 1 or index > 3 then index = 2 end
    local text = _G[({ "AUCTION_DURATION_ONE", "AUCTION_DURATION_TWO", "AUCTION_DURATION_THREE" })[index]]
    local hours = type(text) == "string" and tonumber(text:match("(%d+)")) or DURATION_HOURS[index]
    if type(text) ~= "string" then text = hours .. " h" end
    return index, hours, text
end

-- The deposit for one unit (the client's own calculation). Commodities by
-- item ID; other items only from one in your bags (the client needs the
-- item itself). Returns deposit or nil, and whether it's a commodity
-- (nil: unknown).
function MarketTab.DepositPerUnit(key, duration)
    local AH = C_AuctionHouse
    local itemID = tonumber(key:match("^(%d+)"))
    local commodity
    local itemKey = ns.Market.ItemKey(key)
    if itemKey and AH.GetItemKeyInfo then
        local ok, info = pcall(AH.GetItemKeyInfo, itemKey)
        if ok and type(info) == "table" and info.isCommodity ~= nil then commodity = info.isCommodity end
    end
    if commodity == nil then
        local book = ns.OrderBook.Get(key)
        if book then commodity = book.commodity end
    end
    if commodity and AH.CalculateCommodityDeposit then
        local ok, d = pcall(AH.CalculateCommodityDeposit, itemID, duration, DEPOSIT_QUANTITY)
        if ok and d then return d / DEPOSIT_QUANTITY, commodity end
    end
    if ns.Strategy and ItemLocation and AH.CalculateItemDeposit then
        local bag, slot = ns.Strategy.FindInBags(key)
        if bag then
            local ok, d = pcall(AH.CalculateItemDeposit, ItemLocation:CreateFromBagAndSlot(bag, slot), duration, 1)
            if ok and d then return d, commodity end
        end
    end
    return nil, commodity
end

------------------------------------------------------------------------
-- Timing: the right panel's second view ("Timing" tab)
------------------------------------------------------------------------

-- View tabs: Blizzard's top tabs, as on the Ledger and Sell from bags
-- pages (ListTab.lua), standing on the right panel's top, the first one at
-- its left edge.
local VIEW_TAB_X = 0
local VIEW_TAB_GAP = 5
local SEARCH_X = 70        -- clear of the portrait
local CHART_HEIGHT = 40
local BLOCK_LABELS = { "0-3", "3-6", "6-9", "9-12", "12-15", "15-18", "18-21", "21-24" }
local DAY_LABELS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local MIN_SCALE = 0.05     -- bars: +-5% fills half the chart at least
local NEUTRAL = 0.02       -- within +-2%: gray
local FEW_SAMPLES = 2      -- dimmed below 2 scans
local view = "history"

local function Shown(region, show)
    if show then region:Show() else region:Hide() end
end

-- An average of the daily lowest price: "52c (now +15%)", with the days
-- behind it when fewer than the period ("52c over 3 days (now +15%)").
function MarketTab.AverageText(avg, days, period, price)
    if not avg then return "---" end
    local text = Money(avg)
    if days < period then text = text .. (" over %d %s"):format(days, days == 1 and "day" or "days") end
    if price and avg > 0 then text = text .. (" (now %s)"):format(Pct((price - avg) / avg * 100, true)) end
    return text
end

-- "Cheapest at 3-6 h and on Tue; most listed at 18-21 h and on Sun." from
-- Market.Timing (each part needs two slots with data to compare).
function MarketTab.TimingSummary(t)
    local function best(slots, labels, field, lowest)
        local found, value, count = nil, nil, 0
        for i, slot in pairs(slots) do
            count = count + 1
            local v = slot[field]
            if not value or (lowest and v < value) or (not lowest and v > value) then found, value = i, v end
        end
        if count >= 2 then return labels[found] end
    end
    local function part(prefix, field, lowest)
        local hour = best(t.hours, BLOCK_LABELS, field, lowest)
        local day = best(t.days, DAY_LABELS, field, lowest)
        if hour and day then return ("%s at %s h and on %s"):format(prefix, hour, day) end
        if hour then return ("%s at %s h"):format(prefix, hour) end
        if day then return ("%s on %s"):format(prefix, day) end
    end
    local cheap, listed = part("Cheapest", "price", true), part("most listed", "quantity", false)
    if not cheap then return "" end
    return cheap .. (listed and ("; " .. listed) or "") .. "."
end

local function Chart(parent, labels)
    local chart = CreateFrame("Frame", nil, parent)
    chart:SetHeight(CHART_HEIGHT)
    local base = chart:CreateTexture(nil, "BORDER")
    base:SetColorTexture(1, 1, 1, .15)
    base:SetHeight(1)
    base:SetPoint("LEFT", chart, "LEFT", 0, 0)
    base:SetPoint("RIGHT", chart, "RIGHT", 0, 0)
    chart.bars = {}
    for i, text in ipairs(labels) do
        local bar = chart:CreateTexture(nil, "ARTWORK")
        local label = chart:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        label:SetText(text)
        local pct = chart:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        chart.bars[i] = { bar = bar, label = label, pct = pct }
    end
    return chart
end

-- Bars around the middle line: up = pricier than usual, down = cheaper.
local function DrawChart(chart, slots)
    local n = #chart.bars
    local width = chart:GetWidth()
    local scale = MIN_SCALE
    for _, slot in pairs(slots) do scale = math.max(scale, math.abs(slot.price - 1)) end
    for i, b in ipairs(chart.bars) do
        local x = (i - .5) / n * width
        b.label:ClearAllPoints()
        b.label:SetPoint("TOP", chart, "BOTTOMLEFT", x, -2)
        b.pct:ClearAllPoints()
        b.pct:SetPoint("TOP", b.label, "BOTTOM", 0, -1)
        local slot = slots[i]
        if slot then
            local dev = slot.price - 1
            local color = dev < -NEUTRAL and { .25, .75, .25 } or dev > NEUTRAL and { 1, .31, .31 } or BAR_COLOR
            local alpha = slot.weight < FEW_SAMPLES and .35 or .9
            b.bar:SetColorTexture(color[1], color[2], color[3], alpha)
            b.bar:ClearAllPoints()
            b.bar:SetSize(math.max(4, width / n - 8), math.max(1, math.abs(dev) / scale * CHART_HEIGHT / 2))
            b.bar:SetPoint(dev >= 0 and "BOTTOM" or "TOP", chart, "LEFT", x, 0)
            b.bar:Show()
            local text = Pct(dev * 100, true)
            if dev < -NEUTRAL then text = GOOD .. text .. "|r" elseif dev > NEUTRAL then text = BAD .. text .. "|r" end
            b.pct:SetText(text)
        else
            b.bar:Hide()
            b.pct:SetText("---")
        end
    end
end

local function BuildTiming(right)
    local timing = CreateFrame("Frame", nil, right)
    timing:SetPoint("TOPLEFT", right, "TOPLEFT", 12, -10)
    timing:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -16, PROFIT_HEIGHT + 8)

    timing.rows = {}
    for i, r in ipairs({ { "avg7", "7-day average" }, { "avg30", "30-day average" } }) do
        local label = timing:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetWidth(LABEL_WIDTH)
        label:SetJustifyH("RIGHT")
        label:SetPoint("TOPLEFT", timing, "TOPLEFT", 0, -(i - 1) * PROFIT_STEP)
        label:SetText(r[2])
        local value = timing:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        value:SetJustifyH("LEFT")
        value:SetWordWrap(false)
        value:SetPoint("LEFT", label, "RIGHT", 18, 0)
        value:SetPoint("RIGHT", timing, "RIGHT", 0, 0)
        timing.rows[r[1]] = { label = label, value = value }
    end

    local function Section(text, y, labels)
        local title = timing:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        title:SetPoint("TOPLEFT", timing, "TOPLEFT", 4, y)
        title:SetText(text)
        local chart = Chart(timing, labels)
        chart:SetPoint("TOPLEFT", timing, "TOPLEFT", 4, y - 14)
        chart:SetPoint("TOPRIGHT", timing, "TOPRIGHT", -4, y - 14)
        return chart
    end
    timing.hours = Section("Lowest price by time of day (hours, your local time)", -48, BLOCK_LABELS)
    timing.days = Section("Lowest price by day of week", -48 - 92, DAY_LABELS)

    timing.summary = timing:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    timing.summary:SetPoint("BOTTOMLEFT", timing, "BOTTOMLEFT", 4, 14)
    timing.summary:SetPoint("RIGHT", timing, "RIGHT", 0, 0)
    timing.summary:SetJustifyH("LEFT")
    timing.note = timing:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    timing.note:SetPoint("BOTTOMLEFT", timing, "BOTTOMLEFT", 4, 0)
    timing.note:SetPoint("RIGHT", timing, "RIGHT", 0, 0)
    timing.note:SetJustifyH("LEFT")
    timing:Hide()
    return timing
end

function MarketTab.DrawTiming(key)
    local timing = panel.graph.timing
    local s = ns.Market.Stats(key)
    local a7, n7, a30, n30 = ns.Market.PriceAverages(key)
    local price = s.listed and s.price or nil
    timing.rows.avg7.value:SetText(MarketTab.AverageText(a7, n7, 7, price))
    timing.rows.avg30.value:SetText(MarketTab.AverageText(a30, n30, DAYS, price))
    local t = ns.Market.Timing(key)
    DrawChart(timing.hours, t.hours)
    DrawChart(timing.days, t.days)
    timing.summary:SetText(MarketTab.TimingSummary(t))
    local scans = math.floor(t.samples + .5)
    if scans == 0 then
        timing.note:SetText("No timing data yet: every scan from now on adds to it.")
    else
        timing.note:SetText(("Vs. its usual level, from ~%s %s (recent ones count most)."):format(
            Count(scans), scans == 1 and "scan" or "scans"))
    end
end

-- "history" (price graph) or "timing"
function MarketTab.SetView(v)
    view = v
    local tabs = panel.graph.viewTabs
    local index = v == "timing" and 2 or 1
    if PanelTemplates_SetTab then PanelTemplates_SetTab(tabs, index) end
    tabs.Layout(index)
    MarketTab.Show(selectedKey)
end

-- Values for the profit rows:
--   flip        lowest price to market value after the 5% cut, per unit
--   deposit     per unit for the sell view's duration, and the expected
--               loss: deposits are refunded on a sale, lost when the
--               auction doesn't sell; the chance it sells within the
--               duration from the sell-through rate (capped at 100%)
--   breakeven   the most you can pay to resell at market value: market
--               value after the cut, minus the expected deposit loss
--   vendor      what a vendor pays (the floor) and sells it for (a ceiling)
function MarketTab.ProfitValues(key)
    local s = ns.Market.Stats(key)
    local cut = ns.Strategy and ns.Strategy.AH_CUT or 0.05
    local itemID = tonumber(key:match("^(%d+)"))
    local v = {}

    local net = s.value and s.value * (1 - cut)
    if not net then
        v.flip = "no market value yet"
    elseif not (s.listed and s.price) then
        v.flip = "not listed"
    else
        local margin = net - s.price
        v.flip = ("%s%s each (%s)|r"):format(margin > 0 and GOOD or BAD, SignedMoney(margin),
            Pct(margin / s.price * 100, true))
    end

    local duration, hours, durationText = MarketTab.Duration()
    local deposit, commodity = MarketTab.DepositPerUnit(key, duration)
    local loss
    if deposit then
        v.deposit = ("%s each (%s)"):format(Money(deposit), durationText)
        if s.salesPerDay and s.quantity and s.quantity > 0 then
            local chance = math.min(1, s.salesPerDay / s.quantity * hours / 24)
            loss = deposit * (1 - chance)
            v.deposit = v.deposit .. (", ~%s lost"):format(Money(loss))
        end
    elseif commodity then
        v.deposit = "---"
    else
        v.deposit = "--- (needs one in your bags)"
    end

    v.breakeven = net and (Money(net - (loss or 0)) .. " to resell at value") or "---"

    local vendorPays = select(11, GetItemInfo(itemID))
    local vendorSells, limited
    if ns.Vendor then vendorSells, limited = ns.Vendor.BuyPrice(itemID) end
    local vendor = {}
    if vendorPays then vendor[#vendor + 1] = vendorPays > 0 and ("pays " .. Money(vendorPays)) or "pays nothing" end
    if vendorSells then
        vendor[#vendor + 1] = "sells for " .. Money(vendorSells) .. (limited and " (limited)" or "")
    end
    v.vendor = #vendor > 0 and table.concat(vendor, ", ") or "---"
    return v
end

local function ItemNameText(key, itemID)
    local name, link, quality = GetItemInfo(itemID)
    local stored, storedQuality = ns.Market.Name(key)
    if stored then
        name, quality = stored, storedQuality or quality -- full name with a random suffix
    end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    return (color and color.hex or "|cffffffff") .. (name or ("item:" .. itemID)) .. "|r", link
end

function MarketTab.Show(key)
    -- The item's listings, for the order book rows (no-op while current,
    -- loading, or shortly after the server didn't answer).
    if key then ns.OrderBook.Request(key) end
    selectedKey = key
    panel.matches:Hide()
    local left, graph = panel.left, panel.graph
    if not key then
        left.content:Hide()
        panel.hint:Show()
        graph.plot:Hide()
        graph.legend:Hide()
        graph.empty:Hide()
        graph.profit:Hide()
        graph.timing:Hide()
        panel.count:SetText("")
        return
    end
    panel.hint:Hide()
    left.content:Show()
    local history = view ~= "timing"
    Shown(graph.plot, history)
    Shown(graph.legend, history)
    Shown(graph.timing, not history)
    graph.profit:Show()

    local itemID = tonumber(key:match("^(%d+)"))
    local nameText, link = ItemNameText(key, itemID)
    local display = left.display
    display.name:SetText(nameText)
    display.link = link
    local icon = select(5, GetItemInfoInstant(itemID)) or 134400
    local b = display.itemButton
    local buttonIcon = b and (b.icon or b.Icon)
    if b and SetItemButtonTexture then
        SetItemButtonTexture(b, icon)
    elseif type(buttonIcon) == "table" and buttonIcon.SetTexture then
        buttonIcon:SetTexture(icon)
    elseif type(display.icon) == "table" then
        display.icon:SetTexture(icon)
    end

    local values, note = MarketTab.RowValues(key)
    for rowKey, row in pairs(left.rows) do
        row.value:SetText(values[rowKey] or "---")
    end
    left.note:SetText(note)
    local profitValues = MarketTab.ProfitValues(key)
    for rowKey, row in pairs(graph.profit.rows) do
        row.value:SetText(profitValues[rowKey] or "---")
    end
    local s = ns.Market.Stats(key)
    panel.count:SetText(s.listed and (Count(s.quantity or 0) .. " listed") or "")
    if history then
        DrawGraph(key)
    else
        graph.empty:Hide()
        -- The graph's price and day labels are on the panel, not the plot.
        for _, label in ipairs(graph.labels) do label:Hide() end
        MarketTab.DrawTiming(key)
    end
end

-- The shown item's order book changed (or its request ended): redraw.
ns:Listen("ORDER_BOOK", function(key)
    if panel and panel:IsShown() and key == selectedKey then MarketTab.Show(selectedKey) end
end)

local function ShowMatches(matches)
    local list = panel.matches
    for i, button in ipairs(list.buttons) do
        local m = matches[i]
        button.match = m
        if m then
            button:SetText(m.name)
            button:Show()
        else
            button:Hide()
        end
    end
    list:SetHeight(math.min(#matches, MAX_MATCHES) * 18 + 8)
    list:SetShown(#matches > 0)
end

local function Search(text)
    local matches = MarketTab.Find(text)
    if #matches == 0 then
        MarketTab.Show(nil)
        panel.hint:SetText(("No tracked item matches \"%s\". Items appear here after a scan has seen them."):format(text))
    elseif #matches == 1 or matches[1].name:lower() == text:lower() then
        MarketTab.Show(matches[1].key)
    else
        ShowMatches(matches)
    end
end
MarketTab.Search = Search

------------------------------------------------------------------------
-- Panel: the Sell view's layout (Blizzard_AuctionHouseFrame.xml, branch
-- forever). Left like ItemSellFrame (AuctionHouseSellFrameTemplate: 363
-- wide, from 69 below the window's top to 2 above the money display, 4 in;
-- "auctionhouse-background-sell-left", the item display at the top; no
-- tab above it). The search box is at the window's left, after the
-- portrait. Right: 1 right of the left panel and as tall, to ItemSellList's
-- right edge (5 from the window's right); view tabs standing on its top,
-- "auctionhouse-background-sell-right", refresh button at (-4, +30).
--
-- The left panel, its background and border are anchored to Blizzard's own
-- frames, so they match exactly (anchoring to a frame only reads its
-- position); without them, the XML's values.
------------------------------------------------------------------------

-- An InsetFrameTemplate border (as AuctionHouseBackgroundTemplate's).
local function Border(parent)
    local ok, border = pcall(CreateFrame, "Frame", nil, parent, "NineSlicePanelTemplate")
    if ok then
        if NineSliceUtil and NineSliceUtil.ApplyLayoutByName then
            NineSliceUtil.ApplyLayoutByName(border, "InsetFrameTemplate")
        end
    else
        border = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
        if type(border.Bg) == "table" and border.Bg.Hide then border.Bg:Hide() end
    end
    return border
end

-- Anchors `region` to `blizz`'s corners if it's there; else `fallback()`.
local function Copy(region, blizz, fallback)
    region:ClearAllPoints()
    if type(blizz) == "table" and blizz.GetObjectType then
        region:SetPoint("TOPLEFT", blizz, "TOPLEFT", 0, 0)
        region:SetPoint("BOTTOMRIGHT", blizz, "BOTTOMRIGHT", 0, 0)
    else
        fallback()
    end
end
MarketTab.Copy = Copy

local function BuildLeft(frame)
    local blizz = type(frame.ItemSellFrame) == "table" and frame.ItemSellFrame or nil
    local left = CreateFrame("Frame", nil, panel)
    Copy(left, blizz, function()
        local money = frame.MoneyFrameBorder
        left:SetPoint("TOP", frame, "TOP", 0, -69)
        if money then
            left:SetPoint("BOTTOM", money, "TOP", 0, 2)
        else
            left:SetPoint("BOTTOM", frame, "BOTTOM", 0, 27)
        end
        left:SetPoint("LEFT", frame, "LEFT", 4, 0)
        left:SetWidth(363)
    end)

    local bg = left:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("auctionhouse-background-sell-left", true)
    Copy(bg, blizz and blizz.Background, function() bg:SetPoint("TOPLEFT", 3, -3) end)
    local border = Border(left)
    Copy(border, blizz and blizz.NineSlice, function() border:SetAllPoints() end)
    left.bg, left.border = bg, border

    -- Everything shown for an item.
    local content = CreateFrame("Frame", nil, left)
    content:SetAllPoints()
    left.content = content

    -- Item display, like the Sell view's (342x72, "auctionhouse-itemheaderframe",
    -- 11 in and 12 down; item button 12 in, name 12 right of it).
    local display = CreateFrame("Button", nil, content)
    display:SetSize(342, 72)
    display:SetPoint("TOPLEFT", left, "TOPLEFT", 11, -12)
    local frameTex = display:CreateTexture(nil, "ARTWORK")
    frameTex:SetAtlas("auctionhouse-itemheaderframe", true)
    frameTex:SetPoint("CENTER")
    local okButton, itemButton = pcall(CreateFrame, "Button", nil, display, "GiantItemButtonTemplate")
    local iconAnchor
    if okButton and itemButton then
        itemButton:SetPoint("LEFT", display, "LEFT", 12, 0)
        itemButton:EnableMouse(false) -- display only; the display shows the tooltip
        display.itemButton = itemButton
        iconAnchor = itemButton
    else
        display.icon = display:CreateTexture(nil, "OVERLAY")
        display.icon:SetSize(52, 52)
        display.icon:SetPoint("LEFT", display, "LEFT", 12, 0)
        iconAnchor = display.icon
    end
    display.name = display:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Large")
    display.name:SetJustifyH("LEFT")
    display.name:SetHeight(64)
    display.name:SetPoint("LEFT", iconAnchor, "RIGHT", 12, 0)
    display.name:SetPoint("RIGHT", display, "RIGHT", -12, 0)
    display:SetScript("OnEnter", function(self)
        if not self.link then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.link)
        GameTooltip:Show()
    end)
    display:SetScript("OnLeave", GameTooltip_Hide)
    left.display = display

    -- Rows: labels like the Sell view's (gold GameFontNormal, right-aligned),
    -- values 18 right of them.
    left.rows = {}
    local y = ROW_TOP
    for _, r in ipairs(ROWS) do
        if r then
            local label = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            label:SetWidth(LABEL_WIDTH)
            label:SetJustifyH("RIGHT")
            label:SetPoint("TOPLEFT", left, "TOPLEFT", 11, y)
            label:SetText(r[2])
            local value = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            value:SetJustifyH("LEFT")
            value:SetWordWrap(false)
            value:SetPoint("LEFT", label, "RIGHT", 18, 0)
            value:SetPoint("RIGHT", left, "RIGHT", -10, 0)
            left.rows[r[1]] = { label = label, value = value }
            y = y - ROW_STEP
        else
            y = y - ROW_GAP
        end
    end
    -- Where the Sell view has its Buyout Mode checkbox: the order book's age.
    left.note = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    left.note:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT", 14, 14)
    return left
end

local function BuildRight(frame, left)
    local blizz = type(frame.ItemSellList) == "table" and frame.ItemSellList or nil
    local right = CreateFrame("Frame", nil, panel)
    -- As tall as the left panel (ItemSellList's border starts lower: its
    -- header row sits above it).
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 1, 0)
    right:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT", 1, 0)
    if blizz and blizz.GetObjectType then
        right:SetPoint("RIGHT", blizz, "RIGHT", 0, 0)
    else
        right:SetPoint("RIGHT", frame, "RIGHT", -5, 0)
    end

    local bg = right:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("auctionhouse-background-sell-right", false)
    bg:SetPoint("TOPLEFT", 3, -3)
    bg:SetPoint("BOTTOMRIGHT", -3, 3)
    local border = Border(right)
    border:SetAllPoints()
    right.bg, right.border = bg, border

    -- View tabs. The selected one is Blizzard's top tab, as on the Ledger
    -- (AuctionHouseFrameTopTabTemplate, standing on the border, selection via
    -- PanelTemplates on our own container frame). The others look like the
    -- Sell view's darker "Create Auction" tab (ItemSellFrame's
    -- CreateAuctionTab*: "auctionhouse-selltab-*" atlases, a 23 high middle,
    -- GameFontNormalSmall 12 in, its bottom 3 into the border).
    local tabs = CreateFrame("Frame", nil, right)
    tabs:SetAllPoints()
    -- Above the border, so the dark tab's bottom covers its top edge and
    -- joins the panel (Blizzard's tab textures draw over its own border).
    local borderLevel = tonumber(border.GetFrameLevel and border:GetFrameLevel())
    if borderLevel then tabs:SetFrameLevel(borderLevel + 2) end
    tabs.Tabs, tabs.Dark = {}, {}
    local function OnClick(name)
        PlaySound(SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB or 841)
        MarketTab.SetView(name)
    end
    for i, t in ipairs({ { "history", "Price History (30 days)" }, { "timing", "Timing" } }) do
        local ok, b = pcall(CreateFrame, "Button", nil, tabs, "AuctionHouseFrameTopTabTemplate")
        if not ok then
            b = CreateFrame("Button", nil, tabs, "UIPanelButtonTemplate")
            b:SetSize(110, 22)
        end
        b:SetID(i)
        b:SetText(t[2])
        if PanelTemplates_TabResize then PanelTemplates_TabResize(b, 20, nil, 70) end
        b:SetScript("OnClick", function() OnClick(t[1]) end)
        tabs.Tabs[i] = b

        local d = CreateFrame("Button", nil, tabs)
        d.left = d:CreateTexture(nil, "ARTWORK")
        d.left:SetAtlas("auctionhouse-selltab-left", true)
        d.left:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 0, 0)
        d.label = d:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        d.label:SetJustifyH("LEFT")
        d.label:SetPoint("LEFT", d.left, "RIGHT", 12, 0)
        d.label:SetText(t[2])
        d.middle = d:CreateTexture(nil, "BORDER")
        d.middle:SetAtlas("auctionhouse-selltab-middle", false)
        d.middle:SetHeight(23)
        d.middle:SetPoint("TOPLEFT", d.left, "TOPRIGHT", 0, 0)
        d.middle:SetPoint("RIGHT", d.label, "RIGHT", 12, 0)
        d.right = d:CreateTexture(nil, "BORDER")
        d.right:SetAtlas("auctionhouse-selltab-right", true)
        d.right:SetPoint("TOPLEFT", d.middle, "TOPRIGHT")
        d.right:SetPoint("BOTTOMLEFT", d.middle, "BOTTOMRIGHT")
        local leftW = d.left.GetWidth and d.left:GetWidth() or 0
        local rightW = d.right.GetWidth and d.right:GetWidth() or 0
        local labelW = d.label.GetStringWidth and d.label:GetStringWidth() or 0
        d:SetSize(leftW + 12 + labelW + 12 + rightW, 23)
        d:SetScript("OnEnter", function() d.label:SetFontObject("GameFontHighlightSmall") end)
        d:SetScript("OnLeave", function() d.label:SetFontObject("GameFontNormalSmall") end)
        d:SetScript("OnClick", function() OnClick(t[1]) end)
        tabs.Dark[i] = d
    end
    if PanelTemplates_SetNumTabs then PanelTemplates_SetNumTabs(tabs, #tabs.Tabs) end
    if PanelTemplates_SetTab then PanelTemplates_SetTab(tabs, 1) end

    -- Shows the selected view's top tab and the others' dark ones, side by
    -- side from the panel's left edge.
    function tabs.Layout(selected)
        local prev
        for i, b in ipairs(tabs.Tabs) do
            local d = tabs.Dark[i]
            local shown = i == selected and b or d
            local hidden = i == selected and d or b
            hidden:Hide()
            shown:Show()
            shown:ClearAllPoints()
            local y = shown == d and -3 or 0
            if prev then
                shown:SetPoint("BOTTOMLEFT", prev, "BOTTOMRIGHT", VIEW_TAB_GAP, y - prev.fahY)
            else
                shown:SetPoint("BOTTOMLEFT", right, "TOPLEFT", VIEW_TAB_X, y)
            end
            shown.fahY = y
            prev = shown
        end
    end
    tabs.Layout(1)
    right.viewTabs = tabs
    right.historyTab, right.timingTab = tabs.Tabs[1], tabs.Tabs[2]

    -- The graph inside the list area (price labels on the left, day labels
    -- below, the legend at the top).
    right.plot = CreateFrame("Frame", nil, right)
    right.plot:SetPoint("TOPLEFT", 66, -30)
    right.plot:SetPoint("BOTTOMRIGHT", -36, 26 + PROFIT_HEIGHT)
    right.lines, right.textures, right.labels = {}, {}, {}
    right.legend = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    right.legend:SetPoint("TOPRIGHT", -34, -9)
    -- Colored words (the game font has no line/box glyphs).
    right.legend:SetText(("%sLowest|r   %sHighest|r   %sMarket value|r   %sSold/day|r"):format(
        Hex(LOW_COLOR), Hex(HIGH_COLOR), Hex(VALUE_COLOR), Hex(BAR_COLOR)))
    right.empty = right:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    right.empty:SetPoint("TOP", right, "TOP", 0, -45)
    right.empty:SetPoint("LEFT", 45, 0)
    right.empty:SetPoint("RIGHT", -67, 0)
    right.empty:SetText("No price data for this item in the last 30 days.")
    right.empty:Hide()
    right.plot:Hide()
    right.legend:Hide()

    -- Profit after costs, under the graph: a divider, then rows like the
    -- left panel's (gold labels, right-aligned).
    local profit = CreateFrame("Frame", nil, right)
    profit:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 4, 4)
    profit:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -4, 4)
    profit:SetHeight(PROFIT_HEIGHT)
    local divider = profit:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, .12)
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", profit, "TOPLEFT", 8, 0)
    divider:SetPoint("TOPRIGHT", profit, "TOPRIGHT", -8, 0)
    profit.rows = {}
    for i, r in ipairs(PROFIT_ROWS) do
        local label = profit:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetWidth(LABEL_WIDTH)
        label:SetJustifyH("RIGHT")
        label:SetPoint("TOPLEFT", profit, "TOPLEFT", 7, -12 - (i - 1) * PROFIT_STEP)
        label:SetText(r[2])
        local value = profit:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        value:SetJustifyH("LEFT")
        value:SetWordWrap(false)
        value:SetPoint("LEFT", label, "RIGHT", 18, 0)
        value:SetPoint("RIGHT", profit, "RIGHT", -10, 0)
        profit.rows[r[1]] = { label = label, value = value }
    end
    profit:Hide()
    right.profit = profit

    right.timing = BuildTiming(right)

    -- Refresh button like the Sell list's: RIGHT of a 200x20 refresh frame at
    -- the list's TOPRIGHT (-4, +30). Asks the server for the order book again.
    local okRefresh, refresh = pcall(CreateFrame, "Button", nil, right, "RefreshButtonTemplate")
    local function OnRefresh()
        if selectedKey then
            ns.OrderBook.Request(selectedKey, true)
            MarketTab.Show(selectedKey)
        end
    end
    MarketTab.Refresh = OnRefresh
    if okRefresh and refresh.SetOnClickHandler then
        refresh:SetOnClickHandler(OnRefresh)
        if refresh.SetTooltipInfo then
            refresh:SetTooltipInfo(AUCTION_HOUSE_REFRESH_BUTTON_TOOLTIP or REFRESH or "Refresh")
        end
    else
        refresh = CreateFrame("Button", nil, right, "UIPanelButtonTemplate")
        refresh:SetSize(80, 22)
        refresh:SetText(REFRESH or "Refresh")
        refresh:SetScript("OnClick", OnRefresh)
    end
    refresh:SetPoint("RIGHT", right, "TOPRIGHT", -4, 30 - 10)
    right.refresh = refresh
    -- Like Blizzard's "N available" left of its refresh button.
    panel.count = right:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    panel.count:SetPoint("RIGHT", refresh, "LEFT", -3, 0)
    return right
end

local function BuildPanel(frame)
    panel = CreateFrame("Frame", "ForgedForeverAHMarketPanel", frame)
    panel:SetAllPoints(frame)
    panel:Hide()

    panel.left = BuildLeft(frame)
    panel.graph = BuildRight(frame, panel.left)

    -- Search box at the window's left, just after the portrait, at the Buy
    -- view's search box's height (-40) and size.
    local search = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
    search:SetPoint("TOPLEFT", frame, "TOPLEFT", SEARCH_X, -40)
    search:SetSize(245, 20)
    search:SetAutoFocus(false)
    search:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        Search(self:GetText())
    end)
    panel.search = search

    panel.hint = panel.left:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.hint:SetPoint("TOP", panel.left, "TOP", 0, -60)
    panel.hint:SetPoint("LEFT", panel.left, "LEFT", 30, 0)
    panel.hint:SetPoint("RIGHT", panel.left, "RIGHT", -30, 0)
    panel.hint:SetText("Search for an item to see its statistics, order book and 30-day price history.")
    panel.left.content:Hide()

    -- Matches (below the search box, above everything else)
    local matches = CreateFrame("Frame", nil, panel, "TooltipBackdropTemplate")
    matches:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -4, -2)
    matches:SetWidth(270)
    matches:SetFrameStrata("DIALOG")
    matches.buttons = {}
    for i = 1, MAX_MATCHES do
        local b = CreateFrame("Button", nil, matches)
        b:SetSize(260, 18)
        b:SetPoint("TOPLEFT", 5, -4 - (i - 1) * 18)
        b:SetNormalFontObject("GameFontHighlightSmall")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("LEFT", 4, 0)
        b:SetFontString(text)
        b:SetScript("OnClick", function(self)
            if self.match then
                search:SetText(self.match.name)
                MarketTab.Show(self.match.key)
            end
        end)
        matches.buttons[i] = b
    end
    matches:Hide()
    panel.matches = matches

    panel:SetScript("OnShow", function()
        if selectedKey then MarketTab.Show(selectedKey) end
    end)
end

ns:Listen("AUCTION_UI_LOADED", function(frame)
    BuildPanel(frame)
    MarketTab.Select = ns.AddAuctionTab(TAB_ID, TAB_TEXT, panel)
end)

-- New scan data: redraw the shown item.
ns:Listen("SCAN_FINISHED", function()
    if panel and panel:IsShown() and selectedKey then
        C_Timer.After(0.1, function() MarketTab.Show(selectedKey) end)
    end
end)
