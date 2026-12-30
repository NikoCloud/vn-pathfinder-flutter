<div align="center">

# VN Pathfinder

**Your visual novel library, organised.** Every version of every game in one place, details from every forum, update alerts, downloads straight into your library, and your games on your phone.

[![Download](https://img.shields.io/github/v/release/NikoCloud/vn-pathfinder-flutter?label=Download&style=for-the-badge&color=4ac99b)](https://github.com/NikoCloud/vn-pathfinder-flutter/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/NikoCloud/vn-pathfinder-flutter/total?style=for-the-badge&color=f2b84b)](https://github.com/NikoCloud/vn-pathfinder-flutter/releases)
[![Platform: Windows](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078d4?style=for-the-badge&logo=windows&logoColor=white)](https://github.com/NikoCloud/vn-pathfinder-flutter/releases/latest)
[![Discord](https://img.shields.io/badge/Discord-Join-5865f2?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/sJXSV6Y27m)
<br>
[![Built with Flutter](https://img.shields.io/badge/Built%20with-Flutter-02569b?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-6e7681?style=for-the-badge)](LICENSE)
[![No telemetry](https://img.shields.io/badge/Telemetry-None-2ea043?style=for-the-badge)](#privacy)

<img src="docs/screenshots/feed.png" alt="The Feed: new releases and updates, with a Spotlight for a new version of a game you have" width="900">

</div>

> **Release status:** VN Pathfinder 2.0 is in beta. Download it from [Releases](https://github.com/NikoCloud/vn-pathfinder-flutter/releases). Expect rough edges, and please [report them](https://github.com/NikoCloud/vn-pathfinder-flutter/issues) or tell us on [Discord](https://discord.gg/sJXSV6Y27m).

## Why VN Pathfinder

- **Every source, one library.** Details and covers from F95Zone, LewdCorner, Azkosel's Corner, VNDB and itch.io, and a Feed of new releases from all three forums. **Local** reads a Ren'Py game's own files for its name, version and cover, with nothing going online.
- **See where every detail came from.** Your edits, online data and what the game's files say are kept apart, and the **View** chooses which show and which wins. A new fetch never undoes your edits.
- **Know a version before you play it.** For Ren'Py games: what's in each version (renders, animations, words), what changed between two versions scene by scene, and how much you've read.
- **From a link to a game you can play.** Download inside the app, past file hosts' ads, or paste any link. Archives unpack into one tidy folder, passwords and archives inside archives included. Mods switch on and off per version, and old versions can be kept.
- **Your games on your phone.** Remote play puts your library on a paired phone: pick a game, tap Play, and it streams from the PC to the phone's browser, at home or anywhere over Tailscale, with no server in between and your saves staying on the PC.
- **Offline and private by default.** Lockdown Mode is on until you turn it off. No accounts, no telemetry, and the code is open.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/library.png" alt="Library with art cards, statuses and quick views"><br><sub><b>Library.</b> Every game with its art, status and version, and quick views along the top.</sub></td>
    <td width="50%"><img src="docs/screenshots/game.png" alt="Game page with the version path and what's new"><br><sub><b>Game page.</b> The version path shows where you are and what's new since.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/home.png" alt="Home with Continue playing and recent games"><br><sub><b>Home.</b> Continue playing from your last save, and pick up your other recent games.</sub></td>
    <td width="50%"><img src="docs/screenshots/light-library.png" alt="Library in the light Paperback theme"><br><sub><b>Paperback.</b> The light theme, for daytime.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/what-changed-pictures.png" alt="What changed between two versions: pictures removed, redrawn and added"><br><sub><b>What changed: pictures.</b> Which pictures an update removed, redrew or added.</sub></td>
    <td width="50%"><img src="docs/screenshots/what-changed-dialogue.png" alt="What changed between two versions: rewritten and removed lines, scene by scene"><br><sub><b>What changed: dialogue.</b> Rewritten and removed lines, scene by scene.</sub></td>
  </tr>
  <tr>
    <td colspan="2"><img src="docs/screenshots/progress.png" alt="Progress on a game page: latest save, furthest save and percent read"><br><sub><b>Progress.</b> Where your latest and furthest saves are, and how much of the script you've read.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/phone-remote-play.png" alt="Remote play: a game on a phone with buttons at the sides"><br><sub><b>Remote play.</b> Play the game running on your PC from your phone.</sub></td>
    <td width="50%"><img src="docs/screenshots/download-dock.png" alt="Download dock: one game unpacking, one downloading, one ready"><br><sub><b>Downloads.</b> Games download and unpack into your library.</sub></td>
  </tr>
</table>

<sub>The games in these screenshots are made up, with placeholder art.</sub>

## Features

Open a section for the details.

<details>
<summary><b>Library</b>: folders on any drive, every version under one game, views, filters, keyboard, themes</summary>

- Finds games in your library folders and in folders inside them (Search subfolders, on by default per folder), and recognises their engine: Ren'Py, Unity, Unreal, RPG Maker, Godot, Wolf RPG, Kirikiri, HTML and Flash. Add as many folders as you like, on any drive, in **Settings → General**. Versions of one game in different folders show as one game. For now only Ren'Py games are officially supported. Support for other engines is planned and on its way; until then their games are often found and can be played, and some features may work for them, but use them at your own risk
- Each folder shows how much room its drive has left. Downloads go to the first folder, and you drag the folders to choose which one that is
- A folder on a drive that isn't plugged in is skipped, and its games come back when it is. Nothing you've saved about them is lost
- Groups every installed version of a game under one entry
- Merge two entries that are really one game: right-click a game and choose **Merge into Another Game**. Likely matches are listed first, and your files aren't moved. When Pathfinder spots a likely duplicate, the game's page offers the merge
- Wide cover cards in a framed wall, or a list beside the game's page. One slider in the top bar sets the card size, and dragging it to the left end switches to the list
- Hovering a card lifts it and shows its tags, Play or Update, and more actions
- Quick views for Playing, New version, Updated, Unplayed, On Hold, Completed and Favorites, plus views you save yourself. Add games to a view from a game's menu, or many at once by right-clicking the view
- Search by title or creator
- Filter by tags, engine, status, rating, recent release, available updates or Unfetched, and show hidden games
- Select several games to fetch metadata, set a status or hide them
- Drag the divider beside the game list to resize it. Double-click it to reset
- **Ctrl+K** finds any game, in your library or on the Feed
- Sort by title, developer, rating, recently played, play time or date added
- Tracks playtime, play count and last played
- The **Stats** tab shows your totals, play time by week, most-played games and top developers. The weekly chart starts from the sessions you play from this version on
- Add your own notes, cover art and tags, with built-in presets and your own
- Reorder, add and remove gallery images in **Properties → Art**
- Set launch options for each game
- Works from the keyboard: Tab and the arrow keys move between cards and controls, Enter chooses, the Menu key or Shift+F10 opens a right-click menu, Esc goes back. Shortcuts for the game list, playing a game and browsing images. Press **F1** for the shortcuts and in-app help
- Minimize to the system tray (**Settings → General**)
- Midnight (dark), Paperback (light) and System themes, with your choice of accent color and text size
- **Discreet** blurs all art, including save previews. Press **Ctrl+Shift+D** or use the eye in the title bar
- Automatic backups of your user data
- The same version of a game in two folders gets a banner. **Review** shows what a merge would do: the copy in your highest library folder stays, saves move into it (the newer one wins), and the other copy goes to the Recycle Bin or is deleted. Copies on removable drives or network shares are only deleted, since their trash stays hidden on the drive

</details>

<details>
<summary><b>Home</b>: where you left off, and new games ordered by your taste</summary>

- Picks up where you left off: your last game, its last save, and your other recent games
- New versions for your games, new releases on the Feed, and what's ready to play
- New releases and games ready to play are ordered by how well their tags match your library, and each card says why it was picked. Star the tags you like best; **Stats → Tag scores** shows every tag's score

</details>

<details>
<summary><b>Game page</b>: version path, progress, your screenshots, what's in it and what changed</summary>

Every game has one page, whether you own it or found it on the Feed.

- Art, developer, and Play, Update or Download
- A version path from what you have to the latest, with what changed in each version when the thread lists it
- Screenshots, tags and notes
- Your status, play time and sessions, plus patches and properties
- **Your progress** in Ren'Py games: where your latest save is and its scene, your furthest save, and how much of the newest version you've read, from Ren'Py's own record of seen lines
- **Your screenshots** (S in Ren'Py games), newest first, to copy, export or use as the game's card image. **Stats → Screenshots** has every game's
- A game that ships each chapter as its own game can be split into one game per chapter, and joined back
- **What's in it** for Ren'Py games: renders, animations, words, audio and size per version, counted from the game's own files when you open its page. With two or more versions counted, a chart of how the game grew and what each update added or removed
- **What changed** between two recorded versions: pictures removed, changed or added, and lines removed or rewritten, scene by scene, plus everything earlier versions had that the newest doesn't, with the last version that still had it. Before an update removes the old version, it's recorded and thumbnails of what the new one dropped are kept

</details>

<details>
<summary><b>Game status</b>: set for you from your saves and play history</summary>

Every game gets a status automatically, based on its save files and play history:

| Status | Meaning |
|--------|---------|
| **Unplayed** | No saves or tracked playtime |
| **Playing** | You've played it |
| **Updated** | A newer version is installed than the one you played |
| **Skimmed** | Only autosaves, with no manual saves or quicksaves |

Set a status yourself under **Your copy** on a game's page, or from the right-click menu. You can also pick **On Hold**, **Completed** or **Abandoned**. Choosing **Auto** hands the game back to detection.

</details>

<details>
<summary><b>Update alerts</b>: new versions from three forums, matched to your games</summary>

- A badge marks games with a newer version on F95Zone, LewdCorner or Azkosel's Corner, one per game: the newest version, pointing to the site that posted it first, with the others still on offer when you download
- The Library tab counts games with an update, the same list as its **Updates** view. The Feed tab counts releases for your games since you last pressed **Mark all seen**
- Update takes you straight to the download
- A filter shows only games with an update
- An Update button in the title bar tells you when a new version of VN Pathfinder is out, and installs it (see [Updating](#updating))

Updates come from the Feed, which reads all three sites, and from F95Zone's version checker once a day. The Feed keeps a plain-text history of every release it sees and which sites posted it, from the day you install the app, so an update is still known after it drops off the Feed's ten days. Games are matched by the forum thread links Fetch Metadata saved. Only games that have been fetched (Local counts) are checked with F95Zone; one without an F95Zone link is looked up there once by its fetched title, and that match only counts when the thread's creator is the game's developer. A newer version matched by title alone is a **Possible update** and isn't counted: the game's page asks whether that thread is your game, and follows it if you say yes.

</details>

<details>
<summary><b>Metadata</b>: five sources plus the game's own files, kept in layers</summary>

- Fetch details and images from **VNDB**, **F95Zone**, **LewdCorner**, **itch.io** and **Azkosel's Corner**. Tags combine across sources without duplicates, and creator links are picked one by one, starting from the developer's own; a source that picked a different game adds nothing unless you tick it
- A game's page shows the developer's support links (Patreon, SubscribeStar, Ko-fi, Discord and more) and their other games, which open in the app
- **Local**, Fetch Metadata's first tab, reads a Ren'Py game's own files on your PC: its name, version and main-menu art as a cover. Nothing goes online, so it works in Lockdown. You see what it found and tick what to use. A folder named without a version takes the one it read
- **Fill in from game files** in the Library's **⋯** menu runs Local over the whole library in the background, and **Fill in from files** in the selection bar runs it on the games you picked. What it reads goes in the Game files layer, so it never overwrites your own edits or online details, and every change can be undone
- **Layers and the View.** What you set by hand, what an online fetch found and what Local read from the game's files are kept apart in the game's `.vnpf` folder, and each only changes its own. The **View** in the Library's **⋯** menu turns each on or off and drags them into the order that wins, so you can see where every detail came from; **Back to normal** resets it. Launch options and site links stay whatever is off
- Take each field from a different source in one step
- Click any image to make it the cover, or remove the ones you don't want
- Saves ratings from F95Zone and VNDB. F95Zone ratings refresh in the background, a few games at a time
- Failed searches are retried once on their own
- Log in to the forums through the built-in browser, including sites behind Cloudflare
- The **Unfetched** filter shows games with no saved metadata yet

</details>

<details>
<summary><b>Archives and mods</b>: extract, clean up, add links, mods per version</summary>

- Browse the ZIP, RAR, RPA and RPY files in your library folders
- Downloads from the Feed and files that match a game you have show as cards with their art. Anything else is a plain row
- Extract ZIP, RAR and 7z archives from inside the app, with real speed and time left, and cancel at any point. Files are written as they unpack, so a large game doesn't have to fit in memory
- **Add link**: paste a download link, a file host page or a game's page; the app reads what it can about the game, you tick what to keep, and the download goes to your library like any other
- If an extraction fails, Archive tells you why
- Run several extractions at once (**Settings → Archives**)
- Extracted games are named from the best of the archive's name and the folder inside it
- An extraction always ends as one game folder: extra folder levels are lifted out, readmes stay with the game, junk files are dropped, and an archive inside an archive is extracted too
- **Clean Up** lists the archives whose version is already in your library, with the space they'd free, so you can delete the ones you pick
- Delete a game's archives from its right-click menu
- Archive only ever deletes archive files, never a folder, so an installed game is never removed from here
- **Clear from Archive** (right-click) takes an archive off the screen and leaves the file where it is. **Hidden** in the header lists them so you can show them again
- The size slider turns the cards into a list of every archive, with each one's game beside it
- **Assign** makes a file a patch for a game, with a search box and a guess at the game. It can also give a file saved game data, for example after you rename a download
- **Keep the original** in Assign copies the file instead of moving it, so one mod can go to several games
- Mods with their own folders and images stay whole
- Turn mods on and off without deleting them, separately for each game version
- If a mod's name is already taken, you choose the new name
- Find leftover files and folders with the **Orphans** button
- **Downloads** at the top of Archive lists this session's downloads, finished and failed included, until you clear them

</details>

<details>
<summary><b>Feed</b>: new releases from three forums in one timeline</summary>

- New releases and updates from **F95Zone**, **LewdCorner** and **Azkosel's Corner**, in time order, with the same card for every site
- A release is a new version of a game, not a new date. Replies and small edits don't send an old release back to the top
- One card per game: the newest version, from the site that posted it first, with every other site that has it
- A Spotlight leads with new versions of your games, then new games
- Shelves for new games, updates, complete games, your games and the games you're watching
- Every card shows how long ago the release went out, with the exact date and time on hover
- Search, and filter by site or by tags. Every tag on the Feed is listed with how many releases have it, spellings merged across sites, and you can add your own to keep watching for one. Include tags with **AND** or **OR**, or exclude them; including one hides games without tags
- Search covers the Feed, your library and the older releases the app has kept. **Search online sources**, above the results, then asks the sites themselves (the ones ticked in the filters), so it finds games the app never saw. Nothing is asked until you press it. What it finds is kept: recent releases join the Feed, and all of them go into the release history
- Watch a game to follow it before you install it, or mute it
- LewdCorner gives the most detail when you're logged in, and labels its Plus games, which need a forum role. Logged out, you get its public Games and AI Games feeds
- One card per game, showing its newest version. When several sites have that version, the first to post it gets the card and the others are named on it
- Refreshes every 6 hours, or every 12 or 24, or only when you ask
- **Earlier releases**, below the ten days of cards, lists older ones by month, one line each and without art. **Earlier**, beside the shelves, jumps there. It follows the sites you filter by and the shelf you're on. Tags aren't kept for older releases, so it's hidden while a tag filter is on
- After time away it reads each site back to where it left off, up to 10 days, a page at a time with a pause between pages. New cards appear as each page lands
- Azkosel's Corner has no release list, so its cards appear a few at a time while the app opens each new version's thread for its real date. The first refresh takes a few minutes
- Tells you when a site's full list didn't answer, when a site stopped answering partway back, or when a site couldn't be reached, keeps what it already had, and picks up on the next refresh
- Images are kept on your PC, so under Lockdown you still see what was already fetched

</details>

<details>
<summary><b>Getting games</b>: from a thread or any link to a game ready to play</summary>

- Download or Update from a card or a game's page
- Pick the site, platform and file host, and the site's own page opens in the app, exactly as it is on the site, with any check, wait or ad. You finish it there. Ads that open a new tab, or try to send the page to another site, open out of sight instead, so the host's page and its countdown stay put; a note says where the page tried to go, and you can still go there if you meant to. A download that starts from one of those hidden pages is caught like any other
- Mega downloads are caught too: pick your library folder when Mega asks where to save, and the file shows in the dock and unpacks like any other. You can close Mega's page while it downloads, but keep the app open
- The file lands in your first library folder, then Pathfinder extracts it, adds it to your library and shows it as ready to play. ZIP, RAR and 7z archives are extracted for you; anything else stays in the folder for you to handle
- The game arrives already fetched: its cover, screenshots, description, tags and thread link come with it, and update alerts work from the start
- For an update, keep the old version, remove it, or remove it and keep its download. Saves only the old version has move to the new one first. A kept download waits in a hidden folder, and the game page's **Kept downloads** restores it
- **Download a Version…** in a game page's ⋯ menu gets any version of a game you have, even when no update is detected
- If a connection drops, the download retries by itself and shows which try it's on. It picks up where it stopped if the host allows that, and otherwise starts again. If it gives up, it tells you why

</details>

<details>
<summary><b>Remote play</b>: your games on your phone</summary>

- Play VN Pathfinder and your games on your phone while they run on your PC. The phone opens a page in its browser; nothing to install, and your games and saves stay on the PC
- Turn it on in **Settings → Network**, then open **Settings → Remote play** for the link and **Pair a phone** (scan the QR code, or type the 6-digit code). Each phone pairs once
- The phone opens to your library: what you were playing, updates, recent games and favourites, a Library tab with search, filters and sorting, and a Feed tab that mirrors the Feed on the PC, with the same search, filters, online search and Refresh. Swipe a game's card up for its full page: about the game, screenshots, what's new, tags and links. **Download** or **Update** opens the file host's page on the PC and shows it on the phone, so you can get through it there; the game lands in the PC's library. **Play** starts the game on the PC and streams it; **Library** goes back. A controller paired with the phone works in the library too
- While playing: tap to click, long-press to right-click, drag up or down to scroll. **Trackpad** in the drawer adds a small pad for precise clicks, and pinching zooms into the game
- The menu tucks into a small handle over a game or a download page. Tap it or pull it down to bring the menu back, or hold it to move it to the top left, centre or right
- Works on your home network, and anywhere with [Tailscale](https://tailscale.com) installed on the PC and the phone. With **I use Tailscale** ticked and Tailscale connected, it answers only over Tailscale. If HTTPS certificates are switched on for your tailnet, the link is `https://`, and the phone can keep its screen on, use a controller, and install the page as an app
- Without Tailscale, **open it through my router** (experimental) asks your router (UPnP) to forward remote play to this PC, so it works away from home too, and the pairing QR code can carry the away link. Forwards last an hour, are renewed while remote play is on and are removed when it's off. Routers with UPnP off, and connections your provider shares, can't do this; the panel says so. Over the internet the page itself travels unencrypted, so on a network you don't trust someone could tamper with it: use Tailscale when you can. Otherwise nothing is reachable from outside your network or tailnet
- Only paired phones get in. Games you start and the download pages you open from the phone are streamed, and with **Let phones show this app's window** ticked, VN Pathfinder's own window too, which a paired phone uses as you would at the PC, so pair only your own devices. Windows asks once whether remote play may use the network: allow it on private networks
- On Windows 10 the phone hears all of the PC's sound, not only the game's

</details>

## Requirements

- Windows 10 or 11, 64-bit (developed and tested on Windows 11)
- [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/) for forum logins and fetching (included with Windows 11)
- [7-Zip](https://www.7-zip.org/) to extract RAR and 7z archives, and ZIPs with a password

## Install

1. From the [latest release](https://github.com/NikoCloud/vn-pathfinder-flutter/releases), download `VN-Pathfinder-<version>-windows-setup.exe`. There's also a portable ZIP that runs from any folder without installing.
2. Run the installer. Releases aren't code-signed, so Windows may show **Windows protected your PC**. Click **More info**, then **Run anyway**. Your browser may also warn about the download. Each release lists the SHA-256 checksum of its files if you want to check your copy.
3. It installs for your Windows account only and doesn't need admin rights, unless you choose to install for everyone.

### Updating

When a new version is out, an **Update** button appears in the title bar. It shows what changed in every version since yours, and **Update now** downloads the installer, checks it against the checksum GitHub publishes, installs it and reopens the app. Your library, settings and games aren't touched. **Settings → About** has **Check for updates** to look on demand.

After an update, a **What's new** screen shows the version's main features once, with **Take the tour** to see them in place. On a first run it comes after the tour. **Settings → About** opens it again and has the full changelog for every version, readable offline.

If the app ever closes unexpectedly, the next start offers a short report to view or copy. Nothing is sent anywhere, and your folders and Windows user name are left out. **Settings → About → Open logs folder** shows the app's log and past reports.

The portable version can't update itself: its Update button shows what's new and links to the release page for the new ZIP.

## Getting started

1. The first time you open the app, a tour shows you around with made-up games. Choose your library folder on its first card and the app reads it while you take the tour; your games are there when it ends. Take the tour again from **Help** (F1). More folders go in **Settings → General**.
2. Lockdown Mode is on by default, so the app stays offline: no Feed, no update alerts, and Fetch Metadata only reads the game files. To use online features, turn it off in **Settings → Network** or with **Go online** on Home.
3. In **Settings → Network**, log in to the forums you use.
4. Select a game and choose **Fetch Metadata**.

Update alerts and ratings start on their own once Lockdown Mode is off.

## Privacy

- **Offline by default.** Nothing goes online until you turn off Lockdown Mode.
- **No accounts, telemetry or analytics.**
- **Your data stays on your PC.** App data is in `%APPDATA%\VN Pathfinder\`, including the version records and thumbnails behind What changed, and each game's metadata and images are in a `.vnpf` folder inside the game. All fonts ship with the app, so nothing is fetched just to draw text.
- **The app only contacts the services you use.** Fetch Metadata, the Feed and game pages contact the sites you've chosen. Update checks send F95Zone the forum thread IDs of your fetched games once a day, 50 to a request, plus a one-time title search for each fetched game without a saved link. Ratings come from the Feed and Fetch Metadata, with no searches of their own. To stop that, turn off Game Update Checks. Update Checks asks GitHub for the list of VN Pathfinder releases when the app starts. To stop that, turn off Update Checks. Updates are only downloaded when you choose Update now.
- **Stored without encryption.** Forum sessions are kept on your PC as plain files.
- **Remote play stays between your devices.** The stream goes straight from the PC to your paired phone over your home network, Tailscale or your router's forwarded port, never through a server of ours. Paired phones' keys are kept in `remote_play.json` in the app's data folder.

## Known issues

- LewdCorner Plus and AI+ games need a forum role. Without it, LewdCorner hides their images, and Fetch Metadata tells you so.
- LewdCorner no longer serves the full-size files of many older attachments. When that happens, Pathfinder uses another source for the same game if it can confirm a match, and otherwise saves small thumbnails and tells you.
- LewdCorner and Azkosel's Corner updates only show up through the Feed, so one released before you installed this version isn't known until the game's next release.
- With a library on a network share, a server that saves new files without permission to run them stops games from launching, and Windows says access is denied. The fix is on the server: let new files be executable.
- What changed can only compare versions recorded while they were installed, so versions removed before this release can't be compared.
- With the MEGA desktop app installed, MEGA links download through that app, so Pathfinder can't follow them. Save the file to your library folder and it shows up in Archive, with its art if you already have the game. A game you don't have yet arrives as a plain row, without its cover or screenshots.
- On LewdCorner and Azkosel's Corner, a fix released under the same version number doesn't come back up the Feed.
- The first time the Feed sees a LewdCorner thread it has no history for it, so a small edit can pass as that release's date once.
- Logged out of F95Zone or LewdCorner, the public feeds only know a thread's latest reply, so an old thread can show as recent the first time it's seen.
- Games that have a `.vnpf` folder from Game Properties or Add Game don't count as Unfetched, even if nothing was fetched.
- Changing the View rebuilds what every game shows, which takes about half a minute on a library of a few hundred games. The library stays usable meanwhile. ([#76](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/76))
- Windows only for now. macOS and Linux versions are planned.
- Windows 11's Snap Layouts menu doesn't appear when you hover the maximize button. Dragging a window to a screen edge and Win+Z still work.

## Roadmap

Planned, in no fixed order:

- Tags from every source: the Feed's per-site tag lines merged into a game's tags, not only fetched ones
- Discord channels in the Feed
- A backup metadata service for when sources are down
- A staging folder on a fast drive, so you can play a game right away while it moves to storage in the background
- macOS and Linux versions, planned for the first release candidate
- Mod manager integration and community mod sharing
- Translations
- iOS and Android, after 2.0
- Code signing for releases (weighing the options)
- Forum sessions stored encrypted
- A watched downloads folder for new versions
- A warning when old saves may not carry forward
- Exclude tags from Library, Feed and Home
- Import from F95Checker, XLibrary and wLib

The full list is in the [feature backlog](docs/dev/BACKLOG.md).

## Build from source

You'll need:

- [Flutter](https://flutter.dev/docs/get-started/install) 3.41.6
- Visual Studio 2022 with the **Desktop development with C++** workload
- Windows Developer Mode turned on
- [Rust](https://rustup.rs) (stable, MSVC), for remote play's host in `native/remote_play`

```bash
git clone https://github.com/NikoCloud/vn-pathfinder-flutter.git
cd vn-pathfinder-flutter
flutter pub get
flutter build windows --release
```

The app is built to `build\windows\x64\runner\Release\vn_pathfinder.exe`.

To package it, run `powershell -File tool\package_windows.ps1`. That builds the app and remote play's host and puts a portable ZIP in `dist\`, plus an installer if [Inno Setup 6](https://jrsoftware.org/isinfo.php) is installed.

Run the tests with `flutter test`. Developer notes are in [docs/dev](docs/dev).

## Feedback

Found a bug or have an idea? [Open an issue](https://github.com/NikoCloud/vn-pathfinder-flutter/issues), or talk about it on [Discord](https://discord.gg/sJXSV6Y27m). **Settings → About** links to both.

## License

Apache License 2.0. See [LICENSE](LICENSE).
