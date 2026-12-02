-- BIG AUCTION - core: namespace, event and message plumbing, saved variables.
local ADDON, ns = ...

BigAuction = ns

ns.name = ADDON
ns.title = "BIG AUCTION"
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version")) or "dev"
ns.MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"

local L = ns.L

----------------------------------------------------------------------------
-- error isolation: one broken listener must not take the others down

local function report(err)
  local handler = geterrorhandler and geterrorhandler()
  if handler then handler(err) end
  return err
end

function ns.SafeCall(fn, ...)
  return xpcall(fn, report, ...)
end
local SafeCall = ns.SafeCall

----------------------------------------------------------------------------
-- internal messages (ns:Listen / ns:Fire)

local listeners = {}

function ns:Listen(message, fn)
  local list = listeners[message]
  if not list then
    list = {}
    listeners[message] = list
  end
  list[#list + 1] = fn
end

function ns:Fire(message, ...)
  local list = listeners[message]
  if not list then return end
  for i = 1, #list do SafeCall(list[i], ...) end
end

----------------------------------------------------------------------------
-- game events (ns:On)

local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns:On(event, fn)
  local list = handlers[event]
  if not list then
    -- an event name the client does not know raises an error: never let that
    -- stop the addon from loading
    if not pcall(eventFrame.RegisterEvent, eventFrame, event) then return false end
    list = {}
    handlers[event] = list
  end
  list[#list + 1] = fn
  return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for i = 1, #list do SafeCall(list[i], ...) end
end)

----------------------------------------------------------------------------
-- chat output

local PREFIX = "|cffF5C451BIG AUCTION|r "

function ns:Print(text, ...)
  if select("#", ...) > 0 then text = text:format(...) end
  local frame = DEFAULT_CHAT_FRAME
  if frame and frame.AddMessage then
    frame:AddMessage(PREFIX .. text)
  else
    print(PREFIX .. text)
  end
end

----------------------------------------------------------------------------
-- saved variables

ns.defaults = {
  -- deal finder
  minProfit = 5000, -- copper of net profit a deal must make (50s)
  minROI = 20, -- percent of the purchase price
  maxSpend = 0, -- copper per deal, 0 = no limit
  maxShare = 35, -- percent of the listed supply a flip may buy up
  minConfidence = 2, -- 1 low, 2 medium, 3 high
  undercut = 1, -- copper below the next competitor when estimating the resale price
  hideSlow = true, -- hide flips that would take more than a week to sell (once sales are known)
  showFlip = true,
  showVendor = true,
  -- behaviour
  autoOpen = true, -- show the window with the auction house
  autoFullScan = true, -- full scan when the auction house opens and one is available
  autoQuickScan = true, -- quick scan when the auction house opens
  autoVerify = true, -- confirm quick scan candidates with a live search
  liveInterval = 0, -- seconds between automatic quick scans, 0 = off
  postDuration = 2, -- 1 = 12h, 2 = 24h, 3 = 48h
  watchAlerts = true, -- alert when a watched item is listed at or below its target
  undercutAlerts = true, -- alert when someone lists below one of our auctions
  overpayWarn = true, -- warn when buying far above the usual price in Blizzard's window
  overpayRatio = 200, -- percent of the usual price that triggers the warning
  mailButton = true, -- "collect auction mail" button at the mailbox
  farmAuto = true, -- start the farming tracker on the first loot
  craftUnlearned = true, -- also record recipes not learned yet (crafting page)
  tooltip = true,
  sound = true,
  historyDays = 21,
  -- look
  customFont = true,
  scale = 1,
  minimap = { show = true, angle = 214 },
}

local function applyDefaults(target, defaults)
  for key, value in pairs(defaults) do
    if type(value) == "table" then
      if type(target[key]) ~= "table" then target[key] = {} end
      applyDefaults(target[key], value)
    elseif target[key] == nil then
      target[key] = value
    end
  end
end

function ns:InitDB()
  if type(BigAuctionDB) ~= "table" then BigAuctionDB = {} end
  local db = BigAuctionDB
  db.version = db.version or 1
  db.settings = type(db.settings) == "table" and db.settings or {}
  applyDefaults(db.settings, self.defaults)
  db.houses = type(db.houses) == "table" and db.houses or {}
  db.vendor = type(db.vendor) == "table" and db.vendor or {}
  db.ignored = type(db.ignored) == "table" and db.ignored or {}
  db.ledger = type(db.ledger) == "table" and db.ledger or {}
  db.ui = type(db.ui) == "table" and db.ui or {}
  self.db = db
  self.settings = db.settings
end

function ns:ResetSettings()
  local s = self.db.settings
  for key in pairs(s) do s[key] = nil end
  applyDefaults(s, self.defaults)
  self:Fire("SETTINGS_CHANGED")
end

function ns:Set(key, value)
  if self.settings[key] == value then return end
  self.settings[key] = value
  self:Fire("SETTINGS_CHANGED", key)
end

----------------------------------------------------------------------------
-- startup

ns:On("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  ns:InitDB()
  ns.ready = true
  ns:Fire("DB_READY")
end)

ns:On("PLAYER_LOGIN", function()
  ns.loggedIn = true
  ns:Fire("LOGIN")
end)

----------------------------------------------------------------------------
-- slash commands and the minimap addon menu

local function slash(message)
  message = (message or ""):gsub("^%s+", ""):gsub("%s+$", "")
  -- the watch list command keeps its arguments as typed (item links)
  local command, rest = message:match("^(%S+)%s*(.-)$")
  if command and (command:lower() == "watch" or command == "관심") then
    ns.Watch:Command(rest)
    return
  end
  message = message:lower()
  if message == "scan" or message == "스캔" then
    ns.Scan:StartFull()
  elseif message == "quick" or message == "빠른" then
    ns.Scan:StartQuick()
  elseif message == "reset" then
    ns.db.ui = {}
    ns:Fire("UI_RESET")
    ns:Print(L.MSG_UI_RESET)
  elseif message == "help" or message == "?" then
    ns:Print(L.HELP_HEADER)
    ns:Print("  /ba - " .. L.HELP_TOGGLE)
    ns:Print("  /ba scan - " .. L.HELP_SCAN)
    ns:Print("  /ba quick - " .. L.HELP_QUICK)
    ns:Print("  /ba reset - " .. L.HELP_RESET)
    ns:Print("  /ba watch [link] [price] - " .. L.HELP_WATCH)
  else
    ns:Fire("TOGGLE_WINDOW")
  end
end

SLASH_BIGAUCTION1 = "/ba"
SLASH_BIGAUCTION2 = "/bigauction"
SLASH_BIGAUCTION3 = "/빅옥션"
SlashCmdList["BIGAUCTION"] = slash

function BigAuction_OnAddonCompartmentClick()
  ns:Fire("TOGGLE_WINDOW")
end

function BigAuction_OnAddonCompartmentEnter(_, button)
  if not GameTooltip or not button then return end
  GameTooltip:SetOwner(button, "ANCHOR_LEFT")
  GameTooltip:SetText(ns.title, 0.96, 0.77, 0.32)
  GameTooltip:AddLine(L.LAUNCHER_HINT, 0.9, 0.9, 0.9)
  GameTooltip:Show()
end

function BigAuction_OnAddonCompartmentLeave()
  if GameTooltip then GameTooltip:Hide() end
end
