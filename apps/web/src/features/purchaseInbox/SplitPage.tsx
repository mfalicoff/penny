import type { ReactNode } from "react";
import { useId } from "react";
import { useQueries } from "@tanstack/react-query";
import { householdDetailQuery } from "../../api/households";
import { useAccountEmail } from "../../auth/account";
import type { Household, HouseholdMember, SplitMode } from "../../api/schemas";
import { Avatar, ChoiceGroup, cx } from "../../design/controls";
import { Icon, type IconName } from "../../design/Icon";
import type { ShareMode } from "../entries/model";
import { amountPlaceholder } from "../entries/EntryParts";
import { findMe, isCurrent, memberName, shortRange } from "../households/model";
import { assignedText, offText, personalNote, type SharedSplit, type SharesPreview } from "./split";

/**
 * The Split page (cards `web-capture-split-shares`, `web-capture-split-personal`), driven by
 * `useSplit`: in the purchase dialog's right column and in the entry forms' Split view
 * (`SplitDialog`), where the purchase goes (Just me, a household or a shared trip,
 * each with its people and currency), who paid, and how it's split. Shares are typed in the
 * currency the purchase was paid in. Under Just me, the entry form's personal split.
 */

export interface SplitTarget {
  household: Household;
  members: HouseholdMember[] | null;
  meId: string;
  split: SharedSplit;
  preview: SharesPreview;
  /** Your share, when the shares add up. */
  mine: number | null;
  footer: string | null;
  /** "You", else the member's first name. */
  name: (member: HouseholdMember) => string;
  onSplit: (next: SharedSplit) => void;
  onMode: (mode: SplitMode) => void;
}

export interface PersonalTarget {
  mode: ShareMode;
  input: string;
  /** Your share in home units, or null until it can be worked out. */
  share: number | null;
  error: string | null;
  onMode: (mode: ShareMode) => void;
  onInput: (value: string) => void;
}

const peopleText = (count: number) => `${String(count)} ${count === 1 ? "person" : "people"}`;
const peopleCount = (input: string) => {
  const value = Number(input);
  return Number.isInteger(value) ? value : 2;
};

/** The choice's line in the Add to menu: "Lisbon · Nov 12–19 · 4 people · EUR". */
export function targetSummary(household: Household): string {
  return `${peopleText(household.memberCount)} · ${household.currency}`;
}

export function SplitPage({
  choices,
  targetId,
  onTarget,
  code,
  total,
  money,
  homeMoney,
  shared,
  personal,
  canShare,
  symbol,
  hideTarget = false,
  listTarget = false,
  emptyNote,
}: {
  /** "Add to" as a list of every choice with a check on the chosen one (cards `iphone-split`, `iphone-household-picker`), not a menu. */
  listTarget?: boolean;
  /** Leave "Add to" out: the expense can only be personal (an edit, a personal trip, no households). */
  hideTarget?: boolean;
  /** Said under the split while there is no amount to work the shares out from. */
  emptyNote?: string;
  /** The purchase currency's symbol, shown in the amount fields ("$"). */
  symbol: string;
  choices: Household[];
  targetId: string | null;
  onTarget: (id: string | null) => void;
  /** The purchase's currency. */
  code: string;
  /** The purchase's amount in `code`, or null when it isn't one. */
  total: number | null;
  /** In the purchase's currency. */
  money: (amount: number) => string;
  /** In the home currency. */
  homeMoney: (amount: number) => string;
  shared: SplitTarget | null;
  personal: PersonalTarget;
  canShare: boolean;
}) {
  const ids = { target: useId(), payer: useId(), status: useId(), share: useId() };
  const homes = choices.filter((choice) => !choice.trip);
  const trips = choices.filter((choice) => choice.trip);
  const chosen = shared?.household;
  const icon: IconName = chosen ? (chosen.trip ? "airplane" : "people") : "person-add";

  const addTo = (
    <div className="entry-row purchase-split__row">
      <Icon name="people" size={18} />
      <label htmlFor={ids.target} className="entry-row__label">
        Add to
      </label>
      <span className="purchase-split__pick">
        <span className="purchase-split__shown" aria-hidden="true">
          <Icon name={icon} size={15} weight={40} />
          <b>{chosen ? chosen.name : "Just me"}</b>
          <small>· {chosen ? targetSummary(chosen) : "only in your spending"}</small>
          <Icon name="chevron-down" size={13} weight={48} />
        </span>
        <select
          id={ids.target}
          className="purchase-split__native"
          value={targetId ?? ""}
          onChange={(event) => {
            onTarget(event.currentTarget.value || null);
          }}
        >
          <option value="">Just me · only in your spending</option>
          {canShare && homes.length ? (
            <optgroup label="Households">
              {homes.map((choice) => (
                <option key={choice.id} value={choice.id}>
                  {choice.name} · {targetSummary(choice)}
                </option>
              ))}
            </optgroup>
          ) : null}
          {canShare && trips.length ? (
            <optgroup label="Shared trips">
              {trips.map((choice) => (
                <option key={choice.id} value={choice.id}>
                  {choice.name} · {targetSummary(choice)}
                </option>
              ))}
            </optgroup>
          ) : null}
        </select>
      </span>
    </div>
  );

  return (
    <div className="purchase-split">
      {hideTarget ? null : listTarget ? <TargetList choices={canShare ? choices : []} targetId={targetId} onTarget={onTarget} /> : addTo}
      {shared ? <SharedPage shared={shared} ids={ids} code={code} symbol={symbol} total={total} money={money} /> : <PersonalPage personal={personal} ids={ids} code={code} total={total} money={money} homeMoney={homeMoney} />}
      {total === null && emptyNote ? <p className="purchase-split__note">{emptyNote}</p> : null}
    </div>
  );
}

const listText = (names: string[]) => (names.length <= 1 ? (names[0] ?? "") : `${names.slice(0, -1).join(", ")} and ${names[names.length - 1] ?? ""}`);

/** "Add to" as the cards list it: Just me, each household ("Household · You and Jo · CAD") and each shared trip ("Shared trip · Nov 12–19 · 4 people · EUR"). */
function TargetList({ choices, targetId, onTarget }: { choices: Household[]; targetId: string | null; onTarget: (id: string | null) => void }) {
  const email = useAccountEmail();
  const name = useId();
  const homes = choices.filter((choice) => !choice.trip);
  // The households' people, for their names; until they load, "You and 1 other".
  const details = useQueries({ queries: homes.map((choice) => householdDetailQuery(email, choice.id)) });
  const detailOf = (choice: Household): string => {
    if (choice.trip) return `Shared trip · ${shortRange(choice.trip.startDate, choice.trip.endDate)} · ${peopleText(choice.memberCount)} · ${choice.currency}`;
    const members = details[homes.indexOf(choice)]?.data?.members.filter(isCurrent);
    const me = members ? findMe(members, email) : undefined;
    const others = members && me ? members.filter((member) => member.userId !== me.userId).map((member) => memberName(member).split(" ")[0] ?? "") : null;
    const count = others ? others.length : choice.memberCount - 1;
    const people = count < 1 ? "Just you" : others ? listText(["You", ...others]) : `You and ${String(count)} ${count === 1 ? "other" : "others"}`;
    return `Household · ${people} · ${choice.currency}`;
  };
  const rows: { id: string | null; icon: IconName; title: string; detail: string }[] = [
    { id: null, icon: "person-add", title: "Just me", detail: "Only in your spending" },
    // Households, then shared trips, as the menu groups them.
    ...[...homes, ...choices.filter((choice) => choice.trip)].map((choice) => ({ id: choice.id, icon: choice.trip ? ("airplane" as const) : ("people" as const), title: choice.name, detail: detailOf(choice) })),
  ];
  return (
    <fieldset className="split-targets">
      <legend className="split-targets__legend">Add to</legend>
      <div className="split-targets__list">
        {rows.map((row) => (
          <label key={row.id ?? ""} className="split-targets__row">
            <input
              type="radio"
              className="split-targets__input"
              name={name}
              value={row.id ?? ""}
              checked={row.id === targetId}
              onChange={() => {
                onTarget(row.id);
              }}
            />
            <span className="split-targets__tile" aria-hidden="true">
              <Icon name={row.icon} size={18} weight={40} />
            </span>
            <span className="split-targets__text">
              {row.title}{" "}
              <small>{row.detail}</small>
            </span>
            <span className="split-targets__check" aria-hidden="true">
              <Icon name="checkmark" size={20} weight={48} />
            </span>
          </label>
        ))}
      </div>
    </fieldset>
  );
}

function SharedPage({ shared, ids, code, symbol, total, money }: { shared: SplitTarget; ids: { payer: string; status: string }; code: string; symbol: string; total: number | null; money: (amount: number) => string }) {
  const { household, members, meId, split, preview, mine, footer } = shared;
  const nameOf = shared.name;
  const payer = members?.find((member) => member.userId === split.payerUserId);
  const off = total === null ? null : offText(preview, total, money);
  const assigned = total === null || split.mode === "equal" ? null : assignedText(preview, total, money);
  return (
    <>
      <div className="entry-row purchase-split__row">
        <Icon name="person-add" size={18} />
        <label htmlFor={ids.payer} className="entry-row__label">
          Paid by
        </label>
        <span className="purchase-split__pick">
          <span className="purchase-split__shown" aria-hidden="true">
            {payer ? <Avatar name={memberName(payer)} src={payer.avatarUrl} size={26} /> : null}
            <b>{payer ? nameOf(payer) : "—"}</b>
            <Icon name="chevron-down" size={13} weight={48} />
          </span>
          <select
            id={ids.payer}
            className="purchase-split__native"
            value={split.payerUserId}
            disabled={!members}
            onChange={(event) => {
              shared.onSplit({ ...split, payerUserId: event.currentTarget.value });
            }}
          >
            {(members ?? []).map((member) => (
              <option key={member.userId} value={member.userId}>
                {nameOf(member)}
              </option>
            ))}
          </select>
        </span>
      </div>
      <div className="purchase-split__method">
        <ChoiceGroup<SplitMode>
          legend="Split"
          name="purchase-split-mode"
          value={split.mode}
          onChange={shared.onMode}
          options={[
            { value: "equal", label: "Equally" },
            { value: "exact", label: "Amounts" },
            { value: "percent", label: "Percent" },
          ]}
        />
      </div>
      {members === null ? (
        <p className="purchase-split__note">Loading the people in {household.name}…</p>
      ) : (
        <ul className="purchase-split__shares" aria-label="Shares" {...(split.mode === "equal" ? {} : { "aria-describedby": ids.status })}>
          {members.map((member) => {
            const name = nameOf(member);
            const share = preview.status === "ok" ? preview.shares.find((item) => item.userId === member.userId)?.amount : undefined;
            const whose = member.userId === meId ? "Your" : `${name}'s`;
            return (
              <li key={member.userId} className="purchase-split__share">
                <Avatar name={memberName(member)} src={member.avatarUrl} size={26} />
                <span className="purchase-split__name">{name}</span>
                {split.mode === "equal" ? (
                  <span className="purchase-split__value pk-num">{share === undefined ? "—" : money(share)}</span>
                ) : split.mode === "exact" ? (
                  <span className="purchase-split__field purchase-split__field--money">
                    <span aria-hidden="true">{symbol}</span>
                    <input
                      className="pk-num"
                      // Sized to the amount, so the symbol sits right before it ("$20.00").
                      size={Math.max(1, (split.exact[member.userId] ?? "").length)}
                      aria-label={`${whose} share in ${code}`}
                      inputMode="decimal"
                      autoComplete="off"
                      placeholder={amountPlaceholder(code)}
                      value={split.exact[member.userId] ?? ""}
                      aria-invalid={off ? true : undefined}
                      onChange={(event) => {
                        const value = event.currentTarget.value;
                        shared.onSplit({ ...split, exact: { ...split.exact, [member.userId]: value } });
                      }}
                    />
                  </span>
                ) : (
                  <span className="purchase-split__field purchase-split__field--percent">
                    {share !== undefined ? <small className="pk-num">{money(share)}</small> : null}
                    <input
                      className="pk-num"
                      aria-label={`${whose} share in percent`}
                      inputMode="decimal"
                      autoComplete="off"
                      placeholder="0"
                      value={split.percent[member.userId] ?? ""}
                      aria-invalid={off ? true : undefined}
                      onChange={(event) => {
                        const value = event.currentTarget.value;
                        shared.onSplit({ ...split, percent: { ...split.percent, [member.userId]: value } });
                      }}
                    />
                    <span aria-hidden="true">%</span>
                  </span>
                )}
              </li>
            );
          })}
        </ul>
      )}
      <div id={ids.status} className="purchase-split__status" aria-live="polite">
        {assigned ? (
          <div className="purchase-split__sum">
            <span>{split.mode === "percent" ? "Percentages" : "Shares"}</span>
            <span className="pk-num">
              {assigned}
              {preview.status === "ok" ? (
                <span className="purchase-split__adds">
                  {" "}
                  <Icon name="checkmark" size={13} weight={48} /> Adds up
                </span>
              ) : null}
            </span>
          </div>
        ) : null}
        {off ? (
          <p className="purchase-split__off">
            <Icon name="alert-circle" size={16} weight={44} />
            <span className="pk-num">{off}</span>
          </p>
        ) : null}
      </div>
      {mine !== null ? <YourShare amount={money(mine)} /> : null}
      {footer ? <p className="purchase-split__note">{footer}</p> : null}
    </>
  );
}

function PersonalPage({
  personal,
  ids,
  code,
  total,
  money,
  homeMoney,
}: {
  personal: PersonalTarget;
  ids: { share: string; status: string };
  code: string;
  total: number | null;
  money: (amount: number) => string;
  homeMoney: (amount: number) => string;
}) {
  const { mode, input } = personal;
  const people = mode === "equal" ? peopleCount(input) : null;
  let field: ReactNode = null;
  if (mode === "equal") {
    field = (
      <div className="entry-row purchase-split__row">
        <label htmlFor={ids.share} className="entry-row__label purchase-split__plain">
          People, including you
        </label>
        <span className="entry-stepper purchase-split__stepper">
          <button type="button" aria-label="Fewer people" disabled={peopleCount(input) <= 2} onClick={() => { personal.onInput(String(Math.max(2, peopleCount(input) - 1))); }}>
            −
          </button>
          <input id={ids.share} className="pk-num" inputMode="numeric" autoComplete="off" value={input} aria-invalid={personal.error ? true : undefined} aria-describedby={personal.error ? ids.status : undefined} onChange={(event) => { personal.onInput(event.currentTarget.value); }} />
          <button type="button" aria-label="More people" disabled={peopleCount(input) >= 100} onClick={() => { personal.onInput(String(Math.min(100, peopleCount(input) + 1))); }}>
            +
          </button>
        </span>
      </div>
    );
  } else if (mode !== "full") {
    field = (
      <div className="entry-row purchase-split__row">
        <label htmlFor={ids.share} className="entry-row__label purchase-split__plain">
          {mode === "amount" ? "Your share" : "Your percentage"}
        </label>
        <span className={cx("purchase-split__field", mode === "percent" && "purchase-split__field--percent")}>
          <input id={ids.share} className="pk-num" inputMode="decimal" autoComplete="off" placeholder={mode === "amount" ? amountPlaceholder(code) : "50"} value={input} aria-invalid={personal.error ? true : undefined} aria-describedby={personal.error ? ids.status : undefined} onChange={(event) => { personal.onInput(event.currentTarget.value); }} />
          {mode === "percent" ? <span aria-hidden="true">%</span> : null}
        </span>
      </div>
    );
  }
  return (
    <>
      <div className="purchase-split__method">
        <ChoiceGroup<ShareMode>
          legend="Split"
          name="purchase-personal-split"
          value={mode}
          onChange={personal.onMode}
          options={[
            { value: "full", label: "All mine" },
            { value: "equal", label: "Equally" },
            { value: "amount", label: "Amount" },
            { value: "percent", label: "Percent" },
          ]}
        />
      </div>
      {field}
      {personal.error ? (
        <p id={ids.status} className="form-error">
          {personal.error}
        </p>
      ) : null}
      {personal.share !== null ? <YourShare amount={homeMoney(personal.share)} /> : null}
      {total !== null ? <p className="purchase-split__note">{personalNote(mode, people, money(total))}</p> : null}
    </>
  );
}

function YourShare({ amount }: { amount: string }) {
  return (
    <div className="purchase-split__yours" role="status">
      <span>Your share · in your spending</span>
      <b className="pk-num">{amount}</b>
    </div>
  );
}
