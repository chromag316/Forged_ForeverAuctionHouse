local now = 1700000000
time = function(t) if t then return os.time(t) end return now end
date = function(f) return os.date(f, now) end
C_Item = { GetItemInfo = function() return nil end }
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
local registered = {}
local frame = { RegisterEvent = function(_, e) registered[e] = true end, SetScript = function(self, _, fn) self.onEvent = fn end }
CreateFrame = function() return frame end
geterrorhandler = function() return error end
SlashCmdList = {}
GetRealmName = function() return "Realm" end
UnitFactionGroup = function() return "Alliance" end
C_AddOns = { IsAddOnLoaded = function() return false end }
local commodity = { {unitPrice = 300}, {unitPrice = 250}, {unitPrice = 400} }
local items = { {buyoutAmount = 1000, quantity = 1}, {buyoutAmount = nil, quantity = 1}, {buyoutAmount = 900, quantity = 2} }
C_AuctionHouse = {
  GetBrowseResults = function() return { {itemKey = {itemID = 2589, itemSuffix = 0}, minPrice = 120}, {itemKey = {itemID = 15210, itemSuffix = 1182}, minPrice = 50000} } end,
  GetNumCommoditySearchResults = function() return #commodity end,
  GetCommoditySearchResultInfo = function(_, i) return commodity[i] end,
  GetNumItemSearchResults = function() return #items end,
  GetItemSearchResultInfo = function(_, i) return items[i] end,
}
local printed = {}
print = function(s) printed[#printed + 1] = s end

local ns = {}
for _, f in ipairs({"Core.lua", "History.lua"}) do assert(loadfile(DIR .. "/" .. f))("Forged_ForeverAuctionHouse", ns) end
local function fire(e, ...) frame.onEvent(frame, e, ...) end

local fails = 0
local function eq(a, b, msg) if a ~= b then fails = fails + 1; io.write("FAIL " .. msg .. ": got " .. tostring(a) .. " want " .. tostring(b) .. "\n") end end

fire("ADDON_LOADED", "Forged_ForeverAuctionHouse")
fire("PLAYER_LOGIN")
local H = ns.History
eq(type(ForgedForeverAuctionHouseDB.history["Realm|Alliance"]), "table", "db created per realm/faction")

fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
eq(H.Today("2589:0"), 120, "browse recorded")
eq(H.Today("15210:1182"), 50000, "browse suffix key")
fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { {itemKey = {itemID = 2589}, minPrice = 100} })
eq(H.Today("2589:0"), 100, "added page lowers min")
fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
eq(H.Today("2770:0"), 250, "commodity lowest")
fire("ITEM_SEARCH_RESULTS_UPDATED", {itemID = 15210, itemSuffix = 1182})
eq(H.Today("15210:1182"), 900, "item buyout is per item, not divided by quantity")
eq(H.Value("2770:0"), 250, "value = today without points")

now = now + 86400 * 1.5
eq(H.Today("2770:0"), nil, "rolled over")
eq(#H.Lows("2770:0"), 1, "data point")
eq(H.Value("2770:0"), 250, "value from point")

eq(H.KeyFromLink("|cff1eff00|Hitem:15210:0:0:0:0:0:1182:0|h[x]|h|r"), "15210:1182", "link suffix")
eq(H.KeyFromLink("|Hitem:2589::::::::60|h[Linen Cloth]|h"), "2589:0", "link empty fields")

-- market value: weighted median of the daily lows, older days counting less
local today = H.Day()
eq(H.Day(now + 86400) - today, 1, "consecutive days are one apart")
local rec = ForgedForeverAuctionHouseDB.history["Realm|Alliance"]["2770:0"]
rec.lows = { { today - 1, 100 }, { today - 2, 300 }, { today - 3, 200 } }
H.Observe("2770:0", 999) -- clears the cached value
eq(H.Value("2770:0"), 200, "median of 100, 200, 300")
rec.lows = { { today - 1, 100 }, { today - 40, 300 } }
H.Observe("2770:0", 998)
eq(H.Value("2770:0"), 100, "a much older low weighs less")
rec.lows = { { today - 1, 300 }, { today - 2, 100 } }
H.Observe("2770:0", 997)
eq(H.Value("2770:0"), 300, "the newer day weighs a little more")
-- at most 11 days kept
rec.lows = {}
for i = 1, 11 do rec.lows[i] = { today - i, i } end
now = now + 86400
eq(#H.Lows("2770:0"), 11, "still 11 after a new day")
eq(H.Lows("2770:0")[1][2], 997, "yesterday's low first")
eq(H.Today("2770:0"), nil, "nothing today yet")

-- records saved by older versions are converted at login
local pushAt = now - 86400 -- an old day's end, before today
local old = { next_push = pushAt, daily_min_buyout = 70,
  data_points = { { value = 60, time = pushAt - 86400 }, { value = 50, time = pushAt - 2 * 86400 } } }
ForgedForeverAuctionHouseDB.history["Realm|Alliance"]["999:0"] = old
fire("PLAYER_LOGIN")
local conv = ForgedForeverAuctionHouseDB.history["Realm|Alliance"]["999:0"]
eq(conv.data_points, nil, "old fields gone"); eq(conv.next_push, nil, "no next_push")
eq(conv.low, 70, "the old day's low converted")
local lows = H.Lows("999:0")
eq(conv.low, nil, "the old day closed on read")
eq(#lows, 3, "old low and points kept"); eq(lows[1][2], 70, "yesterday's low first")
eq(lows[1][1] - lows[2][1], 1, "one day apart"); eq(lows[3][2], 50, "oldest last")

SlashCmdList.FORGEDFOREVERAH("value 2770")
eq(printed[#printed]:find("2770") ~= nil or printed[#printed]:find("item") ~= nil, true, "value command prints")
SlashCmdList.FORGEDFOREVERAH("history")
eq(printed[#printed]:find("4 items") ~= nil, true, "history count")
SlashCmdList.FORGEDFOREVERAH("history clear")
eq(H.Count(), 0, "cleared")
io.write(fails == 0 and "ALL PASS\n" or (fails .. " FAILURES\n"))
