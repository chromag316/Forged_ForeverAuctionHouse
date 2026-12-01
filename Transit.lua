local _, ns = ...

-- In transit: items you bought that wait in the mailbox
--
-- Auction house purchases arrive as "Auction won" mails. Per character:
--   pending  purchases not seen in the mailbox yet (Ledger.lua fires
--            PURCHASED when one goes through)
--   mail     what the "Auction won" mails held the last time the mailbox
--            was open, per item ID (taking an item updates it)
-- Opening the mailbox matches each pending purchase to a won mail for the
-- same item that arrived after it, and drops it (the mail counts it now).
-- A purchase still unmatched an hour after it was made, with the whole
-- inbox visible, is dropped too (taken or never mailed).
--
-- The tooltip shows the count (Tooltip.lua, /fah tooltip mailbox).
--
--   ForgedForeverAuctionHouseDB.transit["Realm|Faction"][character] = {
--     pending = { { t, id, qty }, ... },
--     mail    = { [itemID] = count },
--   }
-- Only reads the mailbox: nothing here takes mail.

local Transit = {}
ns.Transit = Transit

local DAY = 24 * 60 * 60
local MAIL_DAYS = 30        -- auction house mails last 30 days
-- A mail's arrival comes from its days left (a fraction, about a second
-- precise); it may look a few seconds older than the purchase behind it.
-- Older mails were there before the purchase, so they can't be it.
local SLACK = 10
local WAIT = 60 * 60        -- unmatched purchases are kept an hour

ns.DEFAULTS.transit = {}

local realm, char

local function Char()
    return UnitName and UnitName("player") or nil
end

ns:Listen("LOGIN", function()
    local key = ns.RealmFactionKey()
    ns.db.transit[key] = ns.db.transit[key] or {}
    realm, char = ns.db.transit[key], Char()
end)

-- This character's entry (created when needed).
local function Mine()
    if not realm or not char then return end
    local c = realm[char]
    if not c then
        c = { pending = {}, mail = {} }
        realm[char] = c
    end
    c.pending, c.mail = c.pending or {}, c.mail or {}
    return c
end

function Transit.Add(itemID, qty, t)
    local c = Mine()
    if not c or not itemID or not qty or qty <= 0 then return end
    c.pending[#c.pending + 1] = { t = t or time(), id = itemID, qty = qty }
end

ns:Listen("PURCHASED", function(key, qty)
    Transit.Add(tonumber(key and key:match("^(%d+)")), qty)
end)

local function Count(c, itemID)
    local n = c.mail and c.mail[itemID] or 0
    for _, p in ipairs(c.pending or {}) do
        if p.id == itemID then n = n + p.qty end
    end
    return n
end

-- In the mailbox (or on its way) for this character, and for your other
-- characters on the realm and faction.
function Transit.Count(itemID)
    local mine, others = 0, 0
    if not realm or not itemID then return mine, others end
    for name, c in pairs(realm) do
        if name == char then mine = Count(c, itemID) else others = others + Count(c, itemID) end
    end
    return mine, others
end

------------------------------------------------------------------------
-- Mailbox
------------------------------------------------------------------------

-- "Auction won: %s" -> "^Auction won: (.+)$"
local function SubjectPattern(format, fallback)
    format = type(format) == "string" and format or fallback
    local escaped = format:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
    return "^" .. escaped:gsub("%%s", "(.+)") .. "$"
end

-- The won mails' attachments: { id, qty, t, left }
local function WonItems(now)
    local wonPattern = SubjectPattern(AUCTION_WON_MAIL_SUBJECT, "Auction won: %s")
    local items = {}
    for i = 1, GetInboxNumItems() do
        local _, _, _, subject, _, _, daysLeft = GetInboxHeaderInfo(i)
        local invoiceType = GetInboxInvoiceInfo and GetInboxInvoiceInfo(i)
        if invoiceType == "buyer" or (type(subject) == "string" and subject:match(wonPattern)) then
            local t = math.floor(now - (MAIL_DAYS - (daysLeft or MAIL_DAYS)) * DAY)
            for j = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
                local _, itemID, _, count = GetInboxItem(i, j)
                if not itemID and GetInboxItemLink then
                    local link = GetInboxItemLink(i, j)
                    itemID = link and tonumber(link:match("item:(%d+)"))
                end
                if itemID and count and count > 0 then
                    items[#items + 1] = { id = itemID, qty = count, t = t, left = count }
                end
            end
        end
    end
    return items
end

function Transit.ScanMail(now)
    local c = Mine()
    if not c or not GetInboxNumItems or not GetInboxItem then return end
    now = now or time()
    local items = WonItems(now)
    local shown, total = GetInboxNumItems()
    local whole = not total or total <= shown

    local mail = {}
    for _, item in ipairs(items) do mail[item.id] = (mail[item.id] or 0) + item.qty end
    c.mail = mail

    local keep = {}
    for _, p in ipairs(c.pending) do
        local matched = false
        for _, item in ipairs(items) do
            if item.id == p.id and item.left >= p.qty and item.t >= p.t - SLACK then
                item.left = item.left - p.qty
                matched = true
                break
            end
        end
        if not matched and not (whole and now - p.t > WAIT) then keep[#keep + 1] = p end
    end
    c.pending = keep
end

ns:On("MAIL_INBOX_UPDATE", function() Transit.ScanMail() end)
