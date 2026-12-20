# Changelog

## 0.24.0

### Raids

- The raid plan's groups come in with the pasted raid calendar: a raid shows them on its Roster tab until a roster made in the game replaces them.
- Roster editor: Add names in the paste box puts a plain list of names on the reserve, ready to drag into groups.
- Roster editor: type part of a member's name in the Add box and press Enter to add them when one level 60 member matches.
- Edit roster on a raid's Roster or Tonight tab (officers) opens that night's own roster in the editor, made for the raid if it has none.
- The roster editor opens in its own window you can move and resize, with 22 px seat rows, a wider guild list and the reserve in view. Esc closes it.
- Raid leaders, assistants and whoever made tonight's raid can use the roster editor for drafts on their own client. Only officers share or delete rosters.
- Paste groups takes typed lines: "1: name, -, name" for a group (the number is optional) and "bench: name, name" for the reserve.
- Roster editor: everyone in your current raid group is in the people list, pugs included, marked *; seat and sort them like members. Add my raid seats them too.
- A sign-up with no linked character now matches a guild character by name or guild note, and Invite works on it. Pick character sets one by hand.
- Inspect shows each raider's gear as two rows of item icons; hover one for the item with its enchant. A mark shows an enchantable slot worn without one.
- Inspect: an item with a random suffix ("of the ...") hovers with its suffix when that raider has this version too.
- Loot rolls: Assign and Roll again also say the ranked rolls in chat, winner first; a tie names who tied.
- Keyword invites take up to five words: /gsraids keyword inv invite 123. A whisper of any of them gets the invite.
- Keyword invites with no raid: /gsraids keyword on invites any guild member who whispers a word, and makes the party a raid when full.
- Keyword invites with no raid can take anyone: the option "Raids: keyword invites from anyone" invites a non-guild player who whispers a word.
- Award line channel in the Raids settings: Raid, Raid warning (default), Guild, Officer or Off. A channel you cannot use fills the chat box.
- Loot rolls: one "5 seconds left" raid warning before a roll closes, when chat buttons send their line; the ranked rolls now go to raid chat.
- Loot log: each drop shows its item icon with the quality border; hover a row for the item, random suffix included.
- Marker bar: /gsraids markers shows eight marker icons. Left-click marks your target, right-click drops that ground marker; Clear removes them.
- Marker bar: Pull starts the game's countdown with a raid warning; Break starts a break, warned at the start and a minute before the end. Lengths in settings.
- Setup on the Tonight tab (raid leader): one click makes the raid, sets loot and threshold, promotes your assistants. Right-click Setup for its options.
- New raid under the raid list: make a raid in the game (title, team, day, start, length). Kept on this character, never sent; Tonight tools work on it.
- Loot window: when two teams raid together (a 40-player raid), a line shows each team's items for the night in its colour. It never changes a roll.
- Officers: the data age line no longer runs under the header buttons. Hover hints on the marker icons and Setup; clearer demo, empty and invite lines.
- Assistants to promote are ticked in one place: right-click Setup on the Tonight tab.
- Run words: /gsraids invite, setup, ready and next do the Tonight steps from a macro or key; ready also starts the game's ready check.
- Marker bar: right-click it and tick Run buttons for a second row: Invite next, Setup, Ready and Next boss, the same steps as the run words.
- Tonight tab: five steps (Sign-ups, Invite, Setup, Groups, Ready check); once a raid group exists, a row with Call next boss, Loot and Pulls.
- Raids opens on Tonight for who made tonight's raid or leads your group. Load raid data, All notes, Attendance and New roster are in a Manage menu.
- Sign-ups tab: Type sign-ups turns a pasted or typed list into this raid's sign-ups on your client. Name/t, /h, /d set a role; ?Name tentative; -Name removes.

### Expeditions

- Followers level to 15. Hillsbrad Foothills opens once the Company builds the Games' second project: expeditions of level 11 to 15.
- Hillsbrad is hard: each run asks more, and success stops at 90, 80, 70 or 55% by danger, so even the best kit risks its follower.
- Level 11-15 gear: a third tier at the Quartermaster and in Hillsbrad's drops, with Steel Scrap to temper it. A Hillsbrad capstone's Rares are of that tier.
- A level 11+ follower reaches guildmates on 0.20.4 or newer. Going back to an older version resets such followers to level 1 and drops Steel Scrap.
- Hillsbrad has its own set, Tarren Mill Vigil: six Rares from its capstone, +Agility and +Stamina, with the set bonus of the other two.
- Five Hillsbrad relics, and a Hillsbrad card in the Book once the region is open.
- A new story chapter in Hillsbrad, The Durnholde Account, after The Last Entry. Its reward is the first Epic: Durnholde Lord's Hauberk.
- Epic gear is stronger than Rare and costs twice as much to temper and repair.
- Going back to an older version after the Hillsbrad chapter starts the story over at chapter 1.

### People

- Tooltip: the "Usually online" line shows at most three hour ranges, then "+N more", so a scattered week stays narrow. The Roster section keeps the full week.

## 0.23.0

### Raids

- The wish list is now the BiS list: "My BiS list" in the game, with your saved items kept.
- A main-spec roll on an item on your BiS list shows a BIS tag in your roll popup and on your row in the loot master's window. Rolls still go main spec first.
- The Tonight tab scrolls, so no raider's row is hidden on a short window.
- Each raid has a loot method (Loot: Roll, SR or Council), set by whoever runs the loot. Roll is the default: every drop is rolled, main spec before off spec.
- Roster editor: Paste groups fills a draft from Raid-Helper's "Groups as rows" export. A name that is no level 60 member keeps its seat with a * mark.
- Demo: run a loot night alone. Made-up drops and raiders, Start roll, your own roll popup, Assign and Change into a demo loot log. Nothing saved or sent.
- Demo: Soft reserve and Loot council run alone too, with a made-up reserve list and a council item.

### Crafting

- Whisper on a request card: the crafter on it and the poster can whisper each other, with the item link ready in the tell.
- Each Known by line on the Recipes page has Whisper, with the item link.
- A chat line (and the minimap glow) when someone takes your request; a chat line when the poster releases, finishes or cancels one you are on.
- Ask for this on the Recipes page and on a Crafters row opens New request with that item filled in.
- Click a Crafters row to open that crafter's card: professions and rank, their recipes with a search, their cooldowns, Whisper and Ask for this.
- Back on the card returns to the Crafters list with your search kept. Your own characters' cards have no Whisper.

### Bank

- New Investments tab, after Contributions: officers, the Guild Master and Bankers keep a watch list of up to 20 materials.
- Everyone sees each watched material's amount in the guild bank, this week's change and last week's change. Everyone in the guild should update.

## 0.22.0

### Raids

- The raid leader's Ready check now also lists raiders without the addon who are missing buffs or consumables, read from the raid's auras. Not read in combat.
- Combat logging turns on in raid instances and off when you leave (Options, on by default); your own /combatlog is kept.
- /gsraids pull [seconds] and /gsraids pull cancel: the raid leader or an assistant starts the game's pull countdown with a raid warning.
- Officers get an Attendance button on the Raids page: nights and pulls per raider from saved boss pulls, with a plain-text export.
- /gsraids break <minutes> and /gsraids timer <minutes> <name> (leader or assistant): raiders with the addon see a countdown bar. Update to see it.
- Tonight lists: Assistants promotes the raiders you tick to assistant when they join, while you lead the raid and are out of combat.
- Re-form raid (leader, asks first) removes everyone else and invites them again, converting to a raid on the way.
- Inspect button on the Raids page for the leader, assistants and officers: talents, missing enchants, empty slots and gear per raider. Raiders need this version.
- A sign-up with no linked character shows a grey "(no character linked)" tag; hover it to see how to link one.

### Bank

- Bank now shows only the guild bank: no character's own bags, bank tabs or gold are read, sent or shown. Older saved bag and own-gold records are dropped once.
- The Gold tab is gone; the guild bank's gold leads the line next to the search box. Everyone in the guild should update.
- Officers and the Guild Master can scan the guild bank, read the guild gold and use the Banker tab, like the Banker rank.
- Fulfilled on the Banker tab is open to anyone with banker powers, not only the Banker rank.
- Tabs: Guild bank first, then Requisitions, Requests, Mine, Contributions and Banker. Bank opens on Guild bank.
- The Guild bank tab lists items one section per guild bank tab, with its scan age, and (old) after two days. Tiles name the other tabs holding the item.
- Running low and Raid night are a section of tiles above the tabs; click a tile to post a requisition or show it in search.
- An open request card says what the guild bank has and in which tab.
- Typing two letters in the Ask the bank item box suggests items, guild bank items first.
- Requests shows open requests only; answered ones are a grey log line each, newest first.
- The guild bank scan now starts when the guild bank window opens in the Forever client.
- Bank lists use the full page width, tiles show whole item names, and the Requests item hint stays on one line.

## 0.21.1

### Expeditions

- Talk writs open a talk box when you target the npc up close; pick the reply to finish the writ. Npcs with no talk window can now be finished too.
- Goodbye or the box's X keeps it closed until you step away or change target.

### Games

- Games no longer stops with "script ran too long" errors while the guild is online.

## 0.21.0

### Raids

- Officers can share a raid night's loot with the other officers: "Share with officers" on the Loot tab.
- Every officer then sees who got what, with the reasons, also for a raid they missed.
- A correction is shared by pressing Share again; the newest share wins. Members see no change.
- Officers can share a roster with the guild and delete it; everyone with this version gets it at the next sync.
- Edit on a shared roster. If another officer saved it first, a line says so, with a button to share yours anyway or take theirs.
- At most 12 rosters are shared at a time.
- Every officer should update before the first roster is shared.
- Roster seats are picked from the guild's level-60 members, not typed in. A seat that is not a level-60 guild member is kept and marked with a *.
- The roster editor takes the full page: the groups on the left, the guild's level-60 members on the right with class chips, and counts per role and class.
- Each seat has a role letter you click to change.
- Drag names between seats, to the reserve, out of the roster, or in from the level-60 list. Or click a name, then a seat.
- A name from the list dropped on a taken seat takes that seat.
- Add sign-ups and Add my raid fill a roster in one click.
- On a shared roster, Copy makes a new draft of it for next week.
- Post to raid chat on a shared roster puts each group's names in your chat box, one line a click.
- On tonight's raid the Tonight tab runs the night: a three-step strip, who to invite with Whisper and Invite, Sort groups and the Ready check.
- All lists on the Tonight tab shows the full lists. The Sign-ups tab on tonight's raid is the sign-up list again.
- Sort groups puts the raid into the linked roster's groups, one pass a click, and shows how many are in the wrong group. Leader or assistant, out of combat.
- Invite asks for a raid as soon as the party cannot hold everyone wanted, and no longer says "converted" before the game has done it.
- Players who decline, are in another group or are not found are marked on their row, and can be invited again at once.
- Keyword invites, off by default (Options > Raids): for one raid night, a guild member on tonight's list who whispers the keyword gets an invite.
- /gsraids keyword <word> sets the invite keyword. Keyword invites are not yet checked in the game.
- The raid leader's Ready check lists only the raiders who are missing something, did not answer or could not be read, with a count line on top.
- Wish lists are now shared with the guild: whoever runs the loot sees who wants a drop as soon as raiders are online, with no pasting.
- Items you already have are marked for the loot runner too.
- A raider still on 0.20.6 sees other raiders' lists, but must update for their own list to be seen.
- My wish list shows whether your list was sent to the guild.
- Main spec and off spec are a two-part switch on each item.
- New in Options > Raids, off by default: item tooltips say how many wish lists want the item ("Wanted by 3").
- When the loot log is full, drops told to you by another player's addon make room before your own awards do.
- The loot log can read rolls from the game's own loot history. Off by default; turn it on with /gsraids loot history on.
- Whoever runs the loot runs it from the raid's Loot tab: the open roll on top, To roll and Done beside it, the loot log one click away.
- Start roll reaches raiders with the addon as a roll popup, and Assign tells them who got the item.
- The roll popup names who runs the loot, says when the item is on your wish list, and shows the time left.
- For a council item the loot runner sees who has it on a wish list, with a two-minute countdown and the council's names.
- Council members get a read-only view with that wish-list table when a council item comes up.
- The loot runner can paste tonight's reserve list (Reserve list); reserved items are settled among their reservers.
- Raiders with the addon see their own reserves on the raid page, and /gsraids sr lists them.
- Assign hands the item over (off by default, not yet checked in the game): the master looter's Assign also gives the item to the winner.
- Officers write boss notes in the game: raids, bosses, a note per boss, and jobs with who holds them per team. Saving shares them with the guild.
- When two officers change the same note, the later save wins; the other officer is told and keeps a draft.
- Members on 0.20.6 see the notes; they need this release only to write.
- The Notes tab shows the bosses on the left and the chosen boss on the right, holders in class colour and your own jobs outlined.
- The raid leader or an assistant can call a boss (Call this boss). Raiders with the addon see it, and their job card opens when they hold a job on it.
- The leader can change who holds a job for tonight only; raiders see tonight's holders after the next call, and a "tonight" mark on the Notes tab.
- Members on 0.20.6 see the call but not tonight's holders; they need this release for those.
- The leader or an assistant can put a boss's jobs into raid chat (To raid chat), one line a click, or whisper one raider their jobs.
- With a roster linked to the raid, the Notes tab marks job holders not in it and proposes a stand-in of the same class; the leader takes it in one click.
- The job card says who called the boss and shows the boss's note under your jobs.
- New in Options > Raids, off by default: the job card follows the fight. After a wipe it shows that boss, after a kill the next one, when you hold a job there.
- A raid leader's call still wins over the job card following the fight.
- A raid's tabs are Sign-ups, Roster, Tonight, Notes, Loot and Pulls. Groups is now called Roster, and the Ready tab is part of Tonight.
- Every tab but Sign-ups shows a one-line title in place of the raid picture, so its content has more room.
- Options > Raids: "Start roll sends the line" is now "chat buttons send their line". Off, each chat button puts its line in your chat box.
- /gsync: the Raids line also counts the guild's wish lists your client holds.
- /gsraids help also names /gsraids sr and /gsraids keyword.
- Raids now sends to the guild: a roster when an officer shares or deletes it, boss notes when an officer saves, and your wish list when it changes.
- From a click of the raid leader, an assistant or the loot runner it also sends the boss call, roll openings, awards and the reserve list.
- Refusals and empty tabs read the same on every Raids screen, and each empty tab says what fills it.
- Tonight's raid always shows the Loot tab; any other raid shows it once a drop is recorded.
- Sort groups is no longer on the Roster tab; it stays on Tonight and its All lists. The invite button reads "Invite next <n>".
- The loot listener is off by default until it is checked in the game: Options > Raids, or /gsraids loot listen on.
- Options > Raids also switches reading the game's loot history. /gsraids help names loot test, listen and history.
- Loading raid data, sharing or deleting a roster, saving notes and sharing loot wait for the full guild roster, and refuse in GuildSync's words.
- The Officers page shows whether you lead the raid now and may edit raid data, with the reason, and logs Raids' officer changes.

### GuildSync

- Overview: Professions covered no longer reads "0/2 at 300" when the guild roster gives every member skill 1.
- It takes real skill from GuildSync Crafting where members share it; with none known it reads "skill unknown".
- New Officers page in the hub window, for officers. It has an Overview, Health, Audit log and Do not invite tab.
- The Overview has a "Needs you" block: one row per module with what waits, a count and an Open button. A row reads "unknown" when the module cannot tell yet.
- Once per session, after the guild roster is read, officers get one chat line when something waits for them.
- The Officers page and its lists wait for the whole guild roster, and say so when it was only partly read.
- Health moved here from Annals: members by last online, new this week, anniversaries and former members.
- GuildSync now keeps the guild log and each member's history on this computer, per guild. The first time, it takes over what Annals saved.
- Audit log: every officer change the suite accepts, and the guild log, newest first. Filter by kind or by officer.
- Do not invite: officers keep a list of names and reasons, saved on this computer and never sent. Names in your guild show on the Overview.
- The first time, the list takes over your old Annals list, read only.
- This character shows what it may do: which officer roles it holds (for example Banker) and why or why not. Everyone sees it, not only officers.

### Kill on Sight

- Officers see "N marks to approve" in Needs you; Open goes to the waiting marks.

### Bank

- Banker characters see "N requests, N sends to confirm" in Needs you; Open goes to the Banker tab.
- This character's Banker role shows on the Officers page, and says when the rank is named Banker but not counted as an officer.
- The Bank page shows a last-heard line, as the Notice Board does.

### Games

- Officers see "The week N draw waits" in Needs you when a weekly draw is waiting.

### Annals

- The Health tab is gone: guild health is on GuildSync's Officers page now.
- The do-not-invite list is gone from Annals: it lives in GuildSync, which takes over your old Annals list as it was.
- Annals now needs this GuildSync; with an older one it says to update GuildSync.

## 0.20.6

### Raids

- Raids' buttons, text and colours now come from GuildSync's shared look, so its page matches the hub's.
- Officers can draft a raid roster of 10, 20 or 40 players (New roster under the raid list). A draft stays on your character; sharing comes in the next version.
- A raid with a roster has a Groups tab: who sits in which group, with tank, healer and dps marks and an off-spec.
- /gsync selftest: the Raids line also counts rosters.
- On raid night the Sign-ups tab starts with who is missing: online and not in the raid, offline, in the wrong group, extra, with Whisper and Invite per row.
- Officers see that list, and so does whoever leads or assists the group.
- Copy missing puts the missing names in the chat box; nothing is sent until you press Enter.
- With a roster linked to the raid (in /gsync demo for now), invites follow the roster, group 1 first, and include seated players who did not sign up.
- Invites do nothing in combat, and an invite the game blocks is reported instead of counted.
- My wish list: keep up to 40 items you want, in order, each main spec or off spec. It shows when it last changed.
- Add to it by clicking in the box and shift-clicking an item, or by pasting item links, item ids or Wowhead links.
- Items on your wish list that you already have are marked "have it" on their own.
- Loot tab: click a drop to see who wants it (from wish lists), or shift-click an item into the box.
- Raid leaders, assistants and officers get a "Say in raid" button that puts the list of names in the chat box.
- Wish lists stay on your own character for now, so the box shows your own list. Sharing them with the guild comes in a later release.
- Loot awards are kept on your character and survive a reload. /gsraids loot lists the last ones.
- A raid with recorded drops shows a Loot tab: each drop under its boss, with the winner, how it was won and the roll.
- Your client logs the Rare and better drops it sees in a raid, next to the awards from the roll window.
- The Loot tab marks a drop as seen, as picked up by the loot master, or as seen going to someone else.
- Officers, the raid leader and assistants can correct a drop on the Loot tab: winner, how it was won, reason, boss, strike it out, or add a missed drop.
- The loot master has a "Loot to roll" window (/gsraids roll): list the drops, start one roll at a time, and it records who got the item.
- It ranks main spec (/roll 100) over off spec (/roll 99) over disenchant (/roll 98) and settles ties with a roll-off.
- Rolls the game hides can be typed in by hand, and the window says how many rolls it could not read.
- Options > Raids: the roll time (10 to 60 seconds) and "Start roll sends the line" (off: the line is put in your chat box).
- Each item in "Loot to roll" shows whether it is a council item or a roll, and why. The loot runner can change a row.
- The loot runner can flag an item for the council before the first pull.
- A council item is assigned from the window with a one-line reason; the loot log keeps the reason.
- A Notes tab with your jobs, the boss's jobs and its note. For now it shows in /gsync demo only; officers write notes in the game from the next release.
- A job card you can pin, drag and close. Options > Raids has two rows for it: open it on the leader's call, and hide it in a fight.
- /gsync demo shows made-up rosters, a Loot tab and notes on its raids.
- A raid's tabs fit in one row at the smallest window, all six of them.
- An open officers card waits while the guild roster is still loading, and comes back when it is ready.
- /gsraids help also names /gsraids loot and /gsraids roll.
- Raids sends nothing new to the guild in this release.

## 0.20.5

### Kill on Sight

- The Kill on Sight List has an Alerts box in place of the /kos off hint, and its count says how many targets were seen in the last 10 min.
- The mark form has labelled boxes and two buttons, Mark my target (grey, with the reason, when it cannot) and Add by name; the answer shows under it.
- The List shows this week's kill grain (paid, cap, grain a kill) and a "paid this week" pill; the paid toast says how many are left.
- The List sorts by Recently seen (kept after /reload), Name or Added, has a search box, and shows "Seen just now" and "Seen today".
- Officers see "Waiting (N)" and get one line and one toast when a member's mark starts waiting, at most one a minute; members no longer see Waiting.
- A member hears once, in chat and a toast, when an officer approves or rejects their mark; Mine keeps it for 7 days with an Approved or Rejected tag.
- The officers' kill grain confirm names only what changed, for example "Grain a kill: 100 → 250", and asks nothing when nothing changed.
- Esc > Options > Keybindings has "Kill on Sight: Mark my target": the key does what /kos mark does, with the same lines.
- The List shows its targets as cards, two a row, beside a details panel; clicking a card fills the panel (Last seen, Why, Marked, Kills).
- A guildmate's kill of an open target is shared: cards say "Last killed by <name>, <ago>" and the details panel lists the recent kills.
- Cards have a bigger portrait (the female face once you have seen her), the class colour, the race's start-zone art and a level coloured by danger.
- Every member's sighting carries the target's level, so cards show the newest level anyone in the guild saw.

## 0.20.4

- Reads later versions' data (followers above level 10, longer writ lists, new Company badges and titles), so no member's record is dropped. No change on screen.

### Expeditions

- Uncommon and Rare drops roll stats: of the Bear, Monkey, Owl or Whale. Assaults lean to Strength, Scouting to Agility, Rituals to Intellect. Dungeons roll even.

### Notice Board

- An event you may remove has a Cancel event button on the Events tab. It asks first, then takes the event off the guild calendar for everyone.

## 0.20.3

- A new install works on today's game client, which names no realm: GuildSync and Kill on Sight no longer wait for one.

### Kill on Sight

- The Kill on Sight page says what an empty List, Waiting or Mine means, and the List says when it waits for the guild roster.

## 0.20.2

- With today's game client naming no realm, GuildSync and Kill on Sight use the realm they saved before, so your
  characters and the KOS list come back.

### Expeditions

- Gear stats give Power by class: Strength for Might, Agility for Cunning, Intellect for Lore. The Barracks and gear tooltips show which stats count.

### Games

- A lottery ticket costs 100 grain, up from 10, and the pot grows by 100 a ticket.

## 0.20.1

### Expeditions

- With Andorhal's mill built, the Quartermaster sells the War Horn and Ritual Chalk: +10% success on Assaults or Rituals.
- The Field Journal gives a follower 25% more XP from one expedition; the Spoils Sack finds Common and Uncommon gear 50% more often.
- The camp has a Mill: it opens with Andorhal's mill and leads to the Quartermaster's supplies.

## 0.20.0

### Expeditions

- Followers have talent trees: Vanguard, Pathfinder or Arcanum, by class, with 2 talent points a level from level 2.
- The Talents button in the Barracks opens the tree. Learn keeps your picks; a reset costs 10 grain a point.
- The quest page has two supply slots: click one to pack a supply from Storage or swap it, right-click to unpack.
- Each granary project the guild finishes in Games opens more of Expeditions, and chat says so once.
- Andorhal's mill puts the Whetstone Kit and Spirit Candle on sale; the seed store adds the Scout's Chart and Grave-moss Charm.
- The Quartermaster's supplies have their own Supplies tab.
- The camp's Apothecary, Tavern, Forge and Arena open with the seed store, watchtower, irrigation ditch and Company hall.
- With the Tavern open you can hold a fourth writ.
- With the Forge open the Quartermaster sells green gear on an Uncommon tab.

### Games

- The Company banner in the store shows your own faction's banner on non-English clients too.
- The Company tab shows what the next granary project opens in Expeditions.
- The Sickle badge shows a farm scythe.

### Kill on Sight

- Killing a listed player yourself pays 100 grain, up to 5 kills a week and once per player a week; not your own marks or in instances.
- Officers set the grain a kill and both weekly caps for the guild in the Kill on Sight options; 0 turns kill grain off.
- Opening the Kill on Sight page no longer puts the cursor in a text box.

### GuildSync

- The window no longer mixes with another addon's panel: clicking it brings all of it to the front.
- Buttons have the game's own button look, and the window and toasts fade in and out; Animations in the options turns the fades off.
- Every menu and dropdown in the suite is drawn by GuildSync itself. Esc closes an open menu together with the window.
- Alt+Z closes the window, like the game's own panels.
- The bug report now says to paste it in #addon-feedback.

## 0.19.0

### Expeditions

- Build a Company at the camp in Brill: hire followers, send them out from the Map Table and bring back what they find.
- Followers reach level 10 and wear gear from the Quartermaster, Storage and the road; gear can be tempered and repaired.
- Writs, relics in the Book, six story chapters and a Guild board of your guildmates' best followers.
- Gear shows Armor or Damage and green stats, and the Stats panel adds up what a follower wears.
- The Map Table has a History list of your last 50 story quests, writs and expeditions.
- The Map Table keeps its zone, quest page and follower when you leave it and come back.
- A chat line says when a follower is back, and the camp shows who came back until you open History.
- Barracks buttons on the Map Table, Quartermaster and Storage, and Send on Expedition takes the follower with it.
- A sound plays when followers come back: one for a Rare find, one for a good run and one for a bad one.
- A toast names each follower who comes back, at login and while you play with the window closed.
- Gear tooltips in Storage, the Barracks and the Quartermaster compare the piece with what your picked follower wears.
- With both ring or trinket slots full, a new one replaces the weaker of the two.
- Storage has Sell All Poor and Repair All buttons.
- Each zone's board has five expeditions a day instead of three, and the two new ones are short and open to new followers.

### Games

- Your grain now pays for Expeditions too.

### GuildSync

- The module list on a guildmate now holds up to 12 modules.

### People

- The Roster member section shows a member's best follower and title from Expeditions.

### Annals

- Four new achievements under Odd Jobs for Expeditions, shown only to you.

## 0.18.1

### Games

- The Harvest field grows slower: 1 grain a minute at the start, 7 at full ranks. Ghoul farmhand and Sharper scythes each add 1 a rank.
- Bonemeal follows the rate: 10 grain on a new field, 70 at full ranks.
- The six granary projects need more grain: 100,000 up to 990,000. A project finished under the old goals opens again until it reaches its new goal.

## 0.18.0

### GuildSync

- When an officer runs a newer GuildSync, chat says your version is outdated and names the latest version.
- That notice also comes at login, from an officer's version heard in an earlier session.

### Games

- A caravan escort keeps the bandits off the trip, for a share of the stake.
- Bonemeal makes your field grow 15% faster for 4 hours, once a day.
- A Lucky charm bought before the first pick doubles a daily game's grain.
- Kodo stables: hold shares in one kodo and earn dividends on its wins; buying and selling cost a 10% fee.
- New field decor and field looks in Company > Store > Field.
- The Company banner in the store shows your own faction's banner.

## 0.17.0

### GuildSync

- Report a bug: /gsync bug or the Report a bug button on This character builds a report to paste in #addon-feedback.
- The report holds the versions, client, place and your newest GuildSync errors. It is not sent or saved anywhere.

### Games

- The Games page opens on a home: a card per game, Flights on its own card, each showing where you stand today.
- One row on every game: All games, the game menu, your grain purse and the info button.
- The purse shows only in that row now; its tooltip says grain is play money, never gold, never traded.
- Who said it?: a line that plays now counts as heard, so you can pick who said it, without the cannot play message.

### Kill on Sight

- Add an enemy by first name and surname: the new Name box on Mark as bounty, or /kos add First Surname [why].
- A name an officer adds goes on the list at once; a member's waits for an officer, as a marked target does.
- A name entry alerts out of combat and becomes a normal one once an officer sees or marks the player, or approves a
  member's mark.

## 0.16.0

### GuildSync

- Guildmates' module icons no longer run into Last heard.
- The Online now zone column is readable at 760x480.
- The demo Guildmates show the running version.

### People

- My profile scrolls at 760x480, with Your characters under it.

### Crafting

- Your own claimed request names who is working on it at the start of the line under the item.

### Games

- WoWdle, Kodo races, Harvest and the Company lottery fit the 760x480 window.
- Harvest's caravan sits higher: the total harvested shows beside Your purse, and the small window drops the Caravan
  header.
- Lottery tickets show on one short line, and the grey note about reaching an officer hides when the lottery column is
  full.
- The kodos run smoothly between clock seconds.
- Who said it? shares "Preview N" before launch.
- WoWdle's daily words are all clearly World of Warcraft words now.
- WoWdle has a Hint button: 20 grain buys today's clue, its category and a short line, shown under the board all day.
- Practice words come with a free hint.
- A day played with the hint carries a * after its tries, on your own result and in Today in the guild.
- The hint line under the board says why the button is greyed: a short purse, a finished word, the demo or a new day.
- An "i" button at the right end of the Games menu row opens a short how-to-play panel for the game on screen.
- At 760x480 the WoWdle board is a little smaller so the hint line and the keys fit.

## 0.15.0

### Kill on Sight

- The list is now made in game: target an enemy player and click Mark as bounty (or type /kos mark).
- An officer's mark goes straight on the list; a member's mark waits for an officer to approve or reject it.
- The page has three tabs: List, Waiting (marks waiting for an officer) and Mine (your own marks, with Withdraw while
  one waits).
- Officers can open a target to edit why it is on the list or remove it.
- The list, marks and sightings travel through GuildSync, so guildmates who log in later catch up.
- When you spot a listed enemy, guildmates see "<you> sees <target> at <place>" with your shard or another shard.
- Only enemy players are spotted, and your client takes at most 5 new sightings a minute from each guildmate.
- Gone: the paste import and /kos reset; the list is now made only in game. 0.5's saved list is dropped on first
  load.

### Games

- Higher or lower (was Vendor price) has a second mode, Flights: two Horde flights, pick the one that takes longer,
  costs more or has more stops.
- Flights has a daily run, Endless, grain, boards and Share as in Vendor price.
- Flights uses 31 Horde flight masters and 474 routes from the game's own flight data; nothing about a pair shows
  before you pick.
- New game: Who said it? A voice line from the game plays and you pick who said it from four names.
- Ten lines a day for the whole guild, Endless, grain, Today in the guild, the boards and Share. Only sound ids and
  names ship, never the words.
- The Games tabs are now one game menu, and the page opens on the game you played last.

## 0.14.0

### GuildSync

- What's new: after an update, one panel lists what changed in the addons you run. Open it again on the Modules
  page, What's new.
- Guildmates: the Modules page shows who in the guild runs the suite, which version and modules, and when each was
  last heard.
- /gsync versions now works for everyone.
- One search box at the top of the GuildSync window finds guildmates, alts, guild log lines, your professions and
  modules.

### People

- The Roster card and hovers show a member's Annals title and points, when Annals is on.

### Annals

- Annals gives People's card each member's title and the points the whole guild can see.
- New achievements for your own track: A Coin for the Company and A Purse for the Company (hold 100 and 1,000 gold)
  and Every Capital.
- A new secret achievement in Odd Jobs.
- Opening a card near the bottom scrolls it into view.
- Achievements draw faster: "Also in the guild" is built only for the card you open.

### Kill on Sight

- A list dated more than 15 minutes ahead is refused; the import line says whether it goes to the guild.
- /kos reset (officers) clears the list so the next one is taken.
- One member can no longer flood sightings or offers: limits per sender, and real sightings stay visible.
- Names and places on the page and in chat drop hidden direction characters. The paste window imports on Enter and
  shows refusals.

### Raids

- The GuildSync search box finds upcoming raids by name, team, day or a signed-up character, and a click selects the
  raid.
- Each raid gets a Pulls tab: who was in the group at every boss pull, at some, and who signed up but never came (mark
  them in /recap).
- /gsraids pulls lists the last five boss pulls this character saw; pulls are kept up to 35 days on the character and
  never sent.
- A Ready tab on tonight's raid: at the ready check every raider's buffs (flask, elixirs, food, world buffs) and fire
  resistance in one table.
- Missing to raid chat fills the chat box with who is missing what; Ask again asks the raid once more. Nothing is sent
  in combat.
- Pulls: a raider who signed up on one character and came on another of their own counts as present, not a no-show.
- The Pulls tab shows a boss pull as soon as combat ends, without choosing the raid again.
- The Ready header says how many answers came from names no longer on the raid roster.

### Bank

- A new Gold tab shows the bank's gold: each bank character, the guild bank, and recent gold in and out.
- Gold sent by mail names the guild member when the game lets the addon read it.
- Bank characters set a minimum per item, and Contents shows what is running low and a Raid night list.
- The Post requisition button fills in a requisition for the amount that is short.
- The search box at the top of the GuildSync window finds bank items by name, with how many and who holds them, and
  open requisitions.

### Notice Board

- Officers' notices and polls now reach every guildmate with the addon.
- Votes reach everyone and keep counting after the voter logs off.
- Officers can post officers-only notices that only officers receive.
- In demo anyone sees the officer view of the forms. Nothing is sent or saved.
- Notices and polls refuse the pipe character and tabs.
- The board saved by 0.2 is cleared once on first load.
- The GuildSync search box finds guild events, notices and polls. Officers-only notices show only to officers.
- Events in the search box also match their type and day, like dungeon, wed or tomorrow.

### Crafting

- A new Cooldowns tab shows whose transmutes, Mooncloth and Salt Shaker are ready, and when the others will be.
- Your own cooldowns are read out of combat and kept for every character on your account, so an alt shows after you
  log out.
- The GuildSync search box finds crafters and recipes, with whose cooldown is ready, and a click opens them on the
  Crafting page.
- Crafting now needs GuildSync 0.14.0 or later.

### Games

- New module Games: small games in the GuildSync window. Grain, its play money, is never gold and is never traded.
- WoWdle: a WoW word of 5 or 6 letters a day, the same for the whole guild, in six tries. Share fills the guild chat
  box with your grid.
- WoWdle keeps your stats and streak and shows today's results from the guild. Practice plays random WoW words that
  are not shared.
- Harvest: your field grows grain while you are logged in, AFK too. Spend it on a Ghoul farmhand, Sharper scythes and
  a Plague-proof granary.
- Harvest sends trade caravans for 1 to 8 hours: they come back with more grain, or Defias bandits take some, also
  while you are logged out.
- Kodo races: a race every full hour. Bet 5 to 200 grain on one of six kodos until the start, watch it run, and watch
  missed races again.
- Vendor price: pick which of two items sells to a vendor for more. Ten pairs a day for the whole guild pay grain;
  Endless runs to the first miss.
- Company: a cosmetic store (titles, name colours, badges, field decorations), the guild's granary projects and a
  weekly grain lottery.
- Guild boards show harvests, race winners, scores and streaks, never the WoWdle letters or the Vendor price items.
- A guildmate's Games results come only from that guildmate: their row shows once you were online together after they
  last changed it.
- Results that cannot be true are left out, and officers can hide a player from every Games board, the granary and the
  lottery.
- An officer draws the weekly lottery on Sunday evening, so everyone sees one winner. Until then the tab says the draw
  waits for an officer.
- On a flight path Games offers the game you played last, once per flight. Turn it off with Ask on flights.
- Before 4 November the days are previews; grain and boards start fresh at launch. /gsync demo shows every tab with a
  made-up guild.
- Kodo races: Skip to result on a replay; the finished race shows places (1st to 6th); a greyed Bet on says when bets
  open.
- Harvest: a greyed Buy rank says how much grain it needs.
- The flight prompt says when the next race's bets open instead of saying it takes bets too early.
- Vendor price: a full Today in the guild list ends with "and N more".
- WoWdle: when a day carries over, "next word in" counts to that day's end.
- Company: a green line after Hide and Unhide, and tooltips on the pager and on cut names.
- Company: group buttons that fit at 760 x 480, and your paid lottery win shown at the smallest size.
- Kodo races run on the whole explored Barrens map: six numbered kodos follow the Gold Road north from Thousand
  Needles past Camp Taurajo and the Crossroads.
- Your kodo is framed in gold. At the default window size the race view leaves out the Last race and Biggest wins
  boards; a taller window brings them back.

## 0.13.0

- Andorhal Grain Company is now one download that holds GuildSync, People, Annals, Kill on Sight, Raids, Bank,
  Notice Board and Crafting.
- GuildSync must stay on. You can switch any other module off in the AddOns list on the character screen.
- Type /gsync selftest about a minute after login to check that everything works.
