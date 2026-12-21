# Native entries, Activity and search (MAZ-73)

How the iPhone and iPad app adds, edits, deletes, finds and filters personal entries. The ledger rules themselves (amounts, splits, recurrence, stale checks) are in [native ledger rules](ledger-domain.md); the offline engine behind every save is in [native offline sync](offline-sync.md).

## Where the code is

| Piece | File | Tests |
| --- | --- | --- |
| Form rules: draft, kind switching, duplicate-submit guard, conflicts, drafts kept for later, keypad, most-used categories | `PennyDomain/Ledger/EntryEditor.swift` | `EntryEditorTests` |
| Activity filters, period totals, day groups, the shared search normalization and the local index | `PennyDomain/Ledger/ActivityFilters.swift`, `SearchText.swift` | `ActivityFiltersTests` (`foldCases` and `pendingCases` from `search-cases.json`) |
| Save flow over any workspace | `PennyData/Entries/EntryFormModel.swift` | `EntryFormModelTests` (including an offline save through `AccountWorkspace` and the fake server) |
| Server search state (MAZ-121), paging, reconciliation | `PennyData/Search/ActivitySearch.swift` | `ActivitySearchModelTests` |
| Entry sheet, keypad, pickers, More details | `PennyUI/Entries/` | `EntryFlowTests` |
| The Split view (Add entry, the shared expense form, the Inbox) | `PennyUI/Split/` | `SplitModelTests`, `EntryHandoffTests`, `PurchasePagesTextTests` |
| Inline account and category creation | The pickers present MAZ-74's `AccountFormSheet` and `CategoryFormSheet` (`PennyUI/Organize/`, the category form prefilled with the search text) and select the saved record; see [organize](organize.md) | `OrganizeFormTests`, `EntryFormModelTests` |
| Activity list, chips, search scope, filters sheet | `PennyUI/Activity/` | `EntryFlowTests` |

Previews of every card this issue owns are in `PennyUI/Entries/EntrySpecimens.swift`, named after their cards.

## Adding and editing an entry

- **Open:** the tab bar +, the iPad sidebar's Add entry, `penny://entries/new`, or the empty Activity's Add entry. Edit opens the same sheet from Activity (swipe or context menu) or from the entry detail.
- **Type:** Expense, Income or Invest. Switching type keeps the amount, name, date, account and note; the category becomes the one last chosen for that type, or its most used one. Split, trip and receipt stay in the draft but only expenses save them.
- **Amount:** on iPhone a keypad under the form (the system keyboard appears only for the name); on iPad the decimal keyboard. Up to nine whole digits and two decimals, as `Money.cents` accepts; in a ledger whose home currency has other minor units (contract 2.7.0), its decimals: none for JPY, three for KWD (`Currencies.parseAmount`, 11 digits in all). An amount split is typed in the same units, the placeholder follows them ("0", "0.000"), and an edit reopens the amounts with them. The amount shows grouped as you type, with the device's separators ("+\$3,200.00", MAZ-180; `MoneyFormat.typed`).
- **Category:** the three most used categories of the type (by their use in the latest 500 entries and the schedules) as chips, the selected one always visible, and a More chip for every category with search, New (inline) and Edit categories (opens the Categories list inside the picker, from every form that picks a category; the form behind stays as typed).
- **Date, Account, Split:** labeled rows. Accounts are labels, never balances; None is allowed. New account creates one inline and selects it. Split opens the one Split view (`SplitPage`, [below](#the-split-view)).
- **More details:** receipt (expenses only: photo or file picker, upload with progress, preview; see [native receipts](receipts.md)), repeat (new entries only), trip (expenses only) and note. Trip lists your personal trips, then, for a new expense, the shared trips you're on ("Shared · N people"): picking a shared trip hands what was typed to that trip's shared expense form, as Split's Add to does (MAZ-180). Repeating creates a schedule whose first occurrence is this entry.
- **Save:** the toolbar check, so the keyboard never covers it. It shows a spinner and can't be tapped twice; a save that succeeded never runs again. The sheet closes on success and the shell shows the toast with Undo and a success haptic.

### The Split view

Where an expense goes and how it's split is chosen in one view, `SplitPage` (`PennyUI/Split`), wherever the choice is made: Add entry's Split row and its Household row (in More details on iPhone, after Trip on iPad), the shared expense form's Household row and Edit shares, and the Inbox's purchase sheet. It has three parts:

- **Add to:** Just me, then each household and shared trip you belong to. Offered for a new expense that isn't on a personal trip, when you have a household; an edit, or an account without households, shows only the split.
- **Paid by** and the shares, for a household: Equally, Amounts or Percent, typed in the currency paid, with what's left to assign. Done stays off until they add up.
- **Just me:** All mine, Equally (a head count), Amount or Percent, with your share.

Done on Just me keeps the split on the entry. Done on a household shows the shared expense form in the same sheet, with what was typed, who paid, the shares and the currency paid carried over (`EntryHandoff`); choosing Just me there brings the personal form back, with its split. Without an amount yet, only choices that need none can be confirmed (All mine, a head count, an equal split). There is no separate Household picker and no second split sheet.

### One view per job

The same job opens the same view from every form (Add entry, the shared expense form, the Inbox's purchase sheet, the schedule form, Shortcuts settings):

| Job | View | Notes |
| --- | --- | --- |
| Where it goes and how it's split | `SplitPage` | Above. |
| Category | `EntryCategoryPickerSheet` | Edit categories opens the Categories list inside the picker; no caller handles it. |
| Exchange rate | `ExchangeRateSheet` with an `ExchangeRateSubject` (a personal entry, a shared expense in its household's currency, a captured purchase) | A rate that isn't a number is refused with the reason; the published rate can be taken back after typing one. Identifiers `screen.exchangeRate`, `exchangeRate.*` everywhere. |
| Repeat | `RepeatPicker` | Never, Weekly, Monthly, Yearly. A personal expense in another currency repeats in it (contract 2.8.0), from Add entry and from the Inbox alike; a shared expense paid in another currency than its household's can't repeat, and the form says why. |
| Receipt | The Receipt group | The attached receipt opens in the viewer, an upload can be cancelled, and a failed one retried, in the forms and on the Inbox's More details. Attach on an emailed receipt with several attachments asks which one. |

### Splits and investments

- A personal split stores only two numbers: the receipt `total` and your `share`. Every report, total and Activity row uses your share; the total is shown beside it ("−$6.40 of $12.80").
- **Equally** is a head count including you (2–100), rounded half up to the cent. **Amount** is your share as money; **Percent** is 0–100 with two decimals. A share above the total is refused.
- Editing a split entry opens it as **Amount** with your share: the ledger does not keep how the share was computed.
- Income and investments are always the full amount. An investment is a contribution (money put in), not a portfolio value; it counts against Left to spend like spending and shows in indigo, unsigned.
- A date after today is recorded now; the form says so. Income dated after today is expected (MAZ-136): it counts toward Projected, not Left to spend or Activity's Came in, until its date. Expenses and contributions dated after today count at once.

### Failures and drafts

- A refused draft (no name, zero amount, invalid split…) stays as typed and the banner says why, with an error haptic.
- A failed save (storage full, ledger still loading) keeps the draft and offers Try again.
- **Stale edit:** if the entry changed on another device after the form opened, the save is refused (`entryChangedOnAnotherDevice`); the banner offers **Review latest**, which reopens the form on the current version. If it was deleted elsewhere, the form says so and closes. A stale delete is refused the same way (`entryChangedBeforeDelete`). Nothing is overwritten.
- Removed account, category or trip: refused with the shared message naming the field to choose again.
- **Closing with changes** asks: Discard changes, Keep as draft, or Keep editing. Swipe-to-dismiss is disabled while there are changes. If something else replaces the sheet (a deep link, Settings), the draft is kept on the shell's shelf (`EntryDraftShelf`, one for a new entry and one per edited entry) and comes back with "Your unsaved entry is back" and Discard. Drafts are stored on this device per account (`<ledger file>.drafts`, written durably beside the ledger), so they survive quitting the app; they are removed with the account at sign-out and move with it on an email change. A draft whose save is still running stays on the shelf until that save succeeds, so if a deep link replaced the sheet and the save then fails, the draft comes back.
- **Offline:** saving works the same; the entry is on this device and the row says "Waiting to sync" until the server has it.

## Activity

- Recorded entries (never scheduled previews) grouped by day, newest first, each day with its net (income minus spending and contributions, your shares). The period's Spent / Came in / Invested totals sit above the list; filters and search never change them. They are recorded totals, the same as Home's for a month: income dated after today is listed (marked "Expected") but not in Came in, and the line names it apart ("$600.00 expected"; VoiceOver: "… expected income dated after today, not counted yet").
- **Filters:** kind chips (All, Expenses, Income, Investments), the period chip and the Filters sheet (month, year or all time; one day; type; category). With a type chosen, its four most used categories appear as chips with All categories. The month follows Home's month picker.
- **Shared expenses (MAZ-185):** the period's shared expenses are listed next to personal entries at your share, labelled "Shared · <household>", grouped by day like any entry. They come from `GET /api/households/projection` for the period (`?month=`, `?year=`, or nothing for all time), read when the period opens, on pull to refresh, and after a shared write. They count in Spent and in the day nets, the same as Home's projection, so a month's totals still match Home's. They follow the kind (they are expenses), period, day and category filters; a personal category matches a shared one by name, as on the web. Shared data is online-only and kept in memory for the session, never on the device: offline or when the read fails, a note says "Shared expenses aren't shown" (or "may be out of date" when an earlier answer from this session is still listed) with Retry, and personal entries list as usual. In the demo there are none.
- **Rows:** tap for the detail (a shared expense opens its household, on iPhone and iPad); swipe a personal entry for Edit and Delete (shared rows have neither: change them on the household page). Delete always asks first and offers Undo in the toast. On iPad (regular width) the list is a 400 pt column and a personal entry opens beside it, highlighted, as on the `ipad/activity` card; deleting it clears the detail. In a narrow width the detail is pushed.
- **Long ledgers:** local results render 200 rows at a time and add more as the list nears the end; the search index normalizes each row once per ledger change, and only when there is a query.

### Search

| Situation | Where results come from | Shown as |
| --- | --- | --- |
| No query | This device's ledger, with the period's shared expenses from the server | The list |
| Query, online, nothing pending, server has search v1 | `POST /api/v1/search/transactions` with the filters, `sort: date-desc`, 50 per page | "N results from your server, including similar words and meanings"; more pages load at the end of the list |
| Query with pending changes, offline, or the demo | This device: the shared normalization (accents, case, width, whitespace) and literal title/document matches only | "On this device", with the reason and what it leaves out (typo and meaning matches); shared expenses already read for the period are searched too |
| Server search failed | This device | The error with Retry, above this device's results |

- Server search is debounced (300 ms), cancels the previous request, and drops any answer for older filters, another account, or a ledger that changed since it started (a save or sync): it searches again instead (`LedgerSyncModel.reconcile`). Local rows are never mixed into server pages, and a result key appears once across pages. A shared result carries the viewer's home amounts (contract 2.7.0), so it shows and counts as the same expense does in the projection: at those amounts with what was paid, and left out when the household is in another currency and no home amounts came with it.
- The category filter is applied to server rows on the device (search v1 has no category field), so a page can hold fewer rows than its size.
- A server 404 is an ordinary search failure: the screen shows this device's results with the error, and the next query asks the server again.

## Accessibility identifiers

Screens: `screen.addEntry`, `screen.editEntry`, `screen.categoryPicker`, `screen.accountPicker`, `screen.datePicker`, `screen.split`, `screen.entryExtras`, `screen.accountForm` and `screen.categoryForm` (inline creation, see [organize](organize.md)), `screen.entryDetail`, `screen.activity`, `screen.activityFilters`.

Controls: `entryForm.{kind,amount,title,category.<id>,moreCategories,date,account,split,details,save,close,discard,keepDraft,discardDraft,restoredDraft,reviewLatest,conflict,deleted,retry,futureDate}`, `banner.saveError`, `keypad.{0-9,separator,delete}`, `categoryPicker.{<id>,new,edit,close}`, `accountPicker.{none,<id>,new}`, `datePicker.{calendar,today,yesterday,done}`, `split.{justMe,household.<id>,paidBy.<id>,mode,sharedMode,people,input,member.<id>,field.<id>,share,note,error,leftToAssign,addsUp,done,cancel,back}` (`AccessibilityID.Split`), `entryExtras.{repeat,note,trip.none,trip.<id>}`, `entryDetail.{edit,delete}`, the receipt identifiers in [native receipts](receipts.md#accessibility), `deleteEntry.{confirm,cancel}`, `activity.{filters,period,filter.<all|expense|income|investment>,category.<all|id>,totals,edit,delete,loadMore,showMore,searching,searchEmpty,searchAllMonths,clearFilters,searchError,searchRetry,scope.server,scope.device,sharedNote,sharedRetry}`, `filters.{period,month.previous,month.next,year.previous,year.next,oneDay,day,kind,category,clear,done}`, and the existing `entry.<id>` rows.

## Simulator scenarios (for MAZ-81/82)

Each runs on a clean iPhone and iPad simulator against the [full-stack test environment](../reference/test-environment.md) (real .NET and PostgreSQL), or in the demo (`PENNY_TEST_DEMO=1`) where noted.

1. **All kinds and splits:** add an expense split equally three ways, by amount and by percent; an income repeating monthly; an investment. Check the rows, the day nets and the period totals (your shares).
2. **Inline creation:** from the account picker add an account; from the category picker add a category; the draft's amount, name and note survive and the entry saves with both.
3. **Keyboard and Save:** type a long name with the keyboard up and save from the toolbar; with VoiceOver, type the amount with the keypad.
4. **Validation and retry:** save with no name, with "12.345", with a 1-person split; each banner names the field and the draft stays. Fill the disk or stop the server mid-save (fault controls), then Try again.
5. **Draft recovery:** type an entry, open a `penny://` link that replaces the sheet; reopen Add entry and see "Your unsaved entry is back".
6. **Offline save:** go offline, add and edit entries ("Waiting to sync"), search finds them "On this device"; reconnect and see them on the server.
7. **Conflicts:** open an entry for editing, change it from the web, save on iOS: "Changed on another device" → Review latest. Delete it from the web, then delete on iOS: refused.
8. **Search:** online typo and meaning queries; filters by kind, month, year and day; paging past 50 results; rename and delete an entry, then search again; reconnect after offline; switch account and server (no results from the previous one); a signed-out (401) search asks to sign in.

## Not done yet

- Category chips order by count of use; ordering by recent use is MAZ-134.
- Offline, Activity lists and searches only the shared expenses read earlier in the session (they are not stored on the device).
