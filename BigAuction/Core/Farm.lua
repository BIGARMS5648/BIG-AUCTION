-- BIG AUCTION - farming tracker: what the loot of a session is worth, gold per
-- hour, and which zones pay best.
--
-- Loot is read from the loot messages of the player (by GUID, so it works in
-- every language); looted gold from the money that arrives while a loot
-- window is open. Values use the current prices when shown, so a session's
-- worth follows the market.
--
-- BigAuctionDB.farm = {
--   current = session or nil,
--   sessions = { finished sessions, newest last (30 kept) },
-- }
-- session = { start, active (seconds), money, items = { [key] = qty },
--             zones = { [zone] = { active, money, items = { [key] = qty } } }, running, last }
local _, ns = ...

local L = ns.L
local Util, DB = ns.Util, ns.DB
local Farm = {}
ns.Farm = Farm

local floor, max = math.floor, math.max
local GetTime = GetTime

Farm.IDLE_PAUSE = 10 * 60 -- an auto-started session pauses after this long without loot
local KEEP = 30
local LOOT_MONEY_WINDOW = 1.5 -- seconds after a loot window closes that money still counts

local function data()
  local farm = ns.db.farm
  if type(farm) ~= "table" then
    farm = {}
    ns.db.farm = farm
  end
  farm.sessions = farm.sessions or {}
  return farm
end
Farm.Data = data

local function zone()
  if C_Map and C_Map.GetBestMapForUnit then
    local mapID = C_Map.GetBestMapForUnit("player")
    local info = mapID and C_Map.GetMapInfo(mapID)
    if info and info.name and info.name ~= "" then return info.name end
  end
  return L.FARM_UNKNOWN_ZONE
end

----------------------------------------------------------------------------
-- session clock

local tickStart -- GetTime() when the running stretch started

local function flush(session)
  if session and session.running and tickStart then
    local now = GetTime()
    local spent = now - tickStart
    session.active = session.active + spent
    local z = session.zones[session.zone]
    if z then z.active = z.active + spent end
    tickStart = now
  end
end

function Farm:Current()
  return data().current
end

-- seconds the current session has been running
function Farm:Active(session)
  session = session or data().current
  if not session then return 0 end
  local extra = (session.running and tickStart) and (GetTime() - tickStart) or 0
  return session.active + extra
end

local function zoneEntry(session, name)
  local z = session.zones[name]
  if not z then
    z = { active = 0, money = 0, items = {} }
    session.zones[name] = z
  end
  return z
end

function Farm:Start(auto)
  local farm = data()
  local session = farm.current
  if not session then
    session = { start = Util.Now(), active = 0, money = 0, items = {}, zones = {}, auto = auto or false }
    farm.current = session
  end
  if not session.running then
    session.running = true
    session.zone = zone()
    zoneEntry(session, session.zone)
    tickStart = GetTime()
    session.lastLoot = GetTime()
  end
  ns:Fire("FARM_UPDATED")
  return session
end

function Farm:Pause()
  local session = data().current
  if not session or not session.running then return end
  flush(session)
  session.running = false
  tickStart = nil
  ns:Fire("FARM_UPDATED")
end

-- End the session and keep it in the history.
function Farm:Stop()
  local farm = data()
  local session = farm.current
  if not session then return end
  flush(session)
  session.running = false
  tickStart = nil
  farm.current = nil
  if session.active >= 60 and (next(session.items) or session.money > 0) then
    session.finish = Util.Now()
    farm.sessions[#farm.sessions + 1] = session
    while #farm.sessions > KEEP do table.remove(farm.sessions, 1) end
  end
  ns:Fire("FARM_UPDATED")
end

function Farm:Reset()
  data().current = nil
  tickStart = nil
  ns:Fire("FARM_UPDATED")
end

function Farm:ClearHistory()
  data().sessions = {}
  ns:Fire("FARM_UPDATED")
end

----------------------------------------------------------------------------
-- loot

local playerGUID
local createdPattern

local function isCreated(text)
  if createdPattern == nil then
    local format = _G.LOOT_ITEM_CREATED_SELF
    if type(format) == "string" then
      createdPattern = "^" .. format:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", ".+")
    else
      createdPattern = false
    end
  end
  return createdPattern and text:find(createdPattern) ~= nil
end

local function record(key, quantity)
  local farm = data()
  local session = farm.current
  if not session or not session.running then
    if not ns.settings.farmAuto then return end
    session = Farm:Start(true)
  end
  local now = Util.Now()
  local here = zone()
  if here ~= session.zone then
    flush(session)
    session.zone = here
  end
  session.items[key] = (session.items[key] or 0) + quantity
  local z = zoneEntry(session, here)
  z.items[key] = (z.items[key] or 0) + quantity
  session.lastLoot = GetTime()
  session.last = now
  ns:Fire("FARM_UPDATED")
end

-- "You receive loot: [Item]x3." -> link, quantity (only our own loot)
function Farm.ParseLoot(text)
  local link = text:match("(|c%x+|Hitem:.-|h.-|h|r)") or text:match("(|Hitem:.-|h.-|h)")
  if not link then return nil end
  local after = text:sub((text:find(link, 1, true) or 0) + #link)
  local quantity = tonumber(after:match("^x(%d+)") or after:match("^%s*x%s*(%d+)")) or 1
  return link, quantity
end

ns:On("CHAT_MSG_LOOT", function(text, playerName, _, _, playerName2, _, _, _, _, _, _, guid)
  if type(text) ~= "string" then return end
  playerGUID = playerGUID or UnitGUID("player")
  local mine
  if guid and guid ~= "" then
    mine = guid == playerGUID
  else
    local me = UnitName("player")
    mine = (playerName2 and playerName2 ~= "" and Ambiguate(playerName2, "short") == me)
      or (playerName and playerName ~= "" and Ambiguate(playerName, "short") == me)
  end
  if not mine or isCreated(text) then return end
  local link, quantity = Farm.ParseLoot(text)
  if not link then return end
  local itemID = Util.ParseLink(link)
  if not itemID then return end
  local key = Util.IsGear(itemID) and Util.KeyFromLink(link, itemID) or itemID
  local farm = data()
  farm.links = farm.links or {}
  if Util.IsVariantKey(key) then farm.links[key] = link end
  record(key, quantity)
end)

-- money: what arrives while a loot window is open
local lootOpen, lootClosedAt = false, 0
local lastMoney

ns:On("LOOT_OPENED", function() lootOpen = true end)
ns:On("LOOT_READY", function() lootOpen = true end)
ns:On("LOOT_CLOSED", function()
  lootOpen = false
  lootClosedAt = GetTime()
end)

ns:On("PLAYER_MONEY", function()
  local money = GetMoney()
  local before = lastMoney
  lastMoney = money
  if not before or money <= before then return end
  if not lootOpen and GetTime() - lootClosedAt > LOOT_MONEY_WINDOW then return end
  local farm = data()
  local session = farm.current
  if not session or not session.running then
    if not ns.settings.farmAuto then return end
    session = Farm:Start(true)
  end
  local gained = money - before
  session.money = session.money + gained
  zoneEntry(session, session.zone or zone()).money = zoneEntry(session, session.zone or zone()).money + gained
  session.lastLoot = GetTime()
  ns:Fire("FARM_UPDATED")
end)

ns:Listen("LOGIN", function()
  lastMoney = GetMoney()
  playerGUID = UnitGUID("player")
  -- a session saved by /reload keeps going; one left running at logout is paused
  local session = data().current
  if session and session.running then
    session.running = false
    if ns.settings.farmAuto and session.auto then Farm:Start(true) end
  end
end)

-- auto-started sessions pause when nothing was looted for a while (the idle
-- stretch is not counted)
C_Timer.NewTicker(30, function()
  if not ns.ready then return end
  local session = data().current
  if not session or not session.running or not session.auto then return end
  local idle = GetTime() - (session.lastLoot or GetTime())
  if idle >= Farm.IDLE_PAUSE then
    flush(session)
    session.active = max(0, session.active - idle)
    local z = session.zones[session.zone]
    if z then z.active = max(0, z.active - idle) end
    session.running = false
    tickStart = nil
    ns:Fire("FARM_UPDATED")
  end
end)

----------------------------------------------------------------------------
-- worth

-- What one unit is worth to the player: the auction price after the cut for
-- tradeable items, the vendor price otherwise or when it pays more.
-- returns value, "ah" | "vendor" | nil
function Farm.Value(key)
  local itemID = Util.ItemIDOfKey(key)
  local _, _, _, _, _, _, _, _, _, _, sellPrice, _, _, bindType = C_Item.GetItemInfo(itemID)
  local vendor = (sellPrice and sellPrice > 0) and sellPrice or nil
  local bound = bindType == 1 -- binds when picked up: never on the auction house
  local ah
  if not bound then
    local rec = DB:Get(key) or DB:Get(itemID)
    local price = rec and (DB:Reference(rec) or ((rec.q or 0) > 0 and rec.mn) or nil)
    if price then ah = floor(price * (1 - DB:Cut())) end
  end
  if ah and (not vendor or ah >= vendor) then return ah, "ah" end
  if vendor then return vendor, "vendor" end
  return nil
end

-- a session's totals: items worth, money, gold per hour, item list
function Farm:Summary(session)
  session = session or data().current
  if not session then return nil end
  local worth, list = 0, {}
  for key, quantity in pairs(session.items) do
    local unit, source = Farm.Value(key)
    local total = unit and unit * quantity or 0
    worth = worth + total
    list[#list + 1] = { key = key, itemID = Util.ItemIDOfKey(key), quantity = quantity, unit = unit, total = total, source = source }
  end
  local active = self:Active(session)
  local total = worth + session.money
  return {
    active = active,
    worth = worth,
    money = session.money,
    total = total,
    perHour = active >= 60 and floor(total / active * 3600) or nil,
    items = list,
  }
end

-- gold per hour by zone over the history and the current session
function Farm:Zones()
  local byZone = {}
  local function add(session)
    for name, z in pairs(session.zones or {}) do
      local entry = byZone[name]
      if not entry then
        entry = { zone = name, active = 0, total = 0 }
        byZone[name] = entry
      end
      local active = z.active
      if session == data().current and session.running and session.zone == name and tickStart then
        active = active + (GetTime() - tickStart)
      end
      entry.active = entry.active + active
      entry.total = entry.total + (z.money or 0)
      for key, quantity in pairs(z.items) do
        local unit = Farm.Value(key)
        if unit then entry.total = entry.total + unit * quantity end
      end
    end
  end
  for _, session in ipairs(data().sessions) do add(session) end
  if data().current then add(data().current) end
  local list = {}
  for _, entry in pairs(byZone) do
    if entry.active >= 300 then
      entry.perHour = floor(entry.total / entry.active * 3600)
      list[#list + 1] = entry
    end
  end
  table.sort(list, function(a, b) return a.perHour > b.perHour end)
  return list
end
