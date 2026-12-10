# Fuel: data and API contract (proposal)

The iPhone screens, the web page that follows, and Coach's tools all depend on this. It is a proposal for review, not built yet. The open questions at the end need George's answers before implementation.

## Schema

Lazy-bootstrapped in `apps/web/src/lib/db/connection.ts` `openWrite()`, like the other app tables. It is tenant data, so every read goes through `forUser(userId)` (`lib/db/scoped.ts`).

```sql
CREATE TABLE IF NOT EXISTS food_entries (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id      INTEGER NOT NULL REFERENCES users(id),
  date         TEXT    NOT NULL,   -- local YYYY-MM-DD, same tz rule as sync.ts
  eaten_at     TEXT,               -- ISO 8601 UTC: photo time, else save time
  meal         TEXT    NOT NULL CHECK (meal IN ('breakfast','lunch','dinner','snack')),
  name         TEXT    NOT NULL,   -- "Hot slider"
  quantity     REAL    NOT NULL DEFAULT 1,   -- 2, 0.5
  unit         TEXT,               -- "slider", "regular", "cup"
  kcal         REAL    NOT NULL,   -- totals for this row, quantity applied
  protein_g    REAL    NOT NULL,
  carbs_g      REAL    NOT NULL,
  fat_g        REAL    NOT NULL,
  source       TEXT    NOT NULL CHECK (source IN ('published','label','photo_estimate','typed')),
  source_title TEXT,               -- "Dave's Hot Chicken nutrition information, rev. 3/16/26"
  source_url   TEXT,
  confidence   TEXT    CHECK (confidence IN ('high','medium','low')),
  place        TEXT,               -- "Dave's Hot Chicken", when known
  estimate_id  TEXT,               -- rows saved from one estimate; Undo deletes by it
  origin       TEXT    NOT NULL DEFAULT 'sheet' CHECK (origin IN ('sheet','coach')),
  created_at   TEXT    NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_food_entries_user_date ON food_entries(user_id, date);
```

Targets go in `user_settings` as lazy `ALTER`s: `fuel_base_kcal`, `fuel_protein_g` and `fuel_fat_g`. The proposed defaults are 2,150, 130 and 65, and George sets them in Settings → Preferences.

- **Calorie target** = `fuel_base_kcal` + the energy of the day's workouts, from the same deduplicated sessions the Activity log shows (Whoop kJ ÷ 4.184, or Garmin's kcal).
- **Carbs target** = (calorie target − 4 × protein − 9 × fat) ÷ 4. This is the split the reference tracker uses: 2,800 kcal becomes 130 g protein / 424 g carbs / 65 g fat.

## Endpoints

All of these use `requireAuth(req)`, with Bearer first and then the cookie, and one route serves both web and iOS. This follows the precedent `/api/plans` set.

### `GET /api/fuel?date=YYYY-MM-DD`

```json
{
  "date": "2026-12-10",
  "target": { "kcal": 2800, "base_kcal": 2150, "workout_kcal": 650,
              "workouts": [{ "sport": "running", "distance_mi": 6.0 }],
              "protein_g": 130, "carbs_g": 424, "fat_g": 65 },
  "totals": { "kcal": 1165, "protein_g": 69, "carbs_g": 151, "fat_g": 31 },
  "meals": [
    { "meal": "lunch", "kcal": 650, "first_eaten_at": "2026-12-10T17:45:00Z", "place": null,
      "entries": [{ "id": 41, "name": "Chicken burrito bowl", "quantity": 1, "unit": null,
                    "kcal": 650, "protein_g": 45, "carbs_g": 70, "fat_g": 20,
                    "source": "photo_estimate", "source_title": null, "confidence": "medium" }] }
  ],
  "history": [{ "date": "2026-11-26", "kcal": 2350 }]
}
```

`meals` is newest first. `history` holds the last 14 finished days that have entries, and days with nothing logged are omitted rather than sent as zeros.

### `POST /api/fuel/estimate`

The request is multipart. It carries `photo` (optional JPEG, resized on the device to a 1568 px long edge), `note` (optional text), `meal`, `date`, and `eaten_at`. At least one of `photo` or `note` must be present. A correction resends the same fields plus `correction` and the `previous` items.

The response is `text/event-stream`. Zero or more `reading` events carry a progress sentence each (`{ "line": "Found Dave's official nutrition sheet, revised Mar 16, 2026." }`). One final `estimate` event follows:

```json
{
  "estimate_id": "c0f1…",
  "place": "Dave's Hot Chicken",
  "items": [
    { "name": "Hot slider", "quantity": 2, "unit": "slider", "step": 1,
      "per_unit": { "kcal": 680, "protein_g": 31, "carbs_g": 42, "fat_g": 43 },
      "source": "published", "source_title": "Dave's Hot Chicken nutrition information, rev. 3/16/26",
      "source_url": "https://store.daveshotchicken.com/nutrition-information/",
      "confidence": "high", "note": "Mild to Reaper column" },
    { "name": "Dave's Sauce dipper cup", "quantity": 1, "unit": "1.5 oz cup", "step": 1,
      "per_unit": { "kcal": 290, "protein_g": 0, "carbs_g": 3, "fat_g": 30 },
      "source": "published", "confidence": "low", "note": "Seen in the photo; not mentioned in your note" }
  ]
}
```

This endpoint writes nothing. The photo is held only for the request and never stored.

### `POST /api/fuel/entries`

The body is `{ date, meal, eaten_at, estimate_id, origin, place, items: [...] }`, where each item carries its final `quantity` and `per_unit`. The server multiplies them out and inserts all rows in one transaction, then returns `{ ids, totals }`.

### `DELETE /api/fuel/entries/:id` and `DELETE /api/fuel/entries?estimate_id=…`

The first deletes one row (swipe). The second deletes everything saved from one estimate (Undo).

## The estimator (`apps/web/src/lib/fuel/estimate.ts`)

The estimator is one Anthropic Messages call that both endpoints and the `log_food` tool share.

- **Model:** `claude-opus-5-5`, with adaptive thinking and `output_config.effort` starting at `medium`. Tune effort against a small set of real meals before shipping. Use `fallbacks: "default"` with the `server-side-fallback-2026-07-01` beta.
- **Input:** the image as a base64 `image` block, followed by the note, meal, local time and, on a correction, the previous items plus the correction text.
- **Tools:**
  - `web_search_20260318` with a modest `max_uses` (around 3).
  - One strict client tool, `submit_food_estimate`, whose schema is the `items` shape above. It uses `strict: true` and `tool_choice: auto`, and the system prompt says to finish by calling it. Claude Opus 5.5 rejects forced `tool_choice`, so it can't be forced.
- **Streaming:** the `reading` events come from the stream. They are emitted when a web search starts and finishes, and when the result names a source.
- **Rules in the system prompt:**
  - Prefer the restaurant's own published nutrition (its site or PDF) over third-party sites.
  - Never search with anything but food and restaurant terms.
  - Use the person's note for counts and portions.
  - Include an item that is only seen in the photo at `low` confidence, with a note saying so.
  - Packaged food: read the label (`label`). Home cooking: estimate from the photo (`photo_estimate`).
  - Never invent a source URL.

## Coach tools

Both tools are added to `TOOLS` in `lib/coach/tools.ts` **and** to `COACH_MCP_TOOL_NAMES` in `coach-mcp/tool-policy.ts`. A tool that is only in one of them is invisible to the other providers (see the 2026-06-21 Plans decision).

- `query_food { start_date, end_date }` reads entries, day totals and targets.
- `log_food { description, attachment_id?, meal?, date? }` writes. It runs the estimator on the chat photo (`chat_attachments`, resolved the same way `view_chat_image` resolves it), saves with `origin = 'coach'`, and returns the saved items and the day's new totals. Like `save_workout_plan`, it dedupes identical saves within a turn. Photos sent in Coach stay with the chat, as they do today.

## Open questions

1. **Whose inference runs the estimate?** Every account brings its own inference (2026-12-09). The proposal is that v1 needs an Anthropic key: the operator's shared key, or the account's own. An account without one sees "Fuel needs an Anthropic key" with a link to Provider keys. ChatGPT Responses can do vision and web search too, so it could come later.
2. **Should Coach save first or ask first?** This proposal saves first, as `save_workout_plan` does, then states what it saved and offers to change it. The sheet is the path that asks first.
3. **Should targets come from Settings or from body data?** The proposal is three numbers in Settings, with the workout energy added automatically.
4. **What does Today show before anything is logged?** The proposal is the row with "—" and the note "Nothing logged yet", hidden from accessibility as the spec requires for placeholder figures.
