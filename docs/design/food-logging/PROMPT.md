# Fuel: photo food logging, design brief

The clickable mockup is `index.html` next to this file. The data and API contract is `CONTRACT.md`.

## The job

Logging food has to take one photo and one sentence. George takes a picture and says what he knows ("2 Dave's hot chicken sliders, hot, ate half the fries"). Claude works out the rest, and he checks it before anything is saved. Restaurant food is the main case, and the restaurant's own published nutrition beats any estimate from pixels.

The reference was a Claude artifact tracker called "Fuel": calories against a target that moves with the day's training, protein, carbs and fat against targets, and a meal-by-meal table. The mockup keeps that information and redraws it in the Coach design system (`docs/design/coach-design-system.md`).

## Screens (as built in Coach Lab, iPhone and iPhone Duo)

The mockup came first. Where the build differs from it, the build is the reference.

1. **Today row.** "Calories eaten" sits with the day's rows (after Steps) as an ordinary `MarginRow`. The figure is kcal and the note is "1,285 left of 2,800". Before the first run it reads "Fuel" with the note "Set your targets". Tapping it pushes Fuel. No new tab.
2. **First run.** The questions open by themselves the first time. "Not now" stops that, and the page link still opens them. They are three steps on the device-setup pages:
   - What Fuel is for: train, lose, gain, or just track.
   - How much: calories on a day without training, protein and fat, each starting from the device's measured burn, with carbs taking the rest.
   - Anything you're training for.
3. **Fuel** (a pushed page, `.pageTitle("Fuel")`).
   - The hero figure is kcal eaten. The caption reads: semibold "Calories eaten today." then "620 left of 2,800: 2,150 base and 650 for your 6.0 mi run." then a quiet "Training for a half marathon in March."
   - Protein, Carbs and Fat are `MarginRow`s with notes like "32 g to go of 130", "Reached 130 g" (protein is a floor), or "51 g over 65".
   - Meals are newest first under a quiet heading ("Lunch, 1:05 PM · Dave's Hot Chicken"). Each food is a `MarginRow` with a note giving the amount and where the numbers came from. A row is deleted from its context menu.
   - The `ground` `Landform` shows the last 14 finished days with "Average N kcal" (only when there are at least 3 days). The `InkCapsule` is "Log food", and the quiet link is "Change targets".
   - The layout follows `PaneGeometry`, as Today does:
     - Duo open, landscape: title and figure on the left page; macros and meals on the right.
     - Duo open, portrait: the figure on the upper page; macros and meals in two columns on the lower page.
     - Folded and iPhone: one column scrolling above the pinned capsule.
4. **Log food sheet** (`SheetPages`), with Cancel and the committing verb in the sheet's own bar.
   - Compose: "Take a photo" (when there is a camera) and "Choose a photo" (up to 3), a "What you had" field, and a meal `Lens` picked from the time of day. The verb is **Estimate**.
   - Reading: the verb becomes "Estimating…" and the server's progress lines appear one by one.
   - Review ("Your meal"): "640 kcal in 4 items. Check the amounts, then log." then one row per item with a stepper; 0 marks it "Removed". "Anything off?" plus "Estimate again" re-runs the estimate with the correction. The verb is **Log**. Nothing is written before Log.
5. **Logged.** Back on Fuel, with the figures updated and the quiet link "Logged 4 items to dinner. Undo".
6. **From Coach.** Send a photo and "log it" in a chat. Coach calls `estimate_food`, shows the items and what they do to the day, and asks. Only after a yes in the next message does it call `log_food`. The server refuses a log in the same turn as the estimate.

## Design system rules that changed the reference

- Ink on canvas only. The tracker's blue, orange and amber macro bars become rows; a target overrun is said in words ("62 g over 65"), not shown in red.
- No cards, table grid, chips or uppercase labels. The tracker's MEAL / FOOD / KCAL / P / C / F table becomes `MarginRow`s grouped under meal headings.
- One capsule per screen (Log food), and sheet actions in the bar.
- The hero figure has no unit: "kcal" clipped on iPhone and the Duo, so the caption names the figure instead.
- No invented numbers in the real thing. The mockup's day and the fixtures are sample data. The mockup's Dave's figures are real ones from Dave's nutrition sheet.

## Scope cuts (not v1)

Barcode scanning, a food database, favorites, recipes, keeping photos, micronutrients, water, writing to Apple Health, editing a logged row's amount (delete and log again), earlier days on iOS, and the web page (it follows from the same API).
