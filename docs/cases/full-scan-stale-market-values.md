# Full scan leaves market Values stale

- **Status** Open
- **Opened** 2026-12-08 (UTC-07)
- **Last updated** 2026-12-09 (UTC-07)
- **Scope** Horde auction house on Forever, stock auxForever 0.10.0.1 and the local Blackwater fork.
  The live stock control covers Horde. Separate Blackwater pricing stayed intact during that control.

## Current finding

The Full scan receives a large auction list and saves a few complete market views. A listing
the client still marks incomplete can block the market price for every version of its base
item ID. The same save rule is present in stock. Replaying a captured response through stock,
the pre-debug fork, and Build 4 produced the same 87 saved keys. A separate live stock Full
scan reproduced the small number of fresh market prices and left Moss Agate stale. The evidence
establishes why these prices were withheld. Why auction replication left so many rows incomplete
on these runs remains open. Build 7 recovered Rosecap from a complete independent response
using its exact browse key. The other verification queries still need an explanation.

Keep the completeness safeguards for now. A targeted Rosecap search saved a complete price
after the Full scan withheld it. The captured Rosecap price distribution also shows a possible
way to prove a price from partial data if the missing unit count can be independently bounded.

## Report and history

- Horde tooltips kept an earlier Value after Full scan and /reload. A manual Rosecap search
  updated the Value. The report also included a broad Fast search whose display capped at
  2,000 rows, and a Sniper screenshot. Those paths have different price inputs. The findings
  below concern the manual **Full scan** button, which replicates the whole house, and the
  single-item **Full** search used as a control.
- The pre-cleanup history has 25,293 Horde market records with a scan timestamp in the
  00:34 minute on December 8, 92 at 10:44, and 111 at 11:01. These are counts from retained
  saved records grouped by timestamp. The early scan has no corresponding raw capture.
- An early trial accepting selected incomplete replication rows and changing browse
  observations was rolled back to archived build `65c169e` at the user's request. A local
  backup preceded cleanup of roughly 4,500 daily-price entries attributable to the two
  affected Horde runs and invalidation of the Blackwater browse cache. Older history and the
  manually verified Rosecap quote were retained. Some same-day lows may still include prices
  from those runs because the saved format has no separate timestamp for each low.
- The diagnostic builds followed the rollback. Build 4 was restored after the stock control
  and verified byte-for-byte against its local ZIP, including the optional capture addon.
  The pre-test and post-test saved databases are archived locally under
  `AddonBackups/auxForever-stock-scan-control-*/SavedVariables-before-stock` and
  `SavedVariables-after-stock`. The stock-run updates were retained in the active database.
  Blackwater history matched the pre-test backup by key and value.

## How prices are written

1. The Full scan in [core/scan.lua](../../auxForever/core/scan.lua) requests
   `C_AuctionHouse.ReplicateItems`, waits for the list, reads indices, and retries rows whose
   data is incomplete. In the price-only path,
   [util/info.lua](../../auxForever/util/info.lua) uses `GetReplicateItemInfo`, the item cache,
   and `GetReplicateItemLink` to identify a price key and extract the buyout and quantity.
2. [core/history.lua](../../auxForever/core/history.lua) can lower **Today** from each
   accepted buyout. The Full scan also accumulates accepted unit prices by item version.
   When one pending index identifies a base item ID, the collector marks that ID partial.
   A gear suffix such as “of the Wolf” belongs to a distinct price key, and the unfinished
   listing could belong to any of its versions. The collector withholds the market write
   for all keys with a partial base ID.
3. A complete view writes the market price, observed units, and timestamp. The tooltip
   prefers that day's market price for **Value** and falls back to daily low or prior history
   when a current market price is absent. If the record already has a current market price,
   lowering Today preserves its timestamp. Bumping the timestamp when just Today changes
   would make an earlier Value appear current.
4. A single-item Full search has its own response and completeness checks. It can write
   a market price after the bulk replication path withheld it.

The base-ID suppression is already present in stock `308c965`. Git history traces the
partial-item collector back to `e1c852a`; stock and the pre-debug fork `65c169e` both require
`hasAllInfo` in the replication reader. There were 7,211 base IDs with unread listings in
the latest captured run and 30,869 withheld price keys.

## Live runs

Dates and times below use UTC-07. Times are scan starts. A saved market price is one price
key. The row counts describe individual auctions.

| Dec 8 time | Build | Received | Read | Unread | Market prices saved | Withheld price keys |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 11:55:55 | Build 1, per-scan log | 379,981 | 322,345 | 57,636 | 71 | 28,326 |
| 12:11:04 | Build 2, raw capture | 385,289 | 345,978 | 39,311 | 146 | 30,034 |
| 16:04:51 | Build 3, final retry and independent verification | 409,957 | 314,127 | 95,830 | 38 | 27,169 |
| 16:40:45 | Build 4, per-phase and verification detail | 404,030 | 348,630 | 55,400 | 87 | 30,869 |
| 17:08:05 | Unmodified stock 0.10.0.1 | Unknown | Unknown | Unknown | 137 | Unknown |
| 17:24:23 | Build 4 after restoring it, summary only | 389,671 | 352,895 | 36,776 | 132 | 31,735 |

All 137 stock market writes appeared in the same second at 17:09:18. A further 4,816 history
entries received a fresh timestamp with a Today price and no current market price. The
stock run has a database diff and screenshot as evidence. Historical diagnostic fields
carried into that database still describe the earlier Build 4 scan.

All 87 Build 4 market writes were also present after /reload with new timestamps. The
captured retry phases took 21.965 seconds for the initial read, 30.004 seconds for timed
retries, and 2.282 seconds for the final pass. Another Build 3 run reported 6m 58s for the
combined read and retries. That run lacked separate durations for those phases, so the
source of the extra time is unknown.

### Raw observations

| Capture | Recorded API calls | Recovered after initial read | Unread with positive buyout and quantity |
| --- | ---: | ---: | ---: |
| Build 2 at 12:11 | 1,364,906 | 72,728 | 39,311 |
| Build 3 at 16:04 | 881,935 | 24,991 (9,435 timed, 15,556 final) | 95,827 |
| Build 4 at 16:40 | 1,349,973 | 69,164 (67,180 timed, 1,984 final) | 55,399 |

Every recovered row in these captures retained its original item ID, quantity, and buyout
when it became complete. In the Build 4 capture, all 55,400 still-incomplete rows had an
empty name and no icon. They had no recorded link lookup because the price-only path checks
the completeness flag before asking for a link. The capture leaves open what a link lookup
would have returned for them. The Build 4 capture did contain names and links for 1,286
complete listings ending in “of the Wolf” and 1,014 ending in “of Fire Protection.” The
incomplete rows still lack that version information on this path.

### Item controls

- **Rosecap, ID 249424.** Before the 16:40 Full scan, Today was 54s 10c and Value was 54s 20c
  from 16:17:46. After the scan, Today was 49s 97c and Value still carried the same price and
  timestamp. The capture contains 871 complete listings with 4,363 units and seven
  incomplete listings reporting 20 units. The representative price from the complete rows
  was 49s 98c. An offline calculation including the seven reported listings also yielded
  49s 98c. The subsequent manual single-item Full search saved 49s 98c from 4,408 observed
  units at 16:48:57. That was a later market snapshot. It confirms the item search can
  refresh Value and gives a cross-check on price.
- **Moss Agate, ID 1206.** The 16:40 capture left five incomplete listings with a positive
  buyout and quantity. After the stock scan, the saved record still held a Today price of
  10s, no current market price, and its original 16:11:30 timestamp. The tooltip showed
  Value 10s, age 1h. The per-item unread count in the stock run is unknown.

- **Magenta Dye, ID 249430.** A Build 4 tooltip after the stock control showed Horde Value
  1g 23s aged 1h and a lower Today price. The saved Horde Value was 1g 22s 98c at 16:17:44
  and survived both Full scans without a refresh. The stock scan lowered the saved Today
  price from 1g 22s 85c to 1g 20s 79c. The 17:24 Build 4 scan lowered Today to 1g 19s 49c
  and withheld Value because two listings remained incomplete. The earlier 16:40 run had
  five incomplete listings. Neither attempted independent verification for this item.
  The 16:40 raw capture had 276 complete listings with 1,641 units and five incomplete rows
  reporting 27 units. The complete rows give 1g 22s 96c, and including the raw incomplete
  prices gives the same estimate. Even if the 27-unit upper bound were independently
  verified, arbitrary prices for those units give an interval of 1g 22s 94c to 1g 22s 96c.
  This snapshot lacks the unique-price guarantee found for Rosecap. A subsequent manual
  Horde Full search for Magenta Dye returned 110 price levels and 2,378 units. Of the
  cheapest units, four cost 1g 20s 60c and the next 263 cost 1g 20s 70c. The 60th unit
  determines the Value of 1g 20s 70c. The database confirmed that price and unit count
  at 17:34:47, with Today still at 1g 19s 49c.
- **Magenta Dye at Blackwater.** Its 2g 58s Value came from a complete scan at 13:32:34.
  That scan was on the previous local calendar day relative to the screenshot, and the
  database has no current-day Blackwater low for the item. This explains the Blackwater
  Today question mark separately from the Horde replication failure.

### Price certainty from a quantity bound

The market price is the middle of the cheapest 5% of units, rounded up to a whole rank.
For the 16:40 Rosecap snapshot, the 110th-cheapest unit is selected with either 4,363
known units or 4,383 total units. The known rows have 49s 98c at every rank from 49 through
312. If an independent check establishes at most 20 missing units for that price key, their
prices can be arbitrary. The selected unit still corresponds to a known rank between 90
and 110 and therefore has the same price. The reported quantity is evidence for the
hypothesis. A separately verified quantity bound is the outstanding condition for using
this result as a guaranteed write. For suffix gear, the bound also needs to account for
every unresolved listing that could belong to that version.

## Implemented trials

| Build | Commit | Change and observed result |
| --- | --- | --- |
| 1 | `b85b99a` | Saved per-market scan summaries and per-item outcomes. Revealed widespread incomplete rows and distinguished a withheld market price from a failed database write. |
| 2 | `b8330c8` | Added an opt-in, lossless replication capture. Showed which fields stayed stable when rows became complete and which fields were missing on unresolved rows. |
| 3 | `27d0a48` | Deduplicated metadata requests by item ID, added a final all-pending read, and attempted independent, complete commodity searches during manual Full scan. The final pass recovered 15,556 rows in one run and only 1,984 in the later Build 4 run. |
| 4 | `756dfff` | Added the item-keyed result event alongside commodity updates, a five-second verification response wait within the 30-second budget, per-item verification outcomes, and phase timings. The alternate event worked in the fake server test. The live scan still recovered zero verified prices. |
| 5 | `forever-0.10.0.1-blackwater.5` | Adds a one-shot verification trace and a manual Full Rosecap search control. Live, Rosecap failed eligibility during Full scan. The manual control used a key with item level 45 and saved a price. |
| 6 | `forever-0.10.0.1-blackwater.6` | An armed scan performed a bounded exact browse and found the real Rosecap key. The metadata check rejected it before a send. A manual Full search used the same key and saved a price. |
| 7 | `forever-0.10.0.1-blackwater.7` | The armed scan queried the exact Rosecap browse key and saved the price from a fresh, matching commodity update. It recovered one commodity price. |
| 8 | `forever-0.10.0.1-blackwater.8` | The overall verification limit is three minutes. The report records time used. The existing per-response wait, candidate cap and validation gates apply. Live test pending. |

Commodity verification ranks eligible items by readable buyout rows and attempts at most
40 within a 30-second window. A write requires a matching response, all pages, valid
positive integer tier data, and a summed quantity equal to the game's reported total.
Build 3 had two attempts out of 154 eligible in one run and two out of 108 in the captured
16:04 run, both yielding zero verified prices. Build 4 attempted six of 157 eligible.
All six ended without a matching response, with zero incomplete-page and zero invalid-tier
outcomes. The attempted IDs were 765, 6149, 8831, 15412, 15416, and 248692. Rosecap was
outside those attempts. The 17:24 Build 4 run attempted six of 97 eligible and again
ended with six requests without a matching response and zero verified writes. Greater
Mana Potion (6149) was attempted in both runs. The 17:24 log records 12.615 seconds for the
initial read, 30.004 for timed retries, and 1.083 for the final pass. The log lacks the
event and throttle detail needed to distinguish a dropped query, late reply, or reply
shape the listener could not match. The item-keyed
result event support is tested, and its usefulness during a live Full scan remains unknown.

Build 4 passed 1,831 checks in each look, the Lua 5.1 syntax check, and lint with zero
unknown globals. [tests/timing_test.lua](../../tests/timing_test.lua) covers acceptance
through the item-keyed event, rejection of invalid tiers, and retaining the gear suffix
gate. The simulated server does not reproduce the live absence of matching replies.

The Build 5 test deliberately drops the first Rosecap send and delays the reply to its
retry by seven seconds. The trace shows the dropped send, a receipt event, a mismatched
item key, and the complete reply after the five-second wait. The late result leaves the
earlier price intact. The normal manual Full search then saves 650 copper from 150 units
in the test. The trace records `COMMODITY_SEARCH_RESULTS_RECEIVED` without using it to
approve a price. Blizzard's Forever API documentation lists the event and shows that
the throttle events carry no request ID **[Code]**. Their timing relative to a send is
evidence. The trace cannot identify which request a throttle event belongs to.
[Forever AuctionHouseDocumentation.lua](https://raw.githubusercontent.com/Gethe/wow-ui-source/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua)

Build 5 passed 1,842 checks in both looks, the Lua 5.1 syntax check, and lint with zero
unknown globals. A 400-session run at 250 steps per session passed 6,357 checks with
zero errors. Stopping the observer when verification ended made the late-reply check
fail in an isolated copy. The packaged build includes both addons and has the same
64 files as Build 4.

### Build 5 installation check

The arm command showed the generic item-diagnostics usage message. The installed files
under `World of Warcraft\_forever_\Interface\AddOns` still matched all 64 entries in the
Build 4 zip, and the manifest reported `forever-0.10.0.1-blackwater.4`. Running the exact
same command against both archived zips reproduced the usage message in Build 4 and
confirmed the expected **Rosecap trace armed** message in Build 5. The existing addon
folders were backed up, the five changed files were installed, and all 64 installed
files were verified against the Build 5 zip. The checklist now verifies the version in
`/aux settings` after reload and before the live scan.

### Build 5 live Rosecap comparison

The Horde Full scan received 345,858 listings, read 325,264 and left 20,594 unread.
It saved 390 market prices, withheld 31,092 keys, and saved zero prices through
verification. Six verification queries sent at item levels 30, 55, 15, 1, 55 and 1.
All six reached their response wait limit without a matching event. Throttle readiness
was true at send, and the saved trace has no dropped signals for those requests.
The progress display stopped at 6/40 because the verification phase used its 30-second
budget. The scan completed and both traces persisted after reload.

Rosecap had unread listings. The client did not identify the key aux constructed for it
as a commodity, so verification skipped it. The manual Full search sent key
`249424/45/0/0` after 0.507 seconds waiting for throttle readiness. At +0.118 seconds,
`AUCTION_HOUSE_NEW_RESULTS_RECEIVED` carried that key while the commodity page flag was
false. `COMMODITY_SEARCH_RESULTS_RECEIVED` then came with no payload and the page flag
true. The matching `COMMODITY_SEARCH_RESULTS_UPDATED` exposed 131 tiers and 5,691 units.
The manual search saved 52s 40c from those units.

This supports testing the browse key for Rosecap. The trace did not record the exact key
that failed Rosecap eligibility, and the other timed-out sends had positive item levels.
The cause of those timeouts is still open.

Build 6 uses a single exact name lookup within a five-second window, inside the existing
30-second verification budget. It requires a complete item list with one distinct
Rosecap key that the client classifies as a commodity. Only a fresh, complete commodity
search with valid tiers and a matching unit total can save the price.

The Build 6 test server rejected the constructed Rosecap key and returned a browse
key with item level 45. A reported total of 151 against 150 tier units left Value
unchanged. A complete matching reply in a separate armed Full scan saved 500 copper
and 150 units. Removing the lookup made the key and refresh checks fail. Both looks passed
1,846 checks. Lua syntax and lint passed, and 400 randomized sessions at 250 steps
per session passed 6,362 checks with zero errors.

On 2026-12-09 all 64 installed files under the active Forever AddOns folder matched
the two-addon Build 6 zip. The file set matches Build 5, so a reload is enough to load
the verified files.

### Build 6 live Rosecap comparison

The 08:28:31 Horde Full scan on 2026-12-09 received 355,841 listings, read 348,098
and left 7,743 unread. It saved 3,875 market prices, withheld 25,753 keys, and
saved zero prices through verification. All six attempted requests ended without
a matching response. Rosecap had identified unread listings. The exact browse
returned key `249424/45/0/0` in 0.206 seconds. The immediate metadata check was
unavailable or lacked a positive commodity flag, so the scan sent no Rosecap query.
Build 6 reported both metadata cases together.

The manual Full search sent the same key after 0.501 seconds waiting for the
throttle. The matching commodity update arrived 0.152 seconds after send with all
141 tiers and 2,074 units. It saved 38s 04c. The generic item-key event preceded
the update while the page-completeness flag was false, as in Build 5.

Build 7 records the metadata state and sends the exact looked-up key for the
armed Rosecap experiment. It requires a Rosecap-specific commodity update or add
event, complete pages, valid tiers, and a tier sum equal to the reported total.
The generic item-key notification alone cannot save a quote, even when old tiers
are present. The two prior manual controls establish the key and event shape for
this item. Whether the client responds during verification in Full scan remains
open, along with the failures for the other six queries.

The automated checks cover both unavailable and negative metadata, rejected cached
tiers after a generic key event, a rejected quantity mismatch, and a complete
matching commodity reply that saves Value. Restoring the immediate metadata gate
or accepting the generic key event made the corresponding checks fail in isolated
copies. Build 7 passed 1,848 checks in both looks, syntax and lint. The 400-session
randomized run passed 6,364 checks with zero errors. Build 6 was backed up and all
64 installed Build 7 files were verified against the zip.

### Build 7 live Rosecap recovery

The Horde Full scan showed 354,059 auctions recorded in 1m 17s, 4,039 market prices
saved, and 7,693 unread auctions. It tried seven commodity candidates and recovered
one price. The armed lookup found key `249424/45/0/0` in 0.155 seconds. Metadata was
unavailable. The query waited 0.508 seconds for readiness and the matching numeric
commodity update arrived 0.111 seconds after send. The scan validated 153 complete
tiers containing 2,266 units and saved 36s 22c for Rosecap.

The live result confirms the exact-key recovery for Rosecap. The ordinary candidate
failures and the source of the incomplete replication rows remain open.

### Build 8 verification window

The preceding 30-second ceiling reached about six unresponsive candidates at five
seconds each. Build 8 gives a manual Full scan up to 180 seconds for commodity
verification. This leaves room for about 36 five-second waits if every request is
silent. Throttle waits, extra result pages and an armed Rosecap lookup also use the
same budget. The phase ends earlier if it finishes the eligible candidates, reaches
the 40-candidate limit, or the scan stops. The five-second response wait, matching
response rules, completeness checks and tier validation still apply.

The automated timing test recovered a commodity after seven five-second waits. It also
checked that silent requests stop at 180 seconds, responsive searches stop at 40
candidates, and cancellation prevents further sends. Reverting the budget to 30 seconds
made the extension checks fail. Both looks passed 1,857 checks, syntax and lint passed,
and 400 randomized sessions passed 6,373 checks. Build 7 was backed up and all 64
installed Build 8 files were verified against the zip.

## Controlled comparison

- **Same input offline.** Load the local saved capture and resolve repeated responses using
  the last full response for each index. Freeze a snapshot at the end of timed retries
  and another after the final pass. Feed the replication readers the same saved result
  tuples and recorded links, use the saved item cache for base names, and run each
  revision's Full scan and history writer against an in-memory copy. The harness used
  virtual time and a simulated list-ready event, so the comparison isolates how the code
  handles supplied rows. The timed snapshot gave stock and `65c169e` 346,646 readable rows
  and 87 saved keys. The final snapshot gave stock, `65c169e`, and Build 4 348,630 readable
  rows and the exact same 87 keys, with zero mismatches against the live Build 4 saved keys.
  Neither snapshot produced a Rosecap market write.
- **Live stock.** Close the game, back up the saved database and current installation, and
  install the unmodified `308c965` package. At the same Horde auction house, run the manual
  Full scan and exit to persist the results. Compare updated history keys and scan-time
  timestamps with the pre-test copy. This reproduced the low number of fresh market
  prices and the stale Moss Agate record. Restore Build 4 with the game closed and retain
  both databases for subsequent checks.

Together these controls show that the fork and diagnostic changes are unnecessary to
reproduce the symptom. The early healthy run lacks a raw capture, and the two live
versions ran against different snapshots. The controls leave open what changed in the
client response, timing, item data availability, or auction population.

## Capturing another run

- With Build 8, run the [current in-game checklist](../../TESTING.md) and capture
  the attempt count, recovered prices and verification duration from `/aux debug scan`.
  Build 7 verified the armed Rosecap path. Builds 5 and 6 supply the manual control.
  The trace records verification eligibility, actual query keys, throttle readiness and
  first events of each observed type and match state. It keeps observing for ten seconds
  after each search ends or until the auction house closes. Result snapshots record the
  page-completeness flag, number of tiers and game-reported unit count. The saved
  manual result also records the written price, units, and timestamp. Use
  `/aux debug scan rosecap show` for the Rosecap lines. The main addon's SavedVariables
  keep the per-attempt details under the market's `rosecap_trace` after reload.
- For a raw replication capture, run `/aux debug scan raw arm` before
  clicking **Full scan**. It arms one capture and replaces the previous dump when that scan
  starts. After completion, use `/aux debug scan` for the summary, and
  `/aux debug scan 249424` or `/aux debug scan 1206` for item results. Reload or log out to
  persist both the summary and the capture. `/aux debug scan raw` reports capture status.
- The optional `auxForever_ScanDump` addon loads on demand and writes
  `AUX_FOREVER_SCAN_DUMP` to its own account SavedVariables file. Main diagnostics work
  independently. The public release workflow packages only `auxForever`. Local debug ZIPs
  include the optional addon. The raw capture is the ordered responses the addon actually
  received from `GetNumReplicateItems`, `GetReplicateItemInfo`,
  `GetReplicateItemLink`, and `GetReplicateItemTimeLeft` when each was called. It preserves
  return positions, nils, flags, and phase markers using a string dictionary and references
  to repeated responses. Its scope ends at replication. Independent commodity query
  responses, unmatched auction-house events, and unread-row link probes are outside it.
- Copy the capture before arming another scan. Decode a trusted local file with
  `lua5.1 tests/tools/decode_scan_dump.lua /path/to/auxForever_ScanDump.lua`.
  It streams one JSON object per response and checks the total response count. Keep the
  source and decoded capture outside Git. Record sanitized counts, item IDs, build
  provenance, and test conclusions here. The latest capture was about 45.7 MB on disk.

## Next discriminating checks

1. Run Build 8 at the Horde auction house. Compare the number of attempted candidates,
   matching answers and saved prices with earlier builds. Record how long verification took.
   A larger attempt count with zero matching replies would narrow the remaining issue to
   the request and response path rather than the overall budget.
2. Test whether a small set of still-incomplete replication rows exposes a usable link or
   version through a separate lookup, and whether an independent result establishes their
   quantity bounds. Record the returned fields as evidence before using them to authorize
   a history write. Keep unknown-version gear protected.
3. For each trial, compare the earliest usable client response, the count of still-unread
   rows, and the market keys actually persisted after reload. Report phase timing with the
   raw capture enabled and without it when useful. One market value saved can represent
   many listing rows, so measure both.
4. Close the case after a reliably reproduced explanation or a verified mitigation. For
   a mitigation, record live refreshes of affected items, why the writes are safe, persisted
   results after reload, and automated coverage of incomplete pages, unknown suffixes,
   and quantity or tier inconsistencies. Document any remaining client-side uncertainty.
