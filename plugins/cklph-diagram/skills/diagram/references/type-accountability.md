# Accountability Map

**Best for:** who owns which outcome in a team, in the EOS sense: roles defined by the 3–5 outcomes they exist to produce, one owner each, and where that breaks (an outcome owned twice, a role nobody owns, one person holding too many roles). Pairs with `cklph-eos:accountability-map`, which produces exactly this data.

**Not this type:**

- Reporting lines, escalation paths, who to ask → **Org chart** (`type-org-chart.md`). An org chart is a hierarchy; this map has none on purpose. Seats are drawn side by side because outcomes, not rank, are the point.
- Who does which step of a process → **Swimlane** (`type-swimlane.md`).
- Permissions per role and system → **DP security matrix** (`type-dp-security-matrix.md`).

## Layout conventions

- **Role cards in a grid**, 4 per row at 784px, up to 9 roles (the node ceiling). Card: role name (16px sans 600), owner chip (12px mono), a rule, then one outcome per line (12px sans).
- **No lines between cards.** If you need to show who reports to whom, that is an org chart.
- **"Who holds what" strip below the cards:** one row per person, listing the roles they hold; then an `UNOWNED` row listing roles with no owner. This is where overload shows, since a grid of cards hides that one name appears four times.

## Treatments

| Case | Treatment |
|---|---|
| Owned role | `paper-2` card, `muted` border, owner in the chip |
| Unowned role | dashed card and chip, chip reads `UNOWNED`; focal (`accent`) when it is the gap the map exists to show. At most one accent. |
| Person at or over the limit (default 3 roles) | outlined `3+ ROLES` badge on their row, text, not colour |

## Source data contract

```json
"data": {
  "roles": [
    { "id": "sales", "name": "Sales", "owner": "Alex",
      "outcomes": ["Pipeline at 3x target", "Proposals out in 48h", "Close rate over 30%"] },
    { "id": "people", "name": "People", "owner": null,
      "outcomes": ["Hires start on time", "Reviews twice a year", "Roles kept current"] }
  ],
  "people": [{ "name": "Alex" }, { "name": "Sam" }],
  "overload_at": 3
}
```

Each role node carries `data-owner` (empty when unowned) and wraps each outcome in `<g data-outcome="…">`. Each load row is `<g data-person="Alex" data-roles="visionary sales marketing">`, plus `data-overload` when flagged.

## Honesty rules

Checked by `scripts/verify-planning.py`:

- **3 to 5 outcomes per role, and no outcome in two roles.** One owner per outcome is the whole method.
- **Every owner is a listed person;** an unowned role is drawn dashed and says `UNOWNED`, and an owned one is not.
- **Each person's row lists exactly the roles they own,** and the overload flag appears where, and only where, they hold `overload_at` or more.

## Anti-patterns

- Titles instead of roles ("VP of Stuff"). Name the role by what it produces.
- Tasks as outcomes ("send invoices"). Outcomes are results ("invoices out on day 1").
- Two names in one chip. Shared ownership is no ownership; split the role or pick one.
- Hiding an unowned role. The gap is usually the reason to draw the map.

## Example

`scripts/planning_types/accountability.py` draws the reference example (7 roles, 3 people, one unowned role, one overloaded person).
