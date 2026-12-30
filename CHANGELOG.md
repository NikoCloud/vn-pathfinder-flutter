# Changelog

What's in each version of VN Pathfinder 2.0, newest first.

Downloads are on the [Releases](https://github.com/NikoCloud/vn-pathfinder-flutter/releases) page. `0.9.0` is a source snapshot with no download.

## 2.0.0-beta.4.2.1 - 2026-12-30

### Added

- **Discord and problem reports in About.** **Settings → About** has **Join the Discord** for questions, ideas and feedback, and **Report a problem**, which opens the issues page on GitHub. Both open in your browser, and only when you click them.

### Changed

- **"Is this your game?" for possible updates.** A creator can close a game's thread and open a new one, and the app can't tell whether that's still your game. Its page now asks, at the top: **Yes, follow this thread** makes it an update like any other, **Not my game** stops asking about that thread, and **Look at the thread** opens it. It works the same for F95Zone, LewdCorner and Azkosel's Corner, and on your phone. Before, this was one line further down the page with nothing to click.
- **Watched games count for less in tag scores.** With only a few games watched, their tags could outscore the tags of games you have. A watched game now counts half as much as one in your library, and once you have it, it counts as a library game only. **Stats → Tag scores** shows the new numbers. ([#84](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/84))
- **A new built-in browser engine.** Sign-ins, the Feed's refresh and download pages now use the same browser code that the Linux and Mac versions will. On Windows it's still Microsoft Edge WebView2, and your sign-ins carry over.
- **Ads go when your download starts.** Every hidden ad tab closes as soon as the file starts, except one that carries the download itself. Closing the download page while a file is still coming in now closes the page too, so its ads stop using memory. Mega's page is the exception, see below.
- **The app fetches most downloads itself.** They no longer need the host's page once they've started. If a dropped connection comes back, the download picks up where it was when the host allows it. When a host gives the file only to the browser, the browser saves it as before.
- **The tour is up to date.** It covers one card per game, the Feed's filters and older releases, closing a download's page, "Is this your game?", the Feed on your phone, and where to ask or report something.

### Fixed

- **The Feed and the game page agree on updates.** The Feed marked an F95Zone game found by its title as an update even when nothing confirmed it was the same game, while its page didn't. Such games now say **Possible update** in the Feed, on every site.
- **One card per game in the Feed.** A game showed twice when sites spelled its version differently, or when one site had a newer version than another. Now the newest version gets the card, from the site that posted it first, and other sites with that version are named on it. A later post of the same version no longer makes a release look new. ([#89](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/89))
- **Earlier releases follow the Feed's sites and shelves.** Turning a site off in **Filters**, or opening a shelf such as **New games**, hid the whole list of older releases. It now shows the ones that match: only the sites that are on, each with its own link and date. Tags aren't kept for older releases, so the list is still hidden while a tag filter is on. ([#85](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/85))
- **The Feed's scroll bar stays in sight with Filters open.** It was behind the panel; now it sits beside it. ([#87](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/87))
- **Mega downloads were cut off a quarter of the way in.** Mega fills its file in steps, and the app took the first step for the finished file, closed the page and tried to unpack a broken archive. It now waits until Mega is done. The download shows in the list from its start.
- **Closing the page stopped a Mega download.** Mega downloads inside its own page, so that page now carries on out of sight until it's done, while you use the app or download something else. **Cancel** in the downloads list ends it. It works the same from your phone.
- **Links that work only once.** A download link leading to another site was asked for twice, which used up links that work only once.

## 2.0.0-beta.4.2 - 2026-12-26

### Added

- **The Feed on your phone.** The phone launcher has a Feed tab: new releases with their covers, versions, sites and ages, and a mark on games you have. It mirrors the Feed on the PC: search, sites, tags and kinds are the same filters in both places, so what you change on one shows on the other. **Refresh** runs the Feed's refresh on the PC. The phone never contacts the sites itself. ([#82](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/82))
- **Search online sources from your phone.** With something in the phone's Feed search, the same button as on the PC asks the sites, through the PC. What they find, matches in your library and earlier releases show under it, on both screens. ([#82](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/82))
- **The full game page on your phone.** Swipe a game's card up, or tap its handle, to see what its page on the PC says: about the game, screenshots, what's new, details, tags and links. Tap a screenshot to see it full screen and swipe through them. It works for Feed releases and your own games. Swipe down to go back to the card. ([#82](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/82))
- **Download from your phone.** **Download** on a release, or **Update** on a game you have, offers the PC's own choices: site, platform, host, and what to do with the version you have. The host's page then opens on the PC in a window shaped like your phone, which remote play shows you, so you get through its waits and checks yourself. Once the file starts, that page closes and the phone shows the download's progress; the game lands in your library as usual. The PC has to be unlocked, and it waits until no game is running. ([#82](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/82))
- **The phone's menu is always there.** **Library**, **Game** and the **⋯** menu are on every screen, whether or not a game is open. Over a game or a download page they tuck away after a moment and leave a small handle: tap it or pull it down to bring them back, or hold it to move it to the top left, centre or right. It's a round button on a black bar and a thin line over the picture, and your phone remembers one spot for upright and one for sideways. What can't be used right now is greyed out and says why, and full screen works everywhere. ([#82](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/82))
- **The Feed's search finds more, and looks online when you ask.** Typing now also searches your library and the older releases the app has kept, not only the last ten days. **Search online sources**, in the middle above the results, replaces the small Search sources button at the end of them; Enter does the same. What it finds shows as cards right under it. Nothing is asked online until you press it. Words match in any order.
- **Earlier releases on the Feed.** Below the ten days of cards, older releases stay listed by month, one line each: date, title, version, developer and sites. **Earlier**, beside the shelves, jumps there. The list has no art; opening a game reads its page from the forum thread. Search and filters don't cover it yet.
- **"I already have this" on an update.** A site can list "0.7 Final" for a game that calls itself 0.7, and the app then kept reminding you of an update that doesn't exist. The button on the game's page, also in the game's menu, stops the reminders for that version everywhere. A newer version still shows, and **Also called** on the game's page has an Undo.
- **Downloads remember their version.** A game you download and extract in the app keeps the version the site gave it, so a different version in the game's own files doesn't bring the reminder back.

### Changed

- **Tag filters work the same everywhere.** Including a tag on the Feed now hides games without tags, as in the Library; before, they stayed and crowded the results. The Feed also has the Library's **AND** / **OR** switch. With no tags picked, everything shows.

### Fixed

- **A crash after the PC slept.** Sleep can take away the graphics device the built-in browser draws with, and the next Feed refresh then crashed the app. It now gets a new one.
- **Crashes when closing the app.** Quit in the tray menu crashed while closing, and so did closing the app while its browser was in use, such as during a Feed refresh.
- **Remote play: Jump back in shows what you last played.** It only knew games started from the app or the phone. It now goes by the newest save too, as Home does, so both show the same games. Hidden games no longer show on the phone.
- **Remote play: one way to quit a game.** **Quit game** asks the game to close and shows it, in case it asks you something. If it's still open a few seconds later, the button offers to force it. Close game is gone.
- **Finding a tag in the Library's filters.** The tag boxes only opened one long list to scroll. Now you type to narrow it, with the number of games beside each tag; Enter or a click adds one, and the box stays ready for the next. Spellings of the same tag ("Slow Burn", "slow-burn") are one entry and match every game that has any of them.
- **Downloading from a site that's behind.** If the site you picked still had an older version, the download was saved under the newest one. It now gets that site's version.
- **F95Zone's tags in the Feed had the wrong names.** F95Zone's list gives tags as numbers, and the app's own table of what they mean was wrong for some and missing many. The app now reads the names from F95Zone itself. The first refresh after updating reads the last ten days of F95Zone's list again to put them right.
- **Tags on Azkosel's Corner's releases.** Its public feed has none, so the app reads them from the thread, along with the banner. Releases already in the Feed fill in over the next few refreshes.
- **One card, every site's tags.** When several sites have the same game, its card, the tag filter and the game page use all of their tags. A game page opened from the Feed used to show only the tags saved in your library, which could be VNDB's.
- **Downloads for games only on Azkosel's Corner.** Its feed links start with http, which the app didn't accept as a forum link, so those games had no download.
- **Remote play: the Game tab when the game is minimized.** Many fullscreen games minimize when they lose focus, and the phone then had no way back to them.
- **A game that's already open is picked up.** If a game was running before the app started, the app shows it as running and remote play can switch to it. Play time counts from when the app finds it.

## 2.0.0-beta.4.1.2 - 2026-12-08

### Added

- **Fill in from game files, for the whole library.** Out of development builds and into the app: the Library's **⋯** menu runs Local fetch on every Ren'Py game in the background, and **Fill in from files** in the selection bar reads just the games you picked. What it finds goes in the Game files layer, so it never overwrites what you set by hand or fetched online, and every change can be undone. ([#48](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/48))

## 2.0.0-beta.4.1.1 - 2026-12-07

### Fixed

- **Back to the game from the phone's library.** After **Library** took you out of a running game, the only way back was the game's **Resume** button. The library now has a **Game** tab at the top, in the same spot as the game's **Library** tab, so one tap switches either way. ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))

## 2.0.0-beta.4.1 - 2026-12-07

Remote play opens to your library on the phone, with a trackpad, pinch to zoom, and a page that installs as an app.

### Highlights

- **Your library on your phone.** Remote play now opens to your library instead of the PC's screen: covers, the game you were playing, shelves for updates, recent games and favourites, and a Library tab with search, filters and sorting. Tap **Play** and the game starts on the PC and comes up on the phone; **Library** goes back. ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))
- **A trackpad and pinch to zoom.** For small buttons and mini games: a trackpad you turn on from the phone's drawer, and two fingers to zoom into the game. ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))
- **Install it on your phone.** Over Tailscale's secure link the page offers to install itself as an app, with VN Pathfinder's new compass icon.

The details of every change follow.

### Added

- **The phone launcher.** A paired phone opens to your library: a Continue card for the game you were last in, shelves for games with updates, recent games and favourites, and a Library tab with filter chips, sorting and search. A game's sheet shows its cover, version, status and play time, with **Play**. Play starts the game's newest version on the PC, as if you'd pressed Play there, shows how it's going, and switches to the stream when the game's window appears; if another game is running, the phone asks before closing it. **Library** at the top of the stream goes back to the list, and the drawer's **Quit game** asks the game to close, like its close button. The list, the covers and Play travel only over remote play's encrypted connection, and nothing is captured or streamed while you browse. A controller paired with the phone moves around the library, opens games and starts them (over the secure `https://` link, where browsers allow controllers). ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))
- **Trackpad.** **Trackpad** in the phone's drawer turns on a square pad at the bottom right of the picture, remembered on the phone. A touch starts on the pad, then the finger can go anywhere, and the cursor moves by how far it went: exactly as far when slow, further when fast, so a short flick crosses the screen. Tap the pad to click where the cursor is, long-press to right-click. The cursor is drawn on the phone, so it moves without delay, follows on the PC so games light up what's under it, and fades when the pad isn't in use. Taps on the picture still click where you touch. ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))
- **Pinch to zoom.** Pinch the picture to zoom in, up to five times; two fingers also move the view, and pinching nearly all the way out goes back to the whole picture. While zoomed, the trackpad keeps its cursor in the middle of the screen and the view moves with it until the picture's edge. ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))
- **Install as an app.** On the secure `https://` link (Tailscale with HTTPS certificates), the phone page can be installed: a banner offers it, it opens full screen from the home screen, and it has its own icon. **Not now** hides the banner for two weeks. On iPhones the banner says how: Share, then Add to Home Screen.
- **PC view.** **Let phones show this app's window** in Settings → Remote play, off at first, adds a button to the phone's launcher and drawer that shows VN Pathfinder's own window, as remote play did before.

### Changed

- **Phones see the library, not the PC's screen.** Without a game running, a paired phone now shows the launcher instead of VN Pathfinder's window. Turn on PC view to get the window back. ([#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77))
- **The connection says what it's doing.** The phone shows each step (reaching the PC, starting the stream, connecting), why a try failed, and a countdown to the next one. Tapping the status tries again at once, and so does coming back to the page or the phone getting a network again. A PC that can't be reached no longer leaves the page waiting up to a minute.
- **A new icon.** VN Pathfinder has its own compass icon, for the app, the tray, the installer and the phone.

## 2.0.0-beta.4 - 2026-12-06

Remote play, a Home that knows your taste, your progress and screenshots, Add link, full keyboard navigation, and a View that shows where each detail of a game came from.

### Highlights

- **Remote play.** Play your games on your phone while they run on this PC, at home or anywhere over Tailscale, with nothing to install on the phone. Only phones you pair get in, and your games and saves never leave the PC. ([#49](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/49))
- **Home picks games by your taste.** New releases and games ready to play are ordered by how well their tags match your library, with favourite tags and a Tag scores list that shows why. ([#69](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/69))
- **Your progress and your screenshots.** A Ren'Py game's page shows where your save is and how much you've read, and the screenshots you took while playing. ([#55](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/55), [#54](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/54))
- **Getting games got easier.** Add link gets a game from any download link or page, file hosts' ads no longer break downloads, and archives with a password ask for it. ([#50](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/50), [#67](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/67), [#68](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/68))
- **Layers and the View.** Your edits, online data and what the game's files say are kept apart, and the Library's ⋯ menu chooses which show and which wins.

The details of every change follow.

### Added

- **What's new after an update.** The first start after an update shows the new version's headline features on one screen, with **Take the tour** next to **Got it**. On a first run it waits until the tour ends. **Settings → About** has a button to open it again, and a **Changelog** panel with every version's changes, newest open, older ones a click away. The changelog comes with the app, so it reads offline and matches the version you have. Release notes in the update dialog now keep bold text.
- **Remote play away from home without Tailscale (first version).** In Settings → Remote play, **open it through my router** asks your router (UPnP) to forward remote play to this PC, and shows the link to use away from home. A phone connecting from outside reaches the PC directly through the router, never through a server of ours. Forwards last an hour, are renewed while remote play is on, and are removed when you untick it or remote play stops. **What this does** explains each part and how to check it in the router. If the router doesn't answer, or your provider shares your internet address (so nothing outside can reach the router), it says so and points to Tailscale. ([#49](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/49))
- **A secure link over Tailscale.** When HTTPS certificates are switched on for your tailnet, remote play gets Tailscale's certificate for this PC and the link becomes `https://…ts.net:8778`, so the phone can keep its screen on and add the page to its home screen. Plain `http://` keeps working. A phone paired on the old link pairs once more on the new one. ([#49](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/49))
- **The tour covers beta.4.** New cards for a game's page, getting games and remote play, and Home, Archive, Stats and the title bar cards now mention taste ordering and favourite tags, Add link, Tag scores and Screenshots, and the keyboard. The sample games have more tags, so Home's "Matches" lines show during the tour. ([#73](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/73))
- **Remote play.** Play VN Pathfinder and your games on your phone while they run on this PC: the phone opens a page in its browser, with nothing to install, and your games and saves never leave the PC. Turn it on in **Settings → Network**; the new **Remote play** tab (readable even while it's off) shows the link to open on the phone, pairs phones with a QR code or a 6-digit code, and lists paired phones with a light that shows which are connected, each with **Remove**. It works on your home network, and anywhere with Tailscale: tick **I use Tailscale** and the link switches to this PC's Tailscale address, which the app finds by itself; while Tailscale is connected, remote play then answers only over Tailscale, not to other devices on the local network. Only paired phones get in. Pairing never sends the QR code's secret or the 6-digit code over the network (the phone and PC agree on a key with SPAKE2, so watching the pairing gives nothing to test codes against), five wrong tries end the pairing, and a phone never sends its key afterwards: it signs each request with it, and the PC signs its answers; the video and sound are always encrypted. Remote play streams VN Pathfinder's window and what it opens, its keys can't reach the Windows key, Alt+Tab or Ctrl+Esc, and it refuses connections from outside your network or tailnet, and requests that other web pages send it. A paired phone uses VN Pathfinder as you would at the PC, including what it opens, so pair only your own devices. On Windows 10 the phone gets all of the PC's sound, not only the game's (Windows 10 can't capture one program's sound). Lockdown turns it off. ([#49](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/49))
- **Keyboard navigation.** Tab and the arrow keys move between cards, rows and controls everywhere, with the focus ring always showing; Enter or Space chooses. The Menu key or Shift+F10 opens the focused card's or row's right-click menu. A focused card lifts like a hovered one, and a control's tooltip shows while it has focus. The controls in the older dialogs (Fetch Metadata, Properties, Add Game, the orphan scanner, the filter panel, Settings) can now be reached too, and library folders can be reordered with Up and Down on their handle. The list's Up/Down and Enter-to-play now act only when nothing else has focus, so they no longer swallow the arrow keys. ([#32](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/32))
- **Games that ship each chapter as its own game.** When a game's versions carry different chapter numbers (`Chapter1`, `Chapter2_Version_0.1`), its page offers **They're separate chapters**, which splits it into one game per chapter, each with its own card, status and play time (and **Join the chapters back** undoes it). The page's **Chapters** section lists the series with each chapter's version and status. Chapters released under different names can be put in one series by hand: **Add to a Series…** on a game's right-click menu. The Get sheet keeps the installed version when a download looks like a different chapter, so an update never removes a chapter another one needs. ([#28](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/28))
- **A game's data in layers, and a View to choose what shows.** What you set by hand, what an online fetch found and what Local fetch read from the game's files are now kept apart, each in its own folder inside the game's `.vnpf` folder. Each one writes only its own: filling in from game files never changes what came from a site or what you typed, and a new online fetch never undoes your edits. The Library's **⋯** menu has a **View** section with a checkbox for **Manual edits**, **Online data** and **Game files**, dragged into the order that wins when two have the same detail (normal is manual, then online, then game files). The folder's own name and version are always under all three. Untick a layer to see the library without it, which shows what a fetch did, and tick it back to put it back; **Back to normal** resets it, and a **View:** chip shows in the toolbar while the view isn't the normal one. A game's launch options, chosen program and site links stay whatever is unticked, so a game always launches and keeps its update alerts. Custom art you picked counts as a manual edit. Existing data is sorted in by itself the first time a game is saved or the View changes: data with a site link goes to Online data, data from an earlier Local fetch to Game files, anything else to Manual edits. The files older versions of the app read stay where they were and show the normal view, so going back to an older version loses nothing. Screenshots aren't layered.
- **Fill in from game files, for the whole library (development builds only).** In the Library's **⋯** menu. It runs Local fetch on every Ren'Py game in the background, two at a time, with progress and **Stop**, and the app stays usable while it runs. Start it now, or **When I next play a game**: it then starts a minute after the game opens, past its loading. The first run reads every game and can take several minutes on a big library; after that only new games are read, unless **Ignore cache** is ticked. A game that takes longer than 5 seconds to read is left alone and listed, to fill in by hand. Games already fetched online are read too: what it finds goes in the Game files layer and shows only where the other layers have nothing, unless the View puts game files first. Pick games in the library and **Fill in from files** reads just those. Every change can be undone, one game at a time or all at once, also after a restart. Works in Lockdown. Hidden in released builds until Local fetch is trusted to run unattended. ([#48](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/48))
- **Your progress.** Ren'Py games' pages show how far you are in the newest version: **Progress** (where your latest save is, and its scene), **Furthest save** when another save is further on (the latest can be a replay), and **Read** (the share of its lines you've ever seen, across every route, from Ren'Py's own seen-lines record). At 95% read it says it's time to update. Games that don't run in one line (sandboxes, routes) get a note that the percent says little. Needs the version's lines counted, which happens when its page opens. ([#55](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/55))
- **Your screenshots.** Screenshots you take while playing (S in Ren'Py games) show on the game page under **Your screenshots**, newest first, and **Stats → Screenshots** shows every game's. Click one to see it full size; right-click to copy the image, show it in its folder, export it, use it as the game's card image (which is also the page background), add it to the game's images, or delete it to the Recycle Bin. **Export all** copies a game's screenshots to a folder. When the app removes a version (an update that replaces it, or merging copies), its screenshots move to the app's data folder first, so they're never lost with it. Discreet blurs them like other art. ([#54](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/54))
- **Add link in Archive.** Paste a download or mirror link, a file host's page or a game's own page, and the app gets the game from it. A thread on F95Zone, LewdCorner or Azkosel's Corner opens the usual Get sheet. Anything else is read for what it says about the game: the data pages publish for link previews (title, cover, developer, version, description), the page's title, a file name on it and labelled lines like "Developer:". Each value shows where it came from, and you tick what to keep. **Download** opens the page in the in-app browser, where you click the site's own download button, as with any download from the Get sheet (a direct link to a file starts by itself). Nothing to copy; the file goes to your library, shows in the dock, extracts by itself and takes the details with it. **Search the sites** looks the title up on the forums, as the Feed's Search sources does. ([#50](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/50))
- **The in-app browser asks before downloading a program.** A site, or an ad on it, can start a download by itself. When that file is a program (`.exe`, `.msi`, `.bat`, `.scr` and the like) rather than a game's archive, the download waits in the dock with **Download** and **Cancel** until you choose. Archives download as before.
- **Home picks games by your taste.** **New on the Feed** and **Ready to play** are now ordered by how well a game's tags match your library, instead of by date and A to Z. Each tag gets a score: up to 5 for how many of your games have it, up to 1 more for your favourites, up to 1 for the games you watch, and 2 for a tag you starred. A game scores the average of its best 10 tags. Each card says why it was picked ("Matches: ★ corruption, male protagonist"). **New versions for your games** shows your favourites first. The Feed tab stays in date order, and nothing is hidden. ([#69](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/69))
- **Favourite tags.** Star a tag on a game page, in the Feed's tag filter (the star shows when you point at a tag) or in the new **Tag scores** list on Stats, which shows every tag's score in parts, sortable, so you can see why Home orders games the way it does. Tags you added to the Feed filter yourself are now marked **+** instead of ★, so the star means one thing. ([#69](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/69))

### Changed

- **Local fetch cleans a game's name further.** The name a game's files give often carries more than the name: a version ("v0.95 Beta"), a release word, a date, a studio, a day or season ("Season One"), a chapter or part ("Ch2Pt1"), "by" and the developer, or a second name after a dash ("HNY 2026 - Booty call - beta"). Those come off now; of a dashed name, the part the folder names is kept. A name written as one word is split ("SurvivingMyFamily" becomes "Surviving My Family"), while names in capitals and short forms (DYNASTY, AOSM) are left as they are, and "Season" at the start of a name stays. "Molly's Life 2.0" becomes "Molly's Life 2" when the folder says 2.
- **Local fetch in Fetch Metadata offers the name and cover even when the game has them.** They go in the Game files layer, so they no longer replace what the game shows unless the View puts game files first.
- **Safer in several places, from a security review.** App updates are only taken from installers on VN Pathfinder's own GitHub releases. A game's settings file can no longer point the app at a save folder outside Ren'Py's own. Archive names are always passed to 7-Zip as file names, never as options. Reading a game's save files and seen-lines record, and a page in Add link (at most 3 MB), now has a size limit, so a broken or hostile file can't fill the memory. Tailscale is only run from where it installs.
- **A lighter app.** Code nothing used and eight packages the app no longer needs are gone, and the last file pickers moved to the same picker as the folder pickers. ([#70](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/70))

### Bug fixes

- **A cover picked in the gallery could vanish.** **Make cover** and the first image added to a game without a cover wrote the cover straight into the game's shown data, and the next View change or fetch rebuilt that from the layers and dropped it. They're your own edits now, kept in the manual layer like the rest.
- **A crash or power cut while saving could empty your library data or settings.** Saving now writes a new file beside the old one and swaps them in one step, and saves of your library data no longer overlap. A settings or library file that can't be read is kept as a copy (`.unreadable-` and the time) before the app starts over, instead of being written over without a trace.
- **Copy image failed for screenshots of games with a curly apostrophe (’) in the folder name.** The picture's path now reaches Windows' clipboard without being written into a command.
- **A small program download could be saved without asking.** When a download is a program, the app asks before keeping it, but one that finished before the question appeared was saved anyway. It now waits for your answer, and Cancel deletes it. Names like `setup.exe.` count as programs, and disk images (`.iso`, `.img`, `.vhd`) and a few more kinds of program are asked about too.
- **Links are checked before they open.** A game's thread links open in the signed-in browser only when they're https links on F95Zone, LewdCorner or Azkosel's Corner. Other links from games, posts and updates open in your own browser only when they're web pages. A `.vnpf` folder that comes inside a downloaded archive is dropped when it's extracted, so a download can't bring its own launch options or links.
- **Remote play said nothing is reachable from outside your network** even with the router option on, and pairing a phone away from home had no QR code. The text now mentions the router option, and while it's on, the pairing QR can carry the away link. The router option is marked experimental, with a warning: its page travels unencrypted, so Tailscale is the safer way.
- **Remote play's block on Ctrl+Esc could miss.** It checked Ctrl in a way the remote play helper never saw change. It now checks the keys the phone holds and the PC's keyboard.
- **Games stopped being matched to their F95Zone threads.** In the background the app looks up each game without a saved F95Zone link by its title, so update alerts work without fetching every game. Since late November F95Zone refuses that search unless it comes from a browser, so no new game was matched, and Fetch Metadata stopped showing F95Zone ratings. The search now goes through the app's own browser, as the Feed's does. Games already matched kept working.
- **Local fetch kept the version in a game's name.** Some games put their version in their own name ("The Beauty Field.4.2b"), and Local fetch offered that as the title. When the end of the name is the version the app already knows (from the game or its folder), it's left off. A plain number at the end, like the 2 in "My Game 2", is kept.
- **Some LewdCorner pictures had no preview in Fetch Metadata.** Signed in, LewdCorner shows some images (usually the cover) only at full size, and the app took their small previews from the signed-out page. LewdCorner now turns away requests that don't come from a browser, so those previews were missing. The app's browser reads the signed-out page now, without your sign-in.
- **Play went back to Play while the game was still opening, and each retry opened another copy.** Many games start through a small program that launches the real game and closes. When it closed before the app's first look, the app lost the game, said it had closed, and a second press started it again. The app now looks twice a second while a game starts, follows a game whose launcher already closed, also counts a program from the game's own folder started after you pressed Play, and waits a few seconds without any of the game's programs before calling it closed. Remote play gets the game's programs from the app, so it switches to the game too. ([#72](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/72))
- **Stop could aim at programs that weren't the game.** Windows reuses an ended program's number, and a program keeps its parent's number after the parent ends, so going by numbers alone could take unrelated programs for part of the game. A program now counts only if it started after the one that launched it, and a number that has moved to another program is dropped.
- **The signed-in browser only fetches the forums' own images.** When a picture wouldn't download directly, the app asked its signed-in browser for it, whatever site it was on. It now does that only for F95Zone, LewdCorner and Azkosel's Corner, whose images need the sign-in; pictures linked from elsewhere download directly or not at all.
- **Most file hosts couldn't be downloaded from.** On hosts like Datanodes, Viking File or MegaUp, pressing Download opens an ad in a new tab, or sends the page to an ad. The in-app browser showed that ad in place of the host's page, then brought the page back, which started its countdown or steps over, so the download never came. Now ads open in hidden, muted tabs that close by themselves, and the host's page stays where it was. A new tab on the host's own site still shows, and when the file itself comes from one of the hidden tabs, it's caught and shows in the dock like any other download. **Go there anyway** still follows a page that was kept out of sight.
- **Assigning a RAR or 7z patch with a password hung.** 7-Zip waited for the password where nobody could type it. It now says to extract the patch in Archive first, which asks for the password.
- **Extracted games could end up a folder or two too deep, or not extracted at all.** An archive that held one folder plus a readme, or a folder inside a folder, left the game below an extra folder level. An archive holding another archive (a game's ZIP packed again, often behind a password) gave you a folder with the inner archive still in it. Now the extra folders are lifted out, readmes and links beside them are kept inside the game's folder, junk like `__MACOSX`, `Thumbs.db` and `desktop.ini` is dropped, and an archive inside an archive is extracted in the same step and then removed. If the outer archive had a password, the same one is tried on the inner one before you're asked. ([#68](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/68))
- **ZIP files with a password unpacked to scrambled files.** The app's own ZIP extractor ignored the password, so it wrote locked files out unreadable. It now notices the lock and hands the ZIP to 7-Zip, which asks you for the password like a RAR does. Without 7-Zip installed, Archive says the ZIP needs it. ([#68](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/68))
- **Password-protected RAR files stayed at 0% forever.** 7-Zip stopped to ask for the password, but the question never reached you, so the extraction neither finished nor failed. Archive now asks for the password itself (uploaders usually post it in the thread, next to the download link), asks again after a wrong one, and marks the archive "Needs a password" if you cancel. ([#67](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/67))

## 2.0.0-beta.3.2 - 2026-12-02

The LewdCorner Feed works again, the Feed can search the sites themselves, and two freezes and a stuck "Running" game are fixed.

### Highlights

- **LewdCorner is back in the Feed.** At the start of December LewdCorner rebuilt its Latest Updates page, and since then the Feed couldn't read its full list: every refresh said it didn't answer, and LewdCorner releases came only from its public forum feeds, with less detail, no Plus labels and screenshots in place of banners. This version reads the new page's data, with everything the old list gave. LewdCorner says the new page is still being worked on, so if it changes again the Feed falls back to the public feeds until an update follows. ([#63](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/63))
- **Search sources.** When a Feed search finds nothing, or not enough, **Search sources** asks the sites themselves (F95Zone, LewdCorner, Azkosel's Corner: the ones ticked in the Feed's filters) for the same words, so it finds games older than the Feed's ten days, and keeps what they find. ([#58](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/58))
- **No more freezes, no more stuck games.** The app no longer freezes when maximized during a download in Discreet mode, or when a library folder is on a network share that's off. A game that fails to start no longer stays "Running" forever: the game page shows how it's doing, and **Stop** ends it. ([#60](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/60), [#62](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/62), [#57](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/57))

The details of every change follow.

### Added

- **Search sources.** At the end of the Feed's search results, **Search sources** asks the sites themselves for the same words: only the sites ticked in the Feed's filters, once each. It finds games older than the Feed's ten days, or ones it never saw. What comes back shows below the Feed's own results, filtered by the same shelf and tags, and is kept: a release from the last ten days joins the Feed at its real date, and every one goes into the release history, so it counts for update alerts too. LewdCorner and Azkosel's Corner results are dated by reading their threads, as during a refresh. Answers are remembered for the session. ([#58](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/58))

### Changed

- **More screenshots per game.** Fetch kept the cover and at most 9 screenshots, a limit from 1.0, before screenshots could be told apart from banners and other images in a post. Now it keeps up to 40, so a game whose thread has 25 screenshots gets all 25. The game page shows the first three rows and a **Show all** button for the rest; the lightbox goes through all of them. Games you've already fetched keep what they have until you fetch them again. ([#65](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/65))
- **Version records keep each line's Ren'Py statement ID,** the same ID Ren'Py uses to remember which lines you've seen. That's groundwork for showing how much of a version you've read. A version with an older record is counted again the next time its page opens; older records of versions you've removed stay readable for comparisons.
- **The Feed's tag filter lists every tag.** Before, it showed only the 40 most common, and the same tag in another site's spelling ("big-ass", "big ass") was a separate chip that missed the other's releases. Now every tag on the Feed is listed A to Z with how many releases have it, spellings are merged, and picking one matches them all. A search box finds a tag; if it isn't on the Feed right now, **Add** keeps it in the list for good, so a count above 0 tells you a release with it has turned up. Right-click one of your tags to remove it. ([#61](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/61))

### Bug fixes

- **Feed cards from a forum's public feed showed the first screenshot, not the game's banner.** Azkosel's Corner, and LewdCorner when its full list doesn't answer, come from the forums' post feeds, which leave out the full-size banner at the top of a post and keep only the screenshot thumbnails. The Feed now reads the banner from the thread, a few threads per refresh (and with the date it already reads for new threads), and keeps it for that thread's later releases. F95Zone's and LewdCorner's full lists already give the banner. ([#66](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/66))
- **The Feed couldn't read LewdCorner's full list.** LewdCorner rebuilt its Latest Updates page at the start of December, and the address the app read now leads to the new page. Every refresh said the list didn't answer and fell back to the public feeds, with less detail and no Plus labels. The app now reads the data behind the new page: version, developer, tags, platforms, rating, cover and Plus label as before. ([#63](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/63))
- **A finished download's card copied a new download, and closing one closed both.** The app's browser numbers its downloads from 1 each time it starts, so a new download could share a number with a finished one still in the dock. Each download now keeps its own number for the session. ([#64](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/64))
- **LewdCorner and Azkosel's Corner covers stayed blank in the Feed.** Their covers download through the app's signed-in browser in several steps, and a Feed refresh using the same browser could navigate away in between and lose the download. Each cover download now has the browser to itself until it's done. A cover that still fails is tried again after 1, 5 and 15 minutes, instead of staying blank until the app restarts. ([#59](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/59))
- **A game that failed to start stayed "Running", with no way to stop it.** The app followed only the program it launched, so an error dialog, Ren'Py's error screen or a crash reporter kept it "Running" forever, and nothing else could be played. And a launcher that starts the real game and exits ended the session at once, so play time wasn't counted. The app now follows the game and every process it starts, and the game page says how it's doing: Starting…, Running, No window yet (after 30 seconds), or Error, which opens Ren'Py's error report or brings the error dialog to the front. **Stop** ends the game and everything it started, after asking. Play time counts while the game has a window. ([#57](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/57))
- **The app froze when maximized during a download, in Discreet mode.** Discreet blurred every cover with a live filter that was redrawn on every frame, and an animating download page made frames non-stop; maximized, with more covers and a bigger page, the window stopped responding. Covers are now shrunk once to a few pixels and stretched, which looks the same and costs almost nothing. The background's colour wash is made the same way. ([#60](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/60))
- **The app froze when a library folder was on a network share that was off.** Downloading, Fetch Metadata's Apply, Play and a game page's kept downloads checked the folder in a way that waited out Windows' network timeout, often tens of seconds, with the window stuck. They now ask in the background with a short time limit and say the folder isn't reachable. A drive or share that didn't answer is remembered for half a minute, so the next action says so at once. ([#62](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/62))

## 2.0.0-beta.3.1 - 2026-11-16

### Added

- **Favorites.** Mark a game with **Add to Favorites** in its right-click menu or its **…** button, and the Library's **Favorites** view lists them. Games you had tagged "Favorite" start out as favourites.
- **Add games to a view.** A game's right-click menu and **…** button have **Add to View**, with a tick by the views it's already in; pick a ticked one to take it out. Once a view has games added, it shows exactly those games; a view without any keeps working as saved filters. To add many at once, right-click a view and choose **Add games…**: tick the games and press **Add**. Selecting games in the Library also offers **Add to view**.
- **Views can be deleted safely.** Right-clicking a saved view opens a menu instead of deleting it at once, and **Delete view…** asks first. Saved views show as selected when they're the one in use, with a count once games are added.

- **Support the developer.** A game's page lists the developer's Patreon, SubscribeStar, Ko-fi, Discord, itch.io and similar pages, found by Fetch Metadata. They show whatever the Download links setting says; Lockdown hides them.
- **Other games by the developer.** When a game's thread links the developer's other games, the game page lists them, and clicking one opens its page in the app: your copy if you have it, otherwise what the Feed or the thread says about it.
- **itch.io finds more games.** Adult games that itch.io's search hides are found through the developer's creator page, when Fetch Metadata knows their itch.io link. Results that match the game and its developer come first, and only those are picked automatically; game pages are read for the full description, screenshots, tags and rating.
- **What's in it.** A Ren'Py game's page counts what each version holds, from the game's own files: renders, animations, words of dialogue, audio (and how much is music) and size. Counting runs in the background the first time you open the game's page, takes seconds, and runs again only when the folder changes; nothing is counted for games you don't open. Counts are kept after a version is removed, so the history of a game builds up. With two or more versions counted, a chart shows the totals or what each update added or removed, with buttons for each figure and a few at-a-glance numbers beside it; a table underneath has the exact figures. Versions are ordered by when their files were built.
- **What changed between versions.** Each counted version is also recorded: every picture and video, and every line and menu choice by scene, about 250 KB a version in the app's data folder. Pick two recorded versions to see the pictures removed, changed, added or only re-encoded, and the lines removed, rewritten or added, scene by scene, with whole scenes that are gone. **No longer in the game** lists everything earlier versions had that the newest doesn't, each with the last version that still had it. Pictures show from any installed version that has them; before an update removes the old version, it's recorded and thumbnails of the pictures the new version removed or changed are kept, so they can still be seen. Interface art isn't compared. Versions removed before this existed have no record to compare.

### Changed

- **A game you just fetched or opened gets its update badge straight away.** The version Fetch Metadata finds in a game's threads, and the one a game page or the Update sheet reads from its thread, now count for update alerts, without waiting for the daily check.
- **Fetch Metadata's creator links start folded.** One line shows what's picked; open it to see every link and choose.

- **The Update sheet says which site has the new version.** Each site shows the version it has, the sheet starts on one that has the newest, and a note says when the site you pick is still behind ("LewdCorner still has v0.4. v0.5 is on F95Zone"), so an update isn't downloaded again at the version you already have. The versions come from what the app already knows, without asking the sites again.
- **Versions compare the way forums write them.** With the same numbers, "Public" and platform words ("PC", "Win", "Linux", "Mac", "Android") are ignored: "0.9.5 Public" is the 0.9.5 you have, where before it showed as an update. Other words still mean another build: "2.0 Final", "0.5 VIP" and "Final Bugfix" are newer than the versions without them, and a release after your Beta is newer, while more of a pre-release isn't.

- **Update alerts use all three sites, one per game.** A game's update can come from F95Zone, LewdCorner or Azkosel's Corner: the newest version wins, and the alert points to the site that posted it first, the same rule the Feed uses for its rows. The others are still offered when you download. Updates come from the Feed and a plain-text history it now keeps of every release and every site that posted it, from today on, so an update is still known after it leaves the Feed's ten days.
- **Fewer requests to F95Zone.** Its version checker runs once a day instead of every 6 hours, and only for games that have been fetched (Local counts). A fetched game without an F95Zone link is looked up once by its fetched title. The searches that refreshed ratings are gone: ratings come from the Feed or Fetch Metadata.
- **Only confirmed matches count as updates.** A game matched by title alone, without its thread's creator being the game's developer, no longer adds to the update count. If a newer version turns up for it, the game page shows it as a **Possible update** to check.
- **Each badge counts what its tab shows.** The Library tab counts games with an update, the same list as its Updates view; the Feed tab counts releases for your games since the last **Mark all seen**. Before, the Feed tab showed the library's update count, which matched nothing on the Feed. Hovering a badge says what it counts.

- **Fetch Metadata combines sources for tags and creator links.** Tags come from every ticked source, without duplicates that differ only in case, spaces or symbols (in any script), spelled as the first source spells them. Creator links are listed one by one with where each was found; only links from where the developer is named (a database's creator record, a forum's developer links field or the post's Developer line) start ticked, and one link per platform is saved. A link elsewhere in a post, often a modder's, uploader's or translator's, is shown unticked.
- **Fetch Metadata starts from safe choices.** A source starts ticked only if the result it picked is the same game, on title and developer; one that picked a different game adds nothing unless you tick it. Name, developer and description prefer VNDB, then the forums; the release date prefers the forums, which are updated the day a build is out. A different game's page address is never saved as this one's.

### Bug fixes

- **A wrong forum thread could fill in a game's page.** When a game had no saved F95Zone link, its page and the Get sheet used the thread the update checker found by title. They now use it only when the thread's creator is the game's developer; otherwise it only drives the update badge.
- **itch.io could credit a stranger's games to the developer.** A creator page guessed from the developer's name is no longer trusted: its games are listed, never picked automatically, and no guess is made when the developer's itch.io link is known.
- **The game page could show a newer version that wasn't.** When a forum spelled the installed version differently ("Chapter 3.6.5 Patched" for "3.6.5"), the version path showed it as a newer stop and as the latest.
- **The Feed's refresh time wasn't true, and refreshes were missed.** "Updated … ago" was worked out once and never moved, and the automatic refresh counted its interval from when the app started, paused while the PC slept, and after going online waited a whole interval. The Feed now checks the clock every minute and refreshes once the interval has passed since the last refresh, straight away after a sleep or going online; a refresh that fails is tried again 15 minutes later. The header keeps time: "Updated 12 min ago · next in 5 hr 48 min".
- **Category folders showed as games.** A folder of games such as `Finished` or `Not finished` counted as one game when a stray installer, page or Flash file sat beside the games in it, so the games inside were never found. A folder with a recognisable game inside it is now always a category. ([#56](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/56))
- **An updated game showed as Playing.** Saves carried into the new version's folder made it look played. Now, unless a version was launched from the app, the one the saves came from counts as the last played, so the new version shows as waiting.
- **Ads took over the download page.** On most file hosts, pressing Download opened an ad that replaced the page with no way back. Once a host's page is showing, a jump to an unrelated site is sent back to the host page, with a note saying where it tried to go and **Go there anyway**. Pages a forum's link passes through still lead on to the host.
- **Mega downloads weren't caught.** Mega saves files from inside its page, so the app never saw them. While a Mega page has been open, an archive that appears in the download folder and stops growing is treated as the download: it shows in the dock and unpacks like any other.
- **Home could go stale on FAT and exFAT drives**, where a folder's time may not change when a save is written. Saves are now also reread when Ren'Py's `persistent` file changes, which happens every time the game runs.
- **The quick start ignored Search subfolders.** Games from the remembered list showed for a folder with the switch off until the full search finished.
- **Add a game left a half-unpacked folder when extraction failed**, so trying again said the folder already existed.

## 2.0.0-beta.3 - 2026-11-10

### Added

- **Search subfolders.** Games inside folders in your library folders are found now, such as `Played\Developer\Game\v0.5`, up to 8 levels down. It's on for every library folder; turn it off per folder in **Settings → General**. A folder named only by its version takes its title from the folder above.
- **Faster starts.** The app remembers where every game is and opens with those, rereading a game's saves only if its save folders changed, then looks for new or moved games. Ren'Py writes every save as a new file renamed into place, which changes the folder's time, so Home and statuses stay exact.
- **The tour covers every tab** and the easy-to-miss parts: Discreet, Lockdown, Fetch Metadata and Merge, Archive's Clear, Clear & Delete and Hidden, Clean Up, Stats and Rescan. On a first start you choose your library folder on its first card, and the app reads it while you take the tour; the card shows how far it's got, and your library is there when the tour ends. The first card also says that for now only Ren'Py games are officially supported: support for other engines is planned and on its way, and until then their games are often found and can be played, with some features working, at your own risk.
- **Duplicate installs.** When the same version of a game is in more than one folder, a yellow banner over the Library says so, and **Review** shows exactly what a merge would do: which copy stays (the one in your highest library folder), each other copy's size and files, and which saves move. Where both copies have the same save, the newer one is kept. The other copy goes to the Recycle Bin or is deleted permanently; copies on removable drives, network shares or drives the app can't identify are only deleted, since their trash stays hidden on the drive. Windows asks before deleting permanently a copy too big for the Recycle Bin, in front of the app; No keeps it. Nothing is removed if the two copies turn out to be one folder reached by two paths, or a file in one is open. Games joined with **Merge into Another Game** aren't duplicates of each other, even with the same version number. Saves inside the folder move for Ren'Py, RPG Maker, Wolf RPG and Kirikiri; for other games, Unity, Unreal and Godot included, the review says saves kept inside the folder can't be checked and go with it. Until you merge, Play opens the copy in your highest library folder.
- **Keep an old version's download.** When an update replaces a version, a third choice removes the old folder but keeps the archive it came from, in a hidden folder Library and Archive don't show. The game page lists kept downloads with **Restore**. Offered when the app knows which archive that version came from.
- **Local fetch for Ren'Py games.** Fetch Metadata has a **Local** tab, first, that reads the game's own files on your PC: its name, its version and its main-menu art as a cover, from loose files or the game's `.rpa` archives. Nothing goes online, so it works in Lockdown, where it opens by default. It reads the game's scripts the way Ren'Py saved them, on Ren'Py 6, 7 and 8, including archives whose header a developer renamed. The cover is the picture the main menu really shows, followed through image names, the menu background setting and the functions that pick one, never Ren'Py's blank stock background. You see what it found and tick what to use; a folder named without a version takes the one it read. On a 212-game test library it found a title for every game, a version for 95% and a real menu picture for 89%, in half a second for most games and under ten seconds for the biggest; a main menu that's only a video has no picture to take.
- **A loading screen** when the library takes a while to read: a real count instead of a spinner ("Reading saves · 120 of 240"), a folder that stalls by name, and a cheeky line for what it's doing. Plain wording in Discreet mode. It only appears after half a second, and steps aside after two minutes. While new games are looked for behind a library that's already showing, a small note in the Library header says so.
- **Engines are recognised from the game's files:** Ren'Py, Unity, Unreal, RPG Maker MV, MZ and VX Ace, Godot, Wolf RPG, Kirikiri, HTML and Flash. The game page shows it, and the Engine filter uses it, even for games you haven't fetched.

### Changed

- **Removing the old version after an update keeps your saves.** The old folder's saves move into the new version before it is deleted, for Ren'Py, RPG Maker, Wolf RPG and Kirikiri, and win over any save that came with the download. If a save can't be moved or a file in the old folder is open, the old folder stays and the app says why. If the new version unpacked into the old one's folder, that folder stays.
- **The update dialog shows what changed in every version since yours,** newest first, so you can see whether an update fixes your problem. Install steps and checksums stay on the release page.
- **Lockdown is clearer.** The Feed tab is greyed out while Lockdown is on, with a tooltip saying why, and Home says what Lockdown holds back (covers and descriptions from Fetch Metadata, update alerts, the Feed) with a **Go online** button.
- **Fewer false games.** A folder of installers or a split archive (`part1.exe` with `.rar` parts) no longer shows up as a game, and a game is launched with its own program rather than a crash handler or uninstaller that happens to sort first.

- **Crash reports.** If the app closes unexpectedly, the next start says so and offers the report to view or copy, to paste wherever you report problems. It records crashes in native code too, which the app couldn't see before, and notices runs that ended without a crash being caught (a force-quit or a power cut). Reports stay on your PC, with your folders and Windows user name left out. Names of games the app was working with stay in, so read a report before posting it anywhere public. **Settings → About** has **Open logs folder**.

### Bug fixes

- **A downloaded update could install as the wrong version.** When a thread labelled its version with extra words ("Chapter 3.6.5 Patched", "Ch.3.6.5"), the extracted folder's name lost the number or split the game in two, so Play kept opening the old version and the update still looked available. Download folders now always read back as the game and its version number, and the same version from two sources lands in one folder.
- **The card size slider was sluggish.** Every step of a drag rebuilt the whole app, looked up each visible card's art on disk and rewrote the settings file. Now a drag redraws only the cards, a game's art is looked up once until its images change, and the size is saved once when you let go. Changing any other setting is lighter too, and Library scrolling does less disk work.
- **Fetch Metadata's Apply could take a minute or more,** for the online sources and Local fetch alike. It waited for the whole library to be read again, subfolders and all, before closing. It now refreshes only that game and closes as soon as its images are saved, so you can keep using the app while the rest of the library is checked in the background.
- **A cover replaced by Local fetch** could keep showing the old picture until the app restarted, when the new file had the same name.
- **Add a game** could write files outside the game's folder when a ZIP had `..\` in its file names, and loaded the whole archive into memory. It now unpacks ZIPs like Archive does, from disk, skipping any file that would land outside the folder.
- **.7z archives** showed in Archive as an unknown type that couldn't be extracted. They now have their own 7Z filter and extract like RAR, through 7-Zip, including downloads, which extract by themselves when they finish. Assign accepts them too.

## 2.0.0-beta.2.1 - 2026-11-10

### Bug fixes

- Adding a library folder while the app was still reading a large one could crash it. The folder picker now leaves the app running behind it, and folders added quickly are read one after another, so the list always includes the newest one.
- Archive no longer deletes folders. **Delete Extracted** is gone from the right-click menu and the action bar, and **Clear & Delete** deletes only the archive files. Before, it also deleted the folder each one was extracted to, which is usually the installed game.
- A long Completed or Up Next list in Archive pushed the archives off the screen with no way to scroll. Both lists now stop at a few rows and scroll, like Downloads.
- Archive's Completed list showed every archive that had an unpacked folder beside it, including ones that were there before, and its ✕ and Clear All didn't remove them. It now shows only what the app unpacked since it started, and clearing works. Other archives stay in the main list, where they can be extracted or assigned.
- **Clear from Archive** in an archive's right-click menu takes it off the Archive screen without touching the file. **Hidden** in the header lists cleared archives, and right-click shows one again. The Completed list's ✕ and Clear All do the same.
- Archive has the Library's size slider. Drag it to the left end for a list of every archive, with its game's name beside the file name, or anywhere else for cards at that size. Archive remembers its own size, separate from the Library.
- The hide-covers (eye) button sits left of Find, away from Lockdown, so it's harder to switch Lockdown by accident.

## 2.0.0-beta.2 - 2026-11-09

### Added

- **Several library folders.** Add as many as you like in **Settings → General**, on any drive. Games in every folder show in one library, and versions of one game in different folders group together. Each folder shows its drive's free space. Downloads go to the first folder; drag the handles to choose it. A folder on an unplugged drive is skipped until it's back, and downloading tells you if the first folder isn't reachable. A folder inside another one can't be added, since its games would show twice.
- **Keep the original** in Assign copies a patch into the game instead of moving it, so the same file can go to several games.

### Changed

- **Fetch Metadata** says above the search box to check the title is spelled the way the site spells it, since a misspelled or squashed folder name often finds nothing.

### Fixed

- Maximizing the window no longer crashes the app on Windows. Both sliders are now the app's own, since Material's slider set off a Flutter crash in the accessibility code when the window was resized.
- Assigning a patch to a game on a different drive from the file works. It's copied and the original removed, since a move can't cross drives.
- The Assign dialog scrolls when the window is too short for it.

## 2.0.0-beta.1 - 2026-11-09

The first downloadable build of 2.0, with an installer and a portable ZIP. Everything since `v0.9.0` is in it.

### Added

- **Download a Version…** in a game page's ⋯ menu opens the download sheet for a game you have, even when no update is detected.
- **Updates from inside the app.** When a new version is out, an Update button appears in the title bar with what's new. Update now downloads the installer, checks its checksum, installs it and reopens the app. Settings → About has Check for updates. The portable version opens the release page instead.
- **First-run tour.** The first time the app opens, a short tour walks through Home, Library, Feed and Archive with made-up games. Nothing about them is saved, and your real library and Feed are untouched. **Help** has Take the tour to see it again.
- **Card size slider in the Library's top bar.** It replaces the Cards and Details switch: drag it to the left end for the Details list, or anywhere else for cards at that size. It used to be inside the Filters drawer.
- **Downloads in Archive.** This session's downloads, including finished and failed ones, are listed at the top of Archive until you clear them. Dismissing one from the corner dock keeps it there.

- **New look.** Midnight Edition is the default theme and Paperback is the light one, with wide art-led cards, serif titles and one set of controls across the app. The page takes on the colour of the art you point at.
- **Home tab.** Continue playing with your last save, your other recent games, new versions, new Feed releases and what's ready to play.
- **Game page.** One page for every game, owned or found on the Feed, with a version path and what changed in each version when the thread lists it.
- **Rebuilt Feed.** A Spotlight, shelves for new games, updates, complete games, your games and the games you're watching, day groups, search, filters by site and tag, cards or a list, and Mark all seen. Every card always shows how long ago the release went out. Every site gets the same card and covers are back, because every site now provides one.
- **Downloads from the Feed.** Pick a site, platform and file host and the site's own page opens in the app. The file lands in your library, gets extracted and shows up ready to play.
- **Games arrive already fetched.** A Feed download saves the game's cover, screenshots, description, tags and thread link beside the file, and they move into the game when it's extracted.
- **Archive cards.** Feed downloads and files that match a game you have show as cards with their art. Other files stay plain rows.
- **Assign to game data.** Assign can link a file to saved game data, for example after renaming a download, or give it a copy of a game's data.
- **Delete Archive** in a game's right-click menu.
- **Watch and Mute** for games on the Feed.
- **Quick views and saved views** in the Library, plus select-many to fetch metadata, set a status or hide.
- **Quick find.** Ctrl+K finds any game in your library or on the Feed.
- **Discreet.** Ctrl+Shift+D, or the eye in the title bar, blurs all art.
- **Save previews.** Home shows the picture from your last save.
- **Play time by week** in Stats, from a session log that starts with this version.
- **Hidden games.** Hide from Library replaces Remove from Library, and a filter brings them back.
- **Game status.** Every game gets a status detected from its save files and play history: Unplayed, Playing, Updated or Skimmed. Pick Playing, On Hold, Completed, Skimmed, Abandoned or Unplayed yourself from the game banner or the right-click menu, or set it back to Auto.
- **Update alerts.** A badge marks games with a newer version on F95Zone, and the version chip opens the game's thread. A new filter shows only those games.
- **Unfetched filter.** Shows the games that have no saved metadata yet, so you can see what still needs fetching.
- **Merge games.** Right-click a game and choose Merge into Another Game when two entries are really one game. Likely matches are listed first, your game files stay where they are, new versions join automatically, and Properties → Versions can separate them again.
- **Feed tab.** Latest updates from F95Zone, LewdCorner and Azkosel's Corner, with duplicates removed and a filter for each source. Discord channels are coming in a later release, and Settings marks them as coming soon.
- **Azkosel's Corner** as a metadata source and forum login.
- **Archive panel.** Extraction progress, an indicator for archives you've already extracted, and delete options.
- **Version-aware extraction.** The extracted game is named from the best of the archive's name and the folder inside it, and that folder is flattened so the game is detected correctly.
- **Ratings.** F95Zone and VNDB ratings are saved with each game and shown on its page. Sort by rating, or filter to 3 or 4 stars and up.
- **Stats tab.** Totals, playtime, games by status and engine, most-played games and top developers.
- **Resizable layout.** Drag the divider beside the game list. Double-click to reset.
- **Sort by developer** and a filter for games released in the last year.
- **Gallery editing.** Reorder, add and remove images in Properties → Art, or set any of them as the cover. A Change Image button on the art takes you there.
- **Image picker in Fetch Metadata.** Click any image to make it the cover, or remove the ones you don't want.
- **Tags** with built-in presets. Add a tag and choose Keep as a preset to reuse it.
- **Duplicate prompts.** A game's page offers to merge when another entry looks like the same game. Choosing Not a duplicate stops the prompt.
- **Keyboard shortcuts.** Up and Down move through the list, Enter plays, F1 opens help, and Left, Right and Esc work in the full-screen image view.
- **In-app help.** Open it with F1 or the Help button.
- **Minimize to tray.** Turn it on in Settings → General.
- **VN Pathfinder update check.** A notification tells you when a newer release is on GitHub.
- **Clean Up** in the Archive tab lists extracted archives so you can delete the ones you pick, and an **Orphans** button opens the cleanup tool.
- **Rename prompt** when a mod's name is already taken, instead of adding `_2` to it.
- **Windows installer and portable ZIP.** The packaging script builds both. The installer needs no admin rights, offers Start Menu and desktop shortcuts, and leaves your settings and library alone when you uninstall.

### Changed

- The Library's card wall sits in a frame, inset from the window and no wider than 1680 pixels, so the cards no longer run out to the edges.
- Assign has a search box and guesses the game from the file's name.
- A mod with its own folders or images now stays whole when assigned, instead of being refused. Extra files are no longer thrown away.
- Clean Up shows its total on the button, has Select all and Select none, and includes archives whose version is already in your library however they got there.
- An archive being extracted can't be deleted.
- The title bar is part of the app now: tabs, Find, Discreet, the network state and the window buttons in one bar. The old navbar and status bar are gone, and Rescan moved to the Library toolbar.
- Lockdown Mode switches from the title bar with one click.
- All fonts ship with the app, so nothing is fetched to draw text, even with Lockdown off.
- Nothing is set smaller than 11 pixels, labels are in sentence case, and emoji are replaced with icons.
- The hero art moves through a game's images at the Slideshow Interval, replacing the screenshot carousel.
- The Feed reads the full post from forum feeds, takes the developer from the thread title instead of showing who posted it, and keeps a newer version on another site instead of hiding it as a duplicate.
- The first refresh after updating replaces saved LewdCorner and Azkosel's Corner rows, which had no covers.
- When a site fails, the Feed says so and keeps what it already had.
- **A release is now a new version, not a new date.** LewdCorner re-dates a thread when its first post is edited, and Azkosel's Corner's feed follows the latest reply, so old releases kept returning to the top. The Feed now remembers each thread's version and keeps its date until the version changes. F95Zone's dates held up in every check and are used as they are.
- New LewdCorner threads keep their post date and stay marked New after their first edit.
- Azkosel's Corner cards take their date from the thread's first post, read once per version. The first refresh after updating opens about 40 threads, spaced out, and saved Azkosel's Corner rows are replaced.
- **The Feed catches up after time away.** Each site's list is read page by page back to where it left off, up to 10 days, with 5 seconds between pages. If a site stops answering, what was read stays and the next refresh continues from there.
- The Feed refreshes every 6 hours by default. A saved choice is kept.
- Game update checks wait for a Feed refresh to finish, so the two don't reach F95Zone at once.
- Lockdown stops a Feed refresh instead of showing a false "updated".
- Open Saves Folder goes straight to the folder the game uses.
- The Fetch Metadata source tabs are no longer cut off, and under Lockdown the dialog says the search is off.
- Versions look the same everywhere and sort sensibly: Demo, then numbered versions, then Final, with alpha, beta and rc before the full release.
- Folder names can separate a dotted version with a space, as in `Game v0.8`.
- A newly installed version keeps the fetched title, developer, synopsis and tags from the older one.
- Update checks also run while the app stays open.
- Update checks, metadata fetching and site logins are on by default once Lockdown Mode is off.
- The Feed can refresh every 24 hours.
- Clicking the Lockdown indicator opens Settings.
- Last Played now counts save files as well as launches from the app.
- Library scans run in the background, so the window stays responsive.
- The embedded browser only runs while it's needed, which lowers idle memory use.
- ZIP files now extract as a stream, so very large games no longer load into memory.

### Fixed

- Games versioned by chapter, episode or part (`Chapter-3.6`, `Ch.3.6.5`, `Episode 4`) now get update alerts. They used to be skipped, so a newer chapter showed on the Feed and on the version path with no Update button.
- Right-clicking a game in the Library and choosing Fetch Metadata, Properties, Change Image, Merge or Delete Archive now opens it. The menu could lose track of the card it came from and do nothing.
- The app no longer slows down while a game downloads. Every card in the Library and Feed redrew several times a second during a download; now only that game's card does.
- When Windows refuses to start a game, the message says where to look: a network share that saves files without permission to run them, or antivirus.
- Assigning a patch no longer leaves the file's row behind until the next rescan, and it now says where the patch went.
- Assign no longer offers entries with no installed game, which failed when picked.
- Copy Path in the Archive tab copies the path.
- F95Zone's list no longer fails because of one game. A version sent as a bare number, like 1.5, used to throw away the whole page.
- **Large ZIPs extract without running the PC out of memory.** A compressed file inside a ZIP was held in memory until it finished unpacking, so a game with a big data file could use many gigabytes, slow everything down and fail. Files are now written to disk as they unpack.
- A failed extraction says why, in the Archive tab's banner and on hover.
- A stopped download says why and how many tries it took, and its partial file no longer shows in Archive as ready to extract. Files still downloading stay out of Archive.
- A dropped download stays one download. The browser retries by itself, and each try used to appear as a new download that never finished, on a file whose name kept changing. The dock now says when it's retrying.
- Settings that did nothing now work: Update Checks, Metadata Scraping, Site Logins, Download Page Links and Simultaneous Extractions.
- Light theme, accent color and font size now apply across the whole app, and changing them no longer closes Settings.
- Extraction progress shows measured speed, amount done and time left, replacing made-up figures. Running extractions can be cancelled.
- A damaged ZIP now reports a failed extraction instead of a success.
- Failed searches are retried once.
- The F95Zone feed falls back to the public RSS feed when its usual source fails.
- Folders like `Game A.2.0.7.2` no longer show up as a separate game.
- Metadata fetching after the F95Zone, LewdCorner and Azkosel's Corner redesigns: titles, developers, synopses and images are read correctly again.
- Failed searches now say why ("Not logged in", "Blocked by a Cloudflare check") instead of showing "No results found".
- The first search after opening Fetch Metadata no longer fails.
- F95Zone developer names no longer include Patreon, itch.io and other links. Names you've already fetched are cleaned up too, without fetching again.
- Threads that only list a developer website no longer put that address in the Developer field. The field stays empty so you can use another source.
- A missing cover no longer stops the other images from saving.
- When LewdCorner can't serve a full-size image, Pathfinder tries your other sources for the same game. If there's no confirmed match it saves the public thumbnail and warns you. It won't use images from a source it can't confirm is the same game.
- LewdCorner covers now show in the Fetch Metadata preview instead of a blank tile.
- LewdCorner feed items now show their version, and can trigger update alerts for games with a saved LewdCorner link.
- The LewdCorner feed now holds 60 games instead of 30, and labels Plus games, which need a forum role.
- The LewdCorner feed still loads when you're logged out, using the public Games and AI Games feeds.
- Feed cards no longer show out-of-date text like "NEW 8 hours ago".
- Fetch Metadata lists an exact title match first, so a game's chat thread no longer gets picked instead of the game.
- Fetch Metadata now tells you when a thread hides its images from your account.
- Fetching again without getting a new cover keeps the cover you already had.
- WebP covers now display.
- LewdCorner images now download, and their previews load in Fetch Metadata.
- New images appear right after Fetch Metadata, without a restart.
- The hidden browser now closes when Fetch Metadata closes.
- Long text no longer overflows in Game Properties or in the Fetch Metadata results.

## 0.9.0 - 2026-04-18

First tagged 2.0 version. Source only, no downloadable build.

### Added

- Library with folder scanning, list and grid views, search, tag filters and sorting.
- Game details with a cover and screenshot carousel, full-screen preview, notes and tags.
- Game launching with playtime tracking.
- Game Properties, including name, launch options, custom art and mods.
- Fetch Metadata from VNDB, F95Zone, LewdCorner and itch.io, with each field pickable from a different source.
- Forum logins through an embedded browser, including sites behind Cloudflare.
- Archive screen for browsing and extracting ZIP and RAR files.
- Add Game, orphan cleanup and automatic user data backups.
- Settings, right-click menus and notifications.
