# Brand source

Masters and provenance for VN Pathfinder's icon set. Everything the icon chain starts from
lives here; consumption copies sit at their use sites and must be re-synced after any
regeneration.

## Files and consumers

| File | Role | Consumer |
|---|---|---|
| `vn-pathfinder-icon.svg` | master — full compass, 256 viewBox, rounded-square background `#1C2436` | source for everything below |
| `vn-pathfinder-icon-small.svg` | small-context variant (compass star, no ring ticks) | small sizes / phone icon — pairing unverified, see notes |
| `vn-pathfinder.ico` | multi-size ICO master | byte-identical to `windows/runner/resources/app_icon.ico` (Runner.rc + installer .iss) and `assets/tray_icon.ico` (pubspec) — three copies, keep in sync |
| `png/icon-{16,24,32,48,64,128,256,512,1024}.png` | raster ladder | regeneration record; no direct consumer today |
| `preview.png` | banner/preview source, **760×300** | if the target is GitHub's Social preview it wants **1280×640** — regenerate before uploading; the tracked file is the source, not the upload |

## Derived, consumed elsewhere (not tracked here)

- `native/remote_play/web/icon-192.png`, `icon-512.png`, `icon-maskable-512.png` — the phone
  page's home-screen icon (commit `d5954d1`). Verified 2026-12-07: same logo and palette as the
  master, rendered with extra safe-zone padding / resampling (hashes differ from the ladder's
  512). Regenerate from the master whenever the brand changes.
- `windows/runner/resources/app_icon.ico` and `assets/tray_icon.ico` — consumption copies of
  `brand/vn-pathfinder.ico`, byte-identical as of commit `147f00d`.

## Integration commits

- `147f00d` — the compass logo as the app and tray icon.
- `d5954d1` — the compass logo as the phone-page home-screen icon.
- `bed220d` — README restructure (the repo's front door).

## Regeneration

The svg→png→ico toolchain was not recorded with the files (unverified — fill in when Niko or
Claude says what produced them). Recipe until then: render the master at every ladder size; the
ICO is a multi-size container of the same ladder; web icons are 192/512 plus a maskable-padded
variant.

## Rules

- Edit the SVG, never the rasters. Re-derive everything below it.
- After any regeneration, re-sync the three ICO copies and the three web PNGs.
- Decide the small-variant pairing explicitly (which contexts use `*-small.svg`) the first time
  the icon is touched again, and write the answer here.
- Social preview: regenerate `preview.png` at 1280×640 and upload in repo settings; the tracked
  file stays the source.
