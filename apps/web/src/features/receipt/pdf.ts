/**
 * A minimal PDF writer (MAZ-296's Download PDF), so the receipt needs no new dependency: each page
 * is one JPEG drawn full size, on a page as large as the image (one page per slip: the receipt,
 * then Subtotals when added). JPEG goes in as is (DCTDecode); nothing is uploaded.
 */

export interface PdfPage {
  /** JPEG bytes. */
  jpeg: Uint8Array;
  /** The image's size in pixels. */
  pixels: { width: number; height: number };
  /** The page's size in points (1/72 inch). */
  points: { width: number; height: number };
}

const encoder = new TextEncoder();
const num = (value: number) => (Math.round(value * 100) / 100).toString();

/** The PDF file of `pages`, with `title` in its document information. */
export function pdfDocument(pages: readonly PdfPage[], title: string): Uint8Array {
  if (!pages.length) throw new Error("A PDF needs a page.");
  const chunks: Uint8Array[] = [];
  const offsets: number[] = [];
  let length = 0;
  const push = (part: string | Uint8Array) => {
    const bytes = typeof part === "string" ? encoder.encode(part) : part;
    chunks.push(bytes);
    length += bytes.length;
  };
  const object = (id: number, body: string, stream?: Uint8Array) => {
    offsets[id] = length;
    push(`${String(id)} 0 obj\n${body}\n`);
    if (stream) {
      push("stream\n");
      push(stream);
      push("\nendstream\n");
    }
    push("endobj\n");
  };
  // Objects: 1 catalog, 2 page tree, 3 info, then per page: page, content, image.
  const pageId = (index: number) => 4 + index * 3;
  push("%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n");
  object(1, "<< /Type /Catalog /Pages 2 0 R >>");
  object(2, `<< /Type /Pages /Count ${String(pages.length)} /Kids [${pages.map((_, index) => `${String(pageId(index))} 0 R`).join(" ")}] >>`);
  object(3, `<< /Title ${pdfText(title)} /Producer (Penny) >>`);
  pages.forEach((page, index) => {
    const id = pageId(index);
    const { width, height } = page.points;
    const draw = encoder.encode(`q ${num(width)} 0 0 ${num(height)} 0 0 cm /Im0 Do Q`);
    object(id, `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${num(width)} ${num(height)}] /Resources << /XObject << /Im0 ${String(id + 2)} 0 R >> >> /Contents ${String(id + 1)} 0 R >>`);
    object(id + 1, `<< /Length ${String(draw.length)} >>`, draw);
    object(id + 2, `<< /Type /XObject /Subtype /Image /Width ${String(page.pixels.width)} /Height ${String(page.pixels.height)} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${String(page.jpeg.length)} >>`, page.jpeg);
  });
  const count = 4 + pages.length * 3;
  const xref = length;
  push(`xref\n0 ${String(count)}\n0000000000 65535 f \n`);
  for (let id = 1; id < count; id += 1) push(`${String(offsets[id] ?? 0).padStart(10, "0")} 00000 n \n`);
  push(`trailer\n<< /Size ${String(count)} /Root 1 0 R /Info 3 0 R >>\nstartxref\n${String(xref)}\n%%EOF\n`);
  const out = new Uint8Array(length);
  let at = 0;
  for (const chunk of chunks) {
    out.set(chunk, at);
    at += chunk.length;
  }
  return out;
}

/** Text for the document information, as UTF-16BE with its byte order mark, in hex: any language. */
export function pdfText(value: string): string {
  let hex = "FEFF";
  for (let index = 0; index < value.length; index += 1) hex += value.charCodeAt(index).toString(16).toUpperCase().padStart(4, "0");
  return `<${hex}>`;
}
