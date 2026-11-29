import type { Receipt, Trip } from "@domain/ledger.ts";
import { useId } from "react";
import type { ReceiptInboxItem } from "../../api/schemas";
import { Button, ChoiceGroup } from "../../design/controls";
import { Icon } from "../../design/Icon";
import type { Repeat } from "../entries/model";
import { ReceiptField } from "../receipts/ReceiptField";
import { pickable } from "../receiptInbox/InboxPicker";
import { asReceipt, filesCount, openFiles, preselectFile, senderName } from "../receiptInbox/model";
import { useInboxStatus } from "../receiptInbox/useInbox";
import { orderText, receivedText, tripDetail } from "./model";

/**
 * "Receipt, repeat, trip" for a purchase (MAZ-291; cards `web-capture-details` and
 * `web-capture-details-phone`), after iOS's `iphone-capture-details` and `ipad-capture-details`:
 * attach a receipt (a file, or a receipt emailed to the Inbox), make the purchase repeat, pick one
 * of your own trips, and add a note. On the desktop it fills the purchase dialog's right column,
 * with the drop zone and the Inbox's emailed receipts listed in place; at phone width it replaces
 * the sheet's content, with Photo or file and From Inbox.
 */
export function PurchaseDetailsPage({
  wide,
  receipt,
  onReceipt,
  onBusy,
  repeat,
  onRepeat,
  repeatBlocked,
  repeatNote,
  trips,
  tripId,
  onTrip,
  showTrips,
  sharedTrip,
  note,
  onNote,
}: {
  /** The desktop and iPad widths: the drop zone and the emailed receipts in place. */
  wide: boolean;
  receipt: Receipt | null;
  onReceipt: (receipt: Receipt | null) => void;
  onBusy: (busy: boolean) => void;
  repeat: Repeat;
  onRepeat: (repeat: Repeat) => void;
  /** Why the purchase can't repeat (paid in another currency than where it's recorded), or null. */
  repeatBlocked: string | null;
  /** What a chosen repeat does ("Monthly on the 8th. Penny adds the next one on its date…"). */
  repeatNote: string | null;
  /** Your own trips. */
  trips: readonly Trip[];
  tripId: string;
  onTrip: (id: string) => void;
  /** Off when the purchase goes to a household or shared trip: the trip is the Split page's. */
  showTrips: boolean;
  /** A shared trip to name in the footnote ("Shared trips, like Lisbon, are under Split."). */
  sharedTrip: string | null;
  note: string;
  onNote: (note: string) => void;
}) {
  const ids = { repeat: useId(), note: useId(), inbox: useId(), trip: useId() };
  const inbox = useInboxStatus();
  const emailed = inbox.enabled ? pickable(inbox.items) : [];
  const choices: (Pick<Trip, "id" | "name"> & { detail: string | null })[] = [{ id: "", name: "No trip", detail: null }, ...trips.map((trip) => ({ id: trip.id, name: trip.name, detail: tripDetail(trip) }))];

  return (
    <div className="purchase-details">
      <section className="purchase-details__section">
        {wide ? (
          <>
            <h3 className="entry-label">Receipt</h3>
            <ReceiptField value={receipt} onChange={onReceipt} onBusyChange={onBusy} variant="drop" detail="A photo or PDF" inbox={false} />
            {emailed.length > 0 ? (
              <>
                <div className="purchase-details__head">
                  <h3 id={ids.inbox} className="entry-label">
                    From Inbox
                  </h3>
                  <span>Emailed to your Penny address</span>
                </div>
                <ul className="purchase-details__group" aria-labelledby={ids.inbox}>
                  {emailed.map((item) => (
                    <InboxRow key={item.id} item={item} attached={receipt !== null && item.files.some((file) => file.receiptId === receipt.id)} onAttach={onReceipt} />
                  ))}
                </ul>
              </>
            ) : null}
          </>
        ) : (
          <>
            <h3 className="entry-label">Receipt</h3>
            <ReceiptField value={receipt} onChange={onReceipt} onBusyChange={onBusy} variant="buttons" />
            {emailed.length > 0 && !receipt ? <p className="note">From Inbox lists the receipts emailed to your Penny address.</p> : null}
          </>
        )}
      </section>

      <section className="purchase-details__section">
        <ChoiceGroup<Repeat>
          legend="Repeat"
          name="purchase-repeat"
          value={repeat}
          describedBy={ids.repeat}
          onChange={onRepeat}
          options={[
            { value: "none", label: "Never" },
            { value: "weekly", label: "Weekly", disabled: Boolean(repeatBlocked) },
            { value: "monthly", label: "Monthly", disabled: Boolean(repeatBlocked) },
            { value: "yearly", label: "Yearly", disabled: Boolean(repeatBlocked) },
          ]}
        />
        <p id={ids.repeat} className="note">
          {repeatBlocked ?? repeatNote ?? "Repeating creates a schedule you can pause in Recurring."}
        </p>
      </section>

      {showTrips ? (
        <section className="purchase-details__section">
          <fieldset className="choices entry-trips" {...(sharedTrip ? { "aria-describedby": ids.trip } : {})}>
            <legend className="entry-label">Trip</legend>
            <div className="entry-trips__list">
              {choices.map((trip) => (
                <label key={trip.id || "none"} className={trip.detail ? "entry-trip entry-trip--shared" : "entry-trip"}>
                  <input type="radio" name="purchase-trip" value={trip.id} checked={tripId === trip.id} onChange={() => { onTrip(trip.id); }} />
                  <Icon name={trip.id ? "airplane" : "close"} size={18} />
                  {trip.detail ? (
                    <span className="entry-trip__name">
                      {trip.name}
                      <span className="entry-trip__sub">{trip.detail}</span>
                    </span>
                  ) : (
                    <span>{trip.name}</span>
                  )}
                  {tripId === trip.id ? <Icon name="checkmark" size={18} weight={48} /> : null}
                </label>
              ))}
            </div>
          </fieldset>
          {sharedTrip ? (
            <p id={ids.trip} className="note">
              {wide ? `Shared trips, like ${sharedTrip}, are under Split.` : `Shared trips, like ${sharedTrip}, are under Split, so the expense is shared with the trip.`}
            </p>
          ) : null}
        </section>
      ) : null}

      <section className="purchase-details__section">
        <label htmlFor={ids.note} className="entry-label">
          Note
        </label>
        <textarea id={ids.note} className="entry-note" maxLength={1000} placeholder="Anything you'd like to remember" value={note} onChange={(event) => { onNote(event.currentTarget.value); }} />
      </section>
    </div>
  );
}

/** One emailed receipt in place (`web-capture-details`): "Acme Store", "Nov 6 · Order 4412 · 2 files", Attach. */
function InboxRow({ item, attached, onAttach }: { item: ReceiptInboxItem; attached: boolean; onAttach: (receipt: Receipt) => void }) {
  const sender = senderName(item.from);
  const files = openFiles(item);
  const file = preselectFile({ files }) ?? files[0];
  const detail = [receivedText(item.receivedAt), orderText(item.subject), filesCount(item.files.length)].filter(Boolean).join(" · ");
  return (
    <li className="purchase-details__row">
      <span className="purchase-details__icon" aria-hidden="true">
        <Icon name="receipt" size={20} />
      </span>
      <span className="purchase-details__text">
        <b>{sender}</b>
        <span>{detail}</span>
      </span>
      {attached ? (
        <span className="purchase-details__attached">
          <Icon name="checkmark" size={16} weight={48} />
          Attached
        </span>
      ) : (
        <Button
          aria-label={`Attach the ${sender} receipt`}
          disabled={!file}
          onClick={() => {
            if (file) onAttach(asReceipt(file));
          }}
        >
          Attach
        </Button>
      )}
    </li>
  );
}
