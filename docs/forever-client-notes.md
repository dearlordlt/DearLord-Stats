# WoW: Forever, notes for addon authors

Observed on the beta, builds 1.60.1.69913 to 70245 (interface 16001), September and October 2026,
with a probe addon and an `strace` of the client during `/reload`. The launch client is build 70790,
same interface number; these notes have not all been checked again on it.

## It is the modern engine

`WOW_PROJECT_ID == WOW_PROJECT_MAINLINE`, game type `mainline`, with vanilla data. Present:
`C_SpellBook`, `C_TradeSkillUI`, `C_Item`, `C_Container`, `C_AddOns`, `MenuUtil`, `C_DamageMeter`,
`C_Secrets`. Absent: `GetSpellInfo`, `GetItemInfo`, `GetItemCount`, `GetSpellCooldown`,
`GetNumSkillLines`/`GetSkillLineInfo`, `GetTradeSkillInfo`, `GetCraftInfo`, `GetNumSpellTabs`,
`CombatLogGetCurrentEventInfo`. `GetProfessions`/`GetProfessionInfo` exist.

## The combat log is forbidden

`frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")` (and `COMBAT_LOG_EVENT`) raises
`ADDON_ACTION_FORBIDDEN` and shows the "blocked from an action only available to the Blizzard UI"
popup, even inside `pcall`.

## Secret values

`issecretvalue` / `canaccessvalue` exist. For the player, `UnitHealth` and `UnitPower` were secret at
every moment sampled, in and out of combat. Spell cooldown fields and every number from
`C_DamageMeter` are secret while in combat. Any comparison or arithmetic on a secret raises
`attempt to compare ... (a secret number value, while execution tainted by ...)`, so test with
`issecretvalue` first. Readable throughout: `UnitHealthMax`, `UnitGUID`, `UnitName`,
`UnitThreatSituation`, `UNIT_COMBAT` amounts, chat messages, `UI_ERROR_MESSAGE`.

## Absorb shields and buffs (launch client, November 2026)

`UnitGetTotalAbsorbs("player")` exists and was a secret value at every moment sampled, out of a fight
too. A status bar and `SetFormattedText` take it. Out of a fight `C_UnitAuras.GetAuraDataByIndex`
returns readable buffs, and a shield buff's `points[1]` followed what was left of the shield (44, then
30 after a hit), so it is the plain amount; this is inferred from what the shield bar showed, not
probed directly. In a fight `GetAuraDataByIndex("player", 1, "HELPFUL")` returned nothing at all and
`C_Secrets.ShouldAurasBeSecret()` returned true. `C_UnitAuras` also has `GetPlayerAuraBySpellID`,
`GetAuraDataByAuraInstanceID`, `GetAuraDuration`, `GetUnitAuraBySpellID` and `GetBuffDataByIndex`;
`C_Secrets` has `GetSpellAuraSecrecy`, `ShouldSpellAuraBeSecret`, `ShouldUnitAuraIndexBeSecret`,
`ShouldUnitAuraInstanceBeSecret` and `ShouldUnitAuraSlotBeSecret` (they take arguments; not tried).

## Windfury procs and hit amounts (launch client, November 2026)

A shaman's saved cast counts hold thousands of `UNIT_SPELLCAST_SUCCEEDED` casts and no Windfury attack
among them, while the damage meter lists the proc's damage under the spell `Windfury Weapon`. So a
proc sends no spellcast event, and during a fight the only trace is `UNIT_COMBAT` on the target.

`UNIT_COMBAT` for the target, sampled in a party (16 groups of hits, weapon enchant id 283 for
Windfury Weapon rank 1): the action (`WOUND`, `MISS`, `PARRY`) and the school (1) were readable, the
amount of every hit was not. This contradicts the beta note above for the target in a party; solo has
not been sampled since launch. Hits that came together were 0.01 to 0.29 s apart, which fits extra
attacks landing 0.15 to 0.3 s after the swing that set them off (inferred, the events name no source).
In those party fights, guessing procs from three melee results within 0.3 s agreed with the meter in
2 fights, missed Windfury damage in 11 and saw a proc without any in 3.

A second save (12 November 2026, addon 2.29.0, window widened to 0.45 s): 16 more groups of hits, all
in a party again, every amount hidden; hits together were up to 0.44 s apart. Over all fights so far
the proc guess agreed with the meter in 74, missed in 27 and was extra in 32. The meter's per-spell
total for `Windfury Weapon` was readable after every fight (117 fights), so the per-fight rating
works. Not one of 375 procs seen had a readable amount. Solo is still unsampled: the 16 sample slots
filled in the party first. From 2.29.1 hits alone and in a group are counted apart
(`diag.windfury.amounts`, `diag.windfury.solo`, `diag.windfury.fights.solo`), and `diag.feedFmt`
records whether `SetFormattedText` took the hidden amounts.

## The built-in damage meter is the way to get combat numbers

About a second after combat ends:

- `C_DamageMeter.GetAvailableCombatSessions()` -> `{ {sessionID, name (mob), durationSeconds}, ... }`
- `GetCombatSessionFromID(id, Enum.DamageMeterType.X)` -> `totalAmount`, `combatSources[]` with
  `isLocalPlayer`, `totalAmount`, `amountPerSecond`, `sourceGUID`; for `EnemyDamageTaken` the sources
  are the enemies (`sourceCreatureID`, `classification`)
- `GetCombatSessionSourceFromID(id, type, guid)` -> `combatSpells[]` with `spellID`, `totalAmount`,
  and `combatSpellDetails.isPet`

Types seen: `DamageDone 0, Dps 1, HealingDone 2, Hps 3, Absorbs 4, Interrupts 5, Dispels 6,
DamageTaken 7, AvoidableDamageTaken 8, Deaths 9, EnemyDamageTaken 10`. Session ids keep counting
across `/reload`.

### Live values during a fight (from Details' code, build 20261109, not yet probed by us)

Details draws its bars on this client from `C_DamageMeter` alone and never registers the combat log
(`Details/Libs/DF/fw.lua` treats interface 16001 like 12.x). What its code relies on, and what the
DearLord Stats meter (2.30.0) therefore uses:

- `GetCombatSessionFromType(Enum.DamageMeterSessionType.Overall | Current, type)` and
  `GetCombatSessionSourceFromType(sessionType, type, guid, creatureID)`, beside the `...FromID` pair;
  `GetSessionDurationSeconds(sessionType)`; `ResetAllCombatSessions()`; event
  `DAMAGE_METER_COMBAT_SESSION_UPDATED(type, sessionID)` (and `DAMAGE_METER_RESET`).
- In a fight the session table is there, `combatSources[i]` comes sorted by the game, and
  `totalAmount`, `amountPerSecond`, `maxAmount`, `name`, `sourceGUID` are hidden. They can be shown:
  `StatusBar:SetMinMaxValues(0, max, Enum.StatusBarInterpolation.ExponentialEaseOut)` and
  `SetValue(v, interpolation)` take hidden numbers (and ease the bar), `AbbreviateNumbers(v)` returns a
  hidden text, `FontString:SetText` takes it. No sorting, summing or percent in Lua until the fight ends.
- Session fields: `maxAmount`, `durationSeconds`; source fields also `classFilename`, `specIconID`,
  `sourceCreatureID`, `classification`, `deathRecapID`, `deathTimeSeconds`; spell fields also
  `amountPerSecond`, `creatureName` (the pet or totem), `combatSpellDetails.unitName`.
- A creature source (an enemy, a pet listed on its own) is asked for with `guid = nil` and its
  `sourceCreatureID`. Targets of a player come from `EnemyDamageTaken`: each enemy's spell list, kept
  where `combatSpellDetails.unitName` is that player.
- Details shows another player's spells only once their GUID is readable. Whether the API accepts the
  hidden GUID handed straight back is not known; the addon tries it and records the answer in
  `diag.meter.hiddenGuid`.
- No hit counts, crits or overhealing exist in this API (Details switches those columns off).
- The meter code never tests a possibly hidden value for truth or compares it, not even with `nil`
  (`if v then`, `v or x`, `v == nil`): it asks `ns.exists(v)`, which calls `issecretvalue` first. The
  harness cannot catch such a slip (Lua 5.1 has no hook for a truth test), so this is kept by reading.

### Fight time: the game lists whole seconds, rounded down (read 14 November 2026, 36 solo fights)

The saved data of 36 solo fights (addon 2.32.0, Details still installed) has the meter's own time for
each fight, from `PLAYER_REGEN_DISABLED` to `PLAYER_REGEN_ENABLED`, beside the `durationSeconds` of the
game's session list. In 35 of them the game's number is our time rounded down to a whole second:
15.3 and 15, 14.8 and 14, 16.9 and 16, 8.6 and 8. So the game's fight starts and ends with the combat
flag; it does not run on after it (an earlier guess here said it did, and was wrong).

What follows for the per-second numbers, seen in one fight (479 damage, 8.6 s): the source's
`amountPerSecond` was 59.9, which is 479 / 8, the rounded-down length, so it reads high, most of all in
short fights. The spells' `amountPerSecond` were 20.9 for 180, 18.7 for 161 and 8.9 for 77, each amount
/ 8.61, the exact length, and they add up to 55.6. Details showed the first on its bar (59) and the
second in its breakdown (55).

The one fight that differed: game 62 s, ours 33.6 s. Combat had dropped and come back before the game
closed its session, and the two parts add up to the game's number (inferred: the first part was not
recorded). From 2.33.1 the meter adds the parts when combat returns within 15 s and no new session has
appeared.

The session list held 30 fights when 36 had been fought (ids 7 to 36 left), so it keeps the last 30.
`GetSessionDurationSeconds(Overall)` was 625 s against 513 s for the 30 listed.

In a solo fight the first source had: name hidden, class readable, `isLocalPlayer` readable, GUID
hidden, amount and rate hidden. 3448 session-updated events arrived in that play session, the bars
were drawn 2346 times from hidden values and 2837 times from readable ones, with no error logged.

From 2.32.0 the meter uses its own fight time for bars, sum, breakdown, title and copy text once the
numbers are readable, so they agree with each other. If own time and the game's differ by more than
+2 / -6 s the game's is used. For about 3 s after combat, while the numbers are still hidden, the bars
are not redrawn. `diag.meter.clock` keeps the last 12 fights as `id own=… game=…`, and `clockOverall`
the game's overall time against the sum of its session list.

What the addon records for the next read of the saved variables: `diag.meter` with `api`, `interp`,
`abbrev`, `events`, `liveDraws` / `readDraws`, `liveSolo` / `liveGroup` (which fields of the first
source were hidden), `hiddenGuid`, `classColor`, `fightById` (the Current session was empty after a
fight), `readError` / `tipError`, `chat`, `reset`.

## The profession window (from Auctionator's code, build 339; our lines seen working in the game 14 November 2026)

The window is the modern `ProfessionsFrame`. The recipe pane is
`ProfessionsFrame.CraftingPage.SchematicForm`; it calls its own `Init(recipeInfo)` each time a recipe
is picked, so `hooksecurefunc(form, "Init", fn)` is the place to redraw (Auctionator notes that the
events can fire before the pane has finished). `form:GetRecipeInfo()` gives the selected recipe,
`form.Reagents`, `form.OptionalReagents` and `form.extraSlotFrames` are the frames above the free
space where Auctionator puts its cost and profit (its frame is the global
`AuctionatorCraftingInfoProfessionsFrame`, text in `.Total`, anchored by both LEFT and TOP, so the
frame's own bottom edge is not where its text ends). DearLord Stats 2.33.0 draws its own two lines
there the same way. SkillUpForever (the recipe tooltip with the skill range and "Net per craft")
takes its auction prices from Auctionator or TradeSkillMaster only.

## Smaller things that bit

- `FontString:SetText()` errors with "Font not set" unless `SetFont` was called first.
- The global-cooldown spell is `29515`; `61304` does not exist.
- `GetAddOnMetadata(addon, "SavedVariables")` returns nil, so an addon cannot discover what other
  addons declare.
- Addon load order ignores a leading `!`; a leading digit sorts first.
- Characters have names with a space ("First Family"). Per-character files are written under
  `WTF/Account/<account>/<realm id>/<First-Family>/`, while `AddOns.txt` lands under
  `<realm name>/<First>/`.

## Saved variables were not loaded on the beta

Beta build 69913 wrote saved variables at logout and gave addons nothing back at load. The launch
client is reported to have fixed this, so the workaround addon (0DearLordKeeper) was removed from
this repository; it is in the git history.

## The auction house is per faction, and Auctionator does not know

An auction posted on the Horde AH is not found on the Alliance AH (checked in the beta on Sep 22,
2026; stock and prices differ too). Auctionator (build 339) detects Forever as its own game type and
uses its modern-AH code, which keeps one price database per realm, keyed
`GetNormalizedRealmName()` with no faction. A scan on either side overwrites the other side's
prices. DearLord Stats keeps its own scan per realm and faction.

## Auction house API (as DearLord Stats uses it)

`C_AuctionHouse.ReplicateItems()` works while the auction house window is open, once every 15
minutes for the whole account, shared by every addon: a request two minutes after Auctionator's Full
Scan got no answer. The list that arrives is visible to every addon, whoever asked. On the launch client (build 70790) a request sent from a timer a few seconds
after the window opened went unanswered again and again, while Auctionator's, sent straight from its
button click, was answered; so DearLord Stats only asks from a key press or click, like `/who`. Not
proven to be a hardware-event rule, but that is what it looks like. The answer comes as `REPLICATE_ITEM_LIST_UPDATE`; the list has been seen to
arrive well after 30 seconds, so the addon keeps listening until the window closes.
`GetReplicateItemInfo(i)` is 0-based and returns 18 values: count at 3, buyout at 10 and item id at
17. Buyouts are plain numbers, not secret values. A full Horde scan was about 60,000 auctions, read
in 11 seconds in chunks of 500 rows per frame. Goblin auctioneers, and the Skyborne one on Zephras
Isle, report no faction (or Neutral), so they are kept under `<Realm>-Neutral`.

`C_TradeSkillUI.GetRecipeSchematic(id, false)` includes `outputItemID`, `quantityMin` and
`quantityMax`. `GetAllRecipeIDs` also returns modern recipes the character has not learned, so the
`learned` flag has to be checked. The item vendor price is position 11 of `C_Item.GetItemInfo`, and
is nil until the item is cached.


### An item's listing: rows are groups, the buyout is per auction (read 14 November 2026)

`C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)` gives one row per group of identical auctions:
`quantity` is how many auctions are in the group, `buyoutAmount` is the buyout of ONE of them. Up to
2.34.0 we divided the buyout by the quantity, as for a stack. A seller with 57 Red Woolen Bags at
21s 78c each then read as 38c apiece (2178 / 57), and the middle price of the day as 3s 92c, while
the search list beside it showed 21s 78c as the lowest. Since 2.34.1 the buyout is taken as it is;
only an item that stacks is still divided, and the first such row is kept in `diag.ahItemStack`
(none seen so far: things that stack go through the commodity listing).

The full scan (`GetReplicateItemInfo`) is not affected: the scan of 14:33 that day read 209,915 rows
and had the bag at 21s 48c; the six lows it set aside as giveaways were all single auctions
(`count=1`), so they were real listings.

## /who

`C_FriendList.SendWho` only works from a key press or click, and a hook on a player's own key press
counts. An answer holds at most 50 names. The client shows answers in its own `LFGWhoListFrame`, as
well as `FriendsFrame`, and opens it unless the frame stops listening to `WHO_LIST_UPDATE` while the
query runs. On the beta about 2,750 queries, one per 15 seconds, went through without being blocked.

## Never run a game button's own handler from the addon (read 15 November 2026)

Up to 2.34.2 the auction tooltip was refreshed by calling the tooltip owner's `OnEnter` script
(`owner:GetScript("OnEnter")(owner)`), on every Shift/Ctrl/Alt press while an item tooltip with our
price rows was up, and whenever a price arrived at the auction house. Run from an addon, that handler
writes fields on the game's own button (a bag slot, an action button), and the game's code for that
button is tainted from then on, until a reload. What BugGrabber kept from one session:

- `[ADDON_ACTION_BLOCKED] AddOn 'DearLordStats' tried to call the protected function
  'ActionButton1:SetShown()'`, with the stack `ContainerFrameItemButton_OnClick` > `PickupContainerItem` >
  `ActionBar.lua:59` > `SetShowGrid` > `UpdateShownButtons`: a click on a tainted bag slot carried the
  taint into the action bars.
- then, 784 times: `ActionButton.lua:891: bad argument #1 to 'SetCooldown' (... Secret values are only
  allowed during untainted execution for this argument.)`. Cooldown start and duration are hidden
  values on this client, and a tainted action button may not pass them on: no sweep, no numbers.

Since 2.34.3 the tooltip is refreshed through its own data (`GameTooltip:RefreshData()`), and not at
all when the owner has `UpdateTooltip` (the game redraws those five times a second by itself).
A taint lasts until `/reload`.

## One secure button, two actions: on the press and on the release (seen working 20 November 2026)

Built for Summon Hawk in 2.36.0 and taken out again in 2.36.1, because it did not help there; the
mechanism itself works on this client and is kept here for the next use.

From the public retail `SecureTemplates.lua` (`SecureActionButton_OnClick`), which the Forever client
follows closely:

- with the attribute `pressAndHoldAction` set, a key press always acts on the down stroke, whatever
  `ActionButtonUseKeyDown` says, and the up stroke runs a second action;
- the press uses `type`, looked up under the button name given in `downbutton`; the release uses
  `typerelease`, looked up under the real button (`LeftButton` for a binding click);
- so `type = typerelease = "macro"`, `*macrotext-press` for the press and plain `macrotext` for the
  release give two macros on one button. The star matters: with Shift held the lookup prefix is
  `shift-`, and a name without the star is then skipped.

The key reaches the button through `SetOverrideBindingClick` (out of combat only); `GetBindingKey`
keeps returning the real binding while the override is up. In the game, 9 presses gave 9 releases,
each running its macro.

## Summon Hawk needs its attack order after the dive (20 November 2026)

The hawk dives at the target, hits once and flies back to the hunter unless a pet attack order
reaches it after that dive. An order in the cast's own macro, or a tenth of a second later on the
key's release, is dropped when the dive ends; holding the key for well over a second worked. Nothing
may send a pet order without a key stroke (`PetAttack` is protected), so the order has to ride on a
later key. `/petattack [@pettarget,exists,harm,nodead]` in the shot macros is meant for that: it
orders the pets onto what the pet already attacks, so the pet keeps its target (suggested to the
owner, result not reported).

## Dungeon runs: what is still to be seen in the game (written 27 November 2026)

2.37.0 counts each dungeon or raid visit (`Runs.lua`). Built from the harness only; to check from
the first real save (`DearLordStatsDB.runs.list`):

- the name `GetInstanceInfo()` gives here (the run falls back to the zone text without it);
- whether winning a roll ("You won: X") is followed by "You receive loot: X". Only the second is
  counted; if it does not come, rolled items are missing from the runs and the loot session alike;
- coin from a group: "Your share of the loot is X" arrives as `CHAT_MSG_MONEY` and is counted like
  "You loot X".

## Minimap dot tooltips are secret (2026-12-03)

Hovering a herb or ore dot on the minimap shows `GameTooltip` (owner UIParent, one line), but the
line's text is a secret value: addons can show it, never read or compare it. The client's
`TooltipDataProcessor` call for `Enum.TooltipDataType.MinimapMouseover` (= 21) does fire, but its data
is `{ dataInstanceID = ..., lines = {}, type = 21 }`: no name either. So nothing can tell which node a
minimap dot is. Node tooltips (2.38.0) work on the node in the world, where the name is readable.
Questie does not read the dots either: its minimap pins are its own, placed from its database.

## Trainer window (2026-12-05)

`ClassTrainerFrame.ScrollBox` holds a TreeListDataProvider (`Enumerate(nil, nil, false)` needs the
third argument). Its rows are depth-1 nodes whose data is `{ skillIndex, displayIndex, trainerType,
playerMoney }`; the list fills a moment after TRAINER_SHOW. `GetTrainerServiceInfo(i)` gives name,
"available"/"unavailable"/"used", icon, level, "Rank N". `C_Trainer.GetTrainerType()` is 0 at an NPC
pet trainer and 3 in the pet's own Train Beast window, where every rank is offered as available even
when the pet knows it; the pet's spellbook (`C_SpellBook.GetSpellBookItemName(i, Enum.SpellBookSpellBank.Pet)`)
gives name and "Rank N" to tell. Clicking a row trains its `skillIndex`, so the order can change.


## The auction list stays in the client and goes stale (2026-12-13)

`REPLICATE_ITEM_LIST_UPDATE` fires again long after a full read, whenever item data loads, with the list the
client still holds. Auctions that ended drop out of it, so hours later it is mostly what did not sell. Seen:
a full read of 281,519 rows, then 3.5 hours later an unrequested list of 112,640 rows; reading it set Wool
Cloth to 81s (usual 2s) and moved 1,600 of 6,500 items by half or more. Since 2.40.2 a list nobody asked
for is read only for a house with no prices yet; a late answer to our own request is still read.
