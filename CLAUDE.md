# VN Pathfinder 2.0 — Claude Context

## Project Identity
- **App:** VN Pathfinder 2.0 (Flutter rewrite of 1.0 Python/Tkinter app)
- **Owner:** NikoCloud (GitHub: https://github.com/NikoCloud) — ALWAYS use NikoCloud for anything online/public
- **Repo:** https://github.com/NikoCloud/vn-pathfinder-flutter
- **Legacy repo (1.0 reference):** https://github.com/NikoCloud/VN-Pathfinder

## What This Is
A complete rewrite of VN Pathfinder (visual novel library manager) in Flutter/Dart. Goal is feature parity with 1.0, then expand. The user manages a personal adult visual novel library — this is expected and intentional.

## Tech Decisions (Already Made — Don't Re-debate)
- **Framework:** Flutter (latest stable)
- **State management:** Riverpod (StateNotifierProvider + FutureProvider)
- **Renderer:** Impeller (Vulkan on Windows)
- **Platform target:** Windows FIRST. macOS/Linux later when user has access to test. Mobile is 3.0+ scope.
- **Design source:** HTML mockup in `mockup/` folder — implement Flutter to match it
- **Embedded browser:** `webview_all` on every system, behind `AppBrowser` in `lib/services/browser/`. Its Windows part is a patched copy in `third_party/webview_all_windows` (see its `PATCHES.md`). Don't swap that back to the pub.dev package. `tool/browser_check.dart` tests it against the real browser

## Architecture
```
lib/
  main.dart
  models/         # GameGroup, GameVersion, GameStatus, UserData, etc.
  providers/      # Riverpod providers and StateNotifiers
  screens/        # Home, Library, Archive, Feed and Stats screens
  widgets/        # common/ (kit.dart controls, GameArt, ArtCard), game/ (game page), get/ (Get sheet, dock), modals
  services/       # Scanner, scraping, metadata, feed, threads, site browser, update checks, extraction, gallery, tray
  utils/          # Helpers
```

## Key 1.0 Features to Replicate (Priority Order)
1. Library tab — game list/cards, search, filter by tags, sort
2. Detail panel — metadata, image carousel, patch toggles, launch button
3. Archives tab — file list (ZIP/RAR/RPA), extract, assign as patch
4. Settings — library directory, lockdown mode, scraping toggles
5. Metadata fetch — multi-source scraper (F95Zone, LewdCorner, itch.io)
6. Patch management — .patches/ folder, enable/disable toggles, version-scoped
7. Orphan cleanup tool

## Data Model (from 1.0)
- `UserData` — top-level container, JSON persisted at `%APPDATA%\VN Pathfinder\userdata.json`
- `GameGroup` — one entry per game title, contains multiple `GameVersion` entries
- `GameVersion` — path, version string, metadata (title, dev, tags, notes, synopsis, images)
- `applied_patches` — `Dict["{base_key}::{version_str}", Dict[str, bool]]`
- Schema version: 4 (current in 1.0)

## Bug Tracker — CHECK THIS EVERY SESSION
GitHub Issues is the canonical bug tracker: https://github.com/NikoCloud/vn-pathfinder-flutter/issues

At the start of every session:
1. Run `gh issue list --repo NikoCloud/vn-pathfinder-flutter --label bug --state open`
2. Also check `BUGS.md` in the repo root — if items exist in Queue, convert them to GitHub Issues
   then clear them from BUGS.md (BUGS.md is a quick-dump scratch pad, Issues is the source of truth)
3. Work through open issues top to bottom (lowest issue number first = oldest = highest priority)
4. When fixing an issue, include `closes #N` in the commit message — GitHub auto-links and closes it
5. Add a comment to the issue before closing explaining root cause and what changed

**Labels to apply when creating issues:**
- `bug` — always add this for defects
- `enhancement` — feature requests and changes from daily use. These go in Issues too
- `regression` — if this was previously working (prevents re-introduction loops)
- `scraping` / `ui` / `crash` / `patches` / `library` / `archive` / `settings` / `performance` — area label
- `wontfix` — if closing without a code change, explain why in a comment first

The user adds issues in plain language — don't wait for precise repro steps, just investigate.

## Developer Notes
- User is NOT a Flutter/Dart developer — Claude writes all code
- User IS the designer — they provide mockups, Claude implements
- Keep commits clean and descriptive
- Never expose local Windows paths (C:\Users\<windows-user>\...) in public-facing content
- Always use NikoCloud as the identity, never the local Windows account name
- License: Apache 2.0

## Documentation
This is a release product, not a research repo. Write for the people using it.
- `README.md` — what the app does, how to get it, known issues. Keep it current with every feature change.
- `CHANGELOG.md` — every user-visible change. New work goes under Unreleased until a version ships.
- `docs/dev/BACKLOG.md` — everything promised or planned that isn't in the app. Never delete an item unless it ships or NikoCloud drops it.
- `docs/dev/` also holds developer reference: `PROGRESS.md` (phases, internals, fixes) and `KYUN.md` (design reasoning).
- Only state what the code does. Check a claim before writing it.
- Agent handoff notes never go in the repo or its docs.

## Packaging
`tool/package_windows.ps1` builds the app and writes a portable ZIP to `dist/` (gitignored), plus an installer if Inno Setup 6 is installed (`winget install JRSoftware.InnoSetup`). `-SkipBuild` packages the existing build, so it works while the app is open. The version comes from `appVersion` in `lib/services/app_update_service.dart`. `-Dev` makes a portable development build (`--dart-define=VNPF_DEV=true`) that keeps its data in `%APPDATA%\VN Pathfinder Dev` and never offers app updates, so it can run beside a released copy.

## Mockup
Located in `mockup/` folder. This is the design reference — implement Flutter to match it.
The mockup is HTML/CSS built by the user. Review it before building any screen.
