import { useEffect, useId, useRef } from "react";
import type { Household } from "../../api/schemas";
import { Button } from "../../design/controls";
import { Dialog } from "../../design/ModalDialog";
import type { PersonalSplit, SharedSplit } from "./split";
import { SplitPage } from "./SplitPage";
import { useSplit, type SplitStart } from "./useSplit";

/** What Done confirms: Just me with the personal split, or a household with who paid and the shares (typed in the currency paid). */
export type SplitResult = { household: null; personal: PersonalSplit } | { household: Household; shared: SharedSplit; personal: PersonalSplit };

/**
 * The entry forms' Split view: the purchase inbox's Split page (`SplitPage`) in a dialog over the
 * form, the same on phone, tablet and desktop. It opens from the entry form's Split and Household
 * rows and from the shared expense form's Household row. Nothing changes in the form until Done;
 * Cancel, Close and Esc leave it as it was. Done is off while the split can't be confirmed: with
 * no amount yet, only All mine, a number of people or a household's equal split can be.
 */
export function SplitDialog({
  home,
  subject,
  choices,
  amount,
  code,
  date,
  rateInput,
  rateInputBase,
  start,
  problem,
  focusShare = false,
  onDone,
  onClose,
}: {
  home: string;
  /** The entry's title, named under the dialog's with its amount ("Dinner with friends · $74.40"). */
  subject?: string;
  /** Where it can go besides Just me; empty shows the personal split alone. */
  choices: Household[];
  amount: string;
  code: string;
  date: string;
  rateInput: string | null;
  rateInputBase?: string;
  start: SplitStart;
  /** What the form refused about the personal split, shown until it is changed. */
  problem?: string | undefined;
  /** Open on the personal split's field (the form refused it). */
  focusShare?: boolean;
  onDone: (result: SplitResult) => void;
  onClose: () => void;
}) {
  const split = useSplit({ home, choices, amount, code, date, rateInput, rateInputBase, start, byEmail: true });
  const body = useRef<HTMLDivElement>(null);
  const hintId = useId();
  useEffect(() => {
    if (focusShare) body.current?.querySelector<HTMLInputElement>(".purchase-split__stepper input, .purchase-split__field input")?.focus();
    // Only on open.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const untouched = split.targetId === (start.targetId ?? null) && split.personal.mode === (start.personal?.mode ?? "full") && split.personal.input === (start.personal?.input ?? "");
  const refused = problem && untouched && !split.household && !split.page.personal.error ? problem : null;
  const hint = refused ?? split.hint;

  function done() {
    if (!split.ready) return;
    onDone(split.household ? { household: split.household, shared: split.shared, personal: split.personal } : { household: null, personal: split.personal });
  }

  return (
    <Dialog
      title="Split"
      subtitle={[subject?.trim(), split.amountMinor === null ? null : split.page.money(split.amountMinor)].filter(Boolean).join(" · ") || undefined}
      grouped
      className="split-dialog"
      onClose={onClose}
      actions={
        <>
          <Button variant="secondary" onClick={onClose}>
            Cancel
          </Button>
          <Button variant="primary" disabled={!split.ready} aria-describedby={hint ? hintId : undefined} onClick={done}>
            Done
          </Button>
        </>
      }
    >
      <div ref={body} className="split-dialog__body">
        <SplitPage {...split.page} hideTarget={!split.canShare} listTarget emptyNote="Enter the amount to see each share." />
        {hint ? (
          <p id={hintId} className={refused ? "form-error" : "purchase-split__note"} role="status">
            {hint}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}
