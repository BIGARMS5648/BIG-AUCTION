-- BIG AUCTION - watch list: items with a target price, and an alert when a
-- scan sees one listed at or below it.
--
-- BigAuctionDB.watch[key text] = { key, itemID, target (copper per unit), link, t }
local _, ns = ...

local L = ns.L
local Util, DB = ns.Util, ns.DB
local Watch = {}
ns.Watch = Watch

local REPEAT_AFTER = 15 * 60 -- seconds before the same price alerts again

local function list()
  ns.db.watch = type(ns.db.watch) == "table" and ns.db.watch or {}
  return ns.db.watch
end

function Watch:Get(key)
  return list()[tostring(key)]
end

function Watch:Add(key, itemID, target, link)
  local entry = list()[tostring(key)] or { key = key, itemID = itemID, t = Util.Now() }
  entry.target = target
  entry.link = link or entry.link
  entry.last = nil
  list()[tostring(key)] = entry
  ns:Fire("WATCH_UPDATED")
  return entry
end

function Watch:Remove(key)
  if list()[tostring(key)] then
    list()[tostring(key)] = nil
    ns:Fire("WATCH_UPDATED")
  end
end

function Watch:SetTarget(key, target)
  local entry = self:Get(key)
  if entry and target and target > 0 then
    entry.target = target
    entry.last = nil
    ns:Fire("WATCH_UPDATED")
  end
end

function Watch:List()
  local out = {}
  for _, entry in pairs(list()) do out[#out + 1] = entry end
  return out
end

function Watch:Count()
  local count = 0
  for _ in pairs(list()) do count = count + 1 end
  return count
end

-- A sensible first target: 70% of the reference price, else of the lowest seen.
function Watch:SuggestTarget(key)
  local rec = DB:Get(key)
  local ref = DB:Reference(rec)
  local base = ref or (rec and rec.mn)
  if not base then return nil end
  return math.max(1, math.floor(base * 0.7))
end

----------------------------------------------------------------------------
-- alerts

local function alert(entry, price, quantity)
  local last = entry.last
  local now = Util.Now()
  if last and price >= last.p and now - (last.t or 0) < REPEAT_AFTER then return end
  entry.last = { p = price, t = now }
  local link = entry.link or select(2, Util.ItemInfo(entry.itemID)) or ("#" .. entry.itemID)
  ns:Print(L.WATCH_ALERT_CHAT, link, Util.Money(price, true), Util.Money(entry.target, true))
  ns:Fire("ALERT", {
    kind = "watch",
    itemID = entry.itemID,
    title = L.WATCH_ALERT_TITLE,
    text = L.WATCH_ALERT_TEXT:format(Util.NameFromLink(link) or link, Util.MoneyPlain(price), Util.MoneyPlain(entry.target)),
    sound = "RAID_WARNING",
    page = "market",
  })
  ns:Fire("WATCH_UPDATED")
end

-- Called by the scans with the lowest price of an item. A suffix variant also
-- counts for a watch on its plain item.
function Watch:Check(key, itemID, price, quantity)
  if not ns.settings.watchAlerts or not price or price <= 0 then return end
  local watched = list()
  if next(watched) == nil then return end
  local entry = watched[tostring(key)]
  if not entry and Util.IsVariantKey(key) then entry = watched[tostring(itemID)] end
  if entry and price <= entry.target then alert(entry, price, quantity) end
end

----------------------------------------------------------------------------
-- /ba 관심 [item link | item ID] [price]

function Watch:Command(rest)
  rest = rest or ""
  local link = rest:match("|H(item:[^|]+)|h")
  local itemID, key
  local remainder
  if link then
    local full = rest:match("(|c%x+|H.-|h|r)") or rest:match("(|H.-|h)")
    itemID = Util.ParseLink("|H" .. link .. "|h")
    key = itemID and Util.IsGear(itemID) and Util.KeyFromLink("|H" .. link .. "|h", itemID) or itemID
    remainder = rest:gsub("|c%x+|H.-|h|r", ""):gsub("|H.-|h", "")
    link = full
  else
    local id, after = rest:match("^%s*(%d+)%s*(.*)$")
    itemID = tonumber(id)
    key = itemID
    remainder = after or ""
  end
  if not itemID then
    -- no item: list what is watched
    local entries = self:List()
    if #entries == 0 then
      ns:Print(L.WATCH_EMPTY_CHAT)
    else
      for _, entry in ipairs(entries) do
        local shown = entry.link or select(2, Util.ItemInfo(entry.itemID)) or ("#" .. entry.itemID)
        ns:Print("%s  %s", shown, Util.Money(entry.target, true))
      end
    end
    ns:Print(L.WATCH_USAGE)
    return
  end
  remainder = (remainder or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if remainder == "-" or remainder == "삭제" or remainder == "remove" then
    self:Remove(key)
    ns:Print(L.WATCH_REMOVED, link or ("#" .. itemID))
    return
  end
  local target = Util.ParseMoney(remainder) or self:SuggestTarget(key)
  if not target or target <= 0 then
    ns:Print(L.WATCH_NEED_PRICE)
    return
  end
  self:Add(key, itemID, target, link)
  ns:Print(L.WATCH_ADDED, link or ("#" .. itemID), Util.Money(target, true))
end
