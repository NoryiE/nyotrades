-- NyoTrades: what every other file builds on. The addon's own table (ns, the second value every file of
-- an addon is handed), its texts, its chat line, and what runs at login.
local ADDON, ns = ...

ns.VERSION = '0.6.1'

-- The texts, by key: Locales/enUS.lua has every one, another language's file replaces those it has, so a
-- text it lacks shows in English. A key no file has shows as itself, which is how a missing one is found.
ns.L = setmetatable({}, {__index = function(_, key) return key end})

-- NyoTrades' table for the addons that build on it (NyoTrades Professions: its first file asks for it once
-- and keeps its own state in its own table; House.lua loads it). Nothing else of NyoTrades is global.
function NyoTrades_Join()
    return ns
end

function ns.say(text)
    DEFAULT_CHAT_FRAME:AddMessage('|cffffd100<NyoTrades>|r ' .. text)
end

-- Unix seconds, the server's (the player's own clock may be off, and the data's times are the server's)
function ns.now()
    return GetServerTime and GetServerTime() or time()
end

-- ns.on_login(f): f runs once at PLAYER_LOGIN, when the character's faction and mode are known
local at_login = {}
function ns.on_login(f)
    at_login[#at_login + 1] = f
end

local frame = CreateFrame('Frame')
frame:RegisterEvent('PLAYER_LOGIN')
frame:SetScript('OnEvent', function(self)
    self:UnregisterEvent('PLAYER_LOGIN')
    for _, f in ipairs(at_login) do
        f()
    end
end)

-- How long the addon's parts take, for /nyo mem: ns.timed(name, f) gives f back as a function that
-- runs it and adds what it took to the part of that name (how often, how long together, the longest
-- once). A part that calls another holds the other's time too. ns.timed_lines() says them, in the
-- order of PARTS, and starts counting anew. For development: without ns.dev (Dev.lua, not in the package
-- that is shared) f is given back as it is and nothing is measured.
local clock = debugprofilestop or function() return os.clock() * 1000 end
local parts, since = {}, GetTime and GetTime() or nil
local function took(name, from, ...)
    local ms, part = clock() - from, parts[name]
    part.calls, part.sum, part.most = part.calls + 1, part.sum + ms, ms > part.most and ms or part.most
    return ...
end
function ns.timed(name, f)
    if not ns.dev then
        return f
    end
    parts[name] = parts[name] or {calls = 0, sum = 0, most = 0}
    return function(...)
        return took(name, clock(), f(...))
    end
end
local PARTS = {'draw', 'today', 'crafts', 'bags', 'hits', 'rows', 'market', 'charts', 'deals', 'plan', 'ages', 'round', 'list'}
function ns.timed_lines()
    local now = GetTime and GetTime() or 0
    local lines = {format(ns.L.TIME_HEAD, since and now - since or 0)}
    for _, name in ipairs(PARTS) do
        local part = parts[name]
        if part and part.calls > 0 then
            lines[#lines + 1] = format(ns.L.TIME_LINE, ns.L['TIME_' .. strupper(name)], part.calls, part.sum, part.sum / part.calls, part.most)
        end
        if part then
            part.calls, part.sum, part.most = 0, 0, 0
        end
    end
    since = now
    return lines
end

SLASH_NYOTRADES1 = '/nyo'
SLASH_NYOTRADES2 = '/nyotrades'
-- /nyo opens or closes the window; /nyo add <item> puts an item on it; /nyo goal <gold> sets a gold
-- goal; /nyo status says what data is loaded; anything else lists these.
SlashCmdList.NYOTRADES = function(input)
    local command, rest = strmatch(input or '', '^%s*(%S*)%s*(.-)%s*$')
    command = strlower(command)
    if command == '' then
        ns.toggle_window()
    elseif command == 'add' and rest ~= '' then
        ns.watch_add_text(rest)
    elseif command == 'snipe' then
        -- (an item on the snipe list: /nyo snipe <item> [price in gold]; Snipes.lua)
        ns.snipe_add_text(rest)
    elseif command == 'goal' then
        -- (a gold goal for the Results tab and the Companion: /nyo goal 4000; 0 or nothing clears it)
        ns.results_goal_text(rest)
    elseif command == 'mem' and ns.dev then
        -- (a tool for development, not in the help: what the addon holds, before and after the game is
        -- told to clear away what nothing uses any more: the first figure grows between the game's own
        -- clearings, the second is what is kept)
        local function held()
            if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
                UpdateAddOnMemoryUsage()
                return GetAddOnMemoryUsage(ADDON) / 1024
            end
            return collectgarbage('count') / 1024
        end
        local before = held()
        collectgarbage('collect')
        ns.say(format(ns.L.MEM_LINE, before, held()))
        for _, line in ipairs(ns.timed_lines()) do
            ns.say(line)
        end
    elseif command == 'bank' and ns.dev then
        -- (a tool for development, as /nyo mem, not in the help: what was probed of the bank, the
        -- containers last read with their slots, what is remembered, the bank's events seen; Bank.lua)
        for _, line in ipairs(ns.bank_lines()) do
            ns.say(line)
        end
    elseif command == 'buy' and ns.buy_trace_command then
        -- (a tool for development, as /nyo bank, not in the help: the last purchases' timelines, /nyo buy
        -- [n]; /nyo buy off|on: a slow one printed by itself or not; BuyTrace.lua)
        for _, line in ipairs(ns.buy_trace_command(strlower(rest))) do
            ns.say(line)
        end
    elseif command == 'rt' and ns.read_trace_command then
        -- (a tool for development, as /nyo buy, not in the help: a line in the chat for each change in the
        -- gear list's reads at the auction house, /nyo rt on and off; ReadTrace.lua)
        for _, line in ipairs(ns.read_trace_command()) do
            ns.say(line)
        end
    elseif command == 'beruf' and ns.profession_probe then
        -- (a tool for development, as /nyo bank, not in the help, there only once NyoTrades Professions is
        -- loaded: what the client has of the professions, /nyo beruf [page [part]]; its Probe.lua)
        for _, line in ipairs(ns.profession_probe(rest)) do
            ns.say(line)
        end
    elseif command == 'status' then
        ns.say(format(ns.L.VERSION_LINE, ns.VERSION))
        for _, line in ipairs(ns.status_lines()) do
            ns.say(line)
        end
    else
        for _, line in ipairs({ns.L.HELP_OPEN, ns.L.HELP_ADD, ns.L.HELP_SNIPE, ns.L.HELP_GOAL, ns.L.HELP_STATUS}) do
            ns.say(line)
        end
    end
end
