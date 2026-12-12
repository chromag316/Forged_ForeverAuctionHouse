-- The settings page (Settings.lua) on its own: Core.lua plus stubs for the
-- setters it calls (FullScan, ValuePercent, PercentColumn, Tooltip).
geterrorhandler = function() return error end
SlashCmdList = {}
C_AddOns = { IsAddOnLoaded = function() return false end }
local printed = {}
print = function(s) printed[#printed + 1] = s end

-- frames
local eventFrame
local created = {}
local function newFrame(ftype, template)
  local f = { scripts = {}, shown = true, ftype = ftype, template = template, enabled = true }
  function f:RegisterEvent() end
  function f:SetScript(n, fn) self.scripts[n] = fn end
  function f:SetSize() end
  function f:SetPoint() end
  function f:SetText(t) self.text = t end
  function f:SetFontObject(o) self.font = o end
  function f:SetJustifyH() end
  function f:SetTextColor(r) self.shade = r end
  function f:SetChecked(v) self.checked = v and true or false end
  function f:GetChecked() return self.checked end
  function f:SetEnabled(v) self.enabled = v and true or false end
  function f:Hide() self.shown = false end
  function f:Show() self.shown = true end
  function f:CreateFontString() local fs = newFrame("FontString"); created[#created + 1] = fs; return fs end
  return f
end
CreateFrame = function(ftype, name, parent, template)
  local f = newFrame(ftype, template)
  if template == "UICheckButtonTemplate" then f.Text = newFrame("FontString") end
  if template == "UIRadioButtonTemplate" then f.text = newFrame("FontString") end
  created[#created + 1] = f
  if not eventFrame then eventFrame = f end
  return f
end
local function fire(e, ...) eventFrame.scripts.OnEvent(eventFrame, e, ...) end

-- Blizzard's Settings API
local registered, opened
Settings = {
  RegisterCanvasLayoutCategory = function(frame, name) return { frame = frame, name = name, ID = 42, GetID = function(self) return self.ID end } end,
  RegisterAddOnCategory = function(category) registered = category end,
  OpenToCategory = function(id) opened = id end,
}

local ns = {}
assert(loadfile(DIR .. "/Core.lua"))("Forged_ForeverAuctionHouse", ns)
-- stubs for the setters
ns.DEFAULTS.autoscan = true
ns.DEFAULTS.autoscan_interval = 10
ns.DEFAULTS.percent = true
ns.DEFAULTS.percent_column = false
ns.DEFAULTS.tooltip = { value = true, daily = false }
local calls = {}
ns.FullScan = {
  INTERVALS = { 5, 10, 15 },
  SetAutoScan = function(on) calls[#calls + 1] = "autoscan " .. tostring(on); ns.db.autoscan = on end,
  Interval = function() return ns.db.autoscan_interval end,
  SetInterval = function(m) ns.db.autoscan_interval = m; return true end,
}
ns.SetPercentShown = function(on) calls[#calls + 1] = "percent " .. tostring(on); ns.db.percent = on end
ns.PercentColumn = { SetEnabled = function(on) calls[#calls + 1] = "column " .. tostring(on); ns.db.percent_column = on end }
ns.TOOLTIP_OPTIONS = {
  { "market", "value", "market value (price history)" },
  { "daily", "daily", "today's lowest price" },
}
assert(loadfile(DIR .. "/Settings.lua"))("Forged_ForeverAuctionHouse", ns)

local fails = 0
local function eq(a, b, msg) if a ~= b then fails = fails + 1; io.write("FAIL " .. msg .. ": got " .. tostring(a) .. " want " .. tostring(b) .. "\n") end end

fire("ADDON_LOADED", "Forged_ForeverAuctionHouse")
eq(registered, nil, "not registered before login")
fire("PLAYER_LOGIN")
eq(registered ~= nil, true, "registered in Options > AddOns")
eq(registered.name, "|cfff07d30Forged|r Forever Auction House", "category name")
local page = ns.SettingsPage
eq(registered.frame, page.panel, "our panel")

-- find a checkbox by its label
local function check(label)
  for _, f in ipairs(created) do
    if f.ftype == "CheckButton" and f.label and f.label.text == label then return f end
  end
end
local function click(f) f:SetChecked(not f.checked); f.scripts.OnClick(f) end

page.panel.scripts.OnShow()
local auto = check("Scan automatically when the auction house opens")
eq(auto ~= nil, true, "auto scan checkbox")
eq(auto.checked, true, "auto scan on")
local radios = page.intervals
eq(#radios, 3, "three intervals")
eq(radios[1].label.text, "5 min", "first interval label")
eq(radios[3].label.text, "15 min", "last interval label")
eq(radios[2].checked, true, "10 min selected")
eq(radios[1].template, "UIRadioButtonTemplate", "Blizzard radio buttons")

-- choosing an interval
radios[3].scripts.OnClick(radios[3])
eq(ns.db.autoscan_interval, 15, "15 min saved")
eq(radios[3].checked, true, "15 min selected")
eq(radios[2].checked, false, "10 min not selected")

-- auto scan off greys out the intervals
click(auto)
eq(calls[#calls], "autoscan false", "auto scan setter called")
eq(radios[3].enabled, false, "intervals disabled")
eq(radios[3].label.shade, 0.5, "intervals greyed")
click(auto)
eq(radios[3].enabled, true, "intervals enabled again")

-- % of market value and the column under it
local percent = check("Show the % of market value in the auction lists")
local column = check("Sortable % column in the browse results (experimental, needs /reload)")
eq(percent.checked, true, "% on")
eq(column.checked, false, "column off")
click(column)
eq(calls[#calls], "column true", "column setter called")
click(percent)
eq(calls[#calls], "percent false", "% setter called")
eq(column.enabled, false, "column disabled while % is off")
click(percent)

-- tooltip lines
local value = check("Market value (price history)")
local daily = check("Today's lowest price")
eq(value.checked, true, "market value line on")
eq(daily.checked, false, "daily line off")
click(daily)
eq(ns.db.tooltip.daily, true, "daily line saved")

-- a /fah command changed something: the page shows it when opened again
ns.db.tooltip.value = false
ns.db.autoscan_interval = 5
page.panel.scripts.OnShow()
eq(value.checked, false, "page reads the settings on show")
eq(radios[1].checked, true, "5 min selected after a command")

-- the Options window refreshes the page through OnRefresh too
ns.db.tooltip.value = true
page.panel.OnRefresh()
eq(value.checked, true, "OnRefresh reads the settings")
eq(page.panel.shown, false, "panel starts hidden until the Options window shows it")

-- /fah settings opens it
SlashCmdList.FORGEDFOREVERAH("settings")
eq(opened, 42, "opens our category")

io.write(fails == 0 and "ALL PASS\n" or (fails .. " FAILURES\n"))
