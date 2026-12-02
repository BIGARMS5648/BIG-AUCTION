-- BIG AUCTION - the settings page.
local _, ns = ...

local L = ns.L
local T = ns.Theme
local c = T.c
local W = ns.Widgets
local Util = ns.Util

local PAD = 18
local ROW = 46

local page = { id = "settings", title = L.PAGE_SETTINGS, icon = "settings" }
local refreshers = {}

local function refresh()
  for i = 1, #refreshers do refreshers[i]() end
end
page.refresh = refresh

----------------------------------------------------------------------------
-- row builders: a label and a description on the left, a control on the right

local function section(column, title)
  local label = W.Text(column, 11, "bold", c.gold)
  label:SetPoint("TOPLEFT", column, "TOPLEFT", 0, -column.y)
  label:SetText(title)
  column.y = column.y + 24
end

local function row(column, title, description)
  local frame = CreateFrame("Frame", nil, column)
  frame:SetHeight(ROW)
  frame:SetPoint("TOPLEFT", column, "TOPLEFT", 0, -column.y)
  frame:SetPoint("RIGHT", column, "RIGHT", 0, 0)
  W.Line(frame, "BOTTOM")
  local label = W.Text(frame, 12, "semibold", c.text)
  label:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -8)
  label:SetText(title)
  local hint = W.Text(frame, 10, "regular", c.mute)
  hint:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -4)
  hint:SetPoint("RIGHT", frame, "RIGHT", -150, 0)
  hint:SetText(description or "")
  frame.label, frame.hint = label, hint
  -- the description is cut to one line: the full text is in the tooltip
  frame:EnableMouse(true)
  W.Tooltip(frame, title, description)
  column.y = column.y + ROW
  return frame
end

-- put a control at the right end of a row; the description ends before it
local function attach(frame, control)
  control:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
  frame.hint:ClearAllPoints()
  frame.hint:SetPoint("TOPLEFT", frame.label, "BOTTOMLEFT", 0, -4)
  frame.hint:SetPoint("RIGHT", frame, "RIGHT", -(control:GetWidth() + 14), 0)
end

local function switchRow(column, key, title, description)
  local frame = row(column, title, description)
  local switch = W.Switch(frame, function(on) ns:Set(key, on) end)
  attach(frame, switch)
  refreshers[#refreshers + 1] = function() switch:SetValue(ns.settings[key]) end
  return frame
end

-- a number typed into a box; `scale` converts it to the stored value (gold -> copper)
local function numberRow(column, key, title, description, suffix, scale, low, high)
  local frame = row(column, title, description)
  local unit = W.Text(frame, 12, "semibold", c.dim, "RIGHT")
  unit:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
  unit:SetText(suffix)
  local input
  local function show()
    local value = ns.settings[key] / scale
    if scale == 1 then
      input:SetText(tostring(value))
    else
      input:SetText(Util.GoldNumber(ns.settings[key]))
    end
  end
  input = W.Input(frame, {
    width = 84, justify = "RIGHT", maxLetters = 9,
    onEnter = function(text)
      local number = tonumber((text:gsub(",", "")))
      if number then
        number = Util.Clamp(number, low, high)
        ns:Set(key, math.floor(number * scale + 0.5))
      end
      show()
    end,
  })
  input:SetPoint("RIGHT", unit, "LEFT", -6, 0)
  refreshers[#refreshers + 1] = show
  return frame
end

local function sliderRow(column, key, title, description, low, high, step, format)
  local frame = row(column, title, description)
  local value = W.Text(frame, 12, "semibold", c.text, "RIGHT")
  value:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
  value:SetWidth(44)
  local slider
  slider = W.Slider(frame, low, high, step, function(number)
    value:SetText(format(number))
    ns:Set(key, number)
  end)
  slider:SetWidth(96)
  slider:SetPoint("RIGHT", value, "LEFT", -8, 0)
  refreshers[#refreshers + 1] = function()
    slider:Set(ns.settings[key])
    value:SetText(format(ns.settings[key]))
  end
  return frame
end

local function segmentRow(column, key, title, description, choices)
  local frame = row(column, title, description)
  local segment = W.Segment(frame, choices, function(value) ns:Set(key, value) end)
  attach(frame, segment)
  refreshers[#refreshers + 1] = function() segment:Select(ns.settings[key]) end
  return frame
end

-- a button that only acts on the second click
local function confirmButton(parent, text, action)
  local armed = false
  local button
  button = W.Button(parent, {
    text = text, style = "secondary", width = 122, height = 28,
    onClick = function(self)
      if not armed then
        armed = true
        self:SetStyle("danger")
        self:SetLabel(L.BTN_CLICK_AGAIN)
        C_Timer.After(4, function()
          armed = false
          button:SetStyle("secondary")
          button:SetLabel(text)
        end)
        return
      end
      armed = false
      self:SetStyle("secondary")
      self:SetLabel(text)
      action()
    end,
  })
  return button
end

----------------------------------------------------------------------------

function page.build(container)
  local gap = 28
  local left = CreateFrame("Frame", nil, container)
  left:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -PAD)
  left:SetPoint("BOTTOMLEFT", container, "BOTTOMLEFT", PAD, PAD)
  left.y = 0
  local right = CreateFrame("Frame", nil, container)
  right:SetPoint("TOPRIGHT", container, "TOPRIGHT", -PAD, -PAD)
  right:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, PAD)
  right.y = 0
  container:SetScript("OnSizeChanged", function(_, width)
    local each = (width - PAD * 2 - gap) / 2
    left:SetWidth(each)
    right:SetWidth(each)
  end)

  local percent = function(value) return ("%d%%"):format(value) end

  -- left column: what counts as a deal -------------------------------------------
  section(left, L.SEC_DEALS)
  numberRow(left, "minProfit", L.SET_MIN_PROFIT, L.SET_MIN_PROFIT_DESC, "g", 10000, 0, 100000)
  sliderRow(left, "minROI", L.SET_MIN_ROI, L.SET_MIN_ROI_DESC, 5, 200, 5, percent)
  numberRow(left, "maxSpend", L.SET_MAX_SPEND, L.SET_MAX_SPEND_DESC, "g", 10000, 0, 1000000)
  sliderRow(left, "maxShare", L.SET_MAX_SHARE, L.SET_MAX_SHARE_DESC, 10, 100, 5, percent)
  segmentRow(left, "minConfidence", L.SET_MIN_CONF, L.SET_MIN_CONF_DESC, {
    { 1, L.CONF_LOW }, { 2, L.CONF_MEDIUM }, { 3, L.CONF_HIGH },
  })
  numberRow(left, "undercut", L.SET_UNDERCUT, L.SET_UNDERCUT_DESC, "c", 1, 0, 100000)

  left.y = left.y + 16
  section(left, L.SEC_DATA)
  local data = row(left, L.SET_DATA, L.SET_DATA_DESC)
  local wipe = confirmButton(data, L.BTN_WIPE_PRICES, function()
    ns.DB:Wipe()
    ns.Deals:Clear()
    ns:Print(L.MSG_PRICES_WIPED)
  end)
  attach(data, wipe)
  local ignored = row(left, L.SET_IGNORED, L.SET_IGNORED_DESC)
  local unignore = confirmButton(ignored, L.BTN_CLEAR_IGNORED, function()
    ns.db.ignored = {}
    ns.Deals:Rebuild()
    ns:Print(L.MSG_IGNORED_CLEARED)
  end)
  attach(ignored, unignore)
  local defaults = row(left, L.SET_DEFAULTS, L.SET_DEFAULTS_DESC)
  local restore = confirmButton(defaults, L.BTN_DEFAULTS, function()
    ns:ResetSettings()
    refresh()
  end)
  attach(defaults, restore)

  -- right column: automation and look ---------------------------------------------
  section(right, L.SEC_AUTO)
  switchRow(right, "autoOpen", L.SET_AUTO_OPEN, L.SET_AUTO_OPEN_DESC)
  switchRow(right, "autoFullScan", L.SET_AUTO_FULL, L.SET_AUTO_FULL_DESC)
  switchRow(right, "autoQuickScan", L.SET_AUTO_QUICK, L.SET_AUTO_QUICK_DESC)
  switchRow(right, "autoVerify", L.SET_AUTO_VERIFY, L.SET_AUTO_VERIFY_DESC)
  segmentRow(right, "liveInterval", L.SET_LIVE, L.SET_LIVE_DESC, {
    { 0, L.OFF }, { 60, L.MINUTES:format(1) }, { 120, L.MINUTES:format(2) }, { 300, L.MINUTES:format(5) },
  })

  right.y = right.y + 16
  section(right, L.SEC_LOOK)
  switchRow(right, "tooltip", L.SET_TOOLTIP, L.SET_TOOLTIP_DESC)
  switchRow(right, "sound", L.SET_SOUND, L.SET_SOUND_DESC)
  switchRow(right, "customFont", L.SET_FONT, L.SET_FONT_DESC)
  sliderRow(right, "scale", L.SET_SCALE, L.SET_SCALE_DESC, 0.8, 1.3, 0.05, function(value)
    return ("%d%%"):format(value * 100 + 0.5)
  end)
  local minimap = row(right, L.SET_MINIMAP, L.SET_MINIMAP_DESC)
  local minimapSwitch = W.Switch(minimap, function(on)
    ns.settings.minimap.show = on
    ns:Fire("SETTINGS_CHANGED", "minimap")
  end)
  attach(minimap, minimapSwitch)
  refreshers[#refreshers + 1] = function() minimapSwitch:SetValue(ns.settings.minimap.show) end

  local version = W.Text(container, 10, "regular", c.mute, "RIGHT")
  version:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -PAD, 6)
  version:SetText(ns.title .. " " .. tostring(ns.version) .. "  ·  Pretendard (OFL)  ·  Lucide (ISC)")
end

ns.Main:RegisterPage(page)
