# Fuel: data and API contract

This is how Fuel is built: the iOS screens, the routes, and Coach's food tools. The decisions behind it are in `docs/decisions/2026-12-10-fuel-food-logging.md` and `docs/decisions/2026-12-10-fuel-in-coach.md`.

## Schema

The tables are created lazily in `openWrite()` (`apps/web/src/lib/db/connection.ts`), like the other app tables. All three carry `user_id`. They are on the `scoped.test.ts` allowlist (their reads live in `lib/db/fuel.ts`) and in the account-merge lists in `auth.ts`. The value sets are checked in code rather than with `CHECK` constraints, so adding a value never needs a table rebuild.

| Table | Key | Holds |
|---|---|---|
| `fuel_profiles` | `user_id` | The first-run answers: `goal` (`train`, `lose`, `gain`, `track`), `base_kcal` (a day without training), `protein_g`, `fat_g`, `weight_kg`, `training_for`, and `base_source` (where the base came from, e.g. "Whoop measured"). |
| `fuel_estimates` | `id` (UUID) | Every estimate, whether it came from the sheet or from Coach: `items_json`, `place`, `meal`, `date`, `eaten_at`, `note`, `origin`, and for Coach `thread_id` and `turn_id`. `logged_at` is set when the estimate is logged. Nothing in this table counts toward a day. |
| `food_entries` | `id` | One logged food. Columns: `date` (local), `eaten_at`, `meal`, `name`, `quantity`, `unit`, totals with the quantity applied (`kcal`, `protein_g`, `carbs_g`, `fat_g`), `source` (`published`, `label`, `photo_estimate`, `typed`), `source_title`, `source_url`, `confidence`, `place`, `estimate_id`, and `origin` (`sheet` or `coach`). |

## Targets (`lib/fuel/targets.ts`)

- **Calories** for a day are `base_kcal` plus the energy of that day's workouts. The workouts are the ones the Activity log counts: at least 3 minutes long, started on that local date, with HealthKit copies of another source's session dropped. Whoop energy converts at kJ ÷ 4.184.
- **Protein and fat** are the profile's grams. **Carbs** take what is left: (kcal − 4 × protein − 9 × fat) ÷ 4.
- **First-run suggestion** (`suggestFuel`), in order of preference:
  - The device's measured burn: the median of at least 5 finished days with the workout energy taken out, labelled "<Device> measured".
  - Else weight × 31, labelled "Estimated from your weight".
  - Else 2,200, labelled "A starting point".
- The goal then adjusts the base: lose −400, gain +300.
  - Protein is 1.6–2.0 g per kg of body weight, depending on the goal, or 130 g when there is no weight.
  - Fat is 27% of the base.
  - The person sees every number and can change it before saving.

## Endpoints

Every route uses `requireAuth(req)` (Bearer token, then cookie) and serves both web and iOS. Responses are `no-store`.

| Route | Does |
|---|---|
| `GET /api/fuel?date=&summary=1` | The day in the account's time zone: `profile`, `target`, `totals`, `meals` (newest first, each with its `entries`), and `history` (the last 14 finished days that have entries; days with nothing logged are left out). With no profile it also returns a `suggestion`. `summary=1` (Today's row) leaves out the history and the suggestion. |
| `GET /api/fuel/profile?goal=` | `{ profile, suggestion }` for the first-run questions. |
| `PUT /api/fuel/profile` | Saves the answers after validating them (base 1,200–6,000; protein and fat must leave room for carbs). Returns `{ profile, target }`. |
| `POST /api/fuel/estimate` | Takes multipart fields: `photo` (the sheet sends up to 3; checked and normalized the way chat images are), `note` (600 characters at most), `meal`, `eaten_at`, `date`, and for a correction `correction` + `previous`. Responds with `text/event-stream`: `reading` events (`{ line }`), then one `estimate` (`{ estimate_id, place, meal, date, eaten_at, items }`) or one `failed` (`{ reason, message }`). It writes only the `fuel_estimates` row, never an entry. Photos are held for the request and not stored. |
| `POST /api/fuel/entries` | Body: `{ date, meal, eaten_at, estimate_id?, place?, items }`, where each item carries its final `quantity` and `per_unit`. The server multiplies them out and writes every row in one transaction. Logging the same estimate again returns the rows already written (`deduped: true`). Returns `{ ids, deduped, day }`. |
| `DELETE /api/fuel/entries?estimate_id=` | Undo: deletes everything logged from one estimate. Returns `{ removed, day }`. |
| `DELETE /api/fuel/entries/:id` | Deletes one row (the row's context menu). |

## The estimator (`lib/fuel/estimate.ts`)

The estimator runs on the account's own inference: the provider and model the person chose for Coach (`resolveCoachProvider`), with that account's key or ChatGPT sign-in. It never falls back to another provider or to another account's key.

- **Claude:** one Messages call with the photos as image blocks.
  - Tools: `web_search` (`web_search_20260318`, or the older type on older models; `max_uses` 4), plus a strict client tool `submit_food_estimate`.
  - Adaptive thinking at the model's medium effort.
  - A source URL is kept only when its host appeared in a search result.
- **ChatGPT:** one Responses call with hosted `web_search` and the same strict function. A plan that refuses hosted search gets one retry without it.
- **Cursor:** unsupported. The person gets "Photo estimates run on Claude or ChatGPT…" instead of a silent switch.
- **Rules in the prompt:**
  - Prefer the restaurant's own published nutrition.
  - Search only with food and restaurant terms.
  - Use the note for counts and portions.
  - Mark something seen only in the photo as `low` confidence, with a note.
  - Never invent a URL.
- **Failures** each map to one plain sentence plus an HTTP status (`FuelInferenceError`): missing or bad key, rate limited, model unavailable, ChatGPT needs reconnecting, declined, no estimate.

## Coach tools (`lib/coach/fuel-tools.ts`)

All three are entries in the provider-neutral registry (`lib/coach/tool-registry.ts`, kit `fuel`, strict on Anthropic). Their schemas live in the pure `lib/coach/fuel-tool-schemas.ts`, and their handlers are in `runTool`. Every provider reads the registry: the Anthropic loop, ChatGPT Responses, and Cursor's MCP server. `estimate_food` and `log_food` are writes, because estimating spends the person's inference and keeps an estimate, so providers run them one at a time before reads. They add 3 to Anthropic's strict-tool count (15 of 20) and no optional or union parameters.

- `estimate_food { description, meal, date, use_photos }` estimates from the chat's photos and/or the description and records a `fuel_estimates` row with this turn's id. It logs nothing. It returns the items, `estimate_id`, and the day's totals before and after.
- `log_food { estimate_id, changes }` logs an estimate. **Ask before saving is enforced:** an estimate made in the same turn is refused with `ask_first`, so the model has to show the estimate and get a yes in a later message. `changes` carries corrected counts (0 removes an item). Logging the same estimate twice is a no-op.
- `query_food { start_date, end_date }` returns up to 31 days of targets, meals and totals, plus the profile.

## iOS

Fuel is in Coach and Coach Lab alike, with no `BuildVariant.isLab` gate (it started Lab-only). Today shows a "Calories eaten" row, which pushes the Fuel page (`Sources/Fuel/`).

- **Fuel page:** the hero figure is calories eaten. Protein, carbs and fat are margin rows, and each meal's foods are rows. The ground is the last 14 days. "Log food" is the capsule.
- **Log sheet:** add photos and/or text, then Estimate (the reading lines stream in). On review, adjust the steppers or ask again, then Log. After logging, Fuel shows Undo.
- **First run:** the first-run questions open by themselves the first time. They lay out like device setup: on the open Duo the question sits before the hinge and the answers after it.
- **Fixtures** (Debug and Lab builds only): `-COACH_UI_FIXTURES 1` serves a logged training day. `-COACH_UI_FUEL new` serves an account that has never opened Fuel.
