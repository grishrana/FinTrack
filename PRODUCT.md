# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Stack

Flutter, chosen by the user for one native, performance-focused app across Linux, Windows, and Android.

## Users

Inferred: a person who wants to record and review personal finances across their Linux or Windows computer and Android phone, including on low-powered devices.

## Product Purpose

Inferred: track personal income, spending, and balances quickly, with data available offline and kept in sync across the user's devices. The user wants expense entry to take as few taps as possible.

## Capabilities and Constraints

- Required platforms: Linux, Windows, and Android.
- User requires zero-cost syncing. User selected Syncthing shared folders, with Syncthing installed on each device.
- V1 includes transactions, categories, and monthly summaries.
- Transactions support cash and online payment methods, and the app reports each method's monthly net flow.
- Monthly budgets and lent/borrowed credit records are supported; budgets use the shared event log and sync with transactions.
- Transactions can be reviewed in list or spreadsheet-style sheet view.
- Users can export the selected month or year of transactions as CSV.
- Daily summaries show starting and ending money, carrying each day's closing balance forward from the opening balance set for that month.
- In sheet view, checkboxes select rows for edit/delete actions; tapping a row opens editing.
- Transaction and credit lists can be filtered by category/person and payment mode.
- Appearance supports system, light, and dark modes.
- Users can choose an accent color and add expense categories; category lists sync through Syncthing while appearance remains device-specific.
- NPR is the default currency.
- Finance data should remain usable offline; sync should not require a paid hosted service.
- Must remain responsive on low-powered devices.
- Open decisions: account model, budget/reporting features, and data encryption expectations.

## Product Principles

- Keep transaction entry fast and the interface lightweight.
- Make the essential tracker usable without an internet connection.
- Keep the user's data in their control and avoid recurring sync costs.
- Prioritize responsiveness on low-powered hardware.
