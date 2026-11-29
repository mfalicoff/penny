import { lastRateUsed, type Ledger, type Recurring } from "@domain/ledger.ts";
import { cx } from "../../design/controls";
import { Money } from "../../design/Money";
import { useToday } from "../../app/useToday";
import { formatMinor } from "../entries/currency";
import { useRateLookup } from "../entries/RateRow";
import { foreignShare, rowAmount, TONE } from "./model";

/**
 * A schedule's amount (cards `web-recurring`, `web-recurring-currencies`): your share in the home
 * currency, or, for a schedule in another currency (contract 2.8.0), your share in that currency
 * with "≈ $15.10 today" under it, at the latest rate (else the last one used for that currency,
 * else the schedule's own), which is what an entry recorded today would start with.
 */
export function ScheduleAmount({ rule, ledger, className, todayClassName = "schedule-row__share" }: { rule: Recurring; ledger: Ledger; className?: string; todayClassName?: string }) {
  const today = useToday();
  const home = ledger.currency;
  const code = rule.originalCurrency ?? home;
  const lookup = useRateLookup(home, code, today, code !== home);
  const latest = lookup.state === "rate" ? lookup.rate.rate : (lastRateUsed(ledger.transactions, code)?.rate ?? null);
  const foreign = foreignShare(rule, home, latest);
  if (!foreign) return <Money {...rowAmount(rule.kind, rule.share)} currency={home} tone={TONE[rule.kind]} {...(className ? { className } : {})} />;
  const { cents, signed } = rowAmount(rule.kind, foreign.amount);
  const tone = TONE[rule.kind];
  return (
    <>
      <span className={cx("pk-num money", tone !== "expense" && `pk-money--${tone}`, className)}>
        {formatMinor(cents, foreign.currency, home, signed ? { signed } : {})}
        {tone === "income" ? <span className="visually-hidden"> income</span> : tone === "investment" ? <span className="visually-hidden"> invested</span> : null}
      </span>
      <span className={cx(todayClassName, "pk-num")}>≈ {formatMinor(foreign.today, home, home)} today</span>
    </>
  );
}
