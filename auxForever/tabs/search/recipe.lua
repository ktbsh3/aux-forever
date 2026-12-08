select(2, ...) 'aux.tabs.search'

local aux = require 'aux'
local info = require 'aux.util.info'
local money = require 'aux.util.money'
local history = require 'aux.core.history'
local gui = require 'aux.gui'

-- auxForever (0.4): recipe search. Forever has retail's profession window, which can tell an addon
-- the materials of any recipe at the moment it is asked (C_TradeSkillUI.GetRecipeSchematic). A
-- "Search in aux" button on that window, or Alt-click on a recipe, searches the item the recipe
-- makes and every material in one search, and the line next to the sub tabs adds up the cost.
-- Nothing is read or kept before the click. (Shift-click is Blizzard's "track recipe", which aux
-- cannot stop, so it is not used.)

local AUCTION_CUT = aux.AUCTION_CUT -- one number for every tab (aux-addon.lua)

-- the recipe ID of a recipe link (the profession window's recipe links are not item links)
function M.recipe_id_from_link(link)
    if type(link) ~= 'string' or strfind(link, 'item:', 1, true) then
        return
    end
    return tonumber(strmatch(link, 'enchant:(%d+)') or strmatch(link, 'spell:(%d+)'))
end

-- {recipe_id, name, output = {item_id, count}, reagents = {{item_id, count}, ...}}, or nil
function M.recipe_parts(recipe_id)
    local schematic = C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic and C_TradeSkillUI.GetRecipeSchematic(recipe_id, false)
    if type(schematic) ~= 'table' then
        return
    end
    local parts = {recipe_id = recipe_id, name = schematic.name, reagents = {}}
    if (schematic.outputItemID or 0) > 0 then
        parts.output = {item_id = schematic.outputItemID, count = max(1, schematic.quantityMin or 1)}
    end
    for _, slot in ipairs(schematic.reagentSlotSchematics or empty) do
        local reagent = slot.reagents and slot.reagents[1]
        if reagent and reagent.itemID and slot.required ~= false and (slot.quantityRequired or 0) > 0 then
            tinsert(parts.reagents, {item_id = reagent.itemID, count = slot.quantityRequired})
        end
    end
    return parts
end

local pending_recipe

-- the search being started belongs to this recipe (read by execute)
function M.take_pending_recipe()
    local parts = pending_recipe
    pending_recipe = nil
    return parts
end

function M.search_recipe(recipe_id)
    local parts = recipe_parts(recipe_id)
    if not parts then
        aux.print('This recipe could not be read.')
        return
    end
    local ids, seen = {}, {}
    for _, part in ipairs(parts.output and {parts.output} or empty) do
        seen[part.item_id] = true
        tinsert(ids, part.item_id)
    end
    for _, part in ipairs(parts.reagents) do
        if not seen[part.item_id] then
            seen[part.item_id] = true
            tinsert(ids, part.item_id)
        end
    end
    local visit = aux.market_visit()
    aux.coro_thread(function()
        -- item names load on demand: wait up to 2 seconds for any the client has not seen yet
        local names, t0 = {}, GetTime()
        while true do
            local missing
            for i, item_id in ipairs(ids) do
                if not names[i] then
                    local item_info = info.item(item_id)
                    if item_info then
                        names[i] = strlower(item_info.name)
                    else
                        missing = true
                        info.request_item(item_id)
                    end
                end
            end
            if not missing or GetTime() - t0 > 2 then break end
            aux.coro_wait()
        end
        if aux.market_visit() ~= visit then return end
        local found = {}
        for i = 1, #ids do
            if names[i] then tinsert(found, names[i]) end
        end
        search_parts(parts, found)
    end)
end

-- one search for every item named (lower case), the parts kept with it (a recipe, or since 0.8 a
-- crate) so the bottom bar can add up the cost
function M.search_parts(parts, names)
    local queries = {}
    for _, name in ipairs(names) do
        -- a slash or semicolon would break the search text; no such item names are known
        if name and not strfind(name, '[/;]') then
            tinsert(queries, name .. '/exact')
        end
    end
    if #queries == 0 then
        return
    end
    pending_recipe = parts
    aux.set_tab(1)
    set_filter(table.concat(queries, ';'))
    execute(nil, false)
    -- taken by execute; never left for an unrelated later search
    pending_recipe = nil
end

-- coin letters in their colors, numbers in the color given (or the line's own) (Tyler, 0.6)
local function plain_money(amount, color)
    return money.to_string(amount, true, nil, color)
end

-- Cost of a recipe from a search's records: materials (each the cheapest auction or the vendor
-- price, whichever is lower; cost counts only those with a price, missing lists the item IDs of
-- the others, nil when none is missing) and what the made item sells for after the cut (nil when
-- none is for sale or the recipe makes no item).
function M.recipe_costs(parts, records)
    local cheapest = {}
    for _, record in ipairs(records or empty) do
        if not record.own and (record.buyout_price or 0) > 0 then
            local unit = record.unit_buyout_price
            if not cheapest[record.item_id] or unit < cheapest[record.item_id] then
                cheapest[record.item_id] = unit
            end
        end
    end
    local cost, missing = 0, nil
    for _, part in ipairs(parts.reagents) do
        local price = cheapest[part.item_id]
        local vendor, limited = info.merchant_buy_info(part.item_id)
        if vendor and not limited and (not price or vendor < price) then
            price = vendor
        end
        if price then
            cost = cost + ceil(price) * part.count
        else
            missing = missing or {}
            tinsert(missing, part.item_id)
        end
    end
    local sell = parts.output and cheapest[parts.output.item_id]
    local net = sell and floor(ceil(sell) * parts.output.count * (1 - AUCTION_CUT)) or nil
    return cost, missing, net
end

-- The line in the bottom bar: "Simple Kilt   materials 6s 10c   sells 42s 75c after cut   profit
-- 36s 65c". A material with no auction and no known vendor price is named (aux learns vendor prices
-- when you open a vendor that sells it): "materials 8s 63c + Gray Dye (no price)", and the profit
-- becomes a bound ("profit at most", "loss at least").
local GAP = '   '
function M.recipe_summary(search)
    local parts = search.recipe
    if parts.crate then
        return crate_summary(search)
    end
    local cost, missing, net = recipe_costs(parts, search.records)
    local text = aux.color.accent.background(parts.name or 'Recipe') .. GAP .. 'materials ' .. plain_money(cost)
    if missing then
        local names = {}
        for _, item_id in ipairs(missing) do
            local item_info = info.item(item_id)
            tinsert(names, item_info and item_info.name or 'a material')
        end
        text = text .. ' + ' .. table.concat(names, ', ') .. ' (no price)'
    end
    if parts.output then
        if not net then
            text = text .. GAP .. 'none for sale'
        else
            text = text .. GAP .. 'sells ' .. plain_money(net) .. ' after cut' .. GAP
            if net >= cost then
                text = text .. aux.color.green(missing and 'profit at most ' or 'profit ') .. plain_money(net - cost, aux.color.green)
            else
                text = text .. aux.color.red(missing and 'loss at least ' or 'loss ') .. plain_money(cost - net, aux.color.red)
            end
        end
    end
    return text
end

-- Saved and Recent searches keep the recipe of a recipe search, so running one again (from either
-- list, the quick menu, the history arrows or typed) shows the cost line again.
function M.saved_recipe(filter_string)
    for _, list in ipairs{recent_searches or empty, favorite_searches or empty} do
        for _, entry in ipairs(list) do
            if entry.recipe and entry.filter_string == filter_string then
                return entry.recipe
            end
        end
    end
end

-- a recipe search in the lists: "Recipe  Colorful Kilt  (3 materials)" instead of its search text
function M.recipe_entry_name(entry)
    if entry.recipe.crate then
        local n = #(entry.recipe.bundles or empty)
        return aux.color.accent.background('Crate') .. '  ' .. (entry.filter_name or entry.recipe.name or '?')
            .. '  ' .. aux.color.label.enabled('(' .. n .. (n == 1 and ' bundle)' or ' bundles)'))
    end
    local n = #(entry.recipe.reagents or empty)
    return aux.color.accent.background('Recipe') .. '  ' .. (entry.filter_name or entry.recipe.name or '?')
        .. '  ' .. aux.color.label.enabled('(' .. n .. (n == 1 and ' material)' or ' materials)'))
end

-- auxForever (0.5, FB-007): what one craft's materials cost, anywhere in the world, from prices aux
-- already keeps. Each material at its vendor price when a vendor sells it without limit for less,
-- else at its latest price (the latest look at it, as in tooltips; build 3, was the usual price).
-- When comparing houses, a row sourced from the other house also carries that market's key.
function M.recipe_usual_cost(parts, across_houses)
    local total, missing, rows = 0, 0, {}
    local other_market = across_houses and (aux.market == 'blackwater' and 'faction' or 'blackwater')
    for _, part in ipairs(parts.reagents) do
        local key = part.item_id .. ':0'
        local latest, age, age_seconds = history.latest(key)
        local vendor, limited = info.merchant_buy_info(part.item_id)
        local row = {item_id = part.item_id, count = part.count}
        if other_market then
            local other, other_age, other_seconds = history.latest(key, other_market)
            if other and (not latest or other < latest) then
                latest, age, age_seconds = other, other_age, other_seconds
                row.market = other_market
            end
        end
        if vendor and not limited and (not latest or vendor <= latest) then
            row.cost, row.source = ceil(vendor) * part.count, 'vendor'
            row.market = nil
        elseif latest then
            row.cost, row.source, row.age, row.age_seconds = ceil(latest) * part.count, 'latest', age, age_seconds
            row.latest = latest
        end
        if row.cost then
            total = total + row.cost
        else
            missing = missing + 1
        end
        tinsert(rows, row)
    end
    return total, missing, rows
end

-- 0.8.1 (FB-026, suggested by deep_structure; Tyler, 2026-11-08: option A of the mockup, reversing
-- FB-007's "cost only, no profit"): what one craft's made items bring after the auction house cut,
-- from the made item's latest price (Value in its tooltip), with no request. Returns the amount
-- after the cut, the price of the whole output before it and that price's age; nil when the recipe
-- makes no item or the made item has no price yet. The deposit is left out: it comes back on a sale.
function M.recipe_sale(parts)
    local output = parts.output
    if not output then return end
    local price, age, age_seconds = history.latest(output.item_id .. ':0')
    if not price then return end
    local gross = ceil(price) * output.count
    return floor(gross * (1 - AUCTION_CUT)), gross, age, age_seconds
end

-- "Profit" and "7s 6c" in green, or "Loss" and "1s 10c" in red; "at most" / "at least" when a
-- material has no price (the true cost is higher).
local function profit_parts(profit, missing, scope)
    scope = scope or ''
    if profit >= 0 then
        return aux.color.green('Profit' .. scope .. (missing > 0 and ' at most' or '')), plain_money(profit, aux.color.green)
    end
    return aux.color.red('Loss' .. scope .. (missing > 0 and ' at least' or '')), plain_money(-profit, aux.color.red)
end

local function has_material_prices(parts, missing)
    return #parts.reagents == 0 or missing < #parts.reagents
end

-- The sale stays in the current pricing market for both figures.
function M.recipe_cost_text(parts)
    local total, missing = recipe_usual_cost(parts)
    local text = aux.color.label.enabled('Materials  ')
    local priced = has_material_prices(parts, missing)
    if priced then
        text = text .. money.to_string(total, true) .. (missing > 0 and aux.color.label.disabled('+') or '')
    else
        text = text .. aux.color.label.disabled('no price yet')
    end
    if not parts.output then return text end

    local net = recipe_sale(parts)
    if not net then
        return priced and (text .. GAP .. aux.color.label.disabled('no sell price yet')) or text
    end

    local across, across_missing = recipe_usual_cost(parts, true)
    if not priced then
        if not has_material_prices(parts, across_missing) then return text end
        local label, amount = profit_parts(net - across, across_missing)
        return text .. GAP .. label .. '  ' .. amount .. ' across houses'
    end

    local label, amount = profit_parts(net - total, missing)
    local profit = net - across
    local color = profit >= 0 and aux.color.green or aux.color.red
    local bound = across_missing > 0 and 'at most ' or ''
    return text .. GAP .. label .. '  ' .. amount .. ' (' .. bound .. plain_money(profit, color) .. ')'
end

-- 0.8.2 build 6 (Tyler: "% of usual" everywhere, "especially in crafting menus"): " (67%)" after a
-- latest price, the share of the usual price in the colors of the Search tab's % of usual column, as
-- on the tooltip's Value line; '' without a usual price or when the "% of usual" switch is off
function M.share_of_usual(latest, item_key, market)
    local settings = aux.character_data and aux.character_data.tooltip
    if not latest or (settings and settings.usually == false) then
        return ''
    end
    local value = history.value(item_key, market)
    if not value or value <= 0 then
        return ''
    end
    return ' (' .. gui.percentage_historical(aux.round(latest / value * 100)) .. ')'
end

local function recipe_item_name(part)
    local item_info = info.item(part.item_id)
    if not item_info then info.request_item(part.item_id) end
    return (item_info and item_info.name or ('item ' .. part.item_id)) .. (part.count > 1 and (' ×' .. part.count) or '')
end

local function material_price(row)
    if not row.cost then return aux.color.label.disabled('no price yet') end
    local tag
    if row.source == 'vendor' then
        tag = aux.color.label.enabled('vendor')
    else
        local age_str = history.short_age_text(row.age, row.age_seconds)
        tag = age_str and history.age_color(row.age, row.age_seconds)(age_str) or aux.color.label.enabled('?')
        tag = tag .. share_of_usual(row.latest, row.item_id .. ':0', row.market)
    end
    if row.market then
        local house = row.market == 'blackwater' and 'Blackwater' or aux.faction_label()
        tag = aux.color.label.enabled(house) .. ' ' .. tag
    end
    return tag .. '  ' .. money.to_string(row.cost, true)
end

function M.recipe_cost_tooltip(tooltip, parts)
    local total, missing, rows = recipe_usual_cost(parts)
    local priced = has_material_prices(parts, missing)
    local r, g, b = aux.color.label.enabled()
    tooltip:AddLine('Materials for 1 craft', 1, 1, 1)
    tooltip:AddLine('From your latest scans', r, g, b)
    for _, row in ipairs(rows) do
        -- white on both sides, like aux's tables: the game's default right color is gold, which
        -- colored every price (Tyler, build 2)
        tooltip:AddDoubleLine(recipe_item_name(row), material_price(row), 1, 1, 1, 1, 1, 1)
    end
    if priced then
        -- colors given in full: a color object's four values would make the right side red
        tooltip:AddDoubleLine(missing > 0 and ('Total, without ' .. missing .. ' unpriced') or 'Total', money.to_string(total, true) .. (missing > 0 and '+' or ''), r, g, b, 1, 1, 1)
    else
        tooltip:AddLine('Search or scan at the auction house to learn prices.', r, g, b)
    end
    -- 0.8.1 (FB-026): what the made item sells for, after the cut, and the profit or loss
    local output = parts.output
    if not output then return end
    local across, across_missing, across_rows = recipe_usual_cost(parts, true)
    if not has_material_prices(parts, across_missing) then return end

    local name = recipe_item_name(output)
    local net, gross, age, age_seconds = recipe_sale(parts)
    tooltip:AddLine(' ')
    if not net then
        tooltip:AddDoubleLine(name, aux.color.label.disabled('no price yet'), 1, 1, 1, 1, 1, 1)
        tooltip:AddLine('Search for it at the auction house to learn its price.', r, g, b)
        return
    end
    local age_str = history.short_age_text(age, age_seconds)
    local tag = age_str and history.age_color(age, age_seconds)(age_str) or aux.color.label.enabled('?')
    local share = share_of_usual(gross / output.count, output.item_id .. ':0')
    tooltip:AddDoubleLine(name, tag .. share .. '  ' .. money.to_string(gross, true), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine('After ' .. AUCTION_CUT * 100 .. '% AH cut', money.to_string(net, true), r, g, b, 1, 1, 1)
    if priced then
        local label, amount = profit_parts(net - total, missing)
        tooltip:AddDoubleLine(label, amount, 1, 1, 1, 1, 1, 1)
    end
    local label, amount = profit_parts(net - across, across_missing, ' across houses')
    tooltip:AddDoubleLine(label, amount, 1, 1, 1, 1, 1, 1)
    for _, row in ipairs(across_rows) do
        if row.market then
            tooltip:AddDoubleLine(recipe_item_name(row), material_price(row), 1, 1, 1, 1, 1, 1)
        end
    end
end

-- the line under Blizzard's reagent list (in the 20 pixel gap above any optional reagents), set
-- when a recipe is shown (the form's Init), never per frame
do
    local line, line_parts

    local function update_line(form)
        -- 0.9 (FB-061, LLanwrst): allow hiding the Materials / profit line without affecting Search in aux
        if aux.account_data and aux.account_data.crafting_cost == false then
            line_parts = nil
            if line then
                line:Hide()
                if GameTooltip:IsOwned(line) then GameTooltip:Hide() end
            end
            return
        end
        local recipe = form.GetRecipeInfo and form:GetRecipeInfo()
        line_parts = recipe and recipe.recipeID and recipe_parts(recipe.recipeID)
        local reagents = type(form.Reagents) == 'table' and form.Reagents
        if not line_parts or #line_parts.reagents == 0 or (reagents and not reagents:IsShown()) then
            line:Hide()
            return
        end
        line.text:SetText(recipe_cost_text(line_parts))
        line:SetWidth(max(60, line.text:GetStringWidth() + 8))
        line:Show()
        if GameTooltip:IsOwned(line) then
            line:GetScript('OnEnter')(line)
        end
    end

    M.update_cost_line = update_line

    function M.refresh_cost_line()
        if not line then return end
        local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
        if aux.account_data and aux.account_data.crafting_cost == false then
            line_parts = nil
            line:Hide()
            if GameTooltip:IsOwned(line) then GameTooltip:Hide() end
        elseif type(form) == 'table' and form:IsShown() then
            update_line(form)
        end
    end

    function M.create_cost_line()
        local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
        if line or type(form) ~= 'table' or not form.Init then
            return
        end
        line = CreateFrame('Frame', nil, form)
        line:SetHeight(14)
        if type(form.Reagents) == 'table' then
            line:SetPoint('TOPLEFT', form.Reagents, 'BOTTOMLEFT', 0, -3)
        else
            line:SetPoint('BOTTOMLEFT', form, 'BOTTOMLEFT', 30, 50)
        end
        line:EnableMouse(true)
        line.text = line:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
        line.text:SetPoint('LEFT', 0, 0)
        line.text:SetJustifyH('LEFT')
        line:SetScript('OnEnter', function(self)
            if not line_parts then return end
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            recipe_cost_tooltip(GameTooltip, line_parts)
            GameTooltip:Show()
        end)
        line:SetScript('OnLeave', function() GameTooltip:Hide() end)
        line:Hide()
        M.recipe_cost_line = line
        hooksecurefunc(form, 'Init', function(self) update_line(self) end)
        if form:IsShown() then update_line(form) end
    end
end

-- the button on the profession window, shown while aux is open at the auction house
do
    local button

    -- Blizzard's patch of 2026-10-08 (Forever build 70291) moved the Track Recipe checkbox from the
    -- bottom left of the recipe panel to the bottom right, under this button (Tyler, after 0.6).
    -- When the checkbox sits on the right, the button goes just left of it; otherwise it keeps the
    -- bottom right corner it had since 0.4.
    function M.recipe_button_spot(form)
        local track = form.TrackRecipeCheckbox
        local point = type(track) == 'table' and track.GetPoint and track:GetPoint(1)
        if type(point) == 'string' and strfind(point, 'RIGHT') then
            return 'track', track
        end
        return 'corner'
    end

    function place_button(button, form)
        local spot, track = recipe_button_spot(form)
        button:ClearAllPoints()
        if spot == 'track' then
            button:SetPoint('RIGHT', track, 'LEFT', -8, 0)
        else
            button:SetPoint('BOTTOMRIGHT', form, 'BOTTOMRIGHT', -16, 12)
        end
    end

    local function create_button()
        local form = ProfessionsFrame and ProfessionsFrame.CraftingPage and ProfessionsFrame.CraftingPage.SchematicForm
        if button or type(form) ~= 'table' or not form.GetRecipeInfo then
            return
        end
        button = CreateFrame('Button', nil, form, 'UIPanelButtonTemplate')
        button:SetSize(120, 22)
        place_button(button, form)
        hooksecurefunc(form, 'Init', function(self) place_button(button, self) end)
        button:SetText('Search in aux')
        button:SetScript('OnClick', function()
            local recipe = form:GetRecipeInfo()
            if recipe and recipe.recipeID then
                search_recipe(recipe.recipeID)
            end
        end)
        if aux.frame:IsShown() then button:Show() else button:Hide() end
        M.recipe_button = button
    end

    function aux.event.AUX_LOADED()
        aux.event_listener('ADDON_LOADED', function(name)
            if name == 'Blizzard_Professions' then
                create_button()
                create_cost_line()
            end
        end)
        create_button()
        create_cost_line()
        aux.event_listener('AUCTION_HOUSE_SHOW', function()
            create_button()
            if button then button:Show() end
        end)
        aux.event_listener('AUCTION_HOUSE_CLOSED', function()
            if button then button:Hide() end
        end)
    end
end
