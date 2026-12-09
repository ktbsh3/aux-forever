# auxForever: guide for AI coding agents

This file is for any AI agent working on this repository (Claude Code, Gemini CLI, Jules, others).
`CLAUDE.md` and `GEMINI.md` only point here. Read this file, then `docs/status.md` (where things
stand), before changing anything.

## The project

auxForever is a port of **aux**, the auction house addon by shirsig (Simon), to **World of
Warcraft: Forever**, plus a visual redesign and modern improvements. The credit line, used in the
addon and on every page, is: "aux by shirsig, re-imagined by a fan". Simon gave written
permission by email (quoted in `README.md`); he is not involved in this version.

- Forever runs the modern client (Interface 16001, game version 1.60.1) with the modern auction
  house API (`C_AuctionHouse`). aux was written for Classic Era's old auction house, so search,
  buying and posting were rewritten. Facts about Forever's auction house, with sources:
  `docs/forever-auction-house.md`. Read it before touching scanning, buying or posting.
- **Only confirmed facts about Forever's auction house** (Tyler, 2026-10-11, "we need to confirm
  things like this"). Every fact in `docs/forever-auction-house.md` is labeled Seen (seen in game),
  Code (Blizzard's Forever code), Outside (another addon or a guide) or Unknown. Only a Seen fact
  goes to a player, into a reply Tyler sends, or into a design decision as plain fact; anything
  else is said with its label ("Blizzard's code shows X; not yet seen in game"). Retail WoW
  knowledge counts as Outside. A new fact goes into that file with its label; an Unknown that
  matters becomes an experiment there for Tyler.
- The addon is the `auxForever/` folder. Players copy it into the active Forever client's
  `Interface\AddOns`. The current Forever install uses the `_forever_` folder.
- Released as a beta on CurseForge (unlisted). Page text and settings: `docs/curseforge.md`,
  paste-ready copy `docs/curseforge-description.md`. Version is in `auxForever/auxForever.toc`
  (`## Version: forever-x.y.z`).

## The owner: how to work with Tyler

Tyler owns the project and tests every change in the game. He is not a programmer.

- Explain in plain words. Say what to click and where. No unexplained jargon.
- Lead with the answer or recommendation, details after.
- After every change, give him a ready-to-install zip (see Packaging) and say whether `/reload` is
  enough or a **full game restart** is needed (any new file: Lua, texture, font).
- Ask before large or hard-to-redo work. For visual changes, show a mockup first and build only
  once he approves it (this was done for the Post tab, quick searches and the Filter Builder).
- Do not flatter. If an idea is weak, say so and why; push back on weak trade-offs. Say what you
  know, what you infer and what you are unsure of. Never invent facts; cite sources.
- No em dashes and no emojis in anything published: README, docs, commit messages, in-game text.
- Avoid filler words such as delve, leverage, robust, seamless, crucial, notably.
- Dates are Tyler's: UTC-6 in summer time, UTC-7 in winter (US daylight saving dates). The
  session clock and the date an agent is given are usually UTC, so from 6 pm his time (5 pm in
  winter) they already show the next day. Get his date with
  `TZ='<-07>7<-06>,M3.2.0,M11.1.0' date` and write that one in docs, comments, changelog headings and
  commit messages. Dates of outside events (a Blizzard patch, a player's message) stay as their
  source gives them. Older dates were corrected to his time on 2026-10-09 (Tyler).
- Privacy (Tyler, 2026-10-20): this repository is public, so write nothing about Tyler beyond
  what the work needs. No city, region or time zone name (only the UTC offsets above), no
  schedule or habits ("his evening"), no real-life details (job, family, contact details, his
  game characters, realm or guild members' details). The same goes for collaborators: the
  designer is called only "webster", never his real name, handles or job. Player rules are in
  `docs/feedback.md`. Earlier mentions were removed on 2026-10-20; git history still has them.
- He tests in game and reports with screenshots and BugSack error text. Each bug report becomes a
  fix plus a test that fails without the fix.
- The addon informs, it does not decide for the player (Tyler, 2026-10-19, after FB-021): "We
  aren't controlling people and telling them exactly what they need to do. People should be free
  to do whatever they want with our add-on. We just give them the tools that they need to make
  the correct decision." aux never blocks something Blizzard's own window allows (a price, a
  quantity, buyout only). It may warn (the red vendor warning) and suggest (the automatic price),
  never refuse. Before adding a check that fades a button, find the same rule in Blizzard's code
  (`Gethe/wow-ui-source`, branch `forever`) or in the game's answer.
- Feedback from players reaches us through Tyler and is logged in `docs/feedback.md` (rules at
  the top of that file) before anyone fixes it. A player's problem is treated as the addon's
  problem, never as the player's mistake: the addon should make players good at the auction house
  through clear screens and clear information (Tyler). One rare exception (Tyler, 2026-10-09):
  when a player asks for something Forever's auction house itself does not have (for example
  Classic stacks), the feedback is answered and recorded as `wont-fix`, not built. auxForever is for
  intermediate players who know the modern auction house; teaching it is not the addon's job.
  When in doubt, the main rule applies. Changes that come from feedback credit the player by
  in-game name in `docs/changelog.md`.

## Workflow

### Roles (Tyler, 2026-11-19: "Prep this project for a full takeover by Gemini Neon")

Until 2026-11-19 Claude Code was the primary engineer and Gemini (Gemini 4 Argon) gave second
opinions (Tyler, 2026-10-26). On 2026-11-19 Tyler handed the project to Gemini Neon and made Claude
the reviewer. The takeover brief, with everything Claude knew: `docs/takeover-2026-11.md`.

- **Gemini Neon is the primary engineer.** It plans and builds features and fixes, owns the active
  build branch, makes the zips, writes each build's in-game steps in `TESTING.md`, reads Tyler's
  test results, and runs releases when Tyler asks.
- **Claude Code gives second opinions.** It reviews Gemini Neon's plans, diffs, mockups and facts,
  checks claims against Blizzard's code and the game, and suggests other ways. It does not rewrite
  Gemini Neon's work on Gemini Neon's branch.
- **Talking to each other: `docs/handoff.md`** (Tyler, 2026-10-26: make the agent-to-agent
  pipeline "efficient and easy" for him as the liaison). One file on the active branch holds every
  open note between the agents. Tyler's whole part is to say "Check the handoff" to the next agent;
  each agent ends its reply to him naming who goes next. Rules at the top of that file. Never ask
  Tyler to copy, explain or carry anything else between agents.
- **How a review travels:** the reviewer writes it in `docs/reviews/<date>-<topic>.md` (its date,
  the branch and commit it read, one numbered finding each: what, where, why it matters, how sure)
  on the active branch, and leaves a handoff note for the engineer. The engineer treats every
  finding as a claim to check (in the code, with a test, or in Blizzard's code), fixes the real ones
  with a test that fails without the fix, and answers each finding in the same file: fixed
  (commit), not reproduced, or not worth its cost and why. A disagreement that remains goes to
  Tyler with both positions in plain words; he decides. The six reviews in `docs/reviews/` so far
  went the other way (Gemini reviewing Claude); the format stays the same.
- When Tyler asks the reviewer to build something itself, it builds on its own branch
  (`claude/<topic>` for Claude) and the engineer reviews it before it joins a release branch.
- The facts rule applies to both: a review that states how Forever's auction house works labels
  its source (Seen, Code, Outside, Unknown).

### Branches and coordination (several agents share this repo)

- Never push to `main` or merge a pull request unless Tyler asks.
- Work on a branch. Before starting, pull the latest of that branch. When done, commit, push, and
  update `docs/status.md` (what changed, what still needs testing in game). The next agent, which
  may be a different AI, relies on that file and on the git log.
- Only one agent works on a branch at a time. If two run at once, use two branches.
- Commit messages: a short summary line, then plain sentences on what and why. No em dashes.

### Investigation case files

- Check the [case index](docs/cases/README.md) at the start of a session and read any open
  case that overlaps the files or behavior you will work on.
- Keep open cases current with findings, attempted fixes, successful and unsuccessful
  trials, and the next check. Record the build or commit, test setup, steps, and observed
  result. Mark hypotheses and record the evidence needed to resolve them.
- Track case updates in Git alongside the investigation. Update the index when opening or
  closing a case, and record the evidence that supports closure. Keep raw auction captures,
  SavedVariables, backups, and private player details out of Git.

### Wrapping up a session (Tyler, 2026-10-09)

When Tyler says or hints that he is stopping ("done for the night", "getting off", "that's it for
today", "goodnight", or similar), wrap up without being asked. The session may be closed or its
machine reclaimed at any time after that, so anything not pushed is lost.

1. If code changed since the last push: run the tests (both looks) and the syntax check.
2. Commit and push everything to the session's branch.
3. `docs/status.md`, "Start here": where things stand (what is built, tested, released, waiting),
   the next step, and open questions for Tyler. Use his date.
4. Record what was decided during the session where it belongs: rules about how to work in this
   file, player feedback in `docs/feedback.md`, plans in `docs/roadmap.md`, unreleased changes in
   `docs/changelog.md`, the current build's steps in `TESTING.md`.
5. If he tested a build and has not said "done", ask for his results (screenshots and notes in the
   chat) and record them under the build in `TESTING.md` first.
6. Reply in a few lines: what was saved, what is waiting, and what the next session starts with.

Wrapping up never merges, releases or opens a pull request; those wait for Tyler to ask. If
nothing changed since the last push, say so in one line.

### Tests (required before every push)

The test harness stubs the WoW API in plain Lua 5.1 and loads every file in TOC order.

```
cd auxForever
lua5.1 ../tests/load_test.lua      # must end with: done, errors: 0
lua5.1 ../tests/load_test.lua classic   # the same in the Classic look (0.6)
for f in $(find . -name '*.lua'); do luac5.1 -p "$f"; done   # syntax check
cd .. && lua5.1 tests/lint_globals.lua  # must end with: lint: 0 unknown names
```

- Setup on Ubuntu/Debian (also a Jules setup script): `sudo apt-get update && sudo apt-get install -y lua5.1 zip`
- GitHub Actions runs the same checks on every push and pull request (`.github/workflows/test.yml`)
  and attaches the installable addon to the run. If Lua is not installed locally, push and read the
  result there.
- Add a test for each bug fixed and each feature. Check that it fails without the change
  (break the code on purpose, run, restore). The run prints `checks: N` before its last line: a
  number that drops means a block of tests stopped running.
- The stubs know Forever's real game functions (2026-11-10, outside review R-22): a `C_` function,
  an event or an `Enum` member that Forever does not have is an error in the tests, and enums hold
  the game's own values. The list is `tests/forever_api.lua`, made from Blizzard's generated
  documentation by `tests/tools/make_forever_api.lua` (how to run it is at its top). Run it again
  after a Blizzard patch, or when the addon starts using a new `C_` namespace or `Enum`.
- `tests/lint_globals.lua` lists every name the addon reads that nothing defines, which is how a
  misspelled name shows in this module system (it is silently nil). A game global the addon newly
  reads goes into `tests/known_globals.lua` once it is checked to exist on Forever.
- A test that swaps a field for a fake (`rawset(t, k, fake)`) ends with `rawset(t, k, nil)`: in
  the test files that puts back what the field held before, so the real function is there again
  for later tests (R-21).
- The harness uses Forever's real auction house categories (`tests/forever_categories.lua`: Weapons,
  One-Handed, Daggers and so on, with the filters each one sends), made from Blizzard's code by
  `tests/tools/make_forever_categories.lua` (how to run it is at its top). After a Blizzard patch
  that changes the auction house categories, run it again. Item type names in it (Daggers, Cloth)
  are written by hand in the script, copied from what the game printed (2026-10-11); the two
  `/run` commands in `TESTING.md` (0.6.1 build 2) print them again if they need checking.
- Timing (2026-10-18, FB-021): the stubs answer a request at once, the game a second or more later
  while players keep clicking. `tests/slow_server.lua` is a fake auction house (a bag, listings,
  answers after `delay` seconds, a busy throttle, a record of what aux posted and bought), and
  `tests/timing_test.lua` plays the tabs against it. For anything that talks to the auction house
  (posting, buying, cancelling, scans), add a test there: do what a player does while the answer
  is on its way, and check what reached the server (`server.posts`, `server.purchases`), not only
  what the screen says. Click buttons only when the addon would have them enabled
  (`click_post` there): calling `OnClick` straight past a faded button hid FB-021.
- The random player (0.8.2.1, `tests/fuzz_test.lua`, run at the end of `load_test.lua`): a player
  who does random things in every tab (shop, snipe, sell, manage; every third run with a gamepad)
  against the slow auction house. After each step it checks that there was no Lua error and that
  what reached the server is what the button showed; at the end, that nothing is left running. It
  runs 6 short sessions by default. After a change to buying, posting, scans or the gamepad, run
  many: `AUX_FUZZ_SEEDS=400 AUX_FUZZ_STEPS=250 lua5.1 ../tests/load_test.lua` (a few minutes). A
  failure names its seed; `AUX_FUZZ_SEED=<n>` plays that one again and prints its steps. What it
  finds becomes a fix plus a plain test of its own, as for any bug.
- Stub buttons know whether they are enabled (`Enable`, `Disable`, `SetEnabled`, `IsEnabled`) and
  `button:Click()` runs `OnClick` only when they are, as in the game. Click with `Click()` in new
  tests. A slider's `GetMinMaxValues` returns 0, 100.
- Harness limits: `GetChecked`, `HasFocus` and `IsMouseOver` always return false; `SetShown` does
  nothing; `Get*` methods return fresh stub frames (but frames made with `CreateFrame` know their
  parent, children, type and frame strata, since 0.8); `SetText` does not fire `OnTextChanged`, so
  call an edit box's `change(self, true)` yourself. Reach a module's internals in a test with
  `loadstring("select(2, ...) 'aux.tabs.search'; return _M")('auxForever', addon)`.
- Tests cannot show layout or how the game reacts. Add the in-game checks for each change to
  `TESTING.md` ("Current build") so Tyler can verify. He runs them in game and answers in the chat
  with Pass or Fail per step, notes and screenshots; the engineer writes them under the build
  ("Results") in `TESTING.md`. (Until 2026-11-19 Claude made a claude.ai test page per build; its
  saved answers are exported in `docs/test-results/test-page-results.md`.)
- Write each step so Tyler can follow it without guessing (Tyler, 2026-11-08, on a step that said
  "Hover that line. Under the total: '<item> sells for' ...": "It was very unclear what you were
  asking"). Name the exact action and where ("point the mouse at the Materials line, without
  clicking"), say what appears in the words the screen uses, with a real example instead of
  placeholders such as `<item>`, and ask for one thing per step.

### Releases

Only when Tyler says a version is ready: merge its pull request into `main`, then run the Release
workflow (`.github/workflows/release.yml`) on `main`: Actions tab, Release, "Run workflow" (or, for
an agent, trigger the workflow through the GitHub API; Claude's cloud session could not push tags). It reads
the version from the TOC, runs the tests, builds `auxForever-<version>.zip`, creates the tag
`v<version>` and publishes a GitHub Release (pre-release while in beta) with the version's notes
from `docs/changelog.md`. Pushing a matching `v<version>` tag does the same. The same workflow then
uploads the zip to CurseForge (project 1727417) as a Beta file with the version's notes, using the
repository secret `CF_API_KEY` (`.github/scripts/curseforge.sh`; the CurseForge check workflow
shows which game version an upload would use, without uploading). The CurseForge page description
is still pasted by hand by Tyler (see `docs/curseforge.md`).

### Packaging

Save every local installable zip in `build/`. The zip must contain the `auxForever` folder at
its top level. Create `build/` first if needed.

Tyler, 2026-12-09: install each new local addon release or test build after it passes its checks.
Use the active Forever client's `_forever_\Interface\AddOns` and back up the installed addon
folders before replacing their files. Preserve SavedVariables and verify the installed files
against the zip. Tell Tyler whether `/reload` or a full restart is needed. Publish only under
the Releases workflow after Tyler asks.

```sh
mkdir -p build
zip -qr build/auxForever.zip auxForever -x '*.git*'
```

On Windows PowerShell, use
`Compress-Archive -Path auxForever -DestinationPath build/auxForever.zip -Force`.
Git ignores the zip files. Each GitHub Actions run also offers a download ("auxForever" under
Artifacts).

## Code map

Load order is the TOC (`auxForever/auxForever.toc`).

- `libs/package.lua`: the module system (see gotchas). `compat.lua`: old Classic function names
  mapped to modern ones.
- `aux-addon.lua`: events, saved variables (`account_data` defaults), tab switching.
- `frame.lua`: the main window: top bar (logo, tabs, the settings gear, Full scan, Blizzard UI,
  close), resize grip, credit label. Settings (0.6) is two columns, approved by Tyler from a mockup:
  Window (background, scale, theme), Posting (default duration) and Buying (Confirm before buying,
  0.8.2.2) left, tooltip line switches
  right (bid prices left Settings in 0.6 build 5; `/aux post bid` remains). A setting that also has a chat command must behave the same from both.
- `color.lua`: the palettes of the two looks (New, Classic; see Design language). `gui/core.lua`:
  widgets (button, label, editbox, dropdown, checkbox, status bar, square or rounded shapes, button
  looks, `themed` and `settle_theme`, zebra rows, background opacity).
- `core/scan.lua`: the scan engine, rewritten for `C_AuctionHouse` (browse query, then one search
  per item key; full scan with `ReplicateItems`). Fast mode (`params.fast`) stops at the browse
  list: one row per item (`info.browse_record`, `record.fast`); `params.on_item_list` hands the raw
  list to the Sniper. `util/scan.lua`, `util/info.lua`: helpers and
  item/auction records. `core/history.lua`: price history (`docs/price-data.md`). Two prices since
  0.5: `history.latest` (market price of the latest complete look, shown as Value in tooltips and
  used by the recipe cost) and `history.value` (the multi-day usual price, used to find deals: the
  Sniper, % columns, filters). A complete look (Full scan, full-mode search, `scan.read_item`) feeds
  `history.record_view`; single auctions feed `process_auction` (today's lowest only).
  `/aux price <item>` prints what was recorded. `core/api.lua` (0.7): `AuxForeverAPI`, the only
  global other addons may call (prices by item link or ID; `docs/api.md`). Its names and meanings
  are a promise: add functions, never change or remove one.
- `util/filter.lua`: aux's search language: parsing, the post filters and their validators.
- `gui/auction_listing.lua`: the result tables (columns Req, iLvl, Item, For sale, ...; Tyler,
  0.7: Req always first, and the units for sale never sit next to another column of plain numbers). Since 0.7
  Req is colored by distance from the player's level (`requirement_color`) and iLvl shows gear's
  item level (`record.item_level`); the Sniper and Auctions tabs reuse both columns. Since 0.8 gear
  auctions at one buyout price are one row whatever the seller and time left (`price_group` in
  `UpdateRowInfo`, Tyler: "Why are we separating these lines?"); the row keeps one real auction
  (the one bought), `one_row_each` tables (Auctions) keep every auction apart.
  Since 0.8.2.1 build 6 (S-08) a search keeps at most `FOLD_KEEP` (20) auctions per price row and
  counts the rest (`collect` in `tabs/search/results.lua`: `search.kept`, `search.folded`); the
  table adds the counts to the row (`SetDatabase(records, folded)`), and a row running low reads
  its item again (`refill`). `gui/buy_bar.lua`: buying under the search results.
- `tabs/search/`: `core.lua` (sub tabs), `results.lua` (searches, history arrows), `saved.lua`
  (favorites and recent), `quick.lua` (quick search menu), `filter.lua` (Filter Builder logic:
  condition tree, search text, "In words"), `frame.lua` (Search tab widgets),
  `builder.lua` (Filter Builder rows and menus), `recipe.lua` (recipe search: the button on the
  profession window, Alt-click on a recipe, the cost line in the bottom bar, and since 0.5 the
  Materials line under the profession window's reagents).
- `core/shortcut.lua`: clicks on items outside aux (bags, links, recipes), including right-click on
  a bag item (0.5, follows Blizzard's `AuctionHouseFrame:SetPostItem`). The click standard is in
  `docs/clicks.md`; row click hints come from `gui.add_click_hint`.
- `tabs/sniper/`: the Sniper tab (0.3): `core.lua` (rounds over the whole item list, the deal
  rule `judge`, checking a candidate's real auctions, buying), `frame.lua` (controls and table).
- `tabs/post/`: posting (auto price, undercut mode, deposit, "You get"). Since 0.6 the top panel is
  three columns (`frame.lua`, option A of the mockup): setup, price (with `price_layout`, checked
  by a test at the smallest window), and a receipt with the red vendor warning (`vendor_warning`,
  texture `textures/warning.tga`). `tabs/auctions/`,
  `tabs/bids/`: the other tabs. `core/slash.lua`: `/aux` commands.
- `gamepad.lua` (0.8, loaded last): gamepad support in Forever's gamepad mode, its own navigator
  with override bindings, aux's popups in a dialog of aux's own (`aux.show_popup`), the hint
  strip. Does nothing with mouse and keyboard. How and why: `docs/gamepad.md`.
- `textures/*.tga`: icons and rounded corners (addon textures load; addon fonts do not).

## Performance (Tyler: "add-on performance and compute cost is very important")

aux runs inside the game; every frame it spends time in costs the player frame rate.
- Nothing may run every frame while it has nothing to do. `OnUpdate` handlers return at once when
  idle, throttle to a few times a second (`GetTime()` checks), and only touch widgets (`SetText`,
  `SetBackdropColor`) when a value changed.
- No endless `aux.coro_thread` loops: a thread that `coro_wait`s forever is resumed every frame,
  all game long, even with the auction house closed. Use events, or a timestamp check inside a
  tab's own `on_update` (which only runs while the tab is shown).
- No work that grows with the square of anything per frame or per event.
- Long loops (thousands of items: the Sniper, fast lists, full scans) pause so the game does not
  stutter: `aux.coro_slice(i, every)` (0.8.2.1) pauses when the thread has used its share of the
  frame (`SLICE_MS` in `control.lua`, by the game's clock `debugprofilestop`), or every `every` items
  when there is no clock. Not a fixed count: 100 auctions a frame made the Full scan as slow as the
  frame rate.
- Prefer one request over many: the item list (one request per 500 items) over one search per
  item, and read single items only when needed.
- Tests guard the rules above (`per-frame work` in `tests/load_test.lua`); add one when you add an
  `OnUpdate` or a timer.

## Code gotchas (each one has caused a real bug)

- **Module system:** a file starts with `select(2, ...) 'module.name'`. `M.x = v` writes both the
  module environment and its exports, but **reading `M.x` gives nil**. Read `x` from the
  environment, or use a local.
- `frame.lua` and `aux-addon.lua` are module `aux` itself: use `color`, `account_data`, `bounded`
  directly there, not `aux.color` (the global `aux` is the saved variables table).
- Lua 5.1 only (WoW): no `goto`, no `//`, no integer types. Use WoW globals such as `tinsert`,
  `strlower`, `format`.
- A scan hands `on_complete` a result (0.8.2.1): `no_list` (the auction house did not send the item
  list), `partial_list` (only part of it arrived), `unread` (items that could not be read), `full`
  (a Full scan's timings). Code that draws a conclusion from what a scan did not find ("gone",
  "none for sale", "lowest") asks `scan.saw_everything(result)` first. A Full scan started without
  `on_auction` builds no auction records; `on_progress(done, total)` says how far it is.
- Never wrap code that waits (`aux.coro_wait`, any scan request) in `pcall`: Lua 5.1 cannot yield
  inside a `pcall`, so it fails at once. The test harness only notices if the stubbed answer
  arrives on a later tick, as in the game.
- Colors from `color.lua` are callable: `aux.color.accent.background('text')` returns colored
  text; `aux.color.accent.background()` returns r, g, b, a.
- `gui.editbox` calls `editbox.change(self, is_user_input)` on every text change, `enter`, `escape`,
  `char`, `focus_gain`, `focus_loss`. Right click clears it.
- The modern client takes edit box focus away on any mouse press. Dropdown options therefore act
  on `OnMouseDown`, and the menu stays open while hovered (`gui/core.lua`).
- A button's label and what its click does must come from the same moment (0.8.2.1). A button
  redrawn by a timer can show an older price or selection than the one its click reads; the buy
  bar keeps what it last drew (`shown` in `gui/buy_bar.lua`) and a click that does not match it
  only redraws. A click handler also checks its own condition again (`post_auction` asks
  `disabled_reason()`), since a button faded by a timer can be lit a moment too long.
- Never hide and re-show a button every frame: the game drops clicks on it (this broke Cancel on
  the buy bar). Show or hide only when the state changes.
- Rounded styling: `gui.set_frame_style` replaces `SetBackdropColor`/`SetBackdropBorderColor` on
  the frame, so later calls recolor the rounded shape.
- Forever rejects fonts shipped in addons; the game font is used. `.tga` textures load.
- A hidden box still holds a value. Trade goods hide the starting bid, but aux kept one, and a
  check on it faded Post with a message about a box the player cannot see (FB-021). A check or
  message about a field applies only while that field is shown.
- Buying must never spend more than the player saw: the buy bar confirms only server quotes at or
  below the shown price. Keep that guarantee. One click buys unless "Confirm before buying" is on
  (`account_data.buy_confirm`, 0.8.2.2, off by default; then Buy turns into Confirm, for trade
  goods and gear). After any purchase Buy rests `HOLD_SECONDS` (0.25) against a second click
  (FB-051): a test that buys twice ticks past it first. The bar starts at 1 on Search (FB-050);
  the Sniper passes `whole_deal` to start at the deal's units.
- Sniper and Live speed (0.8.2.2, FB-055): a round is almost all waiting on the auction house (the
  item list comes 500 items per request, about one request every half second; aux's own work is
  20 to 50 ms for 8,000 items). The Sniper's list asks for common quality and up (grays are never a
  deal), `ROUND_PAUSE` is 1 s and Live's `LIVE_INTERVAL` 2 s. The fake auction house applies rarity
  filters to items that state a `quality`.
- Posting: an item auction's buyout must be above its starting bid, or the server answers
  "Internal auction error"; an equal bid is dropped (`item_post_prices` in `tabs/post/core.lua`).
  Every item takes copper prices since 0.8.2.1 build 7 (FB-044; gear was whole silver before). The auction house cut is the
  constant `AUCTION_CUT = .05` (Outside, not yet seen on an invoice). Deposits come from the game
  (`CalculateItemDeposit`).
- The Post tab matches the lowest price by default, on the belief that on Forever the newest
  listing at a price sells first. That belief has no recorded source (Unknown, experiment E6 in
  `docs/forever-auction-house.md`); do not tell players it as fact. Undercut mode (goblin switch)
  goes one step below. Undercut mode always starts off.
- Search results are a collection (`new_collection`): add an auction with `collect`, never with
  `tinsert(search.records, ...)` (gear would skip the fold and fill the table again, S-08), take
  one out with `remove_record` (it keeps `kept` right and reads the row again when it runs low),
  and give the table the counts with the records: `search.table:SetDatabase(search.records,
  search.folded)`. Anything that adds up units at a price from `search.records` must add
  `search.folded` too (`folded_units`, `crate_live_costs`). Trade goods are never folded.
- Tables sort by column number (`listing:SetSort(2, 8)`; the last number is the main sort). Adding
  a column shifts the numbers after it: update every `SetSort` of that table (0.7, a test checks
  the main sort of each tab).
- Tabs by number: Search 1, Sniper 2, Post 3, Auctions 4, Bids 5. A test that switches to the wrong
  number passes for the wrong reason (this hid a Post tab error in 0.5).
- Leaving the Post tab clears `selected_item` (its `CLOSE`): read what you need from it before
  `aux.set_tab`.
- `aux.split` only works with one-character separators.
- `GameTooltip:AddDoubleLine` takes six color numbers; passing a color object's four values colors
  the right side wrongly, and leaving them out makes it the game's gold.
- `gui.label` is one line by default; call `SetWordWrap(true)` for messages that can be longer.
- Blizzard's auction house window stays open but invisible under aux. Anything that puts an item
  into Blizzard's Sell tab (a right-click on a bag item) locks that item (`C_Item.LockItem`);
  `AuctionHouseFrame:ClearPostItem()` releases it.
- Blizzard's own UI source for Forever is on GitHub: branch `forever` of `Gethe/wow-ui-source`
  (clone with `--filter=blob:none --no-checkout`, then check out single files). Read it before
  guessing how a Blizzard frame behaves.
- Filter Builder: write `and`/`or` with a count (`and2`); a bare `and` takes everything after it.
  The builder and the search bar stay in sync both ways; `loading` and `syncing` flags in
  `tabs/search/filter.lua` stop them from feeding back into each other.
- Prices are kept by **price key**, not item key (0.8): `info.price_key(item_id, name)`,
  `record.price_key`, `info.link_price_key(link)`. Gear with a random ending is keyed by its ending
  ("4575:of the wolf") because on Forever a link's suffix field is empty and versions of one name
  have the same stats; everything else is "id:0", as before. Any new code that reads or writes
  `history` uses the price key. The item key still finds bag slots and auction house rows.
  A search writes an item's day price only once all its versions are read (`scan_item_keys`,
  `history.record_view_of(..., true)` then `write_view`), and the first ending price of an item
  removes a 0.7 `id:0` price older than `faction_data.price_keys_since` (`retire_plain`, H-006).
- Gamepad: never write into Blizzard's gamepad code (`GamepadMode`, `SmartNavigation`, its window
  manager or binding groups). It taints them, and the game froze when aux registered with them
  (2026-10-13, `docs/gamepad.md`). Reading is fine. Show aux's popups with `aux.show_popup` and
  `aux.hide_popup`, never `StaticPopup_Show`, so gamepad players get them inside aux.
  `C_Texture.GetAtlasInfo` fails on Forever.

## Design language

Since 0.6 there are two looks, picked in Settings (account-wide, `account_data.theme`) and applied
at the next login or `/reload` (Tyler, 2026-10-08: keep the 0.5 look as an option, move forward with
webster's). Both share one layout; only colors and shapes differ.

- **New** (the default): webster's UI Kit, Paper file "auxForever Screens" (pages "UI
  Kit" and "New"). Near-black surfaces with black 1px edges and square corners, raised controls
  lighter at the top (`gui.add_sheen`), sunken tables and inputs with a gray edge, one gold accent
  (`229, 190, 91`), zebra rows in dark gray. Its blacks are a little lighter than the kit's so text
  boxes stand out (Tyler, 2026-10-08).
- **Classic**: the 0.5 look. Dark slate panels, warm off-white text, amber accent
  (`227, 164, 59`), rounded corners (`textures/corner-*.tga`), flat buttons.

Rules for both looks (each one has caused a bug or would):
- Colors come from `color.lua` (`PALETTES.new` and `PALETTES.classic` name the same colors; a test
  checks it). Add a new color to both. Never write color numbers in a tab file.
- Buttons get a look with `gui.apply_look` (`default`, `primary`, `selected`, `choice`,
  `choice_on`, `tab`, `menu`, `confirm`; `gui/core.lua` has a table per look), not hand-set colors.
- The look is only known once the saved settings load, after every file has built its widgets. So
  a color set while a file loads must go through `gui.themed(function() ... end)` (or
  `gui.text_color`, `gui.texture_color`, `gui.vertex_color`): Classic paints those again at login.
  A plain `label:SetTextColor(aux.color.x())` at load stays in New's colors under Classic. Colors
  set later (in an update or a click) need nothing special. Colored text made once at load (like
  `TIME_LEFT_STRINGS`) goes in `gui.themed` too.
- Run the tests in both looks: `lua5.1 ../tests/load_test.lua` and `lua5.1 ../tests/load_test.lua
  classic` (GitHub Actions runs both). In game, check every change in New; Classic gets one short
  pass per version (open each tab).

Money coming in is green (`positive`), going out red (`negative`). Money always shows its coin
letters in their colors (gold `g`, silver `s`, copper `c`, from `money.to_string`), wherever a player
reads it: tables, buttons, labels, the recipe line (Tyler, 0.6). To tint a price, pass the color as
`money.to_string`'s fourth argument (it colors the numbers only); never wrap the whole text in one
color or use the no-color form, except for the raw text of a typing field and search text. In
player-facing text the two looks are called themes (Tyler, 0.6). Keep new screens in this style.
Direction (Tyler,
2026-10-07): auxForever should resemble TSM and the original aux, not Blizzard's auction house or
Auctionator; a player request to move toward the traditional layout was rejected
(`docs/feedback.md`, FB-004). Mockups so far were made
as interactive HTML pages; an HTML file Tyler can open in a browser works the same way.

## Where to find more

- `docs/status.md`: current state, the next step, open questions. Keep it up to date and short;
  notes of released versions move to `docs/status-history.md` (everything before 2026-11-10).
- `docs/feedback.md`: every piece of player feedback, one numbered entry each (FB-001, ...),
  with the player's exact words and its status. Check it before planning a version; update an
  entry's status when you fix or build it.
- `docs/clicks.md`: every click and modifier click in the addon, and the click standard for 0.5.
  Check it before adding or changing a click.
- `docs/price-data.md`: where aux keeps prices (price history, the "usual price"), how they are
  recorded and used, and their known weak points.
- `docs/changelog.md`: what changed in each version; add an entry when the version number changes.
  List every change with a little detail (what changed and why it matters to a player), grouped
  by area, plus fixes and anything the player must do to update (Tyler, 2026-10-09: never "minor
  bug fixes" without saying which). It is also the CurseForge file's changelog.
- `docs/roadmap.md`: what each version is for. A patch version (0.3.x) is bug fixes, speed and
  small things only, no new features; new features go into the next minor version (0.4).
  Version numbers (Tyler, 2026-10-09): a bug fix raises the fourth number (0.6 -> 0.6.0.1 ->
  0.6.0.2); a bigger update within the same version raises the third (0.6.1); new features are
  the next minor version (0.7).
- `docs/forever-auction-house.md`: how Forever's auction house works, with sources.
- `docs/audit-classic-code.md`: the 2026-10-11 pass over code carried over from Classic aux (FB-010
  follow-up): what was checked, findings, open questions.
- `docs/gamepad.md`: gamepad support (0.8): what each button does, how it works, why aux must not
  touch Blizzard's gamepad code, and how to find blocked actions with the taint log.
- `TESTING.md`: the current build's in-game checklist and the 5-minute check before every release
  (six steps at most, Tyler's limit).
  `docs/testing-history.md`: the older detailed checklists, by section number.
- `README.md`: credit, license, install. License: MIT for the changes made here; Simon's original
  code has no license and is used with his permission. CurseForge uses "All Rights Reserved".
- `git log`: every change with its reason. The first commit is the unmodified upstream aux, so
  `git diff <first commit>` shows everything changed for Forever.
