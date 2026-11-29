import type { Receipt } from "@domain/ledger.ts";
import { useQueryClient } from "@tanstack/react-query";
import { useEffect, useId, useRef, useState, type DragEvent, type ReactNode } from "react";
import { ApiError } from "../../api/client";
import { checkReceiptFile, formatBytes, isServedReceipt, RECEIPT_ACCEPT, RECEIPT_MESSAGES, ReceiptFileError, receiptKind, uploadReceipt } from "../../api/receipts";
import { expireSession } from "../../auth/lifecycle";
import { Button, cx } from "../../design/controls";
import { Icon, TrayIcon } from "../../design/Icon";
import { useOnline } from "../../design/states";
import "../../design/receipts.css";
import { InboxPicker, pickable, useEmailedReceiptIds } from "../receiptInbox/InboxPicker";
import { useInboxStatus } from "../receiptInbox/useInbox";
import { ReceiptPreviewDialog } from "./ReceiptPreviewDialog";

/** Said when an emailed receipt is removed from an entry (MAZ-184): the server returns it to the inbox. */
export const BACK_TO_INBOX = "The receipt goes back to your inbox.";

type Phase =
  | { kind: "idle" }
  | { kind: "uploading"; file: File; progress: number | null }
  | { kind: "failed"; file: File | null; message: string };

const IMAGE_ACCEPT = RECEIPT_ACCEPT.split(",")
  .filter((type) => type.startsWith("image/") || (type.startsWith(".") && type !== ".pdf"))
  .join(",");

interface ReceiptFieldProps {
  /** The linked receipt, or null for none. */
  value: Receipt | null;
  onChange: (receipt: Receipt | null) => void;
  /** Reports whether an upload is in progress, so the form can hold Save until it ends. */
  onBusyChange?: (busy: boolean) => void;
  /** Shown under the controls, e.g. who can see the receipt. */
  hint?: ReactNode;
  /**
   * `card`: the section of More details (`iphone-entry-extras`): the attached file, then copper
   * Photo and File or PDF. `drop`: the web card's drop zone, "Drop a receipt or browse".
   * `buttons`: the purchase's Receipt, repeat, trip at phone width (`web-capture-details-phone`):
   * the attached file, then copper Photo or file | From Inbox.
   */
  variant?: "default" | "card" | "drop" | "buttons";
  /** The drop zone's second line ("A photo or PDF", `web-capture-details`). */
  detail?: ReactNode;
  /** Offer From inbox here. Off where the page lists the emailed receipts itself (`web-capture-details`). */
  inbox?: boolean;
}

/**
 * Receipt attach, upload and preview inside a form (specimens `entry-extras`, `receipt-upload`;
 * web `add-entry` drop zone). Choose a photo or a file, or drop one: it is checked against the
 * server's rules, uploaded with progress and a Cancel, and on success linked to the form's draft,
 * which keeps it until Save, Discard or sign-out. A failed upload keeps the file for Try again.
 * Removing only unlinks; there is no receipt delete. The server deletes a receipt
 * nothing links to once it is past its retention (MAZ-165).
 */
export function ReceiptField({ value, onChange, onBusyChange, hint, variant = "default", detail, inbox: offerInbox = true }: ReceiptFieldProps) {
  const queryClient = useQueryClient();
  const online = useOnline();
  const ids = { label: useId(), hint: useId(), status: useId() };
  const [phase, setPhase] = useState<Phase>({ kind: "idle" });
  const [announcement, setAnnouncement] = useState("");
  const [preview, setPreview] = useState(false);
  const [dragging, setDragging] = useState(false);
  // Sizes of files uploaded here; a receipt loaded with the entry has no size in its link.
  const [sizes, setSizes] = useState<Record<string, number>>({});
  // Emailed receipts (MAZ-184): From inbox is a third source while the inbox has something to attach.
  const inbox = useInboxStatus();
  const [picking, setPicking] = useState(false);
  const emailed = useEmailedReceiptIds(inbox.enabled && value !== null);
  const [returned, setReturned] = useState(false);
  const fromInbox = offerInbox && inbox.enabled && pickable(inbox.items).length > 0;
  const controllerRef = useRef<AbortController | null>(null);
  const photoInputRef = useRef<HTMLInputElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const attachRef = useRef<HTMLButtonElement>(null);
  const rootRef = useRef<HTMLDivElement>(null);
  const busyRef = useRef(onBusyChange);
  useEffect(() => {
    busyRef.current = onBusyChange;
  }, [onBusyChange]);

  const uploading = phase.kind === "uploading";
  useEffect(() => {
    busyRef.current?.(uploading);
  }, [uploading]);

  // Leaving the form (Keep draft, Escape, a page change) cancels an upload still in flight.
  useEffect(
    () => () => {
      controllerRef.current?.abort();
      busyRef.current?.(false);
    },
    [],
  );

  // Back to Photo after an upload ends, a cancel, a dismissed error or a removal, unless the
  // person has moved on to another field meanwhile.
  const focusAttach = () => {
    setTimeout(() => {
      const active = document.activeElement;
      if (!active || active === document.body || rootRef.current?.contains(active)) attachRef.current?.focus();
    }, 0);
  };

  /** Links `next` (or nothing). An emailed receipt it replaces goes back to the inbox when the entry saves. */
  function link(next: Receipt | null) {
    setReturned(Boolean(value && emailed.has(value.id) && value.id !== next?.id));
    onChange(next);
  }

  async function start(file: File) {
    controllerRef.current?.abort();
    const controller = new AbortController();
    controllerRef.current = controller;
    setAnnouncement("");
    setPhase({ kind: "uploading", file, progress: null });
    try {
      const mime = await checkReceiptFile(file);
      const receipt = await uploadReceipt(file, mime, {
        signal: controller.signal,
        onProgress: (fraction) => {
          if (!controller.signal.aborted) setPhase({ kind: "uploading", file, progress: fraction });
        },
      });
      if (controller.signal.aborted) return;
      setSizes((previous) => ({ ...previous, [receipt.id]: file.size }));
      link(receipt);
      setPhase({ kind: "idle" });
      setAnnouncement(`${receipt.name} attached. It's saved with the entry when you press Save.`);
      focusAttach();
    } catch (error) {
      if (controller.signal.aborted || (error instanceof DOMException && error.name === "AbortError")) return;
      if (error instanceof ApiError && error.status === 401) void expireSession(queryClient);
      const message = error instanceof ReceiptFileError || error instanceof ApiError ? error.message : RECEIPT_MESSAGES.failed;
      // A file the rules refuse can't succeed on retry; a network or server failure can.
      const retryable = !(error instanceof ReceiptFileError) && !(error instanceof ApiError && error.isClientError);
      setPhase({ kind: "failed", file: retryable ? file : null, message });
    } finally {
      if (controllerRef.current === controller) controllerRef.current = null;
    }
  }

  function cancel() {
    controllerRef.current?.abort();
    controllerRef.current = null;
    setPhase({ kind: "idle" });
    setAnnouncement("Upload cancelled. Nothing was attached.");
    focusAttach();
  }

  function dismiss() {
    setPhase({ kind: "idle" });
    focusAttach();
  }

  function picked(files: FileList | null, input: HTMLInputElement | null) {
    const file = files?.[0];
    // Clear the input so choosing the same file again (after a failure) still fires.
    if (input) input.value = "";
    if (file) void start(file);
  }

  function onDrop(event: DragEvent<HTMLDivElement>) {
    event.preventDefault();
    setDragging(false);
    if (!online || uploading) return;
    picked(event.dataTransfer.files, null);
  }

  const served = value ? isServedReceipt(value) : false;
  const disabled = !online || uploading;
  const size = value ? sizes[value.id] : undefined;
  const replacing = value !== null;
  const attachment = value ? (
    <>
      <span className="receipt-att__thumb" aria-hidden="true">
        <Icon name={value.mime === "application/pdf" ? "document-text" : value.mime ? "image" : "receipt"} size={22} />
      </span>
      <span className="receipt-att__text">
        <b>{value.name || "Receipt"}</b>
        <span>
          {value.mime ? receiptKind(value.mime) : "Attached"}
          {size !== undefined ? ` · ${formatBytes(size)}` : ""}
        </span>
      </span>
    </>
  ) : null;

  return (
    <div ref={rootRef} className={cx("receipt-field", variant === "buttons" && "receipt-field--card", `receipt-field--${variant}`)} role="group" aria-labelledby={ids.label} aria-describedby={ids.hint}>
      <div id={ids.label} className={variant === "drop" || variant === "buttons" ? "visually-hidden" : "receipt-field__label"}>
        Receipt
      </div>
      {value ? (
        <div className="receipt-att">
          {(variant === "card" || variant === "buttons") && served ? (
            // The card has no Preview button: the file itself opens it.
            <button
              type="button"
              className="receipt-att__open"
              aria-label={`Preview ${value.name || "receipt"}`}
              onClick={() => {
                setPreview(true);
              }}
            >
              {attachment}
            </button>
          ) : (
            attachment
          )}
          {served && variant !== "card" && variant !== "buttons" ? (
            <Button
              variant="quiet"
              onClick={() => {
                setPreview(true);
              }}
              aria-label={`Preview ${value.name || "receipt"}`}
            >
              Preview
            </Button>
          ) : null}
          <Button
            variant="danger-quiet"
            icon="close"
            iconOnly
            aria-label={`Remove ${value.name || "receipt"}`}
            onClick={() => {
              const wasEmailed = emailed.has(value.id);
              link(null);
              setAnnouncement(`Receipt removed. Save to keep the entry without it.${wasEmailed ? ` ${BACK_TO_INBOX}` : ""}`);
              focusAttach();
            }}
          />
        </div>
      ) : null}

      {phase.kind === "uploading" ? (
        <div className="receipt-progress">
          <span className="receipt-att__thumb" aria-hidden="true">
            <Icon name="arrow-up" size={20} />
          </span>
          <span className="receipt-progress__body">
            <span className="receipt-progress__name">
              Uploading {phase.file.name}
              <span className="note"> · {formatBytes(phase.file.size)}</span>
            </span>
            <progress
              className="receipt-progress__bar"
              aria-label={`Uploading ${phase.file.name}`}
              max={1}
              {...(phase.progress === null ? {} : { value: phase.progress })}
            />
          </span>
          <Button variant="quiet" onClick={cancel}>
            Cancel upload
          </Button>
        </div>
      ) : null}

      {phase.kind === "failed" ? (
        <div className="receipt-error" role="alert">
          <Icon name="alert-circle" size={20} />
          <div className="receipt-error__body">
            <b>Couldn't attach the receipt</b>
            <span>
              {phase.message} {value ? "The receipt already attached is kept." : "Your entry is kept."}
            </span>
          </div>
          <span className="receipt-error__actions">
            {phase.file ? (
              <Button
                disabled={!online}
                onClick={() => {
                  if (phase.file) void start(phase.file);
                }}
              >
                Try again
              </Button>
            ) : null}
            <Button variant="quiet" onClick={dismiss}>
              Dismiss
            </Button>
          </span>
        </div>
      ) : null}

      <div
        className={cx("receipt-drop", dragging && "receipt-drop--over", disabled && "receipt-drop--off")}
        onDragOver={(event) => {
          if (disabled) return;
          event.preventDefault();
          event.dataTransfer.dropEffect = "copy";
          setDragging(true);
        }}
        onDragLeave={() => {
          setDragging(false);
        }}
        onDrop={onDrop}
      >
        {variant === "drop" ? (
          <span className="receipt-drop__hint">
            <Icon name="receipt" size={16} />
            <span aria-hidden="true">{replacing ? "Drop a file to replace it, or" : "Drop a receipt or"}</span>
            <button
              ref={attachRef}
              type="button"
              className="link-button receipt-drop__browse"
              aria-disabled={disabled || undefined}
              aria-label={replacing ? "Replace with a file or PDF" : "Attach a file or PDF"}
              onClick={() => {
                if (!disabled) fileInputRef.current?.click();
              }}
            >
              browse
            </button>
            {fromInbox ? (
              <Button icon="receipt" busy={disabled} aria-label={replacing ? "Replace with a receipt from your inbox" : "Attach a receipt from your inbox"} aria-haspopup="dialog" onClick={() => { setPicking(true); }}>
                From inbox
              </Button>
            ) : null}
            {detail ? <small className="receipt-drop__detail" aria-hidden="true">{detail}</small> : null}
          </span>
        ) : variant === "buttons" ? (
          <span className="receipt-drop__buttons receipt-drop__buttons--stacked">
            <Button ref={attachRef} busy={disabled} onClick={() => fileInputRef.current?.click()} aria-label={replacing ? "Replace with a photo or file" : "Attach a photo or file"}>
              <Icon name="image" size={22} />
              Photo or file
            </Button>
            {fromInbox ? (
              <Button busy={disabled} aria-label={replacing ? "Replace with a receipt from your inbox" : "Attach a receipt from your inbox"} aria-haspopup="dialog" onClick={() => { setPicking(true); }}>
                <TrayIcon size={22} />
                From Inbox
              </Button>
            ) : null}
          </span>
        ) : (
        <>
        <span className="receipt-drop__hint" aria-hidden="true">
          <Icon name="receipt" size={16} />
          {replacing ? "Drop a file to replace it, or" : "Drop a receipt here, or"}
        </span>
        <span className="receipt-drop__buttons">
          <Button
            ref={attachRef}
            icon="image"
            busy={disabled}
            onClick={() => photoInputRef.current?.click()}
            aria-label={replacing ? "Replace with a photo" : "Attach a photo"}
          >
            Photo
          </Button>
          <Button
            icon="document-text"
            busy={disabled}
            onClick={() => fileInputRef.current?.click()}
            aria-label={replacing ? "Replace with a file or PDF" : "Attach a file or PDF"}
          >
            File or PDF
          </Button>
          {fromInbox ? (
            <Button icon="receipt" busy={disabled} aria-label={replacing ? "Replace with a receipt from your inbox" : "Attach a receipt from your inbox"} aria-haspopup="dialog" onClick={() => { setPicking(true); }}>
              From inbox
            </Button>
          ) : null}
        </span>
        </>
        )}
        <input
          ref={photoInputRef}
          type="file"
          accept={IMAGE_ACCEPT}
          hidden
          tabIndex={-1}
          aria-label="Receipt photo"
          onChange={(event) => {
            picked(event.currentTarget.files, event.currentTarget);
          }}
        />
        <input
          ref={fileInputRef}
          type="file"
          accept={RECEIPT_ACCEPT}
          hidden
          tabIndex={-1}
          aria-label="Receipt file"
          onChange={(event) => {
            picked(event.currentTarget.files, event.currentTarget);
          }}
        />
      </div>
      <p id={ids.hint} className={variant !== "default" && online && !(value && !served) && !returned && !hint ? "visually-hidden" : "note"}>
        {online ? "Photos (JPEG, PNG, WebP, GIF, HEIC) or PDFs up to 10 MB." : "Connect to the internet to attach a receipt. The rest of the entry saves offline."}
        {value && !served ? " This receipt was added in the Penny app and opens there." : null}
        {returned ? ` ${BACK_TO_INBOX}` : null}
        {hint ? <> {hint}</> : null}
      </p>
      <p id={ids.status} className="visually-hidden" role="status">
        {announcement}
      </p>
      {picking ? (
        <InboxPicker
          onPick={(receipt) => {
            link(receipt);
            setPicking(false);
            setAnnouncement(`${receipt.name} attached. It's saved with the entry when you press Save.`);
            focusAttach();
          }}
          onClose={() => {
            setPicking(false);
          }}
        />
      ) : null}
      {preview && value ? (
        <ReceiptPreviewDialog
          receipt={value}
          onClose={() => {
            setPreview(false);
          }}
        />
      ) : null}
    </div>
  );
}
