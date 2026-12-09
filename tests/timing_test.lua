-- auxForever tests: what players do while the auction house is still answering (2026-10-18).
--
-- Run by load_test.lua with the slow auction house of tests/slow_server.lua. Each test plays out
-- what a player does, click by click, while answers arrive a second later, and checks what the
-- addon finally sent to the auction house (the price posted, the amount bought), not only what it
-- shows.

return function(env)
  local G, check, try, addon, dir = env.G, env.check, env.try, env.addon, env.dir
  local rawset = env.rawset -- a nil puts back what a swapped field held (load_test.lua)
  local new_server = dofile(dir .. 'slow_server.lua')

  local function module(name)
    return loadstring("select(2, ...) '" .. name .. "'; return _M")('auxForever', addon)
  end
  local aux = loadstring("select(2, ...) 'aux.test.timing'; return require 'aux'")('auxForever', addon)
  local money = loadstring("select(2, ...) 'aux.test.timing'; return require 'aux.util.money'")('auxForever', addon)

  -- a player typing into an edit box: focus, one key at a time, then Enter (which ends the focus)
  local function type_into(box, text)
    box.__scripts.OnEditFocusGained(box)
    if text == '' then -- the old text selected and deleted
      box:SetText('')
      box.__scripts.OnTextChanged(box, true)
    end
    for i = 1, #text do
      box:SetText(text:sub(1, i))
      box.__scripts.OnTextChanged(box, true)
    end
    box.__scripts.OnEnterPressed(box)
    box.__scripts.OnEditFocusLost(box)
    box.__scripts.OnTextChanged(box, false)
  end

  -- the Post tab with a bag of Rough Stone (Sarrath's item, FB-021) and listings at 7c and 8c
  local function post_setup(server, opts)
    opts = opts or {}
    local post = module 'aux.tabs.post'
    server.items[2835] = {name = 'Rough Stone', commodity = true, vendor = 1}
    server.items[7001] = {name = 'Sword', commodity = false, vendor = 100}
    server.listings[2835] = {{price = 7, quantity = 40}, {price = 8, quantity = 25}}
    server.listings[7001] = {{price = 20000, quantity = 1}, {price = 25000, quantity = 1}}
    server.bag = {{id = 2835, count = 20}, {id = 7001, count = 1}}
    server:install()
    -- the quantity boxes and the duration keep what is set (the stubs return a fixed number)
    for _, box in ipairs{post.stack_size_input, post.stack_count_input} do
      local n = 1
      rawset(box, 'SetNumber', function(self, v) n = math.max(0, math.min(v, self.max_value or v)) end)
      rawset(box, 'GetNumber', function() return n end)
    end
    rawset(post.duration_dropdown, 'GetIndex', function() return 2 end)
    post.set_undercut_mode(opts.undercut or false)
    aux.set_tab(3) -- Search 1, Sniper 2, Post 3
    return post
  end

  -- a click on Post, as in the game: a faded Post button takes no clicks. The addon fades it when
  -- it has a reason (validate_parameters, five times a second).
  local function click_post(post)
    post.validate_parameters()
    if post.selected_item and not post.disabled_reason() then
      post.post_button.__scripts.OnClick(post.post_button)
      return true
    end
    return false
  end

  local function post_teardown(server, post)
    aux.set_tab(1)
    post.set_undercut_mode(false)
    for _, box in ipairs{post.stack_size_input, post.stack_count_input} do
      rawset(box, 'SetNumber', nil); rawset(box, 'GetNumber', nil)
    end
    rawset(post.duration_dropdown, 'GetIndex', nil)
    server:restore()
  end

  local function listings_in(post)
    -- what the player sees: the status bar turns gold once the listings are in
    return function() return aux.status_bar.done and post.selected_item and post.selected_item.key == '2835:0' end
  end

  -- FB-021 (sarrathsilentstrider, 2026-10-18): "Rough Stone is on the AH for 7c and I am trying to
  -- post it for 5c and AUX will not let me. 6c is fine, but I cannot do 5c."
  try('timing: FB-021 a price typed after the listings are in is posted', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    check('FB-021: the listings arrive', server:wait(listings_in(post), 50))
    server:ticks(3)
    check('FB-021: starts at the lowest listing, 7c', post.get_unit_buyout_price() == 7)
    type_into(post.unit_buyout_price_input, '5c')
    server:ticks(5)
    check('FB-021: the typed 5c is kept', post.get_unit_buyout_price() == 5)
    click_post(post)
    server:ticks(15)
    local sent = server.posts[1]
    check('FB-021: 5c is what the auction house receives', sent and sent.unit_price == 5)
    post_teardown(server, post)
  end)

  try('timing: FB-021 a price typed while the listings load is kept', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    server:ticks(2) -- the listings are still on their way
    check('FB-021: still waiting for the listings', not aux.status_bar.done)
    type_into(post.unit_buyout_price_input, '5c')
    check('FB-021: the listings arrive', server:wait(listings_in(post), 50))
    server:ticks(5)
    check('FB-021: a price typed before the listings arrived is not replaced', post.get_unit_buyout_price() == 5)
    click_post(post)
    server:ticks(15)
    local sent = server.posts[1]
    check('FB-021: and 5c is what is posted', sent and sent.unit_price == 5)
    post_teardown(server, post)
  end)

  try('timing: FB-021 undercut mode and a typed price', function()
    local server = new_server(env)
    local post = post_setup(server, {undercut = true})
    post.select_item('2835:0')
    check('FB-021: the listings arrive', server:wait(listings_in(post), 50))
    server:ticks(3)
    check('FB-021: undercut starts one copper below, 6c', post.get_unit_buyout_price() == 6)
    type_into(post.unit_buyout_price_input, '5c')
    server:ticks(5)
    check('FB-021: undercut mode keeps a typed 5c', post.get_unit_buyout_price() == 5)
    click_post(post)
    server:ticks(15)
    local sent = server.posts[1]
    check('FB-021: undercut mode posts the typed 5c', sent and sent.unit_price == 5)
    post_teardown(server, post)
  end)

  -- FB-021 follow-up: until the listings are in, the price shown is the one remembered from the
  -- last visit. Post waits for the listings unless the player typed a price.
  try('timing: Post waits for the listings', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    post.set_unit_buyout_price(3000) -- remembered from an earlier visit
    server:ticks(1)
    post.validate_parameters()
    check('post waits: says it is reading the listings', post.disabled_reason() == 'Reading the listings...')
    click_post(post)
    server:ticks(2)
    check('post waits: nothing posted at the old price', #server.posts == 0)
    check('post waits: the listings arrive', server:wait(listings_in(post), 50))
    server:ticks(3)
    post.validate_parameters()
    check('post waits: then Post is ready at the lowest listing', post.disabled_reason() == nil and post.get_unit_buyout_price() == 7)
    click_post(post)
    server:ticks(15)
    check('post waits: and posts at 7c', server.posts[1] and server.posts[1].unit_price == 7 and #server.posts == 1)
    post_teardown(server, post)
  end)

  try('timing: a typed price can be posted before the listings arrive', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    server:ticks(1)
    type_into(post.unit_buyout_price_input, '6c')
    post.validate_parameters()
    check('typed early: Post is ready', post.disabled_reason() == nil)
    click_post(post)
    server:ticks(30)
    check('typed early: posts the typed 6c', server.posts[1] and server.posts[1].unit_price == 6)
    post_teardown(server, post)
  end)

  -- buying a trade good from the buy bar: the price is asked first, then confirmed by itself when
  -- it is no higher than the button showed (one click since 0.8.2.1 build 7), each answered a
  -- second later. What the server charged is checked, not only what the bar says.
  local function buy_setup(server)
    local bar = module 'aux.gui.buy_bar'
    server.items[2589] = {name = 'Linen Cloth', commodity = true, max_stack = 200}
    server.listings[2589] = {{price = 6, quantity = 6}, {price = 7, quantity = 100}}
    server:install()
    local bought
    local function tiers()
      local list = {}
      for _, l in ipairs(server.listings[2589]) do
        if l.quantity > 0 then table.insert(list, {count = l.quantity, commodity_unit_price = l.price}) end
      end
      return list
    end
    bar.show_commodity{item_id = 2589, name = 'Linen Cloth', max_stack = 20, tiers = tiers,
      on_success = function(n) bought = n end, on_refresh = function() end}
    server:ticks(1)
    -- the bar starts at 1 since 0.8.2.2 (FB-050); these tests buy the stack of 20
    bar.chips[4]:Click()
    -- and past the second Buy rests after the purchase of the test before
    server:ticks(11)
    return bar, function() return bought end, function() bought = nil end
  end

  local function plain(t) return ((t or ''):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''):gsub('FONT_COLOR_CODE_CLOSE', '')) end

  try('timing: buying a trade good, answered a second later', function()
    local server = new_server(env)
    local bar, bought = buy_setup(server)
    check('buy: the stack button picks 20', bar.primary_label():find('^Buy 20 for') ~= nil)
    bar.primary_click()
    bar.primary_click() -- a second click while the price is asked does nothing
    check('buy: one price request', #server.requests == 1)
    check('buy: the price arrives and is confirmed with no second click', server:wait(function() return bar.primary_label():find('^Buying') end, 30))
    bar.primary_click() -- clicks while buying buy nothing more
    check('buy: the purchase arrives', server:wait(function() return bought() end, 30))
    check('buy: bought once, 20 for 1s 34c', #server.purchases == 1 and server.purchases[1].quantity == 20 and server.purchases[1].total == 134)
    server:restore()
    bar.clear()
  end)

  -- 0.8.2.2 (FB-051, Tremulent: "sometimes getting double buys"): the habit of Buy, then Confirm.
  -- On a quick server the first click has bought before the second one lands
  try('timing: FB-051 a second click just after a purchase', function()
    local server = new_server(env)
    server.delay = .2
    local bar, bought, forget = buy_setup(server)
    bar.primary_click()
    check('double: the purchase arrives', server:wait(function() return bought() end, 30))
    forget()
    bar.primary_click() -- the second click of the old Buy, Confirm
    server:ticks(20)
    check('double: the second click bought nothing', #server.purchases == 1 and not bought())
    bar.primary_click() -- two seconds later, a purchase the player means
    check('double: a click a moment later buys again', server:wait(function() return bought() end, 30) and #server.purchases == 2)
    server:restore()
    bar.clear()
  end)

  -- 0.8.2.2 (FB-049, Tyler): with Confirm before buying on, nothing reaches the server until the
  -- second click, and then only the price the Confirm button showed
  try('timing: FB-049 Confirm before buying', function()
    local server = new_server(env)
    aux.account_data.buy_confirm = true
    local bar, bought = buy_setup(server)
    bar.primary_click()
    check('confirm: Confirm shows the price', server:wait(function() return bar.primary_label():find('^Confirm') end, 30))
    server:ticks(20)
    check('confirm: nothing bought while Confirm waits', #server.purchases == 0)
    bar.primary_click()
    check('confirm: the second click buys', server:wait(function() return bought() end, 30))
    check('confirm: 20 for 1s 34c, once', #server.purchases == 1 and server.purchases[1].quantity == 20 and server.purchases[1].total == 134)
    aux.account_data.buy_confirm = false
    server:restore()
    bar.clear()
  end)

  try('timing: someone buys the cheap ones while the price is asked', function()
    local server = new_server(env)
    local bar, bought = buy_setup(server)
    bar.primary_click()
    server.listings[2589][1].quantity = 0 -- the 6 at 6c sell to someone else meanwhile
    server:ticks(30)
    check('buy: a higher price is never confirmed', #server.purchases == 0 and not bought())
    local l1 = plain(bar.lines())
    check('buy: says the price went up', l1:find('price went up', 1, true) ~= nil)
    server:restore()
    bar.clear()
  end)

  -- a purchase the server confirms after the bar stopped waiting (10 seconds) still went through:
  -- the bar must not say "Nothing was bought", or the player may buy again
  try('timing: a purchase that is answered late', function()
    local server = new_server(env)
    local bar, bought = buy_setup(server)
    bar.primary_click()
    server.delay = 12 -- the price comes back in a second; the purchase, sent then, takes 12
    server:wait(function() return bar.primary_label():find('^Buying') end, 30)
    server:ticks(110) -- 11 seconds: the bar has stopped waiting, the server has not answered yet
    local l1, l2 = bar.lines()
    check('late buy: does not say nothing was bought', not plain(l2):find('Nothing was bought', 1, true))
    check('late buy: says it may still go through', (plain(l1) .. ' ' .. plain(l2)):find('may still', 1, true) ~= nil)
    server:ticks(20)
    check('late buy: it did go through', #server.purchases == 1)
    server:restore()
    bar.clear()
  end)

  -- gear from the Search tab: a search, a click on a row, Buy; the auction house answers later
  local function gear_setup(server)
    local search = module 'aux.tabs.search'
    local bar = module 'aux.gui.buy_bar'
    server.items[7001] = {name = 'Sword', commodity = false}
    server.listings[7001] = {{price = 20000, quantity = 2}, {price = 25000, quantity = 1}}
    server:install()
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    local before = search.current_search()
    search.search_box:SetText('sword/exact')
    search.execute(nil, false)
    server:wait(function() local s = search.current_search(); return s and s.complete and #s.records > 0 end, 100)
    local s = search.current_search()
    local cheapest
    for _, r in ipairs(s.records) do
      if not cheapest or r.buyout_price < cheapest.buyout_price then cheapest = r end
    end
    s.table:SetSelectedRecord(cheapest) -- the player clicks its row
    server:ticks(1)
    return search, bar, cheapest
  end

  try('timing: buying gear from a search, answered a second later', function()
    local server = new_server(env)
    local search, bar, record = gear_setup(server)
    check('gear: the search found the sword', record and record.buyout_price == 20000)
    check('gear: the bar shows its price', bar.primary_label():find('^Buy for') ~= nil)
    bar.primary_click()
    bar.primary_click() -- a second click before the answer buys nothing more
    server:ticks(20)
    check('gear: bought one, at the price shown', #server.purchases == 1 and server.purchases[1].total == 20000)
    server:ticks(80) -- the row of identical auctions is read again after a purchase
    check('gear: the next one at that price is ready', record.auction_count == 1 and not record.syncing)
    search.frame:Hide()
    server:restore()
    bar.clear()
  end)

  -- aux stops waiting for a purchase after 5 seconds; one answered later still went through
  try('timing: buying gear, answered late', function()
    local server = new_server(env)
    local search, bar = gear_setup(server)
    server.delay = 7
    bar.primary_click()
    server:ticks(55)
    local l1, l2 = bar.lines()
    check('late gear buy: says it may still go through', (plain(l1) .. ' ' .. plain(l2)):find('may still', 1, true) ~= nil)
    server:ticks(30)
    check('late gear buy: it did go through', #server.purchases == 1)
    search.frame:Hide()
    server:restore()
    bar.clear()
  end)

  -- after buying one of several identical auctions, aux reads that item again. It used to stop
  -- any search running at that moment, so a search the player started right after buying was cut
  -- off without a word.
  try('timing: a search started right after buying gear finishes', function()
    local server = new_server(env)
    local search, bar = gear_setup(server)
    server.items[2589] = {name = 'Linen Cloth', commodity = true, max_stack = 200}
    server.listings[2589] = {{price = 6, quantity = 50}}
    bar.primary_click()
    server:ticks(12) -- bought; aux is reading the sword's listings again
    search.search_box:SetText('linen cloth/exact')
    search.execute(nil, false)
    local done = server:wait(function()
      local s = search.current_search()
      return s and s.complete and s.filter_string == 'linen cloth/exact'
    end, 150)
    local s = search.current_search()
    check('search after buying: it finishes', done)
    check('search after buying: it found the linen', s and #s.records > 0 and s.records[1].item_id == 2589)
    server:ticks(80)
    search.frame:Hide()
    server:restore()
    bar.clear()
  end)

  -- leaving the Post tab while a post waits for its answer, and the answer never comes: the Post
  -- tab must not stay on "Posting..." when the player comes back
  try('timing: leaving the Post tab during a post that is never answered', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    server:wait(listings_in(post), 50)
    server:ticks(3)
    server.delay = 1000 -- the auction house never answers
    check('left mid-post: posted', click_post(post))
    aux.set_tab(1)
    server:ticks(700) -- 70 seconds on another tab
    server.delay = 1
    aux.set_tab(3)
    post.select_item('2835:0')
    server:wait(listings_in(post), 50)
    server:ticks(3)
    post.validate_parameters()
    check('left mid-post: Post works again', post.disabled_reason() == nil)
    post_teardown(server, post)
  end)

  -- the Sniper: a round reads the item list, then opens each item that looks like a deal (one
  -- request each). Clicking a deal stops the round; the items it had not opened yet must be opened
  -- in a later round, or those deals are never found until their price changes.
  -- 0.8.2 build 7 (H-010): the rounds go on while a trade good is selected. Buy clicked in the
  -- middle of a round: the round stops before the price is asked, the purchase is the amount shown
  -- at or below the price shown, and the rounds go on after it.
  -- 0.8.2.2 (FB-055, Tyler): the Sniper's item list leaves gray items out (they are never a deal),
  -- so each round asks for fewer pages of the list
  try('timing: FB-055 the Sniper does not ask for gray items', function()
    local server = new_server(env)
    local sniper = module 'aux.tabs.sniper'
    server.items[9301] = {name = 'Snipe Cloth', commodity = true, vendor = 50, max_stack = 20, quality = 1}
    server.listings[9301] = {{price = 60, quantity = 5}}
    server.items[9302] = {name = 'Broken Tooth', commodity = true, vendor = 50, max_stack = 20, quality = 0}
    server.listings[9302] = {{price = 60, quantity = 5}}
    server:install()
    sniper.clear_deals()
    aux.set_tab(2) -- Search 1, Sniper 2
    local r0 = sniper.round
    sniper.start()
    check('grays: a round ends', server:wait(function() return sniper.round > r0 end, 300))
    check('grays: the gray item is not on the list, the common one is', sniper.last_count == 1)
    sniper.stop()
    aux.set_tab(1)
    server:restore()
  end)

  try('timing: Sniper buys a selected trade good while a round runs', function()
    local server = new_server(env)
    local sniper = module 'aux.tabs.sniper'
    local bar = module 'aux.gui.buy_bar'
    server.items[9101] = {name = 'Heavy Leather', commodity = true, vendor = 50, max_stack = 20}
    server.listings[9101] = {{price = 20, quantity = 5}, {price = 60, quantity = 40}}
    for i = 1, 3 do
      server.items[9110 + i] = {name = 'Other ' .. i, commodity = true, vendor = 50, max_stack = 20}
      server.listings[9110 + i] = {{price = 60, quantity = 5}}
    end
    server:install()
    aux.account_data.sniper_profit = 1
    sniper.clear_deals()
    aux.set_tab(2) -- Search 1, Sniper 2
    sniper.start()
    local deal
    check('sniper buy: the deal is found', server:wait(function()
      for _, d in ipairs(sniper.deals) do if d.item_id == 9101 then deal = d end end
      return deal ~= nil
    end, 200))
    deal.deal_read_at = G.GetTime()
    sniper.listing:SetSelectedRecord(deal)
    check('sniper buy: a round runs while it is selected', server:wait(function() return sniper.active end, 200))
    server:ticks(3)
    check('sniper buy: the bar offers the 5 below vendor price', bar.primary_label():find('^Buy 5 for') ~= nil)
    check('sniper buy: the round still runs when Buy is clicked', sniper.active)
    local before = #server.requests
    bar.primary_click()
    check('sniper buy: the price arrives and is bought with the one click', server:wait(function() return bar.primary_label():find('^Buying') end, 30))
    check('sniper buy: the round stopped for it', not sniper.active)
    check('sniper buy: the purchase arrives', server:wait(function() return #server.purchases > 0 end, 30))
    check('sniper buy: 5 bought for 1s, no more than shown', #server.purchases == 1 and server.purchases[1].quantity == 5 and server.purchases[1].total == 100)
    local between = {}
    for i = before + 1, #server.requests do table.insert(between, server.requests[i]) end
    check('sniper buy: nothing else was sent between the price and the purchase', table.concat(between, ', ') == 'quote 9101 5, confirm 9101 5')
    local r = sniper.round
    check('sniper buy: the rounds go on after it', server:wait(function() return sniper.round > r end, 300))
    sniper.listing:SetSelectedRecord()
    sniper.stop()
    aux.account_data.sniper_profit = 500
    sniper.clear_deals()
    bar.clear()
    aux.set_tab(1)
    server:restore()
  end)

  try('timing: Sniper items not yet opened when a round stops are opened later', function()
    local server = new_server(env)
    local sniper = module 'aux.tabs.sniper'
    for i = 1, 4 do
      server.items[9000 + i] = {name = 'Thing ' .. i, commodity = false, vendor = 5000}
      server.listings[9000 + i] = {{price = 1000, quantity = 1}}
    end
    server:install()
    sniper.clear_deals()
    aux.set_tab(2) -- Search 1, Sniper 2
    sniper.start()
    check('sniper: a first deal is found', server:wait(function() return #sniper.deals >= 1 end, 100))
    server:ticks(6)
    check('sniper: not all found yet', #sniper.deals < 4)
    sniper.listing:SetSelectedRecord(sniper.deals[1]) -- the player clicks it; the round stops
    server:ticks(30)
    sniper.listing:SetSelectedRecord() -- and lets go of it; the rounds go on
    check('sniper: the other deals are found in a later round', server:wait(function() return #sniper.deals >= 4 end, 300))
    sniper.stop()
    sniper.clear_deals()
    aux.set_tab(1)
    server:restore()
  end)

  -- a bag change that has nothing to do with the post (loot, a quest item) while the post waits for
  -- its answer: aux must not say "Not posted" and let Post be clicked again before the answer
  try('timing: an unrelated bag change while a post waits', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    server:wait(listings_in(post), 50)
    server:ticks(3)
    post.stack_count_input:SetNumber(5)
    check('bag change: posted', click_post(post))
    server:ticks(2)
    env.fire('BAG_UPDATE', 1) -- something else changed in another bag
    server:ticks(2)
    post.validate_parameters()
    check('bag change: still waiting for the answer', post.disabled_reason() == 'Posting...')
    server:ticks(20)
    check('bag change: posted once', #server.posts == 1)
    local shown = plain(post.post_message.__text)
    check('bag change: says it was posted', shown:find('Posted 5', 1, true) ~= nil)
    post_teardown(server, post)
  end)

  -- the auction house closed in the middle of a post and of a purchase, then opened again:
  -- nothing may stay stuck
  try('timing: closing the auction house mid-post and mid-purchase', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('2835:0')
    server:wait(listings_in(post), 50)
    server:ticks(3)
    post.stack_count_input:SetNumber(5)
    check('closed mid-post: posted', click_post(post))
    env.fire('AUCTION_HOUSE_CLOSED')
    server:ticks(30)
    check('closed mid-post: the post still went through', #server.posts == 1 and server:bag_count(2835) == 15)
    env.fire('AUCTION_HOUSE_SHOW')
    server:ticks(2)
    aux.set_tab(3)
    post.select_item('2835:0')
    server:wait(listings_in(post), 50)
    server:ticks(3)
    post.validate_parameters()
    check('closed mid-post: Post works after opening again', post.disabled_reason() == nil)
    post_teardown(server, post)

    server = new_server(env)
    local bar, bought = buy_setup(server)
    bar.primary_click()
    env.fire('AUCTION_HOUSE_CLOSED')
    server:ticks(20)
    check('closed mid-quote: nothing bought', #server.purchases == 0)
    env.fire('AUCTION_HOUSE_SHOW')
    server:ticks(2)
    server:restore()
    server = new_server(env)
    bar, bought = buy_setup(server)
    bar.primary_click()
    check('closed mid-quote: a new price arrives after opening again', server:wait(function() return bar.primary_label():find('^Buying') end, 30))
    check('closed mid-quote: and the purchase goes through', server:wait(function() return bought() end, 30))
    server:restore()
    bar.clear()
    aux.set_tab(1)
  end)

  -- gear with an empty starting bid and a typed buyout: Blizzard's sell frame posts it as buyout
  -- only. aux asked for a price instead (and would have sent a 1s bid). Same kind as FB-021: a rule
  -- the game does not have.
  try('timing: gear with only a buyout can be posted', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('7001:0')
    check('buyout only: the listings arrive', server:wait(function() return aux.status_bar.done and post.selected_item and post.selected_item.key == '7001:0' end, 80))
    server:ticks(3)
    type_into(post.unit_start_price_input, '')
    type_into(post.unit_buyout_price_input, '1g 90s')
    post.validate_parameters()
    check('buyout only: Post is ready', post.disabled_reason() == nil)
    check('buyout only: the note says so', plain(post.price_note_text()):find('No starting bid', 1, true) ~= nil)
    click_post(post)
    server:ticks(20)
    local sent = server.posts[1]
    check('buyout only: posted with no bid at 1g 90s', sent and sent.bid == nil and sent.buyout == 19000)
    post_teardown(server, post)
  end)

  -- 0.8.2.1 build 7 (FB-044, reported by sarrathsilentstrider: "I was not able to sell a level 3
  -- white axe on the AH for 1s 89c"): gear is posted at the copper price typed, and undercut mode
  -- goes 1 copper below a gear listing
  try('timing: gear is posted at a copper price', function()
    local server = new_server(env)
    local post = post_setup(server)
    post.select_item('7001:0')
    check('copper gear: the listings arrive', server:wait(function() return aux.status_bar.done and post.selected_item and post.selected_item.key == '7001:0' end, 80))
    server:ticks(3)
    type_into(post.unit_start_price_input, '')
    type_into(post.unit_buyout_price_input, '1s 89c')
    post.validate_parameters()
    check('copper gear: Post is ready', post.disabled_reason() == nil)
    click_post(post)
    server:ticks(20)
    local sent = server.posts[1]
    check('copper gear: posted at 1s 89c, not 1s (' .. tostring(sent and sent.buyout) .. ')', sent and sent.buyout == 189)
    post_teardown(server, post)
  end)

  -- gear versions (0.8): a Medicine Staff of the Wolf in the bags, and on the auction house
  -- cheaper staffs with other endings. The Post tab prices and posts the Wolf against Wolf listings
  -- only, as Blizzard's Sell window does; before, every ending looked alike to aux (the link's
  -- suffix field is empty on Forever, seen 2026-10-20) and the Wolf was priced at an Arcane
  -- Protection staff's price.
  try('timing: gear is posted against its own ending', function()
    local server = new_server(env)
    local post = module 'aux.tabs.post'
    server.items[4575] = {name = 'Medicine Staff', commodity = false, vendor = 1487,
      versions = {[101] = 'of the Bandit', [102] = 'of Arcane Protection', [103] = 'of Arcane Protection', [104] = 'of the Wolf', [105] = 'of the Whale', [106] = 'of the Wolf'}}
    -- an item nobody sells at all
    server.items[4576] = {name = 'Sturdy Stick', commodity = false, vendor = 100}
    -- the Wolf is the last version the auction house lists (Tyler, build 4: Merc Sword of Agility
    -- had 4 listed, but the Post tab found none when another ending came first)
    server.listings[4575] = {
      {price = 11500, quantity = 1, version = 101},
      {price = 11000, quantity = 1, version = 102},
      {price = 11500, quantity = 1, version = 103},
      {price = 15000, quantity = 1, version = 104},
      -- a second version of the same name, read after the first and cheaper: the Post tab must read
      -- every version (Tyler, build 5: "the numbers dont add up")
      {price = 14000, quantity = 1, version = 106},
    }
    server.bag = {{id = 4575, count = 1, version = 104}, {id = 4575, count = 1, version = 101}, {id = 4575, count = 1, version = 105}, {id = 4576, count = 1}}
    server:install()
    -- a usual price of its own, so a price taken from it cannot pass for the Wolf listing's (it did
    -- in build 3: the listings were never shown and the usual price happened to match)
    local h = module 'aux.core.history'
    h.write_record('4575:of the wolf', {day = h.today(), points = {{day = h.today() - 1, value = 21000}}})
    -- the quantity boxes and the duration keep what is set, as in post_setup
    for _, box in ipairs{post.stack_size_input, post.stack_count_input} do
      local n = 1
      rawset(box, 'SetNumber', function(self, v) n = math.max(0, math.min(v, self.max_value or v)) end)
      rawset(box, 'GetNumber', function() return n end)
    end
    rawset(post.duration_dropdown, 'GetIndex', function() return 2 end)
    post.set_undercut_mode(false)
    aux.set_tab(3)
    server:ticks(2)
    post.select_item('4575:of the bandit')
    check('gear: the Bandit staff is its own item in the bag list', post.selected_item and post.selected_item.key == '4575:of the bandit')
    local requests_before = #server.requests
    post.select_item('4575:of the wolf')
    check('gear: and so is the Wolf staff', post.selected_item and post.selected_item.key == '4575:of the wolf')
    check('gear: each is named with its ending', post.selected_item and post.selected_item.name == 'Medicine Staff of the Wolf')
    check('gear: the listings arrive', server:wait(function() return aux.status_bar.done and post.selected_item and post.selected_item.key == '4575:of the wolf' end, 150))
    server:ticks(3)
    check('gear: priced against the cheapest Wolf of every version, not the cheaper endings', post.get_unit_buyout_price() == 14000)
    -- only the Wolf's own two versions are searched; the other endings' lowest prices come from the
    -- item list (Tyler, build 7: a Merc Sword took about 25 requests)
    local searches = 0
    for i = requests_before + 1, #server.requests do
      if server.requests[i]:find('^search ') then searches = searches + 1 end
    end
    check('gear: only the versions of its own name are searched', searches == 2)
    check('gear: the Wolf listing is shown in the table', plain(post.price_note_text()):find('lowest listing', 1, true) ~= nil)
    click_post(post)
    server:ticks(20)
    local sent = server.posts[1]
    check('gear: the Wolf staff is posted at the Wolf price', sent and sent.version == 104 and sent.buyout == 14000 and #server.posts == 1)
    post.validate_parameters()
    check('gear: the post is over', post.disabled_reason() ~= 'Posting...')
    -- read until the Post tab itself has the listings (the bar can still show the last item's)
    local function read_done(key)
      return function()
        post.validate_parameters()
        return post.selected_item and (not key or post.selected_item.key == key) and post.disabled_reason() ~= 'Reading the listings...' and server:pending() == 0
      end
    end
    -- after a post the Post tab picks the next item and reads it; that read ends first. (Picked
    -- before its item list came back, the late list was taken for the next item's: experiment E7 in
    -- docs/forever-auction-house.md, not yet known to happen in game.)
    server:wait(read_done(nil), 200)
    -- an ending nobody sells: the cheapest other ending is suggested, said as such
    post.select_item('4575:of the whale')
    check('gear: the Whale staff is read', server:wait(read_done('4575:of the whale'), 200))
    server:ticks(3)
    post.validate_parameters()
    check('gear: none of its name for sale: the cheapest other ending is suggested', post.get_unit_buyout_price() == 11000)
    check('gear: and the note says where the price comes from', plain(post.price_note_text()):find('None of this name for sale', 1, true) ~= nil)
    -- nothing of the item for sale at all: it says so
    post.select_item('4576:0')
    check('gear: the stick is read', server:wait(read_done('4576:0'), 200))
    server:ticks(3)
    post.validate_parameters()
    check('gear: none for sale, and it says so', post.disabled_reason() == 'None for sale. Type a price to post.')
    post_teardown(server, post)
  end)

  -- Gemini's review, finding 1 (H-002): one gear name listed under two versions. A full search reads
  -- each version on its own; the day's market of the name must count both, not only the last read.
  -- Reading one version alone afterwards (a Sniper candidate) must not replace that.
  try('timing: the versions of one gear name add up (review H-002, finding 1)', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local h = module 'aux.core.history'
    local scan = loadstring("select(2, ...) 'aux.test.h002t'; return require 'aux.core.scan'")('auxForever', addon)
    server.items[4577] = {name = 'Ritual Belt', commodity = false,
      versions = {[201] = 'of Arcane Protection', [202] = 'of Arcane Protection', [203] = 'of the Owl'}}
    server.listings[4577] = {
      {price = 600, quantity = 2, version = 201},
      {price = 650, quantity = 3, version = 202},
      {price = 900, quantity = 1, version = 203},
    }
    server:install()
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    search.search_box:SetText('ritual belt/exact')
    search.execute(nil, false)
    check('versions: the search finishes', server:wait(function() local s = search.current_search(); return s and s.complete and #s.records > 0 end, 200))
    local _, units = h.today_market('4577:of arcane protection')
    check('versions: both versions of the name counted (2 + 3 units)', units == 5)
    local _, owl = h.today_market('4577:of the owl')
    check('versions: another ending is apart', owl == 1)
    -- one version read alone: today's lowest only, the full view stays
    local done
    local filter_util = loadstring("select(2, ...) 'aux.test.h002t2'; return require 'aux.util.filter'")('auxForever', addon)
    scan.start{type = 'list', quiet = true, queries = filter_util.queries('ritual belt/exact'),
      on_item_list = function() scan.read_item(server:key(4577, 202)); done = true end}
    server:wait(function() return done end, 150)
    check('versions: the one-version read ran', done)
    _, units = h.today_market('4577:of arcane protection')
    check('versions: one version read alone does not replace the full view', units == 5)
    search.frame:Hide()
    server:restore()
  end)

  -- Gemini's release review (H-006, finding 3): a search stopped after one version of an item must
  -- not replace the day's price, read from all its versions, with that one version's
  try('timing: a search stopped between versions keeps the full price (review H-006, finding 3)', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local h = module 'aux.core.history'
    local scan = loadstring("select(2, ...) 'aux.test.h006t'; return require 'aux.core.scan'")('auxForever', addon)
    local filter_util = loadstring("select(2, ...) 'aux.test.h006t2'; return require 'aux.util.filter'")('auxForever', addon)
    server.items[4592] = {name = 'Bandit Boots', commodity = false, versions = {[221] = 'of the Owl', [222] = 'of the Owl'}}
    server.listings[4592] = {{price = 5000, quantity = 1, version = 221}, {price = 1000, quantity = 10, version = 222}}
    server:install()
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    search.search_box:SetText('bandit boots/exact')
    search.execute(nil, false)
    check('stopped: the full search finishes', server:wait(function() local s = search.current_search(); return s and s.complete and #s.records > 0 end, 200))
    local market, units = h.today_market('4592:of the owl')
    check('stopped: both versions counted', units == 11 and market == 1000)
    local stopped
    scan.start{type = 'list', queries = filter_util.queries('bandit boots/exact'),
      on_page_scanned = function() scan.abort() end, on_abort = function() stopped = true end}
    server:wait(function() return stopped end, 150)
    market, units = h.today_market('4592:of the owl')
    check('stopped: the search was stopped after one version', stopped == true)
    check('stopped: the day\'s price is still the one from both versions', units == 11 and market == 1000)
    search.frame:Hide()
    server:restore()
  end)

  -- crates (0.8, FB-020): Alt-click a crate, then another before the first search has its answers.
  -- The search and the bottom bar must be the second crate's, with nothing of the first mixed in.
  try('timing: a second crate clicked while the first is still searching', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local shortcut = module 'aux.core.shortcut'
    server.items[2592] = {name = 'Wool Cloth', commodity = true, max_stack = 200}
    server.items[4306] = {name = 'Silk Cloth', commodity = true, max_stack = 200}
    server.items[2997] = {name = 'Bolt of Woolen Cloth', commodity = true, max_stack = 200}
    server.items[4305] = {name = 'Bolt of Silk Cloth', commodity = true, max_stack = 200}
    server.items[990698] = {name = 'Waylaid Crate: Journeyman Textiles', commodity = false}
    server.items[990711] = {name = 'Waylaid Crate: Journeyman Fabrics', commodity = false}
    server.listings[2592] = {{price = 30, quantity = 60}}
    server.listings[4306] = {{price = 14, quantity = 100}}
    server.listings[2997] = {{price = 90, quantity = 20}}
    server.listings[4305] = {{price = 70, quantity = 30}}
    -- item numbers of their own: crate lists are kept per item, and other tests read real crates
    server:install()
    local lists = {
      [990698] = '- 20 Wool Cloth\n- 40 Silk Cloth',
      [990711] = '- 6 Bolt of Woolen Cloth\n- 10 Bolt of Silk Cloth',
    }
    local real_info, real_alt, was_shown = G.C_TooltipInfo, G.IsAltKeyDown, aux.frame.__shown
    G.C_TooltipInfo = {GetHyperlink = function(link)
      local id = tonumber(link:match('item:(%d+)'))
      return {lines = {{leftText = 'Use: Fill the crate with any bundle from the following list:\n' .. lists[id]}}}
    end}
    G.IsAltKeyDown = function() return true end
    aux.frame.__shown = true
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    shortcut.on_modified_click(server:link(990698))
    -- the first crate's item list is in and its listings are on their way. (Clicked before its item
    -- list arrives, the late list is taken for the second search's: a search engine question, not a
    -- crate one, and whether Forever answers a replaced question is not known; status.md, 2026-10-20.)
    server:ticks(12)
    check('crates: the first search is still running', not search.current_search().complete)
    shortcut.on_modified_click(server:link(990711))
    local fabrics = 'bolt of woolen cloth/exact;bolt of silk cloth/exact'
    local done = server:wait(function()
      local s = search.current_search()
      return s and s.complete and s.filter_string == fabrics
    end, 200)
    local s = search.current_search()
    check('crates: the second search finishes', done)
    check('crates: it is the second crate', s and s.recipe and s.recipe.name == 'Journeyman Fabrics')
    search.update_results_summary(true)
    local summary = plain(search.recipe_label.__text)
    check('crates: the bottom bar prices the second crate', summary:find('Journeyman Fabrics', 1, true) and summary:find('6 Bolt of Woolen Cloth  5s 40c', 1, true) ~= nil)
    check('crates: nothing of the first crate in it', not summary:find('Wool Cloth ', 1, true) and not summary:find('Textiles', 1, true))
    G.C_TooltipInfo, G.IsAltKeyDown, aux.frame.__shown = real_info, real_alt, was_shown
    server:ticks(40)
    search.frame:Hide()
    server:restore()
  end)

  -- gamepad (gamepad.lua, contributed by nokkty): Y presses Post. It must obey a faded Post as a
  -- click does: nothing while the listings load, and one post for two quick presses.
  try('timing: gamepad Y on the Post tab', function()
    local server = new_server(env)
    local post = post_setup(server)
    local aux_frame = module('aux').frame
    local real = {G.SetOverrideBindingClick, G.ClearOverrideBindings, G.InCombatLockdown}
    G.SetOverrideBindingClick, G.ClearOverrideBindings, G.InCombatLockdown = function() end, function() end, function() return false end
    G.InputUtil = {IsGamepadUIEnabled = function() return true end}
    aux_frame:Hide(); aux_frame:Show()
    aux.set_tab(3)
    -- as in the game: Post is faded while the addon has a reason (the harness's IsEnabled is always true)
    rawset(post.post_button, 'IsVisible', function() return true end)
    rawset(post.post_button, 'IsEnabled', function() return post.selected_item ~= nil and not post.disabled_reason() end)
    rawset(post.post_button, 'Click', function(self) self.__scripts.OnClick(self) end)
    local function y() post.validate_parameters(); local b = G.auxForeverPadY; b.__scripts.OnClick(b) end

    post.select_item('2835:0')
    post.set_unit_buyout_price(3000) -- remembered from an earlier visit
    server:ticks(1)
    y()
    server:ticks(2)
    check('pad Y: nothing posted while the listings load', #server.posts == 0)
    check('pad Y: the listings arrive', server:wait(listings_in(post), 50))
    server:ticks(3)
    y(); y()
    server:ticks(15)
    check('pad Y: two quick presses post once, at the lowest listing', #server.posts == 1 and server.posts[1].unit_price == 7)

    rawset(post.post_button, 'IsVisible', nil); rawset(post.post_button, 'IsEnabled', nil); rawset(post.post_button, 'Click', nil)
    aux_frame:Hide()
    G.SetOverrideBindingClick, G.ClearOverrideBindings, G.InCombatLockdown = real[1], real[2], real[3]
    G.InputUtil = nil
    aux_frame:Show()
    post_teardown(server, post)
  end)

  -- Outside review of 2026-11-10 (docs/reviews/2026-11-10-outside-review.md), 0.8.2.1.
  -- R-01: a Sniper round the auction house does not answer saw nothing, and marked every deal gone.
  -- R-02: a list that arrived only in part did the same to the deals past its end.
  -- Gone deals stayed gone: an item is opened again only when its lowest price changes.
  try('timing: R-01 R-02 a Sniper round without the whole item list keeps the deals', function()
    local server = new_server(env)
    local sniper = module 'aux.tabs.sniper'
    for i = 1, 3 do
      server.items[9200 + i] = {name = 'Quiet Thing ' .. i, commodity = false, vendor = 5000}
      server.listings[9200 + i] = {{price = 1000, quantity = 1}}
    end
    server:install()
    sniper.clear_deals()
    sniper.settings_changed()
    aux.set_tab(2) -- Search 1, Sniper 2
    sniper.start()
    check('R-01: the three deals are found', server:wait(function() return #sniper.deals >= 3 end, 300))
    local function gone()
      local n = 0
      for _, d in ipairs(sniper.deals) do if d.deal_gone then n = n + 1 end end
      return n
    end
    local r = sniper.round
    check('R-01: a whole round ends with them still listed', server:wait(function() return sniper.round > r end, 300) and gone() == 0)
    -- the auction house stops answering item lists; aux gives up on one after 20 seconds
    local said = {}
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', function(_, text) table.insert(said, tostring(text)) end)
    server.browse_silent = true
    server:ticks(330)
    check('R-01: an unanswered round leaves every deal as it was', #sniper.deals >= 3 and gone() == 0)
    check('R-01: and says nothing in chat (a quiet scan)', #said == 0)
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', nil)
    server.browse_silent = false
    -- the list arrives one row at a time and the request for more is never answered
    server.page_size, server.more_silent = 1, true
    server:ticks(330)
    check('R-02: a round with part of the list leaves the deals past its end alone', #sniper.deals >= 3 and gone() == 0)
    -- a deal that really sold is still found gone by the next whole round
    server.page_size, server.more_silent = nil, nil
    server.listings[9202] = {}
    check('R-01: a whole round still marks a sold deal gone', server:wait(function() return gone() == 1 end, 400))
    sniper.stop()
    sniper.clear_deals()
    aux.set_tab(1)
    server:restore()
  end)

  -- R-02 on the Post tab: gear is read by name, version by version. When the item list stops before
  -- the versions of the selected name, the Post tab had nothing of that name, called its listings
  -- ready and picked a price from elsewhere.
  try('timing: R-02 the Post tab does not price gear from part of the item list', function()
    local server = new_server(env)
    local post = module 'aux.tabs.post'
    server.items[4585] = {name = 'Cut Staff', commodity = false, vendor = 1487,
      versions = {[201] = 'of the Bandit', [202] = 'of the Bear', [203] = 'of the Wolf'}}
    server.listings[4585] = {
      {price = 11500, quantity = 1, version = 201},
      {price = 11000, quantity = 1, version = 202},
      {price = 15000, quantity = 1, version = 203},
    }
    server.bag = {{id = 4585, count = 1, version = 203}}
    server.page_size, server.more_silent = 2, true -- the Wolf's row is past the cut
    server:install()
    for _, box in ipairs{post.stack_size_input, post.stack_count_input} do
      local n = 1
      rawset(box, 'SetNumber', function(self, v) n = math.max(0, math.min(v, self.max_value or v)) end)
      rawset(box, 'GetNumber', function() return n end)
    end
    rawset(post.duration_dropdown, 'GetIndex', function() return 2 end)
    post.set_undercut_mode(false)
    aux.set_tab(3)
    server:ticks(2)
    post.select_item('4585:of the wolf')
    check('R-02 post: the Wolf staff is selected', post.selected_item and post.selected_item.key == '4585:of the wolf')
    post.set_unit_buyout_price(0)
    local function read_over()
      post.validate_parameters()
      return post.disabled_reason() ~= 'Reading the listings...'
    end
    check('R-02 post: the read ends', server:wait(read_over, 400))
    server:ticks(3)
    post.validate_parameters()
    check('R-02 post: it says the read stopped, not that none are for sale', post.disabled_reason() == 'Reading stopped. Press Refresh, or type a price.')
    check('R-02 post: no price was picked from the part that arrived', post.get_unit_buyout_price() == 0)
    -- Refresh with the whole list: the Wolf listing is found and priced against
    server.page_size, server.more_silent = nil, nil
    post.refresh_button_click()
    check('R-02 post: after Refresh the listings are in', server:wait(function()
      post.validate_parameters()
      return post.get_unit_buyout_price() == 15000
    end, 300))
    post_teardown(server, post)
  end)

  -- R-02 on the Search tab: the search says that items are missing (chat and the results line)
  try('timing: R-02 a search with part of the item list says so', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local scan = module 'aux.core.scan'
    for i = 1, 3 do
      server.items[9300 + i] = {name = 'Partial Cloth ' .. i, commodity = true, vendor = 1}
      server.listings[9300 + i] = {{price = 50, quantity = 10}}
    end
    server.page_size, server.more_silent = 2, true
    server:install()
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    local said = {}
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', function(_, text) table.insert(said, tostring(text)) end)
    search.search_box:SetText('partial cloth')
    search.execute(nil, false)
    check('R-02 search: the search ends', server:wait(function() local s = search.current_search(); return s and s.complete end, 400))
    local s = search.current_search()
    check('R-02 search: it found the part that arrived', #s.records == 2)
    check('R-02 search: the search is marked as missing items', s.incomplete == true)
    local told
    for _, line in ipairs(said) do if line:find(scan.PARTIAL_LIST_TEXT, 1, true) then told = true end end
    check('R-02 search: chat says the list was cut', told)
    check('R-02 search: the results line says so too', plain(search.results_summary(s) or ''):find('some items missing', 1, true) ~= nil)
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', nil)
    -- the same search with the whole list: nothing missing
    server.page_size, server.more_silent = nil, nil
    search.execute(nil, false)
    check('R-02 search: searched again, the whole list arrives', server:wait(function() local t = search.current_search(); return t and t.complete and #t.records == 3 end, 400))
    check('R-02 search: and nothing is said to be missing', not search.current_search().incomplete)
    search.frame:Hide()
    server:restore()
  end)

  -- 0.8.2.1 build 6 (outside review S-08): a row of many sellers at one price keeps FOLD_KEEP real
  -- auctions and counts the rest. The player buys from it again and again, faster than the auction
  -- house answers: every purchase is one auction at the price the button showed, the row's count
  -- follows what is left, and when its kept auctions run low the item is read again, so the player
  -- can buy every last one.
  local set_search = loadstring("select(2, ...) 'aux.tabs.search'; local k, v = select(3, ...); M[k] = v")
  local function fold_setup(server, sellers)
    local search = module 'aux.tabs.search'
    local bar = module 'aux.gui.buy_bar'
    set_search('auxForever', addon, 'FOLD_KEEP', 4)
    set_search('auxForever', addon, 'REFILL_AT', 2)
    server.items[7101] = {name = 'Linen Belt', commodity = false}
    server.listings[7101] = {}
    for i = 1, sellers do table.insert(server.listings[7101], {price = 100, quantity = 1, owner = 'Seller' .. i}) end
    table.insert(server.listings[7101], {price = 150, quantity = 1, owner = 'Dear'})
    server:install()
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    return search, bar
  end
  local function fold_done(search, server, bar)
    set_search('auxForever', addon, 'FOLD_KEEP', 20)
    set_search('auxForever', addon, 'REFILL_AT', 5)
    search.frame:Hide()
    server:restore()
    bar.clear()
  end
  -- the row at a price: its info child in the table
  local function price_row(s, price)
    for _, info_row in ipairs(s.table.rowInfo) do
      for _, child in ipairs(info_row.children) do
        if child.record.buyout_price == price then return child end
      end
    end
  end

  -- the player presses Buy until one purchase goes through (a press the bar does not allow does
  -- nothing; its text can still be the last item's for a moment)
  local function buy_one(server, bar)
    local n = #server.purchases
    for _ = 1, 150 do
      bar.primary_click()
      server:ticks(1)
      if #server.purchases > n then return true end
    end
  end

  try('timing: buying through a row of many sellers', function()
    local server = new_server(env)
    local search, bar = fold_setup(server, 12)
    search.search_box:SetText('linen belt/exact')
    search.execute(nil, false)
    check('S-08 buy: the search ends', server:wait(function() local s = search.current_search(); return s and s.complete end, 200))
    local s = search.current_search()
    local row = price_row(s, 100)
    check('S-08 buy: the 1s row keeps 4 auctions (' .. #s.records .. ' records)', #s.records == 5)
    check('S-08 buy: and says 12 for sale (' .. tostring(row and row.count) .. ')', row and row.count == 12)
    check('S-08 buy: from 12 sellers', row and row.record.group_sellers == 12)
    s.table:SetSelectedRecord(row.record) -- the player clicks the row
    server:ticks(1)
    local searches_before = 0
    for _, r in ipairs(server.requests) do if r == 'search 7101' then searches_before = searches_before + 1 end end
    -- the player presses Buy as fast as the button lets them, for as long as the row is there
    local shown_wrong, counts_wrong = 0, 0
    for _ = 1, 600 do
      local label = bar.primary_label() or ''
      if label:find('^Buy for') then
        if plain(label) ~= 'Buy for 1s' then shown_wrong = shown_wrong + 1 end
        bar.primary_click()
      end
      server:ticks(1)
      if #server.purchases == 12 then break end
      -- once nothing is under way, the row says what the auction house still lists at 1s
      local left = 0
      for _, l in ipairs(server.listings[7101]) do if l.price == 100 then left = left + l.quantity end end
      local now = price_row(s, 100)
      if left > 0 and not aux.bid_in_progress() and not (s.refilling and next(s.refilling)) and server:pending() == 0 and not (now and now.record.syncing) then
        if not now or now.count ~= left then counts_wrong = counts_wrong + 1 end
      end
    end
    local over = 0
    for _, p in ipairs(server.purchases) do if p.total ~= 100 then over = over + 1 end end
    check('S-08 buy: all 12 at 1s were bought (' .. #server.purchases .. ')', #server.purchases == 12)
    check('S-08 buy: each at the price the button showed', over == 0 and shown_wrong == 0)
    check('S-08 buy: the row\'s count followed what was left (' .. counts_wrong .. ' times wrong)', counts_wrong == 0)
    local searches_after = 0
    for _, r in ipairs(server.requests) do if r == 'search 7101' then searches_after = searches_after + 1 end end
    check('S-08 buy: the item was read again when the row ran low (' .. (searches_after - searches_before) .. ' reads)', searches_after > searches_before)
    server:ticks(80)
    check('S-08 buy: the 1s row is gone, the 1s 50c one stays', not price_row(s, 100) and price_row(s, 150) ~= nil)
    fold_done(search, server, bar)
  end)

  -- a row runs low while the player starts another search: the read of the item waits for it and
  -- never cuts it off
  try('timing: a row read again waits for a search the player started', function()
    local server = new_server(env)
    local search, bar = fold_setup(server, 8)
    server.items[2589] = {name = 'Linen Cloth', commodity = true, max_stack = 200}
    server.listings[2589] = {{price = 6, quantity = 50}}
    search.search_box:SetText('linen belt/exact')
    search.execute(nil, false)
    server:wait(function() local s = search.current_search(); return s and s.complete end, 200)
    local s = search.current_search()
    s.table:SetSelectedRecord(price_row(s, 100).record)
    server:ticks(1)
    -- three purchases bring the row under REFILL_AT
    for _ = 1, 3 do buy_one(server, bar) end
    check('S-08 wait: three bought', #server.purchases == 3)
    search.search_box:SetText('linen cloth/exact')
    search.execute(nil, false)
    local done = server:wait(function()
      local t = search.current_search()
      return t and t.complete and t.filter_string == 'linen cloth/exact'
    end, 200)
    check('S-08 wait: the search the player started finishes', done and search.current_search().records[1] and search.current_search().records[1].item_id == 2589)
    server:ticks(100)
    check('S-08 wait: no error', true)
    fold_done(search, server, bar)
  end)

  -- the player buys the row's last kept auction before the read of its item comes back: the row is
  -- gone for a moment. The selection must not move to the next row (another price, 1s 50c here);
  -- the row is selected again when the read arrives.
  try('timing: a row bought empty while its item is read again', function()
    local server = new_server(env)
    local search, bar = fold_setup(server, 8)
    search.search_box:SetText('linen belt/exact')
    search.execute(nil, false)
    server:wait(function() local s = search.current_search(); return s and s.complete end, 200)
    local s = search.current_search()
    -- the table's rows are on screen, so a lost selection would fall to the row in the same place
    -- (the stub table has no height, so no rows, and stub rows say they are not visible)
    rawset(s.table, 'GetHeight', function() return 300 end)
    s.table.__scripts.OnSizeChanged(s.table)
    for _, r in ipairs(s.table.rows) do rawset(r, 'IsVisible', function() return true end) end
    check('S-08 empty: the table has rows on screen (' .. #s.table.rows .. ')', #s.table.rows >= 2)
    s.table:SetSelectedRecord(price_row(s, 100).record)
    server:ticks(1)
    buy_one(server, bar)
    buy_one(server, bar)
    server.delay = 4 -- the auction house is slow to answer the read
    buy_one(server, bar)
    server:ticks(3)
    check('S-08 empty: the row is being read again', s.refilling ~= nil and next(s.refilling) ~= nil)
    server.delay = .3 -- purchases come back quickly
    buy_one(server, bar)
    server:ticks(3)
    local selected = s.table:GetSelection()
    check('S-08 empty: four bought, at 1s each', #server.purchases == 4 and server.purchases[4].total == 100)
    check('S-08 empty: nothing else is selected meanwhile', selected == nil)
    check('S-08 empty: the bar says the item is being read', plain(select(2, bar.lines())):find('Reading more of its auctions', 1, true) ~= nil)
    server:ticks(80)
    selected = s.table:GetSelection()
    check('S-08 empty: the row is selected again when the read arrives', selected and selected.record.buyout_price == 100)
    check('S-08 empty: with the 4 auctions left (' .. tostring(price_row(s, 100) and price_row(s, 100).count) .. ')', price_row(s, 100) and price_row(s, 100).count == 4)
    for _, r in ipairs(s.table.rows) do rawset(r, 'IsVisible', nil); r:Hide() end
    rawset(s.table, 'GetHeight', nil)
    s.table.rows = {}
    fold_done(search, server, bar)
  end)

  -- a purchase sent just after the row's item was read again, answered after that read: the read
  -- still lists the auction bought, and the row must not count it
  try('timing: a purchase that lands after its row was read again', function()
    local server = new_server(env)
    local search, bar = fold_setup(server, 8)
    search.search_box:SetText('linen belt/exact')
    search.execute(nil, false)
    server:wait(function() local s = search.current_search(); return s and s.complete end, 200)
    local s = search.current_search()
    s.table:SetSelectedRecord(price_row(s, 100).record)
    server:ticks(1)
    buy_one(server, bar)
    buy_one(server, bar)
    server.delay = .5
    buy_one(server, bar) -- the row is down to 1 kept auction: its item is read again
    local reads = 0
    server:wait(function()
      reads = 0
      for _, r in ipairs(server.requests) do if r == 'search 7101' then reads = reads + 1 end end
      return reads >= 2
    end, 50)
    server.delay = 2 -- this purchase is answered after the read
    buy_one(server, bar)
    server:ticks(40)
    local left = 0
    for _, l in ipairs(server.listings[7101]) do if l.price == 100 then left = left + l.quantity end end
    check('S-08 late purchase: four bought', #server.purchases == 4)
    check('S-08 late purchase: the row counts what is left (' .. tostring(price_row(s, 100) and price_row(s, 100).count) .. ', listed ' .. left .. ')', price_row(s, 100) and price_row(s, 100).count == left)
    fold_done(search, server, bar)
  end)

  -- the read waits for a scan under way; if the player leaves the Search tab meanwhile, it is
  -- dropped. It used to start once the scan ended, between another tab's own reads (it broke the
  -- Sniper's R-14 test).
  try('timing: a row is read again only while its search is on screen', function()
    local server = new_server(env)
    local search, bar = fold_setup(server, 8)
    local scan = module 'aux.core.scan'
    server.items[2589] = {name = 'Linen Cloth', commodity = true, max_stack = 200}
    server.listings[2589] = {{price = 6, quantity = 50}}
    search.search_box:SetText('linen belt/exact')
    search.execute(nil, false)
    server:wait(function() local s = search.current_search(); return s and s.complete end, 200)
    local s = search.current_search()
    s.table:SetSelectedRecord(price_row(s, 100).record)
    server:ticks(1)
    buy_one(server, bar)
    buy_one(server, bar)
    -- some other read is under way when the row runs low (three items, a few seconds)
    scan.start{type = 'list', quiet = true, queries = {{item_keys = {server:key(2589), server:key(2589), server:key(2589)}}}}
    buy_one(server, bar)
    server:ticks(3) -- the purchase is taken off the row
    check('S-08 on screen: three bought', #server.purchases == 3)
    check('S-08 on screen: the row ran low while another read was under way', s.refilling ~= nil and next(s.refilling) ~= nil and scan.is_scanning())
    search.frame:Hide() -- the player goes to another tab
    local before = #server.requests
    server:ticks(150)
    local read_again = false
    for i = before + 1, #server.requests do if server.requests[i] == 'search 7101' then read_again = true end end
    check('S-08 on screen: the row is not read after the player left the tab', not read_again)
    check('S-08 on screen: and nothing is left waiting', not next(s.refilling or {}))
    fold_done(search, server, bar)
  end)

  -- Live: a round keeps a few auctions per row and counts the rest, so a row of many sellers is
  -- not "too many for Live"; and a counted auction is not taken for a new one at the next round
  try('timing: Live with a row of many sellers', function()
    local server = new_server(env)
    local search, bar = fold_setup(server, 30)
    local set_limit = loadstring("select(2, ...) 'aux.tabs.search'; M.TABLE_LIMIT = (select(3, ...))")
    set_limit('auxForever', addon, 10)
    local alerts = 0
    rawset(aux, 'show_popup', function(name) if name == 'AUX_SCAN_ALERT' then alerts = alerts + 1 end end)
    search.search_box:SetText('linen belt/exact')
    search.update_mode(search.LIVE_MODE)
    search.execute(nil, false, search.LIVE_MODE)
    local s = search.current_search()
    s.alert_validator = function() return true end -- every auction matches an alert
    check('S-08 live: a round ends', server:wait(function() return (s.live_round or 0) >= 1 end, 300))
    local row = price_row(s, 100)
    check('S-08 live: not too many for Live', not s.live_too_many)
    check('S-08 live: the row counts all 30 (' .. tostring(row and row.count) .. ')', row and row.count == 30)
    alerts = 0
    check('S-08 live: a second round ends', server:wait(function() return (s.live_round or 0) >= 2 end, 300))
    check('S-08 live: no alert for auctions seen in the round before (' .. alerts .. ')', alerts == 0)
    search.toggle_live()
    server:ticks(20)
    rawset(aux, 'show_popup', nil)
    set_limit('auxForever', addon, 2000)
    fold_done(search, server, bar)
  end)

  -- Tyler, build 4 test: a Full search for linen brought up "Table full!", a popup to close ("I had
  -- to close this error"), at every search. The limit stays (a bigger table costs frame rate at
  -- every redraw); it is said next to the results and once in chat, with how much is not shown.
  try('timing: a full table says so without a popup', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    server.items[9400] = {name = 'Crowded Cloth', commodity = true, vendor = 1}
    server.listings[9400] = {}
    for i = 1, 6 do table.insert(server.listings[9400], {price = 49 + i, quantity = 10}) end
    server:install()
    local set_limit = loadstring("select(2, ...) 'aux.tabs.search'; M.TABLE_LIMIT = (select(3, ...))")
    set_limit('auxForever', addon, 4)
    local popups, said = 0, {}
    rawset(G, 'StaticPopup_Show', function() popups = popups + 1 end)
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', function(_, text) table.insert(said, plain(tostring(text))) end)
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    local was_full = aux.account_data.full_search
    aux.account_data.full_search = true -- Full mode: every listing, not one row per item
    search.search_box:SetText('crowded cloth')
    search.execute(nil, false)
    check('table full: the search ends', server:wait(function() local s = search.current_search(); return s and s.complete end, 400))
    local s = search.current_search()
    check('table full: the table holds its limit (' .. #s.records .. ')', #s.records == 4)
    check('table full: what is not shown is counted in units for sale (' .. tostring(s.not_shown) .. ')', s.not_shown == 20)
    check('table full: no popup to close', popups == 0)
    check('table full: the results line says how much is not shown', plain(search.results_summary(s) or ''):find('table full: 20 more not shown', 1, true) ~= nil)
    local told = 0
    for _, line in ipairs(said) do if line:find('The results table is full (4 auctions). 20 more for sale', 1, true) then told = told + 1 end end
    check('table full: chat says it once (' .. told .. ')', told == 1)
    -- with room for everything, nothing is said
    set_limit('auxForever', addon, 2000)
    search.execute(nil, false)
    check('table full: searched again with room, everything shows', server:wait(function() local t = search.current_search(); return t and t.complete and #t.records == 6 end, 400))
    check('table full: and the note is gone', not search.current_search().not_shown
      and not plain(search.results_summary(search.current_search()) or ''):find('table full', 1, true))
    aux.account_data.full_search = was_full
    rawset(G, 'StaticPopup_Show', nil)
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', nil)
    search.frame:Hide()
    server:restore()
  end)

  -- R-02 on the Auctions tab: gear the price check found nothing for, because the item list was cut
  -- before its versions, read "Only one listed"
  try('timing: R-02 the Auctions check does not call an unread item the lowest', function()
    local server = new_server(env)
    local auctions = module 'aux.tabs.auctions'
    server.items[4586] = {name = 'Check Staff', commodity = false, vendor = 1487,
      versions = {[301] = 'of the Bandit', [302] = 'of the Bear', [303] = 'of the Wolf'}}
    server.listings[4586] = {
      {price = 11500, quantity = 1, version = 301},
      {price = 11000, quantity = 1, version = 302},
      {price = 9000, quantity = 1, version = 303},
    }
    server.page_size, server.more_silent = 2, true
    server:install()
    local mine = {item_id = 4586, price_key = '4586:of the wolf', item_search_key = server:key(4586, 303), sale_status = 0,
      buyout_price = 15000, unit_buyout_price = 15000, count = 1, auction_id = 5, name = 'Check Staff of the Wolf'}
    local real_records = auctions.listing.records
    auctions.listing.records = {mine}
    auctions.checks = {}
    auctions.check_prices()
    check('R-02 auctions: the check ends', server:wait(function() return not auctions.checking end, 400))
    check('R-02 auctions: an item it could not read stays "Not checked"', auctions.auction_status(mine) == 'unchecked')
    server.page_size, server.more_silent = nil, nil
    auctions.check_prices()
    check('R-02 auctions: checked again with the whole list', server:wait(function() return not auctions.checking end, 400))
    local status, by = auctions.auction_status(mine)
    check('R-02 auctions: the cheaper Wolf listing is found', status == 'undercut' and by == 6000)
    auctions.listing.records = real_records
    auctions.checks = {}
    server:restore()
  end)

  -- R-14: a gear deal read again before buying. When its auction is gone and a cheaper one of the
  -- item is there, the deal takes on that auction, price included: the button shows and sends what
  -- that auction costs (the old, higher buyout was sent with the new auction's ID).
  try('timing: R-14 a Sniper gear deal bought at the price of the auction found', function()
    local server = new_server(env)
    local sniper = module 'aux.tabs.sniper'
    local bar = module 'aux.gui.buy_bar'
    server.items[9401] = {name = 'Found Blade', commodity = false, vendor = 5000}
    server.listings[9401] = {{price = 1000, quantity = 1}}
    server:install()
    aux.account_data.sniper_profit = 1
    sniper.clear_deals()
    sniper.settings_changed()
    aux.set_tab(2) -- Search 1, Sniper 2
    sniper.start()
    local deal
    check('R-14: the deal is found at 10s', server:wait(function()
      for _, d in ipairs(sniper.deals) do if d.item_id == 9401 then deal = d end end
      return deal ~= nil
    end, 200) and deal.buyout_price == 1000)
    sniper.stop()
    server:ticks(20)
    -- that auction sells and a cheaper one is posted before the player clicks the deal
    server.listings[9401] = {{price = 900, quantity = 1}}
    deal.deal_read_at = G.GetTime() - 100
    sniper.listing:SetSelectedRecord(deal)
    -- the bar offers the deal: a hidden Buy button keeps its last text, which an earlier test left
    -- as "Buy for 1s" (S-08), and this wait ended before the deal was read again
    check('R-14: the deal is read again and offered', server:wait(function()
      return (bar.primary_label() or ''):find('^Buy for') ~= nil and plain((bar.lines())):find('1 × Found Blade', 1, true) ~= nil
    end, 100))
    check('R-14: the button shows the price of the auction found, 9s', deal.buyout_price == 900 and plain(bar.primary_label()):find('9s', 1, true) ~= nil)
    bar.primary_click()
    check('R-14: the purchase arrives', server:wait(function() return #server.purchases > 0 end, 50))
    check('R-14: 9s is what was sent, not the 10s first seen', #server.purchases == 1 and server.purchases[1].total == 900)
    sniper.listing:SetSelectedRecord()
    aux.account_data.sniper_profit = 500
    sniper.clear_deals()
    bar.clear()
    aux.set_tab(1)
    server:restore()
  end)

  -- R-12 and R-20: a full-mode search draws its table a few times a second, not after every item,
  -- and an alert favorite brings up its popup once per search
  try('timing: R-12 R-20 a search redraws now and then and alerts once', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    for i = 1, 12 do
      server.items[9500 + i] = {name = 'Redraw Cloth ' .. i, commodity = true, vendor = 1}
      server.listings[9500 + i] = {{price = 50 + i, quantity = 10}}
    end
    server.delay, server.throttle = .1, 0 -- a fast auction house: an item read every frame or two
    server:install()
    local alert = {filter_string = 'redraw cloth', prettified = 'redraw cloth', alert = true}
    tinsert(search.favorite_searches, 1, alert)
    local alerts = 0
    local real_show = G.StaticPopup_Show
    G.StaticPopup_Show = function(name, ...) if name == 'AUX_SCAN_ALERT' then alerts = alerts + 1 end; return real_show(name, ...) end
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    local was_full = aux.account_data.full_search
    search.set_full_search(true)
    search.search_box:SetText('redraw cloth')
    search.execute(nil, false)
    local s = search.current_search()
    local draws, real_set = 0, s.table.SetDatabase
    rawset(s.table, 'SetDatabase', function(...) draws = draws + 1; return real_set(...) end)
    check('R-12: the search ends with every item', server:wait(function() return s.complete end, 400) and #s.records == 12)
    check('R-12: the table was drawn less often than once per item', draws >= 1 and draws <= 8)
    local shown = 0
    for _, row in ipairs(s.table.rowInfo) do shown = shown + #row.children end
    check('R-12: and holds every row at the end', shown == 12)
    check('R-20: an alert favorite brings up its popup once per search', alerts == 1)
    rawset(s.table, 'SetDatabase', nil)
    G.StaticPopup_Show = real_show
    for i = #search.favorite_searches, 1, -1 do if search.favorite_searches[i] == alert then table.remove(search.favorite_searches, i) end end
    search.set_full_search(was_full)
    search.frame:Hide()
    server:restore()
  end)

  -- Found by the random player (tests/fuzz_test.lua): leaving the Post tab while a gear item's
  -- listings are still being read. The read went on and used the selection, which the tab clears
  -- when it closes: an error at every answer, and "The search stopped because of an error".
  try('timing: leaving the Post tab while gear listings are read', function()
    local server = new_server(env)
    local post = module 'aux.tabs.post'
    server.items[4590] = {name = 'Leave Staff', commodity = false, vendor = 1487, versions = {[401] = 'of the Bandit', [402] = 'of the Wolf'}}
    server.listings[4590] = {{price = 11500, quantity = 1, version = 401}, {price = 15000, quantity = 1, version = 402}}
    server.bag = {{id = 4590, count = 1, version = 402}}
    server:install()
    aux.set_tab(3)
    server:ticks(2)
    post.select_item('4590:of the wolf')
    check('leave post: the staff is selected and its listings are on their way', post.selected_item ~= nil and server:pending() > 0)
    local errors_before = env.errors()
    aux.set_tab(1) -- the player goes to another tab before the answer
    server:ticks(80)
    check('leave post: the read ends without an error', env.errors() == errors_before)
    aux.set_tab(1)
    server:restore()
  end)

  -- 0.9 build 1: Forever's AH throttle can freeze (IsThrottledMessageSystemReady stuck false,
  -- Seen 2026-11-20). wait_throttle times out cleanly with a message instead of hanging forever.
  try('timing: 0.9 wait_throttle timeout ends scan cleanly instead of hanging', function()
    local server = new_server(env)
    local scan = loadstring("select(2, ...) 'aux.test.t_throttle'; return require 'aux.core.scan'")('auxForever', addon)
    local post = module 'aux.tabs.post'
    server.items[2835] = {name = 'Rough Stone', commodity = true, vendor = 1}
    server.listings[2835] = {{price = 7, quantity = 10}}
    server.bag = {{id = 2835, count = 5}}
    server:install()
    local real_ready = G.C_AuctionHouse.IsThrottledMessageSystemReady
    rawset(G.C_AuctionHouse, 'IsThrottledMessageSystemReady', function() return false end)
    local orig_timeout = scan.THROTTLE_TIMEOUT
    local scan_mod = module 'aux.core.scan'
    scan_mod.THROTTLE_TIMEOUT = 1
    local printed, real_print = {}, aux.print
    rawset(aux, 'print', function(msg) tinsert(printed, tostring(msg)) end)
    local got_result
    scan.start{
      type = 'list',
      queries = {{blizzard_query = {name = 'rough stone'}}},
      on_complete = function(r) got_result = r end,
    }
    check('0.9 throttle: scan finishes after THROTTLE_TIMEOUT', server:wait(function() return got_result ~= nil end, 30))
    check('0.9 throttle: result marks throttled and saw_everything is false', got_result and got_result.throttled == true and not scan.saw_everything(got_result))
    local saw_msg = false
    for _, line in ipairs(printed) do
      if line == scan.THROTTLE_TEXT then saw_msg = true end
    end
    check('0.9 throttle: clear chat message printed', saw_msg)
    rawset(aux, 'print', real_print)
    scan_mod.THROTTLE_TIMEOUT = orig_timeout
    rawset(G.C_AuctionHouse, 'IsThrottledMessageSystemReady', real_ready)
    server:restore()
  end)

  -- 0.9 build 1: sync_bucket stops when the AH closes and times out if the throttle freezes
  try('timing: 0.9 sync_bucket stops on AH close and throttle freeze', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local scan_mod = module 'aux.core.scan'
    local bar = module 'aux.gui.buy_bar'
    server.items[7010] = {name = 'Bucket Sword', commodity = false, vendor = 100}
    server.listings[7010] = {{price = 500, quantity = 1}, {price = 500, quantity = 1}}
    server:install()
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    local was_full = aux.account_data.full_search
    search.set_full_search(true)
    search.search_box:SetText('bucket sword')
    search.execute(nil, false)
    local s = search.current_search()
    check('0.9 sync_bucket: search finds bucket sword', server:wait(function() return s.complete end, 100) and #s.records >= 1)
    local rec = s.records[1]
    rec.auction_count = 2
    s.table:SetSelectedRecord(rec)
    server:ticks(5)
    -- Prevent cached bucket hit so sync_bucket enters its 1.5s wait + SendSearchQuery fallback
    local sent_after_close = 0
    local real_send = G.C_AuctionHouse.SendSearchQuery
    local real_num = G.C_AuctionHouse.GetNumItemSearchResults
    rawset(G.C_AuctionHouse, 'GetNumItemSearchResults', function() return 0 end)
    rawset(G.C_AuctionHouse, 'SendSearchQuery', function(...)
      sent_after_close = sent_after_close + 1
      return real_send(...)
    end)
    -- Buy one, wait for purchase completion, then immediately close AH before 1.5s sync fallback
    local prev_confirm = aux.account_data.buy_confirm
    aux.account_data.buy_confirm = false
    bar.primary_click()
    check('0.9 sync_bucket: purchase lands and syncing starts', server:wait(function() return rec.syncing == true end, 50))
    sent_after_close = 0
    env.fire('AUCTION_HOUSE_CLOSED')
    server:ticks(30)
    check('0.9 sync_bucket: AH close clears syncing and sends no query after close', not rec.syncing and sent_after_close == 0)
    -- Now test throttle freeze during sync_bucket
    env.fire('AUCTION_HOUSE_SHOW')
    aux.set_tab(1)
    search.frame:Show()
    rec.auction_count = 2
    rec.auction_id = rec.auction_id + 100
    local real_ready = G.C_AuctionHouse.IsThrottledMessageSystemReady
    local real_bid = G.C_AuctionHouse.PlaceBid
    local scan_exports = loadstring("select(2, ...) 'aux.test.t_sync'; return require 'aux.core.scan'")('auxForever', addon)
    rawset(G.C_AuctionHouse, 'IsThrottledMessageSystemReady', function() return false end)
    local orig_timeout = scan_mod.THROTTLE_TIMEOUT
    scan_mod.THROTTLE_TIMEOUT = 1
    rawset(scan_exports, 'THROTTLE_TIMEOUT', 1)
    -- Trigger sync_bucket by running a second buy
    rawset(G.C_AuctionHouse, 'PlaceBid', function(id) env.fire('AUCTION_HOUSE_PURCHASE_COMPLETED', id) end)
    s.table:SetSelectedRecord()
    server:ticks(1)
    s.table:SetSelectedRecord(rec)
    server:ticks(5) -- clear buy hold and show bar
    bar.primary_click()
    check('0.9 sync_bucket throttle: syncing starts', rec.syncing == true)
    check('0.9 sync_bucket throttle: clears syncing after throttle timeout without calling SendSearchQuery',
      server:wait(function() return not rec.syncing end, 60) and sent_after_close == 0)
    scan_mod.THROTTLE_TIMEOUT = orig_timeout
    rawset(scan_exports, 'THROTTLE_TIMEOUT', orig_timeout)
    rawset(G.C_AuctionHouse, 'IsThrottledMessageSystemReady', real_ready)
    rawset(G.C_AuctionHouse, 'GetNumItemSearchResults', real_num)
    rawset(G.C_AuctionHouse, 'SendSearchQuery', real_send)
    rawset(G.C_AuctionHouse, 'PlaceBid', real_bid)
    aux.account_data.buy_confirm = prev_confirm
    search.set_full_search(was_full)
    s.records = {}
    s.table:SetDatabase({})
    bar.clear()
    search.frame:Hide()
    server:restore()
  end)

  -- 0.9 build 1: timed-out refresh_commodity, fast open_item, and Sniper refresh_deal keep rows intact
  try('timing: 0.9 scan timeouts do not wipe Search rows or mark Sniper deals Sold', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local sniper = module 'aux.tabs.sniper'
    local scan_mod = module 'aux.core.scan'
    local scan_exports = loadstring("select(2, ...) 'aux.test.t_to'; return require 'aux.core.scan'")('auxForever', addon)
    local bar = module 'aux.gui.buy_bar'
    local al = module 'aux.gui.auction_listing'
    server.items[2835] = {name = 'Rough Stone', commodity = true, vendor = 1000}
    server.listings[2835] = {{price = 10, quantity = 20}}
    server:install()
    local orig_timeout = scan_mod.THROTTLE_TIMEOUT
    scan_mod.THROTTLE_TIMEOUT = 0.5
    rawset(scan_exports, 'THROTTLE_TIMEOUT', 0.5)
    -- Freeze throttle so every read fails with result.throttled = true
    local real_ready = G.C_AuctionHouse.IsThrottledMessageSystemReady
    rawset(G.C_AuctionHouse, 'IsThrottledMessageSystemReady', function() return false end)

    -- 1. Fast open_item timeout keeps fast row instead of deleting it and saying "Nothing left to buy"
    aux.set_tab(1)
    search.frame:Show()
    local s = search.current_search()
    local fast_rec = {
      fast = true, item_id = 2835, suffix_id = 0, item_key = '2835:0', price_key = '2835:0',
      name = 'Rough Stone', link = '[Rough Stone]', buyout_price = 10, unit_buyout_price = 10, bid_price = 10, count = 20,
      auction_count = 1, duration = 3, search_signature = '2835:0:fast',
      browse_key = {itemID = 2835, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0},
    }
    fast_rec.price_group = al.price_group(fast_rec)
    s.records = {fast_rec}
    s.table:SetDatabase(s.records)
    search.open_item(s, fast_rec)
    server:ticks(20)
    check('0.9 timeout open_item: fast row kept intact', #s.records == 1 and s.records[1] == fast_rec)
    check('0.9 timeout open_item: open flag cleared for retry', not (s.open and s.open['2835:0']))
    local _, l2 = bar.lines()
    check('0.9 timeout open_item: shows retry message, not sold', (l2 or ''):find('try again', 1, true) ~= nil)

    -- 2. Sniper refresh_deal timeout keeps deal clickable instead of marking deal_gone / Sold
    aux.set_tab(2)
    local deal = {
      item_id = 2835, suffix_id = 0, item_key = '2835:0', price_key = '2835:0', deal_key = '2835:0',
      name = 'Rough Stone', link = '[Rough Stone]', texture = 'icon', quality = 1, commodity = true,
      buyout_price = 10, unit_buyout_price = 10, commodity_unit_price = 10, bid_price = 10,
      vendor_price = 1000, count = 20, auction_count = 1, duration = 3, search_signature = '2835:0:deal',
      deal_item_key = {itemID = 2835, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0},
      deal_read_at = 0, deal_profit = 500, deal_percent = 20, deal_reason = 'below usual', deal_found = G.GetTime(),
    }
    deal.price_group = al.price_group(deal)
    sniper.clear_deals()
    tinsert(sniper.deals, deal)
    sniper.listing:SetDatabase(sniper.deals)
    sniper.listing:SetSelectedRecord(deal)
    sniper.update_selection()
    server:ticks(20)
    check('0.9 timeout refresh_deal: deal is NOT marked gone', not deal.deal_gone)
    local _, sl2 = bar.lines()
    check('0.9 timeout refresh_deal: bar asks to try again instead of Sold', (sl2 or ''):find('try again', 1, true) ~= nil)

    sniper.listing:SetSelectedRecord()
    sniper.update_selection()
    sniper.clear_deals()
    sniper.listing:SetDatabase({})
    s.records = {}
    s.table:SetDatabase({})
    bar.clear()
    scan_exports.abort()
    scan_mod.THROTTLE_TIMEOUT = orig_timeout
    rawset(scan_exports, 'THROTTLE_TIMEOUT', orig_timeout)
    rawset(G.C_AuctionHouse, 'IsThrottledMessageSystemReady', real_ready)
    search.frame:Hide()
    aux.set_tab(1)
    server:restore()
  end)

  -- 0.9 build 4 (FB-055): switching Sniper scope mid-round aborts the old Everything browse
  -- immediately, sends the narrowed category browse filters to the server, and does not falsely
  -- mark deals from another scope gone.
  try('timing: 0.9 build 4 Narrower Sniper mid-round scope switch and scope-safe mark_gone', function()
    local server = new_server(env)
    local sniper = module 'aux.tabs.sniper'
    local al = module 'aux.gui.auction_listing'
    local queries_sent = {}
    local real_browse = G.C_AuctionHouse.SendBrowseQuery
    rawset(G.C_AuctionHouse, 'SendBrowseQuery', function(q)
      tinsert(queries_sent, q)
      return real_browse(q)
    end)

    aux.set_tab(2)
    sniper.frame:Show()
    sniper.clear_deals()
    -- Seed an earlier Armor deal belonging to cat:armor:1
    local armor_deal = {
      item_id = 7001, suffix_id = 0, item_key = '7001:0', price_key = '7001:0', deal_key = '7001:0',
      deal_scope = 'cat:armor:1',
      name = 'Armor Deal', link = '[Armor Deal]', texture = 'icon', quality = 2, commodity = false,
      buyout_price = 100, unit_buyout_price = 100, bid_price = 100, count = 1, auction_count = 1,
      duration = 3, search_signature = '7001:0:armor',
      deal_item_key = {itemID = 7001, itemLevel = 20, itemSuffix = 0},
      deal_read_at = G.GetTime(), deal_profit = 500, deal_percent = 20, deal_reason = 'usual',
      deal_history = 1000, deal_vendor = 10, deal_days = 3, deal_found = G.GetTime(),
    }
    armor_deal.price_group = al.price_group(armor_deal)
    tinsert(sniper.deals, armor_deal)

    -- Start Sniper on Everything; while round 1 browse is in flight, switch to Trade Goods!
    sniper.set_scope({kind = 'all'})
    sniper.set_quality(1)
    sniper.start()
    server:ticks(3)
    check('FB-055 timing: first round sends unfiltered Everything query',
      #queries_sent >= 1 and #(queries_sent[1].itemClassFilters or {}) == 0)

    local before_switch = #queries_sent
    sniper.set_scope({kind = 'category', name = 'Trade Goods'})
    server:wait(function() return #queries_sent > before_switch and not sniper.active end, 60)
    local narrowed = queries_sent[before_switch + 1]
    check('FB-055 timing: switching scope mid-round restarts immediately with Trade Goods class filters',
      narrowed ~= nil and #(narrowed.itemClassFilters or {}) > 0 and narrowed.itemClassFilters[1].classID == 7)
    check('FB-055 timing: Trade Goods round does not falsely mark earlier Armor deal gone',
      not armor_deal.deal_gone)

    sniper.stop()
    sniper.clear_deals()
    sniper.set_scope({kind = 'all'})
    sniper.set_quality(1)
    sniper.frame:Hide()
    rawset(G.C_AuctionHouse, 'SendBrowseQuery', real_browse)
    aux.set_tab(1)
    server:restore()
  end)

  -- 0.9.1 (FB-023, Kortan; Tyler 2026-11-22): Crafting Shopping List against the slow auction
  -- house: recipe scan opens Shopping List, Craft count pre-fills exact Need across multiple
  -- price tiers, buying verifies server.purchases, marks material Done, keeps "Bought ..." visible,
  -- and auto-advances to the next unbought AH material.
  try('timing: 0.9.1 FB-023 Shopping List 1-click buy loop and auto-advance', function()
    local server = new_server(env)
    local search = module 'aux.tabs.search'
    local info = module 'aux.util.info'
    local bar = module 'aux.gui.buy_bar'
    local aux_frame = module('aux').frame
    local function plain(t) return ((t or ''):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''):gsub('FONT_COLOR_CODE_CLOSE', '')) end

    -- Recipe: Runecloth Bag (output 14046) needing 6x Bolt (14048), 2x Leather (8170), 1x Thread (14341)
    server.items[14046] = {name = 'Runecloth Bag', commodity = false, quality = 1, max_stack = 1}
    server.items[14048] = {name = 'Bolt of Runecloth', commodity = true, quality = 1, max_stack = 20}
    server.items[8170] = {name = 'Rugged Leather', commodity = true, quality = 1, max_stack = 20}
    server.items[14341] = {name = 'Rune Thread', commodity = true, quality = 1, max_stack = 20}
    server.listings[14046] = {{price = 50000, quantity = 1}}
    server.listings[14048] = {{price = 100, quantity = 10}, {price = 150, quantity = 20}}
    server.listings[8170] = {{price = 200, quantity = 20}}
    server.listings[14341] = {{price = 1000, quantity = 20}}
    server.bag = {{id = 14048, count = 4}} -- player already holds 4 Bolt of Runecloth in bags
    server:install()

    local aux_mod = module 'aux'
    local old_mb = aux_mod.account_data.merchant_buy[14341]
    aux_mod.account_data.merchant_buy[14341] = '500#0'
    local orig_ts = rawget(G, 'C_TradeSkillUI')
    G.C_TradeSkillUI = {
      GetRecipeSchematic = function(id)
        if id == 18445 then
          return {
            name = 'Runecloth Bag',
            outputItemID = 14046,
            quantityMin = 1,
            reagentSlotSchematics = {
              {required = true, quantityRequired = 6, reagents = {{itemID = 14048}}},
              {required = true, quantityRequired = 2, reagents = {{itemID = 8170}}},
              {required = true, quantityRequired = 1, reagents = {{itemID = 14341}}},
            },
          }
        end
      end,
    }
    local was_shown = aux_frame.__shown
    aux_frame.__shown = true
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)

    search.search_recipe(18445)
    local loaded = server:wait(function()
      local s = search.shopping_state()
      return s and s.complete and s.recipe and s.recipe.recipe_id == 18445
    end, 200)
    check('FB-023 timing: recipe search finishes and opens Shopping List',
      loaded and search.frame.shopping.__shown == true)

    -- Set Craft = 3: need 18 - 4 = 14 Bolt (10@100 + 4@150 = 1600c), 6 Leather (6@200 = 1200c), 3 Thread (vendor 5s)
    search.set_shopping_craft_count(3)
    local _, _, sel_id, plan = search.shopping_state()
    check('FB-023 timing: auto-selected first AH material with pre-filled Need=14 and exact multi-tier price',
      sel_id == 14048 and bar.other_input:GetText() == '14'
      and plain(bar.primary_label()) == 'Buy 14 for 16s'
      and plan.ah_remaining == 2 and plan.vendor_remaining == 1)

    -- Click Buy (through enabled check) for Bolt of Runecloth
    check('FB-023 timing: Buy button is enabled', bar.primary_button:IsEnabled() == true)
    bar.primary_button:Click()
    local bought_bolt = server:wait(function() return #server.purchases >= 1 end, 60)
    check('FB-023 timing: server received exact 14x Bolt purchase for 16s',
      bought_bolt and server.purchases[1].id == 14048 and server.purchases[1].quantity == 14 and server.purchases[1].total == 1600)

    -- Verify Bolt is Done, selection auto-advanced to Rugged Leather (Need=6), and Bought banner stayed visible
    _, _, sel_id, plan = search.shopping_state()
    local l1 = bar.lines()
    check('FB-023 timing: auto-advanced to Rugged Leather with Need=6 and kept Bought banner',
      sel_id == 8170 and bar.other_input:GetText() == '6'
      and plan.rows[1].best_source == 'done' and plan.ah_remaining == 1
      and plain(l1):find('Bought 14', 1, true) ~= nil)

    -- Wait past HOLD_SECONDS so Buy re-enables, then buy 6x Rugged Leather
    server:ticks(5)
    check('FB-023 timing: Buy re-enables for Rugged Leather at 12s',
      bar.primary_button:IsEnabled() == true and plain(bar.primary_label()) == 'Buy 6 for 12s')
    bar.primary_button:Click()
    local bought_leather = server:wait(function() return #server.purchases >= 2 end, 60)
    check('FB-023 timing: server received 6x Rugged Leather purchase for 12s',
      bought_leather and server.purchases[2].id == 8170 and server.purchases[2].quantity == 6 and server.purchases[2].total == 1200)

    _, _, _, plan = search.shopping_state()
    check('FB-023 timing: all AH materials done, only 1 vendor material remains',
      plan.ah_remaining == 0 and plan.vendor_remaining == 1
      and plain(search.shopping_totals_right.__text):find('All AH materials ready', 1, true) ~= nil)

    -- Cleanup
    search.clear_shopping_list()
    search.set_subtab(search.RESULTS)
    search.frame:Hide()
    aux_frame.__shown = was_shown
    aux_mod.account_data.merchant_buy[14341] = old_mb
    G.C_TradeSkillUI = orig_ts
    server:restore()
  end)

  -- 0.9.0.1 (FB-067, Tyler): multi-item gear posts (2 bracers and 8 gauntlets) must wait for
  -- every item to leave the bags (not finish on item 1) and must not hit the 5-second timeout
  -- mid-batch on 8+ items.
  try('timing: 0.9.0.1 FB-067 multi-item gear posting (2 and 8 items) waits for all items without timeout', function()
    local server = new_server(env)
    local post = module 'aux.tabs.post'
    server.items[2853] = {name = 'Runed Copper Bracers', commodity = false, quality = 2, vendor = 100}
    server.items[2854] = {name = 'Runed Copper Gauntlets', commodity = false, quality = 2, vendor = 100}
    server.items[2855] = {name = 'Silver Ring', commodity = false, quality = 2, vendor = 100}
    server.listings[2853] = {{price = 317, quantity = 1}}
    server.listings[2854] = {{price = 450, quantity = 1}}
    server.listings[2855] = {{price = 600, quantity = 1}}
    server.bag = {
      {id = 2853, count = 1}, {id = 2853, count = 1},
      {id = 2854, count = 1}, {id = 2854, count = 1}, {id = 2854, count = 1}, {id = 2854, count = 1},
      {id = 2854, count = 1}, {id = 2854, count = 1}, {id = 2854, count = 1}, {id = 2854, count = 1},
      {id = 2855, count = 1},
    }
    server:install()
    for _, box in ipairs{post.stack_size_input, post.stack_count_input} do
      local n = 1
      rawset(box, 'SetNumber', function(self, v) n = math.max(0, math.min(v, self.max_value or v)) end)
      rawset(box, 'GetNumber', function() return n end)
    end
    rawset(post.duration_dropdown, 'GetIndex', function() return 1 end)
    post.set_undercut_mode(false)
    aux.set_tab(3)
    local function ready_for(key)
      return function() return aux.status_bar.done and post.selected_item and post.selected_item.key == key end
    end
    post.select_item('2853:0')
    check('FB-067 timing: bracers listings arrive', server:wait(ready_for('2853:0'), 80))
    server:ticks(3)
    check('FB-067 timing: bracers count defaults to 2', post.post_quantity() == 2)
    check('FB-067 timing: Post 2 bracers clicked', click_post(post))
    check('FB-067 timing: bracers post finishes after both leave bags', server:wait(function() return post.posting == nil and server:pending() == 0 end, 80))
    server:ticks(3)
    post.validate_parameters()
    local msg1 = plain(post.post_message.__text)
    check('FB-067 timing: 2 bracers reports Posted 2 (not 1 of 2), bags empty, advances to gauntlets',
      msg1:find('Posted 2 × Runed Copper Bracers', 1, true) ~= nil
      and server:bag_count(2853) == 0
      and post.selected_item and post.selected_item.key == '2854:0')

    -- Now post all 8 Runed Copper Gauntlets (takes ~6.8s > 5s total timeout!)
    check('FB-067 timing: gauntlets listings arrive', server:wait(ready_for('2854:0'), 80))
    server:ticks(3)
    check('FB-067 timing: gauntlets count defaults to 8', post.post_quantity() == 8)
    check('FB-067 timing: Post 8 gauntlets clicked', click_post(post))
    check('FB-067 timing: gauntlets post finishes all 8 without 5s timeout', server:wait(function() return post.posting == nil and server:pending() == 0 end, 150))
    server:ticks(3)
    post.validate_parameters()
    local msg2 = plain(post.post_message.__text)
    check('FB-067 timing: 8 gauntlets reports Posted 8 (not 7 of 8), bags empty, advances to Silver Ring',
      msg2:find('Posted 8 × Runed Copper Gauntlets', 1, true) ~= nil
      and server:bag_count(2854) == 0
      and post.selected_item and post.selected_item.key == '2855:0')

    post_teardown(server, post)
  end)

  -- 0.9.1 build 2 (FB-071, user_xfnva6wai40ziruy): posting part of a stack keeps the player's
  -- typed quantity (clamped to remaining stock) instead of resetting back to Max every post.
  try('timing: 0.9.1 FB-071 partial post keeps typed quantity clamped to remaining stock', function()
    local server = new_server(env)
    local post = module 'aux.tabs.post'
    server.items[2835] = {name = 'Rough Stone', commodity = true, quality = 1, vendor = 2}
    server.items[2589] = {name = 'Linen Cloth', commodity = true, quality = 1, vendor = 13}
    server.listings[2835] = {{price = 25, quantity = 40}}
    server.listings[2589] = {{price = 60, quantity = 40}}
    server.bag = {
      {id = 2589, count = 20},
      {id = 2835, count = 10},
    }
    server:install()
    for _, box in ipairs{post.stack_size_input, post.stack_count_input} do
      local n = 1
      rawset(box, 'SetNumber', function(self, v) n = math.max(0, math.min(v, self.max_value or v)) end)
      rawset(box, 'GetNumber', function() return n end)
    end
    rawset(post.duration_dropdown, 'GetIndex', function() return 1 end)
    post.set_undercut_mode(false)
    aux.set_tab(3)
    local function ready_for(key)
      return function() return aux.status_bar.done and post.selected_item and post.selected_item.key == key end
    end

    -- 1. Select Linen Cloth (20 in bags) -> starts at Max (20), type 1, post 1 -> stays 1!
    post.select_item('2589:0')
    check('FB-071 timing: Linen Cloth listings arrive', server:wait(ready_for('2589:0'), 80))
    server:ticks(3)
    check('FB-071 timing: fresh pick starts at Max (20)', post.post_quantity() == 20)
    post.stack_count_input:SetNumber(1)
    check('FB-071 timing: post 1 of 20 clicked', click_post(post))
    check('FB-071 timing: first partial post finishes', server:wait(function() return post.posting == nil and server:pending() == 0 end, 80))
    check('FB-071 timing: listings reload after partial post', server:wait(ready_for('2589:0'), 80))
    server:ticks(3)
    check('FB-071 timing: quantity stays 1 after posting 1 of 20 (not reset to 19)',
      server:bag_count(2589) == 19 and post.post_quantity() == 1 and post.stack_count_input.max_value == 19)

    -- 2. Click Post again without retyping -> posts 1 more (18 left), still 1!
    check('FB-071 timing: second click posts 1 again', click_post(post))
    check('FB-071 timing: second partial post finishes', server:wait(function() return post.posting == nil and server:pending() == 0 end, 80))
    check('FB-071 timing: listings reload after second partial post', server:wait(ready_for('2589:0'), 80))
    server:ticks(3)
    check('FB-071 timing: server received two posts of 1 and quantity is still 1',
      #server.posts == 2 and server.posts[1].quantity == 1 and server.posts[2].quantity == 1
      and server:bag_count(2589) == 18 and post.post_quantity() == 1)

    -- 3. Type 12 and post 12 of 18 -> remaining is 6, quantity clamps down to 6!
    post.stack_count_input:SetNumber(12)
    check('FB-071 timing: post 12 of 18 clicked', click_post(post))
    check('FB-071 timing: 12-unit partial post finishes', server:wait(function() return post.posting == nil and server:pending() == 0 end, 80))
    check('FB-071 timing: listings reload after 12-unit post', server:wait(ready_for('2589:0'), 80))
    server:ticks(3)
    check('FB-071 timing: quantity clamps to remaining 6 (not 12)',
      server:bag_count(2589) == 6 and post.post_quantity() == 6 and post.stack_count_input.max_value == 6)

    -- 4. Post the final 6 -> advances to Rough Stone (10 in bags) starting at Max (10)
    check('FB-071 timing: post final 6 clicked', click_post(post))
    check('FB-071 timing: final post finishes', server:wait(function() return post.posting == nil and server:pending() == 0 end, 80))
    check('FB-071 timing: advances to Rough Stone at Max (10)',
      server:wait(ready_for('2835:0'), 80) and post.post_quantity() == 10)

    post_teardown(server, post)
  end)
  try('Blackwater: a visit binds prices, posting memory, crafting and delayed scans', function()
    local a, h = module('aux'), module('aux.core.history')
    local tip, post, search = module('aux.core.tooltip'), module('aux.tabs.post'), module('aux.tabs.search')
    local scan = module('aux.core.scan')
    local server = new_server(env)
    server.throttle = 0
    local id = 997001
    local key = id .. ':0'
    server.items[id] = {name = 'Market Cloth', commodity = true, vendor = 1}
    server.listings[id] = {{price = 65, quantity = 50}}
    server:install()
    local npc, group, side = 15677, nil, 'Horde'
    rawset(G, 'UnitGUID', function(unit)
      if unit == 'npc' and npc then return 'Creature-0-1-2-3-' .. npc .. '-ABCD' end
      if unit == 'target' then error('the market must not depend on the target') end
    end)
    rawset(G, 'UnitFactionGroup', function(unit)
      if unit == 'player' then return side end
      return group
    end)
    local config = a.character_data.tooltip
    local saved_settings = {}
    for k, v in pairs(config) do saved_settings[k] = v end
    config.daily, config.value, config.usually, config.merchant_sell = true, true, true, true
    config.money_icons, config.inventory, config.crate = false, false, false
    local function tooltip(item)
      local lines = {}
      tip.extend_tooltip({AddLine = function(_, text)
        lines[#lines+1] = text:gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r',''):gsub('FONT_COLOR_CODE_CLOSE','')
      end}, server:link(item or id), 1)
      return table.concat(lines, '\n')
    end
    local function sample(price, age, house)
      h.write_record(key, {day = h.today(), low = price, market = price, units = 25,
        seen = time() - age, points = {}}, house)
    end
    local recipe = {reagents = {{item_id = id, count = 3}}}
    env.fire('AUCTION_HOUSE_CLOSED')
    sample(90, 5*3600, 'faction')
    post.write_settings({duration=2, start_price=70, buyout_price=90, hidden=false}, key)
    env.fire('AUCTION_HOUSE_SHOW')
    check('Booty Bay recognized from the interacting NPC', a.market == 'blackwater' and a.market_label:GetText() == 'Blackwater')
    check('Blackwater starts empty; faction data and its age still show',
      tooltip():find('Blackwater\nNo price history\nHorde\nValue: 0%.90 %(100%%%)  5h') ~= nil)
    check('Blackwater starts without remembered bid or buyout', post.read_settings(key).buyout_price == 0 and post.read_settings(key).start_price == 0)
    post.write_settings({duration=3, start_price=10, buyout_price=18, hidden=true}, key)
    sample(18, 12*60, 'blackwater')
    local text = tooltip()
    check('both groups in order with independent ages and a single vendor line',
      text:find('Blackwater\nValue: 0%.18 %(100%%%)  12m\nToday: 0%.18 %(100%%%)\nHorde\nValue: 0%.90 %(100%%%)  5h') and select(2,text:gsub('Vendor:', '')) == 1)
    check('Blackwater crafting and faction public APIs', search.recipe_usual_cost(recipe) == 54
      and G.AuxForeverAPI.GetLatestPrice(id) == 90 and G.AuxForeverAPI.GetUsualPrice(id) == 90)
    config.value, config.usually = false, false
    check('Today alone groups prices without Value', tooltip():find('Blackwater\nToday:') and not tooltip():find('Value:'))
    config.daily = false
    check('no auction headers when both price lines are off', not tooltip():find('Blackwater') and tooltip():find('Vendor:'))
    config.value, config.daily = true, true
    h.store_for('faction').data[key] = nil
    side = 'Alliance'
    check('a missing Alliance history is explicit', tooltip():find('Alliance\nNo price history', 1, true))
    h.store_for('blackwater').data[key] = nil
    check('neither house has history', select(2, tooltip():gsub('No price history','')) == 2)
    sample(90, 5*3600, 'faction')
    side = 'Horde'
    local old_visit = a.market_visit()
    scan.start{type='list', queries={{item_keys={server:key(id)}}}}
    check('old visit has a search awaiting an answer', scan.is_scanning() and server:pending() > 0)
    a.market_change_button:Click()
    a.market_faction_button:Click()
    check('correction cancels the delayed read and changes the session', not scan.is_scanning()
      and a.market_visit() ~= old_visit and h.latest(key) == 90 and h.latest(key,'blackwater') == nil)
    check('faction prices intact and duration and visibility shared', post.read_settings(key).buyout_price == 90
      and post.read_settings(key).start_price == 70 and post.read_settings(key).duration == 3 and post.read_settings(key).hidden)
    a.choose_market('blackwater',old_visit)
    check('a stale choice is ignored', a.market == 'faction')
    local old_send = G.C_AuctionHouse.SendSearchQuery
    local requests_at_correction = #server.requests
    rawset(G.C_AuctionHouse, 'SendSearchQuery', function(...)
      server.listings[id] = {{price = 65, quantity = 50}}
      return old_send(...)
    end)
    server.listings[id] = {{price = 9, quantity = 50}}
    scan.start{type='list', queries={{item_keys={server:key(id)}}}}
    check('the replacement waits for the old same-item answer', #server.requests == requests_at_correction)
    check('new search records only in its selected market', server:wait(function() return not scan.is_scanning() end,80)
      and h.latest(key) == 65 and h.market_value(key) == 65 and h.latest(key,'blackwater') == nil)
    rawset(G.C_AuctionHouse, 'SendSearchQuery', old_send)
    env.fire('AUCTION_HOUSE_CLOSED')
    env.fire('PLAYER_LOGIN')
    env.fire('AUCTION_HOUSE_SHOW')
    check('saved correction overrides Booty Bay recognition after login', a.market == 'faction' and not a.market_prompt:IsShown())
    a.market_change_button:Click()
    a.market_blackwater_button:Click()
    check('Blackwater bid and buyout still remembered', post.read_settings(key).buyout_price == 18 and post.read_settings(key).start_price == 10)
    sample(23, 12 * 60, 'blackwater')
    local both_prices = tooltip()
    env.fire('AUCTION_HOUSE_CLOSED')
    check('closing keeps both tooltip prices and restores faction crafting',
      both_prices:find('Blackwater\nValue: 0%.23') and both_prices:find('Horde\nValue: 0%.65')
      and tooltip() == both_prices and search.recipe_usual_cost(recipe) == 195)
    npc, group = 998765, nil
    local auto = a.account_data.auto_full_scan
    a.account_data.auto_full_scan = true
    local auto_calls, at_market = 0, nil
    rawset(a,'start_full_scan',function() auto_calls = auto_calls + 1; at_market = a.market end)
    env.fire('AUCTION_HOUSE_SHOW')
    check('unfamiliar NPC prompts before auto Full scan', a.market_prompt:IsShown() and auto_calls == 0)
    a.market_blackwater_button:Click()
    check('auto Full scan starts in chosen house', auto_calls == 1 and at_market == 'blackwater')
    env.fire('AUCTION_HOUSE_CLOSED')
    env.fire('AUCTION_HOUSE_SHOW')
    check('stable unfamiliar NPC remembered', not a.market_prompt:IsShown() and a.market == 'blackwater')
    env.fire('AUCTION_HOUSE_CLOSED')
    npc = nil
    env.fire('AUCTION_HOUSE_SHOW')
    a.market_blackwater_button:Click()
    env.fire('AUCTION_HOUSE_CLOSED')
    env.fire('AUCTION_HOUSE_SHOW')
    check('no stable ID asks again', a.market_prompt:IsShown())
    env.fire('AUCTION_HOUSE_CLOSED')
    group = side
    env.fire('AUCTION_HOUSE_SHOW')
    check('faction auctioneer recognized without target', a.market == 'faction' and not a.market_prompt:IsShown())
    check('a faction auctioneer shows both tooltip prices', tooltip() == both_prices)
    a.account_data.auto_full_scan = auto
    rawset(a, 'start_full_scan', nil)
    a.faction_data.auctioneers['15677'], a.faction_data.auctioneers['998765'] = nil, nil
    for k,v in pairs(saved_settings) do config[k]=v end
    rawset(G,'UnitFactionGroup',nil)
    rawset(G,'UnitGUID',nil)
    server:restore()
  end)

  try('Blackwater: Full scans and cleanup use their originating stores', function()
    local a, h, scan = module('aux'), module('aux.core.history'), module('aux.core.scan')
    local server = new_server(env)
    local id = 997002
    local key = id .. ':0'
    server.items[id] = {name = 'Full Scan Cloth', commodity = true}
    server:install()
    rawset(G, 'UnitGUID', function(unit)
      if unit == 'npc' then return 'Creature-0-1-2-3-15681-ABCD' end
    end)
    rawset(G.C_AuctionHouse, 'ReplicateItems', function() end)
    rawset(G.C_AuctionHouse, 'GetNumReplicateItems', function() return 1 end)
    local price = 21
    rawset(G.C_AuctionHouse, 'GetReplicateItemInfo', function()
      return 'Full Scan Cloth', 1, 25, 1, true, 1, nil, 0, 0, 25 * price, 0, false, nil, 'Seller', nil, 0, id, true
    end)
    rawset(G.C_AuctionHouse, 'GetReplicateItemLink', function() return server:link(id) end)
    local function full_scan()
      return scan.start{type = 'list', get_all = true, quiet = true, queries = {{blizzard_query = {}}}}
    end
    local prior_cooldown = a.account_data.replicate_time
    local prior_scan = a.faction_data.last_full_scan
    env.fire('AUCTION_HOUSE_SHOW')
    full_scan()
    env.fire('REPLICATE_ITEM_LIST_UPDATE')
    check('finished Blackwater Full scan saves its price and own freshness',
      server:wait(function() return not scan.is_scanning() end, 100) and h.latest(key) == 21
      and h.latest(key, 'faction') == nil and a.faction_data.blackwater.last_full_scan > 0
      and a.faction_data.last_full_scan == prior_scan)
    local blackwater_scan = a.faction_data.blackwater.last_full_scan
    full_scan()
    a.market_change_button:Click()
    a.market_faction_button:Click()
    price = 79
    env.fire('REPLICATE_ITEM_LIST_UPDATE')
    server:ticks(35)
    check('cancelled Full scan leaves both histories and freshness alone',
      h.latest(key) == nil and h.latest(key, 'blackwater') == 21
      and a.faction_data.blackwater.last_full_scan == blackwater_scan and a.faction_data.last_full_scan == prior_scan)
    full_scan()
    env.fire('REPLICATE_ITEM_LIST_UPDATE')
    check('faction Full scan later saves its own price, including its independent daily low',
      server:wait(function() return not scan.is_scanning() end, 100) and h.latest(key) == 79 and h.market_value(key) == 79)
    local d = h.today()
    h.write_record('997003:0', {day = d - 100, low = 50, points = {}}, 'blackwater')
    h.record_view('997003:0', {80, 10}, 'faction')
    local forgotten
    aux.coro_thread(function() forgotten = h.forget_old_prices(d + 1, 'blackwater') end)
    server:wait(function() return forgotten ~= nil end, 80)
    check('background cleanup uses its own history even with the faction window open',
      forgotten == 1 and h.latest('997003:0', 'blackwater') == nil and h.latest('997003:0') == 80)
    a.account_data.replicate_time = prior_cooldown
    a.faction_data.last_full_scan = prior_scan
    a.faction_data.auctioneers['15681'] = nil
    env.fire('AUCTION_HOUSE_CLOSED')
    for _, api in ipairs{'ReplicateItems', 'GetNumReplicateItems', 'GetReplicateItemInfo', 'GetReplicateItemLink'} do
      rawset(G.C_AuctionHouse, api, nil)
    end
    rawset(G, 'UnitGUID', nil)
    env.fire('AUCTION_HOUSE_SHOW')
    server:restore()
  end)

  try('Full scan diagnostics explain missing market prices', function()
    local a, h, scan, info = module('aux'), module('aux.core.history'), module('aux.core.scan'), module('aux.util.info')
    local server = new_server(env)
    local rose, good, bid, uncached = 997011, 997012, 997013, 997014
    local rose_key, good_key, bid_key = rose .. ':0', good .. ':0', bid .. ':0'
    server.items[rose] = {name = 'Scan Test Rosecap', commodity = true}
    server.items[good] = {name = 'Scan Test Cloth', commodity = true}
    server.items[bid] = {name = 'Scan Test Ring'}
    server:install()

    local rows = {
      {id = rose, ready = true, buyout = 2000},
      {id = rose, ready = false, buyout = 3000},
      {id = good, ready = true, buyout = 4400},
      {id = bid, ready = true, buyout = 0},
      {id = uncached, ready = true, buyout = 5000},
      {ready = false},
    }
    rawset(G.C_AuctionHouse, 'ReplicateItems', function() end)
    rawset(G.C_AuctionHouse, 'GetNumReplicateItems', function() return #rows end)
    rawset(G.C_AuctionHouse, 'GetReplicateItemInfo', function(index)
      local row = rows[index + 1]
      return 'Scan Test', 1, 10, 1, true, 1, nil, 0, 0, row.buyout, 0, false, nil, 'Seller', nil, 0, row.id, row.ready
    end)
    rawset(G.C_AuctionHouse, 'GetReplicateItemLink', function(index) return server:link(rows[index + 1].id) end)
    local data = a.faction_data
    local previous_log, previous_blackwater_log = data.full_scan_log, data.blackwater.full_scan_log
    local previous_cooldown, previous_scan = a.account_data.replicate_time, data.last_full_scan
    local previous_capture, previous_dump = G.AuxForeverScanDump, G.AUX_FOREVER_SCAN_DUMP
    dofile(dir .. '../auxForever_ScanDump/capture.lua')
    data.blackwater.full_scan_log = nil
    h.record_view(rose_key, {300, 10}, 'faction')
    local original_date = h.read_record(rose_key, 'faction').seen
    local function start(verify)
      return scan.start{type = 'list', get_all = true, quiet = true, verify_commodities = verify,
        queries = {{blizzard_query = {}}}}
    end
    G.SlashCmdList.AUX('debug scan raw arm')
    start()
    env.fire('REPLICATE_ITEM_LIST_UPDATE')
    check('diagnostic test scan finishes its retry wait', server:wait(function() return not scan.is_scanning() end, 450))
    local log = data.full_scan_log
    check('diagnostic counts rows, buyouts and committed price records', log and log.total == 6 and log.read == 3
      and log.without_buyout == 1 and log.unread == 3 and log.saved == 1 and log.partial == 1)
    check('diagnostic separates incomplete rows with buyouts, missing item data and unidentified rows', log
      and log.unread_reasons.incomplete_with_buyout == 1 and log.unread_reasons.item_data == 1
      and log.unread_reasons.no_item_id == 1 and log.unidentified == 1)
    check('diagnostic leaves Rosecap market price and timestamp intact and still records its daily low',
      h.latest(rose_key, 'faction') == 300 and h.read_record(rose_key, 'faction').seen == original_date
      and h.market_value(rose_key, 'faction') == 200 and h.latest(good_key, 'faction') == 440)
    check('diagnostic can distinguish a written item and a bid-only item', log and log.results[good_key] == 'saved'
      and log.bid_only[bid] and h.latest(bid_key, 'faction') == nil)
    local dump = G.AUX_FOREVER_SCAN_DUMP
    local responses = dump and table.concat(dump.chunks, '\n') or ''
    check('raw capture records all initial rows and the actual rejected retry response', dump and dump.auctions == #rows
      and responses:find('P,initial', 1, true) and responses:find('P,retry', 1, true)
      and responses:find('I,1,@1,1,10,1,T,1,-,0,0,3000,0,F,-,@2,-,0,' .. rose .. ',F', 1, true)
      and responses:find('I,5,', 1, true) and responses:find('R,1', 1, true))
    check('raw capture includes side reads, keeps the rejected rows and finalizes on completion', dump and dump.finished_at
      and dump.outcome == 'completed with unread auctions' and responses:find('L,0,', 1, true)
      and responses:find('N,0,6', 1, true) and dump.unsupported == nil)
    local chat = {}
    local old_add_message = rawget(G.DEFAULT_CHAT_FRAME, 'AddMessage')
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', function(_, line) chat[#chat + 1] = line end)
    G.SlashCmdList.AUX('debug scan Scan Test Rosecap')
    local report = table.concat(chat, ' ')
    check('diagnostic item command explains the saved decision and which fields were missing',
      report:find('Market price withheld', 1, true) and report:find('with positive buyout and quantity', 1, true))
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', old_add_message)

    local other, gear = 997015, 997016
    server.items[other] = {name = 'Scan Test Dust', commodity = true}
    server.items[gear] = {name = 'Scan Test Sword'}
    rows[#rows + 1] = {id = other, ready = false, buyout = 5}
    rows[#rows + 1] = {id = gear, ready = false, buyout = 1}
    server.listings[rose] = {{price = 650, quantity = 50}, {price = 750, quantity = 100}}
    server.listings[other] = {{price = 700, quantity = 100}, {price = 900, quantity = 100}}
    local get_tier = G.C_AuctionHouse.GetCommoditySearchResultInfo
    G.C_AuctionHouse.GetCommoditySearchResultInfo = function(id, i)
      if id == other and i == 2 then return nil end
      return get_tier(id, i)
    end
    server.commodity_search_key_event = true
    start(true)
    env.fire('REPLICATE_ITEM_LIST_UPDATE')
    check('Full scan finishes its independent verification requests', server:wait(function() return not scan.is_scanning() end, 450))
    local verification = data.full_scan_log
    local latest, units = h.today_market(rose_key, 'faction')
    check('Full scan saves the complete independently verified commodity price and all its units',
      verification.verified == 1 and verification.results[rose_key] == 'verified' and latest == 650 and units == 150)
    check('Full scan does not price incomplete commodity responses or guess a gear suffix',
      verification.verification_attempts == 2 and verification.verification_candidates == 2
      and verification.verification_failures.invalid == 1 and verification.verification_failures.no_response == 0
      and h.latest(other .. ':0', 'faction') == nil and h.latest(gear .. ':0', 'faction') == nil)
    G.C_AuctionHouse.GetCommoditySearchResultInfo = get_tier
    start()
    scan.abort()
    check('diagnostic records where a scan was stopped', data.full_scan_log
      and data.full_scan_log.outcome == 'stopped' and data.full_scan_log.phase == 'waiting for the auction house')

    for _, key in ipairs{rose_key, good_key, bid_key} do data.history[key] = nil end
    for _, id in ipairs{rose, good, bid} do a.account_data.items[id] = nil end
    a.account_data.item_ids['scan test rosecap'] = nil
    a.account_data.item_ids['scan test cloth'] = nil
    a.account_data.replicate_time, data.last_full_scan = previous_cooldown, previous_scan
    data.full_scan_log, data.blackwater.full_scan_log = previous_log, previous_blackwater_log
    G.AuxForeverScanDump, G.AUX_FOREVER_SCAN_DUMP = previous_capture, previous_dump
    for _, api in ipairs{'ReplicateItems', 'GetNumReplicateItems', 'GetReplicateItemInfo', 'GetReplicateItemLink'} do
      rawset(G.C_AuctionHouse, api, nil)
    end
    server:restore()
  end)

  try('Rosecap trace captures verification and the manual Full search', function()
    local a, h, scan, search = module('aux'), module('aux.core.history'), module('aux.core.scan'), module('aux.tabs.search')
    local server = new_server(env)
    local rose, other = 249424, 997043
    local rose_key, other_key = rose .. ':0', other .. ':0'
    server.items[rose] = {name = 'Rosecap', commodity = true}
    server.items[other] = {name = 'Trace Test Cloth', commodity = true}
    server.listings[rose] = {{price = 650, quantity = 50}, {price = 750, quantity = 100}}
    server.listings[other] = {{price = 900, quantity = 5}}
    server:install()
    local C = G.C_AuctionHouse
    local data = a.faction_data
    local previous_log, previous_trace = data.full_scan_log, data.rosecap_trace
    local previous_cooldown, previous_scan, previous_full = a.account_data.replicate_time, data.last_full_scan, a.account_data.full_search
    local previous_rose, previous_other = data.history[rose_key], data.history[other_key]
    server:ticks(1)
    local listeners_before = a.listener_count()
    local rows = {{rose, true}, {rose, false}, {other, true}, {other, true}, {other, false}}
    rawset(C, 'ReplicateItems', function() end)
    rawset(C, 'GetNumReplicateItems', function() return #rows end)
    rawset(C, 'GetReplicateItemInfo', function(index)
      local row = rows[index + 1]
      return 'Trace Test', 1, 10, 1, true, 1, nil, 0, 0, 3000, 0, false, nil, 'Seller', nil, 0, row[1], row[2]
    end)
    rawset(C, 'GetReplicateItemLink', function(index) return server:link(rows[index + 1][1]) end)
    rawset(G, 'C_Timer', {After = function(seconds, f) server:after(seconds, f) end})
    local original_key_info, get_browse, send_browse = C.GetItemKeyInfo, C.GetBrowseResults, C.SendBrowseQuery
    local rose_metadata = 'unavailable'
    rawset(C, 'GetItemKeyInfo', function(key)
      if key.itemID == rose then
        if key.itemLevel == 0 or rose_metadata == 'negative' then return {isCommodity = false} end
        if rose_metadata == 'unavailable' then return nil end
      end
      return original_key_info(key)
    end)
    rawset(C, 'GetBrowseResults', function()
      local results = get_browse()
      for _, row in ipairs(results) do
        if row.itemKey.itemID == rose then row.itemKey.itemLevel = 45 end
      end
      return results
    end)
    local exact_rose_browses = 0
    rawset(C, 'SendBrowseQuery', function(query)
      for _, filter in ipairs(query.filters) do
        if query.searchString == 'Rosecap' and filter == G.Enum.AuctionHouseFilter.ExactMatch then
          exact_rose_browses = exact_rose_browses + 1
        end
      end
      return send_browse(query)
    end)
    local chat = {}
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', function(_, line) chat[#chat + 1] = line end)
    h.record_view(rose_key, {300, 10}, 'faction')
    local function start(verify)
      scan.start{type = 'list', get_all = true, quiet = true, verify_commodities = verify,
        queries = {{blizzard_query = {}}}}
      env.fire('REPLICATE_ITEM_LIST_UPDATE')
    end
    G.SlashCmdList.AUX('debug scan rosecap arm')
    start(false)
    scan.abort()
    check('an automatic Full scan leaves the Rosecap trace armed', data.rosecap_trace == previous_trace)

    local send = C.SendSearchQuery
    local rose_sends = 0
    local send_order = {}
    local generic_signal_only
    rawset(C, 'SendSearchQuery', function(key, ...)
      send_order[#send_order + 1] = key.itemID
      if key.itemID == rose and generic_signal_only then
        env.fire('AUCTION_HOUSE_NEW_RESULTS_RECEIVED', key)
        return
      end
      if key.itemID == rose and rose_sends < 2 then
        rose_sends = rose_sends + 1
        if rose_sends == 1 then
          env.fire('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED')
          return
        end
        env.fire('COMMODITY_SEARCH_RESULTS_RECEIVED', rose)
        env.fire('AUCTION_HOUSE_NEW_RESULTS_RECEIVED', {itemID = rose, itemLevel = 42})
        server.delay = 7
        send(key, ...)
        server.delay = 1
        return
      end
      return send(key, ...)
    end)
    start(true)
    check('the armed Full scan finishes with delayed Rosecap verification', server:wait(function() return not scan.is_scanning() end, 450))
    local trace = data.rosecap_trace
    local phase = trace and trace.verification
    local first, second = phase and phase.requests[1], phase and phase.requests[2]
    check('verification browses for the actual Rosecap key when the constructed key failed eligibility',
      exact_rose_browses == 1 and trace and trace.lookup and trace.lookup.key == 'key 249424/45/0/0'
      and trace.lookup.outcome == 'found the exact Rosecap key' and trace.lookup.metadata == 'unavailable'
      and send_order[1] == rose and send_order[2] == rose and send_order[3] == other)
    check('the trace records the real request key, readiness, and the drop before the retry',
      first and first.sent and first.ready_at_send and first.key == 'key 249424/45/0/0'
      and first.outcome == 'dropped' and first.events[1] and first.events[1].event == 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED')
    check('the trace records receipts and a mismatched key without accepting either event',
      second and second.outcome == 'no matching response'
      and second.events[1] and second.events[1].event == 'COMMODITY_SEARCH_RESULTS_RECEIVED' and not second.events[1].matched
      and second.events[2] and second.events[2].payload == 'key 249424/42/nil/nil' and not second.events[2].matched)
    server:ticks(20)
    local late = second and second.events[3]
    check('the trace captures the late response, completion flag and totals after the original request stopped',
      late and late.event == 'COMMODITY_SEARCH_RESULTS_UPDATED' and late.matched and late.after_wait
      and late.at - second.sent >= 7 and late.snapshot.full and late.snapshot.tiers == 2 and late.snapshot.units == 150)
    check('the late diagnostic event does not update the market price', h.latest(rose_key, 'faction') == 300
      and data.full_scan_log.verification_failures.no_response == 1)
    server:ticks(105)
    check('the verification trace removes its temporary listeners', phase and phase.observed_until and a.listener_count() == listeners_before)

    rose_metadata = 'ready'
    aux.set_tab(1)
    search.frame:Show()
    search.update_mode(search.NORMAL_MODE)
    search.full_button:Click()
    search.search_box:SetText('Rosecap/exact')
    search.execute(nil, false)
    check('the manual Full Rosecap comparison finishes', server:wait(function() return not scan.is_scanning() end, 100))
    local comparison = trace and trace.comparison
    check('the manual Full search trace records its own request and saved quote with total units',
      comparison and comparison.outcome == 'completed' and comparison.pages == 'complete'
      and comparison.requests[1] and comparison.requests[1].outcome == 'COMMODITY_SEARCH_RESULTS_UPDATED'
      and comparison.saved and comparison.saved.price == 650 and comparison.saved.units == 150)
    G.SlashCmdList.AUX('debug scan rosecap show')
    local report = table.concat(chat, ' ')
    check('the chat report shows the verification and comparison results', report:find('after wait', 1, true)
      and report:find('Manual Full search saved 650 copper from 150 units', 1, true))
    server:ticks(105)

    rose_metadata = 'negative'
    generic_signal_only = true
    h.record_view(rose_key, {660, 150}, 'faction')
    G.SlashCmdList.AUX('debug scan rosecap arm')
    start(true)
    check('the armed Rosecap verification finishes with only a generic key event', server:wait(function() return not scan.is_scanning() end, 450))
    local previously_cached = data.rosecap_trace
    local generic = previously_cached and previously_cached.verification.requests[1].events[1]
    check('the generic key event alone cannot save cached Rosecap results',
      generic and generic.event == 'AUCTION_HOUSE_NEW_RESULTS_RECEIVED' and not generic.matched and generic.snapshot.full
      and previously_cached.verified_price == nil and h.latest(rose_key, 'faction') == 660)
    generic_signal_only = false

    server.listings[rose] = {{price = 500, quantity = 50}, {price = 550, quantity = 100}}
    local reported_quantity = C.GetCommoditySearchResultsQuantity
    rawset(C, 'GetCommoditySearchResultsQuantity', function(id)
      return reported_quantity(id) + (id == rose and 1 or 0)
    end)
    G.SlashCmdList.AUX('debug scan rosecap arm')
    start(true)
    check('the armed Rosecap verification finishes with a quantity mismatch', server:wait(function() return not scan.is_scanning() end, 450))
    local invalid = data.rosecap_trace
    check('the real browse key cannot authorize a price when reported units do not match',
      invalid and invalid.validation and invalid.validation.units_read == 150
      and invalid.validation.reported_units == 151 and invalid.verified_price == nil and h.latest(rose_key, 'faction') == 660)
    rawset(C, 'GetCommoditySearchResultsQuantity', reported_quantity)

    G.SlashCmdList.AUX('debug scan rosecap arm')
    start(true)
    check('the armed Rosecap verification finishes with a complete reply', server:wait(function() return not scan.is_scanning() end, 450))
    local verified = data.rosecap_trace
    check('a complete commodity reply can verify the exact Rosecap key with negative metadata',
      verified and verified.verified_price and verified.verified_price.price == 500 and verified.verified_price.units == 150
      and verified.lookup and verified.lookup.metadata == 'not classified as a commodity'
      and verified.verification.requests[1] and verified.verification.requests[1].key == 'key 249424/45/0/0'
      and verified.verification_result == 'complete search saved' and h.latest(rose_key, 'faction') == 500)
    server:ticks(105)

    search.frame:Hide()
    scan.abort()
    data.rosecap_trace, data.full_scan_log = previous_trace, previous_log
    data.history[rose_key], data.history[other_key] = previous_rose, previous_other
    a.account_data.items[rose], a.account_data.items[other] = nil, nil
    a.account_data.item_ids.rosecap, a.account_data.item_ids['trace test cloth'] = nil, nil
    a.account_data.replicate_time, data.last_full_scan, a.account_data.full_search = previous_cooldown, previous_scan, previous_full
    rawset(G, 'C_Timer', nil)
    rawset(G.DEFAULT_CHAT_FRAME, 'AddMessage', nil)
    for _, api in ipairs{'ReplicateItems', 'GetNumReplicateItems', 'GetReplicateItemInfo', 'GetReplicateItemLink',
      'SendSearchQuery', 'SendBrowseQuery', 'GetBrowseResults', 'GetItemKeyInfo', 'GetCommoditySearchResultsQuantity'} do
      rawset(C, api, nil)
    end
    server:restore()
  end)

  try('Full scan commodity verification respects its wider budget and candidate limit', function()
    local a, h, scan = module('aux'), module('aux.core.history'), module('aux.core.scan')
    local server = new_server(env)
    local base, count, silent, attempts = 997050, 0, 0, {}
    for offset = 1, 45 do
      local id = base + offset
      server.items[id] = {name = 'Verification Test ' .. offset, commodity = true}
      server.listings[id] = {{price = 500 + offset, quantity = 10}}
    end
    server:install()
    local C = G.C_AuctionHouse
    local send = C.SendSearchQuery
    rawset(C, 'SendSearchQuery', function(key, ...)
      attempts[#attempts + 1] = {at = G.GetTime(), id = key.itemID}
      if #attempts > silent then return send(key, ...) end
    end)
    rawset(C, 'ReplicateItems', function() end)
    rawset(C, 'GetNumReplicateItems', function() return count end)
    rawset(C, 'GetReplicateItemInfo', function(index)
      return '', 1, 10, 1, true, 1, nil, 0, 0, 500, 0, false, nil, 'Seller', nil, 0, base + index + 1, false
    end)

    local data = a.faction_data
    local previous_log, previous_blackwater_log = data.full_scan_log, data.blackwater.full_scan_log
    local previous_cooldown, previous_scan = a.account_data.replicate_time, data.last_full_scan
    data.blackwater.full_scan_log = nil
    local advertised_budget
    local function start(number, ignored)
      count, silent, attempts = number, ignored, {}
      scan.start{type = 'list', get_all = true, quiet = true, verify_commodities = true,
        queries = {{blizzard_query = {}}}, on_verify = function(_, seconds) advertised_budget = seconds end}
      env.fire('REPLICATE_ITEM_LIST_UPDATE')
    end
    local function done() return not scan.is_scanning() end
    local late_key = (base + 8) .. ':0'
    start(8, 7)
    check('commodity verification finishes after using more than the old 30-second budget', server:wait(done, 950))
    local late = data.full_scan_log
    check('a candidate reached after seven five-second waits can refresh the price',
      #attempts == 8 and attempts[8].id == base + 8 and attempts[8].at - attempts[1].at >= 35
      and late.verification_failures.no_response == 7 and late.verified == 1 and h.latest(late_key, 'faction') == 508)
    local report = table.concat(scan.full_scan_report(), ' ')
    check('verification ends when the candidates finish and reports the time used and the limit',
      advertised_budget == 180 and late.verification_seconds >= 35 and late.verification_seconds < 40
      and late.verification_budget == 180 and report:find('Commodity verification took', 1, true)
      and report:find('limit 3m 00s', 1, true))

    start(45, 45)
    check('verification with silent responses stops at the three-minute ceiling', server:wait(done, 2300))
    local ceiling = data.full_scan_log
    check('the timeout bounds attempts and leaves unverified prices intact',
      ceiling.verification_seconds >= 180 and ceiling.verification_seconds < 181
      and #attempts >= 35 and #attempts < 40 and ceiling.verification_failures.no_response == #attempts
      and h.latest(late_key, 'faction') == 508)

    server.delay, server.throttle = 0.1, 0
    start(45, 0)
    check('verification with fast replies also stops when it reaches the candidate cap', server:wait(done, 500))
    local capped = data.full_scan_log
    check('the candidate cap is still 40 and can finish before the time limit',
      #attempts == 40 and capped.verification_candidates == 45 and capped.verified == 40
      and capped.verification_seconds < 180 and h.latest((base + 41) .. ':0', 'faction') == nil)

    start(45, 45)
    check('verification can be stopped while it waits on the server', server:wait(function() return #attempts == 1 end, 450))
    scan.abort()
    server:ticks(70)
    check('stopping verification clears the scan and prevents later sends',
      done() and data.full_scan_log.outcome == 'stopped' and #attempts == 1)

    data.full_scan_log, data.blackwater.full_scan_log = previous_log, previous_blackwater_log
    a.account_data.replicate_time, data.last_full_scan = previous_cooldown, previous_scan
    for offset = 1, 45 do
      local id = base + offset
      data.history[id .. ':0'] = nil
      a.account_data.items[id] = nil
      a.account_data.item_ids['verification test ' .. offset] = nil
    end
    for _, api in ipairs{'ReplicateItems', 'GetNumReplicateItems', 'GetReplicateItemInfo', 'SendSearchQuery'} do
      rawset(C, api, nil)
    end
    server:restore()
  end)

  try('Blackwater: Sniper searches local listings for faction resale', function()
    local a, h, sniper = module('aux'), module('aux.core.history'), module('aux.tabs.sniper')
    local server = new_server(env)
    local function item(id, faction, blackwater, vendor)
      local key = id .. ':0'
      server.items[id] = {name='Cloth '..id, commodity=true, vendor=vendor or 1}
      server.listings[id] = {{price=100, quantity=1}, {price=105, quantity=200}}
      for house, price in pairs({faction=faction,blackwater=blackwater}) do
        h.write_record(key,{day=h.today(),points={{day=h.today()-1,value=price,units=20},
          {day=h.today()-2,value=price,units=20},{day=h.today()-3,value=price,units=20}}},house)
      end
    end
    item(997011,1000,105)
    server.items[997011].max_stack = 1
    item(997012,105,1000)
    item(997013,nil,105,500)
    item(997014,1000,1000)
    item(997015,3900,999)
    item(997016,3900,999)
    item(997017,3900,20)
    item(997018,80000,37599)
    server.items[997018].commodity = false
    server.listings[997015] = {{price = 95, quantity = 1}, {price = 100, quantity = 80}}
    server.listings[997016] = {{price = 100, quantity = 1}, {price = 3900, quantity = 2}}
    server:install()
    local profit, percent = a.account_data.sniper_profit, a.account_data.sniper_percent
    a.account_data.sniper_profit, a.account_data.sniper_percent = 1, 60
    -- Read a faction price wall, then visit Blackwater within the 15-minute window.
    server.listings[997011], server.listings[997012], server.listings[997013] = {}, {}, {}
    env.fire('AUCTION_HOUSE_SHOW')
    local scan = module 'aux.core.scan'
    local function scan_faction_prices()
      scan.start{type = 'list', queries = {{item_keys = {server:key(997015), server:key(997016)}}}}
      return server:wait(function() return not scan.is_scanning() end, 100)
    end
    check('regular faction searches record the recent prices', scan_faction_prices()
      and G.AuxForeverAPI.GetLatestPrice(997015) == 100 and G.AuxForeverAPI.GetLatestPrice(997016) == 100)
    local thin_view = h.read_record('997016:0', 'faction')
    thin_view.seen = time() - 28 * 60
    h.write_record('997016:0', thin_view, 'faction')
    -- This record represents a fresh price already available when opening Blackwater.
    h.record_view('997017:0', {100, 1}, 'faction')
    h.record_view('997018:0', {8899, 1}, 'faction')
    local frog_view = h.read_record('997018:0', 'faction')
    frog_view.seen = time() - 42 * 60
    h.write_record('997018:0', frog_view, 'faction')
    for id = 997015, 997018 do server.listings[id] = {} end
    aux.set_tab(2)
    sniper.start()
    check('faction round verifies a candidate against its live price wall', server:wait(function() return sniper.round > 0 end,300))
    sniper.stop()
    env.fire('AUCTION_HOUSE_CLOSED')
    rawset(G,'UnitGUID',function(unit) if unit=='npc' then return 'Creature-0-1-2-3-9858-ABCD' end end)
    env.fire('AUCTION_HOUSE_SHOW')
    for id=997011,997013 do server.listings[id]={{price=100,quantity=1},{price=105,quantity=200}} end
    server.listings[997015] = {{price = 999, quantity = 73}}
    server.listings[997016] = {{price = 999, quantity = 73}}
    server.listings[997017] = {{price = 20, quantity = 10}}
    server.listings[997018] = {{price = 37599, quantity = 1}}
    aux.set_tab(2)
    sniper.start()
    check('Blackwater round completes', server:wait(function() return sniper.round > 0 end,300))
    sniper.stop()
    local found = {}
    for _,deal in ipairs(sniper.shown_deals()) do found[deal.item_id]=deal end
    check('faction-only resale deal survives the low Blackwater wall through verification', found[997011] and found[997011].deal_reason=='usual')
    check('deal attractive only for Blackwater resale is excluded', not found[997012])
    check('no faction history still permits below-vendor deals', found[997013] and found[997013].deal_reason=='vendor')
    check('a recent faction wall caps the Blackwater comparison', not found[997014])
    check('a regular faction Full search caps Blue Firework resale', not found[997015])
    check('a 28-minute-old 1s faction Value rules out paying 9s 99c', not found[997016])
    check('a 42-minute-old 88s 99c faction Value rules out paying 3g 75s 99c', not found[997018])
    check('a genuine deal below the fresh faction Value shows its capped profit', found[997017]
      and found[997017].deal_reason == 'market' and found[997017].deal_market == 100
      and found[997017].deal_percent == 20 and found[997017].deal_profit == 75)
    check('Blackwater verification did not write the faction latest price', G.AuxForeverAPI.GetLatestPrice(997011)==1000)
    if found[997011] then
      local bar = module 'aux.gui.buy_bar'
      sniper.listing:SetSelectedRecord(found[997011])
      check('Blackwater deal opens the existing buy bar', server:wait(function()
        return (bar.primary_label() or ''):find('^Buy 1 for') ~= nil
      end, 100))
      server:ticks(5)
      bar.primary_button:Click()
      check('Blackwater deal buys from live listings at the shown unit price',
        server:wait(function() return #server.purchases > 0 end, 100)
        and server.purchases[1].id == 997011 and server.purchases[1].total == 100)
      sniper.listing:SetSelectedRecord()
    end
    local get_time, wall_time = G.GetTime, G.time
    rawset(G, 'GetTime', function() return get_time() + sniper.MARKET_MEMORY + 1 end)
    rawset(G, 'time', function(calendar)
      return calendar and wall_time(calendar) or wall_time() + sniper.SCAN_MARKET_TRUST + 1
    end)
    sniper.start()
    check('expired faction Value and market observations fall back to the usual price', server:wait(function()
      local deals = {}
      for _, deal in ipairs(sniper.shown_deals()) do
        deals[deal.item_id] = deal.deal_reason
      end
      return deals[997014] == 'usual' and deals[997015] == 'usual' and deals[997016] == 'usual'
    end, 300))
    sniper.stop()
    rawset(G, 'GetTime', get_time)
    rawset(G, 'time', wall_time)
    env.fire('AUCTION_HOUSE_CLOSED')
    rawset(G,'UnitGUID',nil)
    env.fire('AUCTION_HOUSE_SHOW')
    a.account_data.sniper_profit, a.account_data.sniper_percent = profit, percent
    server:restore()
  end)
end
