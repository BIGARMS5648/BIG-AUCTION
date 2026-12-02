-- BIG AUCTION - the main window: sidebar navigation, header with the scan
-- controls, and the page area.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util, DB, Scan, AH = ns.Util, ns.DB, ns.Scan, ns.AH

local Main = { pages = {}, order = {} }
ns.Main = Main

local WIDTH, HEIGHT = 1040, 640
local SIDEBAR = 178
local HEADER = 64

Main.CONTENT_WIDTH = WIDTH - SIDEBAR
Main.CONTENT_HEIGHT = HEIGHT - HEADER

local frame

-- page: { id, title, icon, build = function(container), refresh = function() }
function Main:RegisterPage(page)
  self.pages[page.id] = page
  self.order[#self.order + 1] = page
end

----------------------------------------------------------------------------

local function savePosition()
  local point, _, relativePoint, x, y = frame:GetPoint(1)
  ns.db.ui.point = { point, relativePoint, x, y }
end

local function restorePosition()
  frame:ClearAllPoints()
  local saved = ns.db.ui.point
  if saved and saved[1] then
    frame:SetPoint(saved[1], UIParent, saved[2] or saved[1], saved[3] or 0, saved[4] or 0)
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
  end
end

local function navButton(parent, page)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(SIDEBAR - 24, 36)
  local shape = T.shapes[6]
  button.bg = W.NineSlice(button, T.Tex(shape.fill), shape, "BACKGROUND", 0)
  button.icon = W.Icon(button, page.icon, 17, c.dim)
  button.icon:SetPoint("LEFT", button, "LEFT", 12, 0)
  button.label = W.Text(button, 13, "semibold", c.dim)
  button.label:SetPoint("LEFT", button.icon, "RIGHT", 10, 0)
  button.label:SetText(page.title)
  button.badge = W.Text(button, 11, "bold", c.gold, "RIGHT")
  button.badge:SetPoint("RIGHT", button, "RIGHT", -12, 0)

  local function paint()
    local selected = Main.current == page.id
    if selected then
      button.bg:SetShown(true)
      button.bg:SetColor(c.raised)
      button.icon:SetVertexColor(c.gold[1], c.gold[2], c.gold[3])
      button.label:SetTextColor(c.text[1], c.text[2], c.text[3])
    elseif button.hovered then
      button.bg:SetShown(true)
      button.bg:SetColor(c.panel)
      button.icon:SetVertexColor(c.text[1], c.text[2], c.text[3])
      button.label:SetTextColor(c.text[1], c.text[2], c.text[3])
    else
      button.bg:SetShown(false)
      button.icon:SetVertexColor(c.dim[1], c.dim[2], c.dim[3])
      button.label:SetTextColor(c.dim[1], c.dim[2], c.dim[3])
    end
  end
  button.Paint = paint
  button:SetScript("OnEnter", function(self)
    self.hovered = true
    paint()
  end)
  button:SetScript("OnLeave", function(self)
    self.hovered = false
    paint()
  end)
  button:SetScript("OnClick", function()
    Util.PlaySound("IG_MAINMENU_OPTION_CHECKBOX_ON")
    Main:Show(page.id)
  end)
  paint()
  return button
end

----------------------------------------------------------------------------
-- header status

local STATE_TEXT = {
  ["full-wait"] = "SCAN_FULL_WAIT",
  ["full-read"] = "SCAN_FULL_READ",
  ["full-work"] = "SCAN_WORK",
  ["quick"] = "SCAN_QUICK",
  ["quick-work"] = "SCAN_WORK",
}

local function updateHeader()
  if not frame or not frame:IsShown() then return end
  local header = frame.header
  local state = Scan.state
  local house = DB:Current()

  if state then
    header.status:SetText(L[STATE_TEXT[state]]:format(Util.Comma(Scan.count or 0)))
    header.status:SetTextColor(c.gold[1], c.gold[2], c.gold[3])
    header.progress:Show()
    header.progress:Set(Scan.progress or 0)
  else
    header.progress:Hide()
    local parts = {}
    if not AH.open then parts[#parts + 1] = L.STATUS_AH_CLOSED end
    if house and house.lastFull then
      parts[#parts + 1] = L.STATUS_LAST_FULL:format(Util.Ago(house.lastFull))
    elseif house and house.lastQuick then
      parts[#parts + 1] = L.STATUS_LAST_QUICK:format(Util.Ago(house.lastQuick))
    else
      parts[#parts + 1] = L.STATUS_NO_DATA
    end
    local waiting = AH:Pending()
    if AH.open and waiting > 0 then parts[#parts + 1] = L.STATUS_VERIFYING:format(waiting) end
    header.status:SetText(table.concat(parts, "  ·  "))
    header.status:SetTextColor(c.dim[1], c.dim[2], c.dim[3])
  end

  local idle = AH.open and not state
  local cooldown = Scan:FullCooldown()
  header.quick:SetOn(idle)
  if cooldown > 0 then
    header.full:SetLabel(L.BTN_FULL_SCAN_IN:format(Util.Clock(cooldown)))
    header.full:SetStyle("secondary")
    header.full:SetOn(idle) -- Shift-click forces a scan (after a game restart the limit is gone)
  else
    header.full:SetLabel(L.BTN_FULL_SCAN)
    header.full:SetStyle("primary")
    header.full:SetOn(idle)
  end

  local sidebar = frame.sidebar
  sidebar.money:SetText(Util.Money(GetMoney()))
  sidebar.house:SetText(L["FACTION_" .. DB:CurrentFaction():upper()])
  local dot = AH.open and c.green or c.mute
  sidebar.dot:SetVertexColor(dot[1], dot[2], dot[3])
  sidebar.state:SetText(AH.open and L.STATUS_AH_OPEN or L.STATUS_AH_CLOSED_SHORT)
end
Main.UpdateHeader = updateHeader

----------------------------------------------------------------------------

local function build()
  frame = CreateFrame("Frame", "BigAuctionFrame", UIParent)
  Main.frame = frame
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    savePosition()
  end)
  frame:SetScale(ns.settings.scale or 1)
  frame:Hide()
  W.Shadow(frame)
  W.Skin(frame, 10, c.bg, c.line)
  tinsert(UISpecialFrames, "BigAuctionFrame")

  -- sidebar -------------------------------------------------------------------
  local sidebar = CreateFrame("Frame", nil, frame)
  sidebar:SetPoint("TOPLEFT")
  sidebar:SetPoint("BOTTOMLEFT")
  sidebar:SetWidth(SIDEBAR)
  frame.sidebar = sidebar
  local divider = W.Fill(sidebar, c.line, "BORDER")
  divider:SetWidth(1)
  divider:SetPoint("TOPRIGHT", sidebar, "TOPRIGHT", 0, -1)
  divider:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", 0, 1)

  local logo = sidebar:CreateTexture(nil, "ARTWORK")
  logo:SetTexture(T.Tex("logo"))
  logo:SetSize(30, 30)
  logo:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 16, -17)
  local title = W.Text(sidebar, 14, "bold", c.text)
  title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -1)
  title:SetText(ns.title)
  local tagline = W.Text(sidebar, 10, "regular", c.mute)
  tagline:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
  tagline:SetText(L.TAGLINE)

  sidebar.nav = {}
  for index, page in ipairs(Main.order) do
    local button = navButton(sidebar, page)
    button:SetPoint("TOPLEFT", sidebar, "TOPLEFT", 12, -70 - (index - 1) * 40)
    sidebar.nav[page.id] = button
  end

  local wallet = W.Panel(sidebar, 6, c.panel, c.line)
  wallet:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMLEFT", 12, 14)
  wallet:SetPoint("BOTTOMRIGHT", sidebar, "BOTTOMRIGHT", -12, 14)
  wallet:SetHeight(84)
  local walletIcon = W.Icon(wallet, "wallet", 14, c.mute)
  walletIcon:SetPoint("TOPLEFT", wallet, "TOPLEFT", 12, -12)
  local walletLabel = W.Text(wallet, 11, "regular", c.dim)
  walletLabel:SetPoint("LEFT", walletIcon, "RIGHT", 6, 0)
  walletLabel:SetText(L.WALLET)
  sidebar.money = W.Text(wallet, 14, "bold", c.text)
  sidebar.money:SetPoint("TOPLEFT", walletIcon, "BOTTOMLEFT", 0, -7)
  sidebar.dot = wallet:CreateTexture(nil, "ARTWORK")
  sidebar.dot:SetTexture(T.Tex("circle"))
  sidebar.dot:SetSize(7, 7)
  sidebar.dot:SetPoint("BOTTOMLEFT", wallet, "BOTTOMLEFT", 13, 14)
  sidebar.house = W.Text(wallet, 11, "semibold", c.dim)
  sidebar.house:SetPoint("LEFT", sidebar.dot, "RIGHT", 6, 0)
  sidebar.state = W.Text(wallet, 10, "regular", c.mute, "RIGHT")
  sidebar.state:SetPoint("BOTTOMRIGHT", wallet, "BOTTOMRIGHT", -12, 12)

  -- header --------------------------------------------------------------------
  local header = CreateFrame("Frame", nil, frame)
  header:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 0, 0)
  header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
  header:SetHeight(HEADER)
  frame.header = header
  W.Line(header, "BOTTOM")

  header.title = W.Text(header, 18, "bold", c.text)
  header.title:SetPoint("TOPLEFT", header, "TOPLEFT", 22, -14)
  header.status = W.Text(header, 11, "regular", c.dim)
  header.status:SetPoint("TOPLEFT", header.title, "BOTTOMLEFT", 0, -5)

  header.close = W.Button(header, {
    icon = "x", style = "ghost", width = 30, height = 30,
    onClick = function() frame:Hide() end,
  })
  header.close:SetPoint("TOPRIGHT", header, "TOPRIGHT", -14, -17)

  header.full = W.Button(header, {
    text = L.BTN_FULL_SCAN, icon = "scan-search", style = "primary", width = 132, height = 32,
    tooltip = L.BTN_FULL_SCAN, tooltipBody = L.TIP_FULL_SCAN,
    onClick = function() Scan:StartFull(IsShiftKeyDown()) end,
  })
  header.full:SetPoint("RIGHT", header.close, "LEFT", -10, 0)

  header.quick = W.Button(header, {
    text = L.BTN_QUICK_SCAN, icon = "zap", style = "secondary", width = 112, height = 32,
    tooltip = L.BTN_QUICK_SCAN, tooltipBody = L.TIP_QUICK_SCAN,
    onClick = function() Scan:StartQuick() end,
  })
  header.quick:SetPoint("RIGHT", header.full, "LEFT", -8, 0)

  header.progress = W.Progress(header)
  header.progress:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 0)
  header.progress:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)
  header.progress:Hide()

  -- pages ---------------------------------------------------------------------
  local content = CreateFrame("Frame", nil, frame)
  content:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
  content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
  frame.content = content

  frame:SetScript("OnShow", function()
    Util.PlaySound("IG_CHARACTER_INFO_OPEN")
    updateHeader()
    local page = Main.pages[Main.current]
    if page and page.refresh then page.refresh() end
  end)
  frame:SetScript("OnHide", function()
    Util.PlaySound("IG_CHARACTER_INFO_CLOSE")
    Main.autoOpened = false
  end)

  restorePosition()
end

function Main:Show(id)
  if not frame then build() end
  id = id or self.current or ns.db.ui.page or self.order[1].id
  if not self.pages[id] then id = self.order[1].id end
  local page = self.pages[id]
  self.current = id
  ns.db.ui.page = id
  for _, other in ipairs(self.order) do
    if other.container then other.container:SetShown(other == page) end
  end
  if not page.container then
    local container = CreateFrame("Frame", nil, frame.content)
    container:SetAllPoints()
    page.container = container
    page.build(container)
  end
  page.container:Show()
  frame.header.title:SetText(page.title)
  for _, button in pairs(frame.sidebar.nav) do button.Paint() end
  frame:Show()
  updateHeader()
  if page.refresh then page.refresh() end
end

function Main:Toggle()
  if frame and frame:IsShown() then
    frame:Hide()
  else
    self:Show()
  end
end

function Main:IsShown(id)
  return frame ~= nil and frame:IsShown() and (id == nil or self.current == id)
end

function Main:SetBadge(id, text)
  if not frame then return end
  local button = frame.sidebar.nav[id]
  if button then button.badge:SetText(text or "") end
end

----------------------------------------------------------------------------

ns:Listen("TOGGLE_WINDOW", function() Main:Toggle() end)

ns:Listen("UI_RESET", function()
  if frame then restorePosition() end
end)

ns:Listen("AH_OPENED", function()
  if ns.settings.autoOpen and not Main:IsShown() then
    Main:Show("deals")
    Main.autoOpened = true
  end
  updateHeader()
end)

ns:Listen("AH_CLOSED", function()
  if Main.autoOpened and frame then frame:Hide() end
  updateHeader()
end)

ns:Listen("SCAN_STATE", updateHeader)
ns:Listen("SCAN_TICK", updateHeader)
ns:Listen("SCAN_DONE", updateHeader)
ns:Listen("AH_QUEUE", updateHeader)
ns:On("PLAYER_MONEY", updateHeader)

ns:Listen("SETTINGS_CHANGED", function(key)
  if key == "scale" and frame then frame:SetScale(ns.settings.scale or 1) end
end)
