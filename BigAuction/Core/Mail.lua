-- BIG AUCTION - collecting auction house mail in one go: bought items, gold
-- of sold auctions, expired and cancelled auctions. Other mail (players, GMs,
-- cash on delivery) is never touched.
--
-- Gold mails of sold auctions carry an invoice (item, price, auction house
-- cut). An auction BIG AUCTION posted that the ledger has not booked yet is
-- booked from it.
local _, ns = ...

local L = ns.L
local Util = ns.Util
local Mail = { open = false }
ns.Mail = Mail

local STEP_DELAY = 0.3 -- seconds between two takes (Blizzard's own loop waits 0.15)
local ATTACHMENTS = 16

local INVOICES = { buyer = true, seller = true, seller_temp_invoice = true }

-- subjects of auction mails without an invoice ("Auction expired: %s")
local function subjectPatterns()
  local patterns = {}
  for _, name in ipairs({ "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT", "AUCTION_WON_MAIL_SUBJECT",
    "AUCTION_SOLD_MAIL_SUBJECT", "AUCTION_OUTBID_MAIL_SUBJECT" }) do
    local text = _G[name]
    if type(text) == "string" and text:find("%%s") then
      local escaped = text:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", ".+")
      patterns[#patterns + 1] = "^" .. escaped .. "$"
    end
  end
  return patterns
end

local patterns

-- an auction house mail with something to take: invoice type or nil, money, items
function Mail.Inspect(index)
  local _, _, _, subject, money, cod, _, itemCount, _, _, _, _, isGM = GetInboxHeaderInfo(index)
  if isGM or (cod and cod > 0) then return nil end
  local invoice = GetInboxInvoiceInfo(index)
  local auction = invoice ~= nil and INVOICES[invoice] ~= nil
  if not auction and subject then
    patterns = patterns or subjectPatterns()
    for _, pattern in ipairs(patterns) do
      if subject:match(pattern) then
        auction = true
        break
      end
    end
  end
  if not auction then return nil end
  return invoice or "other", money or 0, itemCount or 0
end

function Mail:Count()
  if not self.open then return 0, 0 end
  local mails, gold = 0, 0
  for index = 1, GetInboxNumItems() do
    local kind, money, items = Mail.Inspect(index)
    if kind and (money > 0 or items > 0) then
      mails = mails + 1
      gold = gold + money
    end
  end
  return mails, gold
end

----------------------------------------------------------------------------
-- booking sales from invoices

local booked = {} -- index:subject already booked during this visit

local function book(index)
  local invoice, itemName, _, _, buyout, _, consignment, _, _, _, count = GetInboxInvoiceInfo(index)
  if invoice ~= "seller" or not itemName or not buyout then return end
  local id = index .. ":" .. itemName .. ":" .. buyout
  if booked[id] then return end
  booked[id] = true
  ns.Ledger:BookInvoice(itemName, count or 1, buyout - (consignment or 0))
end

----------------------------------------------------------------------------
-- the collecting loop

local function nextMail()
  if Mail.stop then return nil end
  for index = 1, GetInboxNumItems() do
    local kind, money, items = Mail.Inspect(index)
    if kind and (money > 0 or items > 0) and not Mail.failed[index] then return index, kind, money, items end
  end
  return nil
end

local function finish(reason)
  Mail.collecting = false
  Mail.stop = false
  ns:Fire("MAIL_STATE")
  if reason then ns:Print(reason) end
  if Mail.taken > 0 then ns:Print(L.MAIL_DONE, Mail.taken, Util.Money(Mail.gold, true)) end
end

local function step()
  if not Mail.collecting then return end
  if not Mail.open then
    finish()
    return
  end
  if C_Mail.IsCommandPending() then
    C_Timer.After(STEP_DELAY, step)
    return
  end
  local index, _, money, items = nextMail()
  if not index then
    finish()
    return
  end
  Mail.current = index
  if money > 0 then
    book(index)
    TakeInboxMoney(index)
    Mail.gold = Mail.gold + money
    Mail.taken = Mail.taken + 1
  elseif items > 0 then
    if C_Container.CalculateTotalNumberOfFreeBagSlots() == 0 then
      finish(L.MAIL_BAGS_FULL)
      return
    end
    local slot
    for attachment = ATTACHMENTS, 1, -1 do
      if HasInboxItem(index, attachment) then
        slot = attachment
        break
      end
    end
    if slot then
      TakeInboxItem(index, slot)
      Mail.taken = Mail.taken + 1
    else
      Mail.failed[index] = true
    end
  end
  ns:Fire("MAIL_STATE")
  C_Timer.After(STEP_DELAY, step)
end

-- Start collecting (from a click). Returns false when there is nothing to take.
function Mail:Collect()
  if not self.open or self.collecting then return false end
  if self:Count() == 0 then return false end
  self.collecting, self.stop = true, false
  self.taken, self.gold, self.failed = 0, 0, {}
  booked = {}
  ns:Fire("MAIL_STATE")
  step()
  return true
end

function Mail:Stop()
  if self.collecting then self.stop = true end
end

ns:On("MAIL_SHOW", function()
  Mail.open = true
  ns:Fire("MAIL_STATE")
end)

ns:On("MAIL_CLOSED", function()
  Mail.open = false
  Mail.collecting = false
  ns:Fire("MAIL_STATE")
end)

ns:On("MAIL_INBOX_UPDATE", function()
  if Mail.open then ns:Fire("MAIL_STATE") end
end)

ns:On("MAIL_FAILED", function()
  -- usually a unique item we already carry: skip that mail
  if Mail.collecting and Mail.current then Mail.failed[Mail.current] = true end
end)
