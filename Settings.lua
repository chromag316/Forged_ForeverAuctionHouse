local _, ns = ...

-- Our page in the game's Options window (Esc > Options > AddOns): auto scan
-- and its interval, the % of market value, and the tooltip lines. Blizzard
-- templates only. The /fah commands change the same settings; the page reads
-- them again each time it's shown.

local TITLE = "Forever Auction House"   -- Options > AddOns list and page header
local LEFT = 16     -- page margin
local INDENT = 24   -- rows that depend on the switch above them
local ROW = 26      -- checkbox row height
local SECTION_GAP = 14

local Page = {}
ns.SettingsPage = Page

local panel
local rows = {}     -- checkboxes and radio buttons, for refreshing
local y             -- next row's offset from the panel's top

------------------------------------------------------------------------
-- Row builders
------------------------------------------------------------------------

local function Refresh()
    for _, row in ipairs(rows) do
        row:SetChecked(row.get() and true or false)
        local enabled = not row.enabledIf or row.enabledIf()
        row:SetEnabled(enabled)
        local shade = enabled and 1 or 0.5
        row.label:SetTextColor(shade, shade, shade)
    end
end
Page.Refresh = Refresh

local function AddHeader(text)
    y = y - SECTION_GAP
    local header = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    header:SetPoint("TOPLEFT", LEFT, y)
    header:SetText(text)
    y = y - 22
end

local function Label(button, text)
    local label = button.Text or button.text
    if not label then
        label = button:CreateFontString(nil, "ARTWORK")
        label:SetPoint("LEFT", button, "RIGHT", 2, 1)
    end
    label:SetFontObject("GameFontHighlight")
    label:SetText(text)
    button.label = label
end

-- get() returns the setting, set(checked) stores it; enabledIf() greys the
-- row out while the switch above it is off.
local function AddCheck(text, x, get, set, enabledIf)
    local check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    check:SetSize(26, 26)
    check:SetPoint("TOPLEFT", LEFT + x, y)
    Label(check, text)
    check.get, check.enabledIf = get, enabledIf
    check:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        Refresh()
    end)
    rows[#rows + 1] = check
    y = y - ROW
    return check
end

-- A row of radio buttons after `text`: choices = { { label, value } },
-- get() returns the current value, set(value) stores one.
local function AddRadios(text, x, choices, get, set, enabledIf)
    local caption = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    caption:SetPoint("TOPLEFT", LEFT + x + 4, y - 5)
    caption:SetText(text)
    local radios = {}
    local anchor, gap = caption, 12
    for _, choice in ipairs(choices) do
        local radio = CreateFrame("CheckButton", nil, panel, "UIRadioButtonTemplate")
        radio:SetPoint("LEFT", anchor, "RIGHT", gap, 0)
        Label(radio, choice[1])
        local value = choice[2]
        radio.get = function() return get() == value end
        radio.enabledIf = enabledIf
        radio:SetScript("OnClick", function()
            set(value)
            Refresh()
        end)
        rows[#rows + 1] = radio
        radios[#radios + 1] = radio
        anchor, gap = radio.label, 10
    end
    -- The caption greys out with its radios.
    rows[#rows + 1] = {
        SetChecked = function() end, SetEnabled = function() end, get = function() end,
        label = caption, enabledIf = enabledIf,
    }
    y = y - ROW
    return radios
end

local function AddNote(text, x)
    local note = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    note:SetPoint("TOPLEFT", LEFT + x + 4, y - 2)
    note:SetPoint("RIGHT", panel, "RIGHT", -LEFT, 0)
    note:SetJustifyH("LEFT")
    note:SetText(text)
    y = y - 18
end

-- "market value (price history)" -> "Market value (price history)"
local function Capitalized(text)
    return (text:gsub("^%l", string.upper))
end

------------------------------------------------------------------------
-- Page
------------------------------------------------------------------------

local function IsAutoScanOn() return ns.db.autoscan end
local function IsPercentOn() return ns.db.percent ~= false end

local function BuildPanel()
    panel = CreateFrame("Frame")
    panel.name = TITLE

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", LEFT, -16)
    title:SetText(TITLE)
    local intro = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    intro:SetText("Scanning, the % of market value and the tooltip lines. /fah lists the same settings as commands.")
    y = -56

    AddHeader("Scanning")
    AddCheck("Scan automatically when the auction house opens", 0, IsAutoScanOn,
        function(on) ns.FullScan.SetAutoScan(on) end)
    local choices = {}
    for _, minutes in ipairs(ns.FullScan.INTERVALS) do
        choices[#choices + 1] = { minutes .. " min", minutes }
    end
    Page.intervals = AddRadios("Every", INDENT, choices,
        function() return ns.FullScan.Interval() end,
        function(minutes) ns.FullScan.SetInterval(minutes) end,
        IsAutoScanOn)
    AddNote("Counted from the last completed scan. The Full Scan button works at any time.", INDENT)

    AddHeader("Auction lists")
    AddCheck("Show the % of market value in the auction lists", 0, IsPercentOn,
        function(on) ns.SetPercentShown(on) end)
    AddCheck("Sortable % column in the browse results (experimental, needs /reload)", INDENT,
        function() return ns.db.percent_column end,
        function(on) ns.PercentColumn.SetEnabled(on) end,
        IsPercentOn)

    AddHeader("Item tooltips")
    for _, option in ipairs(ns.TOOLTIP_OPTIONS) do
        local key = option[2]
        AddCheck(Capitalized(option[3]), 0,
            function() return ns.db.tooltip[key] end,
            function(on) ns.db.tooltip[key] = on end)
    end

    -- The Options window calls OnRefresh each time it shows the page. OnShow
    -- alone can be missed: a frame made without a parent counts as shown, so
    -- moving it onto a canvas that is already visible fires no OnShow.
    panel.OnRefresh = Refresh
    panel:SetScript("OnShow", Refresh)
    panel:Hide()
    Page.panel = panel
end

------------------------------------------------------------------------
-- Registration
------------------------------------------------------------------------

local category

function Page.Setup()
    if panel then return end
    BuildPanel()
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        category = Settings.RegisterCanvasLayoutCategory(panel, TITLE)
        Settings.RegisterAddOnCategory(category)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

function Page.Open()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category.GetID and category:GetID() or category.ID)
    elseif panel and InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(panel)
    end
end

ns:Listen("LOGIN", Page.Setup)

ns:RegisterCommand("settings", "- open the settings page (Options > AddOns)", function()
    Page.Open()
end)
