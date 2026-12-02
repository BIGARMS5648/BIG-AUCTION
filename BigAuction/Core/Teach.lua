-- BIG AUCTION - where a recipe is taught.
--
-- The Forever client has no call that says where a recipe comes from. Two
-- sources answer instead:
--   - built-in data of the original world (Data/Recipes.lua): trainers,
--     merchants selling the recipe item, quests and mobs that hand it out;
--   - what the player sees for themselves: the recipes a profession trainer
--     lists and the recipe items a merchant sells. Those confirm the built-in
--     data and cover what Forever changed. Shared by every character of the
--     account:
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

----------------------------------------------------------------------------
-- built-in data of the original world

local CAPITALS = { [1519] = true, [1537] = true, [1657] = true, [1637] = true, [1638] = true, [1497] = true }
local MANY_SPAWNS = 3 -- more spawn points than this: name the zone only

local zoneNames = {}
-- an area's name in the player's language: the client knows them all
local function zoneName(area)
  if not area or area == 0 then return nil end
  local known = zoneNames[area]
  if known ~= nil then return known or nil end
  local name
  if C_Map and C_Map.GetAreaInfo then
    local ok, text = pcall(C_Map.GetAreaInfo, area)
    if ok and type(text) == "string" and text ~= "" then name = text end
  end
  local row = ns.RecipeData and ns.RecipeData.zones[area]
  name = name or (row and ((GetLocale() == "koKR" and row[2]) or row[1])) or nil
  zoneNames[area] = name or false
  return name
end
Teach.ZoneName = zoneName

local function localName(row)
  return (GetLocale() == "koKR" and row[2]) or row[1]
end

local function friendly(faction, mine)
  if not mine or not faction or faction == "" then return true end
  return faction:find(mine == "Horde" and "H" or "A", 1, true) ~= nil
end

local function npcPlace(id)
  local row = ns.RecipeData.npcs[id]
  if not row then return nil end
  local place = { npc = localName(row), zone = zoneName(row[3]), area = row[3], faction = row[6], builtin = true }
  if (row[7] or 1) <= MANY_SPAWNS then place.x, place.y = row[4], row[5] end
  return place
end

local function contains(list, value)
  for _, v in ipairs(list or {}) do
    if v == value then return true end
  end
  return false
end

-- trainers worth walking to first: where the player is, then the capitals
local function byDistance(zone)
  return function(a, b)
    local ah, bh = a.zone ~= nil and a.zone == zone, b.zone ~= nil and b.zone == zone
    if ah ~= bh then return ah end
    local ac, bc = CAPITALS[a.area] or false, CAPITALS[b.area] or false
    if ac ~= bc then return ac end
    if (a.zone or "") ~= (b.zone or "") then return (a.zone or "") < (b.zone or "") end
    return a.npc < b.npc
  end
end

local function currentZone()
  if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
  local mapID = C_Map.GetBestMapForUnit("player")
  local info = mapID and C_Map.GetMapInfo(mapID)
  return info and info.name or nil
end

-- What the built-in data knows about a recipe (by its ID, else by the item it
-- makes). nil when it does not know the recipe: new in Forever, or learned
-- with the profession. Returns {
--   rank, cost (training), items = { recipe item IDs },
--   trainers = { place }, vendors = { place + price, limited },
--   quests = { { title, giver = place } }, drops = { place + chance },
--   dropCount, objects = { place + chance }, rep = { faction, rank } }
function Teach:Lookup(recipeID, output)
  local D = ns.RecipeData
  if not D then return nil end
  local row = recipeID and D.recipes[recipeID]
  if not row and output then
    local other = D.products[output]
    row = other and D.recipes[other]
  end
  if not row then return nil end
  local mine = UnitFactionGroup and UnitFactionGroup("player")
  local info = {
    rank = row[2], cost = row[3], items = row[5] or {},
    trainers = {}, vendors = {}, quests = {}, drops = {}, objects = {}, dropCount = 0,
  }
  for _, npc in ipairs(row[4] and D.groups[row[4]] or {}) do
    local place = npcPlace(npc)
    if place and friendly(place.faction, mine) then info.trainers[#info.trainers + 1] = place end
  end
  for _, itemID in ipairs(info.items) do
    local item = D.items[itemID]
    if item then
      info.rank = info.rank or item[1]
      for _, npc in ipairs(item[3]) do
        local place = npcPlace(npc)
        if place and friendly(place.faction, mine) then
          place.price, place.limited, place.item = item[2], contains(item[4], npc) or nil, itemID
          info.vendors[#info.vendors + 1] = place
        end
      end
      local drops = item[5]
      for i = 1, #drops, 2 do
        local place = npcPlace(drops[i])
        if place then
          place.chance = drops[i + 1]
          info.drops[#info.drops + 1] = place
        end
      end
      info.dropCount = info.dropCount + (item[6] or 0)
      local objects = item[7]
      for i = 1, #objects, 2 do
        local object = D.objects[objects[i]]
        if object then
          local place = { npc = localName(object), zone = zoneName(object[3]), area = object[3], chance = objects[i + 1] }
          if (object[6] or 1) <= MANY_SPAWNS then place.x, place.y = object[4], object[5] end
          info.objects[#info.objects + 1] = place
        end
      end
      for _, questID in ipairs(item[8]) do
        local quest = D.quests[questID]
        if quest then
          info.quests[#info.quests + 1] = { title = localName(quest), giver = quest[3] and npcPlace(quest[3]) or nil }
        end
      end
      if item[9] then info.rep = { faction = item[9], rank = item[10] } end
    end
  end
  local zone = currentZone()
  table.sort(info.trainers, byDistance(zone))
  table.sort(info.vendors, byDistance(zone))
  table.sort(info.drops, function(a, b) return (a.chance or 0) > (b.chance or 0) end)
  return info
end
