select(2, ...) 'aux.core.history'

local aux = require 'aux'

local persistence = require 'aux.util.persistence'

-- auxForever (0.5): better price data (docs/price-data.md, "Plan for 0.5").
--
-- Per item, one packed line in the saved variables:
--   day         the day number (days since 1 January 1970, local calendar) the "today" fields belong to
--   low         today's lowest unit buyout seen by any scan ("Today" in tooltips)
--   market      today's market price: the middle unit price of the cheapest 5% of the units listed
--               (build 4; was the average of the cheapest 20%), recorded only from a complete view of
--               the item (every auction of it was seen)
--   units       how many units that complete view listed
--   points      up to 14 past days: day number, that day's price (its market price, or its lowest
--               price when no complete view was seen that day) and its units
--   seen        optional Unix timestamp of the latest recorded price (0.10.0.1; preserved across
--               midnight rollovers so tooltips show exact minutes/hours/days even after /reload)
-- The usual price ("Value") is the weighted median of the past days' prices; a day's weight halves
-- every 7 days of age, so recent days count more. One cheap auction moves the market price only a
-- little, where it used to set the whole day.

local history_schema = {'tuple', '#', {day='number'}, {low='number'}, {market='number'}, {units='number'}, {points={'list', ';', {'tuple', '@', {day='number'}, {value='number'}, {units='number'}}}}, {seen='number'}}
-- the 0.4 format (history_version 2): when the day ends (a timestamp), today's lowest, past lows
local old_schema = {'tuple', '#', {next_push='number'}, {daily_min_buyout='number'}, {data_points={'list', ';', {'tuple', '@', {value='number'}, {time='number'}}}}}

M.MARKET_SHARE = .05
M.MAX_POINTS = 14
M.HALF_LIFE = 7
-- a usual price whose newest data is this many days old is shown dimmed (legacy fallback threshold)
M.OLD_DAYS = 7
-- companion snapshots newer than this skip Auto Full scan on AH open
M.COMPANION_FRESH_SECONDS = 3 * 3600
-- 0.10.0.1 (Tyler, 2026-12-02): granular scan-age cap (30d) and 5-tier freshness thresholds (hours)
M.AGE_MAX_DAYS = 30
M.AGE_BLUE_HOURS = 3
M.AGE_GREEN_HOURS = 9
M.AGE_YELLOW_HOURS = 24
M.AGE_ORANGE_HOURS = 48

local stores = {}
function store_for(market)
	return stores[market or aux.market]
end

local function make_store(saved)
	return {saved = saved, data = saved.history, values = {}, minimums = {}, retired = {}}
end

local function valid_timestamp(ts)
	return type(ts) == 'number' and ts >= 1000000000 and ts <= 4102444800 and ts or nil
end

-- Companion App read-only price table (AUX_COMPANION_DATA, from optional auxForever_AppData addon).
-- Cached by table reference so Sniper lookups over 25,000 items stay O(1) with zero per-call allocations.
local comp_cache_set, comp_cache_root, comp_market, comp_meta, comp_mismatch

local function companion_expected_market()
	local realm = aux.realm_key and aux.realm_key() or ''
	local faction = UnitFactionGroup and UnitFactionGroup('player') or ''
	local reg, rs = strmatch(realm, '^([A-Za-z]+)%-(.+)$')
	local region = reg and strlower(reg) or nil
	if region == 'unknown' then
		region = nil
	end
	local rslug
	if rs then
		local lrs = strlower(rs)
		if strfind(lrs, '^hardcore') then
			rslug = 'hardcore'
		elseif lrs == 'rppvp' or lrs == 'rp-pvp' then
			rslug = 'rppvp'
		elseif lrs == 'pvp' then
			rslug = 'pvp'
		elseif lrs == 'rp' then
			rslug = 'rp'
		elseif lrs == 'normal' then
			rslug = 'normal'
		end
	end
	local fslug = faction == 'Alliance' and 'alliance' or faction == 'Horde' and 'horde' or nil
	local slug = (rslug and fslug) and (rslug .. '-' .. fslug) or nil
	return region, slug, fslug
end

local function build_mismatch(root, data_region, region, slug, fslug)
	local avail = {}
	for k, v in pairs(root.markets) do
		if type(k) == 'string' and type(v) == 'table' and type(v.items) == 'table' then
			tinsert(avail, k)
		end
	end
	if #avail == 0 then
		return nil
	end
	sort(avail)
	return {
		expected = (region or '?') .. '/' .. (slug or fslug or '?'),
		data_region = data_region or '?',
		available = table.concat(avail, ', '),
	}
end

local function resolve_companion()
	local root = _G.AUX_COMPANION_DATA
	if comp_cache_set and root == comp_cache_root then
		return comp_market, comp_meta
	end
	comp_cache_set, comp_cache_root, comp_market, comp_meta, comp_mismatch = true, root, nil, nil, nil
	if type(root) ~= 'table' or root.version ~= 1 or type(root.markets) ~= 'table' then
		return nil, nil
	end
	local region, slug, fslug = companion_expected_market()
	local data_region = type(root.region) == 'string' and strlower(root.region) or nil
	if region and data_region and region ~= data_region then
		comp_mismatch = build_mismatch(root, data_region, region, slug, fslug)
		return nil, nil
	end
	local market, matched_slug
	if slug and type(root.markets[slug]) == 'table' then
		market, matched_slug = root.markets[slug], slug
	elseif not slug and fslug then
		-- Fallback when ruleset cannot be read: accept only if exactly one market matches the player's faction.
		local suffix = '-' .. fslug
		local found, found_slug, matches = nil, nil, 0
		for k, v in pairs(root.markets) do
			if type(k) == 'string' and type(v) == 'table' and strsub(k, -strlen(suffix)) == suffix then
				found, found_slug, matches = v, k, matches + 1
			end
		end
		if matches == 1 then
			market, matched_slug = found, found_slug
		end
	end
	if not market or type(market.items) ~= 'table' then
		comp_mismatch = build_mismatch(root, data_region, region, slug, fslug)
		return nil, nil
	end
	local updated = tonumber(market.updated) or tonumber(root.updated) or 0
	if updated < 1000000000 or updated > 4102444800 then
		return nil, nil
	end
	local count = tonumber(market.count) or 0
	comp_market = market.items
	comp_meta = {
		region = data_region or region or '?',
		market = matched_slug,
		updated = updated,
		day = day_of_time(updated),
		count = count,
	}
	return comp_market, comp_meta
end

local function companion_enabled()
	return not aux.account_data or aux.account_data.companion_prices ~= false
end

-- Plain-item lookup only ("id:0"); random-suffix gear ("4575:of the wolf") stays on local scans.
local function companion_entry(item_key, market)
	if (market or aux.market) ~= 'faction' or not companion_enabled() or type(item_key) ~= 'string' then
		return nil
	end
	local items, meta = resolve_companion()
	if not items then
		return nil
	end
	if strsub(item_key, -2) ~= ':0' then
		return nil
	end
	local id = tonumber(strsub(item_key, 1, -3))
	if not id or id <= 0 or floor(id) ~= id then
		return nil
	end
	local row = items[id]
	if type(row) ~= 'table' or type(row[1]) ~= 'number' or row[1] <= 0 then
		return nil
	end
	return row, meta
end

function M.companion_age_text(seconds)
	if not seconds or seconds < 0 then
		return 'just now'
	elseif seconds < 60 then
		return 'just now'
	elseif seconds < 3600 then
		return floor(seconds / 60) .. 'm ago'
	elseif seconds < 86400 then
		return floor(seconds / 3600) .. 'h ago'
	end
	return floor(seconds / 86400) .. 'd ago'
end

function M.companion_status(now)
	local items, meta = resolve_companion()
	if not items or not meta then
		return nil
	end
	local age = max(0, (now or time()) - meta.updated)
	local enabled = companion_enabled()
	return {
		enabled = enabled,
		region = meta.region,
		market = meta.market,
		updated = meta.updated,
		count = meta.count,
		age_seconds = age,
		fresh = enabled and age <= COMPANION_FRESH_SECONDS,
	}
end

function M.companion_mismatch()
	resolve_companion()
	return comp_mismatch
end

function M.companion_fresh(now)
	if aux.market == 'blackwater' then
		return false
	end
	local st = companion_status(now)
	return st ~= nil and st.fresh == true
end

function M.invalidate_cache()
	for _, store in pairs(stores) do store.values = {} end
	comp_cache_set = false
	comp_cache_root = nil
	comp_market = nil
	comp_meta = nil
	comp_mismatch = nil
end

function aux.event.PLAYER_LOGIN()
	stores.faction = make_store(aux.faction_data)
	stores.blackwater = make_store(aux.faction_data.blackwater)
	aux.faction_data.price_keys_since = aux.faction_data.price_keys_since or today()
	comp_cache_set = false
	comp_cache_root = nil
	aux.coro_thread(function()
		forget_old_prices(nil, 'faction')
		forget_old_prices(nil, 'blackwater')
	end)
end

-- 0.8.2.1 (outside review 2026-11-10, R-10; Tyler, 2026-11-10: "Yes"): prices of items aux has not
-- seen at the auction house for FORGET_DAYS days are forgotten. Every item ever seen kept its line
-- forever, and since 0.8 each gear ending is an item of its own; all of it loads at every login.
-- Once a day at most, at login, in a thread that pauses by the clock. "Seen" is the day of a line's
-- newest price, not the day it was last read (a tooltip or a Sniper round reads a line and moves
-- its day on without having seen the item).
M.FORGET_DAYS = 90

-- the day number a saved line's newest price is from, without unpacking the line; nil if unreadable
function M.last_seen_day(str)
	local day = tonumber(strmatch(str, '^(%d+)#'))
	if not day then
		return
	end
	if day > 1e7 then
		-- a 0.4 line: when its day ended (a timestamp), today's lowest, then the past lows with
		-- the time each day ended
		local next_push, daily_min, point_time = strmatch(str, '^(%d+)#(%d*)#%d*@?(%d*)')
		local seen = daily_min ~= '' and tonumber(next_push) or tonumber(point_time)
		return seen and day_of_time(seen - 43200) or nil
	end
	local low, market, point_day = strmatch(str, '^%d+#(%d*)#(%d*)#%d*#(%d*)')
	if not low then
		return
	end
	if low ~= '' or market ~= '' then
		return day
	end
	return tonumber(point_day)
end

-- must run inside a coroutine (it pauses). now: today's day number (given by tests). Returns how
-- many lines were forgotten, or nil when it already ran today.
function M.forget_old_prices(now, market)
	local store = store_for(market)
	local data = store and store.data
	now = now or today()
	if not data or store.saved.history_trimmed == now then
		return
	end
	store.saved.history_trimmed = now
	-- the keys first, in one go: the walk below pauses, and a table must not gain keys (a scan
	-- recording a new item) while it is walked
	local keys, n = {}, 0
	for key in pairs(data) do
		n = n + 1
		keys[n] = key
	end
	local forgotten = 0
	for i = 1, n do
		local key = keys[i]
		local str = data[key]
		local seen = type(str) == 'string' and last_seen_day(str)
		if seen and now - seen > FORGET_DAYS then
			data[key] = nil
			store.values[key] = nil
			store.minimums[key] = nil
			forgotten = forgotten + 1
		end
		aux.coro_slice(i, 500)
	end
	return forgotten
end

-- the price history is read once the saved variables load (PLAYER_LOGIN); before that every price is unknown
function M.loaded()
	return stores.faction ~= nil
end

-- days since 1 January 1970 of a calendar date (Howard Hinnant's days_from_civil). Calendar days,
-- so summer time and time zones never make two days share a number or skip one.
function M.day_number_of(year, month, day)
	if month <= 2 then year = year - 1 end
	local era = floor(year / 400)
	local yoe = year - era * 400
	local doy = floor((153 * (month + (month > 2 and -3 or 9)) + 2) / 5) + day - 1
	local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

function M.day_of_time(timestamp)
	if type(timestamp) ~= 'number' or timestamp < 86400 or timestamp > 4102444800 then
		return today()
	end
	local t = date('*t', timestamp)
	if type(t) ~= 'table' then
		return today()
	end
	return day_number_of(t.year, t.month, t.day)
end

do
	local current_day, until_time = 0, 0
	-- today's day number; worked out again only after local midnight
	function M.today()
		if time() >= until_time then
			local t = date('*t')
			current_day = day_number_of(t.year, t.month, t.day)
			t.hour, t.min, t.sec = 24, 0, 0
			until_time = time(t)
		end
		return current_day
	end
	-- the time today ends (kept for code that waits for midnight)
	function M.get_next_push()
		today()
		return until_time
	end
end

function new_record()
	return { day = today(), points = {} }
end

-- a 0.4 line becomes a 0.5 record: every past daily low is kept with its day; its old time was the
-- midnight that ended that day, so the day is read 12 hours earlier
function M.convert_old(str)
	local old = persistence.read(old_schema, str)
	local record = { day = day_of_time((old.next_push or time()) - 43200), low = old.daily_min_buyout, points = {} }
	for _, point in ipairs(old.data_points or empty) do
		if point.value and point.time then
			tinsert(record.points, { day = day_of_time(point.time - 43200), value = point.value })
		end
	end
	return record
end

local function unpack_record(str)
	-- a 0.4 line starts with a timestamp (10 digits), a 0.5 line with a day number (5 digits)
	local first = tonumber(strmatch(str, '^[^#]*'))
	if first and first > 1e7 then
		return convert_old(str)
	end
	local record = persistence.read(history_schema, str)
	record.day = record.day or today()
	return record
end

function read_record(item_key, market)
	local data = store_for(market).data
	local record = data[item_key] and unpack_record(data[item_key]) or new_record()
	if record.day < today() then
		push_record(record)
		write_record(item_key, record, market)
	end
	return record
end

-- 0.8 (review H-006, finding 7): before 0.8 every ending of a gear item was priced as one, under
-- "id:0". aux reads gear by its ending now, but that old mixed price stayed under "id:0", where a
-- price asked by item ID (AuxForeverAPI) or a plain link still found it, never updated again. The
-- first time an item's ending gets a price, an "id:0" price with nothing newer than the update is
-- removed. One kept since the update is a real plain item and stays.
local function retire_plain(item_key, store)
	if not store.saved.price_keys_since then return end
	local data, retire_checked = store.data, store.retired
	local id, ending = strmatch(item_key, '^(%d+):(.+)$')
	if not id or ending == '0' or retire_checked[id] then
		return
	end
	retire_checked[id] = true
	local plain = id .. ':0'
	local str = data[plain]
	if not str then
		return
	end
	local old = unpack_record(str)
	local last = (old.low or old.market) and old.day or (old.points and old.points[1] and old.points[1].day) or 0
	if last < store.saved.price_keys_since then
		data[plain] = nil
		store.values[plain] = nil
	end
end

function write_record(item_key, record, market)
	local store = store_for(market)
	store.data[item_key] = persistence.write(history_schema, record)
	store.values[item_key] = nil
	retire_plain(item_key, store)
end

-- the day's price for the record: its market price, else its lowest
local function day_price(record)
	return record.market or record.low
end

function push_record(record)
	local price = day_price(record)
	if price then
		tinsert(record.points, 1, { day = record.day, value = price, units = record.market and record.units or nil })
		while #record.points > MAX_POINTS do
			tremove(record.points)
		end
	end
	-- Keep record.seen across midnight rollover (0.10.0.1) so a scan at 11:30 PM still shows "1h" at 12:30 AM.
	record.day, record.low, record.market, record.units = today(), nil, nil, nil
end

-- auxForever: a scan sees every auction, and aux unpacked and repacked the item's saved history for
-- each one. Today's lowest price per item is kept in memory (one number per item seen today), so
-- the saved text is only touched when a price is a new low for the day.
local function today_min_table(market)
	local store = store_for(market)
	if today() ~= store.day then
		store.minimums, store.day = {}, today()
	end
	return store.minimums
end

function M.process_auction(auction_record, market)
	process_price(auction_record.price_key or auction_record.item_key, auction_record.buyout_price, auction_record.count, market)
end

-- the same from plain numbers: a price key, a buyout and how many it is for (0.8.2.1: the Full scan
-- reads these without building an auction record)
function M.process_price(key, buyout_price, count, market)
	local unit_buyout_price = ceil(buyout_price / count)
	if unit_buyout_price <= 0 then
		return
	end
	local mins = today_min_table(market)
	local known = mins[key]
	if known and unit_buyout_price >= known then
		return
	end
	local item_record = read_record(key, market)
	if unit_buyout_price < (item_record.low or math.huge) then
		item_record.low = unit_buyout_price
		if not item_record.market then
			item_record.seen = time()
		end
		write_record(key, item_record, market)
	end
	mins[key] = item_record.low or unit_buyout_price
end

-- units of an auction record: commodity tiers and replicated stacks carry them in count, an item
-- search row is auction_count identical auctions of one item each
function M.record_units(record)
	return max(1, record.count or 1) * max(1, record.auction_count or 1)
end

-- Market price of a list of unit prices and counts, flat: {price1, count1, price2, count2, ...}.
-- The middle unit price of the cheapest MARKET_SHARE of the units (at least one unit): close to the
-- cheapest price that has a real amount behind it, and one odd cheap auction does not set it.
-- Build 3 averaged the cheapest 20%, which in a deep market reached far above the lowest listing
-- (Linen Cloth: 32c with 2,600 units listed at 23c to 36c; Tyler, 2026-10-07).
function M.market_price(flat)
	local n = #flat / 2
	if n == 0 then
		return
	end
	local order = {}
	local total = 0
	for i = 1, n do
		order[i] = i
		total = total + flat[2 * i]
	end
	if total <= 0 then
		return
	end
	sort(order, function(a, b) return flat[2 * a - 1] < flat[2 * b - 1] end)
	local middle = ceil(max(1, ceil(total * MARKET_SHARE)) / 2)
	local seen, price = 0
	for _, i in ipairs(order) do
		seen = seen + flat[2 * i]
		price = flat[2 * i - 1]
		if seen >= middle then
			break
		end
	end
	return price, total, flat[2 * order[1] - 1]
end

-- One complete view of an item (every auction of it): flat unit prices and counts as above. Sets
-- today's market price and units (the latest complete view of the day wins) and today's lowest.
function M.record_view(item_key, flat, house)
	local market, units, lowest = market_price(flat)
	if not market then
		return
	end
	local record = read_record(item_key, house)
	record.market, record.units = market, units
	if lowest < (record.low or math.huge) then
		record.low = lowest
	end
	record.seen = time()
	write_record(item_key, record, house)
	local mins = today_min_table(house)
	mins[item_key] = record.low
	return true, market, units, record.seen
end

-- A complete view from auction records (one item's search results). views (0.8), when given, keeps
-- what was seen of each price key earlier in the same scan, so the versions of one gear name add up.
-- hold (review H-006, finding 3): only add to views and write nothing yet; the scan writes the
-- price with write_view once the item's last version is in, so a search stopped halfway through an
-- item's versions does not replace today's price with part of them. Returns the price key.
function M.record_view_of(records, views, hold, market)
	local flat, key = {}, nil
	for _, record in ipairs(records or empty) do
		local units = record_units(record)
		local record_key = record.price_key or record.item_key
		if (record.buyout_price or 0) > 0 and record_key and units > 0 then
			key = key or record_key
			if record_key == key then
				tinsert(flat, ceil(record.buyout_price / max(1, record.count or 1)))
				tinsert(flat, units)
			end
		end
	end
	if key then
		if views then
			local seen = views[key] or {}
			views[key] = seen
			for _, v in ipairs(flat) do tinsert(seen, v) end
			flat = seen
		end
		if not hold then
			record_view(key, flat, market)
		end
	end
	return key
end

-- the view kept for a price key in a scan's views (see record_view_of)
function M.write_view(views, key, market)
	if views and views[key] then
		return record_view(key, views[key], market)
	end
end

function M.data_points(item_key)
	return read_record(item_key).points
end

local function compute_value(record)
	local points = record.points
	if #points == 0 then
		return day_price(record)
	end
	local total_weight, weighted_values = 0, {}
	local newest = points[1].day
	for _, point in ipairs(points) do
		local weight = .5 ^ ((newest - point.day) / HALF_LIFE)
		total_weight = total_weight + weight
		tinsert(weighted_values, { value = point.value, weight = weight })
	end
	for _, weighted_value in ipairs(weighted_values) do
		weighted_value.weight = weighted_value.weight / total_weight
	end
	return weighted_median(weighted_values)
end

local function cached(item_key, market)
	local value_cache = store_for(market).values
	local entry = value_cache[item_key]
	if not entry or entry.day ~= today() then
		local record = read_record(item_key, market)
		local seen = (record.low or record.market) and record.day or (record.points[1] and record.points[1].day)
		-- the latest price: today's (market, else lowest) when seen today, else the newest past day's
		local latest = day_price(record) or (record.points[1] and record.points[1].value)
		-- complete: days with a complete look (a Full scan or full search, which counts what is
		-- listed), not only the lowest price of a single auction or a 0.4 line. Today counts once it
		-- has one (Tyler, 0.6 build 9: a Full scan today is as real as one yesterday)
		local complete = record.units and 1 or 0
		for _, point in ipairs(record.points) do
			if point.units then complete = complete + 1 end
		end
		entry = {
			value = compute_value(record),
			latest = latest,
			day = today(),
			days = #record.points,
			complete = complete,
			age = seen and today() - seen or nil,
			seen_at = valid_timestamp(record.seen),
		}
		value_cache[item_key] = entry
	end
	return entry
end

local function companion_usual(item_key, market)
	local row, meta = companion_entry(item_key, market)
	local store = store_for(market)
	local local_entry = store and store.data[item_key] and cached(item_key, market) or nil
	if not row then
		if not local_entry then
			return nil, 0, 0, nil
		end
		return local_entry.value, local_entry.days, local_entry.complete, local_entry.age
	end
	local comp_usual = (type(row[3]) == 'number' and row[3] > 0) and row[3] or row[1]
	local comp_days = max(1, type(row[5]) == 'number' and floor(row[5]) or 1)
	local comp_age = max(0, today() - meta.day)
	if not local_entry then
		return comp_usual, comp_days, comp_days, comp_age
	end
	local age = local_entry.age and min(local_entry.age, comp_age) or comp_age
	-- Prefer companion's multi-day hourly history when it has >=3 days (and at least as many as local),
	-- or when local history is still thin (<3 complete days) and companion has more days.
	if (comp_days >= 3 and comp_days >= local_entry.complete) or (local_entry.complete < 3 and comp_days > local_entry.complete) then
		return comp_usual, comp_days, comp_days, age
	end
	return local_entry.value, local_entry.days, local_entry.complete, age
end

function M.value(item_key, market)
	-- auxForever: an item without any history needs no unpacking and no cache entry (the Sniper asks
	-- about every item on the auction house)
	local val = companion_usual(item_key, market)
	return val
end

-- auxForever: the usual price and how many days of history it rests on, from the same cache (the
-- Sniper used to unpack the saved history again just to count its days)
function M.value_and_days(item_key, market)
	local val, days = companion_usual(item_key, market)
	return val, days
end

-- auxForever (0.6): the usual price and how many past days of complete looks it rests on. The
-- Sniper counts only those: Fading Echo's usual of 79s came from two 0.4 days that only kept the
-- lowest asking price, while a complete look yesterday saw it at 1s (Tyler, build 5).
function M.value_and_complete_days(item_key, market)
	local val, _, complete = companion_usual(item_key, market)
	return val, complete
end

-- auxForever (0.5): the usual price and how many days ago aux last saw the item (0: today), or nil
function M.value_and_age(item_key, market)
	local val, _, _, age = companion_usual(item_key, market)
	if not val then
		return
	end
	return val, age
end

-- auxForever (0.5, build 3; 0.10.0.1): the price of the latest complete look at the item (its
-- market price, or its lowest when no complete look was had that day), how many calendar days ago
-- that was (2nd return, preserved for AuxForeverAPI), and the exact age in seconds when known (3rd
-- return, nil only for pre-0.10.0.1 local records not yet re-scanned). Tooltips and the recipe cost
-- show this; the multi-day usual price (value) stays for finding deals.
function M.latest(item_key, market)
	local row, meta = companion_entry(item_key, market)
	local store = store_for(market)
	local local_entry = store and store.data[item_key] and cached(item_key, market) or nil
	if not row then
		if not local_entry or not local_entry.latest then
			return
		end
		local age_sec = local_entry.seen_at and max(0, time() - local_entry.seen_at) or nil
		return local_entry.latest, local_entry.age, age_sec
	end
	local now = time()
	local comp_age = max(0, today() - meta.day)
	local comp_age_sec = max(0, now - meta.updated)
	if local_entry and local_entry.latest then
		local scanned_at = local_entry.seen_at
		-- Any in-game scan newer than the companion snapshot wins immediately (even across /reload).
		if scanned_at and scanned_at > meta.updated then
			return local_entry.latest, local_entry.age, max(0, now - scanned_at)
		end
		-- A pre-0.10.0.1 local scan (without seen_at) from a newer calendar day than a stale companion file also wins.
		if not scanned_at and local_entry.age and local_entry.age < comp_age then
			return local_entry.latest, local_entry.age, nil
		end
	end
	return row[1], comp_age, comp_age_sec
end

-- (0.8.2 build 4: the "usually" line under Value and its 30% rule are gone; the tooltip shows the
-- usual price as a percent on the Value line)

-- "today", "1 day ago", "9 days ago" (kept for /aux price; accepts optional age_seconds since 0.10.0.1)
function M.age_text(age, age_seconds)
	if type(age_seconds) == 'number' then
		local short = short_age_text(age, age_seconds)
		return short and (short .. ' ago') or nil
	end
	if not age then
		return
	elseif age <= 0 then
		return 'today'
	elseif age == 1 then
		return '1 day ago'
	end
	return age .. ' days ago'
end

-- 0.9 / 0.10.0.1 (Tyler): compact tooltip age: "<1m", "42m", "5h", "1d", "14d 3h", "30d", ">30d".
-- Falls back to day-only ("today", "1d", ..., "30d", ">30d") when age_seconds is nil (pre-0.10.0.1 records).
function M.short_age_text(age, age_seconds)
	if type(age_seconds) == 'number' then
		local sec = max(0, floor(age_seconds))
		if sec < 60 then
			return '<1m'
		elseif sec < 3600 then
			return floor(sec / 60) .. 'm'
		elseif sec < 86400 then
			return floor(sec / 3600) .. 'h'
		end
		local total_hours = floor(sec / 3600)
		if total_hours > AGE_MAX_DAYS * 24 then
			return '>' .. AGE_MAX_DAYS .. 'd'
		end
		local days = floor(total_hours / 24)
		local hours = total_hours - days * 24
		if hours > 0 then
			return days .. 'd ' .. hours .. 'h'
		end
		return days .. 'd'
	end
	if not age then
		return
	elseif age <= 0 then
		return 'today'
	elseif age > AGE_MAX_DAYS then
		return '>' .. AGE_MAX_DAYS .. 'd'
	end
	return age .. 'd'
end

-- 0.10.0.1 (Tyler, 2026-12-02): freshness color for scan ages using the 5-tier palette from color.lua
-- (<3h blue, 3-9h green, 9-24h yellow, 24-48h orange, >=48h red). Legacy records without age_seconds:
-- today -> yellow, 1d -> orange, >=2d -> red.
function M.age_color(age, age_seconds)
	if type(age_seconds) == 'number' then
		local sec = max(0, age_seconds)
		if sec < AGE_BLUE_HOURS * 3600 then
			return aux.color.blue
		elseif sec < AGE_GREEN_HOURS * 3600 then
			return aux.color.green
		elseif sec < AGE_YELLOW_HOURS * 3600 then
			return aux.color.yellow
		elseif sec < AGE_ORANGE_HOURS * 3600 then
			return aux.color.orange
		end
		return aux.color.red
	end
	if not age or age <= 0 then
		return aux.color.yellow
	elseif age == 1 then
		return aux.color.orange
	end
	return aux.color.red
end

function M.market_value(item_key, market)
	local store = store_for(market)
	local local_low = store and store.data[item_key] and read_record(item_key, market).low or nil
	local row, meta = companion_entry(item_key, market)
	if row and meta.day == today() and type(row[2]) == 'number' and row[2] > 0 then
		if local_low and local_low > 0 then
			return min(local_low, row[2])
		end
		return row[2]
	end
	return local_low
end

-- today's market price and the units it was worked out from, if a complete view was seen today
function M.today_market(item_key, market)
	local store = store_for(market)
	local local_rec = store and store.data[item_key] and read_record(item_key, market) or nil
	local row, meta = companion_entry(item_key, market)
	if local_rec and local_rec.market then
		local scanned_at = valid_timestamp(local_rec.seen)
		if not row or (scanned_at and scanned_at > meta.updated) then
			return local_rec.market, local_rec.units
		end
	end
	if row and meta.day == today() then
		return row[1], (type(row[4]) == 'number' and row[4] >= 0) and row[4] or 0
	end
	if local_rec then
		return local_rec.market, local_rec.units
	end
end

function weighted_median(list)
	sort(list, function(a,b) return a.value < b.value end)
	local weight = 0
	for _, v in ipairs(list) do
		weight = weight + v.weight
		if weight >= .5 - 1e-9 then
			return v.value
		end
	end
	return list[#list] and list[#list].value
end

-- auxForever (0.5): the Full scan's auctions arrive in no item order. A collector gathers unit
-- prices and counts per item in flat number arrays while the scan runs; finish records each item
-- once (yielding every few hundred items) and drops everything.
function M.new_collector(market)
	return { items = {}, count = 0, partial = {}, market = market or aux.market }
end

function M.collect(collector, record)
	local key = record.price_key or record.item_key
	if (record.buyout_price or 0) <= 0 or not key then
		return
	end
	collect_price(collector, key, ceil(record.buyout_price / max(1, record.count or 1)), record_units(record))
end

-- the same from plain numbers: a unit price and how many units are listed at it
function M.collect_price(collector, key, unit_price, units)
	local flat = collector.items[key]
	if not flat then
		flat = {}
		collector.items[key] = flat
		collector.count = collector.count + 1
	end
	tinsert(flat, unit_price)
	tinsert(flat, units)
end

-- each(key, flat) sees prices before writing. on_result(key, outcome) observes the result.
-- This loop may yield to the game between items.
function M.finish_collector(collector, each, on_result)
	local done = 0
	for key, flat in pairs(collector.items) do
		local outcome = 'partial'
		if not collector.partial[tonumber(strmatch(key, '^%d+'))] then
			if each then
				each(key, flat)
			end
			outcome = record_view(key, flat, collector.market) and 'saved' or 'no_price'
		end
		if on_result then on_result(key, outcome) end
		done = done + 1
		-- by the clock (0.8.2.1, R-07): 200 items a frame made single long frames at the end of a
		-- Full scan
		aux.coro_slice(done, 200)
	end
	collector.items, collector.count, collector.partial = {}, 0, {}
end

-- auxForever (0.5): /aux price <item>. What aux keeps for an item, in plain words, so a price that
-- looks wrong can be checked against what was recorded (Tyler, build 1). money_text formats copper.
function M.report(item_key, money_text)
	local store = store_for()
	local comp_row, comp_info = companion_entry(item_key)
	local has_local = store and store.data[item_key] ~= nil
	if not has_local and not comp_row then
		return {'No price history for this item yet.'}
	end
	local lines = {}
	local lat, lat_age, lat_age_sec = latest(item_key)
	local val, days = value_and_complete_days(item_key)
	tinsert(lines, format('Value in tooltips (latest look, seen %s): %s', age_text(lat_age, lat_age_sec) or '?', lat and money_text(lat) or '?'))
	if comp_row and comp_info then
		local comp_age = companion_age_text(max(0, time() - comp_info.updated))
		local listed = (type(comp_row[4]) == 'number' and comp_row[4] >= 0) and comp_row[4] or 0
		local lowest = (type(comp_row[2]) == 'number' and comp_row[2] > 0) and comp_row[2] or comp_row[1]
		local usual = (type(comp_row[3]) == 'number' and comp_row[3] > 0) and comp_row[3] or comp_row[1]
		local days_n = max(1, type(comp_row[5]) == 'number' and floor(comp_row[5]) or 1)
		tinsert(lines, format('Companion App (%s/%s, updated %s): market %s (%d listed), lowest %s, usual %s (%d %s)',
			comp_info.region, comp_info.market, comp_age,
			money_text(comp_row[1]), listed,
			money_text(lowest),
			money_text(usual),
			days_n, days_n == 1 and 'day' or 'days'))
	end
	if has_local then
		local record = read_record(item_key)
		tinsert(lines, format('Usual price, for finding deals: %s, from %d past %s', val and money_text(val) or '?', #record.points, #record.points == 1 and 'day' or 'days'))
		if record.points[1] == nil and not comp_row then
			tinsert(lines, 'With no past days yet, the usual price is today\'s price. Today counts from tomorrow on.')
		elseif not comp_row then
			tinsert(lines, 'Today is not part of the usual price until the day ends.')
		end
		tinsert(lines, format('Today: lowest %s; market %s', record.low and money_text(record.low) or '?', record.market and (money_text(record.market) .. format(' (of %d listed)', record.units or 0)) or '? (no complete look today)'))
		local parts = {}
		for _, point in ipairs(record.points) do
			tinsert(parts, format('%s %s', age_text(today() - point.day), money_text(point.value)) .. (point.units and format(' (%d listed)', point.units) or ' (lowest, 0.4)'))
		end
		if #parts > 0 then
			tinsert(lines, 'Past days: ' .. table.concat(parts, ', '))
		end
	else
		tinsert(lines, format('Usual price, for finding deals: %s, from %d %s (Companion App)', val and money_text(val) or '?', days, days == 1 and 'day' or 'days'))
	end
	return lines
end

-- auxForever: /aux memory detail
function M.memory_counts()
	local cached_n, today_n = 0, 0
	for _, store in pairs(stores) do
		for _ in pairs(store.values) do cached_n = cached_n + 1 end
		for _ in pairs(store.minimums) do today_n = today_n + 1 end
	end
	return cached_n, today_n
end
