-- BIG AUCTION - helpers: money text, item keys, item info, cooperative jobs.
local _, ns = ...

local L = ns.L
local Util = {}
ns.Util = Util

local floor, max, abs = math.floor, math.max, math.abs
local tonumber, tostring, type = tonumber, tostring, type

----------------------------------------------------------------------------
-- numbers and money

function Util.Round(value)
  return floor(value + 0.5)
end

function Util.Clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

-- 1234567 -> "1,234,567"
function Util.Comma(value)
  local text = tostring(floor(abs(value)))
  local out = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  if out:sub(1, 1) == "," then out = out:sub(2) end
  return (value < 0 and "-" or "") .. out
end

local GOLD, SILVER, COPPER = "|cffF5C451g|r", "|cffC3CAD6s|r", "|cffD9905Ac|r"

-- Coloured money text. Large amounts drop the small coins so columns stay
-- readable: 1,234g / 12g 34s / 5s 60c / 42c.
function Util.Money(copper, precise)
  if not copper then return "-" end
  local negative = copper < 0
  copper = floor(abs(copper) + 0.5)
  local gold = floor(copper / 10000)
  local silver = floor(copper / 100) % 100
  local cop = copper % 100
  local text
  if gold >= 1000 and not precise then
    text = Util.Comma(gold) .. GOLD
  elseif gold > 0 then
    if precise then
      text = ("%s%s %02d%s %02d%s"):format(Util.Comma(gold), GOLD, silver, SILVER, cop, COPPER)
    else
      text = ("%s%s %02d%s"):format(Util.Comma(gold), GOLD, silver, SILVER)
    end
  elseif silver > 0 then
    text = ("%d%s %02d%s"):format(silver, SILVER, cop, COPPER)
  else
    text = ("%d%s"):format(cop, COPPER)
  end
  return negative and ("-" .. text) or text
end

-- The same without colour codes, for labels on coloured buttons.
function Util.MoneyPlain(copper, precise)
  return (Util.Money(copper, precise):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- "12", "12.5" (gold), "12g 50s", "50s", "30c", "1g20s5c" -> copper; nil if not a price
function Util.ParseMoney(text)
  if type(text) ~= "string" then return nil end
  text = text:lower():gsub("%s+", ""):gsub(",", "")
  -- Korean units: 골드/골, 실버/실, 코퍼/코
  text = text:gsub("골드", "g"):gsub("골", "g"):gsub("실버", "s"):gsub("실", "s"):gsub("코퍼", "c"):gsub("코", "c")
  if text == "" then return nil end
  local plain = tonumber(text)
  if plain then return plain >= 0 and floor(plain * 10000 + 0.5) or nil end
  local total, matched = 0, false
  local rest = text:gsub("(%d+%.?%d*)([gsc])", function(amount, unit)
    local value = tonumber(amount) or 0
    matched = true
    if unit == "g" then
      total = total + value * 10000
    elseif unit == "s" then
      total = total + value * 100
    else
      total = total + value
    end
    return ""
  end)
  if not matched or rest ~= "" then return nil end
  return floor(total + 0.5)
end

-- Plain "12.5" gold number for edit boxes.
function Util.GoldNumber(copper)
  local gold = (copper or 0) / 10000
  if gold == floor(gold) then return tostring(gold) end
  return (("%.2f"):format(gold):gsub("0+$", ""):gsub("%.$", ""))
end

function Util.Percent(value)
  if not value then return "-" end
  if value >= 1000 then return Util.Comma(floor(value)) .. "%" end
  return ("%.0f%%"):format(value)
end

----------------------------------------------------------------------------
-- time

Util.DAY = 86400

function Util.Now()
  return GetServerTime()
end

function Util.DayOf(timestamp)
  return floor(timestamp / Util.DAY)
end

function Util.Ago(timestamp)
  if not timestamp or timestamp <= 0 then return L.NEVER end
  local seconds = max(0, Util.Now() - timestamp)
  if seconds < 60 then return L.JUST_NOW end
  if seconds < 3600 then return L.MINUTES_AGO:format(floor(seconds / 60)) end
  if seconds < 86400 then return L.HOURS_AGO:format(floor(seconds / 3600)) end
  return L.DAYS_AGO:format(floor(seconds / 86400))
end

function Util.Clock(seconds)
  seconds = max(0, floor(seconds))
  return ("%d:%02d"):format(floor(seconds / 60), seconds % 60)
end

----------------------------------------------------------------------------
-- item keys
--
-- Prices are stored under a "price key":
--   * the item ID (number) for everything without a random suffix
--   * "itemID:bonus[:bonus...]" (string) for random suffix gear. On WoW Forever
--     the suffix ("of the Monkey") is a bonus ID in the item link.

local PREVIEW_BONUS = "3524" -- bonus of crafting / quest reward previews, never on real items

-- itemID and the bonus ID list of an item link
function Util.ParseLink(link)
  if type(link) ~= "string" then return nil end
  local data = link:match("item:([%-%d:]+)")
  if not data then return nil end
  local fields, n = {}, 0
  for value in (data .. ":"):gmatch("([^:]*):") do
    n = n + 1
    fields[n] = value
  end
  local itemID = tonumber(fields[1])
  if not itemID then return nil end
  -- id, enchant, 4 gems, suffixID, uniqueID, linkLevel, specID, upgradeType,
  -- itemContext, number of bonus IDs, bonus IDs...
  local bonus
  local count = tonumber(fields[13]) or 0
  for i = 14, 13 + count do
    local id = fields[i]
    if id and id ~= "" and id ~= PREVIEW_BONUS then
      bonus = bonus and (bonus .. ":" .. id) or id
    end
  end
  return itemID, bonus
end

function Util.KeyFromLink(link, fallbackID)
  local itemID, bonus = Util.ParseLink(link)
  if not itemID then return fallbackID end
  if bonus then return itemID .. ":" .. bonus end
  return itemID
end

function Util.ItemIDOfKey(key)
  if type(key) == "number" then return key end
  return tonumber((tostring(key):match("^(%d+)")))
end

function Util.IsVariantKey(key)
  return type(key) == "string"
end

-- [Some Item Name] out of a link
function Util.NameFromLink(link)
  if type(link) ~= "string" then return nil end
  local name = link:match("|h%[(.-)%]|h")
  if name and name ~= "" then return name end
  return nil
end

function Util.SameItemKey(a, b)
  return a and b and a.itemID == b.itemID and (a.itemLevel or 0) == (b.itemLevel or 0)
    and (a.itemSuffix or 0) == (b.itemSuffix or 0)
    and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

----------------------------------------------------------------------------
-- item info (cached by the client; uncached items load asynchronously)

local CLASS_WEAPON = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2
local CLASS_ARMOR = (Enum and Enum.ItemClass and Enum.ItemClass.Armor) or 4

local gearCache = {}

-- weapons and armour: the only items that come with random suffixes
local classCache = {}

-- item class from the client's static item data (never loads anything)
function Util.ItemClass(itemID)
  local known = classCache[itemID]
  if known ~= nil then return known or nil end
  local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
  classCache[itemID] = classID or false
  return classID
end

function Util.IsGear(itemID)
  local known = gearCache[itemID]
  if known ~= nil then return known end
  local classID = Util.ItemClass(itemID)
  if classID == nil then return false end
  known = classID == CLASS_WEAPON or classID == CLASS_ARMOR
  gearCache[itemID] = known
  return known
end

function Util.ItemIcon(itemID)
  return C_Item.GetItemIconByID(itemID)
end

local pendingInfo = {}
local requestedAt = {}
local REQUEST_AGAIN = 60 -- seconds before asking the client for the same item again

-- name, link, quality, vendor price; nil while the client is still loading it.
-- The client's item cache can drop entries again; asking for them over and
-- over would make every page that shows them redraw in a loop, so each item
-- is asked for at most once a minute.
function Util.ItemInfo(item)
  local name, link, quality, _, _, _, _, _, _, _, sellPrice = C_Item.GetItemInfo(item)
  if not name then
    local itemID = type(item) == "number" and item or Util.ParseLink(item)
    if itemID and not pendingInfo[itemID] then
      local now = GetTime()
      if not requestedAt[itemID] or now - requestedAt[itemID] > REQUEST_AGAIN then
        requestedAt[itemID] = now
        pendingInfo[itemID] = true
        if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
      end
    end
    return nil
  end
  return name, link, quality, sellPrice
end

ns:On("GET_ITEM_INFO_RECEIVED", function(itemID, success)
  if not pendingInfo[itemID] then return end
  pendingInfo[itemID] = nil
  if success then ns:Fire("ITEM_INFO", itemID) end
end)

local QUALITY_FALLBACK = {
  [0] = { 0.62, 0.62, 0.62 },
  [1] = { 1, 1, 1 },
  [2] = { 0.12, 1, 0 },
  [3] = { 0, 0.44, 0.87 },
  [4] = { 0.64, 0.21, 0.93 },
  [5] = { 1, 0.5, 0 },
}

function Util.QualityColor(quality)
  local colors = ITEM_QUALITY_COLORS
  local c = colors and colors[quality or 1]
  if c and c.r then return c.r, c.g, c.b end
  local f = QUALITY_FALLBACK[quality or 1] or QUALITY_FALLBACK[1]
  return f[1], f[2], f[3]
end

----------------------------------------------------------------------------
-- cooperative jobs
--
-- Scans touch tens of thousands of auctions. A job is a coroutine that calls
-- Util.Breathe() inside its loops; the runner resumes it once per frame and
-- gives it a few milliseconds each time, so the game never freezes.

local BUDGET_MS = 9
local runner = CreateFrame("Frame")
local jobs = {}
local sliceStart = 0

local function now()
  return debugprofilestop()
end

function Util.Breathe()
  if coroutine.running() and now() - sliceStart > BUDGET_MS then coroutine.yield() end
end

local function tick()
  local job = jobs[1]
  if not job then
    runner:SetScript("OnUpdate", nil)
    return
  end
  sliceStart = now()
  local ok, err = coroutine.resume(job.co)
  if not ok then
    table.remove(jobs, 1)
    local handler = geterrorhandler and geterrorhandler()
    if handler then handler(err) end
    if job.onError then ns.SafeCall(job.onError, err) end
  elseif coroutine.status(job.co) == "dead" then
    table.remove(jobs, 1)
    if job.onDone then ns.SafeCall(job.onDone) end
  end
end

-- inside a job: wait without blocking the game
function Util.Sleep(seconds)
  local target = GetTime() + seconds
  while GetTime() < target do coroutine.yield() end
end

function Util.Run(fn, onDone, onError)
  jobs[#jobs + 1] = { co = coroutine.create(fn), onDone = onDone, onError = onError }
  runner:SetScript("OnUpdate", tick)
end

function Util.JobsPending()
  return #jobs
end

----------------------------------------------------------------------------
-- small things

function Util.PlaySound(kit)
  if not ns.settings or not ns.settings.sound then return end
  local id = SOUNDKIT and SOUNDKIT[kit]
  if id then PlaySound(id) end
end

-- call fn once, `delay` seconds after the last request (debounce)
function Util.Debouncer(delay, fn)
  local pending = false
  return function()
    if pending then return end
    pending = true
    C_Timer.After(delay, function()
      pending = false
      fn()
    end)
  end
end
