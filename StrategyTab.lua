local _, ns = ...

-- "Sell From Bags" tab in Blizzard's auction house window
-- (the strategy engine's suggestions; the tab was called "Deals" and
-- "Strategy" before)
--
-- A "Sell From Bags" tab after Blizzard's Buy/Sell/Auctions tabs. Its panel
-- shows a market summary and the strategy engine's suggestions for the
-- items in your bags (Strategy.lua). The list itself is ListTab.lua's; the
-- tab is added by Tabs.lua (LibAHTab's taint-free approach).

local StrategyTab = {}
ns.StrategyTab = StrategyTab

local TAB_ID = "Strategy"
local TAB_TEXT = "Sell From Bags"

------------------------------------------------------------------------
-- Columns
------------------------------------------------------------------------

local function Money(c) return c and ns.FormatMoney(c) or "" end

-- Each column: { title, width, justify, text = function(row), sort field }
-- (the field of the suggestion its header sorts by; none: not sortable)
local COLUMNS = {
    sell = {
        { "Quantity", 70, "RIGHT", function(r) return r.count end, "count" },
        { "Price", 110, "RIGHT", function(r) return Money(r.price) end, "price" },
        -- The price as a percentage of the market value, colored as in the
        -- Buy view (header "%", like its % column).
        { "%", 60, "RIGHT", function(r) return ns.PercentText and ns.PercentText(r.price, r.value) or "" end, "pct" },
        { "Estimated Value", 120, "RIGHT", function(r) return Money(r.proceeds) end, "proceeds" },
        { "", 70, "RIGHT", function(r)
            local notes = {}
            if r.high then notes[#notes + 1] = "high" end
            if r.rising then notes[#notes + 1] = "rising" end
            if r.confidence == "low" then notes[#notes + 1] = "few data" end
            return table.concat(notes, ", ")
        end },
    },
}

local TYPES = {
    { "sell", "Sell From Bags", function() return ns.Strategy.Sell() end },
}

------------------------------------------------------------------------
-- Summary, tooltip
------------------------------------------------------------------------

local function Ago(t)
    if not t then return "never" end
    local s = time() - t
    if s < 60 then return "just now" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    if s < 86400 then return math.floor(s / 3600) .. " h ago" end
    return math.floor(s / 86400) .. " days ago"
end
StrategyTab.Ago = Ago

-- The market summary: the bottom bar's text on every tab while no scan runs
-- (FullScan.lua shows it).
local function Summary()
    local tracked, listed, withSales = 0, 0, 0
    for _, key in ipairs(ns.Market.Keys()) do
        tracked = tracked + 1
        local s = ns.Market.Stats(key)
        if s.listed then listed = listed + 1 end
        if s.salesPerDay then withSales = withSales + 1 end
    end
    local Count = ns.FullScan and ns.FullScan.Count or tostring
    return ("%s items tracked, %s listed, %s with sales data. Last full scan: %s."):format(
        Count(tracked), Count(listed), Count(withSales), Ago(ns.Market.LastScan()))
end
StrategyTab.Summary = Summary
if ns.FullScan then ns.FullScan.SetIdleText(Summary) end

-- How old the row's price is, and the data confidence behind its figures.
local function Tooltip(r)
    local s = r.key and ns.Market.Stats(r.key)
    if s and s.priceTime then
        GameTooltip:AddLine((s.checked and "Price checked %s" or "Price from scan %s"):format(Ago(s.priceTime)),
            1, 1, 1)
    end
    if s and s.days then
        local MT = ns.MarketTab
        local level = ns.Market.Confidence(s)
        GameTooltip:AddLine(("Data: %s %s"):format(MT and MT.DataText(s.scans, s.days) or "",
            MT and MT.ConfidenceText(level) or level), 1, 1, 1)
    end
end

------------------------------------------------------------------------
-- Opening an item in Blizzard's views
------------------------------------------------------------------------

-- Opens Blizzard's buy view for the item (Ledger rows), the same as
-- clicking it in Blizzard's Buy list: AuctionHouseFrame:SelectBrowseResult
-- with a browse-style result (item key + lowest price). It picks the
-- commodity or item buy view and switches the display mode, which also
-- hides this panel (Tabs.lua). Confirmed in game: buying from the opened
-- view works.
function StrategyTab.OpenInBuyView(r)
    local frame = AuctionHouseFrame
    if not frame or not frame.SelectBrowseResult or not r.key then return end
    local itemKey = ns.Market.ItemKey(r.key)
    if not itemKey then return end
    -- Blizzard's function needs the item key's info; it's nil until loaded
    -- (this call also requests it).
    if not C_AuctionHouse.GetItemKeyInfo(itemKey) then
        ns:Print("Item info is still loading; click the row again in a moment.")
        return
    end
    local price = r.buy or ns.Market.Stats(r.key).price or 0
    PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
    frame:SelectBrowseResult({ itemKey = itemKey, minPrice = price, totalQuantity = 0 })
end

-- Rows open Blizzard's sell view with the item in it, the same as
-- right-clicking it in your bags at the auction house:
-- AuctionHouseFrame:SetPostItem(itemLocation), which picks the item or
-- commodity sell view.
function StrategyTab.OpenInSellView(r)
    local frame = AuctionHouseFrame
    if not frame or not frame.SetPostItem or not r.key then return end
    local bag, slot = ns.Strategy.FindInBags(r.key, r.bag, r.slot)
    if not bag then
        ns:Print("That item isn't in your bags anymore.")
        return
    end
    local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
    PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
    frame:SetPostItem(location)
end

------------------------------------------------------------------------
-- The tab
------------------------------------------------------------------------

local tab = ns.NewListTab({
    id = TAB_ID, text = TAB_TEXT, panelName = "ForgedForeverAHStrategyPanel",
    types = TYPES, columns = COLUMNS,
    legend = "|cffffd100high:|r the lowest listing is 10% or more above market value.\n"
        .. "|cffffd100rising:|r the 24-hour price trend is up 5% or more.\n"
        .."|cffffd100few data:|r there's little price history behind the numbers.",
    emptyText = function() return "Nothing in your bags with a market price yet." end,
    countText = function(n)
        local Count = ns.FullScan and ns.FullScan.Count or tostring
        return Count(n) .. (n == 1 and " suggestion" or " suggestions")
    end,
    onClick = function(r) StrategyTab.OpenInSellView(r) end,
    tooltip = Tooltip,
})

StrategyTab.Refresh = tab.Refresh
StrategyTab.SetType = tab.SetType
StrategyTab.SortBy = tab.SortBy
StrategyTab.SortResults = tab.SortResults
StrategyTab.RedrawNames = tab.RedrawNames
StrategyTab.Select = function(...) return tab.Select(...) end

------------------------------------------------------------------------
-- /fah layout debug: what the Sell From Bags list copied from Blizzard's list, and
-- every visible frame/texture of the auction house window in the bottom
-- strip right of the money display.
------------------------------------------------------------------------

local function FrameLabel(obj, frame)
    local name = obj.GetName and obj:GetName()
    if name then return name end
    for key, value in pairs(frame) do
        if value == obj then return "AuctionHouseFrame." .. tostring(key) end
    end
    local parent = obj.GetParent and obj:GetParent()
    if parent and parent ~= frame then
        for key, value in pairs(parent) do
            if value == obj then return (parent.GetName and parent:GetName() or "?") .. "." .. tostring(key) end
        end
    end
    return tostring(obj.GetObjectType and obj:GetObjectType() or "?")
end

function StrategyTab.LayoutDebug()
    local frame = AuctionHouseFrame
    local panel = tab.Panel()
    if not frame or not panel then
        ns:Print("Open the auction house first.")
        return
    end
    local info = panel.layoutInfo or {}
    ns:Print(("layout: source=%s, background gaps=%s, border gaps=%s"):format(
        tostring(info.source), tostring(info.bg), tostring(info.border)))
    local bottom, left = frame:GetBottom(), frame:GetLeft()
    local money = frame.MoneyFrameBorder
    local stripLeft = money and money.GetRight and money:GetRight() or (left and left + 170)
    if not bottom or not stripLeft then return end
    local function Check(obj, depth)
        if not obj.IsVisible or not obj:IsVisible() then return end
        local l, b, w, h = obj:GetRect()
        if l and b and b < bottom + 30 and b + h > bottom and l + w > stripLeft + 10 then
            ns:Print(("  %s%s: left %.0f, bottom %.0f, %.0fx%.0f"):format(string.rep("  ", depth),
                FrameLabel(obj, frame), l - left, b - bottom, w, h))
        end
    end
    ns:Print("visible in the bottom strip (offsets from the window's bottom left):")
    for _, child in ipairs({ frame:GetChildren() }) do
        Check(child, 0)
        if child.IsVisible and child:IsVisible() then
            for _, sub in ipairs({ child:GetChildren() }) do Check(sub, 1) end
        end
    end
    for _, region in ipairs({ frame:GetRegions() }) do Check(region, 0) end
end

ns:RegisterCommand("layout", "debug - show what the Sell From Bags list copies from Blizzard's", function()
    StrategyTab.LayoutDebug()
end)

-- New scan data: redraw if open.
ns:Listen("SCAN_FINISHED", function()
    C_Timer.After(0.1, StrategyTab.Refresh)
end)
ns:On("BAG_UPDATE_DELAYED", function()
    StrategyTab.Refresh()
end)
