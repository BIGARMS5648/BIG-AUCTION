-- BIG AUCTION - where a recipe is taught.
--
-- The Forever client has no call that says where a recipe comes from, so the
-- addon remembers what it sees: the recipes a profession trainer lists and the
-- recipe items a merchant sells, with the NPC's name and where they stand.
-- Shared by every character of the account:
--
--   BigAuctionDB.teach.trainers[recipeName] = { [place] = { npc, zone, x, y, cost, skill, rank, faction, t } }
--   BigAuctionDB.teach.vendors[taughtName]  = { [place] = { npc, zone, x, y, price, item, limited, extended, faction, t } }
--   BigAuctionDB.teach.visited[profession]  = time a trainer listed its recipes in full
local _, ns = ...

local Util = ns.Util
local Teach = {}
ns.Teach = Teach

local MAX_PLACES = 6 -- per recipe: the most recently seen
local floor = math.floor

local function data()
  local d = ns.db.teach
  if type(d) ~= "table" then
    d = {}
    ns.db.teach = d
  end
  for _, key in ipairs({ "trainers", "vendors", "visited" }) do
    if type(d[key]) ~= "table" then d[key] = {} end
  end
  return d
end
Teach.Data = data

-- where the player stands: zone name (with the sub zone) and map coordinates
local function here()
  local zone, x, y
  if C_Map and C_Map.GetBestMapForUnit then
    local mapID = C_Map.GetBestMapForUnit("player")
    local info = mapID and C_Map.GetMapInfo(mapID)
    zone = info and info.name ~= "" and info.name or nil
    if mapID and C_Map.GetPlayerMapPosition then
      local ok, position = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
      if ok and position and position.GetXY then
        local px, py = position:GetXY()
        if px and py and (px > 0 or py > 0) then
          x, y = floor(px * 1000 + 0.5) / 10, floor(py * 1000 + 0.5) / 10
        end
      end
    end
  end
  zone = zone or (GetZoneText and GetZoneText()) or nil
  local sub = GetSubZoneText and GetSubZoneText()
  if zone and sub and sub ~= "" and sub ~= zone then zone = zone .. " - " .. sub end
  return zone, x, y
end

-- one more place for a recipe, keeping the list short
local function put(list, name, key, entry)
  local places = list[name]
  if type(places) ~= "table" then
    places = {}
    list[name] = places
  end
  local old = places[key]
  local changed = not old
  if old then
    for field, value in pairs(entry) do
      if field ~= "t" and old[field] ~= value then changed = true end
    end
  end
  places[key] = entry
  local count, oldest, oldestKey = 0, nil, nil
  for placeKey, place in pairs(places) do
    count = count + 1
    if not oldest or (place.t or 0) < oldest then oldest, oldestKey = place.t or 0, placeKey end
  end
  if count > MAX_PLACES then places[oldestKey] = nil end
  return changed
end

local function npcFaction()
  local faction = UnitFactionGroup and UnitFactionGroup("npc")
  if faction == "Alliance" or faction == "Horde" then return faction end
  return nil -- neutral: anyone may use them
end

----------------------------------------------------------------------------
-- trainers

local function isTradeskillTrainer()
  if C_Trainer and C_Trainer.GetTrainerType and Enum.TrainerType then
    local ok, kind = pcall(C_Trainer.GetTrainerType)
    if ok and kind == Enum.TrainerType.Tradeskills then return true end
  end
  return IsTradeskillTrainer and IsTradeskillTrainer() and true or false
end

-- Read the open trainer. Returns how many recipes it lists.
function Teach:RecordTrainer()
  if not (GetNumTrainerServices and GetTrainerServiceInfo) then return 0 end
  local npc = UnitName("npc")
  if not npc or npc == "" then return 0 end
  local step = GetTrainerServiceStepIndex and GetTrainerServiceStepIndex()
  local services, professions = {}, {}
  for index = 1, GetNumTrainerServices() do
    local name, serviceType = GetTrainerServiceInfo(index)
    if index ~= step and type(name) == "string" and name ~= "" and serviceType ~= "header" then
      local cost = GetTrainerServiceCost and GetTrainerServiceCost(index)
      local skill, rank
      if GetTrainerServiceSkillReq then skill, rank = GetTrainerServiceSkillReq(index) end
      if skill and skill ~= "" then professions[skill] = true else skill = nil end
      services[#services + 1] = {
        name = name, cost = (cost and cost > 0) and cost or nil, skill = skill, rank = (rank and rank > 0) and rank or nil,
      }
    end
  end
  -- a profession trainer, by its kind, or by recipes that ask for a skill
  -- rank (class spells ask for a level)
  if #services == 0 or not (isTradeskillTrainer() or next(professions)) then return 0 end

  local zone, x, y = here()
  local key = npc .. "@" .. (zone or "?")
  local faction, now = npcFaction(), Util.Now()
  local trainers = data().trainers
  local count, changed = 0, false
  for _, service in ipairs(services) do
    if put(trainers, service.name, key, {
      npc = npc, zone = zone, x = x, y = y, faction = faction, t = now,
      cost = service.cost, skill = service.skill, rank = service.rank,
    }) then changed = true end
    count = count + 1
  end
  -- a list that shows what the player cannot learn yet holds every recipe the
  -- trainer teaches: what it lacks comes from somewhere else
  local full = not GetTrainerServiceTypeFilter
    or (GetTrainerServiceTypeFilter("available") and GetTrainerServiceTypeFilter("unavailable"))
  if full then
    local visited = data().visited
    for profession in pairs(professions) do visited[profession] = now end
  end
  if changed then ns:Fire("TEACH_UPDATED") end
  return count
end

local recordTrainerSoon = Util.Debouncer(0.5, function() Teach:RecordTrainer() end)
ns:On("TRAINER_SHOW", recordTrainerSoon)
ns:On("TRAINER_UPDATE", recordTrainerSoon)

----------------------------------------------------------------------------
-- merchants selling recipe items

-- Read the open merchant. Returns how many recipe items it sells and whether
-- some names were not loaded yet.
function Teach:RecordMerchant()
  if not (GetMerchantNumItems and GetMerchantItemID and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return 0 end
  local npc = UnitName("npc")
  if not npc or npc == "" then return 0 end
  local zone, x, y, key
  local faction, now = npcFaction(), Util.Now()
  local vendors = data().vendors
  local count, changed, missing = 0, false, false
  for index = 1, GetMerchantNumItems() do
    local itemID = GetMerchantItemID(index)
    if itemID and ns.Craft.IsRecipeItem(itemID) then
      local info = C_MerchantFrame.GetItemInfo(index)
      local taught = info and ns.Craft.TaughtName(info.name)
      if taught then
        if not zone then
          zone, x, y = here()
          key = npc .. "@" .. (zone or "?")
        end
        ns.Craft.NoteRecipeItem(itemID, info.name)
        if put(vendors, taught, key, {
          npc = npc, zone = zone, x = x, y = y, faction = faction, t = now, item = itemID,
          price = (info.price and info.price > 0) and info.price or nil,
          limited = (info.numAvailable and info.numAvailable >= 0) or nil,
          extended = info.hasExtendedCost or nil,
        }) then changed = true end
        count = count + 1
      elseif info and not info.name then
        missing = true
      end
    end
  end
  if changed then ns:Fire("TEACH_UPDATED") end
  return count, missing
end

ns:On("MERCHANT_SHOW", function()
  local _, missing = Teach:RecordMerchant()
  -- names still loading: one more look once they are in
  if missing then
    C_Timer.After(1.5, function()
      if MerchantFrame and MerchantFrame:IsShown() then Teach:RecordMerchant() end
    end)
  end
end)

----------------------------------------------------------------------------
-- looking up

local function sorted(places, mine)
  local out = {}
  for _, place in pairs(places or {}) do
    -- a trainer of the other faction teaches nobody here
    if not place.faction or not mine or place.faction == mine then out[#out + 1] = place end
  end
  table.sort(out, function(a, b)
    if (a.t or 0) ~= (b.t or 0) then return (a.t or 0) > (b.t or 0) end
    return a.npc < b.npc
  end)
  return out
end

-- Where a recipe is taught. names: the recipe's own name and its product's
-- name (either may be nil). Returns { trainers = {...}, vendors = {...},
-- notAtTrainers = true when a trainer of the profession did not list it }.
function Teach:Where(names, profession)
  local d = data()
  local mine = UnitFactionGroup and UnitFactionGroup("player")
  local result = { trainers = {}, vendors = {} }
  local seenTrainer, seenVendor = {}, {}
  for _, name in ipairs(names) do
    if name and not seenTrainer[name] then
      seenTrainer[name] = true
      for _, place in ipairs(sorted(d.trainers[name], mine)) do result.trainers[#result.trainers + 1] = place end
    end
    if name and not seenVendor[name] then
      seenVendor[name] = true
      for _, place in ipairs(sorted(d.vendors[name], mine)) do result.vendors[#result.vendors + 1] = place end
    end
  end
  if #result.trainers == 0 and profession and d.visited[profession] then result.notAtTrainers = true end
  return result
end

-- "Stormwind City - Trade District (54.2, 67.1)"
function Teach.PlaceText(place)
  local text = place.zone or "?"
  if place.x and place.y then text = ("%s (%.1f, %.1f)"):format(text, place.x, place.y) end
  return text
end

