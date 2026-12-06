# Motion in Penny (MAZ-287)

[Redesign cards](penny-ios/README.md) · [Visual acceptance](visual-acceptance.md) · [Redesign baseline](../reference/redesign.md) · [Demo page](motion/demo.html)

**Status: approved by the owner (2026-11-25).** This page is the reference for motion on iOS and the web. The web part is built ([Web implementation](#web-implementation)); the iOS part follows on the Mac. The cards are static (their renderer turns animation off), so they show where things end up; this page says how they get there.

To see every moment, open [motion/demo.html](motion/demo.html) in a browser straight from the checkout. It uses the kit's tokens and the timings below, and has a switch that simulates reduced motion.

## Principles

1. **Motion explains a change.** Something moves only to show what changed, where it came from or where it went: a saved row, a new total, the next month. Nothing moves for decoration. No loops except progress, no parallax, no bouncing, and the hero glow stays still.
2. **Fast, and never in the way.** Most motion lasts 150 to 250 ms. Input is never delayed: a control works the moment it's on screen, a sheet can be dismissed while it opens, and a second tap retargets the animation from where it is instead of queuing another one.
3. **Direction means something.** Earlier is to the leading edge, later to the trailing edge. Things that arrive come up from where they belong (a toast from the bottom, a drawer from its edge).
4. **One platform language each.** iOS uses SwiftUI's springs and the system's own animations for system components. The web mirrors the same timings with CSS tokens. Both read as the same app, not the same pixels.
5. **Readable while it moves.** Amounts keep tabular figures, rows never rewrap mid-animation (a column that resizes truncates its text instead), and charts keep their labels in place while bars and bands change.
6. **Felt as well as seen on iOS.** Every action the person takes that animates also plays one haptic ([Haptics](#haptics-ios)).
7. **Motion is never the only signal.** Every change it shows is also visible when it's off: the toast says "Saved", the new total is on screen, the error text names the problem.

## Tokens

Four durations and three easings. Every animation in the app uses one of them; nothing else picks its own timing.

### Durations

| Token | Value | Use it for |
| --- | --- | --- |
| `quick` | 150 ms | Small state changes in place: a press, hover, a switch, a checkbox, a chevron turning, a highlight dimming the others, a menu opening, a crossfade of a label or icon. Every exit that isn't a full screen. |
| `standard` | 250 ms | Things that change the layout or arrive: a row inserted or removed, a toast, a dialog, a disclosure expanding, the sync status changing. The default when unsure. |
| `emphasized` | 400 ms | Changes of a whole view and its numbers: a month or period change, charts moving to new values, totals counting, the web drawer and Activity's detail panel. |
| `linger` | 1000 ms | Only the fade of the "this changed" highlight on a saved row. Never for movement. |

Exits are faster than entrances: an element that leaves uses `quick` (or `standard` for a whole view), because the person's attention has already moved on.

### Easings

| Token | CSS | SwiftUI | Use it for |
| --- | --- | --- | --- |
| `standard` | `cubic-bezier(0.2, 0, 0, 1)` | `.snappy(duration:)` | Anything that enters or moves to a new place. Starts fast, settles gently. |
| `exit` | `cubic-bezier(0.4, 0, 1, 1)` | `.easeIn(duration:)` | Anything that leaves the screen. |
| `linear` | `linear` | `.linear(duration:)` | Progress (the spinner) and the highlight fade. Nothing that moves. |

On iOS, `standard` is a spring: `.snappy` has no overshoot you can see at these durations, and a spring keeps the velocity when it's retargeted, which a curve doesn't. Interactive gestures (dragging a sheet, swiping a row) follow the finger and are the system's own.

### Distances

Movement is short: things slide a little and fade, they don't travel across the screen.

| Token | Value | Use it for |
| --- | --- | --- |
| `nudge` | 8 pt | A row or toast arriving, a menu opening |
| `shift` | 24 pt | A month's content sliding in, the detail panel arriving |
| `shake` | 6 pt | The refused-field shake, each way |
| `press` | scale 0.97 | A pressed custom button or row |

## Moments

Each moment names what moves, how, and for how long. "Reduced" is the behavior with Reduce Motion on iOS or `prefers-reduced-motion: reduce` on the web (see [Reduced motion](#reduced-motion)).

### 1. Saving

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **New row in Recent (Home) and Activity** | The rows below make room (height grows from 0), and the new row fades in while rising `nudge`. Then its background shows `tint-soft` and fades it out, so you can see which row is new. | `standard` + `standard` easing; highlight fade `linger`, `linear` | Rows make room at once; the row fades in (`quick`). The highlight stays, it isn't motion. |
| **Edited row** | If its place in the list changes (a new date or amount), it moves there, and the rows it passes shift with it. The changed text crossfades. Then the same highlight. | `standard` | It's at its new place at once; text crossfades (`quick`). Highlight as above. |
| **Saved toast** | Rises `nudge` from the bottom edge with a fade. Leaves with a fade and drops `nudge`. Its timeout and Undo are unchanged. | in `standard`, out `quick` + `exit` | Fades in and out (`quick`), no movement. |
| **Totals** (the Left to spend hero, the flow card's spent / invested / left, came in / went out / left over, a household's balance) | The number counts from the old value to the new one, digit by digit, with tabular figures so its width doesn't jitter. The flow card's bar segments move to their new widths together. | `emphasized`, `standard` easing | The new number and widths appear at once. |

Assistive technology always hears the final value only, once: VoiceOver and `aria-live` don't read the intermediate numbers.

### 2. Month and period changes

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **The month's content** (Home, Activity, Insights, a household's month) | The old content fades out. The new content fades in while sliding `shift` from the side it comes from: an earlier month enters from the leading edge (moving right), a later one from the trailing edge. Right-to-left layouts mirror it. The month control itself doesn't move; its label crossfades. | out `quick`; in `emphasized`, `standard` easing | Crossfade (`quick`), no slide. |
| **The money flow (Sankey)** | Bands and nodes move and resize from their old values to the new ones; a band that appears grows from zero width, one that disappears shrinks to zero. Labels crossfade. | `emphasized` | Crossfade to the new diagram (`quick`). |
| **By category and Insights bars, the donut** | Each bar's length and each donut segment's angle moves to its new value. Categories that join or leave fade. The list reorders with the row move from Lists. | `emphasized` | New values at once; reordering happens at once. |
| **Daily spending (iPad and web Home)** | Bars grow or shrink to their new heights. | `emphasized` | New heights at once. |

Stepping quickly through months never queues animations: each change starts from wherever the last one is. The content is interactive during the whole animation.

### 3. Lists

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **Insert** (sync brings a row, Undo restores one) | As the new row in Saving, without the highlight unless the person made the change. | `standard` | Rows make room at once; the row fades in (`quick`). |
| **Delete** | The row fades out, then the space closes. On iOS a swipe-to-delete is the system's own. | `standard`, `exit` easing | The row fades out (`quick`); the space closes at once. |
| **Bulk actions in Activity** (delete selected, change category or account) | All affected rows animate together, with no stagger, so 50 rows take as long as one. Rows that move to another day's group move there. Day totals count to their new values (`emphasized`). | `standard` | As Delete and Insert reduced; totals at once. |
| **Undo** | Restored rows come back with the Insert motion at their old places. | `standard` | As Insert reduced. |
| **Selection** (Activity's checkboxes, the selection bar) | The checkbox fills; the selection bar rises `nudge` from the bottom. | checkbox `quick`; bar `standard` | Checkbox fills at once; the bar fades in (`quick`). |

### 4. Sheets, menus and disclosures

System components keep the system's motion and are never restyled: iOS sheets and their detents, `Menu`, pickers, `confirmationDialog`, alerts, popovers and the keyboard. The rows below are the parts Penny draws itself, and the web.

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **Web dialog** (add entry, confirmations, the category picker) | The scrim fades in. The panel fades in while rising `nudge` (from the bottom edge on narrow screens, where it's a sheet: it slides up its own height). Closing is the reverse, faster. | in `standard`; out `quick` + `exit` | Scrim and panel fade (`quick`). |
| **Web drawer** (`dialog__panel--drawer`) | Slides in from the trailing edge, its full width; the scrim fades. | in `emphasized`; out `standard` + `exit` | Fades (`quick`). |
| **Web menus and popovers** (the category menu, account and household pickers, the row menu) | Fade in while scaling from 0.97 at the edge they open from. | in `quick`; out `quick` + `exit` | Fade (`quick`). |
| **Disclosures** ("Show as a table", Entry details' extras, Activity's filters) | The chevron turns. The content's height grows and the content fades in; collapsing is the reverse. | chevron `quick`; height `standard` | Chevron turns at once; content appears at once. |
| **Penny's own confirmations on iOS** (`Confirmations.swift`) | As the web dialog. | `standard` | Fade (`quick`). |

### 5. Feedback

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **Press** | Custom buttons, rows and chips scale to `press` while held and back on release. System button styles on iOS keep their own press. | `quick` | Opacity dims to 0.7 instead of scaling. |
| **Refused field** (a save the rules refuse: no amount, no category) | The field shakes horizontally: three swings of `shake`, settling at rest. The haptic `.error` (iOS) fires with it. The error text and red outline appear at once. | 300 ms in total (two `quick`s), `standard` easing | No shake. The error text, outline and haptic stay. |
| **Sync status** (pending, syncing, synced, couldn't sync) | The icon and text crossfade. Syncing shows the system spinner (iOS `ProgressView`, the web's existing spinner at 800 ms per turn). The offline and couldn't-sync banners slide down `nudge` and fade in. | crossfade `standard`; banner `standard` | Crossfade `quick`; the banner fades in. The spinner keeps turning: it's progress, not movement through space. |
| **Switches, segmented controls** | The system's own on iOS. On the web, the thumb or the selection slides to its place. | `quick` | Jumps to its place. |

### 6. Navigation

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **iPad sidebar** (`NavigationSplitView`) | The system's own show and hide, started with `withAnimation(.snappy)` when Penny changes the column visibility. | system | System (it follows Reduce Motion). |
| **Web Activity detail panel** | Opening, it fades in while sliding `shift` from the trailing edge, and the list narrows with it. Selecting another entry crossfades the panel's content without moving it. Closing reverses, faster. | open `emphasized`; switch `quick`; close `standard` + `exit` | Fades (`quick`); the list narrows at once. |
| **Tabs and sidebar destinations** | No transition: a tab or a sidebar item changes the view at once, as iOS tab bars do. | — | — |
| **Pushed screens on iOS** | The system's navigation push. | system | System. |
| **Web routes** | No page transition. | — | — |

### 7. Monthly recap and year in review (MAZ-292)

The recap, its banner, the year in review and the share card ([cards](visual-acceptance.md#cards-monthly-recap-and-year-in-review-maz-292-2026-11-26)) use the tokens above and nothing of their own. The Haptic column repeats the [Haptics](#haptics-ios) table.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Recap banner arriving** (Home and Insights, the first 7 days of a month; the January year-in-review banner) | Shown with the screen when the recap is already known. When it's known only after the screen is up (the month's ledger finishes loading), the content below makes room (height grows from 0) and the banner fades in while sliding down `nudge`, as the offline banner does. | `standard`, `standard` easing | Room is made at once; the banner fades in (`quick`). | None: it arrives on its own. |
| **Recap banner dismissed** (its close button) | The banner fades out, then the space closes and the content below moves up, as a deleted row. It doesn't come back that month. | fade `quick` + `exit`; space `standard` | Fades out (`quick`); the space closes at once. | `.impact(weight: .light)` |
| **Opening the recap or the year in review** (the banner, the Recap button, the Insights card) | iOS: the system's navigation push for the recap, the system's full-screen cover for the year in review. Web: a route, with no transition. | system | System. | `.selection` |
| **Totals counting up** (the recap's spent, came in, invested and left over; the year's total; the counts on the year's pages: days away, shared expenses, days without spending, expenses recorded) | The first time a recap or a page appears, each number counts from 0 to its value; changing the recap's month counts from the old value to the new one (as Totals in Saving). Tabular figures, so widths don't jitter. Assistive technology hears the final value only. | `emphasized`, `standard` easing | The final number at once. | None: it follows the action that showed it. |
| **Category bars filling** (the recap's comparison bars, the flow bar, the year's category bars, Who paid bars and the busiest-month columns) | The first time they appear, every bar grows from zero to its length together, with no stagger, so a long list takes as long as one bar. Changing the month moves them to their new values (as the Insights bars). A "New" or "No September to compare with" label fades in with them. | `emphasized`, `standard` easing | Final lengths at once. | None. |
| **Year-in-review paging** (iPhone: a tap on the trailing or leading side, or a swipe) | The current page fades out; the next fades in while sliding `shift` from the trailing edge (the previous page from the leading edge; right-to-left mirrors it). A swipe follows the finger, as the system's paging does. The progress segment for the new page fills. Pages never advance on their own. Each page's totals count and its bars fill as above. The web shows the year on one page, so it has no paging. | out `quick`; in `emphasized`; segment `standard` | Crossfade (`quick`); segments change at once. | `.selection` on each page change |
| **Building the share card** (Share your year) | iOS: the system sheet; web: the dialog's motion. The image is made on the device as the sheet opens; until it's ready, a placeholder of the same size shows the system spinner, then the image crossfades in. Turning "Show amounts and names" on or off crossfades the image to the other version in place: same size, nothing moves. | sheet: system or `standard`; image `quick` | Sheet as reduced Sheets; the image swaps with a `quick` fade. | `.impact(weight: .light)` when the sheet opens; the switch plays the system's `.selection` |
| **Sharing the card** (Share… on iOS; Copy image or Download on the web) | iOS: the system share sheet, with its own motion. Web: Copy image shows the saved toast "Image copied"; Download is the browser's own. | system; toast as Saving | System; toast as reduced Saving. | `.impact(weight: .light)` when the share sheet opens; `.success` when the share completes (not when it's cancelled) |
## Recurring suggestions and renewal reminders (MAZ-290)

The [MAZ-290 cards](visual-acceptance.md#drafted-cards-recurring-suggestions-and-renewal-reminders-maz-290-2026-11-26) add four moments. Each one reuses a moment above, with the same tokens; nothing gets its own timing. A row never travels across the screen: when a suggestion becomes a schedule, it leaves Suggested and the schedule arrives in its group, so the movement stays short.

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **A suggestion appears** (Recurring is open when a save or a sync finds a new one) | As Lists › Insert: the rows below make room and the suggestion fades in, rising `nudge`, with no highlight, because the person didn't add it. When it's the first one, the Suggested header and its footer arrive with it. When Recurring opens with suggestions already there, they're part of the view and don't animate. | `standard` | Rows make room at once, and the suggestion fades in (`quick`). |
| **Make it a schedule opens the form** | iOS: the system sheet. Web: the dialog's motion (Sheets › Web dialog). On the iPad, selecting a suggestion crossfades the detail pane's content, like switching entries in the web Activity detail panel. | system; web in `standard`, out `quick` + `exit`; iPad `quick` | System sheet; web and iPad fade (`quick`). |
| **Accept: save the filled-in form** (the row moves into the schedules list) | The form closes as any sheet or dialog does. The suggestion leaves Suggested with the Lists › Delete motion. The new schedule arrives in its group (Income, Expenses or Investments) with the Saving › New row motion, including the `tint-soft` highlight, so you can see where it went. When it was the last suggestion, the Suggested header and footer collapse with it. Both happen together, with no stagger. | leave `standard` + `exit`; arrive `standard`; highlight `linger`, `linear` | The suggestion fades out and the schedule fades in (`quick`); the space closes and opens at once. The highlight stays. |
| **Cancel the form** | Nothing in the list moves: the suggestion stays where it was. | — | — |
| **Dismiss** | The suggestion leaves with the Lists › Delete motion, and the toast rises as Saving › Saved toast. | row `standard` + `exit`; toast in `standard`, out `quick` + `exit` | The row fades out (`quick`) and the space closes at once; the toast fades in and out (`quick`). |
| **Undo the dismissal** | The suggestion comes back at its old place with the Lists › Undo motion, and the toast leaves. | `standard` | As Insert reduced. |
| **"Renews soon" appears** (the day a yearly schedule enters its 7-day window, or after an edit moves its date into it) | The tag fades in while the row's subtitle text crossfades to "renews …". The row doesn't change its height, because the tag already has its place beside the name. When the date passes, the tag fades out (`quick`). Nobody acted, so there's no highlight. | `quick` | Same: a crossfade is allowed under Reduce Motion. |
| **Reminder switches** (Remind me before it renews, Show name and amount) | The system's own switch. Turning on the reminder for the first time shows the system's notification permission alert. | system | System. |

The reminder itself is a system notification, so iOS animates it. The cards' renderer turns animation off, so the cards show where each moment ends.

Haptics (iOS), one per action, from the [Haptics](#haptics-ios) table:

| Action | Haptic |
| --- | --- |
| Make it a schedule (opens the filled-in form) | `.impact(weight: .light)`, as opening any sheet |
| Save the filled-in form (accept) | `.success`, as any save |
| Dismiss a suggestion | `.impact(weight: .light)` |
| Undo the dismissal | `.impact(weight: .light)`, as any Undo |
| Select a suggestion on the iPad | `.selection`, as opening an entry in the detail column |
| A suggestion appears, or "Renews soon" appears | None: Penny did it, not the person |
| The reminder switches | The system switch's own |

Haptics stay under Reduce Motion, as everywhere else.

## Entries in several currencies (MAZ-151)

The [MAZ-270 cards](visual-acceptance.md#drafted-cards-entries-and-shared-trips-in-several-currencies-maz-270-2026-11-26) add the moments below. Each one reuses a moment above, with the same tokens; nothing gets its own timing. Money that Penny recalculates (a converted amount, a balance) updates the way Totals do; text that only changes its wording crossfades.

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **The converted amount as you type** ("≈ $124.20 CAD" under the amount) | Each keystroke shows the new converted amount at once, with tabular figures so its width doesn't jitter. It doesn't count digit by digit like Totals: typing is already the animation, and a count would lag behind the keys. | — | Same. |
| **The currency changes** (a pick in the picker or the web menu) | The picker closes as any sheet or menu does. The amount keeps its digits and its symbol crossfades (€ to ¥); digits beyond the new currency's minor units are dropped at once (JPY has none). The chip's code, the converted amount and the Rate row crossfade to the new currency's. | sheet: system; web menu out `quick` + `exit`; crossfade `quick` | Same: crossfades are allowed under Reduce Motion. |
| **The rate arrives or refreshes** (the form looks up the rate for a new date or currency; a provisional rate is replaced on sync while the form or a list is open) | The Rate row's text crossfades to the new rate and source, and the converted amount counts to its new value as Totals. While the lookup runs, the row keeps the old rate dimmed to 0.5 opacity, with no spinner: it's quick and the old rate is still a fair guess. In lists, a row whose amount changes uses the Edited row motion **without** the highlight: Penny made the change, not the person. | crossfade `standard`; amount `emphasized` | Text crossfades (`quick`); the new amount appears at once. |
| **The Provisional tag** (appears when a rate is provisional; leaves when sync brings the day's rate) | The tag and the note under the Rate row fade in, and fade out when the rate is final. The row keeps its height: the tag sits on the source line that's already there. The note's line opens and closes with the Disclosures height motion. | `quick`; note height `standard` | The tag fades (`quick`); the note appears and goes at once. |
| **Edit the rate** (the Exchange rate sheet on iOS, the inline field on the web) | iOS: the system sheet, at its medium detent. Web: the Rate row's value swaps to the field with a `quick` crossfade. As you type, "converts to" follows each keystroke as above. On Done, the sheet closes, the **Edited** tag fades in and the form's converted amount counts to its new value as Totals. **Use the published rate** does the same in reverse, and the tag fades out. | system; web `quick`; amount `emphasized` | System sheet; web crossfade (`quick`); the amount appears at once. |
| **Rate to enter** (rates off: Save disabled until there's a rate) | Saving without a rate is refused with the Refused field shake on the Rate row, as for a missing amount. Picking the suggested last rate fills the field with a `quick` crossfade. | as Refused field | No shake; the error text and outline stay. |
| **Settle in another currency** (a trip's Balances, Settle in EUR) | The menu or picker opens and closes as any. Every balance and suggested payment counts to its value in the new currency as Totals, all together with no stagger; the currency symbols crossfade. Suggested payments that change who pays whom leave and arrive with the Lists › Delete and Insert motions. | `emphasized`; rows `standard` | New values and rows at once. |
| **The trip form's currency row** | The system's own picker on iOS; Web menus and popovers on the web. | system; `quick` | System; fade (`quick`). |
| **Rates in Settings** (Latest rates updates after a fetch) | The date crossfades. | `quick` | Same. |

The cards' renderer turns animation off, so the cards show where each moment ends.

Haptics (iOS), one per action, from the [Haptics](#haptics-ios) table:

| Action | Haptic |
| --- | --- |
| Open the currency picker or the Exchange rate sheet | `.impact(weight: .light)`, as opening any sheet |
| Pick a currency (in the picker, or Settle in on a trip) | `.selection` |
| Done on an edited rate, or Use the published rate | `.selection`; the entry's own save stays `.success` |
| Save refused for a missing rate (rates off) | `.error`, as any refused save |
| Typing an amount or a rate | None: the keyboard's own |
| A rate arrives, refreshes or stops being provisional | None: Penny did it, not the person |

Haptics stay under Reduce Motion, as everywhere else.

## Recurring rules in another currency (MAZ-151)

The [recurring-currency cards](visual-acceptance.md#drafted-cards-recurring-rules-in-another-currency-maz-151-2026-11-28) reuse the [entries in several currencies](#entries-in-several-currencies-maz-151) moments on the schedule form, with the same tokens and haptics. Nothing new gets its own timing.

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **The rule's currency changes** (the Currency row's picker on iOS, the menu beside the amount on the web) | As **The currency changes** on the entry form: the picker or menu closes, the amount keeps its digits and its symbol crossfades (US$ to €), digits beyond the new currency's minor units are dropped at once, and the "≈ $15.10 CAD at today's rate" line crossfades to the new currency. Picking the home currency fades the approximate line and the Rate row out, and the rows below close up with the Disclosures height motion; picking another currency again fades them in. | sheet: system; web menu out `quick` + `exit`; crossfade `quick`; height `standard` | Crossfades (`quick`); the rows appear and go at once. |
| **The amount at today's rate as you type** | As on the entry form: each keystroke shows the new amount at once, with tabular figures, and no count. | — | Same. |
| **Today's rate arrives or refreshes** while the form or Recurring is open | The approximate amount counts to its new value as Totals; on Recurring, the row's "≈ … today" line does the same without the Edited highlight, since Penny made the change. | `emphasized` | The new amount appears at once. |
| **A recorded entry in another currency** (the rule records its next entry) | No new motion: the entry arrives in Recent and Activity as any recurring entry, with its own date's rate. | — | — |

Haptics (iOS): picking the rule's currency plays `.selection`, as in the entry form's picker; saving the schedule stays `.success`. Nothing else plays one.

## Apple Pay purchases in the Inbox (MAZ-291)

The [MAZ-291 cards](visual-acceptance.md#drafted-cards-apple-pay-purchases-in-the-inbox-and-siri-maz-291-2026-11-27) add the moments below. Each one reuses a moment above, with the same tokens; nothing gets its own timing. Capture itself has no Penny motion at all: the Shortcuts automation runs in the background and the only thing on screen is the system's own Shortcuts banner.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **A capture arrives in the Inbox** (the Inbox is open when a capture is saved on this iPhone, or a sync brings one from another device or an emailed receipt) | As Lists › Insert, at the top of its section (Purchases or Emailed receipts), with no highlight, because the person didn't add it from here. A first item makes its section header arrive with it; the empty state crossfades to the list. When the Inbox opens with items already there, they're part of the view and don't animate. | `standard`; empty state `quick` | Rows make room at once and the item fades in (`quick`). | None: it arrives on its own. |
| **Not synced yet → synced** (the draft uploads) | The tag fades out; the row keeps its height while the tag's line closes with the Disclosures height motion. | `quick`; height `standard` | The tag fades (`quick`); the line closes at once. | None. |
| **Open a purchase** (tap a row; Review on the web) | iOS: the system sheet. iPad: the detail pane crossfades its content, as selecting a suggestion on Recurring. Web: the dialog's motion (Sheets › Web dialog). | system; iPad `quick`; web in `standard`, out `quick` + `exit` | System sheet; iPad and web fade (`quick`). | `.impact(weight: .light)`, as opening any sheet; `.selection` on the iPad |
| **Triage: Add** (Add expense, or Add to a household or trip) | The sheet or dialog closes as any. The purchase leaves the Inbox with Lists › Delete; the new entry plays Saving (its row, the saved toast with Undo, the totals). When it was the last purchase, the Purchases header collapses with it. | leave `standard` + `exit`; Saving's tokens | As Delete and Saving reduced. | `.success`, as any save |
| **Split chosen** (Just me, a household or a trip) | iOS: the row's checkmark moves and the "In Apartment" section opens with the Disclosures height motion; the button's label crossfades. Web: Web menus and popovers, then the same. | `quick`; height `standard` | Checkmark and section at once; label crossfade (`quick`). | `.selection` |
| **Discard** (the sheet's button, a swipe, or the web row action) | The row leaves with Lists › Delete and the toast rises as Saving › Saved toast, with Undo. No confirmation. Undo brings it back with Lists › Undo. A full swipe is the system's own. | row `standard` + `exit`; toast in `standard`, out `quick` + `exit` | The row fades out (`quick`); the space closes at once; the toast fades. | `.impact(weight: .light)`; Undo `.impact(weight: .light)` |
| **Match: Attach to this** | The sheet closes. The purchase leaves with Lists › Delete; a receipt it was attached to leaves Emailed receipts the same way, together, no stagger. Attaching to a receipt saves an entry (Saving, with the toast "Added with the receipt"); attaching to an existing entry saves nothing new: the toast "Attached to Coffee" with Undo, and the entry, if visible in a list, plays Edited row without the highlight. | `standard` + `exit`; toast as Saving | As Delete and Saving reduced. | `.success` |
| **Add all** | The confirmation opens as any sheet or dialog. On Add, every added purchase leaves at once with Lists › Bulk actions (all together, no stagger), the matched ones stay where they are, and one saved toast says "3 expenses added" with Undo, which restores them all. Totals count once. | `standard`; totals `emphasized` | As Bulk actions reduced. | One `.success`, however many |
| **The count changes** (Home's Inbox row, the iPad and web sidebar item; the app icon is the system's) | The number crossfades to the new value, tabular figures so the badge's width changes only when the digit count does; the capsule resizes with it. The Home row appears or leaves with Lists › Insert and Delete when the count goes from 0 or to 0. It never bounces or pulses: a waiting purchase isn't urgent. | `quick`; row `standard` | Crossfade (`quick`); the row appears and goes at once. | None: the count follows another action, or changes on its own. |
| **Settings › Shortcuts and the card list** (add, edit, remove a card) | Settings navigation is the system's push. Adding a card inserts its row with Saving's New row motion (with the highlight); a removed card leaves with Lists › Delete after its sheet closes. A "Set up" row that becomes a mapped card moves into place in the same list (Insert and Delete together). | as Saving and Lists | As their reduced motion. | `.success` on save; `.impact(weight: .medium)` on remove |
| **Reminder switches** (Purchases to review, Show merchants and amounts) | The system's own switch. Turning on the reminder the first time shows the system's notification permission alert; Show merchants and amounts appears below it with the Disclosures height motion. | system; height `standard` | System; the row appears at once. | The system switch's own |
| **Siri's snippet** (added, or refused) | The system's Siri and App Intents presentation. Undo in the snippet removes the entry with no motion of Penny's (the app may not be on screen). | system | System. | System |

The reminder is a system notification, so iOS animates it. The cards' renderer turns animation off, so the cards show where each moment ends.

## Purchase pages and the Add expense control (MAZ-291)

The [second set of MAZ-291 cards](visual-acceptance.md#drafted-cards-the-purchase-sheets-pages-and-the-add-expense-control-maz-291-2026-11-28) adds the purchase sheet's Split and "Receipt, repeat, trip" pages, the Done list, the Add expense control and Spotlight. Each moment reuses one above, with the same tokens; nothing gets its own timing.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Open Split or "Receipt, repeat, trip"** (the purchase sheet's row) | iPhone: the system's navigation push inside the sheet, and back with the back button or Done. iPad: the system form sheet opens over the Inbox, as add entry does there. Web: the dialog's right column swaps its content in place (the dialog doesn't move or resize). | iPhone and iPad system; web `quick` | System; the web fades (`quick`). | `.selection`, as opening any pushed screen; `.impact(weight: .light)` for the iPad sheet |
| **Pick where it goes** (Just me, a household or a trip) | The checkmark moves to the row. Paid by and the shares follow the new people: rows that join or leave use Lists › Insert and Delete, together, no stagger. The footer's sentence crossfades. Back on the purchase sheet, the Split row's value and the button's label ("Add to Lisbon") crossfade. | checkmark and text `quick`; rows `standard` | Checkmark and rows at once; text crossfades (`quick`). | `.selection` |
| **Paid by, the split method, and Just me's head count** | Paid by: the selected pill's fill crossfades to the new one. The method is the system's segmented control. The share rows keep their places; their values crossfade, and the amount fields appear in place of the values (Amounts, Percent) with a `quick` crossfade. Under Just me, People, including you is the system stepper, and each step counts your share to its new value. Your share counts to its new value as Saving › Totals. | `quick`; your share `emphasized` | Crossfades (`quick`); your share at once. | `.selection` (the segmented control's own) |
| **Shares that don't add up** (typing an amount or a percent) | Values update as you type, with no counting. The "left to assign" banner opens with the Disclosures height motion the first time the shares stop adding up, and its text changes in place after that; it closes the same way when they add up. Done (iPhone, iPad) or Add to Lisbon (web) turns off and on with a `quick` crossfade. Nothing shakes: the button is off, so there's no refused save. | banner height `standard`; text and button `quick` | Banner and button at once. | None while typing; none when it adds up (it isn't a save). |
| **Attach a receipt** | Photo and File or PDF open the system pickers. From Inbox opens as a stacked sheet (Sheets); Attach closes it, and the receipt row inserts above the buttons with Lists › Insert, without the highlight. Removing it (×) is Lists › Delete. | system; sheet as Sheets; row `standard` | System; the row appears and goes at once. | `.impact(weight: .light)` for the sheet; `.selection` on Attach and remove |
| **Repeat** | The system's segmented control. Every and Next open below with the Disclosures height motion when a cadence is picked, and close on Never; Next's date crossfades when the cadence changes. | height `standard`; date `quick` | At once; the date crossfades (`quick`). | `.selection` (the segmented control's own) |
| **Trip** | The checkmark moves. | `quick` | At once. | `.selection` |
| **Done** (To review / Done) | The segmented control is the system's; the list crossfades to the other one, as any filter. A purchase that's added leaves To review with Lists › Delete and appears in Done the next time it's shown, already in place. Putting one back in To review (reopen) is Lists › Undo. | list `quick`; rows as Lists | Crossfade (`quick`); rows at once. | `.selection`; reopen `.impact(weight: .light)` |
| **The Add expense control** (Control Center, Lock Screen, Action button) | The system's control press. Penny opens (after Face ID when the iPhone is locked) and shows quick add with Sheets › open, over whatever was on screen: no splash and no extra motion. If a sheet is already open, quick add replaces it with the system's sheet dismiss and present. | system; sheet as Sheets | System; the sheet fades in (`quick`). | The system's own: Penny adds none, so the press isn't felt twice. |
| **Spotlight and the App Shortcut tile** | The system's Spotlight and App Intents presentation: the questions ("What did you buy?", "How much was it?") and the result snippet are Siri's, as in the Siri row above. | system | System. | System |

The cards' renderer turns animation off, so the cards show where each moment ends.

## The web's Receipt, repeat, trip for a purchase (MAZ-291)

The [web's Receipt, repeat, trip cards](visual-acceptance.md#drafted-cards-the-webs-receipt-repeat-trip-and-the-inbox-follow-ups-maz-291-2026-11-29) reuse the moments of [Purchase pages and the Add expense control](#purchase-pages-and-the-add-expense-control-maz-291) and the web dialog, with the same tokens. Nothing gets its own timing.

| What | Motion | Token | Reduced |
| --- | --- | --- | --- |
| **Open "Receipt, repeat, trip"** from the purchase dialog | Desktop: as **Open Split** on the web: the dialog's right column swaps its content in place, the dialog doesn't move or resize, and the row's open fill crossfades onto "Receipt, repeat, trip" in the left column. Phone width: the page replaces the purchase sheet's content, fading in while sliding `shift` from the trailing edge; back (‹ or the check) is the reverse from the leading edge. | desktop `quick`; phone in `emphasized`, out `quick` + `exit` | Crossfade (`quick`), no slide. |
| **Drop a receipt** (desktop) | While a file is dragged over the dialog, the drop zone's dashed border turns copper and its fill crossfades to the tint; dropping inserts the receipt row in its place with Lists › Insert, without the highlight. Removing it (×) is Lists › Delete. | border and fill `quick`; row `standard` | At once. |
| **Attach an emailed receipt** (From Inbox) | Desktop: Attach turns the row into the attached receipt in place (crossfade), and the other Inbox rows stay. Phone width: From Inbox opens the emailed receipts as a sheet over the page (Web dialog, as a sheet), and Attach closes it and inserts the receipt row above the buttons, as on iOS. | crossfade `quick`; sheet as Web dialog; row `standard` | Crossfade (`quick`); the sheet fades; the row appears at once. |
| **Repeat, Trip and Note** | As on iOS: Repeat is a segmented control (the selection slides, Switches, segmented controls), and Every and Next open below with the Disclosures height motion; the Trip checkmark moves; Note is a plain field. | `quick`; height `standard` | At once. |

The browser and its file picker are platform chrome: Penny adds no motion to them.

## The household and trip receipt (MAZ-296)

The [receipt cards](visual-acceptance.md#drafted-cards-print-a-receipt-of-a-households-month-or-a-trip-maz-296-2026-11-29) add one moment of their own, **printing**, built from the tokens above; everything else reuses a moment from this page. The Haptic column follows [Haptics](#haptics-ios).

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Open the receipt** (the receipt button; Print receipt on the web) | iPhone: the system sheet. iPad: the system form sheet. Web: the Web dialog. Printing starts as it opens. | system; web `standard` | System; the dialog fades (`quick`). | `.impact(weight: .light)`, as any sheet |
| **Printing** (each time the receipt opens, and after another month is picked) | The paper feeds out of the slot: it stays in its place and is revealed from the slot down, the header first, with a straight bottom edge, so it looks printed line by line. Then it **tears off**: the straight bottom edge becomes the torn edge and the paper drops `nudge` and settles. A receipt longer than the sheet feeds only what fits; the rest is already there when you scroll. The actions, the month and Subtotals work from the start: nothing waits for the paper. | feed `emphasized`, `standard` easing; tear and drop `quick` | The whole receipt fades in (`quick`): no feed, no drop. | iPhone: a light tick (`.impact(flexibility: .rigid, intensity: 0.5)`) as the paper starts to feed (owner decision, 2026-11-30). None on iPad, and none under Reduce Motion, where there is no feed: the one exception to Haptics staying under Reduce Motion, because the tick is the feed's. The System Haptics switch turns it off |
| **Pick another month** | The month menu is Sheets and menus. The current paper slides back up into the slot, then the new month's receipt prints as above. The web's ‹ › step the same way. | out `quick` + `exit`; in as Printing | Crossfade (`quick`). | `.selection`, as any month change |
| **Receipt and Subtotals** | The segmented control is the system's (the web's chips crossfade). The other slip crossfades in place under the slot; it doesn't print again. **Add to PDF and print** is a switch (a checkbox on the web). | `quick` | Crossfade (`quick`). | `.selection` (the control's own) |
| **Scroll a long receipt** | The system's scrolling: the paper moves under the slot and the scroll indicator shows. | system | System. | None |
| **Print, Save PDF, Excel and share** | iOS: AirPrint, the file exporter and the share sheet are the system's, with their own motion. Web: Print is the browser's print, the downloads are the browser's own, and Copy image shows the saved toast "Image copied". | system; toast as Saving | System; toast as reduced Saving. | `.impact(weight: .light)` when a system sheet opens; `.success` when a print, save or share completes (not when it's cancelled) |

The paper stays light in dark mode, like real paper and the share card (owner decision, 2026-11-30): only the sheet around it turns dark. The print-friendly web view and the PDF have no motion. The cards' renderer turns animation off, so they show the paper where it ends, except `iphone-receipt-printing`, which draws the feed halfway.

## Purchases from notifications (MAZ-297)

The [MAZ-297 cards](visual-acceptance.md#drafted-cards-purchases-from-notifications-maz-297-2026-11-30) reuse the moments of [Apple Pay purchases in the Inbox](#apple-pay-purchases-in-the-inbox-maz-291), with the same tokens; nothing gets its own timing. A capture is never felt or seen at the moment it happens: the person isn't in Penny, and a draft that arrives on its own plays no haptic.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **A notification is captured** | Nothing of Penny's: the automation runs in the background with Run Immediately, and the only motion is the system's own notification and, if any, the Shortcuts banner. | system | System. | None |
| **A draft arrives while the Inbox is open** | The row inserts at its place with Lists › Insert, without the highlight (the person didn't add it). The count changes as above. | `standard` | The row appears at once. | None |
| **A second source merges into a draft** (the Inbox is open) | No second row ever appears. The new source badge inserts into the row's tags (the tags reflow with Lists › Insert timing), and "Merged from 2 notifications" crossfades in. On the open purchase sheet, the new source inserts at the end of Sources with Lists › Insert. | tags `standard`; text `quick` | Badge and text appear at once. | None |
| **Split into two** | The purchase sheet stays on the first source's draft: the other source's card leaves Sources with Lists › Delete, and the "Merged…" line crossfades to the source's own line. In the Inbox, the other draft's row inserts below with Lists › Insert, and the first row's extra badge leaves. | `standard`; text `quick` | Rows and badges change at once. | `.impact(weight: .light)` |
| **Set up a source** (Settings › Shortcuts › Wallet, Wealthsimple, Other apps) | Settings navigation is the system's push; **Open Shortcuts** opens the Shortcuts app (the system's app switch). When the first capture arrives, "Not set up" crossfades to the green check and its time. | system; status `quick` | System; status at once. | `.selection`, as opening any pushed screen |
| **Skipped notifications** | The list is a pushed screen. **Clear all** removes every row with Lists › Delete, together, no stagger, and the page shows its empty text; Settings' count updates. It asks nothing: the list only helps diagnose, and new skips fill it again. | `standard` | Rows go at once. | `.impact(weight: .medium)`, as removing |

The cards' renderer turns animation off, so the cards show where each moment ends.

## Ask Penny (MAZ-298)

The [MAZ-298 cards](visual-acceptance.md#drafted-cards-ask-penny-maz-298-2026-12-02) add Ask to Activity's search field. Ask is a mode of the same field, not a new screen, so switching uses crossfades in place and nothing slides; the answer uses the existing moments for totals, charts and lists, with the same tokens.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Switch to Ask** (tap the Ask button) | The button fills with copper and its glyph turns white; the field's magnifier crossfades to the sparkles and a copper ring fades in around the field; the placeholder crossfades to "Ask about your spending". Any text already typed stays. The filter chips and the filters button fade out, and the "Ask Penny" line and the suggested questions replace the search results with a crossfade, the questions rising `nudge` together (no stagger). The keyboard stays up and the field keeps focus. | button, glyph, ring, placeholder `quick`; results `standard` | Everything crossfades (`quick`); nothing rises. | `.selection` |
| **Switch back to search** (tap the Ask button again, or clear the field) | The reverse: copper leaves the button, the ring fades, the magnifier returns, and the chips, the filters button and the search results for the text in the field crossfade back. An answer on screen fades out. | `quick`; results `standard` | Crossfades (`quick`). | `.selection` |
| **Ask a question** (Return, or a suggested question or a follow-up chip) | A suggestion's text crossfades into the field first. The question line ("“This month by category”") and the answer card's placeholder fade in, rising `nudge`; the suggestions fade out. While Penny works, the placeholder's bars sweep a soft copper gradient (progress, so it may loop) under "Adding up November…". | `standard`; sweep 1200 ms `linear`, repeating | Fade in (`quick`), no rise. The placeholder is still: no sweep; its text says it's working. | `.selection` for a suggestion or chip; none for Return (the keyboard's own) |
| **The answer arrives** | The placeholder crossfades to the answer. The sentence and the total appear with the crossfade: the total doesn't count, because it's a new number, not a change. A breakdown's bars grow from zero to their lengths together, labels and amounts already in place. Entry rows insert together with Lists › Insert, without the highlight. **Show in Activity** and the follow-up chips fade in last. VoiceOver reads the sentence once, when it's complete. | crossfade `standard`; bars `emphasized`; rows `standard`; chips `quick` | Everything appears at once with a `quick` crossfade; bars at full length. | None: it arrives on its own |
| **I couldn't answer that**, and an empty period | The same crossfade from the placeholder; the questions to try insert with Lists › Insert. Nothing shakes: the person didn't do anything wrong. | `standard` | Crossfade (`quick`). | None |
| **Ask again** (a new question, or a follow-up) | The current answer fades out and the new question's placeholder fades in where it was, so the answer area doesn't jump. | out `quick`; in `standard` | Crossfades (`quick`). | As Ask a question |
| **Show in Activity** | Ask turns off as in Switch back to search, and the field shows the filter it opened as chips (for example Expenses and November, or the trip). The filtered list replaces the answer with the month's content crossfade, without the slide: it isn't another month. | `standard` | Crossfade (`quick`). | `.selection`, as opening |
| **Without Apple Intelligence** (suggested questions only) | As above. Typing in the field turns Ask off as in Switch back to search, so the typed text searches. | as above | as above | as above |
| **Siri and Shortcuts** ("Ask Penny") | The system's own snippet and Siri animation; Penny draws the snippet's content static. | system | System. | System |

The iPad uses the same moments in Activity's list column; the detail column doesn't move when an answer arrives, and selecting one of the answer's entries opens it there as any entry. The cards' renderer turns animation off, so `iphone-ask-thinking` shows the placeholder without its sweep and the other cards show where each moment ends.

### Open-ended questions

The [open-ended cards](visual-acceptance.md#drafted-cards-ask-penny-open-ended-questions-maz-298-2026-12-02) add three moments to Ask, built from the ones above with the same tokens. Penny is visibly working for a few seconds, so the progress is quiet: lines arrive, nothing pulses, and the only looping motion is the spinner.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Looking into it** (the model calls its tools) | The answer card fades in as in Ask a question, with "Looking into it…" and Stop. Each tool call adds its line at the bottom of the list, fading in and rising `nudge`; when the call returns, its spinner crossfades to the copper check and the text dims to secondary. Past three lines, the oldest fades out as the next arrives, so the card doesn't grow. The placeholder lines under them sweep as on `iphone-ask-thinking`. The spinner turns continuously (progress, so it may loop). | lines `standard`, rise `nudge`; check and dim `quick`; spinner 800 ms `linear`, repeating; sweep as above | Lines appear with a `quick` fade, no rise. The spinner is replaced by a static dot and the placeholder doesn't sweep; "Looking into it…" says it's working, and VoiceOver reads each new line once. | None: Penny's own progress |
| **Stop** | The progress lines and placeholder fade out and the suggestions crossfade back, as in Switch to Ask; the question stays in the field, selected. | `quick`; suggestions `standard` | Crossfades (`quick`). | `.selection` |
| **The answer streams in** | The progress lines collapse up and out (height and opacity together) as the first checked sentence fades in where they were. Each further sentence fades in after the one before as soon as its figures are checked, never word by word, and the card's height follows with the sentence (no jump). Figures don't count up: they're new numbers. The "All 7 figures checked" line, or the "I couldn't confirm one figure" note, fades in last, once the whole answer is checked. VoiceOver reads the answer once, when it's complete. | collapse `standard`; each sentence `standard` crossfade, at least 120 ms apart; card height `standard`; checked line `quick` | The whole answer appears at once with a `quick` crossfade, once it's complete; the progress lines disappear with it. | None: it arrives on its own |
| **The Based on reveal** | After the checked line, the "Based on" header fades in and its rows insert together with Lists › Insert, without the highlight, then the follow-up chips fade in. A figure tapped in the answer (iPhone and iPad) scrolls Based on into view and highlights its row in `tint-soft`, which fades out. | header `quick`; rows `standard`; chips `quick`; scroll `standard`; highlight fades `emphasized` | Header, rows and chips appear with the answer's crossfade; the tapped row's highlight shows without fading. | `.selection` for a tap on a row or a figure |
| **A figure left out, outside Penny's data** | The note, or the refusal, arrives with the same crossfades as the answer and as I couldn't answer that. Nothing shakes and nothing turns red. | as above | as above | None |
| **A long answer** | Nothing extra: the answer scrolls under the Ask field, the iPhone's large title collapses to the inline title as on any scroll, and the field and the follow-ups stay put. Streaming doesn't scroll the view on its own once the person has scrolled. | system scroll | System. | None |
| **Siri and Shortcuts** (open-ended) | The system's snippet and Siri animation. Siri shows its own waiting state while Penny looks; the snippet arrives complete, never streamed. | system | System. | System |

On iPad, a figure selected under Based on fills the detail column with that filter's entries using the list-to-detail transition Activity already uses; the cards show where each moment ends (`iphone-ask-investigating` without its spinner turning or its sweep).

## Local-only mode, backup and moving to the cloud (MAZ-268)

The [MAZ-268 cards](visual-acceptance.md#drafted-cards-local-only-mode-backup-and-moving-to-the-cloud-maz-268-2026-12-05) are settings pages, sheets and confirmations, so they use the system's own sheet, push and alert motion and the existing moments, with the same tokens; nothing gets its own timing. Backups and the move run for seconds or minutes, so their progress is quiet: a bar that fills, rows that check off, and the spinner is the only loop.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Start on this iPhone** (first launch) | The welcome screen crossfades to the empty Home, as signing in does today. The hero glow stays still. | `emphasized` crossfade | Crossfade (`quick`). | `.impact(weight: .light)` |
| **Settings, Shared and the sidebar with no account** | Nothing new: the system's sheet and push. Move to Penny Cloud opens a sheet. | system | System. | `.selection` for a pushed page, as any |
| **Back up now** | The button's label crossfades to a small spinner and "Backing up…"; when it's done, the status card's time and size crossfade to the new ones and the label returns. No toast: the card shows the result. | label and values `quick`; spinner 800 ms `linear`, repeating | Crossfades (`quick`); the spinner becomes a static dot and the label still says it's working. | `.success` when it finishes; `.error` if it fails |
| **Automatic backup switch, Keep** | The system switch and menu. A backup that runs on its own changes the status card's text with a crossfade and plays nothing. | system; text `quick` | System; text at once. | System `.selection`; none for a backup on its own |
| **Save a backup file, Export as CSV** | The system share sheet; Penny shows the same label spinner while it prepares the file. | system | System. | `.impact(weight: .light)` when the share sheet opens; `.success` when the save completes, none when cancelled |
| **Replace with a backup?** | Penny's confirmation (Sheets, menus and disclosures › Penny's own confirmations): the scrim fades in and the sheet rises from the bottom (iPhone) or the alert fades and scales from 0.97 (iPad). | in `standard`; out `quick` + `exit` | Fades (`quick`). | `.warning` when it appears |
| **Restoring and moving** (the progress sheet) | The bar fills continuously to each new value. A row whose step finishes crossfades its spinner to the copper check; the next row's spinner fades in. Counts ("23 of 37") change in place with tabular figures and don't count up. | bar `standard` per update, `linear` easing; check and spinner `quick`; spinner 800 ms `linear`, repeating | The bar jumps to each value; spinners become static dots; checks appear at once. VoiceOver announces each finished step once, and the percentage at most every 25%. | None while it runs: progress arrives on its own |
| **Restored, moved** | The progress sheet's content crossfades to the result (the green check and the counts); the rows don't move, they already have their checks. Done dismisses the sheet with the system's motion. | `standard` crossfade | Crossfade (`quick`). | One `.success` when it finishes |
| **Paused, can't restore** | The bar's copper crossfades to gray and the spinner to the pause glyph; the hero icon crossfades to the gray cloud. Try now's spinner is the label spinner above. Nothing shakes and nothing turns red. | `quick` | Crossfades (`quick`). | None when the connection drops on its own; `.error` when Try now or a restore the person started fails |
| **The account already has entries** | The system push from create account or sign in; selecting a choice moves the copper ring and the radio's check with a crossfade. | push system; selection `quick` | System; selection at once. | `.selection` |

The iPad uses the same moments: the restore confirmation is a centered alert and the move a form sheet over Settings. The cards' renderer turns animation off, so `iphone-move-progress` shows its spinner still and every card shows where its moment ends.

## Spread an income or expense over several months (MAZ-302)

The [MAZ-302 cards](visual-acceptance.md#drafted-cards-spread-an-income-or-expense-over-several-months-maz-302-2026-12-06) add a row, a page and a few new numbers to screens that already move, so every moment below reuses those screens' motion and tokens; nothing gets its own timing. The one new idea is that a change to one entry changes **several months at once**: that's shown with the totals' existing count and crossfade on the month the person is looking at, never by animating other months into view.

| What | Motion | Token | Reduced | Haptic (iOS) |
| --- | --- | --- | --- | --- |
| **Open Spread over** (the row on the add, edit or iPad sheet) | iOS: the system's push inside the sheet, as Receipt, repeat, trip. Web: the row is a disclosure; its chevron turns and the months stepper, start menu and month strip grow in place (Sheets, menus and disclosures › Disclosures). | iOS system; web chevron `quick`, height `standard` | iOS system; web: chevron and content at once. | `.selection` |
| **Turn spreading on or off** (the switch on the Spread over page) | The system switch. Turning it on, the Months, Starts and Each month rows appear with the list insert (Lists › Insert); turning it off, they leave with the list delete. Back on the sheet, the row's value crossfades ("Off" ↔ "6 months · from Nov"). | switch system; rows `standard`; value `quick` | Switch system; rows appear and leave at once with a `quick` fade; value crossfades (`quick`). | System `.selection` |
| **Change the months** (the stepper) | Each Each month row's amount changes in place with tabular figures (no counting: the stepper can be tapped fast). A month that joins is inserted at the bottom, one that leaves is removed, with the list motion; the total row doesn't move. On the web the strip's segments resize to the new number of columns. | amounts `quick` crossfade; rows `standard`; web strip `standard` | Amounts and rows change at once; rows fade (`quick`). | `.selection` per step (the system stepper already plays it) |
| **Pick a start month** (the Starts menu) | The system menu (iOS) or the web menu. The month names in Each month crossfade to the new range. | system / web menu `quick`; names `quick` | System; names change at once. | System `.selection` |
| **Save a spread entry** (add or edit) | Saving, as for any entry: the row arrives or moves in Activity with the highlight; the toast. Home's hero, the flow card and Insights' bars count or move to the month's new values, including only the month's share. | as Saving (`standard`; totals `emphasized`; highlight `linger`) | As Saving reduced. | `.success` (one, as any save) |
| **Every month changes** (the edit sheet's note after changing months, start or amount) | The note under the rows crossfades in, and its amounts change in place; the changed row's `tint-soft` background fades in. Nothing animates in other months: they show their new figures when the person goes there. | `quick` | Note and background appear at once. | None (the stepper or menu already played one) |
| **Delete a spread entry** | Penny's confirmation (Sheets, menus and disclosures › Penny's own confirmations): the scrim fades in and the sheet rises from the bottom (iPhone), the alert fades and scales from 0.97 (iPad), the web dialog's motion. After Delete entry, Lists › Delete, then the totals count down as Saving. | in `standard`; out `quick` + `exit`; row `standard`; totals `emphasized` | Fades (`quick`); the row fades out and the space closes at once; totals at once. | `.warning` when it appears; `.impact(weight: .medium)` on Delete entry, as any delete |
| **Open a spread entry** (Activity, Recent, Spread from earlier months, the calendar's day list) | The system push on iPhone, the detail column on iPad, the web detail panel (Navigation). The This month badge is drawn with the screen, not animated. | system; web panel `emphasized` | System; web fade (`quick`). | `.selection` |
| **Step to another month** (Home, Activity, Insights, the calendar) | Month and period changes, unchanged. A spread entry's share is part of the month's content: it arrives with it, and Activity's **Spread from earlier months** group slides in with the rest of the month. | `emphasized` | As Month and period changes reduced. | `.selection` |

The iPad and the web use the same moments; the web plays no haptics. The cards' renderer turns animation off, so each card shows where its moment ends.

## Haptics (iOS)

On iOS, **every action the person takes that animates also plays a haptic**, so it's felt as well as seen. The rule:

- **One haptic per action**, played when the action happens, at the start of its animation; nothing waits for it. Saving plays one haptic, even though the row, the toast and the totals all move.
- **Only for what the person did.** A change that arrives on its own doesn't vibrate: a sync that brings rows from another device, a background sync finishing, a total updated by someone else in a household. A haptic you didn't cause feels like a notification.
- **The meaning decides the kind of haptic**, as with color: success when something is saved, error when it's refused or fails, warning before something destructive, selection when choosing or stepping, and a light impact when something opens or closes.
- **System components keep their own haptics** (pickers tick, context menus, swipe actions reaching their full swipe, the keyboard). Penny doesn't add a second one on top.
- **Haptics stay under Reduce Motion.** They aren't motion, and when the movement becomes a fade they're one of the signals that remain. The system's **Settings › Sounds & Haptics › System Haptics** switch turns them all off; Penny has no switch of its own. Devices without a Taptic Engine (most iPads) play nothing, which is fine, because no haptic carries information on its own.

| Action | Haptic (`SensoryFeedback`) |
| --- | --- |
| **Saving:** save a new entry, save an edit (row, toast, totals) | `.success` (exists today: `savedCount`) |
| Save refused by the rules (the shake) | `.error` (exists today: `refusedCount`) |
| Save or sync failed (the couldn't-sync banner after the person's action) | `.error` (exists today: `failedCount`) |
| Undo (from the saved toast or after a delete) | `.impact(weight: .light)` |
| Dismiss a schedule suggestion on Recurring (MAZ-290) | `.impact(weight: .light)` |
| Pick a currency, or accept or reset an edited exchange rate (MAZ-151) | `.selection` |
| Discard a captured purchase from the Inbox (MAZ-291) | `.impact(weight: .light)` |
| Add a captured purchase, attach it to its match, or Add all (MAZ-291) | One `.success` |
| Pick where a purchase goes, who paid, the split method or the head count, a trip, or attach or remove a receipt on its pages (MAZ-291) | `.selection` |
| Split a merged purchase into two (MAZ-297) | `.impact(weight: .light)` |
| Clear skipped notifications (MAZ-297) | `.impact(weight: .medium)` |
| Switch the search field to Ask or back, pick a suggested question or a follow-up, Show in Activity from an answer, Stop a question, or tap a figure under Based on (MAZ-298) | `.selection`; an answer arriving plays none |
| Start on this device, Back up now, or a backup or restore that finishes; a move to Penny Cloud that finishes (MAZ-268) | `.success` for the one that finishes; Start plays `.impact(weight: .light)`, as opening |
| Replace with a backup, the destructive confirmation (MAZ-268) | `.warning` when it appears; `.success` when the restore finishes |
| Turn automatic backup on or off, pick how many to keep, pick what to do with an account that has entries (MAZ-268) | `.selection` (system controls already play it) |
| The move pauses, or a backup can't be restored (MAZ-268) | `.error` only if the person started it (Try now, Restore); none when the connection drops on its own |
| Open Spread over, step its months, or pick its start month (MAZ-302) | `.selection` (the system stepper and menu already play it) |
| Save, edit or delete a spread entry (MAZ-302) | As any entry: `.success` on save, `.warning` when the delete confirmation appears, `.impact(weight: .medium)` on delete; one haptic, however many months change |
| **Month and period:** step to another month or period, pick one in the calendar | `.selection` |
| Focus a chart element (a Sankey band or label, a category in Insights) | `.selection` |
| **Lists:** delete an entry (after its confirmation, or a full swipe) | `.impact(weight: .medium)`; the system's own on a full swipe |
| Bulk change or delete in Activity | One `.impact(weight: .medium)`, however many rows |
| Select or deselect a row in Activity's selection mode | `.selection` |
| **Sheets and menus:** open or close a Penny-drawn sheet, menu or popover (add entry, the category menu, Show as a table) | `.impact(weight: .light)` |
| A disclosure opens or closes (Entry details' extras, filters) | `.selection` |
| A destructive confirmation appears (delete, sign out with pending changes, leave a household) | `.warning` |
| **Feedback:** a custom button, chip or row press that runs an action | That action's haptic from this table, on release; a press that only opens or toggles plays `.impact(weight: .light)` |
| A switch or segmented control (Expense, Income, Invest) | `.selection` (system controls already play it) |
| Sync now / Retry finishes | `.success`, or `.error` if it failed |
| **Navigation:** show or hide the iPad sidebar | `.impact(weight: .light)` |
| Open an entry, a household or a trip (push, or the iPad detail column) | `.selection` |
| **Recap and year in review:** dismiss the recap banner | `.impact(weight: .light)` |
| Open the recap or the year in review (the banner, the Recap button, the Insights card) | `.selection` |
| Page to the next or previous page of the year in review | `.selection` |
| Open Share your year, or the system share sheet from it | `.impact(weight: .light)` |
| The share completes (not when it's cancelled) | `.success` |
| **Receipt (MAZ-296):** open the receipt, or the system share sheet, AirPrint or the file exporter from it | `.impact(weight: .light)` |
| The receipt's paper starts to feed (iPhone only; none under Reduce Motion, which has no feed) | `.impact(flexibility: .rigid, intensity: 0.5)`, a light tick |
| A receipt's print, save or share completes (not when it's cancelled) | `.success` |

Tabs switch with no animation, so they play no haptic either.

On the web there are no haptics: Safari doesn't support `navigator.vibrate`, and Penny has no Android app.

## Reduced motion

When Reduce Motion (iOS) or `prefers-reduced-motion: reduce` (web) is on:

- **Nothing slides, scales, shakes or counts.** Every movement in the tables above becomes a short fade (`quick`) or happens at once, as each row's "Reduced" column says.
- **Fades stay, at `quick`.** A crossfade is a change of state, not motion through space, and it still shows that something changed. This follows Apple's guidance for Reduce Motion.
- **State that isn't motion stays:** the saved row's highlight, the error outline and text, the haptics, progress spinners.
- **System components follow the system:** iOS sheets, pushes, menus and the sidebar already respect Reduce Motion; Penny doesn't override them.
- **Nothing important depends on motion** in either mode, and nothing waits for an animation to finish before the next input works or focus moves.

On the web, Settings › Appearance doesn't get its own motion switch: the operating system setting is the one switch, as on iOS.

## Platform mapping

### SwiftUI

The tokens live in `PennyDesign` next to the other tokens, as a `Motion` namespace that both PennyUI and the widgets use:

```swift
public enum Motion {
    public enum Duration: Double { case quick = 0.15, standard = 0.25, emphasized = 0.4, linger = 1.0 }
    public enum Distance { static let nudge: CGFloat = 8, shift: CGFloat = 24, shake: CGFloat = 6; static let press = 0.97 }

    /// The animation for a token, or a quick fade or nothing under Reduce Motion.
    public static func animation(_ duration: Duration, exit: Bool = false, reduceMotion: Bool) -> Animation?
    /// A transition that moves by `edge`/`distance` and fades, or only fades under Reduce Motion.
    public static func transition(edge: Edge, distance: CGFloat, reduceMotion: Bool) -> AnyTransition
}
```

- `standard` and `emphasized` map to `.snappy(duration:)`, `exit` to `.easeIn(duration:)`, `linear` to `.linear(duration:)`.
- Views read `@Environment(\.accessibilityReduceMotion)` and pass it in; they never call `withAnimation` or `.animation` with a literal timing. Today's literals (`.easeInOut(duration: 0.2)` in `MoneyFlowView`, `.easeOut(duration: 0.3)` in `InsightsView`, `.snappy(duration: 0.22)` in `Confirmations`, `.snappy` in `ShellFeedback`) move to the tokens.
- Totals use `.contentTransition(.numericText(value:))` with `.monospacedDigit()`; under Reduce Motion, `.contentTransition(.identity)`.
- Rows use the list's own insert and remove animations driven by the token (`.animation(_, value: ids)`); the month slide is `.transition(Motion.transition(edge:...))` on content keyed by the month (`.id(month)`).
- The shake is a `keyframeAnimator` on the refused count, next to the existing `.sensoryFeedback(.error, trigger:)`.
- Charts (Swift Charts, the Sankey shapes) animate through `animatableData` with the `emphasized` token.
- Haptics come from one table in `PennyDesign`, `Motion.Haptic`, with a case per action in [Haptics](#haptics-ios) mapping to its `SensoryFeedback`. Views attach them with `.sensoryFeedback(Motion.Haptic.save.feedback, trigger:)` on the same value that drives the animation, so the haptic and the motion can't drift apart. No view names a `SensoryFeedback` directly. The existing `.sensoryFeedback` calls in `ShellFeedback` and the entry forms move to the table.

### CSS

The tokens join the kit's `--pk-*` tokens in `design-kit/src/styles.css` (and so `apps/web/src/design/tokens.css` through `npm run design:sync`) and `contracts/design-baseline.json` under `tokens.motion`, which `Tokens.swift` mirrors. The existing drift tests (`design:check`, `PennyDesignTests`) then cover motion too.

```css
:root {
  --pk-dur-quick: 150ms;
  --pk-dur-standard: 250ms;
  --pk-dur-emphasized: 400ms;
  --pk-dur-linger: 1000ms;
  --pk-ease-standard: cubic-bezier(0.2, 0, 0, 1);
  --pk-ease-exit: cubic-bezier(0.4, 0, 1, 1);
  --pk-nudge: 8px;
  --pk-shift: 24px;
  --pk-shake: 6px;
  --pk-press: 0.97;
  --pk-motion: 1; /* 0 under reduced motion: multiplies every distance */
}

@media (prefers-reduced-motion: reduce) {
  :root { --pk-motion: 0; --pk-dur-standard: 150ms; --pk-dur-emphasized: 150ms; --pk-press: 1; }
}
```

- Every movement is written with the multiplier, for example `translate: 0 calc(var(--pk-nudge) * var(--pk-motion))`, so under reduced motion the same keyframes become a fade at `quick`. Durations come only from the tokens.
- The global clamp in `global.css` (every animation and transition at 0.01 ms) is replaced by these tokens, because it also removes the fades that reduced motion keeps. Rules that have no fade fallback (the shake, the count) check the media query and don't run.
- Today's literals (`0.15s` in `components.css` and `home.css`, the toast's `0.2s ease-out`) move to the tokens.
- Totals count with a small `requestAnimationFrame` tween in a `useCountUp` hook that returns the final value at once when `matchMedia("(prefers-reduced-motion: reduce)")` matches; the visible number is `aria-hidden` during the tween and a visually hidden copy holds the final value.
- Rows animate with CSS (`@starting-style` and `transition-behavior: allow-discrete` for inserts; a fade then a height collapse for deletes). Disclosures use `interpolate-size: allow-keywords` and `::details-content` where the browser has them, and open at once where it doesn't.
- The month slide is a keyframe animation on the content keyed by the month and the direction (`data-direction="earlier|later"`). It doesn't depend on the View Transitions API, so it's the same in every supported browser.
- Charts transition SVG attributes through CSS where they can (`d` on the Sankey bands, `width`/`height` on bars) and with the same tween as totals where they can't.

### Keeping the two in step

[motion/demo.html](motion/demo.html) is the reference for how each moment looks. Each platform's pull request attaches a short recording of its moments next to the demo's. The token values are tested to be the same on both (see below).

## Tests and captures

Motion must never make a test or a capture depend on timing.

- **Card captures and screenshots run with motion off.** The card renderer already turns animation and transitions off (`render.mjs`). The web captures (`cards.real.spec.ts`) already emulate reduced motion and pass `animations: "disabled"`, which finishes CSS animations; the count tween returns the final value under reduced motion, so nothing is left mid-way. On iOS, the cards and `ScreenshotTests` launch with `PENNY_TEST_REDUCE_MOTION=1` and a new `PENNY_TEST_DISABLE_ANIMATIONS=1`, which sets `UIView.setAnimationsEnabled(false)` and `transaction.disablesAnimations` at the root, so nothing is captured mid-way.
- **Journey tests keep motion on**, as a person sees the app, and never wait on it with sleeps: they wait for the element's state (`waitForExistence`, hittable, Playwright's auto-waiting assertions). Because input is never delayed, a test can act on a control as soon as it exists. The iPad smoke test is timed before and after the iOS build step, since a recent CI run hung there; if motion adds more than a few seconds, the smoke run uses `PENNY_TEST_DISABLE_ANIMATIONS` too.
- **Reduced motion is tested on both platforms.**
  - iOS (PennyKit, `ios.sh package-test`): `MotionTests` checks that `Motion.animation` and `Motion.transition` return only a fade or nothing when `reduceMotion` is true, for every token, and that the token values match `contracts/design-baseline.json`. The `reduce-motion` screenshot variant covers the screens.
  - Web (Vitest and Playwright): a unit test for `useCountUp` under reduced motion, and a Playwright test in `shell.spec.ts` that emulates `reducedMotion: "reduce"`, triggers each moment and checks that every running animation from `document.getAnimations()` changes only `opacity` and lasts at most `quick`. The existing "reduced motion removes transitions" test changes to that check.
  - `design:check` and `PennyDesignTests` fail if the motion tokens drift between the kit, the baseline and Swift.
- **Haptics are tested by their table, and felt on a device.** XCUITest and the simulator can't feel a haptic. `MotionTests` checks that every `Motion.Haptic` case maps to the feedback the table above gives, and that the reduce-motion path doesn't remove any. Each iOS build pull request adds a row to the real-device checks in `docs/ios/qa.md`: do every action in the table on an iPhone and feel exactly one haptic of the right kind, and none when a sync from another device arrives.

## Web implementation

Where each part lives in `apps/web`:

- **Tokens:** `design-kit/src/styles.css` (`--pk-dur-*`, `--pk-ease-*`, `--pk-nudge`, `--pk-shift`, `--pk-shake`, `--pk-press`, `--pk-motion`), generated into `src/design/tokens.css`, and `contracts/design-baseline.json` `tokens.motion`. `src/design/global.css` sets the reduced-motion overrides and `data-motion="off"`.
- **CSS moments:** `src/design/motion.css` (toast, row inserts, the saved-row highlight fade, bars and the money flow, dialogs, menus, "Show as a table", press, switches, the sync line, banners, the selection bar, the detail panel).
- **JavaScript moments:** `src/design/motion.ts`: `useCountUp` (totals, through `HeroMoney` and `<Money count>`), `usePeriodSlide` (Home, Insights, Money flow, Activity, a household), `useListMotion` with `exitRow` (Recent and Activity), `useFadingHighlight`, `shake` (Add entry and the shared expense form). Dialogs leave through an inert copy in `ModalDialog`, so focus returns at once; the toast through `ToastProvider`.
- **Tests:** `src/design/motion.test.ts` (the tokens match the baseline and the CSS, reduced and off modes, counting, rows leaving), `e2e/motion.spec.ts` (a month slides from the right side; under reduced motion nothing running moves or lasts past `quick`; motion off settles at once), and `e2e/shell.spec.ts` (the switch under reduced motion). `motionOff` (`e2e/test.ts`) turns motion off for the card and visual captures, and `motionSettled` makes axe read the page once it rests. Unit tests run with motion off.

Where the web does less than the moments above, and why:

- **Month changes:** the new month fades in over the old one rather than the old one fading out first, because React has already replaced it.
- **Desktop Activity table:** a deleted row fades, then its space closes at once, because a table row's height can't animate.
- **Detail panel:** it opens with the slide and switches with the crossfade, but closes at once, and the list's width changes at once.
- **Disclosures** grow where the browser supports `::details-content` and `interpolate-size` (Chromium); elsewhere they open at once. The money flow's bands move in Chromium and Firefox, which read `d` from CSS; Safari shows the new diagram at once.
- **Checkboxes** are the browser's own and fill at once. The web has no drawer today, so that row applies when one is added.

## Out of scope

- Scroll-driven effects, parallax, and animating the hero glow.
- Transitions between tabs or web routes.
- Custom motion for system components (sheets, pickers, menus, alerts, keyboards).
- Widgets: they keep WidgetKit's default content transitions.

## Build order

After approval, as the issue lists: saving, month and period changes, lists, sheets and disclosures, feedback, navigation. The tokens and the reduced-motion tests come first, with the web part on Linux and the iOS part on the Mac.
