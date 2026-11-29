# Scope Tiers

**Best for:** two to four options a client chooses between, where each option includes everything in the cheaper one and adds to it: good / better / best website builds, retainer levels, support plans. Use it in a proposal to make the choice about what each step adds, not about reading three long lists.

**Not this type:**

- Options that are different, not cumulative (build vs buy) → a **Quadrant** (`type-quadrant.md`) or a table.
- What is and is not in one fixed scope → **Scope boundary** (`type-scope-boundary.md`).
- Features scored across many criteria → **Radar** (`type-radar.md`) or a table.

## Layout conventions

- **One column per tier, left to right, cheapest first.** Equal widths (232px each for three tiers at 784px).
- **Card header:** timeline as a mono tag (`10 WEEKS`), tier name (16px sans 600), price (16px sans).
- **Card body:** the first tier lists what it includes. Every later tier opens with "Everything in <previous tier>, plus:" and then lists only what it adds, each line prefixed `+`. Repeating the earlier items hides the difference, which is the thing being sold.
- **Recommended tier (at most one):** focal treatment (`accent` border, `accent-tint` fill) and an outlined `RECOMMENDED` tag inside the card. The tag is the non-colour cue.
- **"Not in any option" strip below**, after a rule: what the client might assume is included and is not (copywriting, photography, hosting). It prevents the most common scope argument.
- **Budget:** 2–4 tiers, up to 6 lines per card.

## Source data contract

```json
"data": {
  "currency": "USD",
  "tiers": [
    { "id": "launch", "name": "Launch", "price": 18000, "timeline": "6 WEEKS",
      "adds": ["10-page site", "Contact and quote form"] },
    { "id": "grow", "name": "Grow", "price": 32000, "timeline": "10 WEEKS",
      "adds": ["Product catalog", "CRM integration"] }
  ],
  "recommended": "grow",
  "excluded": ["Copywriting", "Photography"]
}
```

Each tier node carries `data-price`, and `data-recommended` on the one recommended. The inherit line is `<g data-inherits="<previous id>">`; each added item is `<g data-item="…">`.

## Honesty rules

Checked by `scripts/verify-planning.py`:

- **Prices ascend strictly left to right**, and the printed price is the source price.
- **No item appears in two tiers.** A later tier inherits it; listing it again makes the cheaper tier look emptier than it is.
- **Each tier after the first opens with the inherit line naming the tier before it.**
- **At most one tier is recommended**, and only that one carries the tag.

## Anti-patterns

- Ticks and crosses down a feature grid. That is a table; this type exists to show what each step adds.
- A decoy tier nobody should buy. Three honest options beat two plus a decoy.
- Prices without a timeline. The client is buying both.
- More than one recommendation.

## Example

`scripts/planning_types/scope_tiers.py` draws the reference example (three website build options).
