/**
 * The receipt cards' two glyphs the kit's Ionicons set doesn't have (`assets/receipt.js`): the
 * printer (Ionicons' `print-outline`) and the spreadsheet grid. The same drawings, in the current
 * color.
 */
const stroke = { fill: "none", stroke: "currentColor", strokeLinecap: "round", strokeLinejoin: "round", strokeWidth: "var(--sw,32px)" } as const;

export function ReceiptGlyph({ name, size = 16, weight = 44 }: { name: "print" | "grid-sheet"; size?: number; weight?: number }) {
  return (
    <span className="icon" aria-hidden="true" style={{ width: size, height: size, ["--sw" as string]: `${String(weight)}px` }}>
      <svg viewBox="0 0 512 512" focusable="false">
        {name === "print" ? (
          <>
            <path d="M384 368h24a40 40 0 0040-40V168a40 40 0 00-40-40H104a40 40 0 00-40 40v160a40 40 0 0040 40h24" style={stroke} />
            <rect x="128" y="240" width="256" height="208" rx="24" style={stroke} />
            <path d="M384 128v-24a40 40 0 00-40-40H168a40 40 0 00-40 40v24" style={stroke} />
            <circle cx="392" cy="184" r="24" fill="currentColor" />
          </>
        ) : (
          <>
            <rect x="64" y="96" width="384" height="320" rx="40" style={stroke} />
            <path d="M64 208h384M64 312h384M192 96v320" style={stroke} />
          </>
        )}
      </svg>
    </span>
  );
}
