select(2, ...) 'aux'

local post = require 'aux.tabs.post'
local gui = require 'aux.gui'
local scan = require 'aux.core.scan'

function M.print(...)
	DEFAULT_CHAT_FRAME:AddMessage(LIGHTYELLOW_FONT_COLOR_CODE .. '<auxForever> ' .. join(map({...}, tostring), ' '))
end

-- The share of a sale the auction house keeps, in one place for every tab (0.8.2.1, outside review
-- R-20; it was written in three files). 5% is Outside in docs/forever-auction-house.md (section 4):
-- guides say so, and it has not been checked against a sale's mail yet (experiment E1).
M.AUCTION_CUT = .05
M.market = 'faction'

function M.faction_label()
    local faction, label = UnitFactionGroup('player')
    return label or faction or 'Faction'
end

function M.market_data(house)
    return (house or market) == 'blackwater' and faction_data.blackwater or faction_data
end

local event_frame = CreateFrame'Frame'
for _, event in pairs{'ADDON_LOADED', 'PLAYER_LOGIN', 'AUCTION_HOUSE_SHOW', 'AUCTION_HOUSE_CLOSED'} do
	event_frame:RegisterEvent(event)
end

local aux_events = {}
M.event = setmetatable({}, {__metatable=false, __newindex=function(_, k, v) aux_events[k](v) end})

do
	local handlers, handlers2, handlers3 = {}, {}, {}
	function aux_events.AUX_LOADED(f)
		tinsert(handlers, f)
	end
	function aux_events.PLAYER_LOGIN(f)
		tinsert(handlers2, f)
    end
    function aux_events.AUCTION_HOUSE_LOADED(f)
        tinsert(handlers3, f)
    end
	event_frame:SetScript('OnEvent', function(_, event, arg1, ...)
		if event == 'ADDON_LOADED' then
            if arg1 == 'auxForever' then
                for _, f in ipairs(handlers) do f(arg1, ...) end
            elseif arg1 == 'Blizzard_AuctionHouseUI' then
                for _, f in ipairs(handlers3) do f(arg1, ...) end
            end
		elseif event == 'PLAYER_LOGIN' then
			for _, f in ipairs(handlers2) do f(arg1, ...) end
            sort_item_names(account_data.auctionable_items)
            print('loaded. aux by shirsig, re-imagined by a fan. /aux for help')
            print(full_scan_reminder(faction_data.last_full_scan, time()))
		else
			_M[event](arg1, ...)
		end
	end)
end

-- The item names for autocompletion, shortest first. 0.8.2.1 (outside review, R-13): the whole list
-- (tens of thousands of names) was sorted at every login and /reload; it is sorted only when a name
-- was added since (they are added at the end), which one pass over the list tells.
local function name_before(a, b)
    return strlen(a) < strlen(b) or (strlen(a) == strlen(b) and a < b)
end

function M.sort_item_names(names)
    for i = 2, #names do
        if name_before(names[i], names[i - 1]) then
            sort(names, name_before)
            return true
        end
    end
    return false
end

-- auxForever (0.5): the second line at login and after /reload. Tooltip prices and recipe costs come
-- from scans, and a Full scan records every price at once, so it says when the last one was and
-- asks for one (Tyler, 2026-10-07: players should get the value out of auxForever).
-- When auxForever Companion App data is installed and enabled, replace the Full scan nag cleanly.
function M.full_scan_reminder(last, now)
    local history = require 'aux.core.history'
    local comp = history and history.companion_status and history.companion_status(now)
    if comp and comp.enabled then
        local age = history.companion_age_text(comp.age_seconds)
        local tail = comp.age_seconds > 86400 and ' Run auxForever Companion or Full scan to refresh.' or ''
        return format('Companion prices loaded (%s/%s, %d items, updated %s).%s', comp.region, comp.market, comp.count, age, tail)
    end
    local mm = (not account_data or account_data.companion_prices ~= false) and history and history.companion_mismatch and history.companion_mismatch()
    if mm then
        return format('Companion prices installed for %s (%s), not %s. Pick your Region/Auction House in auxForever Companion.', mm.data_region, mm.available, mm.expected)
    end
    local scan = color.accent.background('Full scan')
    if not last or last <= 0 then
        return 'Tip: at the auction house, click ' .. scan .. ' (top right of aux). It records every price, so your tooltips and recipe costs are right anywhere in the world.'
    end
    local hours = floor(max(0, now - last) / 3600)
    local age
    if hours < 1 then
        age = 'less than an hour ago'
    elseif hours < 24 then
        age = hours .. (hours == 1 and ' hour ago' or ' hours ago')
    else
        local days = floor(hours / 24)
        age = days .. (days == 1 and ' day ago' or ' days ago')
    end
    return 'Last ' .. scan .. ': ' .. age .. '. Run one on each visit to the auction house to keep your tooltip prices current.'
end

-- one character's saved settings with the defaults filled in. 0.8.2 (FB-035): the tooltip lines are
-- filled in one by one, so a line added later (Usually) starts on for a character that already had
-- tooltip settings (assign only fills what is missing at its own level)
TOOLTIP_DEFAULTS = {
    value = true,
    usually = true,
    crate = true, -- 0.8.2.1 build 7 (FB-041): the Waylaid Crate lines, now with a switch
    -- 0.9 (FB-058, jebbush; Tyler): full stack by default, hold Shift for 1 item
    stack = true,
    merchant_sell = true,
    merchant_buy = false,
    daily = false,
    disenchant_value = false,
    disenchant_distribution = false,
    -- 0.9.1 (FB-023, Kortan; Tyler 2026-11-22): per-character alt inventory lines, opt-in and off by default
    inventory = false,
    money_icons = false,
}
function M.character_settings(saved)
    assign(saved, {bid_auction_ids = {}, tooltip = {}})
    assign(saved.tooltip, TOOLTIP_DEFAULTS)
    return saved
end

do
    local REGION_NAMES = {'US', 'KR', 'EU', 'TW', 'CN'}
    local CANONICAL_RULESETS = {
        Normal = true,
        PvP = true,
        RP = true,
        RPPvP = true,
        Hardcore = true,
        ['Hardcore PvP'] = true,
        ['Hardcore RP'] = true,
        ['Hardcore RPPvP'] = true,
    }
    local HISTORY_MAX_POINTS = 14

    local function trim(s)
        return type(s) == 'string' and strmatch(s, '^%s*(.-)%s*$') or ''
    end

    -- 0.9.1 (FB-065, E12 Seen 2026-11-25): Forever returns (first, surname) from UnitName('player')
    -- joined by Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR.
    function M.player_name()
        local first, surname = UnitName('player')
        first = trim(first)
        if first == '' then
            return '', ''
        end
        local last = trim(surname)
        if last ~= '' then
            local sep = Constants and Constants.CharacterNameSeparatorConsts and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or ' '
            return first .. sep .. last, first
        end
        return first, first
    end

    local function region_name()
        local r = GetCurrentRegionName and trim(GetCurrentRegionName())
        if r and r ~= '' then
            return strupper(r)
        end
        local portal = C_CVar and C_CVar.GetCVar and C_CVar.GetCVar('Portal')
        if type(portal) == 'string' then
            portal = strmatch(portal, '^%s*([^:%s]+)')
            if portal and portal ~= '' then
                return strupper(portal)
            end
        end
        local id = GetCurrentRegion and GetCurrentRegion()
        if type(id) == 'number' and REGION_NAMES[id] then
            return REGION_NAMES[id]
        end
    end

    local function ruleset_name()
        if not (C_GameRules and C_GameRules.IsGameRuleActive and Enum and Enum.GameRule) then
            return nil
        end
        local gr = Enum.GameRule
        local hc = gr.HardcoreRuleset and C_GameRules.IsGameRuleActive(gr.HardcoreRuleset)
        local pvp = gr.PvPRuleset and C_GameRules.IsGameRuleActive(gr.PvPRuleset)
        local rp = gr.RPRuleset and C_GameRules.IsGameRuleActive(gr.RPRuleset)
        local base = rp and pvp and 'RPPvP' or rp and 'RP' or pvp and 'PvP' or 'Normal'
        if hc then
            return base == 'Normal' and 'Hardcore' or ('Hardcore ' .. base)
        end
        return base
    end

    function M.realm_key()
        local region = region_name()
        local ruleset = ruleset_name()
        if region and ruleset then
            return region .. '-' .. ruleset
        end
        local raw = GetRealmName and trim(GetRealmName())
        if raw and raw ~= '' then
            return raw
        end
        return (region or 'UNKNOWN') .. '-' .. (ruleset or 'Normal')
    end

    local function is_canonical_realm(key)
        if type(key) ~= 'string' then return false end
        local reg, rs = strmatch(key, '^([A-Z]+)%-(.+)$')
        return reg ~= nil and CANONICAL_RULESETS[rs] == true
    end

    local function legacy_realm_matches(old_realm, target_realm)
        if type(old_realm) ~= 'string' or old_realm == target_realm or is_canonical_realm(old_realm) then
            return false
        end
        local target_region, target_ruleset = strmatch(target_realm, '^([A-Z]+)%-(.+)$')
        if not target_region or not target_ruleset then
            return false
        end
        if trim(old_realm) == '' then
            return true
        end
        local padded = ' ' .. gsub(strlower(old_realm), '[^%a%d]+', ' ') .. ' '
        for _, code in ipairs{'us', 'eu', 'kr', 'tw', 'cn'} do
            if strfind(padded, ' ' .. code .. ' ', 1, true) or strmatch(padded, ' ' .. code .. '%d+ ') then
                if strupper(code) ~= target_region then
                    return false
                end
                break
            end
        end
        local inferred
        if strfind(padded, ' hardcore ', 1, true) or strfind(padded, ' hc ', 1, true) then
            inferred = 'Hardcore'
        elseif strfind(padded, ' rppvp ', 1, true) or strfind(padded, ' rp pvp ', 1, true) then
            inferred = 'RPPvP'
        elseif strfind(padded, ' pvp ', 1, true) then
            inferred = 'PvP'
        elseif strfind(padded, ' pve ', 1, true) or strfind(padded, ' normal ', 1, true) then
            inferred = 'Normal'
        elseif strfind(padded, ' rp ', 1, true) then
            inferred = 'RP'
        end
        if inferred then
            if inferred == 'Hardcore' then
                return strfind(target_ruleset, '^Hardcore') ~= nil
            end
            return inferred == target_ruleset
        end
        return true
    end

    local function parse_v3_history(str)
        if type(str) ~= 'string' then return nil end
        local d, low, mkt, u, pts, seen = strmatch(str, '^([^#]*)#([^#]*)#([^#]*)#([^#]*)#([^#]*)#?(.*)$')
        local day = tonumber(d)
        if not day or day > 1e7 then return nil end
        local points = {}
        for part in string.gmatch(pts, '[^;]+') do
            local pd, pv, pu = strmatch(part, '^([^@]+)@([^@]+)@?([^@]*)$')
            pd, pv = tonumber(pd), tonumber(pv)
            if pd and pv then
                points[pd] = {value = pv, units = tonumber(pu)}
            end
        end
        return {
            day = day,
            low = tonumber(low),
            market = tonumber(mkt),
            units = tonumber(u),
            points = points,
            seen = tonumber(seen),
        }
    end

    local function merge_history_line(a, b)
        local pa, pb = parse_v3_history(a), parse_v3_history(b)
        if not pa then return pb and b or a end
        if not pb then return a end
        local head, tail = pa, pb
        if pb.day > pa.day then
            head, tail = pb, pa
        end
        if head.day == tail.day then
            if tail.low and (not head.low or tail.low < head.low) then
                head.low = tail.low
            end
            if tail.market and (not head.market or (tail.units or 0) > (head.units or 0)) then
                head.market = tail.market
                head.units = tail.units
            end
        end
        local merged_seen
        if head.seen and tail.seen then
            merged_seen = max(head.seen, tail.seen)
        else
            merged_seen = head.seen or tail.seen
        end
        local merged_pts = {}
        for d, p in pairs(tail.points) do
            merged_pts[d] = p
        end
        if tail.day < head.day then
            local tv = tail.market or tail.low
            if tv and not merged_pts[tail.day] then
                merged_pts[tail.day] = {value = tv, units = tail.market and tail.units or nil}
            end
        end
        for d, p in pairs(head.points) do
            merged_pts[d] = p
        end
        local days = {}
        for d in pairs(merged_pts) do
            if d < head.day then
                tinsert(days, d)
            end
        end
        sort(days, function(x, y) return x > y end)
        local out = {}
        for i = 1, min(#days, HISTORY_MAX_POINTS) do
            local d = days[i]
            local p = merged_pts[d]
            -- Use %.0f instead of %d: WoW's Windows Lua 5.1 throws integer overflow on %d above 2^31-1 (~214,748g).
            tinsert(out, format('%.0f@%.0f@%s', d, p.value, p.units and format('%.0f', p.units) or ''))
        end
        if merged_seen then
            return format('%.0f#%s#%s#%s#%s#%.0f',
                head.day,
                head.low and format('%.0f', head.low) or '',
                head.market and format('%.0f', head.market) or '',
                head.units and format('%.0f', head.units) or '',
                table.concat(out, ';'),
                merged_seen
            )
        end
        return format('%.0f#%s#%s#%s#%s',
            head.day,
            head.low and format('%.0f', head.low) or '',
            head.market and format('%.0f', head.market) or '',
            head.units and format('%.0f', head.units) or '',
            table.concat(out, ';')
        )
    end

    local function append_unique_searches(dest, src, cap)
        if type(src) ~= 'table' then return end
        local seen = {}
        for _, entry in ipairs(dest) do
            if type(entry) == 'table' and entry.prettified then
                seen[entry.prettified] = true
            end
        end
        for _, entry in ipairs(src) do
            if type(entry) == 'table' and entry.prettified and not seen[entry.prettified] then
                seen[entry.prettified] = true
                tinsert(dest, entry)
                if cap and #dest >= cap then
                    break
                end
            end
        end
    end

    -- One-time safe migration from prior Forever subrealm and blank-realm keys into Region-Ruleset.
    -- Merges daily history points across subrealms so Sniper keeps full history, never mixes
    -- canonical keys of different rulesets, and drops consumed legacy keys so SavedVariables stays slim.
    function M.migrate_saved_data(saved, target_realm, faction, full_name, first_name)
        if type(saved) ~= 'table' or not is_canonical_realm(target_realm) then
            return false
        end
        local migrated = false

        -- 1. Realm table: characters, recent_searches, favorite_searches
        if type(saved.realm) == 'table' then
            local old_realms = {}
            for key in pairs(saved.realm) do
                if legacy_realm_matches(key, target_realm) then
                    tinsert(old_realms, key)
                end
            end
            if #old_realms > 0 then
                sort(old_realms)
                saved.realm[target_realm] = saved.realm[target_realm] or {}
                local dest = assign(saved.realm[target_realm], {
                    characters = {},
                    recent_searches = {},
                    favorite_searches = {},
                })
                for _, old_key in ipairs(old_realms) do
                    local old = saved.realm[old_key]
                    if type(old) == 'table' then
                        if type(old.characters) == 'table' then
                            for name, stamp in pairs(old.characters) do
                                if type(stamp) == 'number' and (not dest.characters[name] or stamp > dest.characters[name]) then
                                    dest.characters[name] = stamp
                                end
                            end
                        end
                        append_unique_searches(dest.favorite_searches, old.favorite_searches)
                        append_unique_searches(dest.recent_searches, old.recent_searches, 50)
                    end
                    saved.realm[old_key] = nil
                    migrated = true
                end
            end
        end

        -- 2. Faction table: history, post, inventory
        if type(saved.faction) == 'table' and faction and faction ~= '' then
            local suffix = '|' .. faction
            local old_factions = {}
            for key in pairs(saved.faction) do
                local old_realm, old_faction = strmatch(key, '^(.-)|([^|]+)$')
                if old_faction == faction and legacy_realm_matches(old_realm, target_realm) then
                    tinsert(old_factions, key)
                end
            end
            local dest_key = target_realm .. suffix
            if #old_factions > 0 then
                sort(old_factions)
                saved.faction[dest_key] = saved.faction[dest_key] or {}
                local dest = assign(saved.faction[dest_key], {
                    history = {},
                    post = {},
                    inventory = {chars = {}, account_bank = {}},
                })
                if dest.history_version == 2 then
                    dest.history_version = 3
                elseif dest.history_version ~= 3 then
                    dest.history = {}
                    dest.history_version = 3
                end
                dest.inventory.chars = dest.inventory.chars or {}
                dest.inventory.account_bank = dest.inventory.account_bank or {}
                for _, old_key in ipairs(old_factions) do
                    local old = saved.faction[old_key]
                    if type(old) == 'table' then
                        if (old.history_version == 2 or old.history_version == 3) and type(old.history) == 'table' then
                            for item_key, line in pairs(old.history) do
                                if type(line) == 'string' then
                                    if dest.history[item_key] then
                                        dest.history[item_key] = merge_history_line(dest.history[item_key], line)
                                    else
                                        dest.history[item_key] = line
                                    end
                                end
                            end
                        end
                        if type(old.post) == 'table' then
                            for item_key, val in pairs(old.post) do
                                if dest.post[item_key] == nil then
                                    dest.post[item_key] = val
                                end
                            end
                        end
                        if type(old.inventory) == 'table' then
                            if type(old.inventory.chars) == 'table' then
                                for cname, entry in pairs(old.inventory.chars) do
                                    if dest.inventory.chars[cname] == nil then
                                        dest.inventory.chars[cname] = entry
                                    end
                                end
                            end
                            if type(old.inventory.account_bank) == 'table' then
                                for item_id, count in pairs(old.inventory.account_bank) do
                                    if dest.inventory.account_bank[item_id] == nil then
                                        dest.inventory.account_bank[item_id] = count
                                    end
                                end
                            end
                        end
                        if type(old.price_keys_since) == 'number' then
                            dest.price_keys_since = dest.price_keys_since and min(dest.price_keys_since, old.price_keys_since) or old.price_keys_since
                        end
                    end
                    saved.faction[old_key] = nil
                    migrated = true
                end
            end
            -- Upgrade first-name-only inventory entry to full Forever surname when present
            local dest = saved.faction[dest_key]
            if type(dest) == 'table' and type(dest.inventory) == 'table' and type(dest.inventory.chars) == 'table'
                    and first_name and full_name and first_name ~= '' and first_name ~= full_name then
                if dest.inventory.chars[first_name] and not dest.inventory.chars[full_name] then
                    dest.inventory.chars[full_name] = dest.inventory.chars[first_name]
                    dest.inventory.chars[first_name] = nil
                    migrated = true
                end
            end
        end

        -- 3. Character table: tooltip settings and active bid auction IDs
        if type(saved.character) == 'table' and full_name and full_name ~= '' then
            local dest_key = target_realm .. '|' .. full_name
            local old_chars = {}
            for key in pairs(saved.character) do
                if key ~= dest_key then
                    local old_realm, old_name = strmatch(key, '^(.-)|([^|]+)$')
                    local name_matches = old_name == full_name or (first_name and first_name ~= '' and old_name == first_name)
                    if name_matches and (legacy_realm_matches(old_realm, target_realm) or (old_realm == target_realm and old_name == first_name)) then
                        tinsert(old_chars, key)
                    end
                end
            end
            if #old_chars > 0 then
                -- Sort so non-empty legacy keys run first and blank-realm keys (newest post-Nov 20) win tooltip settings
                sort(old_chars, function(a, b)
                    local ab = strmatch(a, '^|') ~= nil
                    local bb = strmatch(b, '^|') ~= nil
                    if ab ~= bb then return not ab end
                    return a < b
                end)
                local dest_had_tooltip = type(saved.character[dest_key]) == 'table' and type(saved.character[dest_key].tooltip) == 'table'
                saved.character[dest_key] = saved.character[dest_key] or {}
                local dest = saved.character[dest_key]
                dest.bid_auction_ids = dest.bid_auction_ids or {}
                local seen_bids = {}
                for _, id in ipairs(dest.bid_auction_ids) do seen_bids[id] = true end
                for _, old_key in ipairs(old_chars) do
                    local old = saved.character[old_key]
                    if type(old) == 'table' then
                        if not dest_had_tooltip and type(old.tooltip) == 'table' then
                            dest.tooltip = dest.tooltip or {}
                            for k, v in pairs(old.tooltip) do
                                dest.tooltip[k] = v
                            end
                        end
                        if type(old.bid_auction_ids) == 'table' then
                            for _, id in ipairs(old.bid_auction_ids) do
                                if not seen_bids[id] then
                                    seen_bids[id] = true
                                    tinsert(dest.bid_auction_ids, id)
                                end
                            end
                            while #dest.bid_auction_ids > 200 do
                                tremove(dest.bid_auction_ids, 1)
                            end
                        end
                    end
                    saved.character[old_key] = nil
                    migrated = true
                end
            end
        end

        return migrated
    end
end

function event.AUX_LOADED()
    _G.aux = aux or {}
    assign(aux, {
        account = {},
        realm = {},
        faction = {},
        character = {},
    })
    M.account_data = assign(aux.account, {
        scale = 1,
        ignore_owner = true,
        action_shortcuts = false,
        post_full_scan = nil,
        post_bid = nil,
        post_duration = post.DURATION_8,
        post_undercut = false,
        -- auxForever (0.8.2.2, FB-049): a second click on Confirm before anything is bought
        buy_confirm = false,
        -- 0.9 build 4 (FB-066, user_ivpyccljovcjne72): Search buy bar starting quantity ('1' or 'stack')
        buy_default = '1',
        -- 0.9: Phase 1 switches (FB-061, FB-062, FB-032; Tyler 2026-11-21: right_click_post on by default)
        crafting_cost = true,
        right_click_post = true,
        auto_full_scan = false,
        -- Companion App integration: auto-uses auxForever_AppData hourly prices when installed
        companion_prices = true,
        -- 0.9.1 (FB-023, Kortan; Tyler 2026-11-22): opt-in cross-character inventory tracking (starts off)
        alt_inventory = false,
        shopping_count_alts = false,
        full_search = false,
        sniper_percent = 60,
        sniper_profit = 500,
        sniper_sound = true,
        -- 0.9 build 4 (FB-055, khorrs; Tyler): narrower Sniper scope and minimum quality
        sniper_scope = {kind = 'all'},
        sniper_quality = 1,
        sniper_ignored = {},
        replicate_time = 0,
        window = {},
        background_opacity = 1,
        -- auxForever (0.6): the look, 'new' (webster's UI Kit) or 'classic' (the 0.5 look),
        -- chosen in Settings and applied at the next login or /reload
        theme = 'new',
        items = {},
        item_ids = {},
        unused_item_ids = {},
        auctionable_items = {},
        merchant_buy = {},
    })
    -- 0.9.1 (FB-065, marcus4555; E12 Seen 2026-11-25): Forever shares one auction house across all
    -- backend subrealms in a region + ruleset, GetRealmName() returns "" since build 1.60.1.71037,
    -- and UnitName('player') returns first, surname separated by CHARACTERNAME_SURNAME_SEPARATOR.
    local realm = realm_key()
    local full_name, first_name = player_name()
    local faction = UnitFactionGroup('player') or ''
    migrate_saved_data(aux, realm, faction, full_name, first_name)

    do
        local key = format('%s|%s', realm, full_name)
        aux.character[key] = aux.character[key] or {}
        M.character_data = character_settings(aux.character[key])
    end
    do
        aux.realm[realm] = aux.realm[realm] or {}
        M.realm_data = assign(aux.realm[realm], {
            characters = {},
            recent_searches = {},
            favorite_searches = {},
        })
    end
    do
        local key = format('%s|%s', realm, faction)
        aux.faction[key] = aux.faction[key] or {}
        M.faction_data = assign(aux.faction[key], {
            history = {},
            post = {},
            blackwater = {history = {}, post = {}},
            last_full_scan = 0,
            auctioneers = {},
            inventory = {chars = {}, account_bank = {}},
        })
        -- Forever: the first test version recorded item prices divided by the number of auctions
        -- in a search row, which made recorded values far too low. Start the price history over.
        -- auxForever (0.5): version 3 adds market prices and day numbers. A version 2 line (0.4) is
        -- converted when it is first read (core/history.lua), keeping every daily low.
        if faction_data.history_version == 2 then
            faction_data.history_version = 3
        elseif faction_data.history_version ~= 3 then
            faction_data.history = {}
            faction_data.history_version = 3
        end
    end
    -- every file has built its widgets by now; paint them in the chosen look (gui.settle_theme)
    account_data.theme = gui.settle_theme(account_data.theme)
end

tab_info = {}
function M.tab(name)
	local tab = { name = name }
	local tab_event = {
		OPEN = function(f) tab.OPEN = f end,
		CLOSE = function(f) tab.CLOSE = f end,
		USE_ITEM = function(f) tab.USE_ITEM = f end,
		CLICK_LINK = function(f) tab.CLICK_LINK = f end,
	}
	tinsert(tab_info, tab)
	return setmetatable({}, {__metatable=false, __newindex=function(_, k, v) tab_event[k](v) end})
end

function M.tab_index_by_name(name)
	for i, tab in ipairs(tab_info) do
		if tab.name == name then
			return i
		end
	end
end

-- 0.9 (FB-057): shared by both /aux clear ... and the Options > AddOns > auxForever panel
function M.clear_item_cache()
	account_data.items = {}
	account_data.item_ids = {}
	account_data.unused_item_ids = {}
	account_data.auctionable_items = {}
	print('Item cache cleared.')
end

function M.clear_post_data()
	-- emptied in place (outside review R-06): tabs/post keeps this same table reference
	wipe(faction_data.post)
	wipe(faction_data.blackwater.post)
	print('Post data cleared.')
end

function M.clear_inventory_data()
	require('aux.core.inventory').clear()
	print('Saved alt inventory cleared.')
end

do
	local index
	function M.get_tab() return tab_info[index] end
	function on_tab_click(i)
		do (index and get_tab().CLOSE or pass)() end
		index = i
		do (index and get_tab().OPEN or pass)() end
	end
end

M.orig = setmetatable({[_G]={}}, {__index=function(self, key) return self[_G][key] end})
function M.hook(...)
	local name, object, handler
	if select('#', ...) == 3 then
		name, object, handler = ...
	else
		object, name, handler = _G, ...
	end
	handler = handler or getfenv(3)[name]
	orig[object] = orig[object] or {}
	orig[object][name], object[name] = object[name], handler
	return hook
end

do
	local locked

	function M.bid_in_progress()
        return locked
    end

	-- Forever: bids and buyouts go through C_AuctionHouse.PlaceBid with the auction's ID.
	-- Must be called from a click handler (hardware event).
	function M.place_bid(auction_id, amount, on_success, on_failure)
		if locked or not auction_id then
            return
        end
		if GetMoney() < amount then
			UIErrorsFrame:AddExternalErrorMessage(ERR_NOT_ENOUGH_MONEY)
			return
		end
		locked = true
		local result
		local purchased = false
		local listeners = {
			event_listener('AUCTION_HOUSE_PURCHASE_COMPLETED', function(id)
				if id == auction_id then
					result = true
					purchased = true
				end
			end),
			event_listener('BID_ADDED', function()
				result = true
			end),
			event_listener('CHAT_MSG_SYSTEM', function(message)
				if message == ERR_AUCTION_BID_PLACED then result = true end
			end),
			event_listener('AUCTION_HOUSE_SHOW_ERROR', function(error)
				result = result or error
			end),
			event_listener('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', function()
				result = result or 'throttled'
			end),
			event_listener('AUCTION_HOUSE_CLOSED', function()
				result = result or 'closed'
			end),
		}
		-- 0.9: register listeners and lock before calling PlaceBid so synchronous errors or
		-- completions are captured instead of hanging 5s for a timeout.
		C_AuctionHouse.PlaceBid(auction_id, amount)
		local function finish()
			for _, listener_id in ipairs(listeners) do
				kill_listener(listener_id)
			end
			locked = false
			-- no answer in 5 seconds: on a slow server the purchase may still go through later, so
			-- the player is told so instead of nothing (found with the slow test auction house)
			if result == nil then
				result = 'timeout'
				print('No answer from the auction house yet. The purchase may still go through: check your mail before buying again.')
			end
			if result == true then
				-- 0.9: only real bids belong in bid_auction_ids; gear buyouts end immediately and
				-- used to push active bids out of the 200-entry list.
				if not purchased then
					tinsert(character_data.bid_auction_ids, auction_id)
					while #character_data.bid_auction_ids > 200 do
						tremove(character_data.bid_auction_ids, 1)
					end
				end
				do (on_success or pass)() end
			else
				do (on_failure or pass)(result) end
			end
		end
		if result ~= nil then
			finish()
			return
		end
		coro_thread(function()
			local t0 = GetTime()
			while result == nil and GetTime() - t0 < 5 do
				coro_wait()
			end
			finish()
		end)
	end
end

-- Forever: Blizzard's AuctionHouseFrame must stay "shown" while the auction house is open,
-- because hiding it closes the auction house.
-- 0.9.1 (FB-073, user_dukecs8kvla8mj40 & marstech1): keep AuctionHouseFrame at full scale and
-- park it off-screen when hidden instead of shrinking it to 1% scale. Shrinking to 1% made UI
-- skins (EllesmereUI), TSM tabs, and Blizzard widgets measure at 1% scale and stay warped when
-- shown. Re-parks via UpdateUIPanelPositions and SetPoint hooks (zero per-frame OnUpdate cost).
do
    local blizzard_visible = false
    local HIDDEN_SCALE = .01
    local PARK_X = -20000
    local saved_points
    local parking = false

    local function is_parked_point(x)
        return type(x) == 'number' and x <= -10000
    end

    local function save_blizzard_points()
        if not AuctionHouseFrame or not AuctionHouseFrame.GetPoint then return end
        local n = AuctionHouseFrame.GetNumPoints and AuctionHouseFrame:GetNumPoints()
        if type(n) ~= 'number' or n < 1 then
            local point, relative_to, relative_point, x, y = AuctionHouseFrame:GetPoint(1)
            if type(point) == 'string' and not is_parked_point(x) then
                saved_points = {{point, relative_to, relative_point, x, y}}
            end
            return
        end
        local pts = {}
        for i = 1, n do
            local point, relative_to, relative_point, x, y = AuctionHouseFrame:GetPoint(i)
            if type(point) == 'string' then
                if i == 1 and is_parked_point(x) then
                    return
                end
                tinsert(pts, {point, relative_to, relative_point, x, y})
            end
        end
        if #pts > 0 then
            saved_points = pts
        end
    end

    function M.park_blizzard_frame()
        if blizzard_visible or not AuctionHouseFrame or parking then
            return
        end
        if AuctionHouseFrame.IsProtected and AuctionHouseFrame:IsProtected() and InCombatLockdown() then
            return
        end
        save_blizzard_points()
        parking = true
        AuctionHouseFrame:SetClampedToScreen(false)
        AuctionHouseFrame:ClearAllPoints()
        AuctionHouseFrame:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', PARK_X, 0)
        AuctionHouseFrame:SetAlpha(0)
        AuctionHouseFrame:EnableMouse(false)
        parking = false
    end

    local function restore_blizzard_points()
        if not AuctionHouseFrame then return end
        parking = true
        if saved_points and #saved_points > 0 then
            AuctionHouseFrame:ClearAllPoints()
            for _, pt in ipairs(saved_points) do
                AuctionHouseFrame:SetPoint(pt[1], pt[2], pt[3], pt[4], pt[5])
            end
        else
            local _, _, _, x = AuctionHouseFrame:GetPoint(1)
            if is_parked_point(x) then
                if UpdateUIPanelPositions then
                    UpdateUIPanelPositions(AuctionHouseFrame)
                end
                local _, _, _, nx = AuctionHouseFrame:GetPoint(1)
                if is_parked_point(nx) then
                    AuctionHouseFrame:ClearAllPoints()
                    AuctionHouseFrame:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', 16, -116)
                end
            end
        end
        parking = false
    end

    -- Fallback for any anchor scaled far off screen vertically (from before 0.9.1 or an external layout).
    function M.fix_blizzard_frame_position()
        local point, relative_to, relative_point, x, y = AuctionHouseFrame:GetPoint(1)
        if type(point) == 'string' and type(y) == 'number' and abs(y) > max(2000, UIParent:GetHeight()) then
            parking = true
            AuctionHouseFrame:ClearAllPoints()
            AuctionHouseFrame:SetPoint(point, relative_to, relative_point, (x or 0) * HIDDEN_SCALE, y * HIDDEN_SCALE)
            parking = false
        end
    end

    -- Re-run OnShow on Blizzard's own tabs so they stay cleanly sized when revealed.
    function M.resize_blizzard_tabs()
        local auctions_frame = AuctionHouseFrame.AuctionsFrame
        for _, tabs in ipairs{AuctionHouseFrame.Tabs, type(auctions_frame) == 'table' and auctions_frame.Tabs} do
            for _, tab in ipairs(type(tabs) == 'table' and tabs or empty) do
                local on_show = tab.GetScript and tab:GetScript('OnShow')
                if on_show and tab:IsShown() then
                    on_show(tab)
                end
            end
        end
    end

    function M.blizzard_frame_shown()
        return blizzard_visible
    end

    -- 0.8.0.1 (FB-034, reported by Chawitsch): Blizzard's auction house window takes the left and
    -- center places of the game's window layout ("doublewide"), so a side window such as
    -- Professions goes to the right of it. While Blizzard's window is parked off-screen, the side
    -- window goes back to where it stands without the auction house: the left place, at the game's
    -- own offsets. aux only moves that window after the game placed it (a hook that runs after the
    -- game's code), never changes the game's layout tables, and skips protected windows in combat.
    -- 0.8.1 build 2 (Tyler's test): only a window standing exactly where the game's right place puts
    -- it is moved. A window the player placed themselves (with an addon that keeps windows where they
    -- were dragged) was pulled to the left, behind aux; it is now left where it is.
    local function number(v) return type(v) == 'number' and v or 0 end

    function M.settle_side_panel()
        if blizzard_visible or not AuctionHouseFrame or not GetUIPanel or GetUIPanel('doublewide') ~= AuctionHouseFrame then
            return
        end
        local side = GetUIPanel('right')
        if not side or (side.IsProtected and side:IsProtected() and InCombatLockdown()) then
            return
        end
        local point, relative_to, relative_point, x, y = side:GetPoint(1)
        if point ~= 'TOPLEFT' or type(x) ~= 'number' or not GetUIPanelLayoutAttribute or not GetUIPanelWidth then
            return
        end
        local scale = side:GetScale()
        local left = number(GetUIPanelLayoutAttribute('LEFT_OFFSET')) + number(side:GetAttribute('UIPanelLayout-xoffset'))
        local gap = number(AuctionHouseFrame:GetAttribute('UIPanelLayout-xoffset')) + number(GetUIPanelLayoutAttribute('PANEl_SPACING_X'))
        local widths = {number(GetUIPanelWidth(AuctionHouseFrame)), GetUIPanelWidthUnscaled and number(GetUIPanelWidthUnscaled(AuctionHouseFrame)) or nil}
        for _, width in ipairs(widths) do
            if abs(x * scale - (left + width + gap)) < 1.5 then
                side:SetPoint('TOPLEFT', relative_to, relative_point, left / scale, y)
                return
            end
        end
    end

    local layout_hooked
    function M.hook_panel_layout()
        if layout_hooked or not UpdateUIPanelPositions then return end
        layout_hooked = true
        hooksecurefunc('UpdateUIPanelPositions', function()
            settle_side_panel()
            if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
                park_blizzard_frame()
            end
        end)
    end

    function M.set_blizzard_frame_shown(shown)
        if not AuctionHouseFrame then return end
        blizzard_visible = shown
        if shown then
            restore_blizzard_points()
            fix_blizzard_frame_position()
            resize_blizzard_tabs()
            -- never off screen, whatever moved it
            AuctionHouseFrame:SetClampedToScreen(true)
            AuctionHouseFrame:SetAlpha(1)
            AuctionHouseFrame:EnableMouse(true)
            -- both windows sit in the same layer, and whichever was shown or clicked last is on top
            AuctionHouseFrame:Raise()
        else
            park_blizzard_frame()
            -- the game may have placed a side window to the right of AuctionHouseFrame
            settle_side_panel()
        end
        do (update_blizzard_button or pass)() end
    end

    -- hooked once, whoever loaded Blizzard's auction house first (another addon may load it
    -- before aux, and then its load event has already passed)
    local hooked
    function M.hook_blizzard_frame()
        if hooked or not AuctionHouseFrame then return end
        hooked = true
        AuctionHouseFrame:HookScript('OnShow', function(self)
            set_blizzard_frame_shown(false)
            -- aux handles posting confirmations itself; stop the hidden frame from popping its own dialog
            self:UnregisterEvent('AUCTION_HOUSE_POST_WARNING')
            self:UnregisterEvent('AUCTION_HOUSE_POST_ERROR')
        end)
        AuctionHouseFrame:HookScript('OnHide', function()
            blizzard_visible = false
            saved_points = nil
            do (update_blizzard_button or pass)() end
        end)
        if hooksecurefunc and AuctionHouseFrame.SetPoint then
            hooksecurefunc(AuctionHouseFrame, 'SetPoint', function()
                if not blizzard_visible and not parking and AuctionHouseFrame:IsShown() then
                    park_blizzard_frame()
                end
            end)
        end
    end

    function event.AUCTION_HOUSE_LOADED()
        hook_blizzard_frame()
        hook_panel_layout()
    end
end

-- Only the NPC being interacted with identifies this visit. A target can be unrelated.
-- Classic NPC IDs are Outside evidence. E2 checks them on Forever.
local booty_bay = {['9858'] = true, ['15677'] = true, ['15681'] = true}
function M.auctioneer_market()
    local guid = UnitGUID('npc')
    local id = type(guid) == 'string' and not (issecretvalue and issecretvalue(guid))
        and strmatch(guid, '^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-') or nil
    local saved = id and faction_data.auctioneers[id]
    if saved == 'faction' or saved == 'blackwater' then return saved, id end
    if booty_bay[id] then return 'blackwater', id end
    local group = UnitFactionGroup('npc')
    if not (issecretvalue and issecretvalue(group)) and (group == 'Alliance' or group == 'Horde')
        and group == UnitFactionGroup('player') then
        return 'faction', id
    end
    return nil, id
end

local visit, previous_market
local search = require 'aux.tabs.search'
local function reset_market_results()
    search.reset_market()
    search.clear_shopping_list()
    require('aux.tabs.sniper').reset_market()
    require('aux.tabs.auctions').reset_market()
    post.reset_market()
end

local function start_market(house, corrected)
    if corrected or (previous_market and previous_market ~= house) then
        reset_market_results()
    end
    M.market, previous_market = house, house
    search.refresh_cost_line()
    update_market_label()
    frame:Show()
    set_tab(1)
    -- auxForever: undercut mode is a choice for the moment, so it starts off every visit and stays
    -- as clicked until the auction house closes (Tyler, 2026-10-17, FB-018: no setting for it)
    post.set_undercut_mode(false)
    query_owned_auctions()
    query_bids()
    -- 0.9 (FB-032, Chawitsch): optional automatic Full scan when the auction house opens.
    -- Quietly skipped if Companion App prices are fresh (<3h), or if the 15-minute cooldown or another scan is active.
    local history = require 'aux.core.history'
    if account_data.auto_full_scan and not history.companion_fresh() then
        start_full_scan(true)
    end
end

-- A choice belongs to the visit that opened its prompt. Closing makes it obsolete.
function M.choose_market(house, session)
    if not visit or session ~= visit or (house ~= 'faction' and house ~= 'blackwater') then return end
    if visit.id then faction_data.auctioneers[visit.id] = house end
    if visit.house == house then return end
    local corrected = visit.house ~= nil
    if corrected then
        scan.end_market()
        end_market_session()
        visit = {id = visit.id}
    end
    visit.house = house
    start_market(house, corrected)
end

function M.market_visit()
    return visit
end

function AUCTION_HOUSE_SHOW()
    compat_load_auction_house_ui()
    hook_blizzard_frame()
    hook_panel_layout()
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
        set_blizzard_frame_shown(false)
    end
    local house, id = auctioneer_market()
    visit = {id = id, house = house}
    if house then
        start_market(house)
    else
        frame:Show()
        prompt_market(visit)
    end
end

function M.query_owned_auctions()
    C_AuctionHouse.QueryOwnedAuctions({{sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false}})
end

function M.query_bids()
    local ids = {}
    for _, id in ipairs(character_data.bid_auction_ids) do
        tinsert(ids, id)
    end
    for _, id in ipairs(_G.g_activeBidAuctionIDs or empty) do
        tinsert(ids, id)
    end
    C_AuctionHouse.QueryBids({{sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false}}, ids)
end

do
	local handlers = {}
	function aux_events.CLOSE(f)
		tinsert(handlers, f)
	end
	function end_market_session()
		for _, handler in pairs(handlers) do
			handler()
		end
		set_tab()
	end
	function AUCTION_HOUSE_CLOSED()
		if visit and visit.house then scan.end_market() end
		visit = nil
		end_market_session()
		hide_market_prompt()
		frame:Hide()
		M.market = 'faction'
		search.refresh_cost_line()
	end
end
