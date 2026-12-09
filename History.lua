local _, ns = ...

-- Price history: one low price per item per day, and a market value from
-- the last days' lows.
--
-- While Blizzard's auction house window searches, the lowest unit buyout of
-- each item it sees is kept as the item's low for today. When a new day
-- starts (local midnight), yesterday's low joins the item's list of daily
-- lows, newest first, at most KEEP_DAYS of them.
--
-- Market value: the median of the daily lows, where a low counts a little
-- less for each day it is older than the newest one (DECAY per day): sort
-- the lows by price and take the first one at which half of the total
-- weight is reached. Before the first day is over, today's low is the value.
--
-- Prices come only from the searches Blizzard's window makes: browse results
-- (lowest price per item) and item / commodity searches (the single
-- auctions). Nothing here sends a query.
--
-- Saved per realm and faction:
--   ForgedForeverAuctionHouseDB.history["Realm|Faction"]["itemID:suffix"] = {
--     day   = day number of `low`,
--     low   = today's lowest unit buyout (copper) or nil,
--     lows  = { { day, copper }, ... },   -- earlier days, newest first
--   }
-- Day numbers count local calendar days (History.Day). Records saved by
-- versions before 1.0.0 are converted at login.

local History = {}
ns.History = History

local KEEP_DAYS = 11
local DECAY = 0.99
local SECONDS_PER_DAY = 24 * 60 * 60

ns.DEFAULTS.history = {}

local records       -- this realm and faction's records (set at login)
local cache = {}    -- key -> { day = day number, value = copper }

------------------------------------------------------------------------
-- Days
------------------------------------------------------------------------

-- Seconds the local clock is ahead of UTC at time `t`.
local function UtcOffset(t)
    local localTime = date("*t", t)
    local utcTime = date("!*t", t)
    localTime.isdst = false
    return time(localTime) - time(utcTime)
end

-- The local calendar day of time `t` (default: now) as a number; one apart
-- for consecutive days.
function History.Day(t)
    t = t or time()
    return math.floor((t + UtcOffset(t)) / SECONDS_PER_DAY)
end

------------------------------------------------------------------------
-- Item keys
------------------------------------------------------------------------

-- "itemID:suffix" from an auction house ItemKey table.
function History.KeyFromItemKey(itemKey)
    if not itemKey or not itemKey.itemID then return end
    return itemKey.itemID .. ":" .. (itemKey.itemSuffix or 0)
end

-- "itemID:suffix" from an item link or item string
-- (item:itemID:enchant:gem1:gem2:gem3:gem4:suffixID:...).
function History.KeyFromLink(link)
    if type(link) ~= "string" then return end
    local itemString = link:match("item:([%-%d:]*)")
    if not itemString then return end
    local fields = {}
    for field in (itemString .. ":"):gmatch("([^:]*):") do
        fields[#fields + 1] = field
    end
    local itemID = tonumber(fields[1] or "")
    if not itemID then return end
    return itemID .. ":" .. (tonumber(fields[7] or "") or 0)
end

------------------------------------------------------------------------
-- Records
------------------------------------------------------------------------

-- Moves a finished day's low into the list of daily lows.
local function CloseDay(record, today)
    if record.day and record.day < today then
        if record.low then
            table.insert(record.lows, 1, { record.day, record.low })
            for i = #record.lows, KEEP_DAYS + 1, -1 do record.lows[i] = nil end
        end
        record.day, record.low = today, nil
    end
end

-- `key`'s record, its day closed if a new one has started; nil if there is
-- none (a new one is made when `make` is set).
local function Get(key, make)
    if not records or not key then return end
    local today = History.Day()
    local record = records[key]
    if not record then
        if not make then return end
        record = { day = today, lows = {} }
        records[key] = record
    end
    if record.day ~= today then
        CloseDay(record, today)
        cache[key] = nil
    end
    return record
end

-- Records saved before 1.0.0 ({ next_push, daily_min_buyout, data_points })
-- in the current layout. A point's time was the midnight that ended its day.
local function Convert(old)
    local record = { lows = {} }
    for _, point in ipairs(old.data_points or {}) do
        if point.value and point.time then
            record.lows[#record.lows + 1] = { History.Day(point.time - 1), point.value }
        end
    end
    record.day = old.next_push and History.Day(old.next_push - 1) or History.Day()
    record.low = old.daily_min_buyout
    return record
end

ns:Listen("LOGIN", function()
    local realmKey = ns.RealmFactionKey()
    ns.db.history[realmKey] = ns.db.history[realmKey] or {}
    records = ns.db.history[realmKey]
    for key, record in pairs(records) do
        if record.data_points or record.next_push then records[key] = Convert(record) end
    end
    wipe(cache)
end)

-- The weighted median of `lows` ({ day, copper }, newest first).
local function MarketValue(lows)
    local newest = lows[1][1]
    local weighted, half = {}, 0
    for i, entry in ipairs(lows) do
        local weight = DECAY ^ (newest - entry[1])
        weighted[i] = { price = entry[2], weight = weight }
        half = half + weight / 2
    end
    table.sort(weighted, function(a, b) return a.price < b.price end)
    local sum = 0
    for _, w in ipairs(weighted) do
        sum = sum + w.weight
        if sum >= half then return w.price end
    end
    return weighted[#weighted].price
end

------------------------------------------------------------------------
-- Public API
------------------------------------------------------------------------

-- Notes a unit buyout seen for an item today.
function History.Observe(key, unitPrice)
    if not key or not unitPrice or unitPrice <= 0 then return end
    local record = Get(key, true)
    if record and (not record.low or unitPrice < record.low) then
        record.low = unitPrice
        cache[key] = nil
    end
end

-- The item's market value (copper per unit), or nil if it was never seen.
function History.Value(key)
    local today = History.Day()
    local hit = cache[key]
    if hit and hit.day == today then return hit.value end
    local record = Get(key, false)
    if not record then return end
    local value
    if #record.lows > 0 then value = MarketValue(record.lows) else value = record.low end
    cache[key] = { day = today, value = value }
    return value
end

-- Today's lowest unit buyout, or nil.
function History.Today(key)
    local record = Get(key, false)
    return record and record.low
end

-- Earlier days' lows, newest first: { { day, copper }, ... }.
function History.Lows(key)
    local record = Get(key, false)
    return record and record.lows or {}
end

function History.Count()
    local n = 0
    for _ in pairs(records or {}) do n = n + 1 end
    return n
end

function History.Clear()
    if records then wipe(records) end
    wipe(cache)
end

------------------------------------------------------------------------
-- Prices from Blizzard's searches
------------------------------------------------------------------------

local function FromBrowseResults(results)
    for _, result in ipairs(results or {}) do
        History.Observe(History.KeyFromItemKey(result.itemKey), result.minPrice)
    end
end

-- A new browse search (its first page): the whole list so far.
ns:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
    FromBrowseResults(C_AuctionHouse.GetBrowseResults())
end)

-- Later pages: only the rows they add.
ns:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(addedResults)
    FromBrowseResults(addedResults)
end)

local function FromCommoditySearch(itemID)
    local lowest
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local result = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if result and result.unitPrice and (not lowest or result.unitPrice < lowest) then
            lowest = result.unitPrice
        end
    end
    History.Observe(itemID .. ":0", lowest)
end

ns:On("COMMODITY_SEARCH_RESULTS_UPDATED", FromCommoditySearch)
ns:On("COMMODITY_SEARCH_RESULTS_ADDED", FromCommoditySearch)

local function FromItemSearch(itemKey)
    local lowest
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local result = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if result and result.buyoutAmount and result.buyoutAmount > 0 then
            local each = result.buyoutAmount -- per item; quantity is how many at that price
            if not lowest or each < lowest then lowest = each end
        end
    end
    History.Observe(History.KeyFromItemKey(itemKey), lowest)
end

ns:On("ITEM_SEARCH_RESULTS_UPDATED", FromItemSearch)
ns:On("ITEM_SEARCH_RESULTS_ADDED", FromItemSearch)

------------------------------------------------------------------------
-- /fah value <item>, /fah history [clear]
------------------------------------------------------------------------

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo

ns:RegisterCommand("value", "<item link or ID> - show recorded prices", function(args)
    local key = History.KeyFromLink(args)
    if not key and tonumber(args) then key = tonumber(args) .. ":0" end
    if not key then
        ns:Print("Usage: /fah value <shift-click an item, or an item ID>")
        return
    end
    local itemID = tonumber(key:match("^(%d+)"))
    local name = (args:find("|H") and args) or GetItemInfo(itemID) or ("item " .. itemID)
    ns:Print(("%s  value: %s  today: %s  (%d days of history)"):format(
        name, ns.FormatMoney(History.Value(key)), ns.FormatMoney(History.Today(key)), #History.Lows(key)))
end)

ns:RegisterCommand("history", "[clear] - number of items recorded, or clear them", function(args)
    if args:lower() == "clear" then
        History.Clear()
        ns:Print("Price history cleared for " .. ns.RealmFactionKey() .. ".")
    else
        ns:Print(("%d items recorded for %s."):format(History.Count(), ns.RealmFactionKey()))
    end
end)
