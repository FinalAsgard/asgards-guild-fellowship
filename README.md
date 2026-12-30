# Asgard's Guild Fellowship

A World of Warcraft add-on for the guild's member database and Fellowship roster: who each player is, which characters are their mains and alts, and the alias they choose to be called. It supports WoW Forever and WoW Retail from one source tree.

The add-on groups the guild's characters into **players**. Each player has one main, any number of alts, and an optional alias. Every add-on user in the guild shares one official roster through [guild sync](#guild-sync). Officers edit it directly, and players keep their own data up to date by asking for changes, in the add-on or in their guild note, which officers' add-ons apply automatically.

## Installing

Install **Asgard's Guild Fellowship** from CurseForge, for example with the CurseForge app. One download works on both supported clients, WoW Forever and WoW Retail (see [Supported clients](#supported-clients)). To install by hand, unzip the release into your client's `Interface\AddOns` folder so that you have `Interface\AddOns\AsgardsGuildFellowship`.

## Commands

The `/agf probe` commands are for troubleshooting: `/agf help` doesn't list them, but they work when typed.

| Command | What it does |
|---|---|
| `/agf` or `/agf roster` | Opens the add-on's window on the **Guild Roster**, or closes it. |
| `/agf rescan` | Scans the guild's notes right away. |
| `/agf recruit` | Opens the add-on's window on **Recruitment** (see [The Recruitment page](#the-recruitment-page)). |
| `/agf greet` | Opens the add-on's window on **Greetings**, where you edit your Guild Greet greetings and settings (see [Editing greetings](#editing-greetings)). |
| `/agf options` | Opens the add-on's window on **Settings** (see [Settings](#settings)). |
| `/agf minimap` | Hides the minimap button, or brings it back. |
| `/agf tags` | Turns chat tags off, or back on. |
| `/agf lfg` | Shows the LFG button if it's hidden, and opens the [Guild LFG Board](#guild-lfg-board). |
| `/agf profile` | Opens the Roster on your own player (see [Your profile](#your-profile)). |
| `/agf dnd` | Turns [Do Not Disturb](#do-not-disturb) on, or back off. |
| `/agf advertise` | Posts your guild ad to General where you are, now. `/agf advertise trade` posts it to Trade. Works in a macro. Won't post again before your timer allows (see [Guild Recruit](#channels-and-timing)). |
| `/agf channels` | Shows the chat channels Guild Recruit sees where you are: each channel the game lists, whether it's disabled here, and which ones it would post to for General and Trade. |
| `/agf mail` | Opens [Guild Mail](#guild-mail), to mail the guild ranks you pick (officers only). |
| `/agf sync` | Shows guild sync status: whether it's running or paused, when you last synced, how many of your requests are waiting for an officer's add-on, and whether your guild has an official roster. |
| `/agf setdate join\|rank <character> <YYYY-MM-DD>` | Sets a character's join date, or the date it reached its current rank, when you know better than the add-on (officers only; see [Dates behind the checks](#dates-behind-the-checks)). |
| `/agf perf` | Shows the add-on's memory use, its CPU use (when the game's script profiling is on, or how to turn it on), and counts since login of its costly work: roster reads, roster-update refreshes, scans, map redraws, chat tags and greet checks, then guild sync's: card batches merged, roster rebuilds and rebuilds skipped, sync checksums and their cache hits, date messages sent and heard, linked-guild membership applies, and Guild Log cards compacted, then whisper work (whispers sent, held back as offline, dropped, and the library's queued parts purged) and the work after a scan: guild rank flag reads, orphan-check steps, the longest step in milliseconds, and how often adopting orphaned cards was put off for combat or an instance (anyone). |
| `/agf probe` | Shows when the roster last had a full scan, and how many guild notes the latest scan picked up as changed (anyone). |
| `/agf probe sync` | Shows guild sync's cards as your add-on holds them: how many in each tier and their digest, the official roster's origin, and waiting requests and their receipts. Changes nothing (anyone). |
| `/agf probe player <name or alias>` | Shows how your add-on holds a player: its alias, who set it and when, and through which character; each character's link and Discord ID with who set them and when, the Discord ID and alias shown; and the player's last 10 logged changes (anyone). |
| `/agf probe log`, `/agf probe officer`, `/agf probe ready` | Reports what the game gives the add-on: the guild event log, the officer channel, or whether the **Ready** and **Promote to match** flags reach the game's guild roster (officers only). |
| `/agf probe greet` | Shows your greet weight, how many guildmates with the add-on count as online, and how much longer your greet prompts wait because of it. Then whether Greet is on and snoozed, the last five guildmates who came online or joined and whether each got a prompt (and why not), and whether the Greetings card is made and showing, with its last drawing error. |
| `/agf probe discord` | Prints every argument of the next five guild chat lines, with the Discord integration's `discordInfo` expanded field by field, to check what the game sends for lines posted from Discord (anyone). |
| `/agf probe lfg` | Shows the Guild LFG Board as your add-on sees it: your zone's levels and where they came from (the game, the add-on's table of zone ranges, or your party's levels), what the game's zone-level API returns for your map and the world map's, whether you're in a major city, how many dungeons have the game's art, how many questing zones the game's map tree gave, your listing and whether guildmates' add-ons can read it as sent, the listings on your board by tab, and since login how many board messages went out, how many came in and from whom, and how many were ignored and why, then whether the game's party-leader event is registered and which leader calls this client has (anyone). |
| `/agf probe ranks` | A dry run that sends nothing. Shows your rank and its three officer flags (view officer note, listen to officer chat, speak in officer chat), whether you count as an [officer](#guild-sync) now and under v1.4.0's rule, whether this character can send officer-only traffic, then every guild rank with its flags and the same two answers, with a warning when every rank reports identical flags. Also the online members counted as officers, the online members v1.4.0 would have whispered officer data to, and a summary of the last scan's follow-up work (anyone). |
| `/agf probe whispers` | Shows the add-on's whispers since login: how many were sent, held back because the player was offline, dropped after an error, and purged from the game's send queue; how many "No player named ..." lines were hidden or shown; and the last five of those lines, each with the name as the game printed it, whether it had a realm, how long ago the add-on's last whisper part to them went out (or "not ours"), and which feature whispered (anyone). |
| `/agf probe channel` | Measures the [Fellowship channel](#data-across-guilds): sends a burst of test messages on it, then reports how many came back and how fast, with the current pacing. Each echoed message also reports the channel the game says it came on and whether the add-on took it as the Fellowship channel, the public channel, or unknown (and says so when the game can't tell channels apart). Only while your guild is linked (anyone). |
| `/agf probe greater` | Measures the [Greater Fellowship's public channel](#the-greater-fellowship): sends a burst of test messages on it, then reports how many came back and how fast, with the current pacing (how often shared groups and presence go out, and when they're dropped). Each echoed message also reports its channel and the add-on's verdict, as `/agf probe channel` does. Only while your guild has joined the Greater Fellowship (anyone). |
| `/agf help` | Lists the commands, with the version, client, and library status. |

## The add-on's window

Everything the add-on shows is in one window. `/agf`, the minimap button, the add-on compartment, and the guild window's **Guild Fellowship** button open it on the **Guild Roster**. Its sidebar has:

- **Roster**: the guild's players, mains and alts (see [Using the roster](#using-the-roster)).
- **Friends** (see [Friends](#friends)), **LFG** (the [Guild LFG Board](#guild-lfg-board)), **Greater Fellowship** (the [partner guilds](#the-greater-fellowship) you share the LFG Board with), **Greetings** (see [Editing greetings](#editing-greetings)) and **Recruitment** (see [The Recruitment page](#the-recruitment-page)).
- **Note requests** (officers only, under **Officer**, once the guild has an official roster): guild notes whose requests were handled and need clearing (see [Guild notes as requests](#guild-notes-as-requests)).
- **Rank management** (officers only, under **Officer**): who's due a promotion, every player's standing, and each rank's requirements (see [Promotions](#promotions)). Its sidebar button counts the players on its Due list (Ready, Match and Due).
- **Guild Log** (officers only, under **Officer**): the guild's long-term record of joins, invites, leaves, kicks, promotions and demotions (see [Guild Log](#guild-log)).
- **Settings** at the bottom (see [Settings](#settings)).
- **Your character's name** under Settings: click it to open your own player on the Roster, at the **Characters** tab, even when a search or filter would hide your card. Your player's panel shows a **You** badge. Until the roster knows your character (after the first scan), the click does nothing and its tooltip says why.

`/agf` and the minimap button work alike: they open the window on the Roster, close it when it's already showing the Roster, and switch to the Roster from any other page. The window remembers where you left it.

Up to v0.17 the add-on also had an older window with picture tabs, for Recruitment, Recent Guild Advertisements and Settings. Those pages now live in this window, and the old window is gone. Its saved size and position stay in your saved variables, unused.

## Settings

Every setting lives in the add-on's window, and nowhere else:

- **Settings** at the bottom of the sidebar has four tabs. **General** shows or hides the minimap button (the same as `/agf minimap`). **Chat** has the chat tags switch and the colors of the alias tag and the main's-name tag (see [Chat tags](#chat-tags)). **Map** has **Share my location with the guild** and **Show guildmates on the map and minimap** (see [Guild map](#guild-map)). **Fellowship** lists the guilds linked with yours (see [Linked guilds](#linked-guilds)).
- A page's own settings sit behind the **gear** at its top right: the Friends page's **Count guild officers as friends** (see [Friends](#friends)), the LFG page's board settings and **Do Not Disturb** (see [The window](#the-window)), and the Greetings page's prompt settings (see [Editing greetings](#editing-greetings)).
- Greetings and Recruitment have settings tabs of their own (see [Editing greetings](#editing-greetings) and [The Recruitment page](#the-recruitment-page)).

`/agf options` opens the window on Settings. **Esc → Options → AddOns → Asgard's Guild Fellowship** no longer has settings: it shows the add-on's name and version, says where the settings are, and has one **Open Guild Fellowship** button that opens the window on Settings.

A change made in the window or a slash command shows up everywhere at once. Settings are saved for every character on this game install, except the few that say they're per character. The development build's options are labeled "(Dev)".

## Using the roster

### Opening it

The roster is the **Guild Roster**, the **Roster** page of [the add-on's window](#the-add-ons-window).

- `/agf` (or `/agf roster`) opens the window on the Guild Roster. If it's already showing it, it closes the window; on another page, it switches to the Roster. The development build uses `/agfdev`.
- The minimap button works like `/agf`: it opens the window on the Roster, closes it from the Roster, and switches to the Roster from another page. Drag it to move it; its position is saved. `/agf minimap` hides it, and running it again brings it back.
- On Retail, the add-on compartment has an entry for it as well.
- **Open in Guild Fellowship**, in the game's right-click menu on a guildmate's name (in chat, for example), opens the Guild Roster on that player.
- The guild window gets a **Guild Fellowship** button left of **Invite Member**. If the add-on can't find that button, it skips this one quietly.
- `/agf help` lists the commands with the version, client, and library status.

Opening the window never scans the guild, so it's always quick.

The page has a column of player cards on the left and the selected player's [player panel](#the-player-panel) on the right. Across the top it says how many players there are and how many are online, and when you last synced, with **Rescan** on the right. Officers also get three tabs: **Members** (the cards), **Departed** (see [Mains, alts, and departures](#mains-alts-and-departures)) and **Review** (the Discord bridge's merge offers, see [Discord verification](#discord-verification)).

### Guild size

Hover the player and online counts at the top of the Guild Roster for the guild's size, whatever the search and filters: how many players there are, and how many of them are **known** or **unlinked**, how many were active (online, or last online) within 7, 30 and 90 days, who is online now, and how many players have an alias or a declared main. Departed characters never count.

- A **known** player has two or more linked characters, an alias, or a declared main.
- An **unlinked** character stands alone, with no link, alias or declared main. It counts as a player of its own until it's linked, though it may be someone's alt. Linking it moves it from players to alts.

### Guild notes as requests

Guild notes are how players without the add-on ask for changes. They're requests, never a second copy of the roster: once your guild has an [official roster](#the-official-roster), an officer's add-on reads each note that changed and applies what it asks, with the same checks as a request made in the add-on (see [Requests](#requests)).

- `Alias: TheTool` (or `@TheTool`) asks for that alias. `Alias:` alone clears it.
- `Discord: Zelwindran` asks for that Discord alias (your nickname on the guild's Discord server; spaces are fine). `Discord:` alone clears it.
- `DiscordId:` (or `Discord ID:`) is answered with "Only officers can set a Discord ID. Ask one in Discord." and changes nothing.
- `Alt: Toolbox` (or `Main: Toolbox`, or `>Toolbox`) on an alt asks to link it to Toolbox's player. It applies only once Toolbox's own note says `Confirm: <the alt>`, so nobody can attach themselves to someone else's player. Until then it waits, and officers see "waiting for Confirm: on Toolbox" with nothing to do.
- `^` at the very start of the note (for example `^ raid lead`) declares the character as the player's main.
- Keywords can be any case, the space after the colon is optional, and a keyword only counts as a word of its own (`Domain:` isn't `Main:`). A note can hold several requests when they fit.
- On **WoW Forever**, names have a first and last name: `Alt: Tool Box` works, and so does `Alt: Tool` when only one guild character has the first name Tool. On **Retail**, names are single words, and a realm suffix is optional.

Each request is handled once: a receipt records that it was, so an officer who logs in a week later doesn't apply an old note again. A different request in the same note is handled as new. Every note as it read when your guild's official roster was published counts as already handled, so old markers can't change anything.

Officers see which notes to clear:

- The Guild Roster marks a player whose note holds a request that was saved, rejected or couldn't be read. The player panel's **Guild note** section says what happened to each request and **Note should now read: …**, the note with the handled requests taken out and the rest of its text left alone.
- **Note requests** in the add-on's window (officers only) lists every note still needing a clear, with why a request was rejected.
- Retype the note in the game's note editor: add-ons can't write notes.

Until your guild has an official roster, scans still read the old `>Main`, `@Alias` and `^` markers into your own roster.

### Scanning

- Every login (and `/reload`) scans the roster, so ranks, notes and departures that changed while you were away show at once. Only notes that changed are read again, so it's quick. It says nothing in chat unless it found something.
- New members, changed guild notes, and rank or level changes (including promotions made in the game's own guild window) are picked up automatically when the guild roster updates. While you're online the add-on asks the game for a fresh roster every 15 minutes, so a note an officer edits reaches you within 15 minutes, without a relog. `/agf probe` shows when the last full scan ran and how many notes the latest scan changed.
- **Rescan** at the top of the Guild Roster, or `/agf rescan`, scans right away.

Scans run a little at a time, so even a large guild doesn't cause a hitch. A scan that found something says so in chat, and `/agf probe` shows when the last one ran.

### Following the game's guild roster

While the Guild Roster is open, selecting a member in the game's guild roster selects their player there too, when the add-on knows them. With the window closed, nothing opens.

### Mains, alts, and departures

- A player always leads with a character who is in the guild. If their main leaves, an in-guild alt stands in as main: the highest level, then the most recently online. That's for display only and never shared, so it never changes the official roster. Pick another main with **Make this the main**.
- Characters who leave are kept and marked departed. They're left off the player cards, and officers list them on the Guild Roster's **Departed** tab: each character, its player, and when it left. A returning character goes back to their old player automatically.
- **Purge** on the Departed tab removes one departed character. **Purge all departed** removes them all, after asking.

### Organizing by hand

A player card marks a **declared main** (a player who said "this is my main" on purpose), so confirmed players stand apart from characters nobody has organized yet. Players declare their main with **Declare as main** in their player's **⋯** menu (see [Your profile](#your-profile)), or by starting the character's note with `^` (see [Guild notes as requests](#guild-notes-as-requests)). Like the other organizing changes, an officer's declaration is official at once and a member's is a [request](#requests).

Right-click a player card for **Set alias…** and **View player…**. Right-click a character card on the player panel's **Characters** tab for **Link as alt of…** (makes it an alt of another player), **Make this the main**, **Set alias…**, **Split off as own player** (takes it out of its player into one of its own), and **View player…**. The panel's **⋯** button has **Whisper** and **Invite** (for a character online), **Set alias…**, **Set Discord…** and **Merge into player…**. Under the **Characters** tab's cards, **Add alt...** (on your own player, and for officers on anyone's) adds a character that isn't part of a player yet: pick it from the list, which shows each one's level, class, rank and when it was last seen. To move an alt between players, use **Link as alt of…** instead. On your own player, the tab also lists **Your other characters on this computer**: characters in the guild that you've logged in on with this install, not yet on your player. **Add as alt** links one to your player, and **Dismiss** stops suggesting it, for good. The section is hidden when there's nothing to suggest. Below it, **Waiting for an officer** lists your requests that no officer's add-on has applied yet, each with what it does and how long ago you sent it; **Undo** takes one back. It's hidden when nothing is waiting, and on everyone else's player. **Add alt...**, **Link as alt of…** and **Merge into player…** open a picker in a popup over the page, which dims behind it, with a search box, **Cancel** and an **X** (a click anywhere else on the page closes it too). **Link as alt of…** and **Merge into player…** search aliases, every character's name, Discord aliases and Discord IDs, and say when a player matched by Discord; **Set alias…** asks for the text in a small box.

Each player has two Discord values. The **Discord alias** is their nickname on the guild's Discord server: free text up to 32 characters, and two players may share one. The **Discord ID** is their real Discord name, the one you can @: up to 32 characters, capitals and spaces allowed, and only officers set it. **Set Discord…** (also the Bio tab's Discord **Edit**) opens one popup. On your own player you edit only your alias, saved at once, and the popup shows your Discord ID read-only. An officer gets an alias box and a Discord ID box, and can edit or clear either. A Discord ID belongs to one player only. When an officer enters one another player already has, a **Discord ID Already Used** popup says whose it is and asks whether to merge this player with that one, spelling out what each button does: **Yes** merges the whole player into the one with that Discord ID (its alts, then its main), and **No** changes nothing and doesn't save the Discord ID. Discord IDs players set for themselves before December 4, 2026 are kept; one a player sets for themselves after that, even with an older version of the add-on, isn't.

Members can change only their own player: on anyone else's player, the menus offer only what they may do (**View player…**, **Whisper**, **Invite**). A member can link a character only if the add-on knows it's theirs (it's on their player, or they've logged in on it with this install), and only to a player the add-on knows is theirs: **Link as alt of…** and **Add alt...** list nobody else. The link is applied once both characters have logged in with the add-on on the same WoW account (see [Account mates](#account-mates)). Officers can change anyone's. **Merge into player…** links the player's main as an alt of another player, the same as **Link as alt of…** on the main. A main that still has alts can't be moved: move its alts or split them off first.

Changes show up right away. An officer's changes reach the rest of the guild through [guild sync](#guild-sync), and a member's are [requests](#requests), shown to the member at once and to everyone else once an officer's add-on applies them. Data is saved per guild and shared by every character on this game install.

### The player panel

The player panel, on the Guild Roster and the [Friends](#friends) page, shows the player's alias (else their main's name) with their main's level, class and rank and where they are, the **Friend** star, and four tiles: **Discord** (their Discord alias, else their Discord ID, else "Not set", with the Discord bubble once [verified](#discord-verification); hover it for the details), **Grouped** (how often you grouped with them, 0 times included), **Last grouped** and **Joined guild** (officers only). The two dates read as how long ago ("3 days ago", "2 months ago", with ≈ before an approximate join); hover one for the date itself. Its tabs:

- **Characters**: their characters in the guild, main first, each with its role preferences. The one they're on glows soft green.
- **Bio**: their **Discord** (alias and Discord ID), **Location** and **Bio** (see [About me](#about-me)), each "Not set" until it is. On your own player, or anyone's if you're an officer, each has an **Edit** button; Discord's opens **Set Discord…**. Empty either and save to clear it. Your own player's Location and Bio go to the guild at once with no officer approval, and an officer's edit of anyone's does too; the Bio's count is in bytes, since an accented letter takes two.
- **Grouped**: your parties together, newest first, with **Show more**. Right-click a party to **Rename...** it, for example to say what you did together when it only reads "Party"; the name shows in place of its dungeon, here and on the Guild LFG Board's History. Leave the name blank to go back to the dungeon. **Delete...** removes the party from your history once you confirm, and it no longer counts toward how often you grouped or your group friends. A party's date and who was in it can't be changed. Your history is only on your computer, so renaming or deleting never touches anyone else's.
- **Log**: the player's ad count (see [Ad counts](#ad-counts)), when you last grouped, and each character's join and rank dates (officers only), then **Changes** (each change to the player's alias, main, characters, Discord, location or bio, newest first, with when, who made it, and whether it was made here or arrived through guild sync), then **History**: characters that left the player (left the guild, split off, or moved to another player).
- **Rank** (officers on anyone, members on their own player only): see [The player panel's Rank tab](#the-player-panels-rank-tab).

### Finding people

- The search box matches aliases, character names, Discord aliases and Discord IDs. A card found by an alt's name says so ("matches Bolt Smith").
- **Sort** orders the cards by **Name**, **Last online**, **Rank** (with each player's rank after their name) or **Grouped with** (how often you grouped).
- **Rank** shows only players at one rank.
- **Online only** hides players with no character online.
- Cards for players online come first. A card stays where it is when someone logs on or off, until you sort, filter or search again.
- Player cards (on the Roster and in Rank management) don't show who is verified on Discord: only the player panel's **Discord** tile does. In Rank management, the **Discord linked to Battle.net** column shows it for the rank you pick.

## Guild sync

Everyone in the guild who runs the add-on shares one official roster: which characters belong together, each player's main, alias and declared main, each character's [role preferences](#role-preferences), and each player's [Discord, location and bio](#about-me). Officers' settings travel the same way: rank requirements and promotion settings, the guild ad settings, the Welcome mail and who was welcomed, Slow mode, and membership dates. Changes update your roster and chat tags without a rescan.

- Shared data is a set of **cards**. Each card says one thing (this character belongs to that player, this player's alias is X) and carries when its value was set and who signed it. Add-ons compare cards and swap only what differs, and the newer card wins. Two add-ons holding the same cards show the same roster, however the cards reached them, so an edit made stays made.
- An officer is anyone whose guild rank can both view officer notes and listen to officer chat. The guild master always counts. A flag the game doesn't report counts as no. Whether the rank can *speak* in officer chat doesn't matter for who's an officer; it only decides whether your add-on can send officer-only data (the Guild Log, promotion ticks), which goes only on the officer channel and is never whispered. `/agf probe ranks` shows how your guild's ranks come out. Officers edit anyone's data directly, and their edits are official at once.
- Who signed a card is checked once, when it arrives, and never judged again, so a later promotion or demotion doesn't make add-ons disagree about data they already hold. A card dated more than a few minutes in the future is refused.
- Players set their own role preferences and About me, which reach the guild at once. Their other changes are [requests](#requests).
- Something your add-on works out only for display, such as who stands in as main while a player's main is out of the guild, is never shared.
- Every change to a player shows in their **Log → Changes**, with who made it and whether it arrived through guild sync.
- Departures, purges, history (including your [group history](#group-history)) and your own settings stay on your computer.
- The top of the Guild Roster shows when you last synced, how many of your requests are waiting, and whether your guild has an official roster. `/agf sync` shows the same, plus whether sync is paused.
- Every add-on message says which release sent it. When your add-on hears a guildmate on a newer release than yours, **Out of date** flashes beside the version at the bottom of the add-on window's sidebar; hover it to see the newer version. Dev builds don't say or check.
- Sync never gets in the way of play. It sends and processes nothing while you're in combat, or on Retail during a boss encounter or a keystone run, and picks up where it left off once that's over. It works on data a little at a time, so even a large guild's full sync doesn't cause a hitch. Live edits go out at once, ahead of catch-up traffic.

### The official roster

The first officer's add-on to run this version publishes its roster as the guild's official one, automatically, once it has checked with the guild. Nobody needs to run a command.

- Every other add-on then converges to it. Data converted this way counts as older than any real edit, so any edit made after launch wins over it.
- If two officers publish at the same moment, the earlier one wins (then by name), and the guild settles on that one roster, never a mix of both.
- Every add-on converts its own characters' role preferences, Discord, location and bio, so nobody's profile is lost.
- Data from the earlier version of guild sync (pending suggestions, forgery records) is archived on your computer and never used. Members resubmit as requests. Guild note conflicts are gone: the saved list of them is deleted when you load in.
- Add-ons on this version ignore the earlier version's sync messages, and the earlier version ignores this one's.

### Requests

Players maintain their own data. A member's **Set alias…**, declared main, **Link as alt of…** and **Split off as own player** on their own player are requests, and so are the requests in [guild notes](#guild-notes-as-requests). (Your Discord, location, bio and role preferences are your own to set, and reach the guild at once; see [About me](#about-me).)

- Your own waiting change shows in your roster at once, marked ⏳ (not saved to the guild yet). Nobody else sees it until it's official.
- Any officer's add-on that has caught up with the guild checks the request and makes it official, with no click from anyone. A receipt records that it was handled, so it's applied once, whichever officers are online.
- You don't need to be online at the same time as an officer: guildmates' add-ons carry your request.
- Chat tells you the outcome, even if you were offline when it happened: "Saved to the guild: …", or "Not saved to the guild: … (why)". A rejected change simply drops from your roster, which shows the official value again.
- A request is rejected when it's about a player you aren't on, or asks for an alias another player already goes by (ignoring case). A guild note's `Discord:` is also rejected when the username isn't valid or another player already has it.
- [Your profile](#your-profile) lists your waiting requests under **Waiting for an officer** in plain words, for example "Wrench as an alt of Hammer" or "Alias: Hammers". **Undo** withdraws one. Changing the same thing again replaces your earlier request, and changing it back to the official value drops it.

### Account mates

Every character you log in on with the add-on vouches for the other characters in this guild on the same WoW account. Characters in other guilds are never listed.

- **Link as alt of…** applies when both characters' cards list each other, so linking your own alts just works, and nobody can attach a character to someone else's player.
- **Split off as own player** applies when you ask from a character on the same account.
- A character listed by two different accounts (sold or handed over) isn't applied: the officer whose add-on handled it is told, to decide.
- Characters you already vouched for stay valid after a reinstall or on a second computer. New links from there need one login per character.
- For characters on two separate accounts, use the note handshake instead: `Alt:` on the alt, `Confirm:` on the main (see [Guild notes as requests](#guild-notes-as-requests)).

### Catching up when you log in

You don't need to be online at the same time as anyone in particular:

- A while after you log in, your add-on sends the guild a short summary of the cards it holds, never the data itself. If someone's cards match, nothing else is sent. If they differ, one add-on user sends only the cards that differ. That can be any member, but an online officer answers first.
- Who's who (players, mains, alts and aliases) comes first, then Discord and roles, then bio and location, then officers' settings, so chat tags and the roster work almost at once on a new install.
- Every part is kept as it arrives. If the sender logs off partway, another add-on user carries on.
- Officers' bookkeeping (the Guild Log, promotion ticks and their notes) travels only on the officer channel, and only officers' add-ons carry it, so members never receive it, and it is never whispered to anyone. An officer whose rank can't speak in officer chat doesn't send it at all.

### When officers leave

Cards an officer signed stay valid after they're demoted, their rank loses an officer flag, or they leave the guild. An officer's add-on re-signs them under its own officer automatically, keeping their values and times, so guildmates who install the add-on later still accept them. Re-signing never beats a newer real edit. This covers the officers' settings (rank requirements, the guild ad settings, Welcome mail, Slow mode, membership dates), and it works even before your guild has an official roster; only the roster's own cards wait for one. Re-signing waits while you're in combat or an instance, and runs when you're out.

Officer-only data that a former officer's add-on already holds stays on their computer, hidden and unused; nothing is deleted.

If your guild's officers who made the roster official are all gone and you're a new officer, the add-on asks once whether to adopt the cards guildmates still hold. **Adopt** brings the roster back to life for everyone. In a guild with no officer running the add-on, members keep the roster as it was last made official.

## Chat tags

In guild chat, officer chat, party chat, and guild achievement announcements, a tag after the speaker's name shows who the player is (in party chat, only for guildmates: anyone from outside the guild gets no tag):

- If the player has an alias, the tag shows it: Hammer (an alt of Toolbox, alias TheTool) saying hi reads `[Hammer] [TheTool]: hi`.
- If they have no alias and are on an alt, the tag shows their main's name: `[Wrench] [Toolbox]: hi`. If the main has left the guild, it's the acting main.
- Achievements read the same way: `[Hammer] [TheTool] has earned the achievement …`.
- There's no tag when they're on their main with no alias, or when the tag would just repeat their own name.
- A line the game's Discord integration posts into guild chat gets the tag of the player its Discord member is anchored to (see [Discord verification](#discord-verification)), else of the player whose Battle.net-linked character it names (their alias, else their main's name), or else of the player whose Discord ID it came with: `[FinalAsgard] [Bright]: hi from Discord`. A line the add-on can't place is shown as it came.

### Discord verification

When someone talks in the guild's Discord channel with Battle.net linked, the game posts their line into guild chat, and every guildmate's add-on that sees it records a sighting of their player: that's proof they're in the guild's Discord with Battle.net linked, and nobody has to track it by hand.

- The first sighting marks the player **verified on Discord**, for good: it never expires. Each player keeps only when they were first verified and last seen, and whose add-on saw it. An add-on records at most one sighting of a player a day.
- The first time a Discord member is seen, an officer's add-on anchors them to the player whose character was last online on their Battle.net account (or, when the add-on doesn't know that character, the player whose Discord ID matches), and sets that player's Discord ID to the name the bridge sent. From then on, that member's lines credit that player, whichever of their characters was last online.
- When a member already tied to a player is seen on another character (their Battle.net account's last online character), an officer's add-on links that character to their player as an alt, if it's alone in a player of its own, and the Guild Log says so ("Bridge: Zelbank linked to Zel (same Battle.net as Zelwindran)"). The bridge never changes a main and never splits anyone.
- When that character belongs to a player with other characters, or the name the bridge sent is another player's Discord ID, nothing merges on its own: officers get a **merge offer** on the Roster's **Review** tab, counted on the sidebar's Roster button. Each says what the bridge saw, who saw it and when, with **Merge X into Y** and **Different people**. Different people marks that Discord member and character as different people, so the bridge never links or offers them again.
- When an officer splits a character off a player the bridge tied a Discord member to (two people sharing one Battle.net account), the split first asks "Which one is <Discord ID> on Discord?", naming both sides. The one picked keeps the Discord ID, the verified mark and the dates (as they were, with who saw them); the other ends up without them. The bridge never links that character to that member again, but an officer can still link them by hand. Splitting a player the bridge never tied to anyone asks nothing.
- A Discord ID set by the bridge is **locked**: in **Set Discord…** it's greyed out with "Set by the Discord bridge", and nobody can type over or clear it. When the member's Discord name changes, the bridge replaces it, and the Guild Log says so.
- The player panel's **Discord** tile shows the Discord bubble after a verified player's Discord name. Hover it for a short list headed **Verified on Discord**: **Alias**, **Discord ID**, **Verified** and **Last seen** (each a date and whose add-on saw it), and **Last online as** (the character last online on their account, when the add-on knows it), with a note when the bridge set the Discord ID. A player who isn't verified gets just the alias and ID, and a note on how to get verified.

An alias tag is medium blue and a main's-name tag is light blue, so you can tell a nickname from a character name at a glance. To use other colors, pick one of the swatches beside **Alias tag color** and **Main's name tag color** in the **Chat Tags** settings; a sample tag shows the color chosen. Where the game has a color picker, **Custom...** opens it for any color. The colors are saved for every character on this game install. Your own messages are tagged the same way. Characters the database doesn't know yet get no tag. The name stays clickable as usual. Tags come from your own database, so changes you make in the roster show up on the next line.

Tags are on by default. `/agf tags` or the **Chat Tags** settings turn them off, and doing it again turns them back on. The choice is saved for every character on this game install and applies from the next chat line.

On Retail, the game hides chat from add-ons during encounters and keystone runs. Those lines appear without tags, and tags return once the restriction lifts.

## Friends

The **Friends** page of the add-on's window is the people you play with. Pin up to 5 guildmates as your **Friends**: they get the star in greet prompts, on the LFG page and in **Find guildmates**, and can have [friend greetings](#editing-greetings) of their own. Friends are kept on this game install, per guild, and aren't shared with anyone.

- **Your Friends** are on the left as small player cards, then **+ Add a friend** for each open slot. Hover a Friend for an **X** that removes them, or right-click one for **Replace...** and **Remove friend**.
- **+ Add a friend** (or **Replace...**) opens **Choose a friend**: search by alias or any character's name, and pick from the list. When the search matched only an alt, the row says which (**Alt: ...**). **Cancel** goes back.
- **Most grouped with**, under your Friends, lists the guildmates you've grouped with most who aren't Friends, with their party count. Right-click one for **Add as friend** (greyed out while all 5 slots are taken).
- **Count guild officers as friends**, in the page's gear menu, is off by default. Turned on, an **Officers · N** section follows Most grouped with: every officer still in the guild, online first, then by name. A player counts as an officer when any of their characters is in an officer rank, so officers on alts count too. Officers then leave Most grouped with, and an officer you pinned stays under Your Friends only, so nobody shows twice. Guild Greet treats officers as Friends too: they get the star and your friend greetings. Turned off, the section goes and officers are back in Most grouped with when they qualify. The column scrolls when it's taller than the page.
- Click a player to see them on the right: their name with a gold **Friend** or **Most grouped** badge, their main's level, class and rank, where they are and when they were last online, the star (click it to pin or unpin them), **Whisper** and **Invite**, and tiles for their Discord, how often and when you last grouped, and when they joined the guild. Under them, the **Characters**, **Bio**, **Grouped** (your parties together, with **Show more**) and **Log** tabs, and the **Rank** tab for officers (and on your own player), as on the Guild Roster (see [The player panel](#the-player-panel)).

The page is built when you open it, and doesn't change while it's open.

## Guild Greet

When someone joins the guild or a guild member comes online, they get a row in the **Greetings** card (at the left side of the screen unless you move it), with just the name they go by and a short button named for the kind of greeting: **Welcome** for someone who just joined, **Greet** for a login, or **WB** for a welcome back. Hover a button for what it means. Each button is sized to fit its label. Press it to post a random greeting of that kind to guild chat. Nothing is ever posted unless you press the button.

- **Join**: someone joins the guild. They get this instead of a login prompt.
- **Login**: the first time you see someone come online this session, however long they were away.
- **Welcome back**: someone you saw log off comes back 60 minutes or more later (you can change the minutes). Coming back sooner (a relog or a disconnect) gets no prompt.
- **Friends**: not a prompt of its own, but the words for your starred friends. When one of your [Friends](#group-friends) or Top 5 logs in or comes back, the Greet or WB prompt is the usual one, and its greeting comes from your **Friends** greetings. With Friends switched off or empty, they get your Login or Welcome back greetings, so nobody goes unprompted. Someone joining the guild always gets a Join greeting.
- People who were already online when you logged in, your own characters, and friends outside the guild never get a prompt.
- Greet works per player, so switching from a main to an alt is the same person, not a new arrival.
- A prompt shows 5 to 10 seconds (at random) after someone arrives, so your greeting doesn't reach them while their game is still loading. It disappears 90 seconds after it shows, or as soon as that person goes offline, leaves the guild or is removed from it (even before it shows); the small **X** on a row closes that one without greeting.
- **The Greetings card** grows with its prompts; past six, its list scrolls. With no prompts it's hidden, and it opens again for the next one. The **X** at its top right closes it and dismisses every prompt in it (ones still waiting their 5 to 10 seconds still show). **Snooze** snoozes greetings for 30 minutes (see [Snoozing](#snoozing)).
- Drag the card by its title to move it; the place is saved for every character. To place it while there are no prompts, press **Move the Greetings card** (in the Greetings gear menu): the card shows empty until you press **Done moving**, close the window or reload.
- In combat or a boss encounter, prompts wait. When it's over, any that are still under 90 seconds old appear.
- On Retail, the game hides some system messages from add-ons during encounters and keystone runs. Logins it hides get no prompt; nothing breaks.

Greetings can use these placeholders, in any capitalization:

| Placeholder | Becomes |
|---|---|
| `{name}` | The player's alias, else their main's name. |
| `{main}` | Their main's name, even when they have an alias. |
| `{mainFirst}`, `{mainLast}` | The first or last part of the main's name. |
| `{character}` | The character that just logged in. |
| `{characterFirst}`, `{characterLast}` | The first or last part of that character's name. |
| `{class}` | The class of the character that logged in, as the game names it in your language ("Warrior"). |
| `{mainClass}` | The class of that player's main. The same as `{class}` when the main logs in. |

Classes come from what the add-on has saved for each character. When a class isn't known (never seen, or a main with no class saved), `{class}` and `{mainClass}` become "adventurer", written "Adventurer" at the start of the greeting or after `.`, `!` or `?`; a real class name is always used as the game spells it. They work in Guild Mail too. First and last parts only differ on WoW Forever, where names have two parts, so "Hello Mr. {mainLast}" greets Tool Box as "Hello Mr. Box". On Retail, names are one word, so `{mainFirst}` and `{mainLast}` are the same as `{main}`, and `{characterFirst}` and `{characterLast}` are the same as `{character}`. Starter greetings are included. The same greeting is never picked twice in a row. Guild Greet is on by default; turn it off in the **Guild Greet** settings. Greetings and settings are shared by every character on this game install, and **Greet from this character** turns it off on just the one you're playing, say an alt in another guild (hover its info icon for a reminder). Greetings snooze inside dungeons, raids, battlegrounds, arenas and keystone runs (see [Snoozing](#snoozing)).

### Snoozing

While greetings are snoozed you get no greet prompts, prompts showing close, and guildmates who come online meanwhile aren't prompted for later. Greetings snooze:

- **In a dungeon**: inside dungeons, raids, battlegrounds, arenas and keystone runs, while **Snooze greetings when in dungeon** is on (it is by default).
- **In a party**: in a party or raid group, while **Snooze greetings when in party** is on (it's off by default).
- **For half an hour**: press **Snooze** on the Greetings card, or **Snooze greetings for 30 minutes** in the Greetings gear menu. It lasts through a reload. While it runs, the menu's button reads **Wake greetings**, and its info icon shows the minutes left.

Turn on **Greet friends while snoozed** (off by default) to still get prompts for your starred [group friends](#group-friends) (Frequent, Top 5 and Friends) during any snooze.

### Greeting together

The add-on counts greetings by reading guild chat. While your prompt for someone is up, any guild chat line that names them counts as a greeting from whoever sent it: their character's name, their main's name or their alias, as a whole word in any capitalization (on WoW Forever, either part of a two-part name works too). Greetings from Greet buttons and greetings typed by hand count alike, from members with or without the add-on. Lines that don't name them, like "wb!" or "hi all", never count, so the greetings that close your prompt are personal ones. A custom greeting of yours without a name placeholder doesn't count toward anyone else's prompt either.

Once a player has had enough greetings, your prompt for them quietly closes, and you aren't prompted for them again until the welcome-back time (60 minutes unless you changed it) has passed since the last greeting. Each person's greeting counts once, whichever of their characters sent it, and the person's own lines never count. If two people press Greet at the same moment, an extra greeting can slip through. Pressing a greeting button also sends a short add-on message, for guildmates on v0.9.4 or earlier, whose add-on counts greetings only that way; it's heard from them too. It's counted once with the same person's line in guild chat, and goes away in a later release once everyone has updated. Typing a greeting by hand sends nothing extra.

How many is enough is set on the Greetings page's **Settings** tab, each from 1 to 10: greetings (2 by default) for a login or welcome back, and welcomes (3 by default) for someone who just joined the guild.

After each greeting, Greet is locked for a moment so nobody floods guild chat: 2 seconds after your first greeting in a row, 4 after the second, 6 after the third, and so on. While it's locked, the greeting buttons are greyed out and count down, as **WB (3)**. Press again once they unlock; the game only lets an add-on post to chat when you press a button, so nothing is sent for you later. A prompt whose player gets enough greetings from others in the meantime closes as usual. Once a lock runs out with no prompts showing, the next one starts at 2 seconds again.

So the same few quick greeters don't take every greeting, each greeting you post adds 1 to your greet weight, up to 6. While 3 or more guildmates with the add-on are online (counting you), your new prompts wait 2.5 seconds longer per weight, up to 15 seconds, on top of the usual 5 to 10. That gives everyone else a chance to greet first: greetings during the wait count as usual, and once the person has had enough, your prompt never shows. The weight fades by 1 every 5 minutes, also while you're offline, and it's shared by all your characters. A guildmate counts once your add-on has heard theirs since you logged in (their own login announcement, their location updates, or any other add-on message), unless they're inside a dungeon, raid or other instance, where greetings are snoozed by default. `/agf probe greet` shows where you stand.

When officers turn on **Slow mode** (1 to 15 minutes, in the Guild Greet officer settings), each greeter can greet once every that many minutes. While it's on, the Greetings card's header says so in a few words: "Slow mode · 5 min". Hover it for what Slow mode does. When several prompts are showing, pick the one you want: pressing Greet posts it and closes all your other prompts, and you get no new prompts until your cooldown ends. People who come online meanwhile are skipped, not saved for later; guildmates who aren't in a cooldown still get prompts for them. Your Frequent and Top 5 [group friends](#group-friends) are the exception. The cooldown counts from your latest Greet press, is shared by all your characters and lasts through a reload or relog. It follows the officers' current value, so lowering it shortens a cooldown already running and setting it to 0 ends it. Only pressing Greet starts it: greetings you type into guild chat yourself don't. Join welcomes are exempt: their prompts show during a cooldown, stay open when you greet someone else, and greeting one doesn't start a cooldown. The short lock after each greeting and your greet weight work as usual.

### Group friends

Guild Greet uses your [group history](#group-history) to point out the guildmates you play with. Parties count per player, across all their characters:

- **Grouped**: you've grouped with them at least once. Their name shows in blue on their prompts.
- **Frequent**: you've grouped with them 4 or more times. Their name is blue, with a star in front.
- **Top 5**: the 5 players you've grouped with most, whatever the counts. Their name is purple, with a star. Ties go to whoever you grouped with most recently. A Top 5 player isn't also counted as Frequent.

Frequent and Top 5 friends get two perks:

- Their prompts stay open until they've had twice your cap: twice the greetings for a login or welcome back, and twice the welcomes for a join.
- In Slow mode they're held instead of dropped. When you greet someone else, their prompts stay open with the greeting button locked and counting down the rest of your cooldown, as **Greet (4:32)** (whole seconds under a minute). If they come online during your cooldown, they get a prompt, locked the same way. Once the cooldown ends, greet them as usual, which starts a new cooldown. A held prompt stays until the cooldown ends and for the usual 90 seconds after. It still closes when they go offline, leave the guild or have had twice your cap.

The tiers follow your history as it grows: someone you group with for the first time is marked from then on, without a reload. **Highlight group friends** (on by default) turns the marks and the perks on or off together.

**Greet prompts for** (in the Greetings gear menu) chooses who you're prompted for, of every kind, join welcomes included: **Everyone** (the default), **Grouped with** (players you've grouped with at least once, and your Friends), or **My Friends** (only your 5 Friends and your Top 5). Changing it closes any prompts waiting for players who no longer fit. It works whether or not **Highlight group friends** is on, and doesn't change the caps, marks or Slow mode for the players you're still prompted for.

Greeting messages, recruitment ad times, and the officer channel probe travel apart from guild sync's traffic, so a busy sync (a big guild logging in at once) doesn't hold them up.

### Editing greetings

Greetings are edited on the **Greetings** page of the add-on's window: `/agf greet`, or **Greetings** in the window's sidebar. Beside the gear at the top right, **Greet prompts on** / **off** is the same switch as **Show greet prompts**; while it's off the page is dimmed but still works. The page has two tabs, **Greetings** and **Settings**.

**Greetings tab.** Pick a category at the top: **Join · Login · Welcome back · Friends**. A grey dot marks a category that's switched off or has no greetings. Under it, a line says when that category is used, beside its own switch (**Prompt me**, or **Use for friends** for Friends, which only changes the words, never whether you're prompted). A switched-off category keeps its greetings, dimmed under a short note. Then come its greetings, two lines each at most, with the whole greeting on mouseover:

- Hover a greeting for **Edit** and 🗑. **Edit** turns it into a box in place, and **+ Add a greeting** opens an empty one at the bottom. The box grows to four lines as you type. **Save** (or **Add**, for a new one) is greyed out until there's something new to save; Enter saves and Escape cancels. A greeting must fit in one guild chat message (255 characters). If it can't be saved, the reason shows under the box for a few seconds.
- Under the box, **Insert** buttons put `{name}`, `{main}`, `{character}` or `{class}` where your cursor is (hover one to see what it fills in), and **More ▼** has the rest. **Preview:** shows the greeting filled in with your own names.
- Only one greeting is open at a time. Switching category or tab, editing another greeting, or leaving the page drops what you typed.
- 🗑 turns into a red **Delete?**; click it again within 5 seconds to delete, or leave it and it goes back. On the last Join, Login or Welcome back greeting it reads **Delete? (last one)**, since an empty category shows no prompts. An empty category says so, with **+ Add a greeting** right there; an empty Friends category says friends get your Login and Welcome back greetings until you add one.
- When prompts are off on the character you're playing, a banner says "Greet prompts are off on <character>. Your other characters still get them.", with **Turn on**.

**Settings tab.** The numbers, written as sentences with − and + in them: hold − or + to keep going, or click the number and type one. "Count a login as a welcome back after [60] minutes away" moves in 5s, from 1 to 120. The **Close my prompt** card has "Once they've had [2] greetings" and "Once a new member has had [3] welcomes", each from 1 to 10. Officers then get a tinted **Officer · applies to the whole guild** card with the guild's **Slow mode** slider; everyone else gets one line saying what the guild's Slow mode is.

**Gear menu.** The gear opens the **Greetings** menu: **Greet from this character**, **Snooze greetings when in dungeon**, **Snooze greetings when in party**, **Greet friends while snoozed** and **Snooze greetings for 30 minutes** (hover their info icons for what they do), **Highlight group friends**, **Greet prompts for: Everyone / Grouped with / My Friends**, and **Move the Greetings card**, which reads **Done moving** while you place it and ends when the window closes.

Everything on the page is the same setting as the slash commands use, so they always agree. Long absence greetings from older versions are deleted when you update, since that category is gone: a first login after a long time away is a Login.

## Guild Recruit

Guild Recruit spreads the guild's recruitment ads out: every zone sees the guild now and then, and nobody spams a channel. When you're somewhere the guild hasn't advertised lately, a small **Guild Recruit** window in the add-on's look, with a gold edge (centered, about a quarter of the way down the screen, so it's never mistaken for the Greetings card) asks **Advertise in Elwynn Forest General?** or **Advertise in Trade?**. Press **Post** to send an ad there. Nothing is ever posted unless you press the button. Drag the window anywhere you like; it stays where you drop it, across reloads and on every character.

### Who gets prompts

- Only characters whose guild rank can invite to the guild. Without that permission there are no prompts, and the Recruitment page's **My ads** tab is greyed out, with one line saying why.
- The first time you log in on such a character, Guild Recruit asks **Help with guild recruitment?**. **Yes** turns prompts on and **No** turns them off; closing the question asks again next login. Each character has its own answer, and you can change it any time with the switch on the Recruitment page's **My ads** tab.
- If a character loses invite permission, its prompts stop at once, and its answer goes back to undecided at the next login, so you're asked again if it's promoted later.
- You need an ad to post. **My ad** and **Guild ad** each have a switch on the **My ads** tab: each prompt picks one of the ads that are on (and not empty), at random. With both on, it's either; with one on, it's always that one. With no usable ad, there are no prompts.

### Channels and timing

- **General**: each zone has its own timer. You're asked to post in a zone's General once it has gone 60 minutes (by default) without a guild ad there.
- **Trade**: one channel in every city, so an ad in one city counts for all of them. You're asked once it has gone 60 minutes (by default) without one. You're only prompted for Trade where the game has you in the Trade channel and can post there. General and Trade are found by their English names, so on a client in another language there are no prompts.
- **Your timers**: set your own General and Trade timers with the sliders on the **My ads** tab, from 5 minutes to 4 hours in whole minutes, to be asked more or less often. A timer saves when you let its slider go.
- **The guild's floor**: officers set the shortest time the guild allows between ads, 30 minutes for General and 10 for Trade by default (never below 15 and 5, at most 4 hours). Nobody's timer goes below it, so officers decide how often the guild can advertise. Each slider shows the guild's floor hatched on its track, with **Guild floor: N** under it; a shorter timer waits for the floor.
- Officers can also pause recruitment for the whole guild, and turn the guild ad off by clearing it.
- Staying in one place, you're prompted again when a timer runs out.
- **Not now** hides that channel's prompt for 10 minutes. **Off here** stops prompts in the current zone (its General, and Trade while you're there), on every character, until you turn it back on: the zone is listed on the Recruitment page's **Advertised Zones** tab with a **Turn back on** button.
- Prompts wait during combat, boss encounters, dungeons, raids, battlegrounds, arenas, and keystone runs, and close when you leave the zone or city they're for.
- **Advertise on demand**: `/agf advertise` posts your ad to General where you are, and `/agf advertise trade` posts it to Trade. Put either in a macro on your action bar. It works without a prompt, after **Not now** or **Off here**, and in places with no map where you're never prompted (the Deeprun Tram). It counts like any other ad. To prevent spam, it won't post while the guild's last ad in that channel is newer than your timer, and it tells you how long to wait. It also won't post during combat or in an instance, without an ad or invite permission, or while officers have paused recruitment.
- Ads are posted exactly as written, up to 255 characters. A send the game refuses doesn't count as an ad.

### Advertising together

Add-on users tell each other when and where they advertised, so nobody double-posts:

- When your ad posts, other add-on users record it and their prompt for that channel closes. Prompts wait a few seconds (at random) before showing, so two people rarely get the same one at once.
- When you log in, or enter a zone or city you have no recent time for, your add-on asks the others. If nobody answers within a few seconds, the channel counts as not advertised in. Only one or a few add-ons answer each question.
- Times are saved for each guild, so they last across reloads and logouts, and a relog doesn't prompt you for a channel the guild advertised in within your timer. A saved time older than your timer is asked about again, never taken as the last ad.
- No officer needs to be online, or use the add-on at all: members recruit and coordinate with their own ads and the default timers. The officers' ad, gaps and pause only take effect once an officer sets them, and they're only accepted from officers. The newest change wins.
- Without the add-on's messaging libraries, Guild Recruit still works, going only by your own posts.

### Ad counts

Every post counts toward the player who made it, on all their characters together. The player panel's Log tab shows **Advertised: N (M in last 30 days)**. The 30-day number falls as ads get older, even if they don't post again. Only ads posted through the add-on are counted.

Everyone gets the **Recruiters** tab of the Recruitment page (see [The Recruitment page](#the-recruitment-page)): every player who has advertised, by name with their alias, ranked by ads in the last 30 days and then all time.

Everyone also gets the **Advertised Zones** tab. It lists each channel your add-on knows was advertised in lately (for example "Elwynn Forest General" or "Trade"), who posted, how long ago, newest first, and when the next guild ad is welcome there. When your add-on only heard the time from someone running an older version, the poster shows as "not known". Ad times and posters are kept for 4 hours, across reloads and logouts, so a relog never forgets where the guild just advertised. The list updates as new ads arrive.

### The Recruitment page

**Recruitment** in the add-on's window sidebar (after Greetings, or `/agf recruit`) holds Guild Recruit. It opens on **My ads**, and has up to four tabs:

- **My ads**: "You've posted N guild ads (M in the last 30 days)", then **Offer to post my recruitment ad where the guild hasn't advertised lately** for the character you're on. Under **Ads you post** are two matching cards, **My ad** and **Guild ad**, each with its own switch, under the heading "Each prompt picks one that's enabled, at random". Write your ad in place, with a counter out of 255. The guild ad is shown in full, and its card says only officers can change it (or that they haven't set one yet). Last come your **General** and **Trade** timers: each one's label, with its slider centered under it and the guild's floor hatched on the track. On a character that can't invite, the tab is greyed with one line saying why. While officers have paused recruitment, a banner says so; your ad and timers are kept, and you can still change them.
- **Advertised Zones**: each channel advertised in lately, with who posted (their name in class color, their alias in grey; click the name to open them on the Roster), how long ago, and **Next ad**: **Due** when the guild's floor for that channel has passed, else **In N min**. The times stay current while the tab is open. Under it are the zones you turned off with **Off here**, each with **Turn back on**. With no advertised zones known, it says so.
- **Recruiters**: every player who has advertised, ranked by ads in the last 30 days and then all time, with both counts. Your own row is highlighted. Click a name to open that player on the Roster. With nobody advertised yet, it says so.
- **Officer Settings** (officers only): **Pause recruitment for the whole guild** first, then the guild ad (with a counter out of 255), and the shortest wait between guild ads in a zone's General (at least 15 minutes) and in Trade (at least 5), up to 4 hours, in whole minutes. The guild ad saves when you leave its box, and a slider when you let it go. They reach every add-on user through guild sync.

## Guild Mail

Guild Mail lets an officer send one mail to many guild members at once: launch plans, "come join our Discord", rule changes. You write it once, choose who gets it, check the list, and the add-on sends the mails one at a time while showing progress. It's only for officers: the guild master's rank, or any rank that can both view officer notes and listen to officer chat.

### Opening it

- At a mailbox, officers get a third tab, **Guild Mail**, after Inbox and Send Mail. It lists your guild mails (see [The Guild Mail tab](#the-guild-mail-tab)); **New** and **Edit** open the Guild Mail window next to the mailbox.
- `/agf mail` opens the window anywhere, so you can write and price a mail away from a mailbox. **Send** needs an open mailbox ("Open a mailbox to send"). A non-officer is told that Guild Mail is for officers, and never sees the tab.

### Choosing who gets it

- **Send to these ranks**: tick one or more ranks, in any combination.
- The line below the ranks sums up the other choices, for example "Send to: Mains only · Skip Discord · Skip inactive". **Edit** opens a panel beside the window to change them:
  - **Mains only**: one mail per player, to their main. A player with no main set gets it on the character the roster treats as their main. A player whose main isn't in a ticked rank gets nothing.
  - **Most recently online character**: one mail per player, to whichever of their characters in a ticked rank was online most recently.
  - **Every character**: one mail to each character in a ticked rank.
  - **Skip players on Discord (verified, or with a Discord ID)**: anyone whose player the [Discord bridge](#discord-verification) verified, or who has a Discord ID on file, gets nothing. A player on Discord who was never seen there and has no Discord ID still gets the mail.
  - **Skip characters not online in the last 30 days**.
- Your own characters are always left out, and so are characters who have left the guild.

### Writing it

The subject and message can use the same [placeholders as Guild Greet](#guild-greet), in any capitalization. Each mail fills them in for its own recipient, and `{character}` is the character the mail is sent to. **Preview**, beside **Message**, opens a panel showing the mail exactly as the first ticked recipient will get it, with the list of placeholders.

A mail's subject can be up to 64 characters and its message up to 500, counted after the placeholders are filled in. A recipient whose mail comes out too long is shown with a red warning (for example "subject too long (69/64)"), unticked, and can't be ticked.

### Checking the list and the cost

- **Recipients (42 mails)** shows how many mails will go out. **Edit** beside it opens the list: each character, their player, rank, and when they were last online, each with a check box. Untick anyone to leave them out; the count then reads "40 of 42 mails". Unticked recipients stay unticked, across reloads too.
- At the top of the list, type in **Search names** to show only characters (or players) whose name holds it. **Check All** and **Uncheck All** tick or untick everyone the search shows. To mail just one or two people: **Uncheck All**, search for them, then tick them.
- The cost line shows how many mails and players, and the postage: "42 mails to 38 players · Estimated cost: 12s 60c (30c each)". It updates with every change. At a mailbox it uses the game's own price; away from one it uses the standard 30c.
- Below it is your money. If it isn't enough, the cost turns red and **Send** waits with "Not enough money for postage".

### Sending

- **Send** asks first: "Send 42 mails for 12s 60c postage?". With 20 or more different characters it adds: "The game lets you mail about 20 different characters at a time. The rest will wait for you to resume them later." Then the mails go out one at a time. Each waits for the game to confirm the last one, plus a moment, so the game doesn't drop mails sent too fast. Progress shows as "Sent 17 of 42 · Postage spent: 5s 10c", and each row is marked sent or failed.
- A mail the game rejects is marked failed with the game's reason (for example "Cannot find mail recipient."), and sending moves on.
- The game only lets you mail about 20 different characters in a while (it's anti-spam, and counts every character on your account). When it says "You have reached the in-game cap of unique mail recipients", sending pauses instead: nobody is marked failed, the window says "Paused: the game's mail limit was reached. Try again later.", and **Send** becomes **Resume**. The limit wears off with time; Resume tries the refused mail first and pauses again if it's still in force.
- If the game doesn't answer a mail within 10 seconds, that mail fails ("no response, will try again at the end"), sending moves on, and it's tried once more after the rest. If the game doesn't answer then either, it stays failed.
- If the game blocks the add-on from sending, **Send** becomes **Send next**, and from then on each mail goes out when you click it.
- Each recipient is checked just before their mail goes out. A send can resume days after its list was made, so anyone who has left the guild since (as of the last roster scan) is skipped, shown as **skipped (no longer in the guild)**, and never mailed.
- Closing the mailbox closes the Guild Mail window too.
- **Stop** halts once the mail in flight is answered. **Continue** then sends to everyone still pending, so nobody gets the mail twice, and **End** gives up on them. Closing the mailbox stops sending the same way; reopen it and Guild Mail to continue.
- When it's done, the summary reads "Sent 40 · Failed 2 · Postage spent: 12s", with the failures still listed. Change anything to start a new mail.
- While a send is under way, everything but Send and Stop is locked.

### What's saved

The subject, message, ticked ranks, Send to choice and both skip boxes are saved for every character on your account as you change them, so you can write a mail, log off, and send it later. They come back the first time you open Guild Mail after a reload or relog. A saved rank the guild no longer has is ignored. Anyone you untick in the recipient list stays unticked too, across reloads, until you tick them again or start a **New** mail.

Every send is saved as it goes, for your whole account: once you press Send the mail is locked, and its recipients and how far it got are kept, mail by mail. After a reload, relog or the game closing, the newest unfinished send comes back when you open Guild Mail or the mailbox, on any of your characters (the one resuming pays the postage), and **Continue** sends to whoever is still waiting, so nobody gets it twice. A send paused at the mail limit comes back paused.

If the game closed while a mail was waiting for its answer, nobody knows whether it went: that recipient comes back **unconfirmed** and is never sent again on its own. Open the mail with **View** in the Guild Mail tab and press **Send** to send it again, or **Skip** to leave it.

### The Guild Mail tab

The mailbox's **Guild Mail** tab lists your guild mails:

- Your **draft**, if it has a subject or message, with **Edit** to open it in the window.
- Every mail you've sent, newest first, with its state (Sending, Paused, Paused at the mail limit, Stopped, Done or Cancelled), its progress ("Sent 19 of 42, 2 failed") and when its newest mail went ("last sent 5 min ago"), so you can tell when the mail limit may have worn off.
- **View** opens the mail in the window, read-only: its text, the mail as its first recipient got it, and every recipient with their status, with Send and Skip on an unconfirmed one.
- **Resume** carries on with a mail's waiting recipients (at a mailbox). Only one mail sends at a time, so Resume waits while another is going.
- **Cancel** gives up on a mail's waiting recipients, after asking; nothing more is sent for it. **Remove** takes a finished or cancelled mail off the list, after asking.
- **New** starts a blank mail, asking first ("Discard the current draft?") if the draft has text.
- **Use again** (on the list or on a mail's View page) makes a sent mail your draft: its subject, message, ranks and Send to choices come back with everyone ticked, ready to send to another group. It asks first if your draft has text. The sent mail stays on the list until you **Remove** it, so you can use it again whenever you need it, for example each time someone is promoted to a rank.
- **Welcome mail** opens the guild's [welcome mail](#welcome-mail) settings.

A mail paused at the limit doesn't hold you up: **Edit** your draft and send a new one, and the paused mail waits in the tab to be resumed later.

## Promotions

Each guild rank can have **promotion requirements**: what a player at that rank must do to move up to the next one. Officers set them up and work through them on the **Rank management** page of [the add-on's window](#the-add-ons-window), and on the player panel's **Rank** tab. The *player* earns the rank: a player has **one rank-up checklist**, on their highest-ranked character in the guild (their main, when several share the top rank). Ticks, notes, overrides and snoozes all go on that character; the player's other characters have no checklist of their own and catch up through **Promote to match**. If another character later outranks it, the checklist moves there, starting fresh for its rank. A player who meets every requirement is **Ready**, and an officer promotes them in the game's own guild window (add-ons aren't allowed to promote). Ranks are always named by the rank promoted *to*: "→ Member".

Rank management is only shown to officers (the guild master's rank, or any rank that can both view officer notes and listen to officer chat), and appears or disappears without a reload when someone is promoted or demoted. The rest of the guild only sees their own progress (see [Your own progress](#your-own-progress)).

### Due

The **Due** tab (Rank management opens on it) lists the players whose time requirements are met, so you can see who to check on. Due only shows for ranks with at least one manual step, a checkbox or a checkbox that needs a note. A rank whose requirements are all automatic (days, level, add-on, Discord) has nothing for an officer to check, so its players are never Due: they show as Ready once every requirement is met, and their progress ("Not yet: N days") stays on the All players tab. Overriding a failed automatic requirement doesn't count as a manual step.

- **Ready**: every requirement is met. The row lists the characters to promote.
- **Match**: the player's alts are behind their highest rank (see [Promote to match](#promote-to-match)). The row lists them.
- **Due**: the time is up, but something else isn't. The row says what it's waiting on ("Has Discord ID · Interview").

Ready comes first, then Match, then Due. The search box finds players by alias or character name, and the footer counts Ready, Match, Due and snoozed. The sidebar button counts the Ready, Match and Due rows together, which is the list's length; the footer breaks that count down into Ready, Match and Due.

The list is a column on the left. The selected player shows on the right in the [player panel](#the-player-panel), opened on its [Rank tab](#the-player-panels-rank-tab): their standing, the characters to promote, and every requirement with its detail. Click a row to show that player. Until you do, the first row's player shows. Tick checks, override, and **Snooze** right there, without leaving the page. The All players tab has the same panel.

**Snooze** is on a Due player's panel (there is none for a player who can't be Due), and in their right-click menu (see [Right-click a player](#right-click-a-player)). It puts them off for their rank's snooze length (see [Requirements](#requirements)), counted from the click, in one click. While snoozed they leave Due, and the All players tab says **Snoozed until <date> by <officer>**. Ready isn't affected: tick what was missing, and once every requirement is met they're Ready at once. When the snooze ends they're Due again if they still aren't Ready. There's no unsnooze. Snoozes are shared with every officer, including those who log in later, and only taken from officers. When two officers snooze the same character, the newest wins. A rank change clears the snooze.

### Promotions for, and the grid

**Promotions for** picks one rank by the rank promoted to ("Promotions for: Member"), or **All ranks**. Hover it for a reminder. The list narrows to the players up for that rank and becomes a grid across the page, with a column per requirement of the rank (the player panel makes way for it until you pick All ranks again, or click a name):

- An automated cell is green when it's met and red when it isn't, with the add-on's detail ("44 d", "≈12 d" for an approximate date, "level 66", "not seen", "seen 3 d ago", "not set").
- An officer check is a check box, ticked or unticked at once with no confirm. A check that needs a note asks for it first (**Save** ticks it, **Cancel** leaves it unticked). A ticked check shows its note, or who ticked it.
- Right-click a red cell for **Override as met…**, with an optional reason: the cell turns gold and reads "met by override". Right-click a gold cell for **Remove override**.
- Click a column's header to put the players who meet that requirement first: its label turns green. Ready players stay at the top, since they meet everything. Click it again for the usual order (Ready, then Due). A requirement with a number (days in the guild or at the rank, or the level) sorts by that number instead: highest first, click again for lowest first, and once more for the usual order; players whose number isn't known go last. Picking another rank goes back to the usual order.

Click a player's name in the grid to open them: the page narrows to the Due tab's list and panel, with the same rank still picked. The **X** at the panel's top right brings the full grid back. Changing the rank, the tab or pressing Refresh does too.

**Missing** picks one requirement of the picked rank (or of every rank, for All ranks) and keeps only the Due players missing it. A chip with an **X** names it, its column's header is highlighted, and the footer counts them: "9 of 22 players due → Member are missing: Discord linked to Battle.net".

### All players

The **All players (N)** tab lists every player in the guild with their standing in words: **Ready**, **Match**, **Due**, **Snoozed until <date> by <officer>**, **Not yet: N days** (counting down to the last time requirement still open), or **No requirements**. The soonest come first. **All**, **Snoozed** and **Not yet** filter it.

### Right-click a player

Right-click any player in Rank management (on Due, All players, or the grid) for a menu headed with their name, where they're online, and their standing:

- **Whisper** goes to the character they're online on, else their main.
- **Invite to group** invites the character they're online on. It's greyed out while they're offline.
- **Snooze**, for Due players only, under a divider, with the rank's snooze length beside it ("14 days"). It's the same snooze as the panel's.

### Requirements

The **Requirements** tab is the editor. Every rank starts with no requirements, so nothing changes until your guild sets them up. On the left, each rank is listed by the rank it promotes to ("→ Member") with how many requirements it has; click one to edit it.

- **Automated checks** are switches, each with a number (days or a level) where it takes one:
  - **Character days in guild**: this character has been in the guild at least N days.
  - **Player days in guild**: the player has, counted from the earliest join among their characters still in the guild, so a long-time member's new alt doesn't have to wait.
  - **Days at rank**: the character has held its current rank at least N days.
  - **Character level**: the character is at least level N.
  - **Has the Guild Fellowship Addon**: any of the player's characters has been heard on the add-on.
  - **Has Discord ID**: the player has a Discord ID on file (see [About me](#about-me)). Requirements made as "Has a Discord name set" show and check as this.
  - **Discord linked to Battle.net**: the [Discord bridge](#discord-verification) verified the player: they were seen talking in the guild's Discord with Battle.net linked.
- Switching a check off deletes it, along with any overrides on it.
- **Officer checks** are the ones an officer ticks. **Add check** and **Add check needing a note** ask for the text (a note holds up to 100 characters, such as which event the member attended). Each has ▲ ▼ to reorder it, **Rename**, and **Delete**, which asks first: every tick and note on it is dropped too.
- **Alts should match this rank** (see [Promote to match](#promote-to-match)), and the **Snooze length (days)**: 1 to 90, 7 by default. Changing it only affects new snoozes.
- If the guild master inserts or removes a rank, requirements stay with their rank's position, and the editor warns when the rank there now has a different name, so you can check they still belong.

Requirements reach every add-on in the guild through [guild sync](#guild-sync). When two officers edit the same item, the newest edit wins everywhere. Changes are only taken from an officer's add-on, so nobody else can send one, even in an officer's name. An add-on that logs in catches up from an officer online.

### Ready for promotion

A Ready player is on Rank management's Due tab, and their characters to promote show an up arrow just after their rank in **the game's guild roster**. Promote them in that window. `/agf probe ready` says how many are ready, whether the roster's rows are being followed, and how many flags sit next to the rank (open the guild roster first). A row whose rank isn't shown gets the arrow at its right edge instead, beside the guild note marker.

Any rank change, up or down, clears that character's ticks, notes and overrides. A character promoted and later demoted back to a rank starts that rank's checklist afresh. That holds even on an officer's add-on that was offline the whole time, once the guild log (or an officer's date) shows when it came back to the rank.

### Promote to match

When a player has characters at different ranks, officers see each alt that's behind flagged with the rank to promote it to so it matches the player's highest, for example **Promote to match: Officer**. The highest rank among the player's characters still in the guild sets it, whichever character holds it. The guild master's rank is never a target, since a guild has only one guild master: the guild master's alts are matched to the rank just below it. The flag doesn't depend on promotion requirements, so it shows even for an alt whose rank has none. It clears by itself once the alt reaches the rank, including when it's promoted in the game's own guild window.

The flag shows in three places:

- **Rank management**: the player's **Match** row lists the alts to bring up.
- **The panel under the game guild roster's member details**, when that alt is selected, saying which rank and why, for example **Promote to Officer to match Toolbox (Guild Master), this player's highest.** It shares the panel with the [guild note](#guild-notes-as-requests) section when both apply.
- **The game's guild roster list**, as the same up arrow as Ready for promotion, tinted blue. Hover it for the rank, for example **Promote to match: Officer**. An alt that's both behind and ready shows the blue arrow. `/agf probe ready` counts the alts to promote to match, lists each with its target rank, and says how many rows show the blue arrow.

Members never see match flags.

Each rank in Rank management's [Requirements](#requirements) tab has an **Alts should match this rank** switch. It's ticked by default. Untick it and alts aren't matched to that rank: an alt is flagged with the next rank down that's still ticked, and isn't flagged at all when none between it and the player's highest rank are. For example, untick Officer, and an Officer's alt at Member is flagged **Promote to match: Veteran**. The setting is shared with every officer, the newest change wins, and flags update as soon as it changes. The guild master's rank has no switch, since alts are never matched to it.

### The player panel's Rank tab

The [player panel](#the-player-panel) on the Guild Roster and the Friends page has a **Rank** tab for officers on anyone, and for a member on their own player only. It shows the player's standing and the rank promoted to ("Due · → Member"), the characters to promote, and each requirement with its detail ("30 days (needs 7)", "level 66 of 70", "met by override · Levels on an alt", or who ticked a check and its note). Officers work on it there as in the grid: tick checks (one that needs a note asks for it), right-click a failed automated requirement to override it or take the override back, and **Snooze** a Due player.

Ticks, notes and overrides reach every officer's add-on through guild sync, including officers who were offline, who catch up when they log in. They're only taken from an officer's add-on, so nobody can tick their own items, even in an officer's name.

### Your own progress

A member sees the Rank tab on their own player only, read-only: their standing, and each requirement toward the next rank with whether it's met and its progress. It says "Only officers can change this checklist." and never shows anyone else's progress.

### Dates behind the checks

The automated items use a few dates the add-on keeps for each character, shared with the whole guild so members' own progress is accurate:

- **Joined**: from the guild log when it has the join, else from when the add-on first saw the character in the guild, marked approximate. A character that leaves and comes back counts from its newest join.
- **At this rank since**: from logged promotions and demotions, or from when a scan saw the rank change.
- **Before tracking**: characters already in the guild the first time the add-on scans it count as older than any number of days, so long-standing members don't look like newcomers on day one. A join found in the guild event log replaces it.
- **Add-on heard**: the last time any add-on message came from the character.

Officers who know better can set a date by hand: `/agf setdate join Toolbox 2025-03-14` or `/agf setdate rank Toolbox 2026-09-01`. A date set by an officer wins over the others.

## Guild Log

Officers' add-ons keep a long-term **Guild Log** of the guild's membership: joins, invites (with who invited), leaves, kicks (with who removed them), and promotions and demotions (with who did it, and to which rank), and each Discord ID the [Discord bridge](#discord-verification) replaced ("Brightmane's Discord ID was changed by the Discord bridge from zadethor to Brightmane"). It's read from the game's guild event log, which turns its "3 days ago" ages into dates, and from events the add-on sees as they happen. The same event read more than once, or by several officers, is kept once, on one time every officer's add-on settles on. Copies of an event that older versions saved are folded into one when nothing is lost by it: every name, actor and rank they hold is kept, with the best time. Entries are kept forever.

- Officers' add-ons share the log with each other over the officer channel only, and catch up when an officer logs in. It is never whispered, and an officer whose rank can't speak in officer chat doesn't send it. Members' add-ons never receive or keep it.
- The **Guild Log** page (under **Officer** in the window's sidebar) says how many entries are showing out of the whole log, then lists them newest first under day headings (**Today**, **Yesterday**, then dates), each with its count. Each entry reads as a sentence, such as "Ragnhild (Ragna) promoted Lumashield (Brightmane) to Member", with its time and a dot in its type's color: joins green, invites light green, leaves orange, kicks red, promotions blue, demotions purple and Discord ID changes Discord blue. Characters are in their class color with their player's alias in grey after them; click one, or the officer who acted, to open that player on the Roster. A character the roster no longer knows is grey and can't be clicked. Entries known only from the game's guild log, which gives just a rough age, show an approximate date ("~ Nov 26") and a **from the game's log** tag.
- The search box finds characters, their players' aliases and the officers who acted: all of a player's characters show together. **Range** is all time, or the last 7, 30 or 90 days. **Show** is **All events** or one event type, each with its color dot.
- The list scrolls through the whole log, however long, and new entries appear while the page is open.
- On the Roster, a player's **Log** tab adds a **Guild Log** section for officers: every entry for any of that player's characters, newest first, in the same sentences and colors, each with its date. **Open in Guild Log** opens the Guild Log page searched for that player. Members' Log tab has no such section.

Where the game's guild event log can't be read, everything still works from live events, roster scans, sync and hand-set dates. `/agf probe log` reports what the game's event log gives the add-on, and `/agf probe officer` checks the officer channel.

### Welcome mail

Officers can set up one guild **Welcome mail** for newcomers. **Welcome mail**, beside **New** in the mailbox's Guild Mail tab, opens its page in the Guild Mail window: a subject and message (with the same placeholders and limits), **Save**, and **Send the welcome mail to newcomers**, which starts off. The page shows the welcome as your own character would get it. Saved text is shared with every officer's add-on through guild sync, the newest change winning, so whoever sends it sends the guild's current text. Only officers can change it.

While it's on, a character your add-on first sees in the guild (the "has joined the guild" message, or new in a roster scan) is due a welcome **24 hours** later, so there's time to link an alt. When it's due it's left out if it turns out to belong to someone already in the guild, or already welcomed, even if their other character has since left. Each player gets one welcome, on their main if they have one, else on their first character seen. Someone who left before they were due is dropped. A character the add-on already knew is rejoining, not new, and the guild's very first scan never counts.

Due welcomes collect in a **Welcome mails** row in the Guild Mail tab, and the tab's title counts them: **Guild Mail (3)**. The row reads "Welcome mails: 3 waiting", with **Edit** (the welcome mail's page), **View** and **Send**. Send fills each one in with the welcome mail as it is then, and sends them like any other mail, pausing at the limit and kept across reloads. Each welcome that goes is shared with the other officers' add-ons, which drop that player from their own Welcome mails, so nobody is welcomed twice (unless two officers press Send within seconds of each other). Switching welcome mail off adds nobody new; welcomes already waiting stay until sent or cancelled, and cancelled ones aren't due again.

## Guild LFG Board

The **Guild LFG Board** (**LFG** where space is short) shows the parties your guildmates are forming, and lists yours. Listings come from parties, not forms, and a party is never listed without your yes: list it yourself, or turn on **Auto-list my parties**. Nobody ever gets a prompt they didn't ask for: you **Ask to join** a listing, and the leader decides.

Only guildmates with the add-on see the board. To reach the others, use [Ask in guild](#ask-in-guild). With [linked guilds](#linked-guilds), the board is shared across the whole Fellowship, and groups you choose to share also reach [partner guilds](#the-greater-fellowship) (see [Linked and partner guilds](#linked-and-partner-guilds)).

### The LFG button

A small rounded button with a tree sits wherever you drag it (saved per character). It's separate from the minimap button, which stays as it is.

- A **gold count** in its corner shows how many listed groups the character you're on could join. In a full party it turns gray, so it doesn't pull your eye mid-dungeon.
- A strong **gold glow** means a group you could join appeared since you last opened the drawer, with one pulse per new group. There's no glow while you're in a party, in combat, in an instance or in [Do Not Disturb](#do-not-disturb). For a chat line too, turn on the new-groups chat line in the LFG settings.
- A **flashing gold glow** means the add-on is asking whether you're still looking (see [Keep-alive](#keep-alive)). It flashes until you answer.
- An **orange glow** means the drawer has a question for you: someone left your full party (see [Someone leaves](#someone-leaves)), a member came back on another character (see [Swap](#swap)), a leader invited you, an alt you held a slot for is here (see [Invites and Accept on an alt](#invites-and-accept-on-an-alt)), or your run's first passenger joined (see [Run listings](#run-listings-wow-forever)).
- **Right-click** it for **Open Guild LFG Board**, **Open Roster**, **Open Friends**, **Show Nearby** and **Hide LFG button**. **Open Roster** and **Open Friends** open the add-on's window on the Guild Roster or Friends, or switch it there if it's open on another page. **Show Nearby** opens the drawer on the guildmates in your zone, one per line with their level, each name a menu to whisper them. Hiding it means "not taking part right now": it stays hidden on that character until you type `/agf lfg` or turn **Show LFG button** back on. Your party is still listed with a best guess, but nothing asks you anything, and guildmates whisper you instead of asking to join.

### The drawer

Click the button to slide a small drawer out to its left; click again, or its **X**, to close it. Click anywhere in it other than a button to open the full board.

**Your slot** is always on top:

- **Not in a party:** "You're not in a party", your level and zone, **Start a group** and **I'm available** (see [I'm available](#im-available)). While you're available, a "You're available for … **Stop**" strip takes its place.
- **In a party:** its purpose, level range, size and whether it's **Open to guild** or "not on the board", with its role tiles: a dungeon's Tank, Healer and DPS (open roles in color, filled ones grey), a person tile per player for anything else. Your own tile has a white outline, and hovering a filled tile shows who's in it. A dungeon party shows **Your role: <role>** above its tiles; click it (or your tile) to change your role. A listed party you lead has a pencil (**Edit** on the full board), a person icon (**Who might join**), **Ask in guild** and **Stop looking**; one that isn't listed has **List your party**.
- **Roles:** click a role tile to change it. The leader (or contact) can change anyone's; a member only their own. The menu offers the roles still open that the member's class plays, and guildmates' boards show the change.

Under it, **Groups for you** lists the groups you could join, a short list that scrolls (one card and the top of the next). Each card shows what it is, its leader, size and level range, its role tiles, and **Ask to join** (or **Whisper** when the leader takes no asks). A gold star after the name means a [friend](#friends) is in it; hover the star for their names. The header shows how many groups there are for you.

**Quick start.** **Start a group** and **List your party** open a small popup beside the drawer: **What's it for?**

- **Questing** lists you at once in your current zone, in its level range. Use the pencil on your listing to pick another zone on the full board.
- **Dungeon** shows the dungeons that fit your level; pick one to list it. **Other…** opens the full board's dungeon search.
- **Other** (raids included) opens the full board's editor.

Listing a questing or dungeon group opens [Who might join](#who-might-join).

**While you're being asked something** (what your party is for, whether to list a party with players outside the guild, whether to fill an empty slot, whether to swap a member in, whether to join a leader's invite, whether to invite an alt that's here, whether you're still looking or still available, or which dungeon your run is for), the question and its answers take the drawer's place. A questing listing stays in its zone when you move; edit it to change the zone.

### Who might join

**Who might join** opens beside the drawer after you list a questing or dungeon group, and from the person icon on your party.

- **Questing:** guildmates **In <your zone>**, then **In a city** at the right level. Alts are never suggested.
- **Dungeon:** first **Up for <dungeon> · N players** (see [Up for and the demand summary](#up-for-and-the-demand-summary)), then guildmates **Online now** on a character that fits, then **Online on an alt** with an alt that fits. Players in Up for aren't repeated below.
- **Other groups and raids:** no suggestions.

Your [friends](#friends) are starred and come first; a tree marks guildmates with the add-on; guildmates already in a group are greyed (known when anyone in their party has the add-on). A guildmate who snoozed your nudge shows **Busy**, one who ignored it **Ignored**. **Whisper** opens the chat box with a line about your group typed in, not sent; then the button reads **Asked** for this listing. For an alt, **Ask** types a request to log over instead.

### Keep-alive

A listing stays up until you stop looking, your party ends, or you log out: it never runs out on its own. Now and then the add-on checks you're still looking: a questing listing every 30 minutes, but only once you've left the zone it's listed for; any other listing every hour. The LFG button flashes until you answer, and the drawer says where you are and what you listed ("You're in Westfall, listed for Duskwood.") with **Still looking**, **Stop looking**, **Who might join** and **Ask in guild**.

### Nudges

When a new group you could join is listed, your drawer opens on it with a small sound: the group, its note, **Ask to join as <role>**, **Ignore** and **Snooze 30 min**. Each group nudges you once. Nudges wait while you're in combat, in an instance, in a party or in [Do Not Disturb](#do-not-disturb), and show once that's over if the group's still there. **Snooze** holds every nudge for 30 minutes; **Ignore** is for that group only. The leader's [Who might join](#who-might-join) shows them as **Busy** or **Ignored**.

**Open the drawer for new groups** and **Sound for new groups** (in the LFG gear menu, both on by default, for every character) turn nudges off, or keep them but silent. With nudges off, new groups only glow on the button.

### The window

`/agf lfg` and **Open Guild LFG Board** open the add-on's window on the board. Its sidebar is described under [The add-on's window](#the-add-ons-window): **Roster**, **Friends** (see [Friends](#friends)), **LFG**, **Greetings** (see [Editing greetings](#editing-greetings)), **Recruitment**, **Rank management** and the **Guild Log** (see [Guild Log](#guild-log)) for officers, and **Settings** at the bottom. The **gear** at the top right opens the LFG settings (**Show LFG button**, **Auto-list my parties**, **Show my party on the guild's board**, **Open the drawer for new groups**, **Sound for new groups**, the chat line for new groups, **Play a sound for Ask to join requests**, and at the bottom **Do Not Disturb**, the same account-wide setting as `/agf dnd`; and, once your Fellowship has a partner, **Share new groups with partners**, see [Linked and partner guilds](#linked-and-partner-guilds)); the **X** closes the window. Chat tags and Guild Map have their own tabs on the Settings page (see [Settings](#settings)).

### The board

At the top is **your party's card**:

- **Solo:** **Start a group**, which lists you as a group of one. Your listing becomes your party's when someone joins, and stays up while you're looking (see [Keep-alive](#keep-alive)).
- **Leading an unlisted party:** **Your party is Playing**, with **Open to guild** (it lists your party, so guildmates can ask to join). Guildmates see it as [Playing](#playing-parties) meanwhile.
- **Leading** an open party (or the guild contact of a party whose leader isn't in the guild): **Open to the guild**, your listing as others see it, with **Edit**, **Ask in guild**, **Find guildmates** and **Stop looking** (your party stays together but shows as Playing). **Find guildmates** (while your party is open and has room; greyed out otherwise, and on a Playing party with "Open your party to the guild to find guildmates") opens a list in place of the board: guildmates online now whose level is in your listing's range and, for a dungeon, who play a role still open, each with **Invite** and **Whisper**. Then offline characters that fit, whose player is online on another character, shown as "Bobalt (22 Priest) · alt of Bob, online as Bobmain": their **Whisper** goes to the online character with a request to log over typed in, for you to send or not. You, your other characters and everyone in your party are left out; guildmates already in a listed group are marked "In a group" and listed last. Online guildmates come before alts, and within each your starred friends (a Friend or a Top 5) come first, marked with the star. The drawer has its own list, [Who might join](#who-might-join). The list is built when it opens; **Back** returns to the board. **Edit** opens it in the card: **What's it for?** — **Dungeon** (search the list; dungeons that fit your level come first, and typing finds any dungeon), **Questing** (pick a zone from the list, your current zone chosen to start; zones that fit your level come first, the rest under Other levels, and the listing takes the zone's level range: the game's, else on WoW Forever the add-on's table of zone ranges, else your party's levels 5 either way), **Raid**, **Other** (your own words), or on WoW Forever **Run** (see [Run listings](#run-listings-wow-forever)) — and a **Note** of up to 60 characters. **Roles in your party** shows each member's role icon by their name; click a name to set their role from the roles still open that their class plays. The leader (or contact) sets anyone's; in someone else's party, **My role** on the party's listing sets your own, and the listing shows it once the leader's add-on hears it. A role set here wins over the game's party menu, and is forgotten when that member leaves. Without one, a member's role is the game's party menu role, then their own role preference, then the first their class plays.
- **In someone else's party:** the listing, read-only.

Below it are four tabs:

- **Relevant Parties · N:** at the top, the **Up for a dungeon** [demand summary](#up-for-and-the-demand-summary) when guildmates are available; then large gold-bordered cards for groups you could join on this character: the purpose, level range and size; the members in class color, each with their role's icon in a dungeon (a crown for the leader, a star for your Top 5 [group friends](#group-friends)); role tiles on the right with their icons (open roles in color, filled ones grey); the note, **Ask to join** and **Whisper**. Then, under **Your alts could join**, small cards with the type, levels and leader (in class color; click to whisper) and a row of small role tiles.
- **Nearby · N:** a **Nearby in <zone>** card listing the guildmates in your zone, one per line, their levels in a column left of their names in class color, for finding people to quest with.
- **Other Parties · N:** small greyed cards for full groups and groups nothing of yours fits, then under **Playing** the [Playing parties](#playing-parties).
- **History:** your own recent parties, newest first, 20 at a time with **Show more**: the date, the dungeon when known, and the guildmates, with a star for Top 5 group friends (see [Group history](#group-history)).

Click any name on the board (a card's members, Nearby, History) for a menu with the name at the top and **Whisper** under it. A click anywhere outside the menu closes it.

A dungeon is relevant when your level fits and a role you play (by your [role preferences](#role-preferences)) is open; questing when your level fits the zone and there's room; a raid or other purpose when you fit its level range, or always for a raid with none; a run when there's a passenger seat and you're below its highest dungeon, whatever your roles. A slot [held for someone logging over](#invites-and-accept-on-an-alt) counts as filled.

### Listing your party

- **Auto-list my parties** (in the LFG gear menu) is **off by default**. Off, a party you form or come to lead isn't listed and you aren't asked anything: list it from the board's **Open to guild** when you want to (**Start a group** when you're solo). A party filling up never lists it either.
- **With Auto-list on**, becoming a party's leader (inviting someone, or being promoted in an unlisted party) lists it straight away for what it looks like it's for: the dungeon you're in, else questing in your zone, updated when you enter a dungeon (a purpose you set yourself is left alone). When the add-on can't tell, the drawer asks what it's for; ignoring the question means **Not looking**, which keeps it from being opened to the guild, and there's a "don't ask for 30 minutes" choice for quick trading parties. **Not looking** or **Stop looking** keeps that party from being listed for good. It can still show as [Playing](#playing-parties); turn off **Show my party on the guild's board** to keep it off the board entirely.
- **A party with players outside the guild** (with Auto-list on) asks first whether to list it at all. If the leader isn't in the guild, the first guildmate to answer becomes the listing's contact.
- With your LFG button hidden, nothing is listed; with Auto-list on, a chat line says your party wasn't listed and how to list it.
- Taking over a listed party's lead keeps its listing, Auto-list or not.
- A listing goes as soon as its party disbands or its leader chooses **Stop looking**, and after 5 minutes without word from its party's add-ons. If its leader or contact logs off, it's handed to another guildmate in the party.
- A listing belongs to the party, not to whoever lists it. When the lead passes to a guildmate, the old leader's add-on hands the listing to the new leader's, who takes it over exactly as it was (its dungeon, note, shared setting, held slots and time), so the board shows one card throughout. If the new leader's add-on doesn't answer within 10 seconds, the old leader stays on as the listing's contact until the party's new leader lists it. Only the party's current leader lists it. Only someone the listing shows in the party can take it over; a guildmate in the party also checks the claim against the game's party. A claim that fails either check is ignored without a message (`/agf probe lfg` counts it).

### Playing parties

A party you lead with a guildmate in it shows on the guild's boards as **Playing** while it isn't open to the guild, so everyone can see what the guild is up to: where it is (the dungeon, else the zone), how many are in it, and its leader. Nobody can ask to join a Playing party. Open it to the guild and it's an open listing instead; **Stop looking** and it's Playing again. It goes when the party breaks up, or after 5 minutes without word from it.

**Show my party on the guild's board** (in the LFG gear menu) is **on by default**. Turn it off to keep your party to yourselves until you open it; it leaves guildmates' boards at once. Only the party's leader's add-on shares it, and older versions of the add-on don't show Playing parties.

### Someone leaves

When someone leaves your full party, your button glows orange and the drawer asks **Someone left — fill the empty slot?** with the open role. **Yes** posts the slot; **No** keeps the party listed as it was. Nothing is posted without an answer: the question waits, glowing orange, until someone answers, the party fills again, someone else leaves, or it disbands. With the button hidden, the leader gets a chat line pointing to `/agf lfg` instead, and nothing is posted.

The same goes when the leader leaves and the lead passes to a guildmate (the listing is handed over as described under [Listing your party](#listing-your-party)). The new leader takes the listing over as it was listed, never with more open slots, and is asked whether to fill the slot. A finished run whose players drift off isn't posted as looking again.

### Ask to join

**Ask to join** is for the character you're on. For a dungeon you pick the open role you'd fill; to bring an alt, whisper the leader. The button then shows **pending**, **accepted**, **declined** or **expired**. When the leader's add-on can't take requests (a leader outside the guild, or one who hid the button), you get **Whisper** instead.

The leader's drawer opens and the request slides out under it, such as **Hammer — Healer, 24**, with **Invite** (the game's party invite) and **Decline**. Requests stack, expire after 2 minutes, and are declined with "role filled" when their role fills, or all of them when the party fills. Requests to a leader in Do Not Disturb are declined automatically.

The request shows above the add-on's window and every other window, and a new one plays the ready-check sound (on the Master channel, so you hear it with game sounds turned down). If the party's lead just passed to someone else, the old leader's add-on answers **moved** and your request goes to the new leader on its own (the button keeps showing **pending**). A guildmate asking again replaces their request quietly. Turn the sound off with **Play a sound for Ask to join requests** in the LFG gear menu; it's on by default, for every character.

### Ask in guild

**Ask in guild** on your party's card opens guild chat with a ready-made line, for example **LF healer and 2 DPS for Stratholme (58–60), whisper me!**: the open roles for a dungeon, otherwise how many players you need. Change it as you like and press Enter, or Escape to send nothing. The add-on never posts it for you.

### I'm available

For when you'd happily run a dungeon but don't want to lead. **I'm available** in the drawer (beside **Start a group**) opens a form: tick the dungeons you want (those your characters fit), or **Anything I'm in the level range for**, add an optional note ("need the boots"), and tick **Willing to switch to an alt** if your alts may count too. Your availability always reaches your guild and [linked guilds](#linked-guilds); tick **Share with the Greater Fellowship** (unticked to start) for [partner guilds](#the-greater-fellowship) too.

While you're available, the drawer shows "You're available for … **Stop**". It's one availability per player, not per character, and it ends when you press **Stop**, join any party on any character, or log out. It gets the same "still looking?" check as a dungeon listing (**Still available** / **Stop**), with the LFG button flashing until you answer, and it never ends on its own.

When a new group is listed for a dungeon you're available for (or, for anything in range, one your characters fit), the LFG button pulses and one chat line prints, even with [nudges](#nudges) turned off. Each group tells you once.

### Up for and the demand summary

**Up for <dungeon> · N players** tops [Who might join](#who-might-join) and the board's **Find guildmates** while you're listed for a dungeon. It lists the players available for that dungeon, plus "anything" players with a character in range (an alt only when they're willing to switch). There's one card per **player**, never per character, and the count counts players. A card shows the player's best-fit role and level; click it to see each of their characters with class, level and role icons. A role your party has filled is dimmed; a character out of range or with no open role is grayed out. Click a character to [invite it](#invites-and-accept-on-an-alt).

The board's **Up for a dungeon** card, at the top of Relevant Parties, has one line per dungeon guildmates are available for: how many players and which roles they cover. When a tank, a healer and DPS are among them, the line reads **Enough people are up for <dungeon> — start it?**; click it to open the editor on that dungeon. It stays on the board and never pops up.

[Runners](#run-listings-wow-forever) with a seat left show grayed, last, on Up for cards for the dungeons their run covers ("Run-through, no XP"), and as "· 1 runner" on the demand line of a dungeon players are already up for. Hover either for "Available for a run-through — no XP for your party." Runners never count toward the players or roles, and leave once their run is full or off the board.

### Invites and Accept on an alt

Clicking a character on an Up for card sends that player an invite, not the game's: their drawer opens (with the request sound) on **Join <dungeon> as <character> (<role>)?** with **Accept**, **On an alt** and **Decline**. A player only hears it while they're available; in [Do Not Disturb](#do-not-disturb) it's declined without a word. Unanswered, it goes after 2 minutes.

- **Accept** tells the leader: their drawer shows the request as **Said yes**, and their own click on **Invite** sends the game's invite.
- **Decline** gives the leader a polite note: "<Name> can't make <dungeon> this time. Thanks for asking!"
- **On an alt** lists your alts in the dungeon's level range that play the invited role (it's grayed out when none do). Pick one, and the leader holds the slot for it while you log over.

A **held slot** shows the alt's name with **logging over** to everyone: on board cards ("Ember · logging over"), and as a faded role tile in the drawer. Every board and drawer counts it as filled. Five seconds after the alt logs in, the leader's drawer opens on **<Alt> is here — Invite?** with **Invite** (the game's invite, on their click) and **Reopen slot**. The slot stays held until the alt joins. If the alt doesn't log in within 5 minutes, the slot opens again and the leader gets a note. The leader can also right-click the faded tile to reopen it at once.

### Swap

In any party or raid, listed or not: when a member logs out and the same player logs in on another character, whoever leads the group now is asked **<Old> switched to <New>. Swap them in?** with **Swap** and **Not now** (for a member just grabbing something from the bank). **Swap** gives **Kick <Old>**, shown only while the old character is still in the group, and **Invite <New>**, each needing your own click because the game only allows party changes on a click. Invite lights up a couple of seconds after the kick, or at once when the old character is already gone.

### Run listings (WoW Forever)

On WoW Forever, the board's editor has a **Run** kind, for an over-leveled player offering to run guildmates through dungeons for gear. At the top level a run covers **All dungeons**. Below it, choose **Up to a level** (every dungeon up to a level, starting at your level − 11) or **Pick dungeons**. Each dungeon is labeled **No XP** (you're 10 or more levels above its highest level) or **Reduced XP** (10 or more above its lowest, but not its highest). A run's label always starts "Run (no XP):", so nobody mistakes it for a group that gives XP. Retail has no Run kind: its dungeons scale.

A run has you plus 4 passenger seats, with no roles. It's relevant to anyone below its highest dungeon, and passengers use **Ask to join** like any listing, optionally naming the run's dungeon they want. When your first passenger joins, the drawer asks **Choose a dungeon?**, showing each passenger's pick; choose one (the most-picked first), or keep it **Still open to any**. A chosen dungeon is what guildmates' boards show.

Entering one of the run's dungeons takes the run off the board, and entering one while it's still open to any counts as choosing it. A chat line says so; type `/agf lfg` and the board's editor opens with your last run filled in, ready to list the next.

### Do Not Disturb

Turn on **Do Not Disturb** when you don't want group glows, nudges or requests. It's in three places that always agree: the LFG Board's settings popup, **Do Not Disturb** in the settings, and `/agf dnd`. It applies to every character on your account. While it's on, the LFG button doesn't glow for new groups, [nudges](#nudges) wait, and [Ask to join](#ask-to-join) requests to you are declined automatically.

The button never glows while you're in a party, in combat or inside an instance either, with nothing to turn on.

### Role preferences

Each character has its own role preferences: the roles you're willing to play on it. They start as every role its class can fill. To turn one off (say, a paladin you never heal on), click your name at the bottom of the window's sidebar, and click the role on that character's card on the **Characters** tab. You can set the roles of every character on your WoW account that you've logged in on with the add-on, not only the one you're on. Only the roles that character's class can fill are offered, and a change is saved and shared at once. Everyone else's characters show their role preferences read-only.

Your role preferences reach the whole guild through [guild sync](#guild-sync), even while you're on another character or offline. Only the character itself or one of its [account mates](#account-mates) can set them, not officers or anyone else. Older versions of the add-on ignore roles set from an alt until they update.

### Group history

Your add-on remembers, on your computer only, each party you've been in with guildmates: any party, not just listed ones. It records when, which guild characters, and the dungeon when it knows it (the one your party is listed for on the [Guild LFG Board](#guild-lfg-board), or the instance you're in). Guildmates joining later count as the same party, and so does reloading while in it. Your own alts never count. The history is never sent to anyone.

A guildmate's player panel then shows **3 times** on its **Grouped** tile, counted across all their characters, the parties on its **Grouped** tab, and when you last grouped. Players you've never grouped with show **Never**. Guild Greet uses the same history to mark your [group friends](#group-friends) on their prompts. The history is never trimmed, however long it gets.

### Linked and partner guilds

**Linked guilds.** With 2+ [linked guilds](#linked-guilds), the board works across the whole Fellowship exactly as it does in one guild: listings, Playing parties, nudges, Ask to join and Who might join all reach every linked guild, over the [Fellowship channel](#data-across-guilds). A listing's contact (a leader outside the guild, or an old leader waiting for the new one) claims it over that channel too, and steps aside once the party's leader lists it, even from a linked guild. Each group shows its leader's guild tag, and a group heard over more than one channel shows once. A single, unlinked guild sees no change.

**Partner guilds.** Once your Fellowship has a connected partner (see [The Greater Fellowship](#the-greater-fellowship)):

- **Sharing.** **Start a group** and the board's editor get a **Share with partners** tick, with how many partner guilds would see it. It starts from **Share new groups with partners** in the LFG gear menu (on by default). Only open groups with room are shared: a full group drops off partners' boards and comes back when a slot opens. Playing parties are never shared.
- **The shared icon.** Your listed party shows a small icon of two rings beside the pencil: lit while it's shared, muted while it's Fellowship only. Hover it for the guilds that see it; click it to switch.
- **Partners' groups** sit under their own **Partners** heading, below your Fellowship's groups, on the board and in the drawer, each naming its guild. A heading only shows when it has groups. They count in the LFG button's number, but never nudge you, play a sound or glow the button. Ask to join works the same, and the leader's request toast names the asker's guild.
- **Hiding a guild.** Right-click a partner group for **Whisper** and **Hide groups from <Guild>**. Its groups leave your board and drawer at once. Hides are on your own account only, never shared, and listed on the Greater Fellowship page with **Show again**.
- **Logging in.** Partners' groups are only re-sent on the public channel every few minutes, so when you log in your add-on asks the guild for the ones guildmates hold. One guildmate's add-on, after a short random wait, whispers them to you; the others stay quiet. They show straight away, and drop off at the usual time.
- [Who might join](#who-might-join) never suggests partner players.

## Guild map

Guildmates running the add-on share where they are, so you can see where the guild is playing and find people to meet up with.

- **Zone map and minimap**: each guildmate in that zone is a dot in their class color at their exact position. Dots that would cover each other are moved apart by a dot's width. On the minimap you see the guildmates in your own zone.
- **Continent map**: each zone with guildmates has one marker, placed where they are in that zone. One guildmate shows as a dot in their class color; 2 or more show as a count. Point at a zone with a count to list its guildmates at the right of the map.
- **World map**: one marker per continent, over its land (Kalimdor and the Eastern Kingdoms have fixed spots). Point at a continent with a count to list its guildmates under its name.
- Hover a single guildmate's dot to see their name, alias or main (the same as their [chat tag](#chat-tags)) and level, as `Name (Main) (70)`. A count has no tooltip of its own: its area's list shows everyone there.
- Guildmates without the add-on, and those whose position hasn't arrived yet, still count on the continent and world maps at zone level, using the zone the guild roster shows. On their zone's own map each gets a dot at the zone's center, since the roster names only the zone; its tooltip ends with **(exact location unknown)**. They never get a dot on the minimap.
- Guildmates in your party or raid (any subgroup) get no dot on the zone map or minimap, since the game already marks them. They still count in the continent and world map markers and their hover lists. Their dot comes back as soon as they leave your group.
- While you're in a party or raid, guildmates outside it are slightly dimmed on every map and the minimap. A marker with nobody from your group is dimmed as a whole.
- Your own characters never show.

Every guildmate's dot updates about every 2 minutes, and promptly after a zone change. The add-on never whispers someone it knows has logged off, and hides the game's "No player named ..." line when it answers one of its own whispers (`/agf probe whispers` shows what was held back). Between updates, a dot shows where they were at their last one. (Faster updates for guildmates in your zone are turned off for now: they were whispered, and a whisper to someone who had just logged off showed the sender "No player named ... is currently playing.")

A dot disappears when the guildmate:

- enters a dungeon, raid, battleground or arena (they come back when they leave),
- turns sharing off,
- hasn't sent an update for 5 minutes, or
- logs off or leaves the guild (as soon as the game says so, or the guild roster shows it).

Nothing is sent during combat, a boss encounter or a keystone run. Location messages from outside the guild, or from add-on versions yours doesn't understand, are ignored.

Two settings, on the window's **Settings › Map** tab, apply to every character on this game install:

- **Share my location with the guild** (on by default). Turning it off removes your dot from everyone's maps at once, and nothing more is sent until you turn it back on.
- **Show guildmates on the map and minimap** (on by default). Turning it off clears every guildmate dot and marker from your maps.

## Your profile

Your profile is your own player on the Roster. Click your character's name at the bottom of the window's sidebar, or type `/agf profile`, to open the Roster on your player at the **Characters** tab. Your player is marked **You**. Until the add-on has scanned the roster and knows the character you're on, the name does nothing and says why.

### Alias, main and alts

Your player has the same edits as anyone's on the Roster:

- **Set alias...**, **Set Discord...** and **Declare as main** are in the **⋯** menu. **Declare as main** says your main is your main on purpose, even if you have no alts. It then shows as **declared main** on your card. The menu offers it until your main is declared.
- Right-click a character card for **Make this the main** or **Split off as own player**.
- **Add alt...** opens a picker popup listing the guild's characters that aren't part of a player yet. Pick one to link it as your alt.

These follow the Roster's usual rules. An officer's edits are official at once and reach the whole guild. A member's are [requests](#requests).

Below your characters, **Your other characters on this computer** lists the characters you've logged in on with this game install, in this guild, that aren't linked to your player yet. Each has **Add as alt**, which links it to your player, and **Dismiss**, which stops offering it on this computer for good. Nothing is ever linked by itself, so on a shared or family computer someone else's characters never end up as yours. Which of them are in this guild is shared as your [account mates](#account-mates), so your own links can be proven; characters in other guilds are never sent. **Waiting for an officer** lists your [requests](#requests) no officer's add-on has applied yet, each with **Undo**.

### About me

Your **Discord alias** (your nickname on the guild's Discord server, set with **Set Discord...** or the **Bio** tab's Discord **Edit**), and your **Location** and **Bio** (each with **Edit** on the **Bio** tab), belong to your player, not to one character. Whichever of your characters you're on, you see and edit the same values, and the newest edit wins. They're saved and sent to the guild at once, with no officer approving them. Only your own characters and officers can change them. Your **Discord ID** (your real Discord name) is set by an officer, or by the [Discord bridge](#discord-verification) once you talk in the guild's Discord with Battle.net linked; **Set Discord...** shows it read-only.

### Roles and Do Not Disturb

The card of each character on your account has a toggle for each role its class can fill (see [Role preferences](#role-preferences)). **Do Not Disturb** is in the LFG Board's settings popup and `/agf dnd` (see [Do Not Disturb](#do-not-disturb)).

## Linked guilds

Several guilds can link into one **Fellowship**, for example a home guild and an alt guild that holds the characters the home guild has no room for. Linked guilds are equal peers: the Roster shows them as one, while each keeps its own ranks, recruiting and Guild Log. Until a second guild links, nothing changes: a single guild sees no guild tags, no Guild picker and no Placement tab, and its add-ons never join a channel. Only **Settings → Fellowship** is there from the start, to set up a link.

### Linking

**Settings → Fellowship** lists the guilds in your Fellowship. Officers edit it; everyone else sees it read-only.

- Type a guild's exact in-game name and press **Add guild** to list it. Two guilds link only once an officer of each has listed the other, so no guild can pull itself into yours. Until they're linked there's no channel between them, so each guild's listing reaches the other through an account with a character in both guilds (an officer with an alt in the alt guild, say): log into a character in one guild, then one in the other, and the listings carry across. Once linked, the channel carries everything. Each guild shows **Linked**, **Waiting for them to list you**, or **They listed you**, with a **＋** to list them back in one click. Three or more guilds link through mutual pairs.
- Each guild has a short **tag** (its initials unless an officer edits it), shown on the Roster.
- One linked guild may be marked **home** (click its radio again to clear it). With a home guild set, **Main must be in the home guild** flags players whose main is in another guild (see [Placement](#placement)).
- The **trash** icon removes a guild from your list, after a confirm. That breaks the link between your two guilds for everyone in both. Unless another linked guild still links it in, its characters show as **Not in a linked guild** until both guilds list each other again. Nothing is deleted on either side, and linking again brings everything back with nothing doubled.

### Data across guilds

Once 2+ guilds are linked, every add-on joins a hidden, password-protected **Fellowship channel** that an officer's add-on makes at link time; it never shows in chat. Your add-on takes sync traffic from this channel only when the game says it came on the Fellowship's own channel, not on the Greater Fellowship's public channel or any other. A sender seen sending on another channel is ignored here for the rest of the session. When the game gives no channel facts, the add-on falls back to accepting it, and `/agf probe channel` says it can't tell channels apart. Over it:

- Each guild's add-ons report that guild's membership (who's in it, rank, level, class, last online, online, public note) and its rank names. The newest report of a character wins, and online changes show up within about half a minute, so the Roster's online glow works across guilds. After a roster change each add-on waits a random few seconds and sends only what no guildmate has reported yet, so one guildmate logging in sends about one update, however many have the add-on. Online status needs someone watching: while linked, each add-on says every 5 minutes that it's watching its guild's roster. When nobody in a guild has said so for 12 minutes (nobody there has the add-on online to report who logged off), that guild's members all show offline, with everything else kept. Your own other characters always show offline: only the one you're logged into can be online.
- A player is one player across the Fellowship: main and alt links, alias, Discord, roles, location and Bio. A guild-note marker like `>Ragnhild` finds a character in any linked guild, and an officer of any linked guild counts as an officer for these.
- Friends and greetings are shared: a Friend pinned or a greeting added on a character in one guild is there on your characters in the others.

Each guild keeps its own **Recruitment** (ad, settings, ad counts), **Guild Log**, **Welcome mail**, Guild Greet's **Slow mode**, **rank requirements**, promotion ticks and **placement rules**. **Guild Mail** goes to the guild you're logged into, picked by its ranks; with **Mains only**, a player whose main is in another linked guild gets their most recently online character in yours.

A guild that already had add-on data when it linked is merged in on the next login of an account holding both: the guild whose official roster was published first keeps its Fellowship-wide settings, players and characters are joined without doubles, and the other guild's own saved data is kept exactly as it was, as an archive. Nothing is pruned.

A guild that unlinks gets its own saved data back on its next login: its archive, or a fresh store, plus what it built while linked. That's its Recruitment, Guild Log, Welcome mail and other per-guild settings, the parties with its members, and the Friends pinned on its characters. The guilds it left stop showing its Friends but keep them, so linking again brings them back.

The channel's pacing is a best guess for now; `/agf probe channel` measures it.

### The Greater Fellowship

The **Greater Fellowship** is your Fellowship plus **partner guilds**: friendly guilds that aren't yours, with whom you share the [Guild LFG Board](#linked-and-partner-guilds). Partners see only the groups a leader chooses to share, never any roster or player data.

The **Greater Fellowship** page in the window's sidebar (after LFG) shows it. Everyone sees the partner guilds; only officers of any linked guild get the controls:

- **Join the Greater Fellowship** turns it on for the whole Fellowship. While it's on, every add-on joins one hidden public channel that never shows in chat. Until you have a partner, add-ons only listen there.
- **Add partner** lists a guild by its exact name. A partner is a whole Fellowship: adding any of its guilds covers all of them, and each partner row shows its other linked guilds. Two Fellowships connect once each has added the other; until then a partner shows **Waiting for them to add you**.
- **Requests:** "<Guild> added you as a partner", with **Accept** (connects both Fellowships at once) and **Ignore** (hides that request for every officer in your Fellowship). **Ignored requests** stays collapsed until clicked, each with **Accept** to undo the Ignore.
- **Remove partner** stops sharing with that guild; removal from either side disconnects both.
- **Hidden on your account** lists the partner guilds you hid, each with **Show again**.

Each Fellowship's presence (its guilds and partner list) goes out on the public channel from one officer's add-on at a time, every 10–15 minutes. Shared groups go out when they open, change or end, and again every 5 minutes; a partner group not heard for 12 minutes drops off. These numbers are a best guess for now; `/agf probe greater` measures what the channel takes.

Partner sharing is semi-public, like the game's Group Finder: the add-on enforces the mutual handshake, but it isn't encrypted.

### The Roster across guilds

The Roster lists every player in the Fellowship ("575 players in 2 guilds"). An online player's card carries a small **guild tag** beside the online dot: the guild they're playing in right now. Offline players have none. The **Guild** filter narrows the list to one guild, and **Former** finds players with no character left in any linked guild.

A player's **Characters** tab groups their characters by guild, each group headed with the guild and the player's highest rank there, and the panel's title lists those ranks ("Disciple in AG · Member in Hall"). A character that left a linked guild stays on its player, greyed under **Not in a linked guild** with the date it left, until it's seen in a linked guild again; an officer can **Remove from player** to clear one for good.

### Rank management per guild

With 2+ guilds linked, Rank management has a **Guild** picker at its top right. Due, All players, the grid and Requirements work on the picked guild's ranks and characters, judging each player on their highest character in that guild. Ranks are never matched between guilds. Ticks and snoozes for another guild are only made while logged in to a character in it.

The Requirements editor has one more automated check: **At least rank X in guild G**, where X comes from G's own rank list and G starts on the home guild. It's met by the player's highest-ranked character in G ("Disciple in Asgard's Guild").

### Placement

Officers keep each guild tidy on Rank management's **Placement** tab:

- **Rules** sets, per guild and rank: how many alts a player may have in that guild, how many days an alt may be offline, and how many days the main may be. An empty box is no limit. It also shows whether **Main must be in the home guild** is on, with a link to Settings.
- **Breaking a rule · N** lists the players breaking one, across all guilds by default, with the guild, their rank there, the rule in plain words ("3 alts in Asgard's Guild; Disciple allows 1") and the characters involved, plus **whisper** and **open player** icons.

On the Roster, officers see a red **ⓘ** after a flagged player's name, whose tooltip names the rule, and a line under the player panel's tabs: "3 alts in Asgard's Guild; Disciple allows 1. An officer picks which one moves." Flags are worked out whenever they're shown and never saved. The add-on never moves, invites or kicks anyone: an officer decides.

## Supported clients

| Client | Production manifest | Development manifest |
|---|---|---|
| WoW Forever | `AsgardsGuildFellowship_Camelot.toc` | `AsgardsGuildFellowshipDev_Camelot.toc` |
| WoW Retail | `AsgardsGuildFellowship_Mainline.toc` | `AsgardsGuildFellowshipDev_Mainline.toc` |

On any other client the add-on prints one message, keeps `help` working, and leaves saved data untouched.

The development build uses its own folder (`AsgardsGuildFellowshipDev`), commands, chat tag, and SavedVariables, so it never mixes with a production install.

## For maintainers

The rest of this page is for people working on the add-on. To work on it in game, see [Development install (Windows)](#development-install-windows). To build a package or publish a release to CurseForge, see [docs/packaging.md](https://github.com/FinalAsgard/asgards-guild-fellowship/blob/main/docs/packaging.md).

## Project layout

- `Core/` is game-independent Lua.
- `Adapters/` is the only code that touches WoW APIs.
- `AsgardsGuildFellowship.lua` builds the modules in order.

## Libraries

The add-on uses LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0, LibSharedMedia-3.0, AceSerializer-3.0, AceComm-3.0 (which brings ChatThrottleLib), and HereBeDragons-2.0 with HereBeDragons-Pins-2.0 (for the [guild map](#guild-map)). They are not committed. [`tools/libraries.txt`](tools/libraries.txt) pins each one to a tag, and both release packages (`.pkgmeta` externals) and development checkouts use those pins. To fetch them into the git-ignored `Libs/` folder, run this in PowerShell (Windows PowerShell or `pwsh`):

```powershell
./tools/Fetch-Libraries.ps1
```

Run it again any time; it only downloads a library whose pin changed. To change a pin, edit `tools/libraries.txt` and `.pkgmeta` together. CI runs `lua5.1 tools/check-libraries.lua`, which fails when they differ.

If a library is missing in game, the add-on prints one message naming it, and `help` lists which libraries are present. WoW Forever also shows its own "Error loading …" message for the first library file the manifest lists but can't find. That message comes from the game client, before any add-on code runs, and the add-on can't suppress it. Retail skips missing files silently. Release packages and the dev installer always include the libraries, so you only see this if `Libs/` is missing or incomplete.

## Development install (Windows)

The development add-on is a directory junction, `Interface\AddOns\AsgardsGuildFellowshipDev`, that points straight at your git checkout. From PowerShell in the checkout:

```powershell
./tools/Install-Dev.ps1                 # WoW Forever (default)
./tools/Install-Dev.ps1 -Client Retail  # WoW Retail
```

The installer fetches the libraries first, so you don't need to run `tools/Fetch-Libraries.ps1` yourself. If the fetch fails, nothing is linked. After a new install, restart WoW so it finds **Asgard's Guild Fellowship (Dev)**.

| `-Client` | Default client directory |
|---|---|
| `Forever` (default) | `C:\Program Files (x86)\World of Warcraft\_forever_` |
| `Retail` | `C:\Program Files (x86)\World of Warcraft\_retail_` |

If WoW is installed somewhere else, pass the `World of Warcraft` folder with `-WowInstallRoot`; `-Client` still picks the client directory inside it. For an unusual layout, pass the exact client directory with `-WowRoot`, which overrides the derived one:

```powershell
./tools/Install-Dev.ps1 -Client Retail -WowInstallRoot "D:\World of Warcraft"
./tools/Install-Dev.ps1 -Client Forever -WowRoot "D:\Games\WoW Forever"
```

To develop against both clients, run the installer once per client. Both junctions point at the same checkout.

The installer is safe to run again. If the junction already points at this checkout, it reports "already linked" and changes nothing. It refuses, without changing anything, if `AsgardsGuildFellowshipDev` is a real folder or a junction pointing somewhere else. It never edits repository files or changes permissions.

### Updating

There is no copy step. Pull, then reload:

```powershell
git pull --ff-only
./tools/Fetch-Libraries.ps1   # only downloads libraries whose pins changed
```

Use `/reload` in game for Lua changes, and restart WoW after manifest changes.

### Keeping production and development apart

The production add-on lives in `AsgardsGuildFellowship` (managed by CurseForge) and the development add-on in `AsgardsGuildFellowshipDev`. They never overwrite each other. Each build has its own commands (`/agf` and `/agfdev`) and its own SavedVariables (`AsgardsGuildFellowshipDB` and `AsgardsGuildFellowshipDevDB`), so their data never mixes. Enable only one of them at a time.

The development build also has testing commands the production build leaves out:

- `/agfdev greettest` shows a greet prompt right away in each look: never grouped with, Grouped, Frequent and Top 5, so you can see them without waiting for a friend to log in. Each tier shows a guildmate really in it when your party history has one, and otherwise another guildmate drawn in that tier's look (chat marks them "stand-in"). **Greet** on a test prompt posts nothing to guild chat and just closes it. `/agfdev greettest hold` shows the Frequent and Top 5 prompts held as in Slow mode, counting down 30 seconds.
- `/agfdev lfgtest` fills your Guild LFG Board with stand-in listings for every look: relevant ones (one with a note, and a raid), one only an alt of yours fits (when you have an alt far enough from your level), one nothing of yours fits, and a full one. It also glows the LFG button orange with a stand-in **Someone left — fill the empty slot?**, slides out a stand-in Ask to join request, and adds stand-in guildmates (one an alt) to **Find guildmates**. For this PRD's looks it also adds stand-in available guildmates (Up for cards and the demand summary, with stand-in runners), a group with a slot held for someone logging over, then one after another a stand-in **Swap** prompt, a stand-in leader's invite (its **On an alt** lists your real alts that fit), a stand-in alt's **is here — Invite?**, and on WoW Forever a stand-in run and its **Choose a dungeon?**; while you're available, the "still available?" check shows at once. Nothing about the stand-ins is ever sent: asking to join one, **Invite**, **Decline**, **Yes** and **No** only print a line in chat. The stand-in listings leave the board after 5 minutes.
- `/agfdev adstest` fills the Recruitment page's **Advertised Zones** tab with stand-in ads (Trade and three zones' General, posted by up to three guildmates, one by someone not known, some **Due** and some not) and a stand-in zone turned off with **Off here**, so you can check the tab while your guild isn't advertising. They show on your screen alone until you reload; nothing is saved or sent, and **Turn back on** just drops the stand-in zone.
- To test with your production party history, quit WoW, copy `AsgardsGuildFellowship.lua` in `WTF/Account/<ACCOUNT>/SavedVariables/` to `AsgardsGuildFellowshipDev.lua`, and change its first line to `AsgardsGuildFellowshipDevDB = {`.

## Running the tests

The tests need only Lua 5.1:

```sh
lua5.1 tests/run.lua
```

CI runs the same suite, a syntax check of every add-on Lua file, and the library pin check in the `Lua 5.1` job. The tests stand in for the libraries, so they don't need `Libs/`.

The release tools have their own shell tests in `tests/tools/` (run any of them directly, for example `tests/tools/set-interface.test.sh`). CI runs them in the **Release package** job; see [docs/packaging.md](https://github.com/FinalAsgard/asgards-guild-fellowship/blob/main/docs/packaging.md).
