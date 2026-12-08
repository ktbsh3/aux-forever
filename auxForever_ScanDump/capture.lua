local chunk_size = 512
local finish_active

-- Each line starts with the API code and the auction index. Every return position
-- gets a token, including nil. String references and repeated rows are lossless.
local function start(market)
    local dump = {
        version = 1, market = market, started_at = time(), outcome = 'running',
        calls = 0, strings = {}, chunks = {},
    }
    _G.AUX_FOREVER_SCAN_DUMP = dump
    local lines, tokens, string_ids, last_info = {}, {}, {}, {}
    local function flush()
        if #lines > 0 then
            dump.chunks[#dump.chunks + 1] = table.concat(lines, '\n')
            lines = {}
        end
    end

    local function append(line)
        lines[#lines + 1] = line
        if #lines >= chunk_size then flush() end
    end

    local function encode(value)
        local kind = type(value)
        if kind == 'nil' then return '-' end
        if kind == 'boolean' then return value and 'T' or 'F' end
        if kind == 'number' then return string.format('%.17g', value) end
        if kind == 'string' then
            local id = string_ids[value]
            if not id then
                id = #dump.strings + 1
                dump.strings[id], string_ids[value] = value, id
            end
            return '@' .. id
        end
        dump.unsupported = (dump.unsupported or 0) + 1
        return '?'
    end

    local function record(api, index, ...)
        local count = select('#', ...)
        for field = 1, count do tokens[field] = encode(select(field, ...)) end
        local values = table.concat(tokens, ',', 1, count)
        if api == 'I' then
            if last_info[index] == values then
                append('R,' .. index)
            else
                last_info[index] = values
                append(api .. ',' .. index .. ',' .. values)
            end
        else
            append(api .. ',' .. index .. ',' .. values)
        end
        dump.calls = dump.calls + 1
        return ...
    end

    local function finish(outcome)
        if dump.finished_at then return end
        flush()
        dump.finished_at, dump.outcome = time(), outcome
        finish_active = nil
    end
    finish_active = finish
    return {
        get_count = function() return record('N', 0, C_AuctionHouse.GetNumReplicateItems()) end,
        get_info = function(index) return record('I', index, C_AuctionHouse.GetReplicateItemInfo(index)) end,
        get_link = function(index) return record('L', index, C_AuctionHouse.GetReplicateItemLink(index)) end,
        get_time_left = function(index) return record('T', index, C_AuctionHouse.GetReplicateItemTimeLeft(index)) end,
        mark = function(phase, count)
            dump.auctions = count
            append('P,' .. phase)
        end,
        finish = finish,
    }
end

_G.AuxForeverScanDump = {start = start}
local frame = CreateFrame('Frame')
frame:RegisterEvent('PLAYER_LOGOUT')
frame:SetScript('OnEvent', function()
    if finish_active then finish_active('logout during scan') end
end)
