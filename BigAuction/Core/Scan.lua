-- BIG AUCTION - scanning the auction house.
--
--   full scan   C_AuctionHouse.ReplicateItems(): every auction of the house in
--               one go. The server allows one per 15 minutes per game session.
--               Gives the price distribution of every item: market values and
--               exact deals.
--
--   quick scan  an empty browse search paged to the end: the lowest price and
--               the listed quantity of every item, in a few seconds and as
--               often as wanted. Finds whatever dropped below its known price
--               since the last full scan.
--
-- A full scan misses part of the stackable items' auctions, so it is always
-- followed by a quick scan.
local _, ns = ...

local L = ns.L
local Util, Stats, DB, Deals, AH, Velocity = ns.Util, ns.Stats, ns.DB, ns.Deals, ns.AH, ns.Velocity

local Scan = {
  state = nil, -- nil | "full-wait" | "full-read" | "full-work" | "quick" | "quick-work"
  progress = 0,
  count = 0,
}
ns.Scan = Scan

local floor = math.floor
local sort = table.sort
local GetTime = GetTime

local FULL_COOLDOWN = 15 * 60
local FULL_TIMEOUT = 45 -- seconds to wait for the scan data
local LINK_RETRIES = 4

-- The server-side limit lasts as long as the game client runs: it survives a
-- /reload and a character switch, not a restart. A console variable
-- registered by the addon lives exactly that long.
local STAMP_CVAR = "bigAuctionLastFullScan"

local function readStamp()
  if C_CVar and C_CVar.GetCVar then
    local ok, value = pcall(C_CVar.GetCVar, STAMP_CVAR)
    if ok and value then return tonumber(value) or 0 end
  end
  return Scan.sessionStamp or 0
end

local function writeStamp(value)
  Scan.sessionStamp = value
  if C_CVar and C_CVar.SetCVar then pcall(C_CVar.SetCVar, STAMP_CVAR, tostring(value)) end
end

ns:Listen("LOGIN", function()
  if C_CVar and C_CVar.RegisterCVar then
    local ok, existing = pcall(C_CVar.GetCVar, STAMP_CVAR)
    if not ok or existing == nil then pcall(C_CVar.RegisterCVar, STAMP_CVAR, "0") end
  end
end)

-- seconds until the next full scan is allowed
function Scan:FullCooldown()
  local left = FULL_COOLDOWN - (GetServerTime() - readStamp())
  if left < 0 then left = 0 end
  return left
end

function Scan:IsRunning()
  return self.state ~= nil
end

local function setState(state, progress)
  Scan.state = state
  Scan.progress = progress or 0
  ns:Fire("SCAN_STATE")
end

local lastProgressFire = 0
local function setProgress(progress, count)
  Scan.progress = progress
  if count then Scan.count = count end
  local now = GetTime()
  if now - lastProgressFire > 0.1 then
    lastProgressFire = now
    ns:Fire("SCAN_STATE")
  end
end

----------------------------------------------------------------------------
-- full scan

local function fail(reason, previousStamp)
  if previousStamp then writeStamp(previousStamp) end
  setState(nil)
  ns:Print(reason)
  ns:Fire("SCAN_DONE", "full", false)
end

-- Read every auction of the replicate list into price buckets per price key.
local function readReplicate()
  local total = C_AuctionHouse.GetNumReplicateItems()
  local byKey = {}
  local missing = {}
  local auctions = 0

  local function add(key, itemID, unit, count, link, band)
    local entry = byKey[key]
    if not entry then
      entry = { itemID = itemID, q = {}, n = 0, link = link, sig = {} }
      byKey[key] = entry
    end
    entry.q[unit] = (entry.q[unit] or 0) + count
    entry.n = entry.n + 1
    Velocity.Add(entry.sig, unit, count, band)
    auctions = auctions + 1
  end

  for index = 0, total - 1 do
    local name, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(index)
    if itemID and name and ns.Craft.IsRecipeItem(itemID) then ns.Craft.NoteRecipeItem(itemID, name) end
    -- the owner is only filled in for our own auctions: not for sale to us
    if itemID and buyout and buyout > 0 and (owner == nil or owner == "") then
      count = (count and count > 0) and count or 1
      local unit = floor(buyout / count)
      if unit > 0 then
        -- the time-left band tells expiring auctions from sold ones (Velocity.lua)
        local band = C_AuctionHouse.GetReplicateItemTimeLeft(index)
        if Util.IsGear(itemID) then
          -- random suffix gear is priced per suffix: the link tells them apart
          local link = C_AuctionHouse.GetReplicateItemLink(index)
          if link then
            local key = Util.KeyFromLink(link, itemID)
            add(key, itemID, unit, count, Util.IsVariantKey(key) and link or nil, band)
          else
            missing[#missing + 1] = { index, itemID, unit, count, band }
          end
        else
          add(itemID, itemID, unit, count, nil, band)
        end
      end
    end
    if index % 100 == 0 then
      setProgress(0.55 * index / total, index)
      Util.Breathe()
    end
  end

  -- links of items the client had not cached yet arrive a moment later
  for _ = 1, LINK_RETRIES do
    if #missing == 0 or not AH.open then break end
    Util.Sleep(1)
    local still = {}
    for i = 1, #missing do
      local m = missing[i]
      local link = AH.open and C_AuctionHouse.GetReplicateItemLink(m[1])
      if link then
        local key = Util.KeyFromLink(link, m[2])
        add(key, m[2], m[3], m[4], Util.IsVariantKey(key) and link or nil, m[5])
      else
        still[#still + 1] = m
      end
      if i % 100 == 0 then Util.Breathe() end
    end
    missing = still
  end

  return byKey, auctions, total
end

local function numeric(a, b)
  return a < b
end

-- Turn the buckets into price levels, record them and look for deals.
local function processFull(byKey, house, time)
  local snapshot = {}
  local keys = {}
  for key in pairs(byKey) do keys[#keys + 1] = key end
  local keyCount = #keys
  local keep = Deals.SNAPSHOT_LEVELS

  for k = 1, keyCount do
    local key = keys[k]
    local entry = byKey[key]
    local prices = {}
    for price in pairs(entry.q) do prices[#prices + 1] = price end
    sort(prices, numeric)
    local levels, total = {}, 0
    for i = 1, #prices do
      local quantity = entry.q[prices[i]]
      levels[i] = { p = prices[i], q = quantity }
      total = total + quantity
    end
    DB:Observe(house, key, {
      ts = time,
      mv = Stats.MarketValue(levels),
      mn = levels[1].p,
      q = total,
      n = entry.n,
    })
    ns.Watch:Check(key, entry.itemID, levels[1].p, total)
    for i = #levels, keep + 1, -1 do levels[i] = nil end
    snapshot[key] = { itemID = entry.itemID, total = total, levels = levels, link = entry.link }
    if k % 20 == 0 then
      setProgress(0.55 + 0.25 * k / keyCount)
      Util.Breathe()
    end
  end

  -- whatever was not in this scan is not listed any more
  for _, rec in pairs(house.items) do
    if rec.t ~= time then rec.q, rec.n = 0, 0 end
  end
  house.lastFull = time

  -- sales since the previous full scan, before the deals are judged
  local sigs = {}
  for k = 1, keyCount do sigs[keys[k]] = byKey[keys[k]].sig end
  Velocity:Update(house, sigs, time)

  Deals.list, Deals.byId, Deals.waitingVendor = {}, {}, {}
  Deals.snapshot, Deals.snapshotTime = snapshot, time
  for k = 1, keyCount do
    local key = keys[k]
    Deals:Collect(key, snapshot[key], time)
    if k % 20 == 0 then
      setProgress(0.8 + 0.2 * k / keyCount)
      Util.Breathe()
    end
  end
  return keyCount
end

local function runFull(previousStamp)
  local started = GetTime()
  local items, auctions = 0, 0
  local problem
  Util.Run(function()
    local house = DB:House(AH.faction, true)
    local time = Util.Now()
    local byKey
    byKey, auctions = readReplicate()
    if not AH.open then
      -- closed while reading: the list is incomplete, recording it would
      -- mark everything else as sold out
      problem = "closed"
      return
    end
    if auctions == 0 then
      problem = "empty"
      return
    end
    setState("full-work", 0.55)
    items = processFull(byKey, house, time)
  end, function()
    if problem == "empty" then
      fail(L.MSG_FULL_EMPTY, previousStamp)
      return
    elseif problem then
      fail(L.MSG_SCAN_FAILED)
      return
    end
    setState(nil)
    ns:Print(L.MSG_FULL_DONE, Util.Comma(auctions), Util.Comma(items), GetTime() - started)
    Util.PlaySound("AUCTION_WINDOW_CLOSE")
    ns:Fire("DEALS_UPDATED")
    ns:Fire("SCAN_DONE", "full", true)
    -- the full scan misses part of the stackable items: complete it
    if AH.open then Scan:StartQuick(true) end
  end, function()
    fail(L.MSG_SCAN_FAILED)
  end)
end

function Scan:StartFull(force)
  if not AH.open then
    ns:Print(L.MSG_NEED_AH)
    return false
  end
  if self.state then
    ns:Print(L.MSG_SCAN_BUSY)
    return false
  end
  local left = self:FullCooldown()
  if left > 0 and not force then
    ns:Print(L.MSG_FULL_COOLDOWN, Util.Clock(left))
    return false
  end
  local previous = readStamp()
  writeStamp(GetServerTime())
  AH:CancelAll("scan")
  self.count = 0
  self.fullRequest = (self.fullRequest or 0) + 1
  local request = self.fullRequest
  self.previousStamp = previous
  setState("full-wait")
  C_AuctionHouse.ReplicateItems()
  C_Timer.After(FULL_TIMEOUT, function()
    if Scan.state == "full-wait" and Scan.fullRequest == request then
      -- no data: the server refused (15 minute limit), the stamp was wrong
      fail(L.MSG_FULL_REFUSED, nil)
    end
  end)
  return true
end

ns:On("REPLICATE_ITEM_LIST_UPDATE", function()
  if Scan.state ~= "full-wait" then return end
  setState("full-read")
  runFull(Scan.previousStamp)
end)

----------------------------------------------------------------------------
-- quick scan

local function processQuick(results, house, time)
  local itemKeys, keysByItem = {}, {}
  local count = #results
  for i = 1, count do
    local row = results[i]
    local itemKey = row.itemKey
    local itemID = itemKey and itemKey.itemID
    if itemID then
      local list = keysByItem[itemID]
      if not list then
        list = {}
        keysByItem[itemID] = list
      end
      list[#list + 1] = itemKey
      -- suffix variants are tracked by the full scan (their price key comes
      -- from the item link, which a browse row does not have)
      if (itemKey.itemSuffix or 0) == 0 and (itemKey.battlePetSpeciesID or 0) == 0 then
        itemKeys[itemID] = itemKey
        -- recipe items: the auction house knows their names (crafting page)
        if ns.Craft.IsRecipeItem(itemID) then
          local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
          if info then ns.Craft.NoteRecipeItem(itemID, info.itemName) end
        end
        local minPrice = row.minPrice
        if minPrice and minPrice > 0 then
          DB:Observe(house, itemID, {
            ts = time,
            mn = minPrice,
            q = row.totalQuantity,
            il = itemKey.itemLevel,
          })
          -- our own auction may be the cheapest one: nothing to buy there
          if not row.containsOwnerItem then
            Deals:CollectQuick(itemID, itemID, minPrice, row.totalQuantity or 0, time)
            ns.Watch:Check(itemID, itemID, minPrice, row.totalQuantity)
          end
          ns.Mine:CheckBrowse(itemID, minPrice)
        end
      end
    end
    if i % 50 == 0 then
      setProgress(0.7 + 0.3 * i / count)
      Util.Breathe()
    end
  end
  Deals.itemKeys, Deals.keysByItem = itemKeys, keysByItem
  house.lastQuick = time
  ns.Mine:AfterBrowse()
end

function Scan:StartQuick(chained)
  if not AH.open then
    if not chained then ns:Print(L.MSG_NEED_AH) end
    return false
  end
  if self.state then
    if not chained then ns:Print(L.MSG_SCAN_BUSY) end
    return false
  end
  self.count = 0
  self.lastQuickAt = GetTime()
  setState("quick")
  local started = GetTime()
  AH:CancelTag("verify")
  AH:Browse("", function(results, err)
    if Scan.state ~= "quick" then return end
    if not results then
      setState(nil)
      if err ~= "closed" and err ~= "scan" then ns:Print(L.MSG_QUICK_FAILED) end
      ns:Fire("SCAN_DONE", "quick", false)
      return
    end
    setState("quick-work", 0.7)
    local house = DB:House(AH.faction, true)
    local time = Util.Now()
    Util.Run(function()
      processQuick(results, house, time)
    end, function()
      setState(nil)
      if not chained then ns:Print(L.MSG_QUICK_DONE, Util.Comma(#results), GetTime() - started) end
      ns:Fire("DEALS_UPDATED")
      ns:Fire("SCAN_DONE", "quick", true)
    end, function()
      setState(nil)
      ns:Print(L.MSG_SCAN_FAILED)
      ns:Fire("SCAN_DONE", "quick", false)
    end)
  end, function(count)
    -- the total is unknown while paging: creep towards the processing phase
    setProgress(0.7 * (1 - 1 / (1 + count / 1500)), count)
  end, "scan", true)
  return true
end

----------------------------------------------------------------------------
-- automation

ns:Listen("AH_OPENED", function()
  local settings = ns.settings
  C_Timer.After(0.6, function()
    if not AH.open or Scan.state then return end
    -- holding Shift while opening the auction house skips the automatic scan
    if IsShiftKeyDown() then return end
    if settings.autoFullScan and Scan:FullCooldown() == 0 then
      Scan:StartFull()
    elseif settings.autoQuickScan then
      Scan:StartQuick(true)
    end
  end)
  if Scan.ticker then Scan.ticker:Cancel() end
  Scan.ticker = C_Timer.NewTicker(1, function()
    if not AH.open then return end
    ns:Fire("SCAN_TICK")
    local interval = ns.settings.liveInterval
    if interval and interval > 0 and not Scan.state and not AH:IsBusy() and not (ns.Buy and ns.Buy:IsBusy()) then
      -- while watching, a full scan every 15 minutes also measures how fast things sell
      if ns.settings.autoFullScan and Scan:FullCooldown() == 0 then
        Scan:StartFull()
      elseif GetTime() - (Scan.lastQuickAt or 0) >= interval then
        Scan:StartQuick(true)
      end
    end
  end)
end)

ns:Listen("AH_CLOSED", function()
  if Scan.ticker then
    Scan.ticker:Cancel()
    Scan.ticker = nil
  end
  if Scan.state == "full-wait" then
    -- the request went out: the 15 minutes run even though we never saw data
    setState(nil)
    ns:Fire("SCAN_DONE", "full", false)
  elseif Scan.state == "quick" then
    setState(nil)
    ns:Fire("SCAN_DONE", "quick", false)
  end
  -- "full-read" / "*-work" jobs finish on their own with the data they hold
end)
