-- Usage: lua5.1 decode_scan_dump.lua <auxForever_ScanDump.lua> > scan.jsonl
-- Decode a local WoW SavedVariables file. One JSON object per API response.
local path = assert(arg[1], 'Usage: lua5.1 decode_scan_dump.lua <auxForever_ScanDump.lua>')
local chunk = assert(loadfile(path))
local env = {}
setfenv(chunk, env)
chunk()
local dump = assert(env.AUX_FOREVER_SCAN_DUMP, 'No raw scan dump in this file')
assert(dump.version == 1, 'Unsupported dump version')

local function quote(value)
    return '"' .. value:gsub('[%z\1-\31\\"]', function(byte)
        if byte == '\\' or byte == '"' then return '\\' .. byte end
        return string.format('\\u%04x', byte:byte())
    end) .. '"'
end

local function json_value(value)
    if value == '-' then return 'null' end
    if value == 'T' then return 'true' end
    if value == 'F' then return 'false' end
    if value == '?' then return '{"unsupported":true}' end
    if value:sub(1, 1) == '@' then
        return quote(assert(dump.strings[tonumber(value:sub(2))]))
    end
    if not tonumber(value) then return '{"number":' .. quote(value) .. '}' end
    return value
end

local names = {
    N = 'GetNumReplicateItems', I = 'GetReplicateItemInfo',
    L = 'GetReplicateItemLink', T = 'GetReplicateItemTimeLeft',
}
local last_info, calls = {}, 0
io.write('{"market":', quote(dump.market), ',"outcome":', quote(dump.outcome),
    ',"started_at":', tostring(dump.started_at), ',"finished_at":', tostring(dump.finished_at or 'null'),
    ',"auctions":', tostring(dump.auctions or 'null'), ',"calls":', tostring(dump.calls),
    ',"unsupported_fields":', tostring(dump.unsupported or 0), '}\n')
for _, part in ipairs(dump.chunks) do
    for line in part:gmatch('[^\n]+') do
        local code, rest = line:match('^(%u),(.+)$')
        assert(code, 'Invalid raw scan entry')
        if code == 'P' then
            io.write('{"phase":', quote(rest), '}\n')
        else
            local index, values
            if code == 'R' then
                index, values = rest, assert(last_info[rest], 'Missing repeated row')
                code = 'I'
            else
                index, values = rest:match('^(%d+),(.*)$')
                assert(index, 'Invalid auction index')
                if code == 'I' then last_info[index] = values end
            end
            local fields = {}
            for token in values:gmatch('[^,]+') do fields[#fields + 1] = json_value(token) end
            io.write('{"api":', quote(assert(names[code])), ',"index":', index,
                ',"values":[', table.concat(fields, ','), ']}\n')
            calls = calls + 1
        end
    end
end
assert(calls == dump.calls, 'Some captured responses are missing')
