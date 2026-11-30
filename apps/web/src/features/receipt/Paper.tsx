import type { ReactNode } from "react";
import { Icon } from "../../design/Icon";
import { cx } from "../../design/controls";
import type { ReceiptRow, Slip } from "./model";

/**
 * A receipt slip on thermal paper (MAZ-296, `receipt.css` in the design kit): the rows the image
 * and the PDF draw too (`paper.ts`), in the system monospace type. `print` is the print-friendly
 * view's black on white, with no torn edge.
 */
export function Paper({ slip, label, print = false }: { slip: Slip; label: string; print?: boolean }) {
  const blocks: ReactNode[] = [];
  const rows = slip.rows;
  for (let index = 0; index < rows.length; index += 1) {
    const item = rows[index];
    if (!item) continue;
    // Bars and the By person grid are one grid each, as the card lays them out.
    if (item.kind === "bar" || item.kind === "grid") {
      const group: ReceiptRow[] = [];
      while (rows[index]?.kind === item.kind) {
        group.push(rows[index] as ReceiptRow);
        index += 1;
      }
      index -= 1;
      blocks.push(
        item.kind === "bar" ? (
          <div key={index} className="rp-bars">
            {group.map((bar) =>
              bar.kind === "bar" ? (
                <div key={bar.name} className="rp-bars__row">
                  <span>{bar.name}</span>
                  <span>{bar.amount}</span>
                  <span className="rp-bars__bar" style={{ width: `${String(Math.max(bar.percent, 2))}%` }} aria-label={`${String(bar.percent)}%`} role="img" />
                </div>
              ) : null,
            )}
          </div>
        ) : (
          <table key={index} className="rp-grid">
            <tbody>
              {group.map((cell, number) =>
                cell.kind === "grid" ? (
                  <tr key={number} className={cx(cell.head && "rp-grid__head")}>
                    {cell.cells.map((value, column) => (cell.head ? <th key={column} scope="col">{value}</th> : <td key={column}>{column === 3 ? <b>{value}</b> : value}</td>))}
                  </tr>
                ) : null,
              )}
            </tbody>
          </table>
        ),
      );
      continue;
    }
    blocks.push(<Row key={index} item={item} />);
  }
  return (
    <div className={cx("receipt-paper", slip.part === "subtotals" && "receipt-paper--torn-top", print && "receipt-paper--print")} role="document" aria-label={label}>
      {blocks}
    </div>
  );
}

function Row({ item }: { item: ReceiptRow }) {
  switch (item.kind) {
    case "logo":
      return (
        <div className="rp-logo" aria-hidden="true">
          <span className="rp-logo__tile">
            <Icon name="leaf" size={11} weight={44} />
          </span>
          PENNY
        </div>
      );
    case "name":
      return <div className="rp-name">{item.text}</div>;
    case "kind":
      return <div className="rp-kind">{item.text}</div>;
    case "period":
      return <div className="rp-period">{item.text}</div>;
    case "rule":
      return <hr className={cx("rp-rule", item.double && "rp-rule--double")} aria-hidden="true" />;
    case "kv":
      return (
        <div className={cx("rp-kv", item.indent && "rp-kv--in")}>
          <span>{item.left}</span>
          {item.bold ? <b>{item.right}</b> : <span>{item.right}</span>}
        </div>
      );
    case "line":
      return (
        <div className="rp-line">
          <div className="rp-ln">
            <span className="rp-ln__d">{item.date}</span>
            <span className="rp-ln__t">{item.title}</span>
            <span className="rp-ln__a">{item.amount}</span>
          </div>
          <div className="rp-sub">{item.sub}</div>
        </div>
      );
    case "total":
      return (
        <div className="rp-total">
          <span>{item.left}</span>
          <span>{item.right}</span>
        </div>
      );
    case "heading":
      return <div className="rp-heading">{item.text}</div>;
    case "empty":
      return (
        <div className="rp-empty">
          <div className="rp-empty__big" aria-hidden="true">
            - - -
          </div>
          <div className="rp-empty__title">{item.title}</div>
          <div className="rp-small">{item.detail}</div>
        </div>
      );
    case "center":
      return <div className="rp-center">{item.text}</div>;
    case "thanks":
      return (
        <div className="rp-thanks">
          *** THANK YOU FOR ***
          <br />
          SPLITTING WITH PENNY
        </div>
      );
    case "barcode":
      return <div className="rp-barcode" aria-hidden="true" />;
    case "code":
      return <div className="rp-code">{item.text}</div>;
    case "small":
      return (
        <div className="rp-small rp-small--foot">
          {item.lines.map((line) => (
            <span key={line}>{line}</span>
          ))}
        </div>
      );
    default:
      return null;
  }
}
