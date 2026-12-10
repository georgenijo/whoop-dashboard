# Fuel: photo food logging, design brief

The clickable mockup is `index.html` next to this file. The data and API contract is `CONTRACT.md`.

## The job

Logging food has to take one photo and one sentence. George takes a picture and says what he knows ("2 Dave's hot chicken sliders, hot, ate half the fries"). Claude works out the rest, and he checks it before anything is saved. Restaurant food is the main case, and the restaurant's own published nutrition beats any estimate from pixels.

The reference was a Claude artifact tracker called "Fuel": calories against a target that moves with the day's training, protein, carbs and fat against targets, and a meal-by-meal table. The mockup keeps that information and redraws it in the Coach design system (`docs/design/coach-design-system.md`).

## Screens (iPhone first)

1. **Today row.** "Eaten today" joins Sleep and Strain as an ordinary `MarginRow`: kcal as the figure, "1,635 kcal left of 2,800" as the note. Tapping it pushes Fuel. No new tab.
2. **Fuel** (pushed page, `.pageTitle("Fuel")`).
   - Hero figure: kcal eaten today. Hero caption: semibold "N kcal left today." then a quiet line saying where the target came from ("Target 2,800: your 2,150 base plus 650 burned on this morning's 6.0 mi run").
   - Rows: Protein, Carbs, Fat as `MarginRow`s with "61 g to go of 130", "Target 130 met" or "62 g over 65" notes.
   - Meals, newest first, each under a week-heading-style title ("Dinner", then "1,580 kcal at Dave's Hot Chicken, 7:42 PM"). Each food is a `MarginRow`: kcal figure, name, a macros note, then where the numbers came from. Swipe to delete.
   - A `ground` `Landform` of the last 14 finished days, with "Average N". The `InkCapsule` is "Log food".
3. **Log food sheet**, on `sheetSurface()`, with Cancel and a prominent committing verb in the sheet's own bar.
   - Capture: the photo, "Retake" and "Choose from library" text links, a "What you had" field on `ground`, and a meal `Lens` (Breakfast, Lunch, Dinner, Snack) chosen from the photo's timestamp. The verb is **Estimate**.
   - Reading: the bar says "Estimating…". Progress is one quiet line per step, in the style of Coach's "Read…" line: what's in the photo, the web search, the source found, how the note was applied.
   - Review: the title becomes the meal. A smaller hero figure (meal kcal) and a caption naming the place and the source. One row per item, each with a stepper (halves for sides), a macros note and a source note. A two-line effect on the day ("Protein reaches 134 g of 130." then calories and fat). An "Anything off?" field re-runs the estimate with the correction. The verb is **Log**. Nothing is written before Log.
4. **Logged.** Back on Fuel, figures updated, one quiet line under the date: "Logged 2 items to dinner. Undo".
5. **From Coach.** A photo and "log it" in a chat. Coach calls `log_food`, then answers with what it saved and what it means for the day, plus the logged items as rows and an "Open Fuel ›" link.

## Design system rules that changed the reference

- Ink on canvas only. The tracker's blue, orange and amber macro bars become rows; a target overrun is said in words ("62 g over 65"), not shown in red.
- No cards, table grid, chips or uppercase labels. The tracker's MEAL / FOOD / KCAL / P / C / F table becomes `MarginRow`s grouped under meal headings.
- One capsule per screen (Log food), and sheet actions in the bar.
- No invented numbers in the real thing. The mockup's day is sample data. Its Dave's figures are real ones from Dave's nutrition sheet.

## Scope cuts (not v1)

Barcode scanning, a food database, favorites, recipes, keeping photos, micronutrients, water, writing to Apple Health, and the web page (it follows from the same API).
