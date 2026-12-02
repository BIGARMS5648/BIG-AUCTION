-- BIG AUCTION - crafting profit: what a recipe's reagents cost against what
-- its product sells for.
--
-- Recipes are read while a profession window is open and kept per character,
-- so the numbers can be worked out any time with the latest prices:
--
--   BigAuctionDB.craft[character] = { [profession] = { t, recipes = { [recipeID] = "out:min:max:r1*q1,r2*q2" },
--                                       names = { [recipeID] = recipe name, for recipes not learned yet } } }
--   BigAuctionDB.vendorBuy[itemID] = unit price a merchant sells it for (seen at merchants)
local _, ns = ...

local Util, DB = ns.Util, ns.DB
local Craft = {}
ns.Craft = Craft

local floor, min = math.floor, math.min

local function character()
  local name, realm = UnitFullName("player")
  if not name then name = UnitName("player") end
  return (name or "?") .. "-" .. (realm or GetNormalizedRealmName() or "")
end
Craft.Character = character

----------------------------------------------------------------------------
-- recording recipes

-- "out:min:max:r1*q1,r2*q2" plus "|u" for a recipe not learned yet
function Craft.Encode(output, quantityMin, quantityMax, reagents, unlearned)
  local parts = {}
  for _, r in ipairs(reagents) do parts[#parts + 1] = r.itemID .. "*" .. r.quantity end
  local text = ("%d:%d:%d:%s"):format(output, quantityMin, quantityMax, table.concat(parts, ","))
  if unlearned then text = text .. "|u" end
  return text
end

function Craft.Decode(text)
  local body, flags = text:match("^([^|]*)|?(.*)$")
  local output, qmin, qmax, rest = body:match("^(%d+):(%d+):(%d+):(.*)$")
  if not output then return nil end
  local reagents = {}
  for itemID, quantity in rest:gmatch("(%d+)%*(%d+)") do
    reagents[#reagents + 1] = { itemID = tonumber(itemID), quantity = tonumber(quantity) }
  end
  return {
    output = tonumber(output), min = tonumber(qmin), max = tonumber(qmax), reagents = reagents,
    learned = not (flags and flags:find("u", 1, true)),
  }
end

local function recipeIDs()
  local ui = C_TradeSkillUI
  -- GetAllRecipeIDs is documented on newer clients; the Forever profession
  -- window itself lists GetFilteredRecipeIDs
  if ui.GetAllRecipeIDs then return ui.GetAllRecipeIDs() end
  if ui.GetFilteredRecipeIDs then return ui.GetFilteredRecipeIDs() end
  return {}
end

-- The Forever profession window hides recipes not learned yet: it switches
-- the "show unlearned" filter off every time it builds its list. To read them
-- the filter is switched on for the moment of reading and put back at once.
-- That makes the window rebuild its list, and list updates keep arriving for
-- a while: the filter is touched once per opened window, never again on the
-- updates that follow, or reading and rebuilding would chase each other.
local unlearnedReadFor -- profession whose unlearned recipes were read in this window

local function allRecipeIDs(profession)
  local ui = C_TradeSkillUI
  local ids, seen = {}, {}
  local function add(list)
    for _, id in ipairs(list or {}) do
      if not seen[id] then
        seen[id] = true
        ids[#ids + 1] = id
      end
    end
  end
  add(recipeIDs())
  if ns.settings.craftUnlearned and unlearnedReadFor ~= profession and ui.GetShowUnlearned and ui.SetShowUnlearned
    and not ui.GetShowUnlearned() then
    unlearnedReadFor = profession
    Craft.toggling = true
    ui.SetShowUnlearned(true)
    local ok, more = pcall(recipeIDs)
    ui.SetShowUnlearned(false)
    C_Timer.After(1, function() Craft.toggling = false end)
    if ok then add(more) end
  end
  return ids
end

local function sourceText(recipeID)
  local ui = C_TradeSkillUI
  if not ui.GetRecipeSourceText then return nil end
  local ok, text = pcall(ui.GetRecipeSourceText, recipeID)
  if not ok or type(text) ~= "string" or text == "" then return nil end
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|n", " "):gsub("\n", " ")
  return text:sub(1, 160)
end

-- Read the open profession. Returns the profession name and recipes recorded.
function Craft:Record()
  local ui = C_TradeSkillUI
  if not ui or not ui.GetBaseProfessionInfo then return nil end
  if ui.IsNPCCrafting and ui.IsNPCCrafting() then return nil end
  if ui.IsTradeSkillLinked and ui.IsTradeSkillLinked() then return nil end
  if ui.IsTradeSkillGuild and ui.IsTradeSkillGuild() then return nil end
  local info = ui.GetBaseProfessionInfo()
  local profession = info and info.professionName
  if not profession or profession == "" then return nil end

  local recipes, sources, names, count = {}, {}, {}, 0
  for _, recipeID in ipairs(allRecipeIDs(profession)) do
    local recipe = ui.GetRecipeInfo(recipeID)
    if recipe then
      local ok, schematic = pcall(ui.GetRecipeSchematic, recipeID, false)
      local output = ok and schematic and schematic.outputItemID
      if not output then
        local data = ui.GetRecipeOutputItemData and ui.GetRecipeOutputItemData(recipeID)
        output = data and data.itemID
      end
      if output and schematic then
        local reagents = {}
        for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
          local first = slot.reagents and slot.reagents[1]
          if slot.required and first and first.itemID and (slot.quantityRequired or 0) > 0 then
            reagents[#reagents + 1] = { itemID = first.itemID, quantity = slot.quantityRequired }
          end
        end
        if #reagents > 0 then
          local qmin = math.max(1, schematic.quantityMin or 1)
          local qmax = math.max(qmin, schematic.quantityMax or qmin)
          recipes[recipeID] = Craft.Encode(output, qmin, qmax, reagents, not recipe.learned)
          if not recipe.learned then
            sources[recipeID] = sourceText(recipeID)
            -- trainers and recipe items go by the recipe's name
            names[recipeID] = type(recipe.name) == "string" and recipe.name ~= "" and recipe.name or nil
          end
          count = count + 1
        end
      end
    end
  end
  if count == 0 then return profession, 0 end

  ns.db.craft = type(ns.db.craft) == "table" and ns.db.craft or {}
  local mine = ns.db.craft[character()] or {}
  ns.db.craft[character()] = mine
  -- the window lists what its filters let through: add to what was recorded
  -- before instead of replacing it
  local saved = mine[profession] or { recipes = {} }
  saved.sources = saved.sources or {}
  saved.names = saved.names or {}
  local changed = mine[profession] == nil
  for recipeID, text in pairs(recipes) do
    if saved.recipes[recipeID] ~= text or saved.sources[recipeID] ~= sources[recipeID]
      or saved.names[recipeID] ~= names[recipeID] then
      changed = true
    end
    saved.recipes[recipeID] = text
    saved.sources[recipeID] = sources[recipeID]
    saved.names[recipeID] = names[recipeID]
  end
  saved.t = Util.Now()
  mine[profession] = saved
  -- pages redraw only when there is something new to show
  if changed then ns:Fire("CRAFT_UPDATED") end
  return profession, count
end

local recordSoon = Util.Debouncer(1, function()
  if not Craft.toggling then Craft:Record() end
end)
ns:On("TRADE_SKILL_SHOW", function()
  unlearnedReadFor = nil
  recordSoon()
end)
ns:On("TRADE_SKILL_CLOSE", function() unlearnedReadFor = nil end)
ns:On("TRADE_SKILL_LIST_UPDATE", recordSoon)

----------------------------------------------------------------------------
-- merchants: what reagents cost to buy

ns:On("MERCHANT_SHOW", function()
  if not (GetMerchantNumItems and GetMerchantItemID and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return end
  ns.db.vendorBuy = type(ns.db.vendorBuy) == "table" and ns.db.vendorBuy or {}
  for index = 1, GetMerchantNumItems() do
    local info = C_MerchantFrame.GetItemInfo(index)
    local itemID = GetMerchantItemID(index)
    -- only plain gold prices and unlimited stock
    if info and itemID and info.price and info.price > 0 and not info.hasExtendedCost and info.numAvailable == -1 then
      local stack = (info.stackCount and info.stackCount > 0) and info.stackCount or 1
      ns.db.vendorBuy[itemID] = floor(info.price / stack + 0.5)
    end
  end
end)

----------------------------------------------------------------------------
-- profit

-- What one unit of a reagent costs: the cheapest of the auction house (lowest
-- listing, else reference) and a merchant. nil when unknown.
function Craft.ReagentCost(itemID)
  local rec = DB:Get(itemID)
  local ah
  if rec then
    if rec.mn and (rec.q or 0) > 0 then ah = rec.mn else ah = DB:Reference(rec) end
  end
  local vendor = ns.db.vendorBuy and ns.db.vendorBuy[itemID]
  if ah and vendor then return min(ah, vendor), vendor < ah and "vendor" or "ah" end
  if vendor then return vendor, "vendor" end
  if ah then return ah, "ah" end
  return nil
end

-- What the product sells for: the reference price, else the lowest listing.
function Craft.ProductPrice(itemID)
  local rec = DB:Get(itemID)
  if not rec then return nil end
  return DB:Reference(rec) or ((rec.q or 0) > 0 and rec.mn) or nil
end

-- One recipe worked out. returns {
--   output, quantity (average made), cost, missing (reagents without a price),
--   price (per product), revenue (after the cut), profit, roi, perDay }
function Craft.Evaluate(recipe, cut)
  local cost, missing = 0, 0
  for _, r in ipairs(recipe.reagents) do
    local unit = Craft.ReagentCost(r.itemID)
    if unit then cost = cost + unit * r.quantity else missing = missing + 1 end
  end
  local quantity = (recipe.min + recipe.max) / 2
  local price = Craft.ProductPrice(recipe.output)
  local result = { output = recipe.output, quantity = quantity, cost = cost, missing = missing, price = price }
  if price then
    result.revenue = floor(price * (1 - cut) * quantity)
    if missing == 0 then
      result.profit = result.revenue - cost
      result.roi = cost > 0 and (result.profit / cost * 100) or nil
    end
  end
  result.perDay = ns.Velocity.PerDay(DB:Get(recipe.output))
  return result
end

-- professions recorded for a character (default: the current one)
function Craft:Professions(who)
  local all = ns.db.craft
  local mine = type(all) == "table" and all[who or character()]
  local names = {}
  if mine then
    for name in pairs(mine) do names[#names + 1] = name end
    table.sort(names)
  end
  return names
end

----------------------------------------------------------------------------
-- recipe items on the auction house ("Recipe: Healing Potion")

local RECIPE_CLASS = (Enum.ItemClass and Enum.ItemClass.Recipe) or 9
local recipeIndex, recipeIndexHouse, recipeIndexDirty

-- product name taught by a recipe item: "Recipe: Healing Potion" -> "Healing Potion"
function Craft.TaughtName(recipeItemName)
  if type(recipeItemName) ~= "string" then return nil end
  return recipeItemName:match("^[^:]+:%s*(.+)$") or recipeItemName:match("^.-%s%-%s(.+)$")
end

-- Names of recipe items, as the auction house reported them during scans
-- (BigAuctionDB.recipeNames[itemID]). Asking the client for every recipe
-- item's name while drawing a page made it load them over and over.
function Craft.NoteRecipeItem(itemID, name)
  if type(name) ~= "string" or name == "" then return end
  ns.db.recipeNames = type(ns.db.recipeNames) == "table" and ns.db.recipeNames or {}
  if ns.db.recipeNames[itemID] ~= name then
    ns.db.recipeNames[itemID] = name
    recipeIndexDirty = true
  end
end

function Craft.IsRecipeItem(itemID)
  return Util.ItemClass(itemID) == RECIPE_CLASS
end

-- product name -> { key, price } of the recipe items seen at the house
function Craft.RecipeItems()
  local house = DB:Current()
  if recipeIndex and recipeIndexHouse == house and not recipeIndexDirty then return recipeIndex end
  recipeIndex, recipeIndexHouse, recipeIndexDirty = {}, house, false
  local names = ns.db.recipeNames
  if not house or type(names) ~= "table" then return recipeIndex end
  for itemID, name in pairs(names) do
    local rec = house.items[itemID]
    local taught = Craft.TaughtName(name)
    local price = rec and (((rec.q or 0) > 0 and rec.mn) or DB:Reference(rec))
    if taught and price then
      local known = recipeIndex[taught]
      if not known or price < known.price then
        recipeIndex[taught] = { key = itemID, itemID = itemID, price = price, listed = (rec.q or 0) > 0 }
      end
    end
  end
  return recipeIndex
end

-- the cheapest of these recipe items at the house: { itemID, price, listed }
function Craft.RecipeItemPrice(itemIDs)
  local best
  for _, itemID in ipairs(itemIDs or {}) do
    local rec = DB:Get(itemID)
    local price = rec and (((rec.q or 0) > 0 and rec.mn) or DB:Reference(rec))
    if price and (not best or price < best.price) then
      best = { key = itemID, itemID = itemID, price = price, listed = (rec.q or 0) > 0 }
    end
  end
  return best
end

ns:Listen("SCAN_DONE", function() recipeIndexDirty = true end)
ns:Listen("DB_WIPED", function() recipeIndexDirty = true end)

-- every recipe of a profession, worked out with the current prices
-- which: "learned" (default) | "unlearned" | "all"
function Craft:List(profession, who, which)
  local all = ns.db.craft
  local mine = type(all) == "table" and all[who or character()]
  local data = mine and mine[profession]
  local out = {}
  if not data then return out end
  which = which or "learned"
  local cut = DB:Cut()
  local recipeItems
  for recipeID, text in pairs(data.recipes) do
    local recipe = Craft.Decode(text)
    if recipe and (which == "all" or (which == "learned") == recipe.learned) then
      local result = Craft.Evaluate(recipe, cut)
      result.recipeID = recipeID
      result.reagents = recipe.reagents
      result.learned = recipe.learned
      if not recipe.learned then
        result.source = data.sources and data.sources[recipeID]
        result.name = data.names and data.names[recipeID]
        recipeItems = recipeItems or Craft.RecipeItems()
        local product = Util.ItemInfo(recipe.output)
        result.productName = product
        result.where = ns.Teach:Where({ result.name, product }, profession)
        result.data = ns.Teach:Lookup(recipeID, recipe.output)
        -- the recipe item at the auction house: by its ID when the built-in
        -- data names it, else by name
        local item = Craft.RecipeItemPrice(result.data and result.data.items)
          or (result.name and recipeItems[result.name]) or (product and recipeItems[product])
        if item then
          result.recipeItem, result.recipePrice, result.recipeListed = item.itemID, item.price, item.listed
          if result.profit and result.profit > 0 then
            result.payback = math.ceil(item.price / result.profit)
          end
        end
      end
      out[#out + 1] = result
    end
  end
  return out, data.t
end

-- how many recipes were recorded, learned and not
function Craft:Counts(profession, who)
  local all = ns.db.craft
  local mine = type(all) == "table" and all[who or character()]
  local data = mine and mine[profession]
  local learned, unlearned = 0, 0
  if data then
    for _, text in pairs(data.recipes) do
      if text:find("|u", 1, true) then unlearned = unlearned + 1 else learned = learned + 1 end
    end
  end
  return learned, unlearned
end
