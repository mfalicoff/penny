import type { Slip } from "./model";
import { canvasBlob, drawSlip, SLIP_WIDTH } from "./draw";
import { pdfDocument, type PdfPage } from "./pdf";

/** A till's 80 mm in points: the PDF's page width. */
export const PAGE_WIDTH_POINTS = (80 / 25.4) * 72;

/** The receipt's PDF: one page per slip, each 80 mm wide and as long as the slip. */
export async function receiptPdf(slips: readonly Slip[], title: string): Promise<Blob> {
  const pages: PdfPage[] = [];
  for (const slip of slips) {
    // White behind the torn edge: JPEG has no transparency.
    const canvas = drawSlip(slip, 3, "#FFFFFF");
    const jpeg = new Uint8Array(await (await canvasBlob(canvas, "image/jpeg", 0.92)).arrayBuffer());
    const points = PAGE_WIDTH_POINTS / SLIP_WIDTH / 3;
    pages.push({ jpeg, pixels: { width: canvas.width, height: canvas.height }, points: { width: canvas.width * points, height: canvas.height * points } });
  }
  return new Blob([pdfDocument(pages, title) as BlobPart], { type: "application/pdf" });
}

/** Saves `blob` as `name` through the browser's own download. */
export function download(blob: Blob, name: string): void {
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  // The click has already started the download; let it read the URL first.
  window.setTimeout(() => {
    URL.revokeObjectURL(url);
  }, 1_000);
}
