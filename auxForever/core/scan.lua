select(2, ...) 'aux.core.scan'

-- Forever: rewritten for the modern auction house (C_AuctionHouse).
--
-- Classic aux paged through results 50 auctions at a time. The modern auction house works in two steps:
--   1. a browse query returns one row per distinct item ("item key") matching the search
--   2. a search query per item key returns the individual auctions (or, for commodities, price tiers)
-- aux's scan callbacks are kept, with one "page" now meaning one item key. A full scan ("get_all")
-- uses C_AuctionHouse.ReplicateItems, which the server allows once every 15 minutes.

local aux = require 'aux'
local info = require 'aux.util.info'
local history = require 'aux.core.history'

M.REPLICATE_COOLDOWN = 15 * 60
-- 0.8.2 (FB-037, FB-027): how long a Full scan waits for the server's first answer. It was 2 minutes;
-- since Forever launched a player saw the list take more than 5 minutes to arrive, so the scan gave
-- up before the server answered ("i cant scan today", deep_structure).
M.REPLICATE_WAIT = 10 * 60
-- 0.9: Forever's AH throttle can freeze (IsThrottledMessageSystemReady stuck false, Seen 2026-11-20).
-- Give up after THROTTLE_TIMEOUT seconds with a clear message instead of hanging forever.
M.THROTTLE_TIMEOUT = 10
M.THROTTLE_TEXT = 'The auction house stopped accepting requests (its throttle is stuck). Try again in a moment, or /reload if Blizzard\'s auction house is stuck too.'

-- 0.9: scan priority so background/watch scans never kill an explicit user action or Full scan.
M.PRIORITY_BACKGROUND = 1 -- auto Full scan, background row refill
M.PRIORITY_WATCH = 2      -- Sniper rounds, Live auto-refreshes
M.PRIORITY_USER = 3       -- explicit Search, Post, Auctions, Buy refresh (default)

local TIMEOUT = 20
local COMMODITY_VERIFY_LIMIT = 40
local COMMODITY_VERIFY_SECONDS = 180
local COMMODITY_VERIFY_REQUEST_SECONDS = 5
local ROSECAP = 249424
local ROSECAP_BROWSE_SECONDS = 5
local ROSECAP_FOLLOW_SECONDS = 10

local state
local previous_requests = {}
local raw_scan_armed
local rosecap_armed, rosecap_visit, trace_phase

-- auxForever: search timing log (/aux debug). While it is on, each search records where its time
-- goes and prints a summary when it ends, so slow searches can be measured instead of guessed.
local timing

local function timing_add(field, amount)
    if timing then
        timing[field] = timing[field] + (amount or 1)
    end
end

local function format_seconds(seconds)
    if seconds >= 60 then
        return format('%dm %02ds', floor(seconds / 60), floor(seconds % 60))
    end
    return format('%.1fs', seconds)
end

local commodity_events = {'COMMODITY_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_ADDED'}
local trace_events = {
    'COMMODITY_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_ADDED',
    'COMMODITY_SEARCH_RESULTS_RECEIVED',
    'AUCTION_HOUSE_NEW_RESULTS_RECEIVED', 'ITEM_SEARCH_RESULTS_UPDATED', 'ITEM_SEARCH_RESULTS_ADDED',
    'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', 'AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED',
    'AUCTION_HOUSE_THROTTLED_MESSAGE_SENT', 'AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED',
    'AUCTION_HOUSE_THROTTLED_SYSTEM_READY',
}

local function key_text(key)
    if type(key) == 'number' then return 'number ' .. key end
    if type(key) ~= 'table' then return type(key) end
    local function field(name)
        local value = key[name]
        return type(value) == 'number' and tostring(value) or type(value)
    end
    return format('key %s/%s/%s/%s', field('itemID'), field('itemLevel'), field('itemSuffix'), field('battlePetSpeciesID'))
end

local function commodity_snapshot(id)
    return {
        full = C_AuctionHouse.HasFullCommoditySearchResults(id),
        tiers = C_AuctionHouse.GetNumCommoditySearchResults(id),
        units = C_AuctionHouse.GetCommoditySearchResultsQuantity(id),
    }
end

local function stop_trace_phase(phase)
    if trace_phase ~= phase then return end
    for _, id in ipairs(phase.listeners) do aux.kill_listener(id) end
    phase.log.observed_until = GetTime()
    trace_phase = nil
end

local function start_trace_phase(log)
    if trace_phase then stop_trace_phase(trace_phase) end
    local phase = {log = log, listeners = {}, latest = {}}
    trace_phase = phase
    log.requests = {}
    log.started = GetTime()
    for _, event in ipairs(trace_events) do
        local listener = aux.event_listener(event, function(...)
            local payload = ...
            local id = type(payload) == 'table' and payload.itemID or payload
            -- Results carry an item ID or key. Throttle signals have no documented request ID.
            -- Keep the most recent send for that ID, and the request in progress when it fired.
            local req = type(id) == 'number' and phase.latest[id] or phase.current
            if not req then return end
            local t = GetTime()
            local seconds = req.log.sent and t - req.log.sent or 0
            local matched = req.accepts[event] and not not req.match(payload) or false
            local after_wait = req.log.finished ~= nil
            local relation = id == req.log.item_id and 'same ID' or type(id) == 'number' and 'different ID' or 'no ID'
            local bucket = event .. ':' .. relation .. ':' .. type(payload) .. ':' .. tostring(matched) .. ':' .. tostring(after_wait)
                .. ':' .. tostring(seconds >= COMMODITY_VERIFY_REQUEST_SECONDS) .. ':' .. tostring(req.log.sent ~= nil)
            if req.seen[bucket] then return end
            req.seen[bucket] = true
            local arg_types = {type(payload)}
            for i = 2, min(4, select('#', ...)) do
                arg_types[#arg_types + 1] = type(select(i, ...))
            end
            tinsert(req.log.events, {
                event = event, at = t, payload = key_text(payload), types = table.concat(arg_types, '/'),
                arguments = select('#', ...), matched = matched, after_wait = after_wait, before_send = not req.log.sent,
                current = phase.current and phase.current.log.order,
                snapshot = not event:find('THROTTLED', 1, true) and commodity_snapshot(req.log.item_id) or nil,
            })
        end)
        tinsert(phase.listeners, listener)
    end
    return phase
end

local function trace_attempt(context, events, match)
    local phase, item_key = context.phase, context.item_key
    local row = {operation = context.operation, key = key_text(item_key), item_id = item_key.itemID,
        wait_started = GetTime(), ready_before_wait = C_AuctionHouse.IsThrottledMessageSystemReady(), events = {},
        order = #phase.log.requests + 1}
    tinsert(phase.log.requests, row)
    local accepting = {}
    for _, event in ipairs(events) do accepting[event] = true end
    local req = {log = row, accepts = accepting, match = match, seen = {}}
    phase.current = req
    return req
end

local function finish_trace_request(trace, outcome)
    if trace then
        trace.log.finished, trace.log.outcome = GetTime(), outcome
    end
end

local function finish_trace_scan(scan_state, outcome)
    local phase = scan_state.trace_phase
    if not phase or phase.log.outcome then return end
    phase.log.outcome = outcome
    if outcome == 'stopped' or outcome == 'error' then
        stop_trace_phase(phase)
    else
        C_Timer.After(ROSECAP_FOLLOW_SECONDS, function() stop_trace_phase(phase) end)
    end
end

local function start_rosecap_comparison(scan_state)
    local trace = rosecap_visit and rosecap_visit.trace
    if scan_state.params.rosecap_comparison and trace and not trace.comparison
       and scan_state.market == trace.market and aux.market_visit() == rosecap_visit.visit then
        trace.comparison = {started_at = time()}
        scan_state.trace_phase = start_trace_phase(trace.comparison)
        scan_state.trace_comparison = trace.comparison
    end
end

local function trace_report(phase, title)
    aux.print(format('%s (%s), %d request attempts.',
        title, phase.outcome or 'running', #phase.requests))
    for _, req in ipairs(phase.requests) do
        if req.item_id == ROSECAP then
            local wait = (req.sent or req.finished or GetTime()) - req.wait_started
            aux.print(format('Rosecap %s %s, waited %.3fs for readiness (%s initially, %s at send), %s.',
                req.operation, req.key, wait, tostring(req.ready_before_wait), tostring(req.ready_at_send), req.outcome or 'waiting'))
            for _, reply in ipairs(req.events) do
                local status = reply.snapshot and format(', full %s, %s tiers, %s units',
                    tostring(reply.snapshot.full), tostring(reply.snapshot.tiers), tostring(reply.snapshot.units)) or ''
                local anchor = reply.before_send and req.wait_started or req.sent
                local context = reply.before_send and ', before send' or reply.after_wait and ', after wait' or ''
                aux.print(format('+%.3fs %s (%s, %s args), %s%s%s.', reply.at - anchor, reply.event, reply.payload,
                    tostring(reply.arguments), reply.matched and 'matched predicate' or 'unmatched', context, status))
            end
        end
    end
end

local function report_commodity_snapshot(label, snapshot)
    if snapshot then
        aux.print(format('%s, full %s, %s tiers, %s units reported.',
            label, tostring(snapshot.full), tostring(snapshot.tiers), tostring(snapshot.units)))
    end
end

function M.rosecap_scan_command(action)
    if action == 'arm' then
        rosecap_armed = true
        aux.print('Rosecap trace armed for the next manual Full scan.')
    elseif action == 'show' then
        local faction = aux.market_data('faction').rosecap_trace
        local blackwater = aux.market_data('blackwater').rosecap_trace
        local trace = blackwater and (not faction or blackwater.started_at > faction.started_at) and blackwater or faction
        if not trace then
            aux.print('No Rosecap trace recorded. Use /aux debug scan rosecap arm before clicking Full scan.')
            return
        end
        aux.print(format('Rosecap trace (%s, %s). %s', trace.market == 'blackwater' and 'Blackwater' or aux.faction_label(),
            date('%Y-%m-%d %H:%M:%S', trace.started_at), trace.eligibility or 'Checking the Full scan results.'))
        if trace.lookup then
            local lookup = trace.lookup
            if lookup.outcome then
                aux.print(format('Rosecap key lookup (%s): %s after %.3fs. Item list key %s.',
                    lookup.name, lookup.outcome, lookup.seconds, lookup.key or 'unavailable'))
                if lookup.metadata then aux.print('Rosecap key metadata: ' .. lookup.metadata .. '.') end
            else
                aux.print('Rosecap key lookup has no recorded outcome yet.')
            end
        end
        if trace.verification then trace_report(trace.verification, 'Full scan verification') end
        if trace.verification_result then aux.print('Full scan decision: ' .. trace.verification_result .. '.') end
        report_commodity_snapshot('After verification wait', trace.verification_snapshot)
        if trace.validation then
            aux.print(format('Verification read %s units from tiers. Tier validation %s.',
                tostring(trace.validation.units_read), trace.validation.valid and 'passed' or 'failed'))
        end
        if trace.verified_price then
            aux.print(format('Full scan saved Rosecap at %s copper from %s units.',
                tostring(trace.verified_price.price), tostring(trace.verified_price.units)))
        end
        if trace.comparison then
            trace_report(trace.comparison, 'Manual Full search')
            report_commodity_snapshot('After manual search wait', trace.comparison.snapshot)
            local saved = trace.comparison.saved
            if saved then
                aux.print(format('Manual Full search saved %s copper from %s units.', tostring(saved.price), tostring(saved.units)))
            end
        end
    else
        aux.print('Usage: /aux debug scan rosecap arm or /aux debug scan rosecap show')
    end
end

-- the summary lines for a finished (or stopped) search
function M.timing_report(t, total, stopped)
    local lines = {}
    local head = 'Search timing' .. (stopped and ' (stopped)' or '') .. ': ' .. format_seconds(total)
    if t.items > 0 then
        head = head .. format(' for %d %s, %.2fs each', t.items, t.items == 1 and 'item' or 'items', total / t.items)
    end
    tinsert(lines, head)
    local other = max(0, total - t.browse - t.answer - t.throttle - t.item_data)
    tinsert(lines, format('Waiting: item list %s, server answers %s, throttle %s, item data %s, other %s',
        format_seconds(t.browse), format_seconds(t.answer), format_seconds(t.throttle), format_seconds(t.item_data), format_seconds(other)))
    tinsert(lines, format('Answers: %d on time, %d after the 1s fallback, %d timed out (20s each), %d dropped and resent',
        t.event, t.cached, t.timeout, t.dropped))
    -- 0.8.2.1 build 2 (outside review, R-05): the game has an event of its own for "results arrived"
    -- (AUCTION_HOUSE_NEW_RESULTS_RECEIVED, made for addons: Code, Blizzard's documentation, build
    -- 70888; not seen in game). aux does not act on it yet. Counted here so that one /aux debug
    -- line says whether it also comes for the answers aux takes after its 1 second wait; if it
    -- does, aux can wait for it instead of guessing.
    if (t.requests or 0) > 0 then
        tinsert(lines, format('The game announced %d of %d answers itself, %d of the %d taken after the 1s fallback',
            t.signal or 0, t.requests, t.cached_signal or 0, t.cached))
    end
    if #t.slow > 0 then
        sort(t.slow, function(a, b) return a.seconds > b.seconds end)
        local parts = {}
        for i = 1, min(3, #t.slow) do
            tinsert(parts, format('%s %s', t.slow[i].name, format_seconds(t.slow[i].seconds)))
        end
        tinsert(lines, 'Slowest: ' .. table.concat(parts, ', '))
    end
    return lines
end

-- 0.8.2 (FB-027): the chat line when a Full scan ends, with how long it took and how much of that was
-- the auction house's answer, so slow scans can be measured in game without /aux debug. nil when
-- the scan got no answer (it printed why already).
function M.full_scan_summary(result, recorded)
    local full = result and result.full
    if not full or full.failed then
        return
    end
    local total = (full.server or 0) + (full.arriving or 0) + (full.reading or 0) + (full.items or 0)
    return format('Full scan complete: %d auctions recorded in %s (the auction house took %s to answer, %s to send the list; reading took %s).',
        recorded or full.auctions or 0, format_seconds(total), format_seconds(full.server or 0), format_seconds(full.arriving or 0),
        format_seconds((full.reading or 0) + (full.items or 0)))
end

function M.new_timing()
    return {t0 = GetTime(), items = 0, event = 0, cached = 0, timeout = 0, dropped = 0,
        browse = 0, answer = 0, throttle = 0, item_data = 0, slow = {}, requests = 0, signal = 0, cached_signal = 0}
end

local unread_reasons = {
    {'no_item_id', 'missing item ID'},
    {'incomplete', 'incomplete auction data without positive buyout and quantity'},
    {'incomplete_with_buyout', 'incomplete auction data with positive buyout and quantity'},
    {'item_data', 'client item data unavailable'},
}

local function unread_summary(counts)
    local parts = {}
    for _, reason in ipairs(unread_reasons) do
        local count = counts[reason[1]]
        if count then tinsert(parts, count .. ' ' .. reason[2]) end
    end
    return table.concat(parts, ', ')
end

function M.raw_scan_command(action)
    if action ~= '' and action ~= 'arm' and action ~= 'clear' then
        aux.print('Usage: /aux debug scan raw [arm or clear]')
        return
    end
    if state and state.raw_dump and action ~= '' then
        aux.print('The Full scan is capturing raw data. Wait for it to finish.')
        return
    end
    local dump = _G.AuxForeverScanDump
    if not dump then
        local _, reason = C_AddOns.LoadAddOn('auxForever_ScanDump')
        dump = _G.AuxForeverScanDump
        if not dump then
            aux.print('Raw scan capture could not load: ' .. tostring(reason or 'restart WoW after installing the capture addon'))
            return
        end
    end
    if action == 'arm' then
        raw_scan_armed = true
        aux.print('Raw capture armed for the next Full scan. That scan will replace the previous dump.')
    elseif action == 'clear' then
        raw_scan_armed = nil
        _G.AUX_FOREVER_SCAN_DUMP = nil
        aux.print('Raw scan dump cleared. Reload to write the change to disk.')
    else
        local saved = _G.AUX_FOREVER_SCAN_DUMP
        if saved then
            aux.print(format('Raw scan dump: %s, %d API responses, %d auctions in the list.',
                saved.outcome, saved.calls, saved.auctions or 0))
        end
        if raw_scan_armed then
            aux.print('Raw capture is armed for the next Full scan.')
        elseif not saved then
            aux.print('No raw scan dump. Use /aux debug scan raw arm before Full scan.')
        end
    end
end

local function finish_full_scan_log(scan_state, outcome, message)
    if scan_state.raw_dump then scan_state.raw_dump.finish(outcome) end
    local log = scan_state.full_scan_log
    if log then
        log.outcome, log.finished_at = outcome, time()
        if message then log.error = strsub(tostring(message), 1, 180) end
        if scan_state.rosecap_trace and not scan_state.rosecap_trace.eligibility then
            scan_state.rosecap_trace.eligibility = 'The Full scan ended before checking Rosecap eligibility (' .. outcome .. ').'
        end
    end
    finish_trace_scan(scan_state, outcome)
end

function M.full_scan_report(item_id, key)
    local faction = aux.market_data('faction').full_scan_log
    local blackwater = aux.market_data('blackwater').full_scan_log
    local log = state and state.full_scan_log or faction
    if not (state and state.full_scan_log) and blackwater and (not log or blackwater.started_at > log.started_at) then
        log = blackwater
    end
    if not log then return {'No Full scan diagnostics yet. Run a Full scan first.'} end
    local label = log.market == 'blackwater' and 'Blackwater' or aux.faction_label()
    local lines = {
        format('Full scan debug (%s, %s): %s at %s.', label, date('%Y-%m-%d %H:%M:%S', log.started_at), log.outcome, log.phase),
        format('Rows: %d received, %d read, %d with buyouts, %d without buyouts, %d unread.',
            log.total, log.read, log.read - log.without_buyout, log.without_buyout, log.unread),
        format('Market prices: %d saved, %d withheld for incomplete items, %d without a usable price.',
            log.saved, log.partial, log.no_price),
    }
    if log.verification_attempts then
        tinsert(lines, format('Commodity searches: %d verified prices saved from %d attempts (%d eligible).',
            log.verified or 0, log.verification_attempts, log.verification_candidates))
    end
    if log.verification_seconds then
        tinsert(lines, format('Commodity verification took %s (limit %s).',
            format_seconds(log.verification_seconds), format_seconds(log.verification_budget)))
    end
    if log.verification_failures then
        local failures = log.verification_failures
        tinsert(lines, format('Verification failures: %d without a matching response, %d incomplete, %d with invalid tiers or totals.',
            failures.no_response, failures.incomplete, failures.invalid))
    end
    if log.reading_seconds then
        tinsert(lines, format('Reading took %s initially, %s in timed retries, and %s on the final pass.',
            format_seconds(log.reading_seconds), format_seconds(log.retry_seconds or 0), format_seconds(log.final_retry_seconds or 0)))
    end
    if log.unread > 0 then
        tinsert(lines, 'Unread: ' .. unread_summary(log.unread_reasons) .. '.')
        if log.unidentified > 0 then
            tinsert(lines, format('%d unread rows had no item ID on the first read and could not be matched to an item.', log.unidentified))
        end
    end
    if log.error then tinsert(lines, log.error) end
    if item_id then
        local outcome = log.results[key]
        local pending = log.unread_by_item[item_id]
        local without_buyout = log.bid_only[item_id]
        local detail = outcome == 'saved' and 'Market price saved.'
            or outcome == 'verified' and 'Market price saved from a complete commodity search.'
            or outcome == 'partial' and 'Market price withheld because some listings could not be read.'
            or outcome == 'no_price' and 'Collected listings produced no usable market price.'
            or pending and 'No market price saved. Some listings could not be read.'
            or without_buyout and 'No market price saved for this item version. Listings without buyouts were read for this ID.'
            or 'No market price recorded for this item version in this scan.'
        tinsert(lines, format('Item %d (%s): %s', item_id, key, detail))
        if pending then tinsert(lines, 'Unread for this item ID: ' .. unread_summary(pending) .. '.') end
        local attempt = log.verification_results and log.verification_results[item_id]
        if attempt then tinsert(lines, 'Commodity verification: ' .. attempt .. '.') end
    end
    return lines
end

local function timing_finish(stopped)
    if timing then
        for _, line in ipairs(timing_report(timing, GetTime() - timing.t0, stopped)) do
            aux.print(line)
        end
        timing = nil
    end
end

local SORTS = {
    {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
    {sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false},
}

local SEARCH_SORTS = {
    {sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false},
}

local QUALITY_FILTERS = {
    [0] = Enum.AuctionHouseFilter.PoorQuality,
    Enum.AuctionHouseFilter.CommonQuality,
    Enum.AuctionHouseFilter.UncommonQuality,
    Enum.AuctionHouseFilter.RareQuality,
    Enum.AuctionHouseFilter.EpicQuality,
    Enum.AuctionHouseFilter.LegendaryQuality,
}

local last_read
function aux.event.CLOSE()
	last_read = nil
	abort()
    if trace_phase then stop_trace_phase(trace_phase) end
    rosecap_visit = nil
end

function M.is_scanning()
    return state ~= nil
end

function M.is_throttled()
    return state ~= nil and state.result ~= nil and state.result.throttled == true
end

-- 0.8.2 build 3 (review H-008, finding 2): code that wants every item's prices from a Full scan (the
-- Sniper) registers f(at, key, flat, scan_state.market): at is the same for every item of one scan, flat the unit prices
-- and units as history.market_price takes them
local view_handlers = {}
function M.on_full_scan_view(f)
    tinsert(view_handlers, f)
end

-- Complete views from regular searches. Keep the auction records so the Sniper can
-- exclude the player's listings and distinguish a few cheap units from a price wall.
local search_view_handlers = {}
function M.on_search_view(f)
    tinsert(search_view_handlers, f)
end

-- 0.8.2 (FB-037): a Full scan is running. Since launch the server can take minutes to answer one,
-- so scans that start by themselves (Sniper rounds, the Auctions tab's price check) wait for it
-- instead of stopping it.
function M.is_full_scan()
    return state ~= nil and state.params.get_all == true
end

function M.owner_auctions()
    local auctions = {}
    for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
        local owned = C_AuctionHouse.GetOwnedAuctionInfo(i)
        local record = owned and info.owned_record(owned)
        if record then
            auctions[i] = record
        end
    end
    return pairs(auctions)
end

function M.bidder_auctions()
    local auctions = {}
    for i = 1, C_AuctionHouse.GetNumBids() do
        local bid = C_AuctionHouse.GetBidInfo(i)
        local record = bid and info.bid_record(bid)
        if record then
            auctions[i] = record
        end
    end
    return pairs(auctions)
end

function M.start(params)
    local visit = aux.market_visit()
    if visit and not visit.house then
        do (params.on_abort or pass)() end
        return false
    end
    local priority = params.priority or PRIORITY_USER
    if state then
        -- 0.9: a lower-priority scan (background refill, Sniper/Live round) never kills a running
        -- higher-priority scan (explicit user search, Post, Buy refresh, or Full scan).
        if priority < (state.priority or PRIORITY_USER) then
            do (params.on_abort or pass)() end
            return false
        end
        -- 0.8.2 (FB-037): a Full scan stopped before it finished leaves its prices incomplete, and the
        -- game still counts it; say so instead of losing it without a word
        if state.params.get_all and not params.get_all then
            aux.print('Full scan stopped by a new search before it finished, so its prices are incomplete. Run it again when the Full scan button lights up.')
        end
        abort()
    end
    do (params.on_scan_start or pass)() end
    local scan_state
    aux.coro_thread(function()
        state = {
            id = aux.coro_id(),
            params = params,
            priority = priority,
            market = aux.market,
            listener_ids = {},
            views = {}, -- price key -> unit prices and counts seen so far in this scan
        }
        scan_state = state
        while previous_requests[params.get_all == true] do
            aux.coro_wait()
        end
        -- background scans (Sniper rounds, the Auctions tab's price check) set quiet: no chat lines
        timing = aux.account_data.debug_timing and not params.quiet and new_timing() or nil
        start_rosecap_comparison(state)
        scan()
    end, function(message)
        -- an error stopped the scan: end it as if stopped, so nothing waits for it forever
        if state and state == scan_state then
            finish_full_scan_log(scan_state, 'error', message)
            for id in pairs(state.listener_ids) do
                aux.kill_listener(id)
            end
            local on_abort = state.params.on_abort
            state = nil
            timing = nil
            aux.print('The search stopped because of an error. Please send the error text (BugSack) to the author.')
            do (on_abort or pass)() end
        end
    end)
    return true
end

-- Preserve just the answer listeners across the boundary. The client does not tag
-- browse responses or same-item responses with the request that produced them.
function M.end_market()
    local pending = state and state.pending_request
    if pending and not pending.answered() then
        for id in pairs(pending.ids) do
            state.listener_ids[id] = nil
        end
        local full = pending.replicate == true
        previous_requests[full] = pending
        aux.coro_thread(function()
            while not pending.answered() and GetTime() < pending.deadline do
                aux.coro_wait()
            end
            for id in pairs(pending.ids) do aux.kill_listener(id) end
            if previous_requests[full] == pending then previous_requests[full] = nil end
        end)
    end
    abort()
end

function M.abort()
    if state then
        finish_full_scan_log(state, 'stopped')
        aux.coro_kill(state.id)
        for id in pairs(state.listener_ids) do
            aux.kill_listener(id)
        end
        local on_abort = state.params.on_abort
        state = nil
        timing_finish(true)
        do (on_abort or pass)() end
    end
end

-- What a finished scan hands to on_complete (outside review 2026-11-10, R-01 and R-02): how it went,
-- so the caller does not take part of the auction house for all of it.
--   no_list       an item list was asked for and the auction house did not answer
--   partial_list  an item list arrived only in part (a request for more of it failed)
--   unread        how many single items could not be read (nil: none)
--   throttled     the auction house throttle froze before a request could be sent
--   full          the Full scan's timings (replicate)
function complete()
    local on_complete = state.params.on_complete
    local unread, quiet, result = state.unread, state.params.quiet, state.result or {}
    result.unread = unread
    if state.trace_comparison then
        local outcome = result.no_list and 'no item list' or result.partial_list and 'incomplete item list'
            or unread and 'unread auction results' or 'completed'
        finish_trace_scan(state, outcome)
    end
    state = nil
    timing_finish()
    if not quiet then
        if result.throttled then
            aux.print(THROTTLE_TEXT)
        else
            if result.partial_list then
                aux.print(PARTIAL_LIST_TEXT)
            end
            if unread then
                aux.print(unread_text(unread))
            end
        end
    end
    do (on_complete or pass)(result) end
end

M.PARTIAL_LIST_TEXT = 'The auction house sent only part of the item list (it was slow to answer), so some items are missing. Search again (on the Post tab: Refresh) to read them all.'

-- whether a finished scan saw everything it asked for (result: what on_complete is handed)
function M.saw_everything(result)
    return not (result and (result.no_list or result.partial_list or result.unread or result.throttled))
end

-- an item list that did not arrive, or only in part, is noted on the scan's result
local function note_list(results, whole)
    state.result = state.result or {}
    if not results then
        state.result.no_list = true
        -- quiet scans (Sniper rounds, the Auctions tab's check) say nothing in chat
        if not state.params.quiet and not state.result.throttled then
            aux.print('the auction house did not respond to the search')
        end
    elseif not whole then
        state.result.partial_list = true
    end
end

-- auxForever (0.7.1, FB-014): an item the search could not read (the auction house did not
-- answer, or the game had not loaded the item in time) used to be skipped without a word, so a
-- search could miss items Blizzard's window shows. Now the search says so when it ends.
function note_unread()
    if state then
        state.unread = (state.unread or 0) + 1
    end
end

function M.unread_text(count)
    return format('%d %s could not be read in time (the auction house or the game was slow to answer). Search again to include %s.',
        count, count == 1 and 'item' or 'items', count == 1 and 'it' or 'them')
end

function get_query()
	return state.params.queries[state.query_index]
end

-- A callback may abort the scan (or start a new one). The aborted coroutine is killed at its next
-- yield, so yield right away instead of touching the state again.
function check_aborted(scan_state)
    if state ~= scan_state then
        aux.coro_wait()
    end
end

-- Starts listening for any of the given events before a request is sent; the returned
-- function waits until one arrives (and passes the optional predicate), the optional stop
-- function returns true, or the timeout runs out.
function listen(events, predicate, request_timeout, replicate)
    local received
    local ids = {}
    for _, event in ipairs(events) do
        local id = aux.event_listener(event, function(...)
            if not received and (not predicate or predicate(...)) then
                received = event
            end
        end)
        ids[id] = true
        state.listener_ids[id] = true
    end
    if request_timeout then
        state.pending_request = {
            ids = ids,
            deadline = GetTime() + request_timeout,
            replicate = replicate,
            answered = function() return received end,
        }
    end
    return function(timeout, stop)
        local t0 = GetTime()
        while not received and GetTime() - t0 < (timeout or TIMEOUT) and not (stop and stop(GetTime() - t0)) do
            aux.coro_wait()
        end
        for id in pairs(ids) do
            aux.kill_listener(id)
            state.listener_ids[id] = nil
        end
        if request_timeout then state.pending_request = nil end
        return received
    end
end

-- Sends a request and waits for its answer; returns the event that answered it (or true when
-- cached results were used). A request the throttle system drops is sent again. The client does
-- not always fire the results event again for results it already holds, so if no event arrives
-- within a second but cached() reports results, those are used.
local requests_sent = 0

function request(send, events, match, cached, deadline, trace_context)
    for _ = 1, 3 do
        if deadline and GetTime() >= deadline then return false end
        requests_sent = requests_sent + 1
        local trace = trace_context and trace_attempt(trace_context, events, match)
        local t_throttle = GetTime()
        if not wait_throttle(deadline) then
            finish_trace_request(trace, 'throttle was not ready')
            timing_add('throttle', GetTime() - t_throttle)
            if deadline and GetTime() >= deadline then return false end
            state.result = state.result or {}
            state.result.throttled = true
            return false
        end
        timing_add('throttle', GetTime() - t_throttle)
        local t_answer = GetTime()
        local timeout = deadline and min(COMMODITY_VERIFY_REQUEST_SECONDS, deadline - t_answer) or TIMEOUT
        if timeout <= 0 then
            finish_trace_request(trace, 'budget expired before sending')
            return false
        end
        local dropped
        local drop_id = aux.event_listener('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', function()
            dropped = true
        end)
        state.listener_ids[drop_id] = true
        -- only counted, and only while the timing log is on (see timing_report)
        local signalled, signal_id
        if timing then
            signal_id = aux.event_listener('AUCTION_HOUSE_NEW_RESULTS_RECEIVED', function()
                signalled = true
            end)
            state.listener_ids[signal_id] = true
        end
        local wait = listen(events, match, timeout)
        if trace then
            local phase = trace_context.phase
            phase.latest[trace.log.item_id] = trace
            trace.log.sent = GetTime()
            trace.log.ready_at_send = C_AuctionHouse.IsThrottledMessageSystemReady()
            trace.log.timeout = timeout
        end
        send()
        local received = wait(timeout, function(elapsed)
            return dropped or (cached and elapsed > 1 and cached())
        end)
        aux.kill_listener(drop_id)
        state.listener_ids[drop_id] = nil
        if signal_id then
            aux.kill_listener(signal_id)
            state.listener_ids[signal_id] = nil
        end
        timing_add('answer', GetTime() - t_answer)
        timing_add('requests')
        if signalled then
            timing_add('signal')
        end
        if received then
            finish_trace_request(trace, received)
            timing_add('event')
            return received
        elseif not dropped then
            local from_cache = cached and cached() or false
            finish_trace_request(trace, from_cache and 'cache fallback' or 'no matching response')
            timing_add(from_cache and 'cached' or 'timeout')
            if from_cache and signalled then
                timing_add('cached_signal')
            end
            return from_cache
        end
        finish_trace_request(trace, 'dropped')
        timing_add('dropped')
    end
    return false
end

function wait_throttle(deadline)
    local expires = min(GetTime() + THROTTLE_TIMEOUT, deadline or math.huge)
    while not C_AuctionHouse.IsThrottledMessageSystemReady() do
        if GetTime() >= expires then
            return false
        end
        aux.coro_wait()
    end
    return true
end

function wait_item(item_id)
    if C_Item.IsItemDataCachedByID(item_id) then
        return true
    end
    info.request_item(item_id)
    local t0 = GetTime()
    while not C_Item.IsItemDataCachedByID(item_id) and GetTime() - t0 < 3 do
        aux.coro_wait()
    end
    timing_add('item_data', GetTime() - t0)
    return C_Item.IsItemDataCachedByID(item_id)
end

function same_item_key(a, b)
    return a and b
        and a.itemID == b.itemID
        and (a.itemLevel or 0) == (b.itemLevel or 0)
        and (a.itemSuffix or 0) == (b.itemSuffix or 0)
        and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

function item_key_info(item_key)
    local key_info = C_AuctionHouse.GetItemKeyInfo(item_key)
    if not key_info then
        local t0 = GetTime()
        listen({'ITEM_KEY_ITEM_INFO_RECEIVED'}, function(item_id) return item_id == item_key.itemID end)(3)
        timing_add('item_data', GetTime() - t0)
        key_info = C_AuctionHouse.GetItemKeyInfo(item_key)
    end
    return key_info
end

function category_filters(blizzard_query)
    if not AuctionCategories or not blizzard_query.class then
        return {}
    end
    local category = AuctionCategories[blizzard_query.class]
    if category and blizzard_query.subclass then
        category = category.subCategories and category.subCategories[blizzard_query.subclass]
        if category and blizzard_query.slot then
            category = category.subCategories and category.subCategories[blizzard_query.slot]
        end
    end
    return category and category.filters or {}, category and category.implicitFilter
end

function browse_query(blizzard_query)
    local filters = {}
    for quality = blizzard_query.quality or 0, 5 do
        tinsert(filters, QUALITY_FILTERS[quality])
    end
    if blizzard_query.usable then
        tinsert(filters, Enum.AuctionHouseFilter.UsableOnly)
    end
    -- as in Classic aux, exact matching is not used for weapons and armor because of random suffixes
    if blizzard_query.exact and blizzard_query.class ~= 1 and blizzard_query.class ~= 2 then
        tinsert(filters, Enum.AuctionHouseFilter.ExactMatch)
    end
    local item_class_filters, implicit_filter = category_filters(blizzard_query)
    if implicit_filter then
        tinsert(filters, implicit_filter)
    end
    return {
        searchString = blizzard_query.name or '',
        minLevel = blizzard_query.min_level or 0,
        maxLevel = blizzard_query.max_level or 0,
        filters = filters,
        itemClassFilters = item_class_filters,
        sorts = SORTS,
    }
end

-- auxForever: the item list of a query, one entry per item with only itemKey, totalQuantity,
-- minPrice and containsOwnerItem. Returns nil if the auction house did not answer, and as a second
-- value whether the whole list arrived: when a request for more of it fails, what came so far is
-- returned with false (it used to pass as the whole list, R-02).
-- 0.8.2 build 3 (review H-008, finding 6): the item key of the last item search sent (nil after an
-- item list). In 0.4.1 a gear deal could not be bought once other items had been searched after it
-- (Seen); the Sniper reads a gear deal again first unless its own search was the last one.
function M.last_read_is(item_key)
    return same_item_key(last_read, item_key)
end

function browse_results(blizzard_query, deadline)
    local events = {'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED', 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED', 'AUCTION_HOUSE_BROWSE_FAILURE'}
    local query = browse_query(blizzard_query)
    last_read = nil
    local answer = request(function() C_AuctionHouse.SendBrowseQuery(query) end, events, nil, nil, deadline)
    if not answer or answer == 'AUCTION_HOUSE_BROWSE_FAILURE' then
        return
    end
    local whole = true
    while not C_AuctionHouse.HasFullBrowseResults() do
        answer = request(function() C_AuctionHouse.RequestMoreBrowseResults() end, events, nil, nil, deadline)
        if not answer or answer == 'AUCTION_HOUSE_BROWSE_FAILURE' then
            whole = false
            break
        end
    end
    return C_AuctionHouse.GetBrowseResults(), whole
end

-- Returns the list of item keys matching the query, or nil if the auction house did not answer.
function browse(blizzard_query)
    local results = browse_results(blizzard_query)
    if not results then
        return
    end
    local item_keys = {}
    for _, result in ipairs(results) do
        tinsert(item_keys, result.itemKey)
    end
    return item_keys
end

-- auxForever: an item key as text, the same form as a record's item_key ("item:suffix")
function M.item_key_string(item_key)
    return item_key.itemID .. ':' .. (item_key.itemSuffix or 0)
end

-- the records of one item's rows, and how many rows could not be made because the game has not
-- loaded the item yet
local function read_rows(count, get, make)
    local records, missing = {}, 0
    for i = 1, count do
        local result = get(i)
        local record = result and make(result)
        if record then
            tinsert(records, record)
        elseif result then
            missing = missing + 1
        end
    end
    return records, missing
end

-- nil means the first request failed. False means some results arrived but a page is missing.
local function request_commodity_results(item_key, cached, deadline, phase, require_commodity_event)
    local item_id = item_key.itemID
    local allow_key_event = deadline and not require_commodity_event
    local events = allow_key_event and {commodity_events[1], commodity_events[2], 'AUCTION_HOUSE_NEW_RESULTS_RECEIVED'}
        or commodity_events
    local function match(result)
        if result == item_id then return true end
        -- The item-keyed event can acknowledge an unchanged result without an update event.
        return allow_key_event and type(result) == 'table' and same_item_key(result, item_key)
            and C_AuctionHouse.HasFullCommoditySearchResults(item_id)
    end
    local context = phase and {phase = phase, item_key = item_key, operation = 'SendSearchQuery'}
    if not request(function() C_AuctionHouse.SendSearchQuery(item_key, SEARCH_SORTS, true) end, events, match, cached, deadline, context) then
        return nil
    end
    if context then context.operation = 'RequestMoreCommoditySearchResults' end
    while not C_AuctionHouse.HasFullCommoditySearchResults(item_id) do
        if not request(function() C_AuctionHouse.RequestMoreCommoditySearchResults(item_id) end, events, match, nil, deadline, context) then
            return false
        end
    end
    return true
end

-- Returns the auction records for one item key, or nil if the auction house did not answer, and
-- whether every auction of the item was read (a failed request for more leaves the view incomplete:
-- auxForever 0.5, only complete views give a market price).
function search(item_key)
    local key_info = item_key_info(item_key)
    if not key_info then
        note_unread()
        return
    end
    last_read = item_key
    wait_item(item_key.itemID)

    local records, complete, rows = {}, true
    if key_info.isCommodity then
        local item_id = item_key.itemID
        local function cached()
            return C_AuctionHouse.HasFullCommoditySearchResults(item_id) or C_AuctionHouse.GetCommoditySearchResultsQuantity(item_id) > 0
        end
        local comparison = state.trace_comparison and item_id == ROSECAP
        complete = request_commodity_results(item_key, cached, nil, comparison and state.trace_phase)
        if comparison then
            state.trace_comparison.snapshot = commodity_snapshot(item_id)
            state.trace_comparison.pages = complete == nil and 'no response' or complete and 'complete' or 'incomplete'
        end
        if complete == nil then
            note_unread()
            return
        end
        rows = function()
            return read_rows(C_AuctionHouse.GetNumCommoditySearchResults(item_id), function(i)
                return C_AuctionHouse.GetCommoditySearchResultInfo(item_id, i)
            end, info.commodity_record)
        end
    else
        local function match(key) return same_item_key(key, item_key) end
        local events = {'ITEM_SEARCH_RESULTS_UPDATED', 'ITEM_SEARCH_RESULTS_ADDED'}
        local function cached()
            return C_AuctionHouse.HasSearchResults(item_key)
                and (C_AuctionHouse.HasFullItemSearchResults(item_key) or C_AuctionHouse.GetItemSearchResultsQuantity(item_key) > 0)
        end
        if not request(function() C_AuctionHouse.SendSearchQuery(item_key, SEARCH_SORTS, true) end, events, match, cached) then
            note_unread()
            return
        end
        while not C_AuctionHouse.HasFullItemSearchResults(item_key) do
            if not request(function() C_AuctionHouse.RequestMoreItemSearchResults(item_key) end, events, match) then
                complete = false
                break
            end
        end
        rows = function()
            return read_rows(C_AuctionHouse.GetNumItemSearchResults(item_key), function(i)
                return C_AuctionHouse.GetItemSearchResultInfo(item_key, i)
            end, info.item_search_record)
        end
    end
    local missing
    records, missing = rows()
    if missing > 0 then
        -- the game had not loaded the item yet (one it has never seen, on a busy server): wait up
        -- to 5 more seconds, reading the rows again twice a second
        info.request_item(item_key.itemID)
        local t0, next_try = GetTime(), GetTime() + .5
        while missing > 0 and GetTime() - t0 < 5 do
            aux.coro_wait()
            if GetTime() >= next_try then
                next_try = GetTime() + .5
                records, missing = rows()
            end
        end
        timing_add('item_data', GetTime() - t0)
    end
    if missing > 0 then
        note_unread()
        complete = false
    end
    return records, complete
end

-- auxForever (0.5): a complete view of one item is its market price for the day
-- 0.8 (review H-002, finding 1): one gear name can be listed under several versions, each read as a
-- search of its own. A scan adds up the views of one name (state.views), so the last version read
-- no longer replaces the others. A single version read on its own (a fast row opened, a Sniper
-- candidate) is not a complete look at gear with an ending, so it records only today's lowest.
local function has_ending(record)
    return record.price_key and record.price_key ~= record.item_id .. ':0'
end

local function record_view(records, complete, one_version)
    if not (complete and records and #records > 0) then
        return
    end
    if one_version and has_ending(records[1]) then
        return
    end
    history.record_view_of(records, state and state.views, false, state and state.market)
end

function process_auction(auction, page, total, collector)
    -- a fast mode row only knows the lowest price, which may be a bid: it is not price history
    if not auction.fast then
        history.process_auction(auction, state.market)
        if collector then
            history.collect(collector, auction)
        end
    end
    auction.page = page
    auction.blizzard_query = get_query().blizzard_query
    if not get_query().validator or get_query().validator(auction) then
        do (state.params.on_auction or pass)(auction, total) end
    end
end

function scan_item_keys(item_keys)
    local scan_state = state
    local blizzard_query = get_query().blizzard_query or empty
    local first_page = blizzard_query.first_page or 0
    local last_page = min(blizzard_query.last_page or math.huge, #item_keys - 1)
    -- 0.8 (review H-006, finding 3): the versions of one item add up to one price, written once the
    -- item's last version is in (an item ID whose versions are not all complete writes none)
    local left, held, partial = {}, {}, {}
    local faction_views = scan_state.market == 'faction' and #search_view_handlers > 0 and {} or nil
    for page = first_page, last_page do
        local id = item_keys[page + 1].itemID
        left[id] = (left[id] or 0) + 1
    end
    for page = first_page, last_page do
        local t_item = GetTime()
        local item_id = item_keys[page + 1].itemID
        local records, complete = search(item_keys[page + 1])
        -- params.no_view: a read that is not a look at the whole item (the Sniper reading one version
        -- of a deal again before it is bought, review H-008) records no day price
        if complete and records and #records > 0 and not state.params.no_view then
            local key = history.record_view_of(records, state.views, true, state.market)
            if key then
                held[item_id] = held[item_id] or {}
                held[item_id][key] = true
                if faction_views then
                    local view = faction_views[key]
                    if not view then
                        view = {}
                        faction_views[key] = view
                    end
                    for _, record in ipairs(records) do tinsert(view, record) end
                end
            end
        elseif not complete then
            partial[item_id] = true
        end
        left[item_id] = left[item_id] - 1
        if left[item_id] == 0 then
            for key in pairs(held[item_id] or empty) do
                if not partial[item_id] then
                    local saved, price, units, at = history.write_view(state.views, key, state.market)
                    if saved and state.trace_comparison and item_id == ROSECAP then
                        state.trace_comparison.saved = {price = price, units = units, at = at}
                    end
                    if faction_views then
                        for _, on_view in ipairs(search_view_handlers) do on_view(key, faction_views[key]) end
                    end
                end
                if faction_views then faction_views[key] = nil end
            end
        end
        if timing then
            timing.items = timing.items + 1
            local seconds = GetTime() - t_item
            if seconds > 1.5 then
                local key_info = C_AuctionHouse.GetItemKeyInfo(item_keys[page + 1])
                tinsert(timing.slow, {name = key_info and key_info.itemName or ('item ' .. item_keys[page + 1].itemID), seconds = seconds})
            end
        end
        do
            (state.params.on_page_loaded or pass)(
                page - first_page + 1,
                last_page - first_page + 1,
                max(0, #item_keys - 1),
                records and #records or 0
            )
        end
        check_aborted(scan_state)
        for _, record in ipairs(records or empty) do
            process_auction(record, page)
            check_aborted(scan_state)
        end
        do (state.params.on_page_scanned or pass)() end
        check_aborted(scan_state)
        if state.result and state.result.throttled then
            break
        end
    end
end

-- auxForever: fast mode. Each item of the list becomes one row with its lowest price and how many
-- are for sale, without opening it. Items in params.open (item key strings) are read in full
-- instead. Items the client has not loaded yet are asked for and added as they arrive.
function scan_item_list(results)
    local scan_state = state
    local open = state.params.open or empty
    local validator = get_query().validator
    local tooltip_text = get_query().tooltip_text
    local pending = {}
    local function read_full(item_key)
        local records, complete = search(item_key)
        record_view(records, complete, true)
        for _, record in ipairs(records or empty) do
            process_auction(record)
            check_aborted(scan_state)
        end
        -- 0.8.2 build 6 (Tyler: "This isnt returning items"): the table shows what was found at once;
        -- it was redrawn only every 100 items of the list, and a full read takes a request
        do (state.params.on_page_scanned or pass)() end
    end
    -- 0.9 build 4 (FB-064, RushJet1): random-suffix greens with Equip: stats ("of the Channeler",
    -- "of Healing", "of Shadow Protection") can come back from SetItemKey with 4+ lines (name, slot,
    -- required level) and no stat line. Only fall back to read_full when a suffixed item has no + or
    -- Equip: stat line (or shows <Random enchantment>) and has not already matched the validator.
    local function needs_suffix_tooltip(record)
        if (record.suffix_id or 0) == 0 and not has_ending(record) then
            return false
        end
        local lines = record.tooltip
        if not lines or #lines <= 1 then
            return true
        end
        local equip = ITEM_SPELL_TRIGGER_ONEQUIP or 'Equip:'
        local random_text = _G.ITEM_RANDOM_ENCHANT
        local has_stat = false
        for i = 2, #lines do
            local line = lines[i]
            if (random_text and strfind(line, random_text, 1, true)) or strfind(line, 'Random enchantment', 1, true) then
                return true
            end
            if strfind(line, '+', 1, true) or strfind(line, equip, 1, true) then
                has_stat = true
            end
        end
        return not has_stat
    end
    local function add(result)
        local record = info.browse_record(result)
        if not record then
            return false
        end
        -- 0.8.2 (FB-025) and 0.9 build 4 (FB-064): check tooltip text on the fast row first; only
        -- read individual auctions for suffixed gear whose fast tooltip is missing suffix stats.
        if tooltip_text and needs_suffix_tooltip(record) and not (validator and validator(record)) then
            read_full(result.itemKey)
            return true
        end
        record.validator = validator
        process_auction(record)
        return true
    end
    for i, result in ipairs(results) do
        if (result.totalQuantity or 0) > 0 then
            if open[item_key_string(result.itemKey)] then
                read_full(result.itemKey)
            elseif not add(result) then
                info.request_item(result.itemKey.itemID)
                tinsert(pending, result)
            end
            check_aborted(scan_state)
            if state.result and state.result.throttled then
                break
            end
        end
        if i % 100 == 0 then
            do (state.params.on_page_scanned or pass)() end
            aux.coro_wait()
            check_aborted(scan_state)
        end
    end
    local t0 = GetTime()
    while #pending > 0 and GetTime() - t0 < 5 do
        aux.coro_wait()
        check_aborted(scan_state)
        for i = #pending, 1, -1 do
            if add(pending[i]) then
                tremove(pending, i)
                check_aborted(scan_state)
            end
        end
    end
    for _ = 1, #pending do
        note_unread()
    end
    timing_add('items', #results)
    do (state.params.on_page_scanned or pass)() end
    check_aborted(scan_state)
end

-- auxForever: one item's auctions, for code running inside a scan (the sniper). They count as
-- price history like any search.
function M.read_item(item_key)
    local market = state and state.market or aux.market
    local records, complete = search(item_key)
    for _, record in ipairs(records or empty) do
        history.process_auction(record, market)
    end
    record_view(records, complete, true)
    return records
end

-- Rank by the number of readable buyout rows, so active commodities get checked first.
local function commodity_verification_candidates(collector)
    local candidates, visited = {}, 0
    for id in pairs(collector.partial) do
        local item_key = type(id) == 'number' and id > 0 and C_AuctionHouse.MakeItemKey(id)
        local details = item_key and C_AuctionHouse.GetItemKeyInfo(item_key)
        if type(details) == 'table' and details.isCommodity == true then
            local flat = collector.items[id .. ':0']
            tinsert(candidates, {key = item_key, rows = flat and #flat or 0})
        end
        visited = visited + 1
        aux.coro_slice(visited, 100)
    end
    sort(candidates, function(a, b)
        if a.rows ~= b.rows then return a.rows > b.rows end
        return a.key.itemID < b.key.itemID
    end)
    return candidates
end

-- Use the exact browse path that yielded a working key in the manual Rosecap control.
-- Browse supplies the key alone. The verification search still validates the entire price view.
local function lookup_rosecap_key(trace, deadline)
    local started = GetTime()
    local lookup = {name = 'Rosecap'}
    trace.lookup = lookup
    local rows, whole = browse_results({name = lookup.name, exact = true}, min(started + ROSECAP_BROWSE_SECONDS, deadline))
    lookup.seconds = GetTime() - started
    if not whole or type(rows) ~= 'table' then
        lookup.outcome = type(rows) == 'table' and 'incomplete item list' or 'no item list'
        return
    end
    local key
    for _, row in ipairs(rows) do
        local item_key = row.itemKey
        if item_key and item_key.itemID == ROSECAP then
            if key and not same_item_key(item_key, key) then
                lookup.outcome = 'more than one Rosecap key'
                return
            end
            key = item_key
        end
    end
    if not key then
        lookup.outcome = 'Rosecap missing from the item list'
        return
    end
    lookup.key = key_text(key)
    local details = C_AuctionHouse.GetItemKeyInfo(key)
    if type(details) == 'table' then
        lookup.metadata = details.isCommodity == true and 'commodity'
            or details.isCommodity == false and 'not classified as a commodity' or 'commodity flag missing'
    else
        lookup.metadata = 'unavailable'
    end
    -- The in-game Full search confirmed Rosecap is a commodity with this browse key.
    -- In the armed probe its own commodity result event and complete tiers establish eligibility.
    lookup.outcome = 'found the exact Rosecap key'
    return key
end

local function verify_commodity_prices(candidates, scan_state, log, rosecap_unread)
    local started = GetTime()
    local deadline = started + COMMODITY_VERIFY_SECONDS
    local trace = scan_state.rosecap_trace
    local on_verify = scan_state.params.on_verify or pass
    if trace and rosecap_unread then
        on_verify(0, COMMODITY_VERIFY_SECONDS)
        check_aborted(scan_state)
        local key = lookup_rosecap_key(trace, deadline)
        for i, candidate in ipairs(candidates) do
            if candidate.key.itemID == ROSECAP then
                trace.previous_rank = i
                tremove(candidates, i)
                break
            end
        end
        if key then tinsert(candidates, 1, {key = key}) end
    end
    local limit = min(#candidates, COMMODITY_VERIFY_LIMIT)
    log.verification_attempts, log.verification_candidates, log.verified = 0, #candidates, 0
    log.verification_results = {}
    local failures = {no_response = 0, incomplete = 0, invalid = 0}
    log.verification_failures = failures
    for i = 1, limit do
        if GetTime() >= deadline or is_throttled() then break end
        on_verify(i, COMMODITY_VERIFY_SECONDS)
        check_aborted(scan_state)
        local item_key = candidates[i].key
        local id = item_key.itemID
        local traced = trace and id == ROSECAP
        last_read = item_key
        log.verification_attempts = i
        -- Require a fresh response and all its tiers. This pass never writes values from replication.
        local complete = request_commodity_results(item_key, nil, deadline, scan_state.trace_phase, traced)
        if traced then
            trace.verification_snapshot = commodity_snapshot(id)
        end
        if complete == nil then
            failures.no_response = failures.no_response + 1
            log.verification_results[id] = 'no matching response before the request stopped'
        elseif not complete then
            failures.incomplete = failures.incomplete + 1
            log.verification_results[id] = 'some result pages were missing'
        else
            local flat = {}
            local valid, units = true, 0
            local tier_count = C_AuctionHouse.GetNumCommoditySearchResults(id)
            for index = 1, tier_count do
                local tier = C_AuctionHouse.GetCommoditySearchResultInfo(id, index)
                if type(tier) ~= 'table' or tier.itemID ~= id
                   or type(tier.quantity) ~= 'number' or tier.quantity < 1 or tier.quantity >= math.huge
                   or tier.quantity ~= floor(tier.quantity)
                   or type(tier.unitPrice) ~= 'number' or tier.unitPrice < 1 or tier.unitPrice >= math.huge
                   or tier.unitPrice ~= floor(tier.unitPrice) then
                    valid = false
                    break
                end
                -- Use the whole tier quantity, including the player's listings.
                tinsert(flat, tier.unitPrice)
                tinsert(flat, tier.quantity)
                units = units + tier.quantity
            end
            local key = id .. ':0'
            local reported_units = valid and units > 0 and C_AuctionHouse.GetCommoditySearchResultsQuantity(id)
            if traced then
                trace.validation = {tiers = tier_count, units_read = units, reported_units = reported_units, valid = valid}
            end
            local saved, price, amount, at
            if valid and units > 0 and units == reported_units then
                saved, price, amount, at = history.record_view(key, flat, scan_state.market)
            end
            if saved then
                log.verified = log.verified + 1
                log.saved = log.saved + 1
                if log.results[key] == 'partial' then log.partial = log.partial - 1 end
                log.results[key] = 'verified'
                log.verification_results[id] = 'complete search saved'
                if traced then trace.verified_price = {price = price, units = amount, at = at} end
            else
                failures.invalid = failures.invalid + 1
                log.verification_results[id] = 'missing or invalid price tiers, or a quantity mismatch'
            end
        end
    end
    log.verification_seconds = GetTime() - started
    log.verification_budget = COMMODITY_VERIFY_SECONDS
    if trace then trace.verification_result = log.verification_results[ROSECAP] end
end

function replicate()
    local scan_state = state
    local market_data = aux.market_data(scan_state.market)
    local log = {
        market = scan_state.market, started_at = time(), outcome = 'running', phase = 'waiting for the auction house',
        total = 0, read = 0, without_buyout = 0, unread = 0, unidentified = 0,
        saved = 0, partial = 0, no_price = 0, results = {}, bid_only = {},
        unread_reasons = {}, unread_by_item = {},
    }
    scan_state.full_scan_log, market_data.full_scan_log = log, log
    if rosecap_armed and scan_state.params.verify_commodities then
        rosecap_armed = nil
        local trace = {market = scan_state.market, started_at = log.started_at}
        market_data.rosecap_trace, scan_state.rosecap_trace = trace, trace
        rosecap_visit = {trace = trace, visit = aux.market_visit()}
    end
    if raw_scan_armed then
        raw_scan_armed = nil
        scan_state.raw_dump = _G.AuxForeverScanDump.start(scan_state.market)
    end
    local raw_dump = scan_state.raw_dump
    local get_count = raw_dump and raw_dump.get_count or C_AuctionHouse.GetNumReplicateItems
    local wait = listen({'REPLICATE_ITEM_LIST_UPDATE'}, nil, REPLICATE_WAIT, true)
    local t_request = GetTime()
    -- 0.8.2: what the Full scan's parts took, for its closing line (FB-027: measure before guessing)
    local result = {full = {}}
    state.result = result
    C_AuctionHouse.ReplicateItems()
    aux.account_data.replicate_time = time()
    -- the seconds waited so far, once a second, so a long wait does not look stuck
    local shown
    local answered = wait(REPLICATE_WAIT, function(elapsed)
        local second = floor(elapsed)
        if second ~= shown then
            shown = second
            do (state.params.on_wait or pass)(second) end
        end
    end)
    if not answered then
        result.full.failed = true
        finish_full_scan_log(scan_state, 'timed out')
        aux.print(format('Full scan: the auction house did not answer within %d minutes, so nothing was recorded. It may be busy, or a Full scan ran recently (a Full scan by another addon counts too). The Full scan button lights up again 15 minutes after this try.', REPLICATE_WAIT / 60))
        return
    end
    result.full.server = GetTime() - t_request
    log.phase = 'receiving auctions'
    -- the list can arrive in several parts; wait until it stops growing
    local t_arriving = GetTime()
    local count, t0 = get_count(), GetTime()
    while GetTime() - t0 < 2 do
        aux.coro_wait()
        if get_count() ~= count then
            count, t0 = get_count(), GetTime()
        end
    end
    if raw_dump then raw_dump.mark('initial', count) end
    result.full.arriving = GetTime() - t_arriving
    result.full.auctions = count
    log.total, log.phase = count, 'reading auctions'
    local t_reading = GetTime()

    -- auxForever (0.5): each item's prices are gathered while the list is read and recorded once at
    -- the end (core/history.lua); the gathered numbers are dropped after that
    -- 0.8.2.1 (outside review 2026-11-10, R-07 to R-09, FB-027):
    -- - the read pauses by the clock (aux.coro_due), not every 100 auctions
    -- - without an on_auction callback no auction record is built: info.replicate_reader gives the
    --   price key, buyout and count, which is all the price history takes. on_progress(done, total)
    --   says how far it is, once per pause (the bar was redrawn for every auction).
    -- - listings the game has not loaded yet are asked about a share at a time, going round, not
    --   all of them every frame
    local collector = history.new_collector(scan_state.market)
    local on_auction, on_progress = state.params.on_auction, state.params.on_progress or pass
    local read = info.replicate_reader(raw_dump)
    local pending, waiting, pending_reasons, requested = {}, {}, {}, {}
    local function without_buyout(item_id)
        log.without_buyout = log.without_buyout + 1
        log.bid_only[item_id] = true
    end
    -- reads one listing; false while the game has not loaded it
    local function take(index, first)
        local item_id, reason
        if on_auction then
            local record
            record, item_id, reason = info.replicate_record(index, raw_dump)
            if record then
                process_auction(record, nil, count, collector)
                if (record.buyout_price or 0) <= 0 then without_buyout(record.item_id) end
                log.read = log.read + 1
                return true
            end
        else
            local key, buyout, units
            key, buyout, units, item_id = read(index)
            if key then
                if buyout > 0 then
                    history.process_price(key, buyout, units, scan_state.market)
                    history.collect_price(collector, key, ceil(buyout / units), units)
                else
                    without_buyout(item_id)
                end
                log.read = log.read + 1
                return true
            end
            item_id, reason = buyout, units
        end
        pending_reasons[index] = reason
        if first then
            pending[index] = item_id or true
            tinsert(waiting, index)
        elseif pending[index] == true and item_id then
            pending[index] = item_id
        end
        if item_id and not requested[item_id] then
            requested[item_id] = true
            info.request_item(item_id)
        end
        return false
    end
    for index = 0, count - 1 do
        take(index, true)
        check_aborted(scan_state)
        if aux.coro_due(index, 100) then
            on_progress(log.read, count)
            check_aborted(scan_state)
            aux.coro_wait()
        end
    end
    on_progress(log.read, count)
    check_aborted(scan_state)
    result.full.reading = GetTime() - t_reading
    log.reading_seconds = result.full.reading
    -- items the client had not cached yet
    log.phase = 'retrying unread auctions'
    if raw_dump then raw_dump.mark('retry', count) end
    local t1 = GetTime()
    local at_index = 1
    while #waiting > 0 and GetTime() - t1 < 30 do
        aux.coro_wait()
        for i = 1, min(#waiting, 200) do
            if at_index > #waiting then
                at_index = 1
            end
            local index = waiting[at_index]
            if take(index) then
                pending[index], pending_reasons[index] = nil, nil
                waiting[at_index] = waiting[#waiting]
                waiting[#waiting] = nil
            else
                at_index = at_index + 1
            end
            check_aborted(scan_state)
            if aux.coro_due(i, 200) then
                break
            end
        end
        on_progress(log.read, count)
        check_aborted(scan_state)
    end
    local final_retry_started = GetTime()
    log.retry_seconds = final_retry_started - t1
    if #waiting > 0 then
        if raw_dump then raw_dump.mark('final_retry', count) end
        for i, index in ipairs(waiting) do
            if take(index) then
                pending[index], pending_reasons[index] = nil, nil
            end
            if aux.coro_due(i, 100) then
                on_progress(log.read, count)
                check_aborted(scan_state)
                aux.coro_wait()
            end
        end
        on_progress(log.read, count)
        check_aborted(scan_state)
    end
    result.full.items = GetTime() - t1
    log.final_retry_seconds = result.full.items - log.retry_seconds
    result.full.recorded = log.read
    -- An item with unread auctions has no complete market view.
    log.phase = 'saving prices'
    for index, item_id in pairs(pending) do
        local reason = pending_reasons[index]
        log.unread = log.unread + 1
        log.unread_reasons[reason] = (log.unread_reasons[reason] or 0) + 1
        if item_id == true then
            log.unidentified = log.unidentified + 1
        else
            collector.partial[item_id] = true
            local reasons = log.unread_by_item[item_id]
            if not reasons then
                reasons = {}
                log.unread_by_item[item_id] = reasons
            end
            reasons[reason] = (reasons[reason] or 0) + 1
        end
    end
    local candidates
    if scan_state.params.verify_commodities and next(collector.partial) then
        log.phase = 'finding commodities to verify'
        candidates = commodity_verification_candidates(collector)
        check_aborted(scan_state)
    end
    local trace = scan_state.rosecap_trace
    local rosecap_unread = trace and collector.partial[ROSECAP]
    if trace then
        trace.eligibility = rosecap_unread and 'Rosecap had identified unread listings.'
            or 'Rosecap had no identified unread listings.'
    end
    log.phase = 'saving prices'
    local at = GetTime()
    history.finish_collector(collector, #view_handlers > 0 and function(key, flat)
        for _, f in ipairs(view_handlers) do
            f(at, key, flat, scan_state.market)
        end
    end or nil, function(key, outcome)
        log[outcome] = log[outcome] + 1
        log.results[key] = outcome
    end)
    check_aborted(scan_state)
    market_data.last_full_scan = time()
    if candidates then
        if raw_dump then raw_dump.mark('replication_finished', count) end
        log.phase = 'verifying commodities'
        if trace then
            trace.verification = {}
            scan_state.trace_phase = start_trace_phase(trace.verification)
        end
        verify_commodity_prices(candidates, scan_state, log, rosecap_unread)
        check_aborted(scan_state)
    end
    finish_full_scan_log(scan_state, count == 0 and 'empty response' or log.unread > 0 and 'completed with unread auctions' or 'completed')
    if not state.params.quiet and (log.unread > 0 or log.saved == 0) then
        aux.print(format('Full scan diagnostics: %d market prices saved, %d unread auctions. See /aux debug scan.',
            log.saved, log.unread))
        if log.verified and log.verified > 0 then
            aux.print(format('Recovered %d commodity prices from complete item searches.', log.verified))
        end
    end
end

-- auxForever: /aux debug list. Times the item list of the whole auction house without opening any
-- item, which is what fast mode and the sniper would do: how long it takes and how big it is.
function M.measure_item_list()
    if state or previous_requests[false] or (aux.market_visit() and not aux.market_visit().house) then
        aux.print('A search is running; try again when it is done.')
        return
    end
    aux.coro_thread(function()
        -- a scan state of its own, so no search starts meanwhile and Close stops it like a search
        state = {id = aux.coro_id(), params = {}, listener_ids = {}}
        local requests_before = requests_sent
        local t0 = GetTime()
        -- no pcall here: WoW's Lua 5.1 cannot pause (yield) inside one, and the request must wait
        local item_keys = browse({})
        local requests = requests_sent - requests_before
        state = nil
        if not item_keys then
            aux.print('Item list: the auction house did not answer.')
            return
        end
        aux.print(format('Item list of the whole auction house: %d items in %s (%d %s)', #item_keys, format_seconds(GetTime() - t0), requests, requests == 1 and 'request' or 'requests'))
    end)
end

function scan()
    local scan_state = state
    state.query_index = 1
	while get_query() do
		do (state.params.on_start_query or pass)(state.query_index) end
        check_aborted(scan_state)
        if state.params.get_all then
            replicate()
        elseif get_query().item_keys then
            scan_item_keys(get_query().item_keys)
        elseif state.params.fast or state.params.on_item_list then
            local t_browse = GetTime()
            local results, whole = browse_results(get_query().blizzard_query or empty)
            timing_add('browse', GetTime() - t_browse)
            if timing then
                timing.answer = max(0, timing.answer - (GetTime() - t_browse))
            end
            note_list(results, whole)
            if not results then
                -- said by note_list
            elseif state.params.on_item_list then
                state.params.on_item_list(results, get_query())
            else
                scan_item_list(results)
            end
        else
            local t_browse = GetTime()
            local results, whole = browse_results(get_query().blizzard_query or empty)
            timing_add('browse', GetTime() - t_browse)
            -- the item list's own request time is counted as item list, not as server answers
            if timing and results then
                timing.answer = max(0, timing.answer - (GetTime() - t_browse))
            end
            note_list(results, whole)
            if results then
                -- 0.8: params.skip_key leaves out items the caller needs only the lowest price of,
                -- which the item list already gives (the Post tab's other gear endings: one search
                -- each made a Merc Sword take about 25 requests, Tyler, build 7)
                local item_keys = {}
                for _, result in ipairs(results) do
                    if not (state.params.skip_key and state.params.skip_key(result)) then
                        tinsert(item_keys, result.itemKey)
                    end
                end
                scan_item_keys(item_keys)
            end
        end
        check_aborted(scan_state)
        if state.result and state.result.throttled then
            break
        end
        state.query_index = state.query_index + 1
    end
	complete()
end
