-- BIG AUCTION - auction house session and the query queue.
--
-- The client answers one query at a time and keeps only the newest pending
-- one, so every search and browse of the addon goes through this queue:
-- one request in flight, resent when the client swallowed it, with a timeout.
local _, ns = ...

local AH = { open = false }
ns.AH = AH

local GetTime = GetTime

local SORT_ITEM, SORT_BROWSE
local function sorts()
  if SORT_ITEM then return end
  local order = Enum.AuctionHouseSortOrder
  SORT_ITEM = {
    { sortOrder = order.Buyout, reverseSort = false },
    { sortOrder = order.Bid, reverseSort = false },
  }
  SORT_BROWSE = {
    { sortOrder = order.Price, reverseSort = false },
    { sortOrder = order.Name, reverseSort = false },
  }
end

local RESEND_AFTER = 1.5 -- seconds without the client sending our query
local SEARCH_TRIES = 4
local SEARCH_TIMEOUT = 6 -- seconds for the results of one search
local ANSWER_GRACE = 0.4 -- after the server answered: time for its results event
local ANSWER_EMPTY = 1.5 -- more time when the client holds no results at all
local BROWSE_STALL = 4 -- seconds without a browse answer before asking again
local BROWSE_TRIES = 5
local BROWSE_TIMEOUT = 150 -- seconds for a whole browse

local queue = {}
local current
local sentCount = 0
local generation = 0
local readyWaiters = {}

AH.searches = 0 -- searches started this session (the verification report times them)

----------------------------------------------------------------------------
-- session

ns:On("AUCTION_HOUSE_SHOW", function()
  AH.open = true
  -- faction auctioneers belong to Alliance or Horde, goblin ones to neither
  AH.faction = UnitFactionGroup("npc") or "Neutral"
  ns.db.ui.lastFaction = AH.faction
  ns:Fire("AH_OPENED")
end)

ns:On("AUCTION_HOUSE_CLOSED", function()
  if not AH.open then return end
  AH.open = false
  AH:CancelAll("closed")
  ns:Fire("AH_CLOSED")
end)

ns:On("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", function()
  sentCount = sentCount + 1
end)

function AH:Ready()
  return self.open and C_AuctionHouse.IsThrottledMessageSystemReady()
end

function AH:IsBusy()
  return current ~= nil or #queue > 0
end

function AH:Pending()
  return #queue + (current and 1 or 0)
end

----------------------------------------------------------------------------
-- queue

local startNext

local function finish(job, result, err)
  if current ~= job then return end
  current = nil
  generation = generation + 1
  readyWaiters = {} -- the finished job's waiters have nothing left to send
  if job.callback then ns.SafeCall(job.callback, result, err) end
  ns:Fire("AH_QUEUE")
  startNext()
end

-- run fn once the client accepts another message (while job is still current):
-- at once when the client says it is ready, polling as a fallback
local function whenReady(job, fn)
  local gen = generation
  local done = false
  local function try()
    if done then return true end
    if current ~= job or generation ~= gen or not AH.open then
      done = true
      return true
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then return false end
    done = true
    fn()
    return true
  end
  local function poll()
    if not try() then C_Timer.After(0.1, poll) end
  end
  if not try() then
    readyWaiters[#readyWaiters + 1] = try
    C_Timer.After(0.1, poll)
  end
end

ns:On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
  local waiters = readyWaiters
  readyWaiters = {}
  for i = 1, #waiters do waiters[i]() end
end)

local function enqueue(job, front)
  if not AH.open then
    if job.callback then ns.SafeCall(job.callback, nil, "closed") end
    return
  end
  if front then
    table.insert(queue, 1, job)
  else
    queue[#queue + 1] = job
  end
  ns:Fire("AH_QUEUE")
  if not current then startNext() end
end

function AH:CancelAll(reason)
  local pending = queue
  queue = {}
  readyWaiters = {}
  local job = current
  current = nil
  generation = generation + 1
  if job and job.callback then ns.SafeCall(job.callback, nil, reason or "cancelled") end
  for i = 1, #pending do
    if pending[i].callback then ns.SafeCall(pending[i].callback, nil, reason or "cancelled") end
  end
  ns:Fire("AH_QUEUE")
end

-- drop queued (not yet started) jobs carrying this tag
function AH:CancelTag(tag)
  local kept = {}
  for i = 1, #queue do
    local job = queue[i]
    if job.tag == tag then
      if job.callback then ns.SafeCall(job.callback, nil, "cancelled") end
    else
      kept[#kept + 1] = job
    end
  end
  queue = kept
  ns:Fire("AH_QUEUE")
end

----------------------------------------------------------------------------
-- item / commodity search

local function byPrice(a, b)
  return a.p < b.p
end

local function readItemRows(itemKey)
  local rows = {}
  for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount and r.buyoutAmount > 0 then
      rows[#rows + 1] = {
        id = r.auctionID,
        p = r.buyoutAmount,
        q = (r.quantity and r.quantity > 0) and r.quantity or 1,
        own = r.containsOwnerItem or r.containsAccountItem or false,
        link = r.itemLink,
        itemKey = r.itemKey,
      }
    end
  end
  table.sort(rows, byPrice)
  return rows
end

local function readCommodityRows(itemID)
  local rows = {}
  for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice and r.unitPrice > 0 and r.quantity and r.quantity > 0 then
      rows[#rows + 1] = {
        id = r.auctionID,
        p = r.unitPrice,
        q = r.quantity,
        own = r.containsOwnerItem or false,
        ownQty = r.numOwnerItems or 0,
      }
    end
  end
  table.sort(rows, byPrice)
  return rows
end

-- itemKey: the key the results are held under (the server's, when it told us)
local function searchResult(job, commodity, itemKey)
  itemKey = itemKey or job.itemKey
  local itemID = itemKey.itemID
  if commodity == nil then
    -- no event told us which kind it is: use whatever the client holds
    commodity = C_AuctionHouse.GetNumCommoditySearchResults(itemID) > 0
  end
  local rows = commodity and readCommodityRows(itemID) or readItemRows(itemKey)
  finish(job, { rows = rows, commodity = commodity, itemKey = itemKey, time = GetTime() })
end

-- Is this results event the answer to the search of job? A key made without
-- its item level is answered under the key with the level filled in.
local function answers(job, itemKey)
  local want = job.itemKey
  if not itemKey or itemKey.itemID ~= want.itemID then return false end
  if (itemKey.itemSuffix or 0) ~= (want.itemSuffix or 0) then return false end
  if (itemKey.battlePetSpeciesID or 0) ~= (want.battlePetSpeciesID or 0) then return false end
  return (want.itemLevel or 0) == 0 or (itemKey.itemLevel or 0) == want.itemLevel
end

local function sendSearch(job)
  whenReady(job, function()
    sorts()
    job.tries = job.tries + 1
    local before = sentCount
    job.sentBefore = before
    job.sentAt = GetTime()
    C_AuctionHouse.SendSearchQuery(job.itemKey, SORT_ITEM, job.separate and true or false)
    local gen = generation
    -- the client sometimes drops a query without a word: send it again
    C_Timer.After(RESEND_AFTER, function()
      if current ~= job or generation ~= gen then return end
      if sentCount == before and job.tries < SEARCH_TRIES then sendSearch(job) end
    end)
  end)
end

local function startSearch(job)
  job.tries = 0
  job.startedAt = GetTime()
  AH.searches = AH.searches + 1
  sendSearch(job)
  local gen = generation
  -- unchanged results raise no event: after the timeout read what is there
  C_Timer.After(SEARCH_TIMEOUT, function()
    if current ~= job or generation ~= gen then return end
    searchResult(job, nil)
  end)
end

ns:On("ITEM_SEARCH_RESULTS_UPDATED", function(itemKey)
  local job = current
  if job and job.kind == "search" and answers(job, itemKey) then searchResult(job, false, itemKey) end
  ns:Fire("AH_ITEM_RESULTS", itemKey)
end)

-- The server answered our search. Its results event normally comes with the
-- answer; results that did not change raise none. Rather than wait for the
-- timeout, read what the client holds a moment later.
local function holdsResults(itemKey)
  return C_AuctionHouse.GetNumCommoditySearchResults(itemKey.itemID) > 0
    or C_AuctionHouse.GetNumItemSearchResults(itemKey) > 0
end

ns:On("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", function()
  local job = current
  -- only an answer that came after our query went out
  if not (job and job.kind == "search" and job.sentBefore) or job.answered or sentCount <= job.sentBefore then return end
  job.answered = true
  local gen = generation
  C_Timer.After(ANSWER_GRACE, function()
    if current ~= job or generation ~= gen then return end
    if holdsResults(job.itemKey) then
      searchResult(job, nil)
      return
    end
    -- nothing held: give a late results event a little longer before
    -- taking it that nothing is listed
    C_Timer.After(ANSWER_EMPTY, function()
      if current ~= job or generation ~= gen then return end
      searchResult(job, nil)
    end)
  end)
end)

ns:On("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemID)
  local job = current
  if job and job.kind == "search" and itemID == job.itemKey.itemID then searchResult(job, true) end
  ns:Fire("AH_COMMODITY_RESULTS", itemID)
end)

-- callback(result, err); result = { rows = { {p, q, id, own, ...} }, commodity = bool, itemKey }
-- separate: list our own auctions apart from others at the same price
function AH:Search(itemKey, callback, tag, front, separate)
  enqueue({ kind = "search", itemKey = itemKey, callback = callback, tag = tag, separate = separate }, front)
end

-- Rows of a search the client already holds (after a purchase the client
-- refreshes them by itself).
function AH:ReadRows(itemKey, commodity)
  if commodity then return readCommodityRows(itemKey.itemID) end
  return readItemRows(itemKey)
end

----------------------------------------------------------------------------
-- browse (every item of the house, or the items matching a name)

local function browseStep(job)
  job.lastAnswer = GetTime()
  local results = C_AuctionHouse.GetBrowseResults()
  if job.onProgress then ns.SafeCall(job.onProgress, #results) end
  if C_AuctionHouse.HasFullBrowseResults() then
    finish(job, results)
    return
  end
  job.tries = 0
  whenReady(job, function()
    job.lastAnswer = GetTime()
    C_AuctionHouse.RequestMoreBrowseResults()
  end)
end

local function sendBrowse(job)
  whenReady(job, function()
    sorts()
    job.lastAnswer = GetTime()
    local query = job.query
    query.sorts = query.sorts or SORT_BROWSE
    query.filters = query.filters or {}
    query.itemClassFilters = query.itemClassFilters or {}
    job.sent = true
    C_AuctionHouse.SendBrowseQuery(query)
  end)
end

local function watchBrowse(job)
  local gen = generation
  local function watch()
    if current ~= job or generation ~= gen then return end
    local now = GetTime()
    if now - job.startedAt > BROWSE_TIMEOUT then
      finish(job, nil, "timeout")
      return
    end
    if job.lastAnswer and now - job.lastAnswer > BROWSE_STALL then
      job.tries = job.tries + 1
      if job.tries > BROWSE_TRIES then
        -- keep what arrived so far rather than nothing
        local results = job.gotAnswer and C_AuctionHouse.GetBrowseResults() or nil
        if results and #results > 0 then
          finish(job, results, "partial")
        else
          finish(job, nil, "timeout")
        end
        return
      end
      if job.gotAnswer then
        whenReady(job, function()
          job.lastAnswer = GetTime()
          C_AuctionHouse.RequestMoreBrowseResults()
        end)
      else
        sendBrowse(job)
      end
    end
    C_Timer.After(1, watch)
  end
  C_Timer.After(1, watch)
end

local function startBrowse(job)
  job.tries = 0
  job.startedAt = GetTime()
  sendBrowse(job)
  watchBrowse(job)
end

local function onBrowse()
  local job = current
  if not (job and job.kind == "browse" and job.sent) then return end
  job.gotAnswer = true
  browseStep(job)
end
ns:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", onBrowse)
ns:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", onBrowse)
ns:On("AUCTION_HOUSE_BROWSE_FAILURE", function()
  local job = current
  if job and job.kind == "browse" then finish(job, nil, "failed") end
end)

-- callback(results, err); results = list of { itemKey, minPrice, totalQuantity, containsOwnerItem }
function AH:Browse(searchString, callback, onProgress, tag, front)
  enqueue({
    kind = "browse",
    query = { searchString = searchString or "" },
    callback = callback,
    onProgress = onProgress,
    tag = tag,
  }, front)
end

----------------------------------------------------------------------------

startNext = function()
  if current or not AH.open then return end
  local job = table.remove(queue, 1)
  if not job then return end
  current = job
  generation = generation + 1
  if job.kind == "search" then
    startSearch(job)
  else
    startBrowse(job)
  end
end
