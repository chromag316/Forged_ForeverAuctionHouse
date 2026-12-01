-- Transit.lua: purchases waiting in the mailbox, per character.
local DAY = 86400
local now = 1700006400
time = function(t) if t then return os.time(t) end return now end
geterrorhandler = function() return error end
SlashCmdList = {}
GetRealmName = function() return "Realm" end
UnitFactionGroup = function() return "Alliance" end
local player = "Tester"
UnitName = function() return player end
C_AddOns = { IsAddOnLoaded = function() return false end }
print = function() end
local eventFrame
CreateFrame = function() local f = { RegisterEvent = function() end, SetScript = function(self, _, fn) self.onEvent = fn end }; eventFrame = eventFrame or f; return f end
local function fire(e, ...) eventFrame.onEvent(eventFrame, e, ...) end

-- inbox: { subject, arrived, invoice, items = { { id, count } } }
local inbox, total = {}, nil
AUCTION_WON_MAIL_SUBJECT = "Auction won: %s"
GetInboxNumItems = function() return #inbox, total or #inbox end
GetInboxHeaderInfo = function(i) local m = inbox[i]; return nil, nil, nil, m.subject, nil, nil, 30 - (now - m.arrived) / DAY end
GetInboxInvoiceInfo = function(i) return inbox[i].invoice end
GetInboxItem = function(i, j) local it = inbox[i].items[j]; if it then return "name", it[1], nil, it[2] end end
ATTACHMENTS_MAX_RECEIVE = 4
-- a mail that arrived `ago` seconds before now
local function mail(subject, ago, items, invoice)
  return { subject = subject, arrived = now - ago, items = items, invoice = invoice }
end

local ns = {}
for _, f in ipairs({ "Core.lua", "Transit.lua" }) do
  assert(loadfile(DIR .. "/" .. f))("Forged_ForeverAuctionHouse", ns)
end
fire("ADDON_LOADED", "Forged_ForeverAuctionHouse")
fire("PLAYER_LOGIN")

local fails = 0
local function eq(a, b, msg) if a ~= b then fails = fails + 1; io.write("FAIL " .. msg .. ": got " .. tostring(a) .. " want " .. tostring(b) .. "\n") end end
local T = ns.Transit
local function count(id) local m, o = T.Count(id); return m .. "/" .. o end

-- a purchase is in transit at once
ns:Fire("PURCHASED", "100:0", 20)
eq(count(100), "20/0", "purchase counted")
ns:Fire("PURCHASED", "200:-12", 1)
eq(count(200), "1/0", "item with a suffix counted by item ID")
eq(count(300), "0/0", "nothing else")

-- the mailbox opens a minute later: both arrived; not counted twice
now = now + 60
inbox = { mail("Auction won: Cloth", 30, { { 100, 20 } }),
          mail("Auction won: Sword", 30, { { 200, 1 } }, "buyer") }
fire("MAIL_INBOX_UPDATE")
eq(count(100), "20/0", "mail matched the purchase")
eq(count(200), "1/0", "buyer invoice is a won mail")
local mine = ns.db.transit["Realm|Alliance"].Tester
eq(#mine.pending, 0, "matched purchases dropped from pending")

-- taking the cloth: the mail's gone
inbox = { inbox[2] }
fire("MAIL_INBOX_UPDATE")
eq(count(100), "0/0", "taken: no longer counted")
eq(count(200), "1/0", "sword still waiting")

-- other mails don't count
inbox[#inbox + 1] = mail("Auction expired: Cloth", 10, { { 100, 5 } })
fire("MAIL_INBOX_UPDATE")
eq(count(100), "0/0", "expired mail not counted")

-- an older won mail doesn't match a newer purchase
ns:Fire("PURCHASED", "200:0", 1)
eq(count(200), "2/0", "second sword pending")
fire("MAIL_INBOX_UPDATE")
eq(count(200), "2/0", "old mail doesn't cover the new purchase")
eq(#mine.pending, 1, "still pending")

-- unmatched after an hour with the whole inbox visible: dropped
now = now + 3601
total = 60
fire("MAIL_INBOX_UPDATE")
eq(#mine.pending, 1, "kept while part of the inbox isn't shown")
total = nil
fire("MAIL_INBOX_UPDATE")
eq(#mine.pending, 0, "dropped after an hour")
eq(count(200), "1/0", "only the mailed sword left")

-- another character's purchases show as others'
player = "Alt"
fire("PLAYER_LOGIN")
eq(count(200), "0/1", "the first character's sword counts as others'")
ns:Fire("PURCHASED", "200:0", 3)
eq(count(200), "3/1", "the alt's own purchase")

io.write(fails == 0 and "ALL PASS\n" or (fails .. " FAILURES\n"))
