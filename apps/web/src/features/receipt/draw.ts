import { ICON_SVG } from "@design-kit/src/icons";
import type { ReceiptRow, Slip } from "./model";

/**
 * Draws a receipt slip on a canvas, in the browser (MAZ-296), as the year in review's share image
 * is drawn (`features/year-review/shareImage.ts`): the same rows and measurements as the dialog's
 * paper (`receipt.css`), on thermal paper that is always light, because the image and the PDF are
 * what people send elsewhere. Nothing is uploaded.
 */

/** The slip's width in CSS pixels, as the dialog draws it. */
export const SLIP_WIDTH = 340;
/** The image's scale: 1020 pixels wide. */
export const SLIP_SCALE = 3;

const PAPER = "#FBFAF6";
const INK = "#1F1D1A";
const INK_2 = "#6A655E";
export const MONO = 'ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, "Liberation Mono", monospace';

const F = 12;
const LINE = F * 1.55;
const PAD_X = 18;
const PAD_TOP = 22;
const PAD_BOTTOM = 30;
const TOOTH = 6;
const BAR_PERIOD = 17;
const BARS: [number, number][] = [[0, 2], [5, 6], [8, 11], [13, 14]];

type Ink = { color?: string; weight?: 400 | 700; size?: number; spacing?: number };

interface Pen {
  context: CanvasRenderingContext2D;
  y: number;
  /** The By person columns' widths, as wide as their widest value (the paper's grid sets them the same way). */
  grid: number[];
}

const font = (weight: number, size: number) => `${String(weight)} ${String(size)}px ${MONO}`;

function text(pen: Pen, value: string, x: number, align: CanvasTextAlign, baseline: number, ink: Ink = {}) {
  const { context } = pen;
  context.font = font(ink.weight ?? 400, ink.size ?? F);
  context.fillStyle = ink.color ?? INK;
  context.textAlign = align;
  context.letterSpacing = `${String((ink.spacing ?? 0) * (ink.size ?? F))}px`;
  context.fillText(value, x, baseline);
  context.letterSpacing = "0px";
}

/** Text cut to `width` with an ellipsis, as the paper's line titles are. */
function fit(context: CanvasRenderingContext2D, value: string, width: number): string {
  if (context.measureText(value).width <= width) return value;
  let cut = value;
  while (cut.length > 1 && context.measureText(`${cut}…`).width > width) cut = cut.slice(0, -1);
  return `${cut.trimEnd()}…`;
}

const CONTENT = SLIP_WIDTH - PAD_X * 2;
const LEFT = PAD_X;
const RIGHT = SLIP_WIDTH - PAD_X;
const CENTER = SLIP_WIDTH / 2;
/** Text sits on a baseline about 0.7 of a line down. */
const base = (top: number, height = LINE, size = F) => top + height / 2 + size * 0.35;

function dashed(pen: Pen, y: number, width = 1.5, double = false) {
  const { context } = pen;
  context.save();
  context.strokeStyle = INK;
  if (double) {
    context.globalAlpha = 0.9;
    context.lineWidth = 1.33;
    for (const offset of [0.67, 3.33]) {
      context.beginPath();
      context.moveTo(LEFT, y + offset);
      context.lineTo(RIGHT, y + offset);
      context.stroke();
    }
  } else {
    context.globalAlpha = 0.55;
    context.lineWidth = width;
    context.setLineDash([4.5, 3]);
    context.beginPath();
    context.moveTo(LEFT, y + width / 2);
    context.lineTo(RIGHT, y + width / 2);
    context.stroke();
  }
  context.restore();
}

/** One row: draws it when `draw`, and returns its height. */
function row(pen: Pen, item: ReceiptRow, draw: boolean): number {
  const { context } = pen;
  const top = pen.y;
  switch (item.kind) {
    case "logo": {
      if (draw) {
        context.font = font(700, F);
        context.letterSpacing = `${String(0.18 * F)}px`;
        const word = context.measureText("PENNY").width;
        context.letterSpacing = "0px";
        const start = CENTER - (18 + 6 + word) / 2;
        context.fillStyle = INK;
        context.beginPath();
        context.roundRect(start, top + (LINE - 18) / 2, 18, 18, 5);
        context.fill();
        context.save();
        context.translate(start + 3.5, top + (LINE - 18) / 2 + 3.5);
        context.scale(11 / 512, 11 / 512);
        context.strokeStyle = PAPER;
        context.lineWidth = 44;
        context.lineCap = "round";
        context.lineJoin = "round";
        for (const [, d] of ICON_SVG.leaf.matchAll(/ d="([^"]+)"/g)) if (d) context.stroke(new Path2D(d));
        context.restore();
        text(pen, "PENNY", start + 24, "left", base(top), { weight: 700, spacing: 0.18 });
      }
      return LINE;
    }
    case "name": {
      const size = F * 1.75;
      const height = size * 1.15;
      if (draw) text(pen, fitText(context, item.text.toUpperCase(), size), CENTER, "center", base(top + 10, height, size), { weight: 700, size, spacing: 0.06 });
      return 10 + height;
    }
    case "kind":
      if (draw) text(pen, item.text, CENTER, "center", base(top + 2), { spacing: 0.12 });
      return 2 + LINE;
    case "period":
      if (draw) text(pen, item.text, CENTER, "center", base(top + 6), { weight: 700 });
      return 6 + LINE;
    case "rule":
      if (draw) dashed(pen, top + 10, item.double ? 4 : 1.5, item.double);
      return 10 + (item.double ? 4 : 1.5) + 10;
    case "kv": {
      if (draw) {
        const x = item.indent ? LEFT + 2 * charWidth(context) : LEFT;
        text(pen, item.left, x, "left", base(top));
        text(pen, item.right, RIGHT, "right", base(top), { weight: item.bold ? 700 : 400 });
      }
      return LINE;
    }
    case "line": {
      const subSize = F * 0.92;
      const subHeight = subSize * 1.35;
      if (draw) {
        const ch = charWidth(context);
        const titleX = LEFT + 6 * ch + 10;
        context.font = font(400, F);
        const amountWidth = context.measureText(item.amount).width;
        text(pen, item.date, LEFT, "left", base(top));
        context.font = font(400, F);
        text(pen, fit(context, item.title, RIGHT - amountWidth - 10 - titleX), titleX, "left", base(top));
        text(pen, item.amount, RIGHT, "right", base(top));
        context.font = font(400, subSize);
        text(pen, fit(context, item.sub, RIGHT - titleX), titleX, "left", base(top + LINE, subHeight, subSize), { color: INK_2, size: subSize });
      }
      return LINE + subHeight + 4;
    }
    case "total": {
      const size = F * 1.45;
      const height = size * 1.55;
      if (draw) {
        text(pen, item.left, LEFT, "left", base(top + 2, height, size), { weight: 700, size });
        text(pen, item.right, RIGHT, "right", base(top + 2, height, size), { weight: 700, size });
      }
      return 2 + height + 2;
    }
    case "heading":
      if (draw) text(pen, item.text, LEFT, "left", base(top + 2), { weight: 700, spacing: 0.08 });
      return 2 + LINE;
    case "empty": {
      const big = F * 2.6;
      const small = F * 0.88;
      if (draw) {
        text(pen, "- - -", CENTER, "center", base(top + 14, big, big), { color: INK_2, size: big, spacing: 0.2 });
        text(pen, item.title, CENTER, "center", base(top + 14 + big + 10), { weight: 700 });
        text(pen, item.detail, CENTER, "center", base(top + 14 + big + 10 + LINE, small * 1.4, small), { color: INK_2, size: small });
      }
      return 14 + big + 10 + LINE + small * 1.4 + 6;
    }
    case "center":
      if (draw) text(pen, item.text, CENTER, "center", base(top));
      return LINE;
    case "thanks":
      if (draw) {
        text(pen, "*** THANK YOU FOR ***", CENTER, "center", base(top + 4), { weight: 700, spacing: 0.06 });
        text(pen, "SPLITTING WITH PENNY", CENTER, "center", base(top + 4 + LINE), { weight: 700, spacing: 0.06 });
      }
      return 4 + LINE * 2;
    case "barcode": {
      if (draw) {
        context.fillStyle = INK;
        for (let x = LEFT + 8; x < RIGHT - 8; x += BAR_PERIOD) {
          for (const [from, to] of BARS) {
            const start = x + from;
            const end = Math.min(x + to, RIGHT - 8);
            if (end > start) context.fillRect(start, top + 12, end - start, 44);
          }
        }
      }
      return 12 + 44 + 4;
    }
    case "code": {
      const size = F * 0.9;
      if (draw) text(pen, item.text, CENTER, "center", base(top, size * 1.55, size), { size, spacing: 0.3 });
      return size * 1.55;
    }
    case "small": {
      const size = F * 0.88;
      const height = size * 1.4;
      if (draw) item.lines.forEach((line, index) => { text(pen, line, CENTER, "center", base(top + 9 + index * height, height, size), { color: INK_2, size }); });
      return 9 + item.lines.length * height;
    }
    case "bar": {
      if (draw) {
        text(pen, item.name, LEFT, "left", base(top));
        text(pen, item.amount, RIGHT, "right", base(top));
        context.fillStyle = INK;
        const width = (CONTENT * Math.max(item.percent, 2)) / 100;
        for (let x = 0; x < width; x += 4) context.fillRect(LEFT + x, top + LINE + 2, Math.min(3, width - x), 6);
      }
      return LINE + 2 + 6 + 4;
    }
    case "grid": {
      if (draw) {
        const ch = charWidth(context);
        const gap = 1.6 * ch;
        const [label, ...numbers] = item.cells;
        const size = item.head ? F * 0.9 : F;
        const widths = pen.grid;
        let x = RIGHT;
        for (let index = numbers.length - 1; index >= 0; index -= 1) {
          text(pen, numbers[index] ?? "", x, "right", base(top), { size, color: item.head ? INK_2 : INK, weight: !item.head && index === 2 ? 700 : 400 });
          x -= (widths[index] ?? 0) + gap;
        }
        if (label) text(pen, label, LEFT, "left", base(top));
      }
      return LINE;
    }
  }
}

function fitText(context: CanvasRenderingContext2D, value: string, size: number) {
  context.font = font(700, size);
  return fit(context, value, CONTENT);
}

function charWidth(context: CanvasRenderingContext2D): number {
  context.font = font(400, F);
  return context.measureText("0").width;
}

function measureGrid(context: CanvasRenderingContext2D, rows: readonly ReceiptRow[]): number[] {
  const widths = [0, 0, 0];
  for (const item of rows) {
    if (item.kind !== "grid") continue;
    item.cells.slice(1).forEach((cell, index) => {
      context.font = font(!item.head && index === 2 ? 700 : 400, item.head ? F * 0.9 : F);
      widths[index] = Math.max(widths[index] ?? 0, context.measureText(cell).width);
    });
  }
  return widths;
}

function layout(context: CanvasRenderingContext2D, slip: Slip, draw: boolean, offset: number): number {
  const pen: Pen = { context, y: offset, grid: measureGrid(context, slip.rows) };
  for (const item of slip.rows) pen.y += row(pen, item, draw);
  return pen.y - offset;
}

/** The torn edge: teeth 12 pixels apart, at the bottom (and at the top of the Subtotals slip). */
function paperPath(context: CanvasRenderingContext2D, height: number, tornTop: boolean) {
  context.beginPath();
  context.moveTo(0, tornTop ? TOOTH : 0);
  if (tornTop) {
    for (let x = 0; x < SLIP_WIDTH; x += 12) {
      context.lineTo(x + 6, 0);
      context.lineTo(Math.min(x + 12, SLIP_WIDTH), TOOTH);
    }
  } else {
    context.lineTo(SLIP_WIDTH, 0);
  }
  context.lineTo(SLIP_WIDTH, height - TOOTH);
  for (let x = SLIP_WIDTH; x > 0; x -= 12) {
    context.lineTo(x - 6, height);
    context.lineTo(Math.max(x - 12, 0), height - TOOTH);
  }
  context.closePath();
}

/** The slip's height in CSS pixels. */
export function slipHeight(slip: Slip): number {
  const canvas = document.createElement("canvas");
  const context = canvas.getContext("2d");
  if (!context) throw new Error("This browser can't draw the receipt.");
  const top = slip.part === "subtotals" ? 30 : PAD_TOP;
  return Math.ceil(top + layout(context, slip, false, 0) + PAD_BOTTOM);
}

/** Draws `slip` on a new canvas at `scale` (on a transparent page, so the torn edge shows). */
export function drawSlip(slip: Slip, scale = SLIP_SCALE, background?: string): HTMLCanvasElement {
  const height = slipHeight(slip);
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(SLIP_WIDTH * scale);
  canvas.height = Math.round(height * scale);
  const context = canvas.getContext("2d");
  if (!context) throw new Error("This browser can't draw the receipt.");
  context.scale(scale, scale);
  if (background) {
    context.fillStyle = background;
    context.fillRect(0, 0, SLIP_WIDTH, height);
  }
  paperPath(context, height, slip.part === "subtotals");
  context.fillStyle = PAPER;
  context.fill();
  context.textBaseline = "alphabetic";
  layout(context, slip, true, slip.part === "subtotals" ? 30 : PAD_TOP);
  return canvas;
}

export function canvasBlob(canvas: HTMLCanvasElement, type: "image/png" | "image/jpeg", quality?: number): Promise<Blob> {
  return new Promise((resolve, reject) => {
    canvas.toBlob(
      (blob) => {
        if (blob) resolve(blob);
        else reject(new Error("This browser can't make the image."));
      },
      type,
      quality,
    );
  });
}

/** The receipt as a PNG (the main slip only: the shared image stays one receipt). */
export function slipImage(slip: Slip): Promise<Blob> {
  return canvasBlob(drawSlip(slip), "image/png");
}
