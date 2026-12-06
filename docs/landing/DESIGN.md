# Landing page design language

The marketing page in [`site/`](../../site/) borrows its taste from **linear.app**, measured with the
`extract-taste` skill (`.claude/skills/extract-taste`). The full canvas, with every value rebuilt as a
live, editable piece, is [`taste/linear-app/index.html`](../../taste/linear-app/index.html). This file is
the short version a builder needs.

**Why this source:** the app's own Quiet Instrument UI is a dark, desaturated, numbers-first instrument
panel but has no marketing surface. Linear's home page is the best-known example of that same temperament
applied to marketing: near-black, four greys of ink, hairlines, and product screenshots as the hero. The
app's real screenshots sit inside it without a clash.

## Feels

A dark instrument panel. Near-black ground, four greys of ink, hairlines you only half see, motion you
barely notice. Colour appears only as small data dots, never as fills behind text.

## Values

| Role | Value | Notes |
|---|---|---|
| Ground | `#08090a` | page |
| Panel | `#0f1011` | screenshot frames, cards |
| Ink, headings | `#f7f8f8` | never pure white |
| Ink, body | `#d0d6e0` | a cool grey, not neutral |
| Ink, secondary | `#8a8f98` | nav, paragraphs beside headings |
| Ink, labels | `#7d828b` | the source uses `#62666d`; raised to 5:1 so 11 px labels pass WCAG AA |
| Hairline | `rgba(255,255,255,.08)` at 0.5 px | 12% on frames |
| Action | `#e5e5e6` pill, `#08090a` text | hover `#fff` |
| Data dots | the app's `--d-recovery`, `--d-sleep`, `--d-hrv`, `--d-strain`, `--d-spo2` | from `apps/web/src/styles/tokens.css` (dark) |
| Sans | Inter (the source's Inter Variable) | 300–700 from Google Fonts |
| Mono | Geist Mono | swap for the licensed Berkeley Mono |
| Radius | 9999 on pills, 12 on panels, 28 on the phone frame | |
| Ease | `cubic-bezier(.25,.46,.45,.94)` | ease-out-quad |

## Rules

- Display: Inter 510 at 64/64, tracking −0.022em. Section heads 48/48. Body 15/24 at 400, −0.011em.
- Statements are two-tone at heading size: the first sentence in heading ink, the rest in secondary ink.
- Feature rows are three columns split by vertical hairlines, each under a mono `FIG 0.x` label.
- Screenshots sit in a 12 px panel with a 0.5 px inner hairline. The hero frame fades out over its last 28%.
- Hover changes colour only (100 ms). Sections fade in with an 8 px rise (600 ms); the hero dot field
  scales in with the source's `dotIn` (opacity and scale .4→1, 420 ms, 14 ms stagger). With
  `prefers-reduced-motion`, nothing moves and everything is visible.
- Avoid: saturated fills behind text, drop shadows on dark beyond one soft frame shadow, weights above 590,
  hover that moves, centred body copy.

## How it was measured

`measure.mjs site` could not run here: headless Chrome on this machine hangs on every network navigation,
even to `127.0.0.1` (confirmed with CDP and strace; no flag fixed it). The same `SETTLE` and `DIGEST`
scripts that `measure.mjs` injects were run instead, unchanged, in T3's preview browser at 1440 × 900.
`measure.mjs check` was run the same way and reported no problems. The reference capture
(`taste/linear-app/source.png`) is gitignored and stays local.

## Screenshots

App screenshots in `site/assets/` come from the real app running against a generated fixture database. See
[`site/README.md`](../../site/README.md). No real health data appears anywhere on the page.
