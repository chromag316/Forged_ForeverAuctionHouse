local _, ns = ...

-- Strategy engine
--
-- Turns market data (Market.lua, price history) into suggestions for the
-- items in your bags: suggested price just under the current lowest
-- listing (or the market value if none), expected proceeds after the 5%
-- auction house cut, and whether the market is high or rising.
--
-- The deposit is refunded when an auction sells, so it isn't counted as a
-- cost here; it's only lost on listings that don't sell.
--
-- The Sell From Bags tab (StrategyTab.lua) shows them; /fah strategy prints
-- the top suggestions in chat.

local Strategy = {}
ns.Strategy = Strategy

local AH_CUT = 0.05
local HIGH_MARKET = 1.10         -- sell: lowest listing at 110%+ of value
local RISING_TREND = 5           -- sell: 24 h average price up 5%+

Strategy.AH_CUT = AH_CUT

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo

local function ItemID(key)
    return tonumber(key:match("^(%d+)"))
end

local function Net(price)
    return price * (1 - AH_CUT)
end

------------------------------------------------------------------------
-- Suggestions; each returns a list sorted best first
------------------------------------------------------------------------

-- Your auctionable bag items: { key, itemID, count, link, bag, slot }
-- (bag/slot: where the first stack is, for opening the sell view)
local function BagItems()
    local groups, order = {}, {}
    local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, lastBag do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.hyperlink and not info.isBound then
                local key = ns.History.KeyFromLink(info.hyperlink)
                if key then
                    local g = groups[key]
                    if not g then
                        g = { key = key, itemID = info.itemID or ItemID(key), count = 0, link = info.hyperlink,
                              bag = bag, slot = slot }
                        groups[key] = g
                        order[#order + 1] = g
                    end
                    g.count = g.count + (info.stackCount or 1)
                end
            end
        end
    end
    return order
end
Strategy.BagItems = BagItems

-- Where an item with this key is in your bags now: bag, slot (the given
-- slot if it still holds it, else the first match), or nil.
function Strategy.FindInBags(key, bag, slot)
    local function holds(b, sl)
        local link = C_Container.GetContainerItemLink(b, sl)
        return link and ns.History.KeyFromLink(link) == key
    end
    if bag and slot and holds(bag, slot) then return bag, slot end
    local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for b = 0, lastBag do
        for sl = 1, C_Container.GetContainerNumSlots(b) or 0 do
            if holds(b, sl) then return b, sl end
        end
    end
end

-- { key, itemID, link, count, bag, slot, price, proceeds, high, rising, value }
function Strategy.Sell()
    local out = {}
    for _, item in ipairs(BagItems()) do
        local s = ns.Market.Stats(item.key)
        local price
        if s.listed and s.price then
            price = math.max(1, s.price - 1) -- just under the lowest listing
        elseif s.value then
            price = math.floor(s.value)
        end
        if price then
            out[#out + 1] = {
                key = item.key, itemID = item.itemID, link = item.link, count = item.count,
                bag = item.bag, slot = item.slot,
                price = price, proceeds = Net(price) * item.count, value = s.value,
                pct = s.value and s.value > 0 and price / s.value * 100 or nil,
                high = s.value and s.listed and s.price and s.price >= s.value * HIGH_MARKET or false,
                rising = s.trend and s.trend >= RISING_TREND or false,
                confidence = ns.Market.Confidence(s),
            }
        end
    end
    table.sort(out, function(a, b) return a.proceeds > b.proceeds end)
    return out
end

------------------------------------------------------------------------
-- /fah strategy
------------------------------------------------------------------------

local SHOW = 5

local function Name(itemID, link)
    return link or select(2, GetItemInfo(itemID)) or ("item:" .. itemID)
end

local function Line(r)
    local note = (r.high and " high" or "") .. (r.rising and " rising" or "")
    return ("%s x%d: post at %s, ~%s after cut%s"):format(Name(r.itemID, r.link), r.count,
        ns.FormatMoney(r.price), ns.FormatMoney(r.proceeds), note ~= "" and (" -" .. note) or "")
end

ns:RegisterCommand("strategy", "- top sell from bags suggestions", function()
    local list = Strategy.Sell()
    ns:Print(("Sell From Bags (%d):"):format(#list))
    for i = 1, math.min(SHOW, #list) do
        ns:Print("  " .. Line(list[i]))
    end
end)
