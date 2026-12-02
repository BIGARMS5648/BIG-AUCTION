-- BIG AUCTION - crafting profit: reagent cost against what the product sells for.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, Craft, Teach = ns.Util, ns.Craft, ns.Teach

local PAD = 18

local page = { id = "craft", title = L.PAGE_CRAFT, icon = "hammer" }
local ui = {}
page.ui = ui
local profession
local profitableOnly = false
local which = "learned" -- "learned" | "unlearned"

local names = {}
local function itemName(itemID)
  local cached = names[itemID]
  if cached then return cached[1], cached[2] end
  local name, _, quality = Util.ItemInfo(itemID)
  if name then names[itemID] = { name, quality } end
  return name or ("#" .. itemID), quality
end

local function buildTabs(container, list)
  if ui.tabs then ui.tabs:Hide() end
  if #list == 0 then
    ui.tabs = nil
    return
  end
  local options = {}
  for _, name in ipairs(list) do options[#options + 1] = { name, name } end
  ui.tabs = W.Segment(container, options, function(value)
    profession = value
    page.refresh()
  end)
  ui.tabs:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD)
  ui.tabsFor = table.concat(list, "|")
end

local function refresh()
  if not ui.table or not ns.Main:IsShown("craft") then return end
  local list = Craft:Professions()
  local signature = table.concat(list, "|")
  if ui.tabsFor ~= signature then buildTabs(ui.container, list) end
  local known = false
  for _, name in ipairs(list) do
    if name == profession then known = true end
  end
  if not known then profession = list[1] end
  if ui.tabs and profession then ui.tabs:Select(profession) end

  local rows, recorded = {}, nil
  local learned, unlearned = 0, 0
  if profession then
    local all
    all, recorded = Craft:List(profession, nil, which)
    for _, r in ipairs(all) do
      if not profitableOnly or (r.profit and r.profit > 0) then rows[#rows + 1] = r end
    end
    learned, unlearned = Craft:Counts(profession)
  end
  ui.table:SetData(rows)
  if #list == 0 then
    ui.table:SetEmptyText(L.EMPTY_CRAFT)
  elseif which == "unlearned" and unlearned == 0 then
    ui.table:SetEmptyText(ns.settings.craftUnlearned and L.EMPTY_CRAFT_UNLEARNED or L.EMPTY_CRAFT_UNLEARNED_OFF)
  else
    ui.table:SetEmptyText(L.EMPTY_CRAFT_FILTER)
  end
  ui.which.chips[1].label:SetText(L.CRAFT_LEARNED:format(learned))
  ui.which.chips[2].label:SetText(L.CRAFT_UNLEARNED:format(unlearned))
  ui.which:Select(which)
  local hint = which == "unlearned" and L.CRAFT_HINT_UNLEARNED or L.CRAFT_HINT
  if recorded then hint = hint .. "  ·  " .. L.CRAFT_RECORDED:format(Util.Ago(recorded)) end
  ui.hint:SetText(hint)
  ui.profitable:SetSelected(profitableOnly)
end
page.refresh = refresh
local refreshSoon = Util.Debouncer(0.2, refresh)
-- item data arrives in bursts: draw once it settles
local refreshLater = Util.Debouncer(1, refresh)

local MAX_PLACES = 3
local WORLD_DROP = 12 -- dropped by more mobs than this: a world drop

-- places seen in person first, then the built-in ones not named yet
local function merged(visited, builtin)
  local out, seen = {}, {}
  for _, place in ipairs(visited or {}) do
    out[#out + 1] = place
    seen[place.npc] = true
  end
  for _, place in ipairs(builtin or {}) do
    if not seen[place.npc] then out[#out + 1] = place end
  end
  return out
end

local function chanceText(chance)
  if not chance then return nil end
  if chance >= 10 then return ("%d%%"):format(math.floor(chance + 0.5)) end
  if chance >= 1 then return ("%.1f%%"):format(chance) end
  return ("%.2f%%"):format(chance)
end

local function addPlaces(places, extra)
  for index, place in ipairs(places) do
    if index > MAX_PLACES then
      GameTooltip:AddLine("   " .. L.CRAFT_MORE_PLACES:format(#places - MAX_PLACES), c.mute[1], c.mute[2], c.mute[3])
      break
    end
    local text = "   " .. place.npc
    local more = extra and extra(place)
    if more then text = text .. " " .. more end
    text = text .. "  " .. T.Colorize(Teach.PlaceText(place), c.dim)
    if not place.builtin then text = text .. " " .. T.Colorize(L.CRAFT_CONFIRMED, c.green) end
    GameTooltip:AddLine(text, 1, 1, 1)
  end
end

local function heading(left, right)
  GameTooltip:AddDoubleLine(left, right or "", c.blue[1], c.blue[2], c.blue[3], 1, 1, 1)
end

local function standing(rank)
  local label = rank and _G["FACTION_STANDING_LABEL" .. (rank + 1)]
  if type(label) == "string" then return label end
  local labels = {}
  for text in L.REP_STANDINGS:gmatch("[^,]+") do labels[#labels + 1] = text end
  return rank and labels[rank + 1] or ""
end

local function factionName(id)
  if C_Reputation and C_Reputation.GetFactionDataByID then
    local ok, info = pcall(C_Reputation.GetFactionDataByID, id)
    if ok and type(info) == "table" and info.name then return info.name end
  end
  return "#" .. tostring(id)
end

-- How a recipe not learned yet is learned, in a word for its row
local function sourceTag(r)
  local where, data = r.where, r.data
  if (where and #where.trainers > 0) or (data and #data.trainers > 0) then return L.CRAFT_AT_TRAINER end
  if (where and #where.vendors > 0) or (data and #data.vendors > 0) then return L.CRAFT_AT_VENDOR end
  if data and #data.quests > 0 then return L.CRAFT_AT_QUEST end
  if data and (data.dropCount > 0 or #data.objects > 0) then return L.CRAFT_AT_DROP end
  return nil
end

-- who teaches a recipe not learned yet, and where they stand
local function addWhere(r)
  local where = r.where or { trainers = {}, vendors = {} }
  local data = r.data
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(L.CRAFT_WHERE, c.gold[1], c.gold[2], c.gold[3])
  local any = false

  local trainers = merged(where.trainers, data and data.trainers)
  if #trainers > 0 then
    any = true
    local first = where.trainers[1]
    local rank = (data and data.rank) or (first and first.rank)
    local cost = (first and first.cost) or (data and data.cost)
    local label = L.CRAFT_SRC_TRAINER
    if rank and profession then label = label .. "  ·  " .. L.CRAFT_NEEDS_SKILL:format(profession, rank) end
    heading(label, cost and Util.Money(cost) or nil)
    addPlaces(trainers)
  end

  local vendors = merged(where.vendors, data and data.vendors)
  if #vendors > 0 then
    any = true
    local price = vendors[1].price
    local right = price and Util.Money(price) or nil
    if vendors[1].extended then right = (right and right .. " + " or "") .. L.CRAFT_OTHER_COST end
    heading(L.CRAFT_SRC_VENDOR, right)
    addPlaces(vendors, function(place)
      return place.limited and T.Colorize("(" .. L.CRAFT_LIMITED .. ")", c.amber) or nil
    end)
  end

  if data and #data.quests > 0 then
    any = true
    heading(L.CRAFT_SRC_QUEST)
    for _, quest in ipairs(data.quests) do
      local text = "   " .. quest.title
      if quest.giver then
        text = text .. "  " .. T.Colorize(quest.giver.npc .. " · " .. Teach.PlaceText(quest.giver), c.dim)
      end
      GameTooltip:AddLine(text, 1, 1, 1)
    end
  end

  if data and data.dropCount > WORLD_DROP then
    any = true
    heading(L.CRAFT_SRC_WORLD_DROP:format(data.dropCount))
  elseif data and #data.drops > 0 then
    any = true
    heading(L.CRAFT_SRC_DROP)
    addPlaces(data.drops, function(place) return T.Colorize("(" .. chanceText(place.chance) .. ")", c.mute) end)
  end
  if data and #data.objects > 0 then
    any = true
    heading(L.CRAFT_SRC_OBJECT)
    addPlaces(data.objects)
  end
  if data and data.rep then
    GameTooltip:AddLine(L.CRAFT_REP_NEEDED:format(factionName(data.rep.faction), standing(data.rep.rank)),
      c.amber[1], c.amber[2], c.amber[3], true)
  end

  if r.recipePrice then
    any = true
    local label = r.recipeListed and L.CRAFT_RECIPE_PRICE or L.CRAFT_RECIPE_PRICE_SEEN
    heading(label, Util.Money(r.recipePrice, true))
    if r.payback then
      GameTooltip:AddDoubleLine("   " .. L.CRAFT_PAYBACK_LABEL, L.CRAFT_PAYBACK:format(r.payback),
        c.dim[1], c.dim[2], c.dim[3], 1, 1, 1)
    end
  end
  if r.source then
    any = true
    GameTooltip:AddLine(r.source, c.dim[1], c.dim[2], c.dim[3], true)
  end
  if not data and #trainers == 0 and #vendors == 0 and where.notAtTrainers then
    GameTooltip:AddLine(L.CRAFT_NOT_AT_TRAINER, c.amber[1], c.amber[2], c.amber[3], true)
  elseif not any then
    GameTooltip:AddLine(L.CRAFT_WHERE_UNKNOWN, c.mute[1], c.mute[2], c.mute[3], true)
  end
  if data then GameTooltip:AddLine(L.CRAFT_DATA_NOTE, c.mute[1], c.mute[2], c.mute[3], true) end
end

local function showRecipe(row, r)
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  local name = itemName(r.output)
  GameTooltip:SetText(name, 1, 1, 1)
  if not r.learned then
    -- what the hover is for comes first: who teaches it and where
    GameTooltip:AddLine(L.CRAFT_NOT_LEARNED, c.amber[1], c.amber[2], c.amber[3])
    addWhere(r)
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(L.CRAFT_REAGENTS, c.gold[1], c.gold[2], c.gold[3])
  for _, reagent in ipairs(r.reagents) do
    local unit, source = Craft.ReagentCost(reagent.itemID)
    local label = ("%s x%d"):format(itemName(reagent.itemID), reagent.quantity)
    local right
    if unit then
      right = Util.Money(unit * reagent.quantity, true)
      if source == "vendor" then right = right .. " " .. T.Colorize(L.CRAFT_FROM_VENDOR, c.mute) end
    else
      right = T.Colorize(L.CRAFT_NO_PRICE, c.red)
    end
    GameTooltip:AddDoubleLine(label, right, c.dim[1], c.dim[2], c.dim[3], 1, 1, 1)
  end
  if r.quantity ~= 1 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(L.CRAFT_MAKES, ("%g"):format(r.quantity), c.dim[1], c.dim[2], c.dim[3], 1, 1, 1)
  end
  GameTooltip:Show()
end

function page.build(container)
  ui.container = container

  ui.profitable = W.Chip(container, L.CRAFT_PROFITABLE_ONLY, function()
    profitableOnly = not profitableOnly
    refresh()
  end)
  ui.profitable:SetPoint("TOPRIGHT", container, "TOPRIGHT", -PAD, -PAD)
  ui.which = W.Segment(container, {
    { "learned", L.CRAFT_LEARNED:format(999) },
    { "unlearned", L.CRAFT_UNLEARNED:format(999) },
  }, function(value)
    which = value
    refresh()
  end)
  ui.which:SetPoint("RIGHT", ui.profitable, "LEFT", -16, 0)

  ui.hint = W.Text(container, 11, "regular", c.mute)
  ui.hint:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", PAD, PAD - 4)
  ui.hint:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD - 4)
  ui.hint:SetText(L.CRAFT_HINT)

  ui.table = W.Table(container, {
    {
      key = "name", title = L.COL_RECIPE, flex = true,
      sort = function(r) return (itemName(r.output)) end,
      create = function(row) return W.ItemCell(row, true) end,
      place = W.PlaceItemCell,
      update = function(cell, r)
        local name, quality = itemName(r.output)
        cell.icon:SetTexture(Util.ItemIcon(r.output))
        cell.name:SetText(r.quantity ~= 1 and ("%s x%g"):format(name, r.quantity) or name)
        cell.name:SetTextColor(Util.QualityColor(quality))
        local sub
        if r.missing > 0 then
          sub = T.Colorize(L.CRAFT_MISSING:format(r.missing), c.amber)
        else
          sub = L.CRAFT_REAGENT_COUNT:format(#r.reagents)
        end
        if not r.learned then
          local extra = T.Colorize(L.CRAFT_UNLEARNED_TAG, c.amber)
          local tag = sourceTag(r)
          if tag then extra = extra .. "  ·  " .. tag end
          if r.recipePrice then
            extra = extra .. "  ·  " .. L.CRAFT_RECIPE_SHORT:format(Util.MoneyPlain(r.recipePrice))
            if r.payback then extra = extra .. "  ·  " .. L.CRAFT_PAYBACK:format(r.payback) end
          end
          sub = extra .. "  ·  " .. sub
        end
        cell.sub:SetText(sub)
      end,
    },
    {
      key = "cost", title = L.COL_REAGENT_COST, width = 110, align = "RIGHT",
      sort = function(r) return r.cost end,
      text = function(r)
        if r.missing > 0 then return Util.Money(r.cost) .. "+", c.amber[1], c.amber[2], c.amber[3] end
        return Util.Money(r.cost)
      end,
    },
    {
      key = "revenue", title = L.COL_REVENUE, width = 110, align = "RIGHT", tip = L.TIP_REVENUE,
      sort = function(r) return r.revenue or 0 end,
      text = function(r)
        if not r.revenue then return L.CRAFT_NO_PRICE, c.mute[1], c.mute[2], c.mute[3] end
        return Util.Money(r.revenue)
      end,
    },
    {
      key = "profit", title = L.COL_PROFIT, width = 106, align = "RIGHT", weight = "semibold",
      sort = function(r) return r.profit or -math.huge end,
      text = function(r)
        if not r.profit then return "-", c.mute[1], c.mute[2], c.mute[3] end
        local color = r.profit >= 0 and c.green or c.red
        return Util.Money(r.profit), color[1], color[2], color[3]
      end,
    },
    {
      key = "roi", title = L.COL_ROI, width = 70, align = "RIGHT",
      sort = function(r) return r.roi or -math.huge end,
      text = function(r)
        if not r.roi then return "-", c.mute[1], c.mute[2], c.mute[3] end
        return (r.roi >= 0 and "+" or "") .. Util.Percent(r.roi), c.dim[1], c.dim[2], c.dim[3]
      end,
    },
    {
      key = "speed", title = L.COL_SPEED, width = 84, align = "RIGHT", tip = L.TIP_SPEED,
      sort = function(r) return r.perDay or -1 end,
      text = function(r)
        if not r.perDay then return "-", c.mute[1], c.mute[2], c.mute[3] end
        return L.SPEED_PER_DAY:format(Util.Comma(math.floor(r.perDay + 0.5))), c.dim[1], c.dim[2], c.dim[3]
      end,
    },
  }, {
    rowHeight = 44,
    sortKey = "profit",
    empty = L.EMPTY_CRAFT,
    onEnter = showRecipe,
    onLeave = function() GameTooltip:Hide() end,
    onClick = function() return true end,
  })
  ui.table:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD - 40)
  ui.table:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD + 20)
end

ns.Main:RegisterPage(page)

ns:Listen("CRAFT_UPDATED", refreshSoon)
ns:Listen("TEACH_UPDATED", refreshSoon)
ns:Listen("SCAN_DONE", refreshSoon)
ns:Listen("ITEM_INFO", refreshLater)
