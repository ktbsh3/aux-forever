-- auxForever tests: a slow auction house (2026-10-18, FB-021).
--
-- The stubs in load_test.lua answer a request at once, or never. Forever's auction house answers a
-- second or more later, and players click and type while they wait. A bug that depends on that
-- order passed every test: FB-021 (sarrathsilentstrider) typed a price while the Post tab was still
-- reading the listings, and the automatic price replaced it when they arrived.
--
-- This fake keeps a bag and the listings of a few items, answers every request after `delay`
-- seconds of game time (the tests' tick() moves the clock by 0.1 s), keeps the throttle busy for a
-- moment after each request, and records what the addon posted and bought. It follows Blizzard's
-- calls and events as the game sends them (docs/forever-auction-house.md); only what aux uses is
-- here.
--
-- Use: local server = dofile(dir .. 'slow_server.lua')(env); server:install() ... server:restore()

return function(env)
  local G = env.G

  local server = {
    delay = 1,       -- seconds before an answer arrives
    throttle = .3,   -- seconds the throttle stays busy after a request
    items = {},      -- [item_id] = {name, commodity, quality, vendor, max_stack, level, versions}
    listings = {},   -- [item_id] = {{price, quantity, own, bid, version, owner}, ...}; price per unit
    bag = {},        -- {{id, count, locked, version}, ...}: bag 0, one slot each
    -- gear versions (0.8): an item's versions = {[suffix number] = 'of the Wolf'}; a listing or a
    -- bag slot with a version is that version of the item. As seen on Forever (2026-10-20), the
    -- link names the version but its suffix field is empty, and the item key carries the number.
    posts = {},      -- every post the addon sent: {id, quantity, unit_price, bid, buyout, duration}
    purchases = {},  -- every confirmed commodity purchase: {id, quantity, unit_price}
    requests = {},   -- names of the requests sent, in order
    money = 1000000,
  }

  local saved, due, results, browse, browse_rest = {}, {}, {}, nil, nil
  local auctions = {} -- [auction ID] = {id, listing}, as last shown in search results
  local quote
  local ready_at = 0
  local next_auction_id = 1000

  local function now() return G.GetTime() end
  local function set(t, k, v) table.insert(saved, {t, k, rawget(t, k)}); rawset(t, k, v) end
  local function later(f, seconds) table.insert(due, {at = now() + (seconds or server.delay), f = f}) end
  local function sent(name)
    table.insert(server.requests, name)
    ready_at = now() + server.throttle
  end

  function server:name(id, version)
    local it = self.items[id]
    local ending = version and it.versions and it.versions[version]
    return ending and (it.name .. ' ' .. ending) or it.name
  end

  function server:link(id, version)
    return '|cffffffff|Hitem:' .. id .. '::::::0:0|h[' .. self:name(id, version) .. ']|h|r'
  end

  function server:key(id, version) return {itemID = id, itemLevel = 0, itemSuffix = version or 0, battlePetSpeciesID = 0} end

  -- where an item search's results are kept: by item and version
  local function result_key(key) return key.itemID .. ':' .. (key.itemSuffix or 0) end

  local function item_id_of(x)
    if type(x) == 'table' then return x.itemID end
    return tonumber(tostring(x):match('item:(%d+)') or x)
  end

  -- the listings as the server holds them now, cheapest first
  local function sorted(id, version)
    local list = {}
    for _, l in ipairs(server.listings[id] or {}) do
      if l.quantity > 0 and (not version or l.version == version) then table.insert(list, l) end
    end
    table.sort(list, function(a, b) return a.price < b.price end)
    return list
  end

  function server:bag_count(id, version)
    local n = 0
    for _, slot in ipairs(self.bag) do if slot.id == id and slot.version == version then n = n + slot.count end end
    return n
  end

  local function take_from_bag(id, quantity, version)
    for _, slot in ipairs(server.bag) do
      if slot.id == id and slot.version == version and quantity > 0 then
        local taken = math.min(slot.count, quantity)
        slot.count = slot.count - taken
        quantity = quantity - taken
      end
    end
    for i = #server.bag, 1, -1 do
      if server.bag[i].count <= 0 then table.remove(server.bag, i) end
    end
  end

  local function add_listing(id, price, quantity, own, bid, version)
    server.listings[id] = server.listings[id] or {}
    table.insert(server.listings[id], {price = price, quantity = quantity, own = own, bid = bid, version = version})
  end

  -- one commodity search result row, as GetCommoditySearchResultInfo returns it
  local function commodity_row(id, l, i)
    auctions[id * 100 + i] = {id = id, listing = l}
    return {
      itemID = id, quantity = l.quantity, unitPrice = l.price, auctionID = id * 100 + i,
      owners = {l.own and 'player' or 'Someone'}, totalNumberOfOwners = 1,
      numOwnerItems = l.own and l.quantity or 0, containsOwnerItem = l.own or false,
      timeLeftSeconds = 40000,
    }
  end

  -- As in the game, an auction has an ID of its own, whatever row it shows in, and a row of
  -- identical auctions carries on under a new ID once one of them is bought (the purchase clears
  -- it). The ID used to be the row's place in the results, so another auction in the same place
  -- passed for the same one (outside review 2026-11-10, R-14).
  local function auction_id_of(l)
    if not l.auction_id then
      next_auction_id = next_auction_id + 1
      l.auction_id = next_auction_id
    end
    return l.auction_id
  end

  local function item_row(id, l, i)
    local auction_id = auction_id_of(l)
    auctions[auction_id] = {id = id, listing = l}
    return {
      itemKey = server:key(id, l.version), itemLink = server:link(id, l.version), auctionID = auction_id,
      quantity = l.quantity, buyoutAmount = l.price, minBid = l.bid, bidAmount = nil,
      owners = {l.own and 'player' or l.owner or 'Someone'}, totalNumberOfOwners = 1,
      containsOwnerItem = l.own or false, timeLeftSeconds = 40000,
    }
  end

  -- delivers the answers that are due; runs on every tick through a frame of its own
  local function deliver()
    local i = 1
    while i <= #due do
      if now() >= due[i].at then
        local d = table.remove(due, i)
        d.f()
      else
        i = i + 1
      end
    end
  end

  -- tick until done() is true, at most n ticks; returns whether it became true
  function server:wait(done, n)
    for _ = 1, n or 100 do
      if done() then return true end
      env.tick()
    end
    return done() and true or false
  end

  function server:ticks(n) for _ = 1, n do env.tick() end end

  function server:after(seconds, f) later(f, seconds) end

  function server:install()
    local C = G.C_AuctionHouse
    -- item data
    set(G, 'GetItemInfo', function(x)
      local id = item_id_of(x)
      local it = id and server.items[id]
      if it then
        -- a link gives its own (full) name, an item ID the item's own name
        local name = type(x) == 'string' and x:match('|h%[(.-)%]|h') or it.name
        return name, type(x) == 'string' and x:find('|h', 1, true) and x or server:link(id), it.quality or 1, it.level or 1, it.requirement or 1,
          it.commodity and 'Trade Goods' or 'Weapon', it.commodity and 'Parts' or 'Sword',
          it.max_stack or (it.commodity and 200 or 1), it.commodity and '' or 'INVTYPE_WEAPON', 1, it.vendor or 0
      end
    end)
    set(G.C_Item, 'IsItemDataCachedByID', function() return true end)
    set(G.C_Item, 'DoesItemExist', function(location) return server.bag[location.slot] ~= nil end)
    set(G.C_Item, 'GetItemID', function(location) local s = server.bag[location.slot]; return s and s.id end)
    set(G.AuxTooltip, 'NumLines', function() return 0 end)
    for _, k in ipairs{'ITEM_BIND_ON_PICKUP', 'ITEM_BIND_QUEST', 'ITEM_SOULBOUND'} do set(G, k, k) end
    set(G, 'GetMoney', function() return server.money end)
    -- the commodity status the game gives (Unknown 0, Item 1, Commodity 2 as numbers of our own)
    set(G.Enum, 'ItemCommodityStatus', {Unknown = 0, Item = 1, Commodity = 2})

    -- the bag
    set(G.C_Container, 'GetContainerNumSlots', function(b) return b == 0 and #server.bag or 0 end)
    set(G.C_Container, 'GetContainerItemLink', function(b, i) local s = b == 0 and server.bag[i]; return s and server:link(s.id, s.version) end)
    set(G.C_Container, 'GetContainerItemInfo', function(b, i)
      local s = b == 0 and server.bag[i]
      return s and {itemID = s.id, stackCount = s.count, isLocked = s.locked or false, iconFileID = 1, hasLoot = false}
    end)
    set(G.C_Item, 'GetItemCount', function(id) return server:bag_count(item_id_of(id)) end)
    set(G.C_Container, 'GetContainerItemDurability', function() end)
    set(G.ItemLocation, 'CreateFromBagAndSlot', function(_, b, i)
      return {bag = b, slot = i, IsValid = function() return b == 0 and server.bag[i] ~= nil end}
    end)
    set(C, 'IsSellItemValid', function(location) local s = server.bag[location.slot]; return s and not s.locked or false end)
    set(C, 'GetItemCommodityStatus', function(location)
      local s = server.bag[location.slot]
      return s and (server.items[s.id].commodity and 2 or 1) or 0
    end)
    set(C, 'GetAvailablePostCount', function(location) local s = server.bag[location.slot]; return s and server:bag_count(s.id, s.version) or 0 end)
    set(C, 'GetItemKeyFromItem', function(location) local s = server.bag[location.slot]; return s and server:key(s.id, s.version) end)
    set(C, 'MakeItemKey', function(id) return server:key(id) end)
    set(C, 'GetItemKeyInfo', function(key)
      local it = server.items[key.itemID]
      return it and {itemID = key.itemID, itemName = server:name(key.itemID, key.itemSuffix ~= 0 and key.itemSuffix or nil), quality = it.quality or 1, isCommodity = it.commodity or false,
        isEquipment = not it.commodity, iconFileID = 1}
    end)
    set(C, 'CalculateCommodityDeposit', function(_, _, quantity) return 15 * quantity end)
    set(C, 'CalculateItemDeposit', function(_, _, quantity) return 50 * quantity end)
    set(C, 'SupportsCopperValues', function() return true end)

    -- requests and their answers
    set(C, 'IsThrottledMessageSystemReady', function() return now() >= ready_at end)
    set(C, 'SendSearchQuery', function(key, sorts, separate_own)
      sent('search ' .. key.itemID)
      local id = key.itemID
      local rk = result_key(key)
      results[rk] = nil -- a new search drops the old results, as the game does
      later(function()
        results[rk] = sorted(id, key.itemSuffix ~= 0 and key.itemSuffix or nil)
        if server.items[id].commodity then
          if server.commodity_search_key_event then
            env.fire('AUCTION_HOUSE_NEW_RESULTS_RECEIVED', key)
          else
            env.fire('COMMODITY_SEARCH_RESULTS_UPDATED', id)
          end
        else
          env.fire('ITEM_SEARCH_RESULTS_UPDATED', key, nil)
        end
      end)
    end)
    set(C, 'HasFullCommoditySearchResults', function(id) return results[id .. ':0'] ~= nil end)
    set(C, 'GetCommoditySearchResultsQuantity', function(id)
      local n = 0
      for _, l in ipairs(results[id .. ':0'] or {}) do n = n + l.quantity end
      return n
    end)
    set(C, 'GetNumCommoditySearchResults', function(id) return #(results[id .. ':0'] or {}) end)
    set(C, 'GetCommoditySearchResultInfo', function(id, i) local l = (results[id .. ':0'] or {})[i]; return l and commodity_row(id, l, i) end)
    set(C, 'RequestMoreCommoditySearchResults', function() sent('more') end)
    set(C, 'HasSearchResults', function(key) return results[result_key(key)] ~= nil end)
    set(C, 'HasFullItemSearchResults', function(key) return results[result_key(key)] ~= nil end)
    set(C, 'GetItemSearchResultsQuantity', function(key) return #(results[result_key(key)] or {}) end)
    set(C, 'GetNumItemSearchResults', function(key) return #(results[result_key(key)] or {}) end)
    -- a listing bought out after the answer arrived is no longer a row (it used to come back with
    -- quantity 0 under a new auction ID, S-08)
    set(C, 'GetItemSearchResultInfo', function(key, i) local l = (results[result_key(key)] or {})[i]; return l and l.quantity > 0 and item_row(key.itemID, l, i) or nil end)
    set(C, 'RequestMoreItemSearchResults', function() sent('more') end)

    -- the item list of a search (browse)
    set(C, 'SendBrowseQuery', function(query)
      sent('browse ' .. (query.searchString or ''))
      browse, browse_rest = nil, nil
      -- browse_silent: the auction house never answers an item list (a busy server)
      if server.browse_silent then return end
      -- the rarity filters (0.8.2.2): an item of a quality the query does not ask for is left out,
      -- as the game does (Blizzard's Enum.AuctionHouseFilter, PoorQuality to LegendaryQuality). Only
      -- items that state their quality: load_test.lua's own stubs save many names as green, and an
      -- exact search asks for the quality saved for its name
      local F = G.Enum.AuctionHouseFilter
      local by_quality = {[F.PoorQuality] = 0, [F.CommonQuality] = 1, [F.UncommonQuality] = 2, [F.RareQuality] = 3, [F.EpicQuality] = 4, [F.LegendaryQuality] = 5}
      local qualities
      for _, f in ipairs(query.filters or {}) do
        if by_quality[f] then qualities = qualities or {}; qualities[by_quality[f]] = true end
      end
      later(function()
        browse = {}
        local text = string.lower(query.searchString or '')
        for id, it in pairs(server.items) do
          if not qualities or it.quality == nil or qualities[it.quality] then
          -- one row per version that is listed (an item without versions: one row)
          local versions = {}
          for _, l in ipairs(sorted(id)) do versions[l.version or 0] = true end
          for version in pairs(versions) do
            local list = sorted(id, version ~= 0 and version or nil)
            if #list > 0 and string.find(string.lower(server:name(id, version ~= 0 and version or nil)), text, 1, true) then
              local total, own = 0, false
              for _, l in ipairs(list) do total = total + l.quantity; own = own or l.own end
              table.insert(browse, {itemKey = server:key(id, version ~= 0 and version or nil), totalQuantity = total, minPrice = list[1].price, containsOwnerItem = own})
            end
          end
          end
        end
        table.sort(browse, function(a, b)
          if a.itemKey.itemID ~= b.itemKey.itemID then return a.itemKey.itemID < b.itemKey.itemID end
          return a.itemKey.itemSuffix < b.itemKey.itemSuffix
        end)
        -- page_size: the list arrives that many rows at a time, the rest when asked for more
        if server.page_size and #browse > server.page_size then
          browse_rest = {}
          while #browse > server.page_size do table.insert(browse_rest, 1, table.remove(browse)) end
        end
        env.fire('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED')
      end)
    end)
    set(C, 'HasFullBrowseResults', function() return browse ~= nil and not browse_rest end)
    set(C, 'GetBrowseResults', function() return browse or {} end)
    set(C, 'RequestMoreBrowseResults', function()
      sent('more browse')
      -- more_silent: a request for more of the list is never answered
      if server.more_silent or not browse_rest then return end
      local page = server.page_size or 500
      later(function()
        for _ = 1, page do
          if browse_rest and browse_rest[1] then table.insert(browse, table.remove(browse_rest, 1)) end
        end
        if browse_rest and not browse_rest[1] then browse_rest = nil end
        env.fire('AUCTION_HOUSE_BROWSE_RESULTS_ADDED')
      end)
    end)

    -- posting: the item leaves the bag and the listing appears when the server has answered
    local function finish_post(post)
      take_from_bag(post.id, post.quantity, post.version)
      -- gear posted with a starting bid only has no buyout: price 0, as the game lists it
      add_listing(post.id, post.unit_price or post.buyout or 0, post.quantity, true, post.bid, post.version)
      env.fire('AUCTION_HOUSE_AUCTION_CREATED', next_auction_id)
      next_auction_id = next_auction_id + 1
      env.fire('BAG_UPDATE', 0)
      env.fire('BAG_UPDATE_DELAYED')
    end
    set(C, 'PostCommodity', function(location, duration, quantity, unit_price)
      local s = server.bag[location.slot]
      if not s then return false end
      sent('post')
      local post = {id = s.id, quantity = quantity, unit_price = unit_price, duration = duration}
      table.insert(server.posts, post)
      later(function() finish_post(post) end)
      return false
    end)
    set(C, 'PostItem', function(location, duration, quantity, bid, buyout)
      local s = server.bag[location.slot]
      if not s then return false end
      sent('post')
      local post = {id = s.id, quantity = quantity, bid = bid, buyout = buyout, duration = duration, version = s.version}
      table.insert(server.posts, post)
      if quantity > 1 then
        env.fire('AUCTION_MULTISELL_START', quantity)
        local step = server.multisell_step or .8
        local bag_lag = server.multisell_bag_lag or .2
        for i = 1, quantity do
          later(function()
            add_listing(post.id, post.buyout or 0, 1, true, post.bid, post.version)
            env.fire('AUCTION_HOUSE_AUCTION_CREATED', next_auction_id)
            next_auction_id = next_auction_id + 1
            env.fire('AUCTION_MULTISELL_UPDATE', i, quantity)
            later(function()
              take_from_bag(post.id, 1, post.version)
              env.fire('BAG_UPDATE', 0)
              env.fire('BAG_UPDATE_DELAYED')
            end, bag_lag)
          end, server.delay + (i - 1) * step)
        end
      else
        later(function() finish_post(post) end)
      end
      return false
    end)

    -- buying a trade good: a quote first, then the purchase, each answered later
    set(C, 'StartCommoditiesPurchase', function(id, quantity)
      sent('quote ' .. id .. ' ' .. quantity)
      later(function()
        local left, total = quantity, 0
        for _, l in ipairs(sorted(id)) do
          if not l.own and left > 0 then
            local n = math.min(left, l.quantity)
            total = total + n * l.price
            left = left - n
          end
        end
        if left > 0 then
          env.fire('COMMODITY_PRICE_UNAVAILABLE')
        else
          quote = {id = id, quantity = quantity, total = total, at = now()}
          env.fire('COMMODITY_PRICE_UPDATED', math.ceil(total / quantity), total)
        end
      end)
    end)
    -- a quote holds for a while (0.8.2.2, for Confirm before buying: a price left on Confirm runs
    -- out). How long the game keeps one is not known; 20 seconds here.
    set(C, 'GetQuoteDurationRemaining', function()
      return quote and math.max(0, (server.quote_seconds or 20) - (now() - quote.at)) or 0
    end)
    set(C, 'ConfirmCommoditiesPurchase', function(id, quantity)
      sent('confirm ' .. id .. ' ' .. quantity)
      local q = quote
      if q and now() - q.at > (server.quote_seconds or 20) then
        q = nil -- run out: the purchase fails
      end
      -- what this confirmation will cost if it goes through (for tests that compare it with what the
      -- button showed when it was pressed)
      server.last_confirm_total = q and q.id == id and q.quantity == quantity and q.total or nil
      quote = nil
      later(function()
        if not q or q.id ~= id or q.quantity ~= quantity then
          env.fire('COMMODITY_PURCHASE_FAILED')
          return
        end
        local left = quantity
        for _, l in ipairs(sorted(id)) do
          if not l.own and left > 0 then
            local n = math.min(left, l.quantity)
            l.quantity = l.quantity - n
            left = left - n
          end
        end
        server.money = server.money - q.total
        table.insert(server.purchases, {id = id, quantity = quantity, total = q.total})
        env.fire('COMMODITY_PURCHASE_SUCCEEDED')
      end)
    end)
    set(C, 'CancelCommoditiesPurchase', function() quote = nil end)

    -- buying (or bidding on) one auction of an item by its auction ID
    set(C, 'PlaceBid', function(auction_id, amount)
      sent('bid ' .. auction_id .. ' ' .. amount)
      later(function()
        local a = auctions[auction_id]
        if not a or a.listing.quantity <= 0 or a.listing.own then
          env.fire('AUCTION_HOUSE_SHOW_ERROR', G.Enum.AuctionHouseError.ItemNotFound)
          return
        end
        a.listing.quantity = a.listing.quantity - 1
        a.listing.auction_id = nil -- what is left of the row goes on under a new ID
        auctions[auction_id] = nil
        server.money = server.money - amount
        table.insert(server.purchases, {id = a.id, auction_id = auction_id, total = amount})
        env.fire('AUCTION_HOUSE_PURCHASE_COMPLETED', auction_id)
      end)
    end)

    -- your own auctions (the Auctions tab): every listing of yours is one auction. Asked for with
    -- QueryOwnedAuctions and answered later; a cancel is answered later too and takes the auction
    -- off the house. server.cancels records the auction IDs the addon asked to cancel.
    local owned = {}
    server.cancels = server.cancels or {}
    set(C, 'QueryOwnedAuctions', function()
      sent('owned')
      later(function()
        owned = {}
        for id, list in pairs(server.listings) do
          for _, l in ipairs(list) do
            if l.own and l.quantity > 0 then
              local auction_id = auction_id_of(l)
              auctions[auction_id] = {id = id, listing = l}
              table.insert(owned, {
                auctionID = auction_id, itemKey = server:key(id, l.version),
                -- as seen on Forever: no link for trade goods, gear has one
                itemLink = not server.items[id].commodity and server:link(id, l.version) or nil,
                status = G.Enum.AuctionStatus.Active, quantity = l.quantity, timeLeftSeconds = 40000,
                buyoutAmount = l.price > 0 and l.price or nil, bidAmount = nil, bidder = nil,
              })
            end
          end
        end
        table.sort(owned, function(a, b) return a.auctionID < b.auctionID end)
        env.fire('OWNED_AUCTIONS_UPDATED')
      end)
    end)
    set(C, 'GetNumOwnedAuctions', function() return #owned end)
    set(C, 'GetOwnedAuctionInfo', function(i) return owned[i] end)
    set(C, 'CanCancelAuction', function(auction_id)
      local a = auctions[auction_id]
      return a ~= nil and a.listing.own == true and a.listing.quantity > 0
    end)
    set(C, 'GetCancelCost', function() return 0 end)
    set(C, 'CancelAuction', function(auction_id)
      sent('cancel ' .. auction_id)
      table.insert(server.cancels, auction_id)
      later(function()
        local a = auctions[auction_id]
        if not a or not a.listing.own or a.listing.quantity <= 0 then
          env.fire('AUCTION_HOUSE_SHOW_ERROR', G.Enum.AuctionHouseError.ItemNotFound)
          return
        end
        a.listing.quantity = 0
        env.fire('AUCTION_CANCELED', auction_id)
      end)
    end)

    -- the answers arrive on a later tick, after every other frame has had its update
    local frame = G.CreateFrame('Frame')
    frame:SetScript('OnUpdate', deliver)
    server.frame = frame
  end

  function server:restore()
    if self.frame then self.frame:Hide(); self.frame:SetScript('OnUpdate', nil) end
    for i = #saved, 1, -1 do rawset(saved[i][1], saved[i][2], saved[i][3]) end
    saved, due, results, browse, quote, auctions = {}, {}, {}, nil, nil, {}
    browse_rest = nil
  end

  -- an answer the server still owes
  function server:pending() return #due end

  return server
end
