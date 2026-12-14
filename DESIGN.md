# FinTrack design

FinTrack uses the **Date Stamp** direction: compact date marks, a fresh green palette, and a focused expense-entry flow. The interface keeps the monthly balance and recent transactions visible without decorative dashboard clutter.

## Foundations

- **Color:** evergreen `#183A35` for primary actions and navigation; mist `#E8F0E9` for quiet green surfaces; paper `#FAF8F1` for the warm light canvas; ink `#182320` for primary text; muted `#65736E` for secondary text; vermilion `#D8573F` for expense emphasis. Inputs use `#F2F5F0` with `#DDE6DE` borders.
- **Dark mode:** uses Material 3 dark color roles with pale green primary, warm secondary, and a soft coral error role.
- **Typography:** platform sans-serif through Flutter's Material 3 typography. Amounts receive stronger weight and larger sizing; labels remain compact and legible.
- **Shape:** 16 px cards and primary controls, 14 px fields and chips, 11 px date stamps. Flat outlined cards avoid costly shadows.
- **Spacing:** 20 px primary content insets, 18–22 px card padding, and compact 12 px form gaps.

## Layout and behavior

- At widths below 840 px, use a bottom navigation bar and a single-column content area.
- At widths of 840 px and above, use a navigation rail and constrain the content column for readability.
- Expense entry opens directly from the primary add action; amount, category, and date are required, while note is optional.
- Transaction rows lead with a compact date stamp and amount, with category and optional note in the supporting line.
- Monthly summaries show income, spending, net, and category totals in a compact hierarchy.
- Settings presents the optional Syncthing folder connection and refresh action.
- Transaction history can switch between the compact list and a sheet: desktop uses a horizontal multi-column table, while mobile stacks transaction fields vertically without sideways panning. Rows remain editable.
- The Summary view includes monthly budget progress; the Credits view summarizes money lent and borrowed.
- Appearance can follow the system or be explicitly set to light or dark mode.
- Settings includes a hue and intensity picker for the accent color and category chips with an add action.
- Surfaces use translucent fills and fine borders for a glass-like finish without backdrop blur, keeping rendering light on low-powered devices.

## Surface tokens

The canonical implementation is in `lib/main.dart`. Avoid adding decorative eyebrow labels, oversized metric hero treatments, or unnecessary elevation; preserve the date stamp, green palette, and short expense-entry path.
