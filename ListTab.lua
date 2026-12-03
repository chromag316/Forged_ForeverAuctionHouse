local _, ns = ...

-- A list tab in Blizzard's auction house window: type tabs at the top (like
-- the Auctions/Bids tabs on Blizzard's Auctions page; hidden with one type), a list built like
-- Blizzard's item lists (headers that sort, a virtual scroll list), a
-- refresh button and a summary line in the window's bottom bar. Used by the
-- Sell From Bags tab (StrategyTab.lua) and the Ledger tab (LedgerTab.lua).
--
-- ns.NewListTab(spec) -> tab
--   spec.id, spec.text      tab ID and label (Tabs.lua)
--   spec.panelName          the panel's global name
--   spec.types              { { id, label, fetch() -> rows }, ... }
--   spec.columns[typeID]    up to 5 columns: { title, width, justify,
--                           text(row), sort field }; laid out per type
--                           after the Item column, the last one to the
--                           list's right edge
--   spec.summary()          the bottom bar text
--   spec.summaryInList      show the summary in a bordered box under the
--                           list instead (the list ends above it)
--   spec.legend             optional text at the window's top left, beside
--                           the portrait (a few lines)
--   spec.emptyText(typeID)  shown for an empty list
--   spec.countText(n)       right of the refresh button
--   spec.onClick(row, typeID), spec.tooltip(row, typeID) (adds lines)
-- Rows: { key = "itemID:suffix", itemID, link? (full name), name? (if
-- there's no item: shown as is) }.
--
-- tab.Refresh(), tab.SetType(id), tab.SortBy(col), tab.SortResults(list,
-- state), tab.RedrawNames(), tab.Panel(), tab.Type(), tab.Select() (after
-- the auction house UI has loaded).

local ROW_HEIGHT = 20     -- Blizzard's list rows
-- The list's left edge from the window's left (Blizzard's Auctions view starts
-- its lists 4 px in: AuctionsFrame at 5, SummaryList at -1).
local LIST_LEFT = 4
-- List background: the Post Auctions list's (ItemSellList backgroundAtlas).
local BACKGROUND_ATLAS = "auctionhouse-background-sell-right"
local HEADER_HEIGHT = 19  -- Blizzard's header buttons
-- spec.summaryInList: the box's height and its gap to the list above.
local SUMMARY_BOX_HEIGHT, SUMMARY_BOX_GAP = 26, 2
local HEADER_OVERLAP = 2
-- Type tabs: first tab's top-left from the auction house window's top-left
-- (Blizzard's Auctions sub-tab: AuctionsFrame at (5, -42), tab at (47, -1)).
local TYPE_TAB_X, TYPE_TAB_Y = 52, -43
local TYPE_TAB_GAP = 5
local NAME_WIDTH = 230
local LEGEND_X = 70        -- beside the portrait
local MAX_COLUMNS = 5
local CELL_PADDING = 10   -- right of each cell's text

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant

function ns.NewListTab(spec)
    local tab = {}
    local panel
    local currentType = spec.types[1][1]
    local results = {}

    --------------------------------------------------------------------
    -- Names
    --------------------------------------------------------------------
    -- The item's name as Blizzard's Buy list shows it: the auction house's
    -- item key info name (with the random suffix: "Birchwood Maul of the
    -- Eagle") and, for gear, the level, via Blizzard's AuctionHouseUtil, for
    -- the item key the row opens. Until that's loaded: the name stored with
    -- the market data (Market.lua), else the client's item info (for
    -- suffixed items only the base name). Rows with a link use it (it has
    -- the full name). With no name or only the base name, the row is redrawn
    -- when more arrives (namesMissing); with nothing at all it shows
    -- "item:ID".
    local namesMissing = false

    -- name, quality, display text (nil if not loaded yet)
    local function ResolveName(r)
        if r.link then
            local name, _, quality = GetItemInfo(r.link)
            return name, quality
        end
        if not r.key then
            if r.name then return r.name end
            local name, _, quality = GetItemInfo(r.itemID)
            return name, quality
        end
        local itemKey = ns.Market.ItemKey(r.key)
        local info = itemKey and C_AuctionHouse.GetItemKeyInfo(itemKey) -- also requests it
        if info and info.itemName then
            ns.Market.SetName(r.key, info.itemName, info.quality, true)
            local util = AuctionHouseUtil
            local display = util and util.GetItemDisplayTextFromItemKey
                and util.GetItemDisplayTextFromItemKey(itemKey, info)
            return info.itemName, info.quality, display
        end
        local name, quality = ns.Market.Name(r.key)
        if name then return name, quality end
        local base, _, baseQuality = GetItemInfo(r.itemID)
        if base and not ns.Market.Suffixed(r.key) then
            ns.Market.SetName(r.key, base, baseQuality)
            return base, baseQuality
        end
        if r.name then return r.name end
        namesMissing = true -- suffixed: the full name is still to come
        return base, baseQuality
    end

    local function ItemName(r)
        local name, quality, display = ResolveName(r)
        if display then return display end
        if not name then
            namesMissing = true
            return "|cff808080item:" .. tostring(r.itemID) .. "|r"
        end
        local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
        return (color and color.hex or "|cffffffff") .. name .. "|r"
    end

    -- Fills a row the ScrollBox shows; `element` = { r = row, i = index }.
    local InitRow -- set in BuildPanel

    local resetScroll = true -- scroll back to the top on the next draw

    local function DrawRows()
        if not panel then return end
        panel.LayoutHeaders()
        local dataProvider = CreateDataProvider()
        for i, r in ipairs(results) do
            dataProvider:Insert({ r = r, i = i })
        end
        local keep = not resetScroll and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil
        panel.scrollBox:SetDataProvider(dataProvider, keep)
        resetScroll = false
        if #results == 0 then
            panel.empty:SetText(spec.emptyText(currentType))
            panel.empty:Show()
        else
            panel.empty:Hide()
        end
        panel.count:SetText(#results > 0 and spec.countText(#results) or "")
    end

    --------------------------------------------------------------------
    -- Sorting by the column headers
    --------------------------------------------------------------------
    -- Per type: { col = 0 (Item) or 1-5, asc = true/false }, or nil for the
    -- list's own order. Click a header once for ascending, again for
    -- descending. Rows without a value go last either way; ties keep the
    -- list's own order.

    local sortState = {}

    local function SortField(col)
        if col == 0 then return "name" end
        local c = spec.columns[currentType][col]
        return c and c[5]
    end

    function tab.SortResults(list, state)
        if not state then return list end
        local field = SortField(state.col)
        if not field then return list end
        local keyed = {}
        for i, r in ipairs(list) do
            local v
            if field == "name" then
                local name = ResolveName(r)
                v = name and name:lower()
            else
                v = r[field]
            end
            keyed[i] = { r = r, v = v, i = i }
        end
        table.sort(keyed, function(a, b)
            if a.v == nil or b.v == nil then
                if a.v == nil and b.v == nil then return a.i < b.i end
                return b.v == nil
            end
            if a.v == b.v then return a.i < b.i end
            if state.asc then return a.v < b.v end
            return a.v > b.v
        end)
        for i, k in ipairs(keyed) do list[i] = k.r end
        return list
    end

    -- Blizzard's sort arrow (AuctionHouseTableHeaderStringMixin:SetArrowState):
    -- shown on the sorted column, flipped for ascending.
    local function UpdateHeaders()
        if not panel then return end
        local state = sortState[currentType]
        for c = 0, #panel.headers do
            local h = c == 0 and panel.itemHeader or panel.headers[c]
            local sortable = SortField(c) ~= nil
            if h.SetEnabled then h:SetEnabled(sortable) end
            local arrow = type(h.Arrow) == "table" and h.Arrow
            if arrow then
                local shown = sortable and state and state.col == c
                arrow:SetShown(shown and true or false)
                if shown then
                    if state.asc then arrow:SetTexCoord(0, 1, 1, 0) else arrow:SetTexCoord(0, 1, 0, 1) end
                end
            end
        end
    end

    function tab.SortBy(col)
        if not SortField(col) then return end
        local state = sortState[currentType]
        if state and state.col == col then
            state.asc = not state.asc
        else
            sortState[currentType] = { col = col, asc = true }
        end
        resetScroll = true
        tab.Refresh()
    end

    function tab.Refresh()
        if not panel or not panel:IsShown() then return end
        for _, t in ipairs(spec.types) do
            if t[1] == currentType then results = t[3]() end
        end
        tab.SortResults(results, sortState[currentType])
        UpdateHeaders()
        for i, b in ipairs(panel.typeTabs.Tabs) do
            if b.type == currentType then
                if PanelTemplates_SetTab then PanelTemplates_SetTab(panel.typeTabs, i) end
            end
        end
        panel.summary:SetText(spec.summary())
        DrawRows()
    end

    function tab.SetType(t)
        currentType, resetScroll = t, true
        tab.Refresh()
    end

    function tab.Type() return currentType end
    function tab.Panel() return panel end

    --------------------------------------------------------------------
    -- Panel
    --------------------------------------------------------------------

    local function BuildPanel(frame)
        panel = CreateFrame("Frame", spec.panelName, frame)
        panel:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -30)
        panel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 28)
        panel:Hide()

        -- Summary in the window's bottom bar, right after Blizzard's money
        -- display (where the scan status shows on the Buy view). Parented to
        -- the panel, so it's only shown on this tab; hidden while a scan runs,
        -- since the scan status shows in its place then. With
        -- spec.summaryInList it goes in a box under the list instead (made
        -- with the list below).
        panel.summary = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        panel.summary:SetJustifyH("LEFT")
        panel.summary:SetWordWrap(false)
        if not spec.summaryInList then
            local money = frame.MoneyFrameBorder or frame.MoneyFrameInset
            if money then
                panel.summary:SetPoint("LEFT", money, "RIGHT", 12, 0)
            else
                panel.summary:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 180, 10)
            end
            panel.summary:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
            panel.summary:SetShown(not (ns.FullScan and ns.FullScan.IsScanning()))
            ns:Listen("SCAN_STARTED", function() panel.summary:Hide() end)
            ns:Listen("SCAN_FINISHED", function() panel.summary:Show() end)
        end

        -- Type tabs, like the Auctions/Bids tabs on Blizzard's Auctions page:
        -- AuctionHouseFrameTopTabTemplate, the first one's top-left at (52, -43)
        -- from the auction house window, selection via PanelTemplates on our own
        -- container frame (not on AuctionHouseFrame).
        local tabs = CreateFrame("Frame", nil, panel)
        tabs:SetAllPoints()
        tabs.Tabs = {}
        for i, t in ipairs(spec.types) do
            local ok, b = pcall(CreateFrame, "Button", nil, tabs, "AuctionHouseFrameTopTabTemplate")
            if not ok then
                b = CreateFrame("Button", nil, tabs, "UIPanelButtonTemplate")
                b:SetSize(110, 22)
            end
            b:SetID(i)
            b:SetText(t[2])
            if i == 1 then
                b:SetPoint("TOPLEFT", frame, "TOPLEFT", TYPE_TAB_X, TYPE_TAB_Y)
            else
                b:SetPoint("LEFT", tabs.Tabs[i - 1], "RIGHT", TYPE_TAB_GAP, 0)
            end
            if PanelTemplates_TabResize then PanelTemplates_TabResize(b, 20, nil, 70) end
            b.type = t[1]
            b:SetScript("OnClick", function()
                PlaySound(SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB or 841)
                tab.SetType(t[1])
            end)
            tabs.Tabs[i] = b
        end
        if PanelTemplates_SetNumTabs then PanelTemplates_SetNumTabs(tabs, #spec.types) end
        -- One type: no tabs to pick from (the list keeps its place under them).
        if #spec.types == 1 then tabs:Hide() end
        panel.typeTabs = tabs

        -- Blizzard's square refresh button (RefreshButtonTemplate, as on the
        -- Auctions page); a plain button if the template isn't there.
        local ok, refresh = pcall(CreateFrame, "Button", nil, panel, "RefreshButtonTemplate")
        if ok and refresh.SetOnClickHandler then
            refresh:SetOnClickHandler(function() tab.Refresh() end)
            if refresh.SetTooltipInfo then
                refresh:SetTooltipInfo(AUCTION_HOUSE_REFRESH_BUTTON_TOOLTIP or REFRESH or "Refresh")
            end
        else
            refresh = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
            refresh:SetSize(80, 22)
            refresh:SetText(REFRESH or "Refresh")
            refresh:SetScript("OnClick", tab.Refresh)
        end
        panel.refresh = refresh

        -- Like Blizzard's "N available" next to its refresh button.
        panel.count = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        panel.count:SetPoint("RIGHT", refresh, "LEFT", -3, 0)

        -- The list, built exactly like Blizzard's item list on the Auctions page
        -- (AuctionHouseItemListTemplate, used there as AllAuctionsList), with
        -- Blizzard's own anchors:
        --   list:      top 1 below the type tabs' bottom, right edge 5 in from the
        --              window's, bottom 2 above the money display's top (the
        --              Auctions frame's bottom), left 4 in (no summary list here)
        --   border:    NineSlicePanelTemplate with the "InsetFrameTemplate" layout
        --              (AuctionHouseBackgroundTemplate), from (0, -19) to the
        --              list's bottom right (around the scroll bar too)
        --   background "auctionhouse-background-sell-right" (the Post Auctions
        --              list's) from (3, -22); Blizzard draws it at its natural
        --              size, so its right/bottom edges are copied from Blizzard's
        --              own sell list (ItemSellList) at runtime
        --   headers:   (4, -1) to (-26, -1), 19 high
        --   rows:      WowScrollBoxList 6 under the headers to 3 above the bottom
        --   scroll bar MinimalScrollBar 9 right of the rows, (9, 0) / (9, 4)
        --   refresh:   RefreshFrame (200x20) at the list's top right (-4, +34)
        local list = CreateFrame("Frame", nil, panel)
        list:SetPoint("TOPLEFT", tabs.Tabs[1], "BOTTOMLEFT", LIST_LEFT - TYPE_TAB_X, 1)
        -- Bottom: the money display's top (25 up: anchored at y = 6, 19 high) + 2;
        -- with spec.summaryInList, above the summary box that takes that place.
        local listBottom = 27
        if spec.summaryInList then listBottom = listBottom + SUMMARY_BOX_HEIGHT + SUMMARY_BOX_GAP end
        list:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -5, listBottom)
        panel.list = list

        -- Border: like AuctionHouseBackgroundTemplate, a NineSlicePanelTemplate
        -- child whose layout comes from the parent's layoutType.
        local function NewBorder(parent)
            parent.layoutType = "InsetFrameTemplate"
            local ok, b = pcall(CreateFrame, "Frame", nil, parent, "NineSlicePanelTemplate")
            if ok then
                if NineSliceUtil and NineSliceUtil.ApplyLayoutByName then
                    NineSliceUtil.ApplyLayoutByName(b, "InsetFrameTemplate")
                end
            else
                b = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
                if type(b.Bg) == "table" and b.Bg.Hide then b.Bg:Hide() end
            end
            return b
        end
        local border = NewBorder(list)
        border:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -HEADER_HEIGHT)
        border:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", 0, 0)
        panel.border = border

        -- Column headers: Blizzard's header buttons; their OnClick (which needs
        -- Blizzard's table owner) is replaced by tab.SortBy.
        local headerContainer = CreateFrame("Frame", nil, list)
        headerContainer:SetPoint("TOPLEFT", list, "TOPLEFT", 4, -1)
        headerContainer:SetPoint("TOPRIGHT", list, "TOPRIGHT", -26, -1)
        headerContainer:SetHeight(HEADER_HEIGHT)

        local bg = list:CreateTexture(nil, "BACKGROUND")
        bg:SetPoint("TOPLEFT", list, "TOPLEFT", 3, -(HEADER_HEIGHT + 3))
        bg:SetAtlas(BACKGROUND_ATLAS)
        panel.bg = bg

        -- Summary box (spec.summaryInList): under the list, from its left edge
        -- to the window's bottom strip, with the list's border and background.
        local box, boxBorder, boxBg
        if spec.summaryInList then
            box = CreateFrame("Frame", nil, panel)
            box:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -SUMMARY_BOX_GAP)
            box:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -5, 27)
            boxBg = box:CreateTexture(nil, "BACKGROUND")
            boxBg:SetAtlas(BACKGROUND_ATLAS)
            boxBorder = NewBorder(box)
            panel.summary:SetParent(box)
            panel.summary:SetPoint("LEFT", box, "LEFT", 10, 0)
            panel.summary:SetPoint("RIGHT", box, "RIGHT", -10, 0)
            panel.summaryBox = box
        end
        -- Background and border edges: the same distance from the list's edges as
        -- on Blizzard's own Post Auctions list (ItemSellList; else the Auctions
        -- list), read when the panel opens. Only reading, no taint. Blizzard
        -- draws its background at its natural size and its border's art doesn't
        -- reach the list's right edge, so copying is the only exact way.
        local function BlizzardList()
            local blizzList = type(frame.ItemSellList) == "table" and frame.ItemSellList
            local name = "ItemSellList"
            if not (blizzList and blizzList.GetRight and blizzList:GetRight()) then
                local auctions = type(frame.AuctionsFrame) == "table" and frame.AuctionsFrame
                blizzList = auctions and type(auctions.AllAuctionsList) == "table" and auctions.AllAuctionsList
                name = "AuctionsFrame.AllAuctionsList"
            end
            return blizzList, name
        end
        -- Gaps (right, bottom) between a Blizzard list's edges and one of its parts.
        local function Gaps(blizzList, part)
            if not (blizzList and type(part) == "table" and part.GetRight and blizzList.GetRight) then return end
            local lr, pr = blizzList:GetRight(), part:GetRight()
            local lb, pb = blizzList:GetBottom(), part:GetBottom()
            if lr and pr and lb and pb then return lr - pr, pb - lb end
        end
        panel.layoutInfo = {}
        local function MatchBackground()
            local blizzList, name = BlizzardList()
            local info = { source = blizzList and name or "none" }
            local bgRight, bgBottom = Gaps(blizzList, blizzList and blizzList.Background)
            info.bg = bgRight and ("%.1f, %.1f"):format(bgRight, bgBottom) or "fallback 22, 3"
            bg:ClearAllPoints()
            bg:SetPoint("TOPLEFT", list, "TOPLEFT", 3, -(HEADER_HEIGHT + 3))
            bg:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -(bgRight or 22), bgBottom or 3)
            local nsRight, nsBottom = Gaps(blizzList, blizzList and blizzList.NineSlice)
            info.border = nsRight and ("%.1f, %.1f"):format(nsRight, nsBottom) or "fallback 0, 0"
            border:ClearAllPoints()
            border:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -HEADER_HEIGHT)
            border:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -(nsRight or 0), nsBottom or 0)
            if box then
                -- Same right edges as the list's border and background.
                boxBorder:ClearAllPoints()
                boxBorder:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
                boxBorder:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -(nsRight or 0), 0)
                boxBg:ClearAllPoints()
                boxBg:SetPoint("TOPLEFT", box, "TOPLEFT", 3, -3)
                boxBg:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -(bgRight or 22), 3)
            end
            panel.layoutInfo = info
        end
        panel.MatchBackground = MatchBackground
        MatchBackground()

        -- Refresh button: RIGHT of a 200x20 RefreshFrame at the list's TOPRIGHT
        -- offset (-4, +34), i.e. 10 below that frame's top.
        refresh:SetPoint("RIGHT", list, "TOPRIGHT", -4, 34 - 10)

        -- Legend at the window's top left, beside the portrait, centred on
        -- the same line as the refresh button (the middle of the space between
        -- the title bar and the list); clear of the button and the count.
        if spec.legend then
            panel.legend = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            panel.legend:SetPoint("LEFT", list, "TOPLEFT", LEGEND_X - LIST_LEFT, 34 - 10)
            panel.legend:SetPoint("RIGHT", refresh, "LEFT", -130, 0)
            panel.legend:SetJustifyH("LEFT")
            panel.legend:SetText(spec.legend)
        end

        local function ColumnX(columns, c)
            local x = NAME_WIDTH
            for i = 1, c - 1 do x = x + columns[i][2] end
            return x
        end
        local function Header(x, width, last, col)
            local okHeader, h = pcall(CreateFrame, "Button", nil, headerContainer, "AuctionHouseTableHeaderStringTemplate")
            if not okHeader then
                h = CreateFrame("Button", nil, headerContainer)
                h:SetHeight(HEADER_HEIGHT)
                local fs = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                fs:SetPoint("LEFT", 8, 0)
                h:SetFontString(fs)
            end
            h:SetScript("OnClick", function()
                PlaySound(SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856)
                tab.SortBy(col)
            end)
            if type(h.Arrow) == "table" and h.Arrow.Hide then h.Arrow:Hide() end
            local function Place(px, pwidth, plast)
                h:ClearAllPoints()
                h:SetPoint("TOPLEFT", headerContainer, "TOPLEFT", px, 0)
                if plast then
                    h:SetPoint("TOPRIGHT", headerContainer, "TOPRIGHT", 0, 0)
                else
                    h:SetWidth(pwidth + HEADER_OVERLAP)
                end
            end
            h.Place = Place
            Place(x, width, last)
            return h
        end
        panel.headers = {}
        panel.itemHeader = Header(0, NAME_WIDTH, false, 0)
        panel.itemHeader:SetText("Item")
        for c = 1, MAX_COLUMNS do
            panel.headers[c] = Header(NAME_WIDTH, 0, false, c)
        end
        -- The current type's headers: its columns after Item, the last one
        -- to the right edge; the rest hidden.
        function panel.LayoutHeaders()
            local columns = spec.columns[currentType]
            for c, h in ipairs(panel.headers) do
                local col = columns[c]
                if col then
                    h.Place(ColumnX(columns, c) - HEADER_OVERLAP, col[2], c == #columns)
                    h:SetText(col[1])
                    h:Show()
                else
                    h:SetText("")
                    h:Hide()
                end
            end
        end
        panel.LayoutHeaders()

        -- Rows: Blizzard's virtual scroll list. Only the visible rows exist; they
        -- are reused while scrolling.
        local scrollBox = CreateFrame("Frame", nil, list, "WowScrollBoxList")
        scrollBox:SetPoint("TOPLEFT", headerContainer, "BOTTOMLEFT", 0, -6)
        scrollBox:SetPoint("RIGHT", headerContainer, "RIGHT", 0, 0)
        scrollBox:SetPoint("BOTTOM", list, "BOTTOM", 0, 3)
        local scrollBar = CreateFrame("EventFrame", nil, list, "MinimalScrollBar")
        scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 9, 0)
        scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 9, 4)
        panel.scrollBox, panel.scrollBar = scrollBox, scrollBar

        local function BuildRow(row)
            row:SetHeight(ROW_HEIGHT)
            row:RegisterForClicks("LeftButtonUp")
            row.stripe = row:CreateTexture(nil, "BACKGROUND", nil, 1)
            row.stripe:SetAllPoints()
            row.stripe:SetAtlas("auctionhouse-rowstripe-1")
            local hl = row:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetAtlas("auctionhouse-ui-row-highlight")
            hl:SetBlendMode("ADD")
            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
            row.icon:SetPoint("LEFT", 6, 0)
            row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
            row.name:SetWidth(NAME_WIDTH - ROW_HEIGHT - 8)
            row.name:SetJustifyH("LEFT")
            row.name:SetWordWrap(false)
            row.cells = {}
            for c = 1, MAX_COLUMNS do
                local cell = row:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
                cell:SetWordWrap(false)
                row.cells[c] = cell
            end
            row:SetScript("OnEnter", function(self)
                local r = self.data
                if not r then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if r.link then
                    GameTooltip:SetHyperlink(r.link)
                elseif r.itemID then
                    GameTooltip:SetItemByID(r.itemID)
                else
                    GameTooltip:SetText(r.name or "?")
                end
                if spec.tooltip then spec.tooltip(r, currentType) end
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", GameTooltip_Hide)
            row:SetScript("OnClick", function(self)
                if self.data and spec.onClick then spec.onClick(self.data, currentType) end
            end)
        end

        InitRow = function(row, element)
            if not rawget(row, "cells") then BuildRow(row) end -- first use of this row frame
            local r = element.r
            row.data, row.element = r, element
            row.stripe:SetShown(element.i % 2 == 1)
            local icon = r.itemID and select(5, GetItemInfoInstant(r.itemID))
            row.icon:SetTexture(icon or 134400)
            row.name:SetText(ItemName(r))
            local columns = spec.columns[currentType]
            if row.layoutType ~= currentType then
                -- Cells under the type's headers; the last one ends at the
                -- row's right edge.
                for c, cell in ipairs(row.cells) do
                    local col = columns[c]
                    cell:ClearAllPoints()
                    if col then
                        cell:SetPoint("LEFT", row, "LEFT", ColumnX(columns, c), 0)
                        if c == #columns then
                            cell:SetPoint("RIGHT", row, "RIGHT", -CELL_PADDING, 0)
                        else
                            cell:SetWidth(col[2] - CELL_PADDING)
                        end
                        cell:SetJustifyH(col[3] or "RIGHT")
                        cell:Show()
                    else
                        cell:Hide()
                    end
                end
                row.layoutType = currentType
            end
            for c, cell in ipairs(row.cells) do
                local col = columns[c]
                cell:SetText(col and tostring(col[4](r) or "") or "")
            end
        end

        local view = CreateScrollBoxListLinearView()
        view:SetElementExtent(ROW_HEIGHT)
        view:SetElementInitializer("Button", function(row, element) InitRow(row, element) end)
        ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)

        -- Like Blizzard's list text ("No items found"): gold GameFontNormal,
        -- 45 px below the top of the rows, inset 45 left / 67 right.
        panel.empty = scrollBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        panel.empty:SetPoint("TOP", scrollBox, "TOP", 0, -45)
        panel.empty:SetPoint("LEFT", list, "LEFT", 45, 0)
        panel.empty:SetPoint("RIGHT", list, "RIGHT", -67, 0)

        panel:SetScript("OnShow", function()
            panel.MatchBackground()
            tab.Refresh()
        end)
    end

    --------------------------------------------------------------------
    -- Names that arrive later: redraw the visible rows (not the whole
    -- list), at most a few times a second, only while a row is missing one.
    --------------------------------------------------------------------
    local redrawQueued = false
    function tab.RedrawNames()
        redrawQueued = false
        if not (panel and panel:IsShown() and namesMissing and InitRow) then return end
        namesMissing = false
        local scrollBox = panel.scrollBox
        if scrollBox.ForEachFrame then
            scrollBox:ForEachFrame(function(row)
                local element = rawget(row, "element")
                if element then InitRow(row, element) end
            end)
        else
            DrawRows()
        end
    end
    local function QueueRedraw()
        if redrawQueued or not namesMissing then return end
        redrawQueued = true
        C_Timer.After(0.3, tab.RedrawNames)
    end
    ns:Listen("ITEM_NAMES", QueueRedraw)
    ns:On("ITEM_KEY_ITEM_INFO_RECEIVED", QueueRedraw)
    ns:On("GET_ITEM_INFO_RECEIVED", QueueRedraw)

    -- Tab (Tabs.lua, LibAHTab's approach)
    tab.Select = function() end
    ns:Listen("AUCTION_UI_LOADED", function(frame)
        BuildPanel(frame)
        tab.Select = ns.AddAuctionTab(spec.id, spec.text, panel)
    end)

    return tab
end
