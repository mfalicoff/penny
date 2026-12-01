import { entryAmounts, parseAmount } from "@domain/currency.ts";
import type { Category, Ledger } from "@domain/ledger.ts";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useId, useRef, useState, type KeyboardEvent, type SyntheticEvent } from "react";
import { ApiError } from "../../api/client";
import { householdDetailQuery } from "../../api/households";
import type { HouseholdMember, PurchaseInboxItem, SplitMode } from "../../api/schemas";
import { useAccountEmail, useAccountMe } from "../../auth/account";
import { categoryTint } from "../../design/categoryTint";
import { Button, Kbd } from "../../design/controls";
import { Icon } from "../../design/Icon";
import { formatCents } from "../../design/Money";
import { Banner, useToast } from "../../design/states";
import { currencySymbolFor, displayRate, formatMinor } from "../entries/currency";
import { ConversionLine } from "../entries/ConversionLine";
import { AmountHero, CategoryChips, DateRowInput, DetailList, DetailRow, EntryDialog, isMac, repeatText, useEntryLayout } from "../entries/EntryParts";
import { categoryIcon, minorToInput, mostUsedCategories, today, type EntryDraft, type Repeat, type ShareMode } from "../entries/model";
import { CategoryPickerDialog } from "../entries/pickers";
import { RateRow, useRateLookup, useShownRate, type RateMode } from "../entries/RateRow";
import { useHouseholdChoices } from "../entries/scope";
import type { LedgerWriter } from "../entries/writer";
import { eligibleMembers, memberName } from "../households/model";
import { PurchaseDetailsPage } from "./DetailsPage";
import { accountForCard, capturedText, mergedText, sheetSourceText, suggestCategory } from "./model";
import { previewShares, sharedMoney, splitFooter, startShares, type SharedSplit, type SplitRate } from "./split";
import { SplitPage } from "./SplitPage";
import { addPersonal, addShared, afterTriage, purchaseDraft, TriageError } from "./triage";
import { useCardAccounts } from "./usePurchases";

/** A member as the Split page names them: "You", else their first name ("Jo"), else their email. */
const shortName = (member: HouseholdMember, meId: string | undefined) => (member.userId === meId ? "You" : member.displayName && !member.deleted ? (member.displayName.split(/\s+/)[0] ?? member.displayName) : memberName(member));

/**
 * Add a captured purchase (cards `web-capture-add`, `web-capture-split-shares`,
 * `web-capture-split-personal`): the amount it was paid in, with the converted home amount at the
 * purchase day's rate; the merchant as the title; the suggested category first ("Suggested from
 * your last Steam entry"); the card's account; and where it goes. The Split row opens the Split
 * page in the dialog's right column (the details move under the category): Just me with the entry
 * form's personal split, or a household or shared trip with who paid and Equally, Amounts or
 * Percent. Add stays off until the shares add up. The Receipt, repeat, trip row opens its page
 * the same way (`web-capture-details`; at phone width it replaces the sheet's content,
 * `web-capture-details-phone`): a receipt (a file or an emailed one), Repeat, your own trip and a
 * note. Either page's left column lists both rows, the open one filled. Discard, Cancel, and Add
 * expense or Add to <household> (⌘↵).
 */
export function PurchaseSheet({
  item,
  writer,
  onClose,
  onDiscard,
}: {
  item: PurchaseInboxItem;
  writer: LedgerWriter & { ledger: Ledger };
  onClose: () => void;
  onDiscard: () => void;
}) {
  const ledger = writer.ledger;
  const email = useAccountEmail();
  const me = useAccountMe();
  const meId = me.userId;
  const queryClient = useQueryClient();
  const toast = useToast();
  const layout = useEntryLayout();
  const cards = useCardAccounts();
  const choices = useHouseholdChoices();
  const [draft, setDraft] = useState<EntryDraft>(() => purchaseDraft(ledger, item, cards));
  const [householdId, setHouseholdId] = useState<string | null>(null);
  const [page, setPage] = useState<"main" | "split" | "extras">("main");
  const [receiptBusy, setReceiptBusy] = useState(false);
  // Back from the phone page slides the purchase in from the leading edge (motion.md).
  const [returned, setReturned] = useState(false);
  const [shared, setShared] = useState<SharedSplit>(() => ({ payerUserId: meId ?? "", mode: "equal", exact: {}, percent: {} }));
  const [picker, setPicker] = useState(false);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const titleRef = useRef<HTMLInputElement>(null);
  const primaryRef = useRef<HTMLButtonElement>(null);
  const formId = useId();
  const ids = { amount: useId(), title: useId(), category: useId(), date: useId(), account: useId(), rate: useId(), split: useId(), extras: useId(), suggested: useId() };

  // The account the card is mapped to is applied once the mapping arrives, unless one was chosen.
  const mapped = accountForCard(cards, item.card, ledger);
  const [accountTouched, setAccountTouched] = useState(false);
  if (!accountTouched && mapped && draft.accountId !== mapped) setDraft((previous) => ({ ...previous, accountId: mapped }));

  const household = householdId ? choices.find((choice) => choice.id === householdId) : undefined;
  const detail = useQuery({ ...householdDetailQuery(email, householdId ?? ""), enabled: Boolean(householdId) });
  const base = household?.currency ?? ledger.currency;
  const home = ledger.currency;
  const code = item.currency;
  const foreign = code !== base;
  const lookup = useRateLookup(base, code, draft.date, foreign);
  const shown = useShownRate(lookup);
  const rateMode: RateMode = !foreign
    ? { mode: "loading" }
    : lookup.state === "manual" && draft.rateInput === null
      ? { mode: "manual", reason: lookup.reason }
      : draft.rateInput !== null
        ? { mode: "edited", published: lookup.state === "rate" ? lookup.rate : null }
        : lookup.state === "rate"
          ? { mode: "auto", rate: lookup.rate, refreshing: false }
          : shown.rate
            ? { mode: "auto", rate: shown.rate, refreshing: true }
            : { mode: "loading" };
  const typedRate = draft.rateInput !== null ? validRate(draft.rateInput) : null;
  const rate = !foreign ? null : draft.rateInput !== null ? typedRate : rateMode.mode === "auto" ? rateMode.rate.rate : null;
  const splitRate: SplitRate | null = !foreign ? null : typedRate ? { rate: typedRate, status: "edited" } : rateMode.mode === "auto" ? { rate: rateMode.rate.rate, status: rateMode.rate.status, rateDate: rateMode.rate.rateDate } : null;

  const suggestion = suggestCategory(ledger, item.merchant);
  const expenseCategories = ledger.categories.filter((category) => category.kind === "expense");
  const chips = chipCategories(ledger, draft.categoryId, suggestion?.category);
  const suggested = suggestion?.source === "last" && draft.categoryId === suggestion.category.id;
  const category = expenseCategories.find((choice) => choice.id === draft.categoryId);
  const set = <K extends keyof EntryDraft>(key: K, value: EntryDraft[K]) => {
    setDraft((previous) => ({ ...previous, [key]: value }));
  };

  const canSplit = Boolean(meId) && choices.length > 0;
  const amountMinor = safeAmount(draft.amount, code);
  const purchaseMoney = (value: number) => formatMinor(value, code, home);
  const anyMoney = (value: number, currency: string) => (currency === code ? purchaseMoney(value) : formatCents(value, currency));

  // Who the expense is split among: you first, then everyone in it on the purchase's date.
  const members = (() => {
    if (!household || !detail.data || detail.data.household.id !== household.id) return null;
    const eligible = /^\d{4}-\d{2}-\d{2}$/.test(draft.date) ? eligibleMembers(detail.data, draft.date) : detail.data.members;
    return [...eligible.filter((member) => member.userId === meId), ...eligible.filter((member) => member.userId !== meId)];
  })();
  const memberIds = members?.map((member) => member.userId) ?? [];
  const preview = previewShares(amountMinor, code, memberIds, shared);
  const payerIn = memberIds.includes(shared.payerUserId);
  const money = household && amountMinor !== null && payerIn ? sharedMoney({ amount: amountMinor, code, householdCurrency: household.currency, ids: memberIds, split: shared, rate: splitRate }) : null;
  const nameOf = (userId: string) => {
    const member = members?.find((candidate) => candidate.userId === userId);
    return member ? shortName(member, meId) : "Someone";
  };
  const footer =
    household && members && meId && amountMinor !== null
      ? splitFooter({ household, code, amount: amountMinor, rate: splitRate, ids: memberIds, meId, split: shared, preview, name: nameOf, money: anyMoney })
      : null;
  const mine = preview.status === "ok" && meId ? (preview.shares.find((share) => share.userId === meId)?.amount ?? null) : null;

  // Just me: the entry form's personal split, worked out as it will be saved.
  const personal = (() => {
    if (draft.split === "full") return { share: amountMinor === null ? null : foreign ? null : amountMinor, error: null };
    try {
      if (amountMinor === null || (foreign && !rate)) return { share: null, error: null };
      const amounts = entryAmounts({ amount: draft.amount, currency: code, home, rate: rate ?? undefined, mode: draft.split, split: draft.shareInput });
      return { share: amounts.share, error: null };
    } catch (error) {
      return { share: null, error: draft.shareInput.trim() ? (error instanceof Error ? error.message : "Check your share.") : null };
    }
  })();
  const personalShare = draft.split === "full" && foreign && amountMinor !== null && rate ? safeConvert(draft.amount, code, home, rate) : personal.share;

  // Receipt, repeat, trip: repeating stays in the currency it's recorded in, as on iOS.
  const repeatBlocked = foreign ? `Paid in ${code}, it can't repeat: repeating expenses stay in ${base}.` : null;
  const repeat: Repeat = repeatBlocked ? "none" : draft.repeat;
  const ownTrips = ledger.trips.filter((trip) => !trip.sharedHouseholdId);
  const sharedTrip = choices.find((choice) => choice.trip)?.name ?? null;
  const trip = household ? undefined : ownTrips.find((choice) => choice.id === draft.tripId);
  // "Receipt · Monthly · Montréal weekend · Note", as on iOS.
  const extrasValue = [draft.receipt ? "Receipt" : null, repeat !== "none" ? repeatText(repeat, draft.date).split(" ")[0] : null, trip?.name ?? null, draft.note.trim() ? "Note" : null].filter(Boolean).join(" · ");

  function chooseTarget(id: string | null) {
    setHouseholdId(id);
    setShared({ payerUserId: meId ?? "", mode: "equal", exact: {}, percent: {} });
    set("rateInput", null);
  }

  async function submit() {
    if (busy) return;
    setFailure(null);
    if (receiptBusy) {
      setFailure("The receipt is still uploading. Wait for it to finish, or cancel the upload.");
      return;
    }
    setBusy(true);
    try {
      if (household) {
        if (!meId) throw new TriageError("Sign in again to split this purchase.");
        if (!category) throw new TriageError("Choose a category.");
        const title = draft.title.trim();
        if (!title) throw new TriageError("Add a name for this expense.");
        if (amountMinor === null) throw new TriageError("Enter an amount greater than zero.");
        if (foreign && !splitRate) throw new TriageError("Enter the exchange rate.");
        if (!money) throw new TriageError(preview.status === "off" || preview.status === "invalid" ? "The shares have to add up to the total." : "Choose who paid.");
        const { repeatFailure } = await addShared(item, household, {
          title: title.slice(0, 100),
          money,
          payerUserId: shared.payerUserId,
          category: { name: category.name, icon: category.icon, color: category.color },
          date: draft.date,
          // Only the payer's own private account goes with it.
          accountId: shared.payerUserId === meId ? draft.accountId || undefined : undefined,
          receiptId: draft.receipt?.id,
          note: draft.note,
          repeat: repeat === "none" ? undefined : repeat,
        });
        const added = `${title} · ${purchaseMoney(amountMinor)}`;
        toast.show({ title: `Added to ${household.name}`, detail: repeatFailure ? `${added}. It doesn't repeat yet: ${repeatFailure}` : added });
      } else {
        const looked = rateMode.mode === "auto" ? { rate: rateMode.rate.rate, status: rateMode.rate.status, rateDate: rateMode.rate.rateDate } : null;
        // A purchase in another currency can't repeat.
        const { offline } = await addPersonal(writer, item, { ...draft, repeat }, looked);
        toast.show({
          title: "Expense added",
          detail: offline ? "Saved on this device. It syncs when you're back online." : `${draft.title.trim()} · ${formatMinor(item.amount, code, ledger.currency)}`,
          tile: { icon: categoryIcon(category?.icon), color: categoryTint({ ...category, entryKind: "expense" }) },
        });
      }
      await afterTriage(queryClient, email, household?.id);
      onClose();
    } catch (error) {
      setFailure(failureText(error));
    } finally {
      setBusy(false);
    }
  }

  // Shares that don't add up keep Add off (card web-capture-split-shares); nothing is refused with a shake.
  const blocked = Boolean(household) && !money;
  function onSubmit(event: SyntheticEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!blocked) void submit();
  }
  function onKeyDown(event: KeyboardEvent<HTMLFormElement>) {
    if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
      event.preventDefault();
      if (!blocked) void submit();
    }
  }

  const discardButton = (
    <Button variant="danger-quiet" icon="trash" className="purchase-discard" onClick={onDiscard}>
      Discard
    </Button>
  );
  const primaryLabel = household ? `Add to ${household.name}` : "Add expense";
  const mac = isMac();
  const onSplit = page === "split";
  const onExtras = page === "extras";
  const onPage = page !== "main";
  // The converted amount under the hero, for Just me; a household in another currency says it in the Split page's footer.
  const conversion = foreign && !household ? <ConversionLine amount={draft.amount} code={code} rate={rate} home={base} loading={rateMode.mode === "loading"} /> : null;
  // The Rate row: always for Just me in another currency; on a household's page only when there's no looked-up rate to use.
  const showRate = foreign && (!household || rateMode.mode !== "auto");

  const dateRow = (
    <DetailRow icon="calendar" label="Date" htmlFor={ids.date} chevron="down">
      <DateRowInput id={ids.date} value={draft.date} onChange={(value) => { set("date", value); }} today={today()} long={false} />
    </DetailRow>
  );
  // The card's account with "From your <card> card" (web-capture-add); a plain menu on the Split page.
  const showMapped = Boolean(mapped && draft.accountId === mapped && item.card && !onPage);
  const accountName = ledger.accounts.find((account) => account.id === draft.accountId)?.name;
  const accountRow = (
    <DetailRow icon="card" label="Account" htmlFor={ids.account} {...(showMapped ? {} : { chevron: "down" as const })}>
      {showMapped ? (
        <span className="purchase-sheet__mapped">
          <b>{accountName}</b>
          <small>From your {item.card} card</small>
        </span>
      ) : null}
      <select
        id={ids.account}
        className={showMapped ? "entry-row__select purchase-sheet__overlay" : "entry-row__select"}
        value={draft.accountId}
        onChange={(event) => {
          setAccountTouched(true);
          set("accountId", event.currentTarget.value);
        }}
      >
        <option value="">None</option>
        {ledger.accounts.map((account) => (
          <option key={account.id} value={account.id}>
            {account.name}
          </option>
        ))}
      </select>
    </DetailRow>
  );
  const rateRow = showRate ? (
    <RateRow
      id={ids.rate}
      code={code}
      home={base}
      state={rateMode}
      input={draft.rateInput}
      onInput={(value) => {
        set("rateInput", value);
      }}
      onEdit={() => {
        if (rateMode.mode === "auto") set("rateInput", displayRate(rateMode.rate.rate));
        setTimeout(() => {
          document.getElementById(ids.rate)?.focus();
        }, 0);
      }}
    />
  ) : null;

  const splitValue = household ? household.name : draft.split === "full" ? "Just me" : "Just me, split";
  // Opening a page unmounts the row that opened it: focus goes to the same row in the left column
  // (desktop) or to back (phone width), so it stays in the dialog.
  const open = (next: "split" | "extras", focus: string) => {
    setPage(next);
    setTimeout(() => {
      (document.getElementById(`${ids.extras}-back`) ?? document.getElementById(focus))?.focus();
    }, 0);
  };
  const splitRow = (
    <button
      type="button"
      id={ids.split}
      className={onSplit ? "entry-row entry-row--button purchase-sheet__open" : "entry-row entry-row--button"}
      aria-current={onSplit ? "page" : undefined}
      onClick={() => {
        open("split", ids.split);
      }}
    >
      <Icon name="people" size={18} />
      <span className="entry-row__label">Split</span>
      <span className="entry-row__value">
        {splitValue}
        <Icon name="chevron-forward" size={13} weight={48} />
      </span>
    </button>
  );
  // "Receipt, repeat, trip ›" (web-capture-add); filled while its page is open (web-capture-details).
  const extrasRow = (
    <button
      type="button"
      id={ids.extras}
      className={onExtras ? "entry-row entry-row--button purchase-sheet__open" : "entry-row entry-row--button"}
      aria-current={onExtras ? "page" : undefined}
      onClick={() => {
        open("extras", ids.extras);
      }}
    >
      <Icon name="ellipsis-horizontal" size={18} />
      <span className="entry-row__label">Receipt, repeat, trip</span>
      <span className="entry-row__value">
        {extrasValue}
        <Icon name="chevron-forward" size={13} weight={48} />
      </span>
    </button>
  );

  const extrasPage = (wide: boolean) => (
    <PurchaseDetailsPage
      wide={wide}
      receipt={draft.receipt}
      onReceipt={(receipt) => {
        set("receipt", receipt);
      }}
      onBusy={setReceiptBusy}
      repeat={repeat}
      onRepeat={(value) => {
        set("repeat", value);
      }}
      repeatBlocked={repeatBlocked}
      repeatNote={repeat === "none" ? null : `${repeatText(repeat, draft.date)}. Penny adds the next one on its date; pause it in Recurring.`}
      trips={ownTrips}
      tripId={draft.tripId}
      onTrip={(id) => {
        set("tripId", id);
      }}
      showTrips={!household}
      sharedTrip={sharedTrip}
      note={draft.note}
      onNote={(value) => {
        set("note", value);
      }}
    />
  );

  const main = (
    <>
      <AmountHero
        id={ids.amount}
        value={draft.amount}
        onChange={(value) => {
          set("amount", value);
        }}
        currency={code}
        symbol={currencySymbolFor(code, home)}
        currencyPill={false}
        kind="expense"
        conversion={conversion}
      />
      <p className="purchase-sheet__source">
        <Icon name="card" size={14} />
        <span>{[sheetSourceText(item), item.card, capturedText(item.capturedAt), mergedText(item)].filter(Boolean).join(" · ")}</span>
      </p>
      <div className="entry-title">
        <label htmlFor={ids.title} className="visually-hidden">
          Title
        </label>
        <input id={ids.title} ref={titleRef} className="input" maxLength={100} autoComplete="off" value={draft.title} onChange={(event) => { set("title", event.currentTarget.value); }} />
      </div>
      <div className="purchase-sheet__category">
        <div className="purchase-sheet__category-head">
          <span className="entry-label" aria-hidden="true">
            Category
          </span>
          {suggested ? (
            <span id={ids.suggested} className="purchase-sheet__suggested">
              Suggested from your last {item.merchant} entry
            </span>
          ) : null}
        </div>
        <CategoryChips
          id={ids.category}
          name="purchase-category"
          {...(suggested ? { describedBy: ids.suggested } : {})}
          categories={chips.map((choice) => ({ key: choice.id, name: choice.name, tint: { id: choice.id, color: choice.color, entryKind: "expense" }, icon: choice.icon }))}
          selected={draft.categoryId}
          onChoose={(id) => {
            set("categoryId", id);
          }}
          onAll={() => {
            setPicker(true);
          }}
          empty={expenseCategories.length === 0 ? <p className="note">You have no expense categories yet. Add one from All categories.</p> : null}
        />
      </div>
      {onPage ? (
        <section className="purchase-sheet__details" aria-labelledby={`${formId}-details`}>
          <h3 id={`${formId}-details`} className="entry-label">
            Details
          </h3>
          <DetailList>
            {dateRow}
            {accountRow}
            {rateRow}
            {/* Both pages listed, the open one filled (web-capture-details), so either opens the other. */}
            {splitRow}
            {extrasRow}
          </DetailList>
        </section>
      ) : null}
    </>
  );

  const details = onSplit ? (
    <div className="purchase-sheet__page" key="split">
      <SplitPage
        choices={choices}
        targetId={householdId}
        onTarget={chooseTarget}
        code={code}
        total={amountMinor}
        money={purchaseMoney}
        homeMoney={(value) => formatCents(value, home)}
        canShare={canSplit}
        symbol={currencySymbolFor(code, home)}
        shared={
          household && meId
            ? {
                household,
                members,
                meId,
                split: shared,
                preview,
                mine,
                footer,
                name: (member: HouseholdMember) => shortName(member, meId),
                onSplit: setShared,
                onMode: (mode: SplitMode) => {
                  setShared((previous) => startShares(previous, mode, amountMinor, memberIds, (value) => minorToInput(value, code)));
                },
              }
            : null
        }
        personal={{
          mode: draft.split,
          input: draft.shareInput,
          share: personalShare,
          error: personal.error,
          onMode: (mode: ShareMode) => {
            setDraft((previous) => ({ ...previous, split: mode, shareInput: mode === "equal" ? (previous.split === "equal" ? previous.shareInput : "2") : mode === "percent" ? "50" : mode === "full" ? "" : previous.shareInput }));
          },
          onInput: (value: string) => {
            set("shareInput", value);
          },
        }}
      />
    </div>
  ) : onExtras ? (
    <div className="purchase-sheet__page" key="extras">
      {extrasPage(true)}
    </div>
  ) : (
    <div className="purchase-sheet__page" key="main">
      <DetailList label="Details">
        {dateRow}
        {accountRow}
        {rateRow}
        {splitRow}
        {extrasRow}
      </DetailList>
    </div>
  );

  // At phone width the page replaces the sheet's content (web-capture-details-phone): ‹, the
  // page's title over "Metro · $54.18", and the copper check, which both come back to the purchase.
  const phonePage = layout === "phone" && onExtras;
  const back = () => {
    setPage("main");
    setReturned(true);
    setTimeout(() => document.getElementById(ids.extras)?.focus(), 0);
  };
  const pageHead = phonePage ? (
    <>
      <button type="button" id={`${ids.extras}-back`} className="wbtn wbtn--icon purchase-page__back" aria-label="Back to the purchase" onClick={back}>
        <Icon name="chevron-back" size={18} weight={48} />
      </button>
      <div className="purchase-page__title" aria-hidden="true">
        <b>Receipt, repeat, trip</b>
        <span>{[draft.title.trim() || item.merchant, amountMinor === null ? null : purchaseMoney(amountMinor)].filter(Boolean).join(" · ")}</span>
      </div>
      <button type="button" className="wbtn wbtn--icon purchase-page__done" aria-label="Done" disabled={receiptBusy} onClick={back}>
        <Icon name="checkmark" size={20} weight={52} />
      </button>
    </>
  ) : undefined;

  return (
    <EntryDialog
      layout={layout}
      title={phonePage ? "Receipt, repeat, trip" : "Purchase"}
      onClose={onClose}
      initialFocus={primaryRef}
      className={phonePage ? "purchase-sheet purchase-sheet--page" : onPage ? "purchase-sheet purchase-sheet--split" : "purchase-sheet"}
      form={{ id: formId, onSubmit, "aria-busy": busy }}
      onKeyDown={onKeyDown}
      hint={<span className="pk-dialog__hint">{discardButton}</span>}
      secondary={
        layout === "phone" ? (
          <>
            {discardButton}
            <Button onClick={onClose}>Cancel</Button>
          </>
        ) : (
          <Button onClick={onClose}>Cancel</Button>
        )
      }
      primary={
        <Button ref={primaryRef} type="submit" variant="primary" busy={busy} disabled={blocked}>
          {primaryLabel} <Kbd>{mac ? "⌘↵" : "Ctrl ↵"}</Kbd>
        </Button>
      }
      notices={
        failure ? (
          <Banner tone="error" title="Not added">
            {failure}
          </Banner>
        ) : null
      }
      main={
        phonePage ? (
          <div className="purchase-sheet__page purchase-page" key="extras-phone">
            {extrasPage(false)}
          </div>
        ) : returned && layout === "phone" ? (
          <div className="purchase-page--back">{main}</div>
        ) : (
          main
        )
      }
      details={phonePage ? null : details}
      {...(pageHead ? { head: pageHead, foot: false } : {})}
    >
      {picker ? (
        <CategoryPickerDialog
          kind="expense"
          categories={expenseCategories}
          mostUsed={mostUsedCategories(ledger, "expense")}
          selected={draft.categoryId}
          onSelect={(id) => {
            if (id) set("categoryId", id);
            setPicker(false);
          }}
          onClose={() => {
            setPicker(false);
          }}
          save={writer.save}
        />
      ) : null}
    </EntryDialog>
  );
}

/** The suggested category first, then the chosen one, then the most used: three chips, then All. */
function chipCategories(ledger: Pick<Ledger, "categories" | "transactions">, selected: string, suggested: Category | undefined): Category[] {
  const out: Category[] = [];
  const add = (category: Category | undefined) => {
    if (category && category.kind === "expense" && !out.some((item) => item.id === category.id)) out.push(category);
  };
  add(suggested);
  add(ledger.categories.find((category) => category.id === selected));
  for (const category of mostUsedCategories(ledger, "expense", 6)) add(category);
  for (const category of ledger.categories) add(category);
  return out.slice(0, 3);
}

function safeAmount(value: string, code: string): number | null {
  try {
    const amount = parseAmount(value, code);
    return amount > 0 ? amount : null;
  } catch {
    return null;
  }
}

function safeConvert(amount: string, code: string, home: string, rate: string): number | null {
  try {
    return entryAmounts({ amount, currency: code, home, rate, mode: "full", split: "" }).total;
  } catch {
    return null;
  }
}

function validRate(value: string): string | null {
  const trimmed = value.trim();
  return /^\d{1,9}(\.\d{1,8})?$/.test(trimmed) && Number(trimmed) > 0 ? trimmed : null;
}

export function failureText(error: unknown): string {
  if (error instanceof ApiError) {
    if (error.status === 0) return "Penny can't reach the server. Try again when you're back online.";
    if (error.status === 404) return "This purchase isn't in your Inbox any more.";
    if (error.status === 409) return "This purchase was already handled on another device.";
    return error.message || "Something went wrong. Try again in a moment.";
  }
  return error instanceof Error ? error.message : "Something went wrong. Try again in a moment.";
}

