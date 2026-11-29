import type { Ledger } from "@domain/ledger.ts";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useNavigate } from "@tanstack/react-router";
import { useId, useState } from "react";
import { expenseQuery } from "../../api/households";
import type { PurchaseInboxItem } from "../../api/schemas";
import { useAccountEmail, useAccountMe } from "../../auth/account";
import { tileStyle } from "../../design/categoryTint";
import { Button } from "../../design/controls";
import { Icon, LinkIcon } from "../../design/Icon";
import { Dialog } from "../../design/ModalDialog";
import { formatCents } from "../../design/Money";
import { Banner, useToast } from "../../design/states";
import { categoryIcon } from "../entries/model";
import { useHouseholdChoices } from "../entries/scope";
import { suggestCategory, whenText } from "./model";
import { PurchaseAmount } from "./PurchaseDialogs";
import { failureText } from "./PurchaseSheet";
import { doneGroups, wentLine, type WentLine } from "./split";
import { afterTriage, undoDiscard } from "./triage";

/**
 * Done (card `web-capture-added`): handled purchases grouped by the day they were handled, each
 * with a line saying where it went. Selecting one offers its entry, or puts it back in To review.
 * The line is worked out from what the server says (outcome, entry, household) and what's cached:
 * the ledger for personal entries, the household list and the shared expense for the rest.
 */
export function DoneList({ items, ledger, online }: { items: PurchaseInboxItem[]; ledger: Ledger | null; online: boolean }) {
  const [open, setOpen] = useState<string | null>(null);
  const current = open ? items.find((item) => item.id === open) : undefined;
  return (
    <>
      {doneGroups(items).map((group) => (
        <section key={group.label} className="inbox-section" aria-labelledby={`inbox-done-${group.label}`}>
          <div className="inbox-section__head">
            <h2 id={`inbox-done-${group.label}`} className="inbox-section__title">
              {group.label}
            </h2>
          </div>
          <ul className="inbox-panel purchase-list" aria-label={`Purchases handled ${group.label === "Earlier" ? "earlier" : group.label.toLowerCase()}`}>
            {group.items.map((item) => (
              <DoneRow
                key={item.id}
                item={item}
                ledger={ledger}
                onOpen={() => {
                  setOpen(item.id);
                }}
              />
            ))}
          </ul>
        </section>
      ))}
      <p className="purchase-done__note">Select one to see its entry, or to put it back in To review.</p>
      {current ? (
        <DoneDialog
          item={current}
          ledger={ledger}
          online={online}
          onClose={() => {
            setOpen(null);
          }}
        />
      ) : null}
    </>
  );
}

/** The line for one handled purchase, from the cached ledger, households and its shared expense. */
function useWent(item: PurchaseInboxItem, ledger: Ledger | null): { line: WentLine; date: string | null } {
  const email = useAccountEmail();
  const me = useAccountMe();
  const households = useHouseholdChoices();
  const household = item.householdId ? households.find((choice) => choice.id === item.householdId) : undefined;
  const expense = useQuery({ ...expenseQuery(email, item.householdId ?? "", item.entryId ?? ""), enabled: Boolean(item.householdId && item.entryId && item.outcome !== "discarded") });
  const entry = !item.householdId && item.entryId ? ledger?.transactions.find((candidate) => candidate.id === item.entryId) : undefined;
  const home = ledger?.currency ?? "CAD";
  const line = wentLine(item, { entry, household, expense: expense.data, meId: me.userId, home, money: (amount, currency) => formatCents(amount, currency) });
  return { line, date: entry?.date ?? expense.data?.date ?? null };
}

function WentIcon({ icon }: { icon: WentLine["icon"] }) {
  return icon === "link" ? <LinkIcon size={14} weight={44} /> : <Icon name={icon} size={14} weight={44} />;
}

function DoneRow({ item, ledger, onOpen }: { item: PurchaseInboxItem; ledger: Ledger | null; onOpen: () => void }) {
  const { line } = useWent(item, ledger);
  const category = ledger && !line.discarded ? suggestCategory(ledger, item.merchant)?.category : undefined;
  const meta = [category?.name, item.card, whenText(item.capturedAt)].filter(Boolean).join(" · ");
  return (
    <li className="purchase-row">
      <button type="button" className="purchase-row__main" onClick={onOpen}>
        {line.discarded ? (
          <span className="purchase-tile purchase-tile--gone" aria-hidden="true">
            <Icon name="trash" size={18} weight={40} />
          </span>
        ) : (
          <span className="purchase-tile" style={tileStyle({ ...category, entryKind: "expense" })} aria-hidden="true">
            <Icon name={categoryIcon(category?.icon)} size={18} weight={40} />
          </span>
        )}
        <span className="purchase-row__text">
          <b>{item.merchant}</b>
          <span className="purchase-row__meta">
            <span>{meta}</span>
          </span>
          <span className={line.discarded ? "purchase-went purchase-went--muted" : "purchase-went"}>
            <WentIcon icon={line.icon} />
            <span>{line.text}</span>
            {line.detail ? <small className="pk-num">{line.detail}</small> : null}
          </span>
        </span>
        <PurchaseAmount item={item} home={ledger?.currency ?? "CAD"} under={line.under} struck={line.discarded} />
      </button>
    </li>
  );
}

function DoneDialog({ item, ledger, online, onClose }: { item: PurchaseInboxItem; ledger: Ledger | null; online: boolean; onClose: () => void }) {
  const email = useAccountEmail();
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const toast = useToast();
  const { line, date } = useWent(item, ledger);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const noteId = useId();
  const hasEntry = !line.discarded && Boolean(item.entryId) && (item.householdId ? true : Boolean(date));

  async function reopen() {
    if (busy) return;
    setBusy(true);
    setFailure(null);
    try {
      await undoDiscard(item);
      await afterTriage(queryClient, email);
      toast.show({ title: "Back in To review", detail: item.merchant });
      onClose();
    } catch (error) {
      setFailure(failureText(error));
    } finally {
      setBusy(false);
    }
  }

  function show() {
    onClose();
    if (item.householdId && item.entryId) void navigate({ to: "/households/$id/expenses/$expenseId", params: { id: item.householdId, expenseId: item.entryId } });
    else if (date) void navigate({ to: "/transactions", search: { day: date, kind: "expense" } });
  }

  return (
    <Dialog
      title={item.merchant}
      description={`${line.text}${line.detail ? ` ${line.detail}` : ""}.`}
      onClose={onClose}
      className="purchase-done"
      actions={
        <>
          <Button variant={hasEntry ? "secondary" : "primary"} busy={busy || !online} aria-describedby={noteId} onClick={() => void reopen()}>
            Put back in To review
          </Button>
          {hasEntry ? (
            <Button variant="primary" onClick={show}>
              Show its entry
            </Button>
          ) : null}
        </>
      }
    >
      {failure ? (
        <Banner tone="error" title="Not moved">
          {failure}
        </Banner>
      ) : null}
      <p id={noteId} className="note">
        {line.discarded
          ? "Putting it back lets you add it after all."
          : "Putting it back doesn't delete its entry: the purchase shows as matching it, so you can attach it again or discard it."}
      </p>
    </Dialog>
  );
}
