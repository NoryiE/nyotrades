-- Vendor goods: what a vendor asks for an item, so that nothing is paid at the auction house that a vendor
-- sells for less. (What a vendor pays for one is another figure: Selling.lua, ns.vendor_of.) No window here.
--
-- Where it is known from: the vendors the player opened (read here, by the game's own functions; nothing of
-- the game's window is touched), else TradeSkillMaster's figure (asked once an item a session; taken as
-- without a limit), else nothing: then a material the house does not list is guessed as ever (Crafts.lua).
-- Kept for all characters in NyoTradesDB.vendor_goods[item ID] = "price;stack;limited 0/1;day": the price of
-- a whole stack and its size, as the vendor sells it (one can cost less than a copper), and the UTC day it
-- was seen. No vendor's name, no character's, no place. Left out: what costs anything but gold, what this
-- character cannot buy, a row whose item the game has not told yet (it comes with a later event).
-- A limited stock never takes the place of an unlimited one, an unlimited one takes a limited one's; else
-- the latest seen stands.
--
--   ns.vendor_buy(id)      the price of one (it may be a fraction), whether the stock is limited, and where
--                          that is known from ('seen', 'tsm'); nil when it is not known
--   ns.vendor_cost(id)     the price of one where the stock is not limited: what costs count by; else nil
--   ns.vendor_beats(key, price)  whether a vendor sells the item (a plain key: no gear with an ending) without
--                          a limit at that price or less: no listing at it is worth buying
--   ns.vendor_version()    moves when a price, a stack or a limit is another: what is worked out of them
local _, ns = ...

local ipairs, type, tonumber, tostring, pcall, floor, max, format, strmatch = ipairs, type, tonumber, tostring, pcall, floor, max, format, strmatch

local DAY = 86400
local EVENTS = {'MERCHANT_SHOW', 'MERCHANT_UPDATE', 'MERCHANT_FILTER_ITEM_UPDATE', 'MERCHANT_CLOSED'}

local version = 0
local open, due = false, false -- a vendor is open; a reading is set for the next frame
-- what was kept, taken apart ([id] = {price of one, limited} or false), and of which table
local parsed, parsed_of = {}, nil
local asked = {} -- TradeSkillMaster's answers of this session ([id] = price of one, false: none)

local function book()
    local all = type(NyoTradesDB) == 'table' and NyoTradesDB.vendor_goods
    return type(all) == 'table' and all or nil
end

-- a line taken apart: price, stack, limited; nil for one that is none
local function parse(line)
    local price, stack, limited = strmatch(type(line) == 'string' and line or '', '^(%d+);(%d+);([01]);%d+$')
    price, stack = tonumber(price), tonumber(stack)
    if price and price > 0 and stack > 0 then
        return price, stack, limited == '1'
    end
end

local function seen(id)
    local all = book()
    if parsed_of ~= all then
        parsed, parsed_of = {}, all
    end
    if not all then
        return nil
    end
    local e = parsed[id]
    if e == nil then
        local price, stack, limited = parse(all[id])
        e = price and {price / stack, limited} or false
        parsed[id] = e
    end
    return e or nil
end

local function tsm_price(id)
    local price = asked[id]
    if price == nil then
        if not (ns.tsm_here and ns.tsm_here()) then
            return nil
        end
        local ok, value = pcall(_G.TSM_API.GetCustomPriceValue, 'VendorBuy', 'i:' .. id)
        price = ok and type(value) == 'number' and value > 0 and value or false
        asked[id] = price
    end
    return price or nil
end

function ns.vendor_buy(id)
    if type(id) ~= 'number' then
        return nil
    end
    local e = seen(id)
    if e then
        return e[1], e[2], 'seen'
    end
    local price = tsm_price(id)
    if price then
        return price, false, 'tsm'
    end
end

function ns.vendor_cost(id)
    local price, limited = ns.vendor_buy(id)
    return not limited and price or nil
end

function ns.vendor_beats(key, price)
    local id = price and tonumber(key)
    if not id or tostring(id) ~= tostring(key) then
        return false
    end
    local cost = ns.vendor_cost(id)
    return cost ~= nil and price >= cost
end

function ns.vendor_version()
    return version
end

---------------------------------------------------------------------------------------------------
-- a vendor open: read

-- a row of the vendor's: item ID, price of the stack, stack, limited; nil for one left out
local function row_of(i)
    local id = GetMerchantItemID and GetMerchantItemID(i)
    if type(id) ~= 'number' and GetMerchantItemLink then
        local link = GetMerchantItemLink(i)
        id = type(link) == 'string' and tonumber(strmatch(link, 'item:(%d+)')) or nil
    end
    if type(id) ~= 'number' then
        return
    end
    local price, stack, left, can_buy, extended, currency
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local info = C_MerchantFrame.GetItemInfo(i)
        if type(info) ~= 'table' then
            return
        end
        price, stack, left, can_buy, extended, currency = info.price, info.stackCount, info.numAvailable, info.isPurchasable, info.hasExtendedCost, info.currencyID
    elseif GetMerchantItemInfo then
        local _
        _, _, price, stack, left, can_buy, _, extended, currency = GetMerchantItemInfo(i)
    end
    if type(price) ~= 'number' or price <= 0 or can_buy == false or extended or (currency or 0) ~= 0 then
        return
    end
    -- (-1: as many as wanted; a stock not told is no unlimited one)
    return id, floor(price), max(1, floor(tonumber(stack) or 1)), left ~= -1
end

local function read()
    due = false
    if not open or type(NyoTradesDB) ~= 'table' or not GetMerchantNumItems then
        return
    end
    local ok, count = pcall(GetMerchantNumItems)
    local moved = false
    local today = floor(ns.now() / DAY)
    for i = 1, ok and tonumber(count) or 0 do
        local got, id, price, stack, limited = pcall(row_of, i)
        if got and id then
            if not book() then
                NyoTradesDB.vendor_goods = {}
            end
            local all = book()
            local was_price, was_stack, was_limited = parse(all[id])
            if not was_price or was_limited or not limited then
                all[id] = format('%d;%d;%d;%d', price, stack, limited and 1 or 0, today)
                if price ~= was_price or stack ~= was_stack or limited ~= was_limited then
                    parsed[id], moved = nil, true
                end
            end
        end
    end
    if moved then
        version = version + 1
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end
end

ns.on_login(function()
    if not GetMerchantNumItems then
        return
    end
    local frame = CreateFrame('Frame')
    for _, event in ipairs(EVENTS) do
        -- (an event this client does not know raises an error when asked for)
        pcall(frame.RegisterEvent, frame, event)
    end
    frame:SetScript('OnEvent', function(_, event)
        if event == 'MERCHANT_CLOSED' then
            open = false
            return
        end
        open = open or event == 'MERCHANT_SHOW'
        -- (the events come in bursts: one reading for all of a frame's)
        if open and not due then
            due = true
            C_Timer.After(0, read)
        end
    end)
end)
