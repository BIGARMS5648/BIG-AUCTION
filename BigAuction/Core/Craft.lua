-- BIG AUCTION - crafting profit: what a recipe's reagents cost against what
-- its product sells for.
--
-- Recipes are read while a profession window is open and kept per character,
-- so the numbers can be worked out any time with the latest prices:
--
--   BigAuctionDB.craft[character] = { [profession] = { t, recipes = { [recipeID] = "out:min:max:r1*q1,r2*q2" } } }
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

function Craft.Encode(output, quantityMin, quantityMax, reagents)
  local parts = {}
  for _, r in ipairs(reagents) do parts[#parts + 1] = r.itemID .. "*" .. r.quantity end
  return ("%d:%d:%d:%s"):format(output, quantityMin, quantityMax, table.concat(parts, ","))
end

function Craft.Decode(text)
  local output, qmin, qmax, rest = text:match("^(%d+):(%d+):(%d+):(.*)$")
  if not output then return nil end
  local reagents = {}
  for itemID, quantity in rest:gmatch("(%d+)%*(%d+)") do
    reagents[#reagents + 1] = { itemID = tonumber(itemID), quantity = tonumber(quantity) }
  end
  return { output = tonumber(output), min = tonumber(qmin), max = tonumber(qmax), reagents = reagents }
end

local function recipeIDs()
  local ui = C_TradeSkillUI
  -- GetAllRecipeIDs is documented on newer clients; the Forever profession
  -- window itself lists GetFilteredRecipeIDs
  if ui.GetAllRecipeIDs then return ui.GetAllRecipeIDs() end
  if ui.GetFilteredRecipeIDs then return ui.GetFilteredRecipeIDs() end
  return {}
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

  local recipes, count = {}, 0
  for _, recipeID in ipairs(recipeIDs() or {}) do
    local recipe = ui.GetRecipeInfo(recipeID)
    if recipe and recipe.learned then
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
          recipes[recipeID] = Craft.Encode(output, qmin, qmax, reagents)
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
  for recipeID, text in pairs(recipes) do saved.recipes[recipeID] = text end
  saved.t = Util.Now()
  mine[profession] = saved
  ns:Fire("CRAFT_UPDATED")
  return profession, count
end

local recordSoon = Util.Debouncer(0.5, function() Craft:Record() end)
ns:On("TRADE_SKILL_SHOW", recordSoon)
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

-- every recipe of a profession, worked out with the current prices
function Craft:List(profession, who)
  local all = ns.db.craft
  local mine = type(all) == "table" and all[who or character()]
  local data = mine and mine[profession]
  local out = {}
  if not data then return out end
  local cut = DB:Cut()
  for recipeID, text in pairs(data.recipes) do
    local recipe = Craft.Decode(text)
    if recipe then
      local result = Craft.Evaluate(recipe, cut)
      result.recipeID = recipeID
      result.reagents = recipe.reagents
      out[#out + 1] = result
    end
  end
  return out, data.t
end
