local _, ns = ...

-- Full scan
--
-- A "Full Scan" button at the bottom right of Blizzard's auction house window,
-- on every view except those with Blizzard buttons of their own there (an
-- opened item's Bid/Buyout, the Auctions view's Cancel Auction). It sends an empty browse search, which covers the whole
-- auction house, and requests every further page until the list is complete.
-- History.lua records each page's prices from the same browse events, and
-- Blizzard's own results list shows the pages as they arrive.
--
-- The scan only calls C_AuctionHouse directly; it never calls Blizzard's
-- frame methods, so Blizzard's buy/post buttons stay untainted.
--
-- It stops when:
--   the list is complete, Stop is clicked, any other browse search is sent
--   (your own search), the server reports a failure, no page arrives for a
--   while, or the auction house closes. It keeps going when you open an item
--   or change tabs.
--
-- It pauses while an item is in the Sell view's form: page requests use the
-- same server throttle as posting, so Blizzard's Create Auction button
-- would flicker between enabled and disabled until the scan ended. It goes
-- on where it was once the form is empty again (posted, removed) or you
-- leave the Sell view.
--
-- Status text in the bottom bar: the scan's progress while it runs (on every
-- view), otherwise the market summary from FullScan.SetIdleText (Sell From
-- Bags' summary); the end message goes to chat.
--
-- ReplicateItems() would be the "get all" call, but it does nothing on
-- Forever (tested in game), so this pages the browse search instead.
--
-- Auto scan (on by default, ns.db.autoscan):
--   A scan starts by itself shortly after the auction house opens on the Buy
--   view (after Blizzard's own favorites request), if the last completed
--   scan on this realm and faction (auto or Full Scan) finished at least
--   the interval ago (ns.db.autoscan_interval minutes: 5, 10 or 15;
--   /fah autoscan <minutes> or the settings page). If you leave the Buy view
--   before it starts, it starts when you're back. Your own search, Stop, a
--   server error or timeout, or one completed auto scan end auto scanning
--   until the auction house is opened again.

local FullScan = {}
ns.FullScan = FullScan

local THROTTLE_POLL = 0.25 -- seconds between "is the server ready?" checks
local PAGE_TIMEOUT = 20    -- seconds to wait for a page before giving up

local AUTO_START_DELAY = 0.5 -- seconds after opening the auction house
-- An auto scan only this many minutes after the last completed scan. No
-- 15-minute "get all" cooldown applies: that's ReplicateItems, which does
-- nothing on Forever; a paged browse search can run any time.
FullScan.INTERVALS = { 5, 10, 15 }
local DEFAULT_INTERVAL = 10

ns.DEFAULTS.autoscan = true
ns.DEFAULTS.autoscan_interval = DEFAULT_INTERVAL
-- Item count of the last completed scan per realm/faction, used as the
-- progress estimate (the server doesn't say how many items a search returns).
ns.DEFAULTS.scan_estimate = {}
-- When the last completed scan finished (time()) per realm/faction.
ns.DEFAULTS.scan_finished = {}

local scan       -- { pages, items, started, waiting, token, auto, inflight, unsent } while scanning
local paused     -- true while an item is in a sell form
local ownQuery   -- true while we call SendBrowseQuery ourselves
local button, status, statusFrame
local idleText   -- function returning the text shown while not scanning

-- Auto scan state for the current auction house visit.
local autoVisit = false   -- auto scanning may still (re)start this visit
local autoStarted = false -- an auto scan has been started this visit

------------------------------------------------------------------------
-- State
------------------------------------------------------------------------

-- 4210 -> "4,210"
local function Count(n)
    if BreakUpLargeNumbers then return BreakUpLargeNumbers(n) end
    local s = tostring(n)
    local result = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (result:gsub("^,", ""))
end
FullScan.Count = Count

local function EstimateKey()
    return ns.RealmFactionKey()
end

function FullScan.Estimate()
    return ns.db and ns.db.scan_estimate[EstimateKey()]
end

local RATE_LIMITED_TEXT = "Rate limited. Waiting before starting..."
local PAUSED_TEXT = "Scan paused while you sell"
local WAITING_TEXT = "Waiting for server response..."

-- "Scanning... (1,180 of ~1,830 items)" (estimate from the last completed
-- scan, raised if this scan passes it), or "Scanning... (1,180 items)"
-- without one.
local function ProgressText(items)
    local estimate = FullScan.Estimate()
    if estimate then
        return ("Scanning... (%s of ~%s items)"):format(Count(items), Count(math.max(estimate, items)))
    end
    return ("Scanning... (%s items)"):format(Count(items))
end
FullScan.ProgressText = ProgressText

local function UpdateButton()
    if not button then return end
    if scan then
        button:SetText("Stop Scan")
        if paused then
            status:SetText(scan.pages > 0 and (PAUSED_TEXT .. " " .. ProgressText(scan.items):gsub("^Scanning%.%.%. ", ""))
                or (PAUSED_TEXT .. "..."))
        -- The waiting texts stay until the first page arrives.
        elseif scan.pages > 0 then status:SetText(ProgressText(scan.items)) end
    else
        button:SetText("Full Scan")
    end
end

-- End messages by outcome. "%s" = item count, "%d" = seconds.
local END_TEXT = {
    done_auto = "Scan complete: %s items (%ds)",
    done = "Full scan complete: %s items (%ds)",
    user = "Stopped by user: %s items (%ds)",
    search = "Stopped: New search started",
    timeout = "Stopped: Server timeout",
    error = "Stopped: Server error",
}

-- Views whose bottom bar has Blizzard buttons of its own: an opened item
-- (Bid, Buyout) and Auctions (Cancel Auction). The scan button stays off
-- them; the status shows there only while a scan runs.
local function BarTaken()
    local frame, modes = AuctionHouseFrame, AuctionHouseFrameDisplayMode
    if not (frame and modes and frame.GetDisplayMode) then return false end
    local mode = frame:GetDisplayMode()
    return mode ~= nil and (mode == modes.ItemBuy or mode == modes.Auctions)
end
FullScan.BarTaken = BarTaken

-- Shows the market summary while no scan runs.
local function ShowIdleText()
    if status and not scan then status:SetText(idleText and idleText() or "") end
end

-- `fn()` returns the bottom bar text for when no scan runs.
function FullScan.SetIdleText(fn)
    idleText = fn
    ShowIdleText()
end

local function UpdateStatusShown()
    if not statusFrame then return end
    statusFrame:SetShown(scan ~= nil or not BarTaken())
end

-- `outcome`: "done", "user", "search", "timeout", "error" or "closed". Any
-- end stops auto scanning for this visit. A completed scan's item count
-- becomes the next estimate.
local function Finish(outcome)
    if not scan then return end
    local s = scan
    scan = nil
    ns:Fire("SCAN_FINISHED", outcome, s.auto) -- Market.lua stores what was seen
    if s.auto then autoVisit = false end
    if outcome == "done" then
        ns.db.scan_estimate[EstimateKey()] = s.items
        ns.db.scan_finished[EstimateKey()] = time()
    end
    local key = (outcome == "done" and s.auto) and "done_auto" or outcome
    local format = END_TEXT[key]
    if format then
        local seconds = math.floor(GetTime() - s.started + .5)
        ns:Print(format:format(Count(s.items), seconds))
    end
    ShowIdleText()
    UpdateButton()
    UpdateStatusShown()
end
FullScan.END_TEXT = END_TEXT

function FullScan.Stop()
    Finish("user")
end

-- /fah autoscan. On: from the next time the auction house opens (so it
-- doesn't replace what you're looking at). Off: also stops a running auto
-- scan; a Full Scan started with the button keeps going.
function FullScan.SetAutoScan(on)
    ns.db.autoscan = on and true or false
    if not ns.db.autoscan then
        autoVisit = false
        if scan and scan.auto then Finish("user") end
    end
end

-- Minutes between auto scans (one of INTERVALS).
function FullScan.Interval()
    local minutes = ns.db and tonumber(ns.db.autoscan_interval)
    for _, m in ipairs(FullScan.INTERVALS) do
        if m == minutes then return m end
    end
    return DEFAULT_INTERVAL
end

-- Returns true if `minutes` is one of INTERVALS (and stores it).
function FullScan.SetInterval(minutes)
    minutes = tonumber(minutes)
    for _, m in ipairs(FullScan.INTERVALS) do
        if m == minutes then
            ns.db.autoscan_interval = m
            return true
        end
    end
    return false
end

local function IntervalList()
    local parts = {}
    for _, m in ipairs(FullScan.INTERVALS) do parts[#parts + 1] = tostring(m) end
    return table.concat(parts, ", ")
end

ns:RegisterCommand("autoscan", "[on|off|<minutes>] - scan automatically when the auction house opens", function(args)
    local arg = args:lower()
    if arg == "on" or arg == "off" then
        FullScan.SetAutoScan(arg == "on")
    elseif arg:match("^%d+$") and not FullScan.SetInterval(arg) then
        ns:Print("Auto scan interval: " .. IntervalList() .. " minutes")
        return
    end
    ns:Print("Auto scan: " .. (ns.db.autoscan and "on" or "off")
        .. ", every " .. FullScan.Interval() .. " minutes"
        .. (arg == "on" and " (from the next time you open the auction house)" or ""))
end)

function FullScan.IsScanning()
    return scan ~= nil
end

-- Fails the scan if no page arrives within PAGE_TIMEOUT seconds of `token`.
local function ArmTimeout(s)
    s.token = (s.token or 0) + 1
    local token = s.token
    C_Timer.After(PAGE_TIMEOUT, function()
        if scan == s and s.token == token and not paused then
            Finish("timeout")
        end
    end)
end

-- Requests the next page as soon as the server's throttle allows it.
local function RequestNextPage(s)
    if scan ~= s or s.waiting then return end
    s.waiting = true
    local function try()
        if scan ~= s then return end
        if paused then s.waiting = false; return end -- Resume asks again
        if C_AuctionHouse.HasFullBrowseResults() then
            s.waiting = false
            Finish("done")
            return
        end
        if C_AuctionHouse.IsThrottledMessageSystemReady() then
            s.waiting = false
            ArmTimeout(s)
            s.inflight = true
            C_AuctionHouse.RequestMoreBrowseResults()
        else
            C_Timer.After(THROTTLE_POLL, try)
        end
    end
    try()
end

function FullScan.Start(auto)
    if scan or not AuctionHouseFrame or not AuctionHouseFrame:IsShown() then return end
    local s = { pages = 0, items = 0, started = GetTime(), auto = auto or nil }
    scan = s
    ns:Fire("SCAN_STARTED", s.auto) -- Market.lua starts collecting
    if auto then autoStarted = true end
    if status then status:SetText(WAITING_TEXT) end
    UpdateButton()
    UpdateStatusShown()
    local query = {
        searchString = "",
        sorts = {
            { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
            { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false },
        },
        filters = {},
        itemClassFilters = {},
    }
    local function send()
        if scan ~= s then return end
        s.unsent = nil
        if paused then s.unsent = send; return end -- Resume sends it
        if not C_AuctionHouse.IsThrottledMessageSystemReady() then
            if status then status:SetText(RATE_LIMITED_TEXT) end
            C_Timer.After(THROTTLE_POLL, send)
            return
        end
        if status then status:SetText(WAITING_TEXT) end
        ArmTimeout(s)
        s.inflight = true
        ownQuery = true
        C_AuctionHouse.SendBrowseQuery(query)
        ownQuery = false
    end
    send()
end

-- Pauses (true) or resumes (false) a running scan; see the top. A page
-- already asked for still arrives and counts.
function FullScan.SetPaused(on)
    on = on and true or false
    if on == (paused or false) then return end
    paused = on or nil
    local s = scan
    if s and paused then
        s.token = (s.token or 0) + 1 -- no timeout while paused
    elseif s then
        if s.unsent then
            s.unsent()
        elseif s.inflight then
            ArmTimeout(s) -- the page asked for before the pause
        elseif s.pages > 0 then
            RequestNextPage(s)
        end
    end
    UpdateButton()
end

function FullScan.IsPaused()
    return paused == true
end

------------------------------------------------------------------------
-- Browse events
------------------------------------------------------------------------

-- First page of our search: the full list so far.
ns:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
    local s = scan
    if not s then return end
    s.pages = 1
    s.inflight = false
    s.items = #(C_AuctionHouse.GetBrowseResults() or {})
    UpdateButton()
    RequestNextPage(s)
end)

-- Later pages: only the added rows.
ns:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(added)
    local s = scan
    if not s then return end
    s.pages = s.pages + 1
    s.inflight = false
    s.items = s.items + #(added or {})
    UpdateButton()
    RequestNextPage(s)
end)

ns:On("AUCTION_HOUSE_BROWSE_FAILURE", function()
    Finish("error")
end)

ns:On("AUCTION_HOUSE_CLOSED", function()
    if scan then Finish("closed") end
    paused = nil
    autoVisit, autoStarted = false, false
    if status then status:SetText("") end -- refilled when it opens again
end)

-- Any browse search we didn't send (your own search, a category, favorites)
-- replaces the list, so a scan ends there, and auto scanning stops for this
-- visit so your results stay. Blizzard's own favorites request when the
-- window opens comes before the first auto scan and doesn't count.
local function OtherSearch()
    if scan then
        Finish("search")
    end
    if autoStarted then autoVisit = false end
end
hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", function()
    if not ownQuery then OtherSearch() end
end)
if C_AuctionHouse.SearchForFavorites then
    hooksecurefunc(C_AuctionHouse, "SearchForFavorites", OtherSearch)
end

------------------------------------------------------------------------
-- Button in Blizzard's window
------------------------------------------------------------------------

local function IsBuyView(frame)
    return AuctionHouseFrameDisplayMode and frame:GetDisplayMode() == AuctionHouseFrameDisplayMode.Buy
end

-- Starts an auto scan if this visit still allows one and you're on the Buy view.
local function TryAutoScan()
    local frame = AuctionHouseFrame
    if not ns.db.autoscan or not autoVisit or scan then return end
    if not frame or not frame:IsShown() or not IsBuyView(frame) then return end
    FullScan.Start(true)
end

local function ScheduleAutoScan()
    C_Timer.After(AUTO_START_DELAY, TryAutoScan)
end
FullScan.TryAutoScan = TryAutoScan

-- Whether an auto scan is due: none completed yet, or the interval passed.
function FullScan.AutoScanDue(now)
    local last = ns.db.scan_finished[EstimateKey()]
    return not last or (now or time()) - last >= FullScan.Interval() * 60
end

ns:On("AUCTION_HOUSE_SHOW", function()
    autoVisit, autoStarted = (ns.db.autoscan and FullScan.AutoScanDue()) and true or false, false
    ShowIdleText()
    ScheduleAutoScan()
end)

ns:Listen("AUCTION_UI_LOADED", function(frame)
    button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetSize(90, 22)
    button:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 5)
    button:SetText("Full Scan")
    button:SetScript("OnClick", function()
        if scan then FullScan.Stop() else FullScan.Start() end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Full Scan")
        GameTooltip:AddLine("Search the whole auction house and record the lowest price of every item.", 1, 1, 1, true)
        GameTooltip:AddLine("Keeps going if you open an item or change tabs. Stops if you search.", nil, nil, nil, true)
        GameTooltip:AddLine("Pauses while an item is in the Sell form.", nil, nil, nil, true)
        GameTooltip:AddLine("The end message is printed in chat.", nil, nil, nil, true)
        if ns.db.autoscan then
            GameTooltip:AddLine(("An auto scan also starts when the auction house opens, %d minutes or more after the last completed scan (Options > AddOns, or /fah autoscan)."):format(FullScan.Interval()), nil, nil, nil, true)
        else
            GameTooltip:AddLine("Auto scan is off (Options > AddOns, or /fah autoscan on).", nil, nil, nil, true)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)

    -- Status text at the left of the bottom strip, right after Blizzard's money
    -- display, up to the button.
    -- On its own frame above the addon's panels, shown by UpdateStatusShown.
    statusFrame = CreateFrame("Frame", nil, frame)
    statusFrame:SetAllPoints(frame)
    statusFrame:SetFrameLevel(frame:GetFrameLevel() + 20)
    status = statusFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local money = frame.MoneyFrameBorder or frame.MoneyFrameInset
    if money then
        status:SetPoint("LEFT", money, "RIGHT", 12, 1)
    else
        status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 180, 11)
    end
    status:SetPoint("RIGHT", button, "LEFT", -10, 1)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)

    -- Pause while a shown sell form holds an item (read only: GetItem).
    local forms = {}
    for _, name in ipairs({ "ItemSellFrame", "CommoditiesSellFrame" }) do
        local form = frame[name]
        if type(form) == "table" then forms[#forms + 1] = form end
    end
    local function CheckSelling()
        local selling = false
        for _, form in ipairs(forms) do
            if form:IsShown() and type(form.GetItem) == "function" then
                local ok, item = pcall(form.GetItem, form)
                if ok and item ~= nil then selling = true end
            end
        end
        FullScan.SetPaused(selling)
    end
    FullScan.CheckSelling = CheckSelling
    for _, form in ipairs(forms) do
        if type(form.SetItem) == "function" then
            hooksecurefunc(form, "SetItem", CheckSelling)
        end
        form:HookScript("OnShow", CheckSelling)
        form:HookScript("OnHide", CheckSelling)
    end

    local function Refresh()
        local buyView = IsBuyView(frame)
        button:SetShown(not BarTaken())
        UpdateStatusShown()
        ShowIdleText() -- "Last full scan: ... ago" moves on
        if buyView and autoVisit and not scan then
            ScheduleAutoScan() -- an auto scan that hasn't started yet
        end
    end
    hooksecurefunc(frame, "SetDisplayMode", Refresh)
    hooksecurefunc(frame, "SetDisplayMode", CheckSelling)
    Refresh()
end)
