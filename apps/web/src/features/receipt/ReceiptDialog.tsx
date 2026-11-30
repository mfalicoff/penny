import { useQuery } from "@tanstack/react-query";
import { useEffect, useId, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { householdExpensesQuery, monthRecapQuery, tripSettlementQuery } from "../../api/households";
import type { HouseholdDetail } from "../../api/schemas";
import { useAccountEmail } from "../../auth/account";
import { cx, Kbd } from "../../design/controls";
import { Icon } from "../../design/Icon";
import { ModalDialog } from "../../design/ModalDialog";
import { distance, motionMode, play } from "../../design/motion";
import { ErrorState, LoadingState, useToast } from "../../design/states";
import { currentMonth, monthLabel } from "../households/model";
import { download, receiptPdf } from "./files";
import { csvFile, fileName, receiptDocument, receiptMonths, type ReceiptDocument, type Slip } from "./model";
import { slipImage } from "./draw";
import { Paper } from "./Paper";
import { ReceiptGlyph } from "./ReceiptGlyph";

/**
 * Print a receipt of a household's month or a whole shared trip (MAZ-296; cards
 * `web-household-receipt`, `web-trip-receipt`, `web-household-receipt-empty`, `web-receipt-print`).
 * The paper hangs from a printer's slot on the left, with Receipt and Subtotals above it; the
 * month (or the whole trip), the Subtotals page checkbox and the actions are on the right. It's
 * made here, in the browser, from the expenses and reimbursements the household page already
 * reads; nothing is uploaded. Print uses the browser's print with a print-friendly view (black on
 * white, 80 mm wide); ⌘P prints the same view while the dialog is open.
 *
 * Motion (docs/design/motion.md, The household and trip receipt): each time a receipt is ready the
 * paper feeds out of the slot (`emphasized`, `standard` easing), then tears off and drops `nudge`
 * (`quick`). Another month slides the paper back into the slot (`quick`, `exit`) and prints the
 * new one. Receipt and Subtotals crossfade (`quick`). Reduced motion: the paper fades in. The
 * actions work throughout: nothing waits for the paper.
 */
export function ReceiptDialog({ detail, onClose, now = new Date() }: { detail: HouseholdDetail; onClose: () => void; now?: Date }) {
  const email = useAccountEmail();
  const { household } = detail;
  const trip = Boolean(household.trip);
  const titleId = useId();
  const includeId = useId();
  const includeHint = useId();
  const monthId = useId();
  const [printedAt] = useState(now);
  const thisMonth = currentMonth(printedAt);
  const [month, setMonth] = useState(thisMonth);
  const [part, setPart] = useState<Slip["part"]>("receipt");
  const [withSubtotals, setWithSubtotals] = useState(false);
  const [announced, setAnnounced] = useState("");
  const [busy, setBusy] = useState<"pdf" | "image" | null>(null);
  const toast = useToast();
  const recap = useQuery({ ...monthRecapQuery(email, household.id, month), enabled: !trip });
  const expenses = useQuery({ ...householdExpensesQuery(email, household.id), enabled: trip });
  const settlement = useQuery({ ...tripSettlementQuery(email, household.id), enabled: trip });
  const months = useMemo(() => {
    const list = receiptMonths(household.createdAt, thisMonth);
    return list.includes(month) ? list : [...list, month].sort().reverse();
  }, [household.createdAt, thisMonth, month]);

  const recapNow = recap.data?.month === month ? recap.data : undefined;
  const listed = trip ? expenses.data : recapNow?.expenses;
  const paid = trip ? settlement.data?.reimbursements : recapNow?.reimbursements;
  const failed = trip ? expenses.isError || settlement.isError : recap.isError;
  const doc = useMemo<ReceiptDocument | null>(
    () => (listed && paid ? receiptDocument({ detail, expenses: listed, reimbursements: paid, month: trip ? null : month, now: printedAt }) : null),
    [listed, paid, detail, trip, month, printedAt],
  );
  const ready = doc !== null;
  const off = !ready || doc.empty;
  const shown = doc ? (part === "subtotals" && !doc.empty ? doc.subtotalsSlip : doc.receiptSlip) : null;

  // ---- motion ----
  const view = useRef<HTMLDivElement>(null);
  const move = useRef<HTMLDivElement>(null);
  const printKey = doc ? `${doc.file}:${String(doc.receipt.lines.length)}:${String(doc.receipt.totalCents)}` : null;
  useLayoutEffect(() => {
    if (!printKey) return;
    if (view.current) view.current.scrollTop = 0;
    const mode = motionMode();
    const paper = move.current;
    if (!paper || mode === "off") return;
    if (mode === "reduced") {
      play(paper, [{ opacity: 0 }, { opacity: 1 }], { duration: "quick", mode });
      return;
    }
    // Feeds only what fits: the rest of a long receipt is already there when you scroll.
    const visible = Math.min(paper.offsetHeight, view.current?.clientHeight ?? paper.offsetHeight);
    paper.classList.add("receipt-move--feeding");
    const feed = play(paper, [{ transform: `translateY(${String(-visible)}px)` }, { transform: "translateY(0)" }], { duration: "emphasized", mode });
    const tear = () => {
      paper.classList.remove("receipt-move--feeding");
      play(paper, [{ transform: "translateY(0)" }, { transform: `translateY(${String(distance("nudge", mode))}px)` }, { transform: "translateY(0)" }], { duration: "quick", mode });
    };
    if (feed) feed.onfinish = tear;
    else tear();
    return () => {
      if (feed) feed.onfinish = null;
      feed?.cancel();
      paper.classList.remove("receipt-move--feeding");
    };
  }, [printKey]);

  function pickMonth(next: string) {
    if (next === month) return;
    const mode = motionMode();
    const paper = move.current;
    if (mode === "full" && paper && ready) {
      const visible = Math.min(paper.offsetHeight, view.current?.clientHeight ?? paper.offsetHeight);
      const out = play(paper, [{ transform: "translateY(0)" }, { transform: `translateY(${String(-visible)}px)` }], { duration: "quick", exit: true, fill: "forwards", mode });
      if (out) {
        out.onfinish = () => {
          setMonth(next);
          out.cancel();
        };
        return;
      }
    }
    setMonth(next);
  }

  function pickPart(next: Slip["part"]) {
    if (next === part) return;
    setPart(next);
    const mode = motionMode();
    if (mode !== "off") play(move.current, [{ opacity: 0 }, { opacity: 1 }], { duration: "quick", mode });
  }

  // ---- actions ----
  const slips = doc ? [doc.receiptSlip, ...(withSubtotals ? [doc.subtotalsSlip] : [])] : [];
  const say = (message: string) => {
    setAnnounced(message);
  };

  async function savePdf() {
    if (!doc) return;
    setBusy("pdf");
    try {
      download(await receiptPdf(slips, `${doc.name} · ${doc.title}`), `${doc.file}.pdf`);
      say(`Downloaded ${doc.file}.pdf`);
    } catch {
      toast.show({ title: "Penny couldn't make the PDF", detail: "Print it and save it as a PDF instead.", tone: "error" });
      say("Penny couldn't make the PDF.");
    } finally {
      setBusy(null);
    }
  }

  async function saveImage() {
    if (!doc) return;
    setBusy("image");
    try {
      download(await slipImage(doc.receiptSlip), `${doc.file}.png`);
      say(`Downloaded ${doc.file}.png`);
    } catch {
      toast.show({ title: "Penny couldn't make the image", tone: "error" });
      say("Penny couldn't make the image.");
    } finally {
      setBusy(null);
    }
  }

  async function copyImage() {
    if (!doc) return;
    try {
      // The promise keeps the click's permission in Safari while the image is drawn.
      await navigator.clipboard.write([new ClipboardItem({ "image/png": slipImage(doc.receiptSlip) })]);
      toast.show({ title: "Image copied" });
      say("Image copied");
    } catch {
      toast.show({ title: "Penny couldn't copy the image", detail: "Download it instead.", tone: "error" });
      say("Penny couldn't copy the image. Download it instead.");
    }
  }

  function saveCsv() {
    if (!doc) return;
    download(csvFile(doc), `${doc.file}.csv`);
    say(`Downloaded ${doc.file}.csv`);
  }

  const file = doc?.file ?? fileName(household.name, trip ? null : month);
  const monthIndex = months.indexOf(month);
  const emptyMonth = monthLabel(month).split(" ")[0] ?? month;

  return (
    <>
      <ModalDialog labelledBy={titleId} onClose={onClose} panelClassName="pk-dialog receipt-dialog">
        <div className="pk-dialog__head">
          <h2 id={titleId}>
            Receipt <small className="receipt-dialog__name">{household.name}</small>
          </h2>
          <button type="button" className="wbtn wbtn--icon receipt-dialog__close" aria-label="Close" onClick={onClose}>
            <Icon name="close" size={16} weight={44} />
          </button>
        </div>
        <div className="receipt-dialog__body">
          <div className="receipt-dialog__paper">
            <div className="receipt-chips" role="group" aria-label="Page">
              <button type="button" className={cx("receipt-chip", part === "receipt" && "receipt-chip--on")} aria-pressed={part === "receipt"} onClick={() => { pickPart("receipt"); }}>
                Receipt
              </button>
              <button type="button" className={cx("receipt-chip", part === "subtotals" && !off && "receipt-chip--on")} aria-pressed={part === "subtotals" && !off} disabled={off} onClick={() => { pickPart("subtotals"); }}>
                Subtotals
              </button>
            </div>
            <div className={cx("receipt-stage", doc?.empty && "receipt-stage--empty")}>
              <div className="receipt-slot" aria-hidden="true" />
              {/* Focusable so the keyboard can scroll a long receipt. */}
              <div ref={view} className="receipt-view" tabIndex={0} role="region" aria-label={part === "subtotals" ? "Subtotals" : "Receipt"}>
                <div ref={move} className="receipt-move">
                  {shown ? (
                    <Paper slip={shown} label={shown.part === "subtotals" ? `Subtotals for ${household.name}` : `Receipt for ${household.name}`} />
                  ) : failed ? (
                    <ErrorState title="Penny couldn't load the expenses" onRetry={() => void (trip ? Promise.all([expenses.refetch(), settlement.refetch()]) : recap.refetch())}>
                      Check your connection and try again.
                    </ErrorState>
                  ) : (
                    <LoadingState label="Printing the receipt…" />
                  )}
                </div>
              </div>
              <div className="receipt-fade" aria-hidden="true" />
            </div>
            {doc?.empty ? (
              <p className="receipt-note">
                <b>{trip ? "No shared expenses on this trip yet" : `No shared expenses in ${emptyMonth}`}</b>
                {trip ? "Add one and print its receipt." : "Pick another month to print its receipt."}
              </p>
            ) : null}
          </div>
          <div className="receipt-dialog__side">
            {trip && household.trip ? (
              <>
                <h3 className="receipt-label">Period</h3>
                <p className="receipt-whole">
                  <Icon name="airplane" size={16} />
                  {doc?.period ?? "Whole trip"}
                </p>
              </>
            ) : (
              <>
                <h3 className="receipt-label" id={monthId}>
                  Month
                </h3>
                <div className="receipt-month" role="group" aria-labelledby={monthId}>
                  <button type="button" className="receipt-month__step" aria-label="Previous month" disabled={monthIndex >= months.length - 1} onClick={() => { pickMonth(months[monthIndex + 1] ?? month); }}>
                    <Icon name="chevron-back" size={15} weight={48} />
                  </button>
                  <label className="receipt-month__pick">
                    <span aria-hidden="true">{monthLabel(month)}</span>
                    <select aria-label="Month" value={month} onChange={(event) => { pickMonth(event.currentTarget.value); }}>
                      {months.map((value) => (
                        <option key={value} value={value}>
                          {value === thisMonth ? `${monthLabel(value)} (this month)` : monthLabel(value)}
                        </option>
                      ))}
                    </select>
                  </label>
                  <button type="button" className="receipt-month__step" aria-label="Next month" disabled={monthIndex <= 0} onClick={() => { pickMonth(months[monthIndex - 1] ?? month); }}>
                    <Icon name="chevron-forward" size={15} weight={48} />
                  </button>
                </div>
              </>
            )}
            <h3 className="receipt-label">Subtotals page</h3>
            <label className={cx("receipt-include", off && "receipt-include--off")}>
              <input id={includeId} type="checkbox" checked={withSubtotals && !off} disabled={off} aria-describedby={includeHint} onChange={(event) => { setWithSubtotals(event.currentTarget.checked); }} />
              <span>
                Add the Subtotals page to the PDF and print
                <small id={includeHint}>By category and by person, on a page of its own</small>
              </span>
            </label>
            <h3 className="receipt-label">Receipt</h3>
            <div className="receipt-actions">
              <button type="button" className="wbtn wbtn--primary receipt-action" disabled={off} onClick={() => { window.print(); }}>
                <ReceiptGlyph name="print" />
                Print
                <Kbd>⌘P</Kbd>
              </button>
              <button type="button" className="wbtn receipt-action" disabled={off} aria-busy={busy === "pdf"} onClick={() => void savePdf()}>
                <Icon name="document-text" size={16} weight={44} />
                Download PDF
                <span className="receipt-action__file">{file}.pdf</span>
              </button>
              <button type="button" className="wbtn receipt-action" disabled={off} aria-busy={busy === "image"} onClick={() => void saveImage()}>
                <Icon name="image" size={16} weight={44} />
                Download image
                <span className="receipt-action__file">{file}.png</span>
              </button>
              <button type="button" className="wbtn receipt-action" disabled={off} onClick={() => void copyImage()}>
                <Icon name="copy" size={16} weight={44} />
                Copy image
              </button>
            </div>
            <h3 className="receipt-label">Spreadsheet</h3>
            <div className="receipt-actions">
              <button type="button" className="wbtn receipt-action" disabled={off} onClick={saveCsv}>
                <ReceiptGlyph name="grid-sheet" />
                Download for Excel
                <span className="receipt-action__file">{file}.csv</span>
              </button>
            </div>
            <div className="receipt-fine">
              <p>Every shared expense with who paid and each member's share, in the same CSV format as Settings › Export data.</p>
              <p>Only shared expenses. Penny leaves out notes, receipt files, accounts and Only you entries.</p>
            </div>
            <p role="status" className="visually-hidden">
              {announced}
            </p>
          </div>
        </div>
      </ModalDialog>
      {doc && !doc.empty ? <PrintView doc={doc} slips={slips} /> : null}
    </>
  );
}

/**
 * What the browser prints while the dialog is open (`web-receipt-print`): black on white, the
 * receipt at a till's 80 mm width at the top of each page, carrying on to the next page without
 * splitting a line, and Subtotals on a page of its own when added. The page footer names the
 * receipt and counts the pages.
 */
function PrintView({ doc, slips }: { doc: ReceiptDocument; slips: Slip[] }) {
  const footer = `${doc.name} · ${doc.title}`.replace(/["\\]/g, (char) => `\\${char}`);
  useEffect(() => {
    globalThis.document.documentElement.classList.add("receipt-printing");
    return () => {
      globalThis.document.documentElement.classList.remove("receipt-printing");
    };
  }, []);
  return createPortal(
    <div className="receipt-print" aria-hidden="true">
      <style>{`@page { @bottom-left { content: "${footer}"; } }`}</style>
      {slips.map((slip) => (
        <div key={slip.part} className="receipt-print__slip">
          <Paper slip={slip} label={slip.part === "subtotals" ? "Subtotals" : "Receipt"} print />
        </div>
      ))}
    </div>,
    globalThis.document.body,
  );
}
