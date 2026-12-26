# Feature Backlog

Everything VN Pathfinder has promised or planned that isn't fully in the app yet. Nothing here has been dropped. These are all candidates to build.

Checked against the code on 2026-10-31. Sources: every past version of the README, the Settings screens, the design mockup in `mockup/`, the published 1.0 feature list and the developer notes. The last README with the old roadmap is in git at `6f0f566:README.md`.

Bugs and requests from daily use are in [GitHub Issues](https://github.com/NikoCloud/vn-pathfinder-flutter/issues). Bug fixes and cleanup are tracked in `PROGRESS.md` → Phase 17. What has shipped is in `CHANGELOG.md`.

## Partly done

These are in the app, but something is still missing.

| Item | What's in | What's left |
|------|-----------|-------------|
| **Ratings** | F95Zone and VNDB ratings are saved, shown on the game page and on hover, and can be sorted and filtered | LewdCorner's Latest Updates data has `rating`, `rating_count`, `view_count` and `like_score`, but none of the 87 games checked had a rating. F95Zone's `views`, `likes` and `watched` aren't used yet |
| **Installer** | `installer/vn_pathfinder.iss` compiles through `tool/package_windows.ps1`. Install, shortcuts, launch, installing over the top and uninstalling all work, and uninstalling leaves app data alone | Those checks ran silently, so the wizard's pages still need clicking through by hand. Releases are unsigned by choice, so Windows SmartScreen warns people who download it. It doesn't check for the WebView2 Runtime |
| **Light theme** | Every screen follows the theme | The light colors haven't had a design review |

## Listed as done in older READMEs

Older READMEs marked these as finished or in the app. They aren't.

- **Accessibility.** The shared controls have labels, focus rings and keyboard use, and the app honours Windows' animation setting. Older dialogs (Settings, Properties, Fetch Metadata, Archive) haven't been through this yet.
- **Tablet and responsive layouts.** Described as a benefit of the rewrite, never built as a feature.
## Planned features

Never built.

- **Tags from every source, not just the ones a fetch ticked.** A game's tags are today the union of the sources ticked in a Fetch Metadata run (#43), and in practice VNDB usually supplies most of them: site tag lists are smaller, and F95Zone's meta-classification tags are filtered out. The Feed's tags from F95Zone, LewdCorner and Azkosel's Corner show on the game's page, and a new download starts with them when its thread has none, but they aren't saved to a game already in the library, so Library filters and tag counts don't see them. Merge every Feed item's Tags lines for a game into its tag set alongside the fetched sources, keep per-source provenance so each tag shows where it came from, and let a site's tags land without a manual fetch.

- **Mute a developer.** Muting works per game today.
- **The rest of the Archive redesign.** Cards are in. The extraction banner, queue sections and table still have the old layout, and NikoCloud has that on the back burner.
- **Clearing saved game data nothing uses.** A card whose file was deleted in Explorer stays in `.vnpf-archives` so it can be assigned again.
- **Snap Layouts on the maximize button.** The custom title bar loses the Windows 11 flyout. It needs a native hit-test change in the runner. Edge snapping and Win+Z work.
- **Discord in the Feed.** Settings shows it as Coming soon. It needs an easier setup than a personal bot token, typed channel lines and a bot invited to every server. The first version is in git at `a23b0b8`.
  - **Phase 1: follow into your own server.** Each user follows the announcement channels they care about into a server of their own, adds a bot they create there, and the app reads that server: a setup wizard, channels picked from a list, reposted embeds read with their original server, posts tied to games through the Discord links Fetch Metadata finds, polling every few minutes, off in Lockdown. Only announcement channels can be followed. Bots in the game servers themselves stay the later phase. Milestone 2.0.0-beta.5. [#51](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/51).
- **Remote play.** Play a library game on your phone while it runs on your PC. The app streams the game's window to a page the phone opens in its browser (WebRTC, always encrypted) and sends taps back as clicks, so saves never leave the PC. No outside server handles the picture, sound or input: the local network at home, Tailscale away from home if you have it, otherwise a guided router setup. Open-source, cross-platform tools wherever they exist, ready for the Linux and macOS builds. Milestone 2.0.0-beta.4. [#49](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/49). The phone launcher, trackpad and pinch zoom shipped in 2.0.0-beta.4.1. Still to come: an on-screen controller layout with two trackpads, in the trackpad's place so the hands learn one spot, chosen from a layout selector next to today's touch layout, [#77](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/77).
- **Faster View changes and fill-ins.** Changing the View takes 32 to 39 seconds for 247 games, and Fill in from game files makes frames slower while it runs. Milestone 2.0.0-beta.4.x, [#76](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/76).
- **Backend API.** Supabase plus a VNDB mirror, as a fallback when sources are down.
- **Mod manager integration.** ModDB and Nexus.
- **Community mod sharing.**
- **Localization.** Japanese, Russian and others.
- **Patch toggles on the game page.** Patches stay in Properties for now.
- **A LewdCorner tier filter in the Feed.** The data supports All, Standard, Plus, AI and AI+.
- **Follow MEGA downloads made through the MEGA desktop app.** The page hands the link straight to that app, so the browser never sees a download. Updates to a game you own already show its art. For a new game, a file landing in the library while a Get is open could be matched to that game and keep its data.
- **Search subfolders.** Several library folders shipped in 2.0.0-beta.2, with drag to reorder, downloads to the first and free space per drive. Still to do: a Search subfolders checkbox per folder, using engine signatures and a level-by-level scan (designed and tested on a real library in #13); the empty-Library nudge to turn it on; keyboard reordering (undecided); and a warning when a download is bigger than the free space. Design in [#13](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/13).
- **Statuses for games that aren't Ren'Py.** Statuses come from Ren'Py saves, so other engines stay Unplayed. [#14](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/14).
- **First run with Lockdown on.** Explain what Lockdown holds back, and read Ren'Py's own version so unversioned folders get one offline. [#15](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/15).
- **Update alerts without a saved forum link.** Looser title matching or a nudge to fetch. [#16](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/16).
- **More version formats.** Dates, seasons and episodes, build numbers, numbers in titles. [#17](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/17).
- **Large libraries.** Scan time and forum rate limits at several times the current size. [#18](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/18).
- **Update patches.** Some developers post a small "0.6 → 0.65" patch beside each full version. Download a Version… could offer it when its "from" version matches the installed one, and apply it over a copy of that version. Tracked in [#12](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/12).
- **Universal mods.** Assign's Keep the original (2.0.0-beta.2) lets one mod go to several games by hand. Only if there's demand, universal mods: one stored copy, applied to all Ren'Py games or the ones you pick, kept across version updates, with update alerts from its forum thread. [#19](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/19).
- **Duplicate installs.** The same version of a game in more than one folder shows twice in its versions and shares per-version data. Detect it, compare the copies, and let you keep one. [#21](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/21).
- **Crash log.** A rolling app log, a native crash note from the Windows runner (both crashes so far were in native code, which Dart's error hooks never see), and an unclean-exit marker. Next launch offers to view, copy or report it on GitHub, with paths and the user name replaced. Nothing is uploaded automatically. [#22](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/22).
- **Resume a stopped download.** The browser retries a dropped download by itself, 5 times, resuming only if the host allows it and otherwise starting from zero, which is costly on hosts with a daily limit. Once it gives up, the file is gone. WebView2 has `CanResume` and `Resume` on the download operation for a Resume button.
- **Staging folder.** A folder you choose on a fast drive, apart from where your games are stored. A game unpacks there so you can play it right away, then moves to storage in the background while you're doing something else, such as playing another game. It suits a library that's slow to reach, like a NAS or a hard drive, and a system with a small fast drive and plenty of slower storage. It never moves a game that's running, and an archive stays put until its game has finished moving, so a disconnected drive loses nothing. It needs a second library location (`libraryDir` is used across 11 files), a move queue that survives a crash, free-space checks, and a plan for games on a drive that's been unplugged. Play data follows the game, but custom art stores a full path and would need updating.
- **Fix wrong saved forum links.** Older auto-picks saved some links to a different game, which can affect update alerts. A check of 219 links found about seven suspects. Fetch Metadata could flag a thread whose title or developer doesn't match.
- **Small follow-ups from the beta.3 code review.** Home can go stale on FAT and exFAT drives (untested); the quick start ignores the Search subfolders switch until the full search ends; a failed Add a game extraction leaves a partial folder. [#35](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/35).
- **Version stats for Ren'Py games.** Renders, animations, words and audio counted from the game's own files, per version, and compared across versions to show how a game has grown. Words from compiled scripts and what counts as a render still need working out. [#44](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/44).
- **Screenshot gallery and manager.** The screenshots you take while playing (Ren'Py's S key): a gallery per game and across the library, kept when a version is removed, with a menu to use one as the card image, icon, background or gallery art. Milestone 2.0.0-beta.4. [#54](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/54).
- **Version progress and completion.** Progress: where your latest save is in the version's script (ready for the next version?). Completion: the share of all its lines you've read across every route, from what Ren'Py marks as seen in `persistent` (the platinum). Both compared with the version's script record (#44). Milestone 2.0.0-beta.4; its open questions get checked off during 3.x fixes, and a 3.2 would end with a readiness check. [#55](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/55).
- **Home ranked by your tags.** Updates for favourite games first; "New on the Feed" ordered by a tag score from your library (0–5 by share, boosts for favourite games, watched games and favourite tags), each game scored on its best 10 tags, with the matches shown on the card. Favourite tags, and a Stats section showing every tag's score. The Feed tab stays chronological. Milestone 2.0.0-beta.4. [#69](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/69).
- **Earlier releases: filters and the rest of the history.** The Feed's search finds older releases, but the list has no tag filter, and no site filter without a search. It only shows games whose tags were known while they were on the Feed; the ones recorded before that check existed stay out until they're checked again.
- **Feed calendar view and upcoming releases.** A month or week grid of releases, from the release history the Feed keeps since 2.0.0-beta.3.1 (`release_history.json`: every release, every site with its link and date, kept for good). An Upcoming list like GameStoryLog's, once it's known where such dates can come from. No milestone. [#45](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/45).
- **Code signing for releases (undecided).** `tool/package_windows.ps1` and `installer/vn_pathfinder.iss` have no signtool step (verified 2026-12-06), so every external download meets SmartScreen's "unknown publisher" and the in-app silent update rides on GitHub's SHA-256 alone. F95zone's own app signs with the forum's key and publishes a download-check page. The route is NikoCloud's call: most certificates show a legal name, SignPath's open-source route doesn't. Until then, a page explaining the warning and how to check a download.
- **Forum sessions stored encrypted.** The session cookies from each forum login (`siteCredentials`) are saved in plain text in `settings.json` (`settings_provider.dart:177`), while WebView2's own cookie store is DPAPI-protected, and the dev build's first-run seed copies them across too. Nothing in `lib/` reads them back (checked 2026-12-06), so the simplest fix may be to stop saving them; otherwise encrypt with DPAPI through the `ffi` dependency already in `pubspec.yaml`.
- **A watched downloads folder for new versions.** The Downloads dock only tracks this session's in-app downloads; a version a browser saves straight to Downloads stays invisible until it's moved by hand. F95zone's app watches a folder (its own or a chosen one) and offers the new versions found there. Watch a configurable folder (default Downloads) on refresh, match files to games with the Local fetch name matching, and show them as Archive cards ready to extract.
- **A warning when old saves may not carry forward.** The update flow already moves saves the old version only has, and carried-saves status is detected and tested (`test/carried_saves_status_test.dart`), but nothing warns before installing when a new version's save layout may drop old saves. At Update time, show what will be kept, moved or lost, using the detection that already runs.
- **Exclude tags from Library, Feed and Home.** Tag filters are include-only today. F95zone's app hides games carrying tags you don't want (AI CG, VN…). Add an exclude mode to the tag filter and a persisted hidden-tags list applied across Library views, the Feed and the Home tag ranking (#69).
- **Import from F95Checker, XLibrary and wLib.** F95zone's app imports those three libraries; Pathfinder has no importer — merging only fixes duplicates inside its own data. The three formats are unverified: investigate each library's export before building, and treat a partial import (titles, threads, paths) as acceptable for v1.

## Platforms

- **macOS 11+** (Intel and Apple Silicon) and **Linux** (GTK 3+), planned for RC1. The repo only has a Windows project, and `webview_windows` needs replacing with a cross-platform browser such as `flutter_inappwebview`. Linux first, since Ren'Py's standard downloads already run there; macOS last, as it needs a Mac to build on, a signing decision, and games that offer a Mac download. Order and sizes in [#7](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/7).
- **Platform layer.** The Windows-only calls behind one interface, with no change on Windows: the app data folder (`%APPDATA%` is read in 11 files), Ren'Py's save folder, opening a folder, free space, drive kind and Trash, where 7-Zip is, the in-use check, the native crash recorder, packaging and the updater. The first step of the Linux work. [#29](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/29).
- **Built-in browser for Linux and Mac.** The largest piece. It has to draw inside the app, keep a sign-in, run scripts in the page and report downloads. Needs a spike on Linux, where the options are young. A first Linux build can ship without it, as the app already works in Lockdown. [#30](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/30).
- **Start Linux and Mac builds of games.** The app only looks for an `.exe`. Linux needs the `.sh` launcher, Mac the `.app`, and unpacking has to keep the executable flag. Windows-only engines through Proton or Wine only later, if wanted. [#31](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/31).
- **Full keyboard navigation.** Every screen usable without a mouse. Good everywhere, and it gives controller support on a Steam Deck through Steam's own key mapping. [#32](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/32).
- **Deck mode.** A big-screen layout for Steam Deck, handhelds and TVs, turned on with a `--deck` launch argument or by itself when started from Steam on a Deck. For browsing and playing; managing the library stays in the normal layout. After the Linux build, its browser and keyboard navigation. [#33](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/33).
- **Add to Steam.** Put games in the Steam library as non-Steam shortcuts with their covers, so Steam's own interface starts them. A cheaper first step toward the Deck than Deck mode. Has to respect Discreet. [#34](https://github.com/NikoCloud/vn-pathfinder-flutter/issues/34).
- **iOS and Android.** Planned for 3.0 or later.
- **Cross-platform testing** once those builds exist.

## Release and community

- **Community beta testing.**
- **Talk to every provider about the app.** This is why the Feed stays neutral between sources.
- **Accessibility audit.**
- **Performance profiling.**
- **More automated tests.**
