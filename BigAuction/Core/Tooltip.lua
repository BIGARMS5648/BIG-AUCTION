-- BIG AUCTION - auction prices in item tooltips.
local _, ns = ...

local L = ns.L
local Util, DB = ns.Util, ns.DB

local GOLD = { 0.96, 0.77, 0.32 }
local DIM = { 0.62, 0.65, 0.72 }
local TEXT = { 0.91, 0.92, 0.94 }

local function addPrices(tooltip, data)
  if not ns.ready or not ns.settings.tooltip then return end
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
  local itemID = data and data.id
  if type(itemID) ~= "number" then return end

  local house = DB:Current()
  if not house then return end
  local key = itemID
  if Util.IsGear(itemID) and TooltipUtil and TooltipUtil.GetDisplayedItem then
    local _, link = TooltipUtil.GetDisplayedItem(tooltip)
    key = Util.KeyFromLink(link, itemID)
  end
  local rec = house.items[key] or house.items[itemID]
  if not rec then return end

  local ref, days = DB:Reference(rec)
  tooltip:AddLine(" ")
  tooltip:AddDoubleLine(ns.title, L["FACTION_" .. DB:CurrentFaction():upper()], GOLD[1], GOLD[2], GOLD[3], DIM[1], DIM[2], DIM[3])
  if ref then
    tooltip:AddDoubleLine(L.TT_REFERENCE:format(days), Util.Money(ref, true), DIM[1], DIM[2], DIM[3], TEXT[1], TEXT[2], TEXT[3])
  end
  if rec.mn then
    local label = (rec.q or 0) > 0 and L.TT_LOWEST or L.TT_LAST_SEEN
    tooltip:AddDoubleLine(label, Util.Money(rec.mn, true), DIM[1], DIM[2], DIM[3], TEXT[1], TEXT[2], TEXT[3])
  end
  if (rec.q or 0) > 0 then
    tooltip:AddDoubleLine(L.TT_LISTED, Util.Comma(rec.q), DIM[1], DIM[2], DIM[3], TEXT[1], TEXT[2], TEXT[3])
  end
  local perDay = ns.Velocity.PerDay(rec)
  if perDay then
    tooltip:AddDoubleLine(L.TT_SPEED, L.SPEED_PER_DAY:format(Util.Comma(math.floor(perDay + 0.5))),
      DIM[1], DIM[2], DIM[3], TEXT[1], TEXT[2], TEXT[3])
  end
  tooltip:AddDoubleLine(L.TT_UPDATED, Util.Ago(rec.t), DIM[1], DIM[2], DIM[3], DIM[1], DIM[2], DIM[3])
end

ns:Listen("LOGIN", function()
  if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType) then return end
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
    -- a broken tooltip line must never break the game's tooltips
    pcall(addPrices, tooltip, data)
  end)
end)
