---
version: 1
slug: "lib-main-dart"
primary_target: "lib/main.dart"
related_targets: []
---

# Surface brief: FinTrack home

## Scope
Adaptive finance tracker home and transaction entry for Linux, Windows, and Android. Operate surface.

## Audience and job
Inferred personal finance use. Record an expense quickly, then review transactions by category and month.

## Proof and constraints
V1 includes transactions, categories, and monthly summaries. NPR is the default currency. Works offline. Data sync uses a user-owned Syncthing folder with no paid hosted service. Keep startup, rendering, storage, and sync work light for low-powered devices.

## Direction contract

**THESIS:** Date stamps make expense dates immediately scannable while the app keeps familiar finance navigation and a direct add-expense path. It refuses the generic dashboard's anonymous, interchangeable transaction rows.

**OWN-WORLD:** Deep evergreen, paper-white, soft mist green, and vermilion for meaningful marks. System typography stays crisp at small sizes. Compact date stamps mark transaction time; the signature date mark is repeated in the monthly summary. Material 3 supplies all controls, navigation, and touch behavior.

**STORY:** The user opens the app and sees the current month, an obvious add-expense action, then recent transactions with category, date, and NPR amount. They enter an expense in one focused form, save it locally, and return to the updated month summary. A sync status explains whether the shared folder is connected.

**FIRST VIEWPORT:** On phone, a compact app bar leads to the month selector and income/spending totals, followed by a full-width add-expense action and recent rows; Material 3 bottom navigation anchors Transactions, Summary, and Settings. On wider screens, the same work areas use a navigation rail and centered content column. Each transaction aligns its date stamp, category, and amount without decorative paper textures.

**FORM:** Candidate 7 of the grounded direction list; visual roll ran degraded with no catalog challengers. Chosen after the user requested a re-roll and selected Date Stamp. SEED REFERENCE: seed:b686900b9b52735a.

**FINISH:** unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
