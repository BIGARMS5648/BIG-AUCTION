-- A small stand-in for the WoW Forever client, enough to load BIG AUCTION and
-- drive it through its flows under plain Lua 5.1.
--
-- It is strict where that catches real mistakes:
--   * widgets only have the methods the Forever client documents for their
--     type (tests/forever_api.lua, generated from Blizzard's API docs), plus a
--     short list of long-standing methods Blizzard's own UI code calls
--   * C_* namespaces only have the functions the client documents
--   * RegisterEvent rejects event names the client does not know
--   * buying, posting and cancelling raise an error outside a mouse click
local M = {}

local api = dofile((MOCK_ROOT or "tests") .. "/forever_api.lua")
M.api = api

local unpack = unpack or table.unpack

-- The game's xpcall passes extra arguments on to the function (Blizzard's own
-- code relies on it); stock Lua 5.1 drops them.
local rawxpcall = xpcall
function xpcall(fn, handler, ...) -- luacheck: ignore
  local n = select("#", ...)
  if n == 0 then return rawxpcall(fn, handler) end
  local args = { ... }
  return rawxpcall(function() return fn(unpack(args, 1, n)) end, handler)
end

----------------------------------------------------------------------------
-- clock, timers, frames

M.time = 1000 -- GetTime()
M.serverTime = 1796000000 -- GetServerTime()
M.money = 500 * 10000
M.locale = "koKR"
M.faction = "Alliance"
M.npcFaction = "Alliance"
M.npcName = nil -- the NPC being talked to
M.trainer = nil -- { kind = "Tradeskills", skill = "Blacksmithing", step, services = { { name, type, cost, rank } } }
M.trainerFilters = { available = true, unavailable = true, used = false }
M.position = nil -- { x, y } on the current map, 0..1
M.areas = {} -- areaID -> name the client gives (C_Map.GetAreaInfo)
M.factions = {} -- factionID -> name
M.shift = false
M.cursor = { 0, 0 }
M.errors = {}
M.unknownEvents = {}
M.hardware = false
M.chat = {}
M.sounds = {}

local timers = {}
local frames = {} -- every frame, for OnUpdate and layout passes
local eventFrames = {} -- event -> { frame = true }

local function reportError(err)
  M.errors[#M.errors + 1] = tostring(err)
  return err
end

function M.call(fn, ...)
  return xpcall(fn, function(err) return reportError(debug.traceback(tostring(err), 2)) end, ...)
end

----------------------------------------------------------------------------
-- widget API sets

local function set(...)
  local out = {}
  for _, name in ipairs({ ... }) do
    for _, method in ipairs(api.widgets[name] or error("no widget docs for " .. name)) do out[method] = true end
  end
  return out
end

local REGION = { "SimpleScriptRegionAPI", "SimpleScriptRegionResizingAPI", "SimpleObjectAPI", "SimpleFrameScriptObjectAPI", "SimpleAnimatableObjectAPI" }
local function with(base, ...)
  local names = {}
  for _, n in ipairs(base) do names[#names + 1] = n end
  for _, n in ipairs({ ... }) do names[#names + 1] = n end
  return set(unpack(names))
end

local FRAME = with(REGION, "SimpleFrameAPI")
local ALLOWED = {
  Frame = FRAME,
  Button = with(REGION, "SimpleFrameAPI", "SimpleButtonAPI"),
  CheckButton = with(REGION, "SimpleFrameAPI", "SimpleButtonAPI", "SimpleCheckboxAPI"),
  EditBox = with(REGION, "SimpleFrameAPI", "SimpleEditBoxAPI"),
  Slider = with(REGION, "SimpleFrameAPI", "SimpleSliderAPI"),
  StatusBar = with(REGION, "SimpleFrameAPI", "SimpleStatusBarAPI"),
  ScrollFrame = with(REGION, "SimpleFrameAPI", "SimpleScrollFrameAPI"),
  GameTooltip = with(REGION, "SimpleFrameAPI", "FrameAPITooltip"),
  Minimap = with(REGION, "SimpleFrameAPI", "MinimapFrameAPI"),
  Texture = with(REGION, "SimpleRegionAPI", "SimpleTextureBaseAPI", "SimpleTextureAPI"),
  FontString = with(REGION, "SimpleRegionAPI", "SimpleFontStringAPI"),
  Line = with(REGION, "SimpleRegionAPI", "SimpleTextureBaseAPI", "SimpleLineAPI"),
  Font = set("SimpleFontAPI", "SimpleObjectAPI", "SimpleFrameScriptObjectAPI"),
}
-- Not in the generated docs, but called all over Blizzard's own Forever UI
-- code (checked against the "forever" branch of the interface export).
for _, name in ipairs({ "SetOwner", "AddLine", "AddDoubleLine", "SetHyperlink", "SetItemByID", "ClearLines", "NumLines" }) do
  ALLOWED.GameTooltip[name] = true
end
M.ALLOWED = ALLOWED

----------------------------------------------------------------------------
-- layout: just enough anchoring maths for sizes to come out right

local H = { TOPLEFT = "l", LEFT = "l", BOTTOMLEFT = "l", TOPRIGHT = "r", RIGHT = "r", BOTTOMRIGHT = "r", TOP = "c", BOTTOM = "c", CENTER = "c" }
local V = { TOPLEFT = "t", TOP = "t", TOPRIGHT = "t", BOTTOMLEFT = "b", BOTTOM = "b", BOTTOMRIGHT = "b", LEFT = "c", RIGHT = "c", CENTER = "c" }

local SCREEN_W, SCREEN_H = 1920, 1080
local resolving = {}

-- advance widths of the bundled fonts (tools/preview/gen_font_metrics.py)
local metricsOk, fontMetrics = pcall(dofile, (MOCK_ROOT or "tests") .. "/font_metrics.lua")
if not metricsOk then fontMetrics = nil end

local function codepoint(char)
  local b1, b2, b3 = char:byte(1, 3)
  if #char == 1 then return b1 end
  if #char == 2 then return (b1 - 192) * 64 + (b2 - 128) end
  if #char == 3 then return (b1 - 224) * 4096 + (b2 - 128) * 64 + (b3 - 128) end
  return 0x10000
end

function M.plainText(text)
  return ((text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""))
end

local function textWidth(object)
  local text = M.plainText(object.text)
  local file = (object.fontFile or ""):lower()
  local weight = (file:find("semibold") and "semibold") or (file:find("bold") and "bold") or "regular"
  local metrics = fontMetrics and fontMetrics[weight]
  local width = 0
  for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local advance
    if metrics then
      local cp = codepoint(char)
      if cp >= 32 and cp < 127 then
        advance = metrics.ascii[cp - 31]
      elseif cp >= 0xAC00 and cp <= 0xD7A3 then
        advance = metrics.hangul
      else
        advance = metrics.extra[cp] or metrics.hangul
      end
      advance = advance / 1000
    else
      advance = #char > 1 and 1 or 0.55
    end
    width = width + advance
  end
  return width * (object.fontSize or 12)
end

local function rect(object)
  -- returns left, bottom, width, height
  if object == M.UIParent or object == nil then return 0, 0, SCREEN_W, SCREEN_H end
  if resolving[object] then return 0, 0, object.width or 0, object.height or 0 end
  resolving[object] = true
  local hx, vy = {}, {}
  for _, p in ipairs(object.points) do
    local l, b, w, h = rect(p.relativeTo or object.parent or M.UIParent)
    local rx = H[p.relativePoint]
    local x = (rx == "l" and l) or (rx == "r" and l + w) or (l + w / 2)
    local ry = V[p.relativePoint]
    local y = (ry == "b" and b) or (ry == "t" and b + h) or (b + h / 2)
    hx[H[p.point]] = x + (p.x or 0)
    vy[V[p.point]] = y + (p.y or 0)
  end
  local width = object.width
  if object.objectType == "FontString" and not width then width = textWidth(object) end
  width = width or 0
  local height = object.height
  if object.objectType == "FontString" and not height then height = (object.fontSize or 12) * 1.2 end
  height = height or 0
  local left, bottom
  if hx.l and hx.r then
    left, width = hx.l, hx.r - hx.l
  elseif hx.l then
    left = hx.l
  elseif hx.r then
    left = hx.r - width
  elseif hx.c then
    left = hx.c - width / 2
  else
    left = 0
  end
  if vy.b and vy.t then
    bottom, height = vy.b, vy.t - vy.b
  elseif vy.b then
    bottom = vy.b
  elseif vy.t then
    bottom = vy.t - height
  elseif vy.c then
    bottom = vy.c - height / 2
  else
    bottom = 0
  end
  resolving[object] = nil
  return left, bottom, width, height
end
M.rect = rect
M.H, M.V = H, V

----------------------------------------------------------------------------
-- widget objects

local methods = {} -- shared implementations; everything else allowed is a no-op
local NOOP = function() end

local function isVisible(object)
  while object and object ~= M.UIParent do
    if not object.shown then return false end
    object = object.parent
  end
  return true
end

local function runScript(object, name, ...)
  local handler = object.scripts and object.scripts[name]
  if handler then M.call(handler, object, ...) end
end
M.runScript = runScript

local function visibilityChanged(object, wasVisible)
  local now = isVisible(object)
  if now == wasVisible then return end
  runScript(object, now and "OnShow" or "OnHide")
  for _, child in ipairs(object.children or {}) do
    if child.shown then
      -- the child's own flag did not change, its effective visibility did
      runScript(child, now and "OnShow" or "OnHide")
      for _, grandchild in ipairs(child.children or {}) do
        if grandchild.shown then visibilityChanged(grandchild, not now) end
      end
    end
  end
end

function methods:Show() self:SetShown(true) end
function methods:Hide() self:SetShown(false) end
function methods:SetShown(shown)
  shown = shown and true or false
  if self.shown == shown then return end
  local was = isVisible(self)
  self.shown = shown
  if self.scripts then visibilityChanged(self, was) end
end
function methods:IsShown() return self.shown end
function methods:IsVisible() return isVisible(self) end
function methods:GetParent() return self.parent end
function methods:SetParent(parent) self.parent = parent end
function methods:GetName() return self.name end
function methods:GetObjectType() return self.objectType end
function methods:IsObjectType(t) return self.objectType == t end

function methods:SetSize(w, h) self.width, self.height = w, h end
function methods:SetWidth(w) self.width = w end
function methods:SetHeight(h) self.height = h end
function methods:GetWidth() local _, _, w = rect(self) return w end
function methods:GetHeight() local _, _, _, h = rect(self) return h end
function methods:GetSize() local _, _, w, h = rect(self) return w, h end
function methods:GetLeft() return (rect(self)) end
function methods:GetBottom() local _, b = rect(self) return b end
function methods:GetRight() local l, _, w = rect(self) return l + w end
function methods:GetTop() local _, b, _, h = rect(self) return b + h end
function methods:GetCenter() local l, b, w, h = rect(self) return l + w / 2, b + h / 2 end
function methods:GetRect() return rect(self) end
function methods:GetEffectiveScale() return 1 end
function methods:GetScale() return self.scale or 1 end
function methods:SetScale(scale) self.scale = scale end
function methods:ClearAllPoints() self.points = {} end
function methods:SetPoint(point, a, b, c, d)
  assert(type(point) == "string" and H[point], "SetPoint: bad point " .. tostring(point))
  local relativeTo, relativePoint, x, y
  if type(a) == "number" then
    x, y = a, b
  elseif type(a) == "string" then
    -- SetPoint("TOP", "BOTTOM", x, y) is not used by the addon: treat as an error
    error("SetPoint: relative frame expected, got a string", 2)
  else
    relativeTo, relativePoint, x, y = a, b, c, d
  end
  if relativeTo ~= nil then assert(type(relativeTo) == "table" and relativeTo.points, "SetPoint: bad relative region") end
  if relativePoint ~= nil then assert(H[relativePoint], "SetPoint: bad relative point " .. tostring(relativePoint)) end
  for i, p in ipairs(self.points) do
    if p.point == point then table.remove(self.points, i) break end
  end
  self.points[#self.points + 1] = { point = point, relativeTo = relativeTo, relativePoint = relativePoint or point, x = x or 0, y = y or 0 }
end
function methods:SetAllPoints(relativeTo)
  self.points = {
    { point = "TOPLEFT", relativeTo = relativeTo, relativePoint = "TOPLEFT", x = 0, y = 0 },
    { point = "BOTTOMRIGHT", relativeTo = relativeTo, relativePoint = "BOTTOMRIGHT", x = 0, y = 0 },
  }
end
function methods:GetNumPoints() return #self.points end
function methods:GetPoint(index)
  local p = self.points[index or 1]
  if not p then return nil end
  return p.point, p.relativeTo or self.parent, p.relativePoint, p.x, p.y
end

function methods:SetScript(name, handler)
  assert(type(name) == "string", "SetScript: script name expected")
  assert(handler == nil or type(handler) == "function", "SetScript: function expected for " .. name)
  self.scripts[name] = handler
end
function methods:GetScript(name) return self.scripts[name] end
function methods:HasScript() return true end
function methods:HookScript(name, handler)
  assert(type(handler) == "function", "HookScript: function expected")
  local previous = self.scripts[name]
  if previous then
    self.scripts[name] = function(...)
      previous(...)
      handler(...)
    end
  else
    self.scripts[name] = handler
  end
end

function methods:RegisterEvent(event)
  local known = false
  for _, name in ipairs(api.events) do
    if name == event then known = true break end
  end
  if not known then
    M.unknownEvents[#M.unknownEvents + 1] = event
    error("Frame:RegisterEvent(): Attempt to register unknown event \"" .. tostring(event) .. "\"", 2)
  end
  eventFrames[event] = eventFrames[event] or {}
  eventFrames[event][self] = true
  return true
end
function methods:UnregisterEvent(event)
  if eventFrames[event] then eventFrames[event][self] = nil end
end

local LAYERS = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
local function region(objectType, parent, name, layer, sublevel)
  assert(layer == nil or LAYERS[layer], "bad draw layer " .. tostring(layer))
  assert(sublevel == nil or (type(sublevel) == "number" and sublevel >= -8 and sublevel <= 7), "bad sublevel " .. tostring(sublevel))
  local object = M.newRegion(objectType, parent, name)
  object.layer, object.sublevel = LAYERS[layer or "ARTWORK"], sublevel or 0
  return object
end
function methods:CreateTexture(name, layer, template, sublevel) return region("Texture", self, name, layer, sublevel) end
function methods:CreateFontString(name, layer, template) return region("FontString", self, name, layer) end
function methods:CreateLine(name, layer, template, sublevel) return region("Line", self, name, layer, sublevel) end
function methods:SetClipsChildren(clips) self.clips = clips and true or false end
function methods:SetWordWrap(wrap) self.wrap = wrap and true or false end

function methods:SetFrameLevel(level) self.level = level end
function methods:GetFrameLevel() return self.level or 1 end
function methods:SetFrameStrata(strata) self.strata = strata end
function methods:GetFrameStrata() return self.strata or "MEDIUM" end
function methods:SetAlpha(alpha) self.alpha = alpha end
function methods:GetAlpha() return self.alpha or 1 end
function methods:EnableMouse(enabled) self.mouse = enabled end
function methods:IsMouseEnabled() return self.mouse or false end
function methods:SetMovable(m) self.movable = m end
function methods:IsMovable() return self.movable or false end

-- text
function methods:SetText(text)
  assert(text == nil or type(text) == "string" or type(text) == "number", "SetText: string expected, got " .. type(text))
  if self.objectType == "FontString" then assert(self.fontSize, "FontString:SetText(): Font not set") end
  text = text ~= nil and tostring(text) or ""
  local changed = self.text ~= text
  self.text = text
  if self.objectType == "EditBox" and changed then runScript(self, "OnTextChanged", false) end
end
function methods:GetText() return self.text end
function methods:SetFormattedText(format, ...) self:SetText(format:format(...)) end
function methods:GetStringWidth() return textWidth(self) end
function methods:GetUnboundedStringWidth() return textWidth(self) end
function methods:GetStringHeight() return (self.fontSize or 12) * 1.2 end
function methods:SetFont(file, size, flags)
  assert(type(file) == "string", "SetFont: font file expected")
  assert(type(size) == "number" and size > 0, "SetFont: font height expected")
  self.fontFile, self.fontSize = file, size
  return true
end
function methods:GetFont() return self.fontFile or "Fonts\\FRIZQT__.TTF", self.fontSize or 12, "" end
function methods:SetFontObject(font)
  assert(type(font) == "table", "SetFontObject: font object expected")
  self.fontFile, self.fontSize = font.fontFile or "Fonts\\FRIZQT__.TTF", font.fontSize or 12
end
function methods:SetTextColor(r, g, b, a)
  assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "SetTextColor: numbers expected")
  self.color = { r, g, b, a }
end
function methods:SetJustifyH(j)
  assert(j == "LEFT" or j == "RIGHT" or j == "CENTER", "SetJustifyH: " .. tostring(j))
  self.justifyH = j
end
function methods:SetJustifyV(j) assert(j == "TOP" or j == "MIDDLE" or j == "BOTTOM", "SetJustifyV: " .. tostring(j)) end

-- textures
function methods:SetTexture(texture)
  assert(texture == nil or type(texture) == "string" or type(texture) == "number", "SetTexture: asset expected")
  self.texture = texture
  if type(texture) == "string" and texture:find("AddOns\\BigAuction") then M.usedMedia[texture] = true end
  return true
end
function methods:GetTexture() return self.texture end
function methods:SetColorTexture(r, g, b, a)
  assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "SetColorTexture: numbers expected")
  self.texture = "color"
  self.colorTexture = { r, g, b, a or 1 }
end
function methods:SetVertexColor(r, g, b, a)
  assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "SetVertexColor: numbers expected")
  self.vertex = { r, g, b, a }
end
function methods:SetTexCoord(...)
  local n = select("#", ...)
  assert(n == 4 or n == 8, "SetTexCoord: 4 or 8 numbers expected")
  self.coords = { ... }
end
function methods:SetThickness(t)
  assert(type(t) == "number")
  self.thickness = t
end
function methods:SetStartPoint(point, relativeTo, x, y)
  assert(H[point] and type(relativeTo) == "table", "SetStartPoint: point and region expected")
  self.from = { point = point, relativeTo = relativeTo, x = x or 0, y = y or 0 }
end
function methods:SetEndPoint(point, relativeTo, x, y)
  assert(H[point] and type(relativeTo) == "table", "SetEndPoint: point and region expected")
  self.to = { point = point, relativeTo = relativeTo, x = x or 0, y = y or 0 }
end

-- buttons
function methods:SetEnabled(enabled) self.enabled = enabled and true or false end
function methods:Enable() self.enabled = true end
function methods:Disable() self.enabled = false end
function methods:IsEnabled() return self.enabled ~= false end
function methods:RegisterForClicks(...)
  for _, click in ipairs({ ... }) do
    assert(type(click) == "string" and (click:find("Up$") or click:find("Down$")), "RegisterForClicks: bad click type " .. tostring(click))
  end
end
function methods:RegisterForDrag(...) end
function methods:Click(button) M.click(self, button) end

-- sliders
function methods:SetMinMaxValues(low, high) self.low, self.high = low, high end
function methods:GetMinMaxValues() return self.low, self.high end
function methods:SetValueStep(step) self.step = step end
function methods:SetValue(value)
  local changed = self.value ~= value
  self.value = value
  if self.thumb and self.low and self.high and self.high > self.low then
    local _, _, width = rect(self)
    self.thumb.points[1].x = (value - self.low) / (self.high - self.low) * width
  end
  if changed and self.objectType == "Slider" then runScript(self, "OnValueChanged", value, false) end
end
function methods:GetValue() return self.value end
function methods:SetThumbTexture(asset)
  self.thumb = region("Texture", self, nil, "OVERLAY")
  if type(asset) == "string" then self.thumb:SetTexture(asset) end
  -- the client keeps the thumb on the track at the current value
  self.thumb.points = { { point = "CENTER", relativeTo = self, relativePoint = "LEFT", x = 0, y = 0 } }
end
function methods:GetThumbTexture() return self.thumb end
function methods:SetOrientation(o) assert(o == "HORIZONTAL" or o == "VERTICAL") end

-- edit boxes
function methods:SetFocus() self.focus = true runScript(self, "OnEditFocusGained") end
function methods:ClearFocus()
  if self.focus then
    self.focus = false
    runScript(self, "OnEditFocusLost")
  end
end
function methods:HasFocus() return self.focus or false end

-- tooltips
function methods:SetOwner(owner, anchor)
  assert(type(owner) == "table" and type(anchor) == "string", "SetOwner: owner and anchor expected")
  self.lines = {}
  self.owner = owner
end
function methods:AddLine(text, r, g, b, wrap)
  assert(type(text) == "string", "AddLine: text expected")
  self.lines = self.lines or {}
  self.lines[#self.lines + 1] = { text, color = { r or 1, g or 0.82, b or 0 }, wrap = wrap and true or false }
end
function methods:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
  assert(type(left) == "string" and type(right) == "string", "AddDoubleLine: two texts expected")
  self.lines = self.lines or {}
  self.lines[#self.lines + 1] = { left, right, color = { lr or 1, lg or 0.82, lb or 0 }, rightColor = { rr or 1, rg or 0.82, rb or 0 } }
end
function methods:SetHyperlink(link) assert(type(link) == "string", "SetHyperlink: link expected") self.lines = { { link } } end
function methods:SetItemByID(id) assert(type(id) == "number", "SetItemByID: item ID expected") self.lines = { { "item " .. id } } end

-- moving
function methods:StartMoving() self.moving = true end
function methods:StopMovingOrSizing() self.moving = false end

local function widgetIndex(objectType)
  local allowed = ALLOWED[objectType] or error("unknown widget type " .. tostring(objectType))
  return function(self, key)
    if allowed[key] then return methods[key] or NOOP end
    return nil -- a method the client does not have: calling it fails, as in game
  end
end
local metas = {}
local function meta(objectType)
  local m = metas[objectType]
  if not m then
    m = { __index = widgetIndex(objectType) }
    metas[objectType] = m
  end
  return m
end

local created = 0
function M.newRegion(objectType, parent, name)
  created = created + 1
  local object = setmetatable({
    objectType = objectType, parent = parent, name = name, points = {}, shown = true, scripts = nil, order = created,
  }, meta(objectType))
  if parent then
    parent.regions = parent.regions or {}
    parent.regions[#parent.regions + 1] = object
  end
  return object
end

local FRAME_TYPES = { Frame = true, Button = true, CheckButton = true, EditBox = true, Slider = true, StatusBar = true, ScrollFrame = true, GameTooltip = true }

function M.CreateFrame(frameType, name, parent, template)
  assert(FRAME_TYPES[frameType], "CreateFrame: unknown frame type " .. tostring(frameType))
  assert(name == nil or type(name) == "string", "CreateFrame: name must be a string")
  assert(parent == nil or (type(parent) == "table" and parent.points), "CreateFrame: bad parent")
  assert(template == nil, "CreateFrame: the addon should not need templates")
  created = created + 1
  local frame = setmetatable({
    objectType = frameType, parent = parent, name = name, points = {}, shown = true, scripts = {}, children = {}, order = created,
  }, meta(frameType))
  if parent then parent.children[#parent.children + 1] = frame end
  frames[#frames + 1] = frame
  if name then _G[name] = frame end
  return frame
end

----------------------------------------------------------------------------
-- driving the simulation

function M.fireEvent(event, ...)
  local known = false
  for _, name in ipairs(api.events) do
    if name == event then known = true break end
  end
  assert(known, "mock fired an event the client does not have: " .. event)
  local list = {}
  for frame in pairs(eventFrames[event] or {}) do list[#list + 1] = frame end
  for _, frame in ipairs(list) do runScript(frame, "OnEvent", event, ...) end
end

-- Anchors that pull one axis two ways (a centre point together with an edge
-- point, e.g. BOTTOMLEFT + RIGHT) lay out differently in the game than they
-- look: collect them so a test can fail on them.
M.anchorProblems = {}
local function checkAnchors(object)
  local points = object.points
  if not points or #points < 2 then return end
  local h, v = {}, {}
  for _, p in ipairs(points) do
    h[H[p.point]] = true
    v[V[p.point]] = true
  end
  local bad = (h.c and (h.l or h.r)) or (v.c and (v.t or v.b))
  if bad then
    local names = {}
    for _, p in ipairs(points) do names[#names + 1] = p.point end
    local id = tostring(object.name or object.objectType) .. " " .. table.concat(names, "+")
    if object.text then id = id .. " '" .. M.plainText(object.text):sub(1, 30) .. "'" end
    M.anchorProblems[id] = true
  end
end

function M.checkAllAnchors()
  for i = 1, #frames do
    local frame = frames[i]
    checkAnchors(frame)
    for _, region in ipairs(frame.regions or {}) do checkAnchors(region) end
  end
  local list = {}
  for id in pairs(M.anchorProblems) do list[#list + 1] = id end
  table.sort(list)
  return list
end

-- fire OnSizeChanged for frames whose resolved size changed
function M.layout()
  for _ = 1, 6 do
    local changed = false
    for i = 1, #frames do
      local frame = frames[i]
      if frame.scripts.OnSizeChanged then
        local _, _, w, h = rect(frame)
        if frame.lastW ~= w or frame.lastH ~= h then
          frame.lastW, frame.lastH = w, h
          changed = true
          runScript(frame, "OnSizeChanged", w, h)
        end
      end
    end
    if not changed then break end
  end
end

local STEP = 0.02
function M.advance(seconds)
  local target = M.time + seconds
  while M.time < target do
    M.time = M.time + STEP
    M.serverTime = M.serverTime + STEP
    -- timers that are due, in order
    table.sort(timers, function(a, b) return a.at < b.at end)
    local due = {}
    while timers[1] and timers[1].at <= M.time do due[#due + 1] = table.remove(timers, 1) end
    for _, timer in ipairs(due) do
      if not timer.cancelled then
        M.call(timer.fn, timer)
        if timer.every and not timer.cancelled then
          timer.at = M.time + timer.every
          timers[#timers + 1] = timer
        end
      end
    end
    for i = 1, #frames do
      local frame = frames[i]
      if frame.scripts.OnUpdate and isVisible(frame) then runScript(frame, "OnUpdate", STEP) end
    end
  end
  M.layout()
end

-- a mouse click: the only moment protected auction functions may be called
function M.click(button, mouseButton)
  assert(button and button.objectType, "click: not a widget")
  if not isVisible(button) then error("click on a hidden widget", 2) end
  if button.enabled == false then return false end
  M.hardware = true
  runScript(button, "OnMouseDown", mouseButton or "LeftButton")
  runScript(button, "OnMouseUp", mouseButton or "LeftButton")
  runScript(button, "OnClick", mouseButton or "LeftButton", false)
  M.hardware = false
  return true
end

function M.hover(widget)
  runScript(widget, "OnEnter")
  runScript(widget, "OnLeave")
end

-- the pointer comes to rest on a widget (and stays)
function M.enter(widget)
  runScript(widget, "OnEnter")
end

-- every widget below a frame, depth first
function M.walk(frame, visit)
  visit(frame)
  for _, region in ipairs(frame.regions or {}) do visit(region) end
  for _, child in ipairs(frame.children or {}) do M.walk(child, visit) end
end

-- the first visible widget whose text contains `needle`
function M.findText(root, needle)
  local found
  M.walk(root, function(object)
    if not found and object.text and object.text:find(needle, 1, true) and isVisible(object) then found = object end
  end)
  return found
end

-- the visible button holding a label with that text
function M.findButton(root, needle)
  local label = M.findText(root, needle)
  local object = label
  while object do
    if object.objectType == "Button" and object.scripts and object.scripts.OnClick then return object end
    object = object.parent
  end
  return nil
end

----------------------------------------------------------------------------
-- world: items, bags, the auction house

M.items = {} -- itemID -> { name, quality, classID, sellPrice, commodity, cached }
M.bags = { [0] = {}, [1] = {}, [2] = {}, [3] = {}, [4] = {} } -- bag -> slot -> { itemID, count, link, bound }
M.bagSize = 16
M.auctions = {} -- list of { id, itemID, count, buyout (total), owner, link, itemLevel, suffix }
M.owned = {}
M.cvars = {}
M.replicate = nil
M.replicateDelay = 0.4
M.replicateAllowedAt = 0
M.dropQueries = 0 -- swallow this many queries without an answer (the client does that at times)
M.merchantRefuses = {}

local nextAuctionID = 9000

-- name of a random suffix variant of an item
M.variantName = function(name) return name .. " of the Test" end

function M.addItem(itemID, def)
  def.cached = def.cached ~= false
  M.items[itemID] = def
end

function M.itemLink(itemID, bonus)
  local item = M.items[itemID]
  local name = item and item.name or "?"
  if bonus then name = M.variantName(name) end
  local bonusPart = bonus and ("1:" .. bonus) or "0"
  -- item:id:enchant:gem1:gem2:gem3:gem4:suffixID:uniqueID:linkLevel:specID:modifiersMask:itemContext:numBonusIDs[:bonusIDs]
  return ("|cffffffff|Hitem:%d::::::::60::::%s:::::|h[%s]|h|r"):format(itemID, bonusPart, name)
end

function M.addAuction(itemID, count, unitPrice, options)
  options = options or {}
  nextAuctionID = nextAuctionID + 1
  local item = M.items[itemID]
  local auction = {
    id = nextAuctionID, itemID = itemID, count = count, buyout = unitPrice * count, unit = unitPrice,
    band = options.band or 3, -- AuctionHouseTimeLeftBand: 0 short .. 3 very long
    owner = options.owner, bonus = options.bonus, itemLevel = options.itemLevel or (item and item.itemLevel) or 0,
    -- every suffix is listed under its own auction house key
    suffix = options.bonus and (tonumber(options.bonus) % 1000 + 1) or 0,
  }
  if item and (item.classID == 2 or item.classID == 4) then auction.link = M.itemLink(itemID, options.bonus) end
  M.auctions[#M.auctions + 1] = auction
  return auction
end

local function sameKey(a, b)
  return a.itemID == b.itemID and (a.itemLevel or 0) == (b.itemLevel or 0) and (a.itemSuffix or 0) == (b.itemSuffix or 0)
end

local function auctionKey(auction)
  return { itemID = auction.itemID, itemLevel = auction.itemLevel or 0, itemSuffix = auction.suffix or 0, battlePetSpeciesID = 0 }
end

local function requireHardware(name)
  if not M.hardware then error(name .. " was called outside a hardware event (mouse click)", 3) end
end

local function requireOpen(name)
  if not M.ahOpen then error(name .. " called while the auction house is closed", 3) end
end

local function later(delay, fn)
  timers[#timers + 1] = { at = M.time + delay, fn = fn }
end

-- search state held by the "client"
local browse = { rows = {}, sent = 0, all = {} }
local PAGE = 50

local AH = {}

-- one message in flight: the client is not ready again before the server answered
M.throttleBusy = false
function AH.IsThrottledMessageSystemReady() return M.ahOpen and not M.throttleBusy end

-- the client sent a message; `answer` runs when the server's answer arrives
local function throttled(delay, answer)
  M.throttleBusy = true
  later(delay, function()
    M.fireEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    M.throttleBusy = false
    M.fireEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
    M.fireEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    answer()
  end)
end

function AH.MakeItemKey(itemID, itemLevel, itemSuffix, battlePetSpeciesID)
  assert(type(itemID) == "number", "MakeItemKey: itemID expected")
  return { itemID = itemID, itemLevel = itemLevel or 0, itemSuffix = itemSuffix or 0, battlePetSpeciesID = battlePetSpeciesID or 0 }
end

function AH.GetItemKeyInfo(itemKey)
  local item = M.items[itemKey.itemID]
  if not item then return nil end
  return {
    itemID = itemKey.itemID, battlePetSpeciesID = 0,
    itemName = (itemKey.itemSuffix or 0) ~= 0 and M.variantName(item.name) or item.name,
    quality = item.quality or 1, iconFileID = 134400, isPet = false, isCommodity = item.commodity or false,
    isEquipment = item.classID == 2 or item.classID == 4,
  }
end

function AH.ReplicateItems()
  requireOpen("ReplicateItems")
  M.replicateCalls = (M.replicateCalls or 0) + 1
  if M.time < M.replicateAllowedAt then return end -- silently ignored, as the server does
  M.replicateAllowedAt = M.time + 900
  local snapshot = {}
  for _, auction in ipairs(M.auctions) do snapshot[#snapshot + 1] = auction end
  later(M.replicateDelay, function()
    M.replicate = snapshot
    M.fireEvent("REPLICATE_ITEM_LIST_UPDATE")
  end)
end

function AH.GetNumReplicateItems() return M.replicate and #M.replicate or 0 end

function AH.GetReplicateItemInfo(index)
  assert(type(index) == "number", "GetReplicateItemInfo: index expected")
  local auction = M.replicate and M.replicate[index + 1]
  if not auction then return nil end
  local item = M.items[auction.itemID] or {}
  return item.name, 134400, auction.count, item.quality or 1, true, 1, nil, 0, 0, auction.buyout, 0, nil, nil,
    auction.owner, nil, 0, auction.itemID, item.cached
end

function AH.GetReplicateItemTimeLeft(index)
  local auction = M.replicate and M.replicate[index + 1]
  return auction and auction.band or 3
end

local BANDS = { [0] = { 0, 1800 }, [1] = { 1800, 7200 }, [2] = { 7200, 43200 }, [3] = { 43200, 172800 } }
function AH.GetTimeLeftBandInfo(band)
  local b = BANDS[band]
  assert(b, "GetTimeLeftBandInfo: band 0..3 expected")
  return b[1], b[2]
end

function AH.GetReplicateItemLink(index)
  local auction = M.replicate and M.replicate[index + 1]
  if not auction then return nil end
  return auction.link or M.itemLink(auction.itemID, auction.bonus)
end

local function browseRows(query)
  local groups, order = {}, {}
  local needle = (query.searchString or ""):lower()
  for _, auction in ipairs(M.auctions) do
    local item = M.items[auction.itemID]
    local name = (item and item.name or ""):lower()
    if needle == "" or name:find(needle, 1, true) then
      local id = auction.itemID .. ":" .. (auction.itemLevel or 0) .. ":" .. (auction.suffix or 0)
      local group = groups[id]
      if not group then
        group = { itemKey = auctionKey(auction), totalQuantity = 0, minPrice = auction.unit, containsOwnerItem = false }
        groups[id] = group
        order[#order + 1] = group
      end
      group.totalQuantity = group.totalQuantity + auction.count
      if auction.unit < group.minPrice then group.minPrice = auction.unit end
      if auction.owner then group.containsOwnerItem = true end
    end
  end
  table.sort(order, function(a, b) return a.minPrice < b.minPrice end)
  return order
end

function AH.SendBrowseQuery(query)
  requireOpen("SendBrowseQuery")
  assert(type(query) == "table" and type(query.searchString) == "string", "SendBrowseQuery: query.searchString expected")
  assert(type(query.sorts) == "table", "SendBrowseQuery: query.sorts expected")
  for _, sort in ipairs(query.sorts) do
    assert(type(sort.sortOrder) == "number" and type(sort.reverseSort) == "boolean", "SendBrowseQuery: bad sort entry")
  end
  M.browseQueries = (M.browseQueries or 0) + 1
  if M.dropQueries > 0 then
    M.dropQueries = M.dropQueries - 1
    return
  end
  browse.all = browseRows(query)
  browse.rows = {}
  throttled(0.15, function()
    for i = 1, math.min(PAGE, #browse.all) do browse.rows[i] = browse.all[i] end
    M.fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
  end)
end

function AH.RequestMoreBrowseResults()
  requireOpen("RequestMoreBrowseResults")
  throttled(0.1, function()
    local added = {}
    local from = #browse.rows
    for i = from + 1, math.min(from + PAGE, #browse.all) do
      browse.rows[i] = browse.all[i]
      added[#added + 1] = browse.all[i]
    end
    M.fireEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", added)
  end)
end

function AH.GetBrowseResults()
  local copy = {}
  for i, row in ipairs(browse.rows) do copy[i] = row end
  return copy
end

function AH.HasFullBrowseResults() return #browse.rows >= #browse.all end

local function itemRows(itemKey)
  -- identical auctions (same price) are grouped: quantity of them, buyout of one
  local rows, byPrice = {}, {}
  for _, auction in ipairs(M.auctions) do
    local item = M.items[auction.itemID]
    if not (item and item.commodity) and sameKey(auctionKey(auction), itemKey) then
      local id = auction.unit .. (auction.owner and "o" or "")
      local row = byPrice[id]
      if not row then
        row = {
          itemKey = auctionKey(auction), owners = {}, totalNumberOfOwners = 1, timeLeft = 3, auctionID = auction.id,
          quantity = 0, itemLink = auction.link or M.itemLink(auction.itemID, auction.bonus),
          containsOwnerItem = auction.owner ~= nil, containsAccountItem = false, containsSocketedItem = false,
          buyoutAmount = auction.unit,
        }
        byPrice[id] = row
        rows[#rows + 1] = row
      end
      row.quantity = row.quantity + 1
    end
  end
  table.sort(rows, function(a, b) return a.buyoutAmount < b.buyoutAmount end)
  return rows
end

local function commodityRows(itemID)
  local rows, byPrice = {}, {}
  for _, auction in ipairs(M.auctions) do
    local item = M.items[auction.itemID]
    if auction.itemID == itemID and item and item.commodity then
      local id = auction.unit .. (auction.owner and "o" or "")
      local row = byPrice[id]
      if not row then
        row = {
          itemID = itemID, quantity = 0, unitPrice = auction.unit, auctionID = auction.id, owners = {}, totalNumberOfOwners = 1,
          numOwnerItems = 0, containsOwnerItem = auction.owner ~= nil, containsAccountItem = false,
        }
        byPrice[id] = row
        rows[#rows + 1] = row
      end
      row.quantity = row.quantity + auction.count
      if auction.owner then row.numOwnerItems = row.numOwnerItems + auction.count end
    end
  end
  table.sort(rows, function(a, b) return a.unitPrice < b.unitPrice end)
  return rows
end

function AH.SendSearchQuery(itemKey, sorts, separateOwnerItems, minLevel, maxLevel)
  requireOpen("SendSearchQuery")
  assert(type(itemKey) == "table" and type(itemKey.itemID) == "number", "SendSearchQuery: itemKey expected")
  assert(type(sorts) == "table" and type(separateOwnerItems) == "boolean", "SendSearchQuery: sorts and separateOwnerItems expected")
  M.searchQueries = (M.searchQueries or 0) + 1
  if M.dropQueries > 0 then
    M.dropQueries = M.dropQueries - 1
    return
  end
  throttled(M.searchDelay or 0.15, function()
    -- results that did not change raise no event
    if M.silentResults then return end
    local item = M.items[itemKey.itemID]
    if item and item.commodity then
      M.fireEvent("COMMODITY_SEARCH_RESULTS_UPDATED", itemKey.itemID)
    else
      M.fireEvent("ITEM_SEARCH_RESULTS_UPDATED", M.serverKey(itemKey), nil)
    end
  end)
end

-- The key the server answers a search under: with M.levelKeys set, a key made
-- without its item level comes back with the level of the listed auctions.
function M.serverKey(itemKey)
  if M.levelKeys and (itemKey.itemLevel or 0) == 0 then
    for _, auction in ipairs(M.auctions) do
      if auction.itemID == itemKey.itemID and (auction.suffix or 0) == (itemKey.itemSuffix or 0) then
        return auctionKey(auction)
      end
    end
  end
  return itemKey
end

function AH.GetNumItemSearchResults(itemKey) return #itemRows(itemKey) end
function AH.GetItemSearchResultInfo(itemKey, index) return itemRows(itemKey)[index] end
function AH.GetNumCommoditySearchResults(itemID) return #commodityRows(itemID) end
function AH.GetCommoditySearchResultInfo(itemID, index) return commodityRows(itemID)[index] end
function AH.HasFullItemSearchResults() return true end
function AH.HasFullCommoditySearchResults() return true end

local function deliver(itemID, count)
  M.mailbox = M.mailbox or {}
  M.mailbox[#M.mailbox + 1] = { itemID = itemID, count = count }
end

function AH.PlaceBid(auctionID, amount)
  requireHardware("C_AuctionHouse.PlaceBid")
  requireOpen("PlaceBid")
  assert(type(auctionID) == "number" and type(amount) == "number", "PlaceBid: auctionID and amount expected")
  M.bids = (M.bids or 0) + 1
  later(0.1, function()
    for i, auction in ipairs(M.auctions) do
      if auction.id == auctionID then
        if auction.owner or amount < auction.buyout or M.money < amount then break end
        table.remove(M.auctions, i)
        M.money = M.money - amount
        deliver(auction.itemID, auction.count)
        M.fireEvent("PLAYER_MONEY")
        M.fireEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", auctionID)
        M.fireEvent("ITEM_SEARCH_RESULTS_UPDATED", auctionKey(auction), nil)
        return
      end
    end
    M.fireEvent("AUCTION_HOUSE_SHOW_ERROR", 4) -- ItemNotFound
  end)
end

local quote
function AH.StartCommoditiesPurchase(itemID, quantity)
  requireHardware("C_AuctionHouse.StartCommoditiesPurchase")
  requireOpen("StartCommoditiesPurchase")
  assert(type(itemID) == "number" and type(quantity) == "number" and quantity > 0, "StartCommoditiesPurchase: itemID and quantity expected")
  later(0.1, function()
    local left, total = quantity, 0
    for _, row in ipairs(commodityRows(itemID)) do
      if not row.containsOwnerItem then
        local take = math.min(left, row.quantity)
        total = total + take * row.unitPrice
        left = left - take
        if left == 0 then break end
      end
    end
    if left > 0 then
      quote = nil
      M.fireEvent("COMMODITY_PRICE_UNAVAILABLE")
      return
    end
    quote = { itemID = itemID, quantity = quantity, total = total }
    M.fireEvent("COMMODITY_PRICE_UPDATED", math.ceil(total / quantity), total)
  end)
end

function AH.ConfirmCommoditiesPurchase(itemID, quantity)
  requireOpen("ConfirmCommoditiesPurchase")
  assert(type(itemID) == "number" and type(quantity) == "number", "ConfirmCommoditiesPurchase: itemID and quantity expected")
  later(0.1, function()
    if not quote or quote.itemID ~= itemID or quote.quantity ~= quantity or M.money < quote.total then
      M.fireEvent("COMMODITY_PURCHASE_FAILED")
      return
    end
    local left = quantity
    table.sort(M.auctions, function(a, b)
      if a.unit ~= b.unit then return a.unit < b.unit end
      return a.id < b.id
    end)
    local i = 1
    while left > 0 and M.auctions[i] do
      local auction = M.auctions[i]
      if auction.itemID == itemID and not auction.owner then
        local take = math.min(left, auction.count)
        auction.count = auction.count - take
        auction.buyout = auction.unit * auction.count
        left = left - take
        if auction.count == 0 then
          table.remove(M.auctions, i)
        else
          i = i + 1
        end
      else
        i = i + 1
      end
    end
    M.money = M.money - quote.total
    deliver(itemID, quantity)
    quote = nil
    M.fireEvent("PLAYER_MONEY")
    M.fireEvent("COMMODITY_PURCHASE_SUCCEEDED")
  end)
end

function AH.CancelCommoditiesPurchase() quote = nil end
function AH.GetQuoteDurationRemaining() return quote and 20 or 0 end
function AH.SupportsCopperValues() return true end

local function locate(location)
  assert(type(location) == "table" and location.bagID and location.slotIndex, "ItemLocation expected")
  return M.bags[location.bagID] and M.bags[location.bagID][location.slotIndex]
end

local function bagTotal(itemID)
  local total = 0
  for _, bag in pairs(M.bags) do
    for _, slot in pairs(bag) do
      if slot.itemID == itemID and not slot.bound then total = total + slot.count end
    end
  end
  return total
end

local function takeFromBags(itemID, quantity)
  for _, bag in pairs(M.bags) do
    for index, slot in pairs(bag) do
      if quantity > 0 and slot.itemID == itemID and not slot.bound then
        local take = math.min(quantity, slot.count)
        slot.count = slot.count - take
        quantity = quantity - take
        if slot.count == 0 then bag[index] = nil end
      end
    end
  end
end

function AH.IsSellItemValid(location, displayError)
  local slot = locate(location)
  return slot ~= nil and not slot.bound
end
function AH.GetAvailablePostCount(location)
  local slot = locate(location)
  return slot and bagTotal(slot.itemID) or 0
end
function AH.GetItemCommodityStatus(location)
  local slot = locate(location)
  if not slot then return 0 end
  return M.items[slot.itemID].commodity and 2 or 1
end
function AH.CalculateItemDeposit(location, duration, quantity)
  assert(duration >= 1 and duration <= 3, "CalculateItemDeposit: duration 1..3 expected")
  return 100 * quantity
end
function AH.CalculateCommodityDeposit(itemID, duration, quantity)
  assert(duration >= 1 and duration <= 3, "CalculateCommodityDeposit: duration 1..3 expected")
  return 10 * quantity
end

local function post(location, duration, quantity, unit)
  local slot = locate(location)
  assert(slot, "post: empty bag slot")
  assert(duration >= 1 and duration <= 3 and quantity >= 1 and unit and unit > 0, "post: bad duration, quantity or price")
  local itemID = slot.itemID
  later(0.1, function()
    takeFromBags(itemID, quantity)
    local auction = M.addAuction(itemID, quantity, unit, { owner = "Me", bonus = slot.bonus })
    M.owned[#M.owned + 1] = {
      auctionID = auction.id, itemKey = auctionKey(auction), status = 0, quantity = quantity, buyoutAmount = unit,
      itemLink = auction.link or M.itemLink(itemID), timeLeftSeconds = 86400,
    }
    M.posted = (M.posted or 0) + 1
    M.fireEvent("BAG_UPDATE_DELAYED")
    M.fireEvent("AUCTION_HOUSE_AUCTION_CREATED", auction.id)
  end)
  return false
end

function AH.PostItem(location, duration, quantity, bid, buyout)
  requireHardware("C_AuctionHouse.PostItem")
  requireOpen("PostItem")
  return post(location, duration, quantity, buyout)
end
function AH.PostCommodity(location, duration, quantity, unitPrice)
  requireHardware("C_AuctionHouse.PostCommodity")
  requireOpen("PostCommodity")
  return post(location, duration, quantity, unitPrice)
end
function AH.ConfirmPostItem() requireHardware("C_AuctionHouse.ConfirmPostItem") end
function AH.ConfirmPostCommodity() requireHardware("C_AuctionHouse.ConfirmPostCommodity") end
function AH.CanCancelAuction(auctionID)
  for _, owned in ipairs(M.owned) do
    if owned.auctionID == auctionID then return owned.status == 0 end
  end
  return false
end
function AH.GetCancelCost(auctionID) return 0 end
function AH.CancelAuction(auctionID)
  requireHardware("C_AuctionHouse.CancelAuction")
  requireOpen("CancelAuction")
  later(0.1, function()
    for i, owned in ipairs(M.owned) do
      if owned.auctionID == auctionID then
        table.remove(M.owned, i)
        break
      end
    end
    for i, auction in ipairs(M.auctions) do
      if auction.id == auctionID then
        table.remove(M.auctions, i)
        M.addMail({ subject = "Auction cancelled: " .. M.items[auction.itemID].name, items = { { itemID = auction.itemID, count = auction.count } } })
        break
      end
    end
    M.cancelled = (M.cancelled or 0) + 1
    M.fireEvent("AUCTION_CANCELED", auctionID)
  end)
end
function AH.GetAuctionInfoByID(auctionID)
  for _, auction in ipairs(M.auctions) do
    if auction.id == auctionID then
      return { itemKey = auctionKey(auction), itemLink = auction.link or M.itemLink(auction.itemID, auction.bonus), buyoutAmount = auction.buyout }
    end
  end
  return nil
end

function AH.QueryOwnedAuctions(sorts)
  requireOpen("QueryOwnedAuctions")
  assert(type(sorts) == "table", "QueryOwnedAuctions: sorts expected")
  M.ownedQueries = (M.ownedQueries or 0) + 1
  later(0.1, function() M.fireEvent("OWNED_AUCTIONS_UPDATED") end)
end
function AH.GetOwnedAuctions()
  local copy = {}
  for i, auction in ipairs(M.owned) do copy[i] = auction end
  return copy
end
function AH.HasFullOwnedAuctionResults() return true end

-- someone buys one of our auctions
function M.sellOwned(auctionID, withMail)
  for _, owned in ipairs(M.owned) do
    if owned.auctionID == auctionID then
      owned.status = 1
      if withMail then
        local name = owned.itemLink and owned.itemLink:match("|h%[(.-)%]|h") or M.items[owned.itemKey.itemID].name
        local price = owned.buyoutAmount * owned.quantity
        local cut = math.floor(price * 0.05)
        M.addMail({
          subject = "Auction successful: " .. name, money = price - cut,
          invoice = { type = "seller", itemName = name, buyout = price, consignment = cut, count = owned.quantity },
        })
      end
    end
  end
  for i, auction in ipairs(M.auctions) do
    if auction.id == auctionID then table.remove(M.auctions, i) break end
  end
end

----------------------------------------------------------------------------
-- mailbox

M.inbox = {}
M.mailPending = false

-- mail: { sender, subject, money, cod, items = { { itemID, count } }, invoice = { type, itemName, buyout, consignment, count }, isGM }
function M.addMail(mail)
  mail.sender = mail.sender or "Auction House"
  mail.money = mail.money or 0
  mail.items = mail.items or {}
  M.inbox[#M.inbox + 1] = mail
  return mail
end

local function freeSlot()
  for bag = 0, 4 do
    for slot = 1, M.bagSize do
      if not M.bags[bag][slot] then return bag, slot end
    end
  end
  return nil
end

local function mailDone(index)
  local mail = M.inbox[index]
  if mail and mail.money == 0 and #mail.items == 0 and mail.sender == "Auction House" then
    table.remove(M.inbox, index)
  end
  M.mailPending = false
  M.fireEvent("MAIL_INBOX_UPDATE")
end

M.mailAPI = {
  GetInboxNumItems = function() return #M.inbox, #M.inbox end,
  GetInboxHeaderInfo = function(index)
    local mail = M.inbox[index]
    if not mail then return nil end
    return nil, nil, mail.sender, mail.subject, mail.money, mail.cod or 0, 30, #mail.items, false, false, false, true, mail.isGM or false
  end,
  GetInboxInvoiceInfo = function(index)
    local invoice = M.inbox[index] and M.inbox[index].invoice
    if not invoice then return nil end
    return invoice.type, invoice.itemName, "Buyer", 0, invoice.buyout, 0, invoice.consignment, 0, 0, 0, invoice.count, false
  end,
  HasInboxItem = function(index, attachment)
    local mail = M.inbox[index]
    return mail ~= nil and mail.items[attachment] ~= nil
  end,
  TakeInboxItem = function(index, attachment)
    assert(not M.mailPending, "TakeInboxItem while another mail command is pending")
    local mail = M.inbox[index]
    assert(mail and mail.items[attachment], "TakeInboxItem: no such attachment")
    M.mailPending = true
    later(0.1, function()
      local item = table.remove(mail.items, attachment)
      local bag, slot = freeSlot()
      assert(bag, "mock: no free bag slot")
      M.bags[bag][slot] = { itemID = item.itemID, count = item.count }
      M.mailTaken = (M.mailTaken or 0) + 1
      mailDone(index)
      M.fireEvent("BAG_UPDATE_DELAYED")
    end)
  end,
  TakeInboxMoney = function(index)
    assert(not M.mailPending, "TakeInboxMoney while another mail command is pending")
    local mail = M.inbox[index]
    assert(mail and mail.money > 0, "TakeInboxMoney: no money")
    M.mailPending = true
    later(0.1, function()
      M.money = M.money + mail.money
      mail.money = 0
      M.fireEvent("PLAYER_MONEY")
      mailDone(index)
    end)
  end,
}

function M.openMail()
  MailFrame:Show()
  M.fireEvent("MAIL_SHOW")
  M.fireEvent("MAIL_INBOX_UPDATE")
end
function M.closeMail()
  MailFrame:Hide()
  M.fireEvent("MAIL_CLOSED")
end

----------------------------------------------------------------------------
-- professions, merchants, loot

M.profession = nil -- { name, recipes = { [recipeID] = { output, min, max, learned, source, reagents = { { itemID, quantity } } } } }
M.showUnlearned = false
M.serverSendsUnlearned = true -- whether the game lists unlearned recipes at all (to be seen in game)
M.merchant = {} -- { { itemID, price, stack, available } }
M.mapID = 1429
M.maps = { [1429] = "Elwynn Forest", [1436] = "Westfall" }

function M.loot(link, quantity, guid)
  local text = quantity and quantity > 1 and ("You receive loot: %sx%d."):format(link, quantity) or ("You receive loot: %s."):format(link)
  M.fireEvent("CHAT_MSG_LOOT", text, "Me", "", "", "Me", "", 0, 0, "", 0, 1, guid or "Player-1-0001")
end

function M.lootMoney(copper)
  M.fireEvent("LOOT_OPENED")
  M.money = M.money + copper
  M.fireEvent("PLAYER_MONEY")
  M.fireEvent("LOOT_CLOSED")
end

function M.openAuctionHouse()
  M.throttleBusy = false
  M.ahOpen = true
  if AuctionHouseFrame then AuctionHouseFrame:Show() end
  M.fireEvent("AUCTION_HOUSE_SHOW")
end
function M.closeAuctionHouse()
  M.ahOpen = false
  if AuctionHouseFrame then AuctionHouseFrame:Hide() end
  M.fireEvent("AUCTION_HOUSE_CLOSED")
end

----------------------------------------------------------------------------
-- globals

local function strictNamespace(name, implemented)
  local known = {}
  for _, fn in ipairs(api.namespaces[name] or error("the client has no namespace " .. name)) do known[fn] = true end
  for fn in pairs(implemented) do
    if not known[fn] then error("mock implements " .. name .. "." .. fn .. ", which the client does not document") end
  end
  return setmetatable(implemented, {
    __index = function(_, key)
      if known[key] then
        return function() error("mock: " .. name .. "." .. key .. " is not simulated", 2) end
      end
      return nil -- not in the client: `C_X.Missing()` fails, `if C_X.Missing then` works
    end,
  })
end

function M.install()
  local G = _G
  M.usedMedia = {}

  G.UIParent = setmetatable({ objectType = "Frame", points = {}, shown = true, scripts = {}, children = {}, name = "UIParent" }, meta("Frame"))
  M.UIParent = G.UIParent
  G.CreateFrame = M.CreateFrame
  G.GameTooltip = M.CreateFrame("GameTooltip", "GameTooltip", G.UIParent)
  G.ItemRefTooltip = M.CreateFrame("GameTooltip", "ItemRefTooltip", G.UIParent)
  local minimap = setmetatable({ objectType = "Minimap", points = {}, shown = true, scripts = {}, children = {}, parent = G.UIParent, width = 140, height = 140 }, meta("Minimap"))
  minimap.points = { { point = "TOPRIGHT", relativePoint = "TOPRIGHT", x = -20, y = -20 } }
  G.Minimap = minimap
  G.GameFontNormal = setmetatable({ objectType = "Font", fontFile = "Fonts\\2002.TTF", fontSize = 12 }, { __index = function(self, key)
    if key == "GetFont" then return function(f) return f.fontFile, f.fontSize, "" end end
    return ALLOWED.Font[key] and NOOP or nil
  end })
  G.ChatFontNormal = G.GameFontNormal
  G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) M.chat[#M.chat + 1] = text end }
  G.UISpecialFrames = {}
  G.SlashCmdList = {}
  G.tinsert = table.insert
  G.SOUNDKIT = setmetatable({}, { __index = function(_, key) return key end })
  G.PlaySound = function(id) M.sounds[#M.sounds + 1] = id end
  G.geterrorhandler = function() return reportError end
  G.print = function(...) M.chat[#M.chat + 1] = table.concat({ ... }, " ") end
  G.ITEM_QUALITY_COLORS = {}
  local qualities = { [0] = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 0.12, 1, 0 }, { 0, 0.44, 0.87 }, { 0.64, 0.21, 0.93 }, { 1, 0.5, 0 } }
  for quality = 0, 5 do
    local q = qualities[quality]
    G.ITEM_QUALITY_COLORS[quality] = { r = q[1], g = q[2], b = q[3] }
  end
  G.NUM_BAG_SLOTS = 4
  G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
  G.HandleModifiedItemClick = function(link) M.linked = link return true end

  -- enums straight from the client documentation
  G.Enum = {}
  for name, fields in pairs(api.enums) do G.Enum[name] = fields end

  -- documented global functions the addon uses
  local documented = {}
  for _, name in ipairs(api.globals) do documented[name] = true end
  local function global(name, fn)
    assert(documented[name], "the client documents no global function " .. name)
    G[name] = fn
  end
  global("GetTime", function() return M.time end)
  global("GetServerTime", function() return math.floor(M.serverTime) end)
  global("GetMoney", function() return M.money end)
  global("GetLocale", function() return M.locale end)
  global("GetCurrentRegionName", function() return "KR" end)
  global("GetNormalizedRealmName", function() return "Forever" end)
  global("GetRealmName", function() return "Forever" end)
  global("UnitFactionGroup", function(unit)
    assert(unit == "player" or unit == "npc", "UnitFactionGroup: unexpected unit " .. tostring(unit))
    if unit == "npc" then return M.npcFaction end
    return M.faction
  end)
  global("IsShiftKeyDown", function() return M.shift end)
  global("IsControlKeyDown", function() return false end)
  global("GetCursorPosition", function() return M.cursor[1], M.cursor[2] end)
  global("debugprofilestop", function()
    -- every call "costs" a little, so jobs really do get split across frames
    M.profile = (M.profile or 0) + 0.3
    return M.profile
  end)

  G.C_Timer = strictNamespace("C_Timer", {
    After = function(delay, fn)
      assert(type(delay) == "number" and type(fn) == "function", "C_Timer.After: delay and function expected")
      timers[#timers + 1] = { at = M.time + delay, fn = fn }
    end,
    NewTicker = function(interval, fn)
      assert(type(interval) == "number" and type(fn) == "function", "C_Timer.NewTicker: interval and function expected")
      local timer = { at = M.time + interval, fn = fn, every = interval }
      function timer:Cancel() self.cancelled = true end
      timers[#timers + 1] = timer
      return timer
    end,
  })

  G.C_AddOns = strictNamespace("C_AddOns", {
    GetAddOnMetadata = function(addon, field) return field == "Version" and "test" or nil end,
  })

  G.C_CVar = strictNamespace("C_CVar", {
    GetCVar = function(name) return M.cvars[name] end,
    SetCVar = function(name, value)
      if M.cvars[name] == nil then error("SetCVar: unknown console variable " .. tostring(name), 2) end
      M.cvars[name] = tostring(value)
      return true
    end,
    RegisterCVar = function(name, value) M.cvars[name] = tostring(value or "") end,
  })

  G.C_GameRules = strictNamespace("C_GameRules", {
    IsGameRuleActive = function() return false end,
  })

  local pendingLoads = {}
  G.C_Item = strictNamespace("C_Item", {
    GetItemInfo = function(item)
      local itemID = type(item) == "number" and item or tonumber(tostring(item):match("item:(%d+)"))
      local def = itemID and M.items[itemID]
      if not def or not def.cached then return nil end
      local link = type(item) == "string" and item or M.itemLink(itemID)
      return def.name, link, def.quality or 1, 1, 1, "Type", "Sub", def.stack or 1, "", 134400, def.sellPrice or 0, def.classID or 15, 0,
        def.bindType or 0
    end,
    GetItemInfoInstant = function(item)
      local itemID = type(item) == "number" and item or tonumber(tostring(item):match("item:(%d+)"))
      local def = itemID and M.items[itemID]
      if not def then return nil end
      return itemID, "Type", "Sub", "", 134400, def.classID or 15, 0
    end,
    GetItemIconByID = function(itemID)
      assert(type(itemID) == "number", "GetItemIconByID: item ID expected")
      return 134400
    end,
    RequestLoadItemDataByID = function(itemID)
      assert(type(itemID) == "number", "RequestLoadItemDataByID: item ID expected")
      M.loadRequests = (M.loadRequests or 0) + 1
      if pendingLoads[itemID] then return end
      pendingLoads[itemID] = true
      later(0.3, function()
        pendingLoads[itemID] = nil
        if M.items[itemID] then
          M.items[itemID].cached = true
          M.fireEvent("GET_ITEM_INFO_RECEIVED", itemID, true)
          -- the game's item cache can drop an entry again right away
          if M.evict and M.evict[itemID] then M.items[itemID].cached = false end
        end
      end)
    end,
  })

  G.C_Container = strictNamespace("C_Container", {
    GetContainerNumSlots = function(bag) return M.bags[bag] and M.bagSize or 0 end,
    CalculateTotalNumberOfFreeBagSlots = function()
      local free = 0
      for bag = 0, 4 do
        for slot = 1, M.bagSize do
          if not M.bags[bag][slot] then free = free + 1 end
        end
      end
      return free
    end,
    GetContainerItemInfo = function(bag, slot)
      local entry = M.bags[bag] and M.bags[bag][slot]
      if not entry then return nil end
      return {
        itemID = entry.itemID, stackCount = entry.count, hyperlink = entry.link or M.itemLink(entry.itemID, entry.bonus),
        isBound = entry.bound or false, isLocked = false, quality = 1, iconFileID = 134400,
      }
    end,
    UseContainerItem = function(bag, slot)
      local entry = M.bags[bag] and M.bags[bag][slot]
      if not entry or not M.merchantOpen then return end
      if M.merchantRefuses[entry.itemID] then return end
      M.money = M.money + (M.items[entry.itemID].sellPrice or 0) * entry.count
      M.vendored = (M.vendored or 0) + entry.count
      M.bags[bag][slot] = nil
      later(0.05, function() M.fireEvent("BAG_UPDATE_DELAYED") end)
    end,
  })

  G.C_TooltipInfo = strictNamespace("C_TooltipInfo", {
    GetItemByID = function(itemID)
      local def = M.items[itemID]
      local lines = { { type = G.Enum.TooltipDataLineType.ItemName } }
      if def and (def.sellPrice or 0) > 0 and not M.merchantRefuses[itemID] then
        lines[#lines + 1] = { type = G.Enum.TooltipDataLineType.SellPrice }
      end
      return { lines = lines }
    end,
  })

  G.C_AuctionHouse = strictNamespace("C_AuctionHouse", AH)

  -- documented globals for units
  global("UnitGUID", function(unit) return unit == "player" and "Player-1-0001" or nil end)
  global("UnitName", function(unit)
    if unit == "npc" then return M.npcName end
    return unit == "player" and "Me" or nil
  end)
  global("GetZoneText", function() return M.maps[M.mapID] or "" end)
  global("GetSubZoneText", function() return M.subZone or "" end)
  global("UnitFullName", function(unit) return unit == "player" and "Me" or nil, "Forever" end)
  global("Ambiguate", function(name) return (name:gsub("%-.*$", "")) end)

  -- Not in the generated documentation, but called by Blizzard's own UI code
  -- that the Forever client loads (checked against the "forever" branch of
  -- the interface export): MailFrame.lua, MerchantFrame.lua, and
  -- hooksecurefunc everywhere.
  for name, fn in pairs(M.mailAPI) do G[name] = fn end
  -- Blizzard_TrainerUI.lua (loaded by the Forever client for every trainer)
  local function trainerList()
    local list = {}
    local filters = M.trainerFilters
    for _, service in ipairs(M.trainer and M.trainer.services or {}) do
      if filters[service.type or "available"] then list[#list + 1] = service end
    end
    return list
  end
  G.GetNumTrainerServices = function() return M.trainer and #trainerList() or 0 end
  G.GetTrainerServiceInfo = function(index)
    local service = trainerList()[index]
    if not service then return nil end
    return service.name, service.type or "available", 134400, service.level or 0, "", M.trainer.category or ""
  end
  G.GetTrainerServiceCost = function(index)
    local service = trainerList()[index]
    return service and service.cost or 0, true
  end
  G.GetTrainerServiceSkillReq = function(index)
    local service = trainerList()[index]
    if not service or not service.rank then return nil end
    return M.trainer.skill, service.rank, true
  end
  G.GetTrainerServiceStepIndex = function() return M.trainer and M.trainer.step or nil end
  G.GetTrainerServiceTypeFilter = function(kind)
    assert(type(kind) == "string", "GetTrainerServiceTypeFilter: type expected")
    return M.trainerFilters[kind] and true or false
  end
  G.IsTradeskillTrainer = function() return M.trainer ~= nil and M.trainer.kind == "Tradeskills" end
  G.GetMerchantNumItems = function() return #M.merchant end
  G.GetMerchantItemID = function(index) return M.merchant[index] and M.merchant[index].itemID end
  G.hooksecurefunc = function(target, name, hook)
    if type(target) == "string" then target, name, hook = G, target, name end
    local original = rawget(target, name)
    assert(type(original) == "function", "hooksecurefunc: no function " .. tostring(name))
    rawset(target, name, function(...)
      local results = { original(...) }
      hook(...)
      return unpack(results)
    end)
  end

  local undocumented = { C_TradeSkillUI = { GetFilteredRecipeIDs = true, GetRecipeSourceText = true } }
  local function namespace(name, implemented)
    local extra = {}
    for fn in pairs(undocumented[name] or {}) do
      extra[fn] = implemented[fn]
      implemented[fn] = nil
    end
    local ns = strictNamespace(name, implemented)
    for fn, impl in pairs(extra) do rawset(ns, fn, impl) end
    return ns
  end

  G.C_Mail = namespace("C_Mail", {
    IsCommandPending = function() return M.mailPending end,
    HasInboxMoney = function(index) return M.inbox[index] ~= nil and M.inbox[index].money > 0 end,
  })

  G.C_Reputation = namespace("C_Reputation", {
    GetFactionDataByID = function(factionID)
      local name = M.factions[factionID]
      return name and { factionID = factionID, name = name, reaction = 4 } or nil
    end,
  })

  G.C_Trainer = namespace("C_Trainer", {
    GetTrainerType = function()
      return G.Enum.TrainerType[M.trainer and M.trainer.kind or "General"]
    end,
  })

  G.C_Map = namespace("C_Map", {
    GetBestMapForUnit = function(unit) return unit == "player" and M.mapID or nil end,
    GetAreaInfo = function(areaID)
      assert(type(areaID) == "number", "GetAreaInfo: area ID expected")
      return M.areas[areaID]
    end,
    GetPlayerMapPosition = function(mapID, unit)
      assert(type(mapID) == "number" and unit == "player", "GetPlayerMapPosition: map and unit expected")
      if not M.position then return nil end
      local x, y = M.position[1], M.position[2]
      return { x = x, y = y, GetXY = function() return x, y end }
    end,
    GetMapInfo = function(mapID) return M.maps[mapID] and { mapID = mapID, name = M.maps[mapID] } or nil end,
  })

  G.C_MerchantFrame = namespace("C_MerchantFrame", {
    GetItemInfo = function(index)
      local item = M.merchant[index]
      if not item then return nil end
      return {
        name = M.items[item.itemID] and M.items[item.itemID].name, texture = 134400, price = item.price,
        stackCount = item.stack or 1, numAvailable = item.available or -1, isPurchasable = true, isUsable = true,
        hasExtendedCost = item.extended or false,
      }
    end,
  })

  G.C_TradeSkillUI = namespace("C_TradeSkillUI", {
    GetBaseProfessionInfo = function()
      return M.profession and { professionID = 1, professionName = M.profession.name, skillLevel = 150, maxSkillLevel = 300 } or nil
    end,
    IsNPCCrafting = function() return false end,
    -- the Forever profession window lists learned recipes only: it switches
    -- the unlearned filter off whenever it rebuilds its list
    GetShowUnlearned = function() return M.showUnlearned end,
    SetShowUnlearned = function(flag)
      assert(type(flag) == "boolean", "SetShowUnlearned: boolean expected")
      M.showUnlearned = flag
      if flag then M.unlearnedToggles = (M.unlearnedToggles or 0) + 1 end
      if M.lateListUpdates then
        later(1.5, function() M.fireEvent("TRADE_SKILL_LIST_UPDATE") end)
      end
      later(0.05, function()
        M.tradeSkillUpdates = (M.tradeSkillUpdates or 0) + 1
        M.fireEvent("TRADE_SKILL_LIST_UPDATE")
        M.showUnlearned = false -- Blizzard's list rebuild (Camelot/Blizzard_Professions.lua)
      end)
    end,
    GetFilteredRecipeIDs = function()
      local ids = {}
      for id, recipe in pairs(M.profession and M.profession.recipes or {}) do
        if recipe.learned ~= false or (M.showUnlearned and M.serverSendsUnlearned) then ids[#ids + 1] = id end
      end
      table.sort(ids)
      return ids
    end,
    GetRecipeSourceText = function(recipeID)
      local recipe = M.profession and M.profession.recipes[recipeID]
      return recipe and recipe.source or nil
    end,
    GetRecipeInfo = function(recipeID)
      local recipe = M.profession and M.profession.recipes[recipeID]
      if not recipe then return nil end
      return { recipeID = recipeID, name = recipe.name or ("Recipe " .. recipeID), learned = recipe.learned ~= false }
    end,
    GetRecipeSchematic = function(recipeID, isRecraft)
      assert(type(recipeID) == "number" and type(isRecraft) == "boolean", "GetRecipeSchematic: recipeID and isRecraft expected")
      local recipe = M.profession.recipes[recipeID]
      local slots = {}
      for i, r in ipairs(recipe.reagents) do
        slots[i] = { reagents = { { itemID = r[1] } }, quantityRequired = r[2], required = true, reagentType = 1, slotIndex = i }
      end
      -- an optional reagent the cost must ignore
      slots[#slots + 1] = { reagents = { { itemID = 99999 } }, quantityRequired = 1, required = false, reagentType = 0 }
      return {
        recipeID = recipeID, icon = 0, name = "Recipe " .. recipeID, quantityMin = recipe.min or 1, quantityMax = recipe.max or recipe.min or 1,
        outputItemID = recipe.output, reagentSlotSchematics = slots, isRecraft = false, hasCraftingOperationInfo = false,
      }
    end,
    GetRecipeOutputItemData = function(recipeID)
      local recipe = M.profession and M.profession.recipes[recipeID]
      return recipe and { itemID = recipe.output, icon = 0 } or nil
    end,
  })

  -- Blizzard frames the addon attaches to
  G.MailFrame = M.CreateFrame("Frame", "MailFrame", G.UIParent)
  G.MailFrame:Hide()
  G.MailFrame:SetSize(384, 512)
  G.MailFrame:SetPoint("TOPLEFT", G.UIParent, "TOPLEFT", 16, -116)
  local ahFrame = M.CreateFrame("Frame", "AuctionHouseFrame", G.UIParent)
  ahFrame:Hide()
  ahFrame:SetSize(800, 538)
  ahFrame:SetPoint("TOPLEFT", G.UIParent, "TOPLEFT", 16, -116)
  M.blizzardBuys = {}
  rawset(ahFrame, "StartItemBuyout", function(self, auctionID, buyout) M.blizzardBuys[#M.blizzardBuys + 1] = { auctionID, buyout } end)
  rawset(ahFrame, "StartItemBid", function(self, auctionID, bid) M.blizzardBuys[#M.blizzardBuys + 1] = { auctionID, bid } end)
  rawset(ahFrame, "StartCommoditiesPurchase", function(self, itemID, quantity, unitPrice, totalPrice)
    M.blizzardBuys[#M.blizzardBuys + 1] = { itemID, quantity, unitPrice }
  end)

  -- global strings the addon matches against
  G.LOOT_ITEM_CREATED_SELF = "You create: %s."
  G.AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
  G.AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s"
  G.AUCTION_WON_MAIL_SUBJECT = "Auction won: %s"
  G.AUCTION_SOLD_MAIL_SUBJECT = "Auction successful: %s"
  G.AUCTION_OUTBID_MAIL_SUBJECT = "Outbid on %s"

  G.ItemLocation = {
    CreateFromBagAndSlot = function(_, bag, slot) return { bagID = bag, slotIndex = slot } end,
  }
  M.tooltipPostCalls = {}
  G.TooltipDataProcessor = {
    AddTooltipPostCall = function(tooltipType, fn)
      assert(tooltipType == G.Enum.TooltipDataType.Item and type(fn) == "function", "AddTooltipPostCall: type and function expected")
      M.tooltipPostCalls[#M.tooltipPostCalls + 1] = fn
    end,
  }
  G.TooltipUtil = { GetDisplayedItem = function(tooltip) return tooltip.itemName, tooltip.itemLink, tooltip.itemID end }

  -- reading an undefined global is legal Lua, but worth knowing about
  M.undefinedGlobals = {}
  setmetatable(G, {
    __index = function(_, key)
      M.undefinedGlobals[key] = true
      return nil
    end,
  })
end

-- load the addon's files in TOC order, the way the client does
function M.loadAddon(dir, addonName)
  local namespace = {}
  local files = {}
  for line in io.lines(dir .. "/" .. addonName .. ".toc") do
    line = line:gsub("\r", "")
    if line ~= "" and line:sub(1, 1) ~= "#" then files[#files + 1] = line:gsub("\\", "/") end
  end
  for _, file in ipairs(files) do
    local chunk, err = loadfile(dir .. "/" .. file)
    if not chunk then error(err) end
    local ok = M.call(chunk, addonName, namespace)
    if not ok then error("error while loading " .. file .. ":\n" .. M.errors[#M.errors]) end
  end
  M.files = files
  return namespace
end

return M
