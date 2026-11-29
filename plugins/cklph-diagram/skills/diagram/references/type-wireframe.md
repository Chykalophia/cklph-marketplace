# Wireframe

**Best for:** what goes on one page and in what order, before anyone designs it: home and service pages for a site build, landing pages, a form flow's screens. Use it to agree on content and priority with a client, and to hand a designer a brief with numbered notes.

**Not this type:**

- Which pages exist → **Sitemap** (`type-sitemap.md`).
- A finished UI mockup with real colour and type → not a diagram; design it in Figma.
- Steps a visitor takes across pages → **User journey** (`type-journey.md`).

## Layout conventions

- **A device frame on the left:** a browser bar (three dots and an address field) for desktop, a phone bezel for mobile. Desktop draws a 1280px page at 3/8 scale (a 480px frame); mobile draws 375px at full size. A full example may show both side by side, desktop first.
- **Blocks stack top to bottom inside the frame**, full content width, 8px apart, in reading order. Each block is one node; its kind is printed small in its top-right corner (`HERO`, `CARDS`).
- **Numbered notes on the right.** A badge (circle, number) sits just outside the frame at a block's top; the note text sits beside it, wrapped at about 26 characters. Notes say what the block must do, not what it looks like.
- **Budget:** 9 blocks (the node ceiling). A longer page is two wireframes: above and below the fold.

## Block vocabulary

| Kind | Drawn as |
|---|---|
| `nav` | logo bar, 4 menu bars, outlined button |
| `hero` | real headline, two copy bars, button, image |
| `logos` | 4–6 grey logo bars |
| `cards` | 2–4 cards, each an image and two bars |
| `split` | copy bars beside an image |
| `form` | label bars over field outlines, a button |
| `cta` | one line of real text, a button |
| `video` | image box with a play triangle |
| `footer` | 3–4 columns of bars |

- **Grey bars stand for copy still to write.** Use real words only for headlines and button labels the client has approved. Never lorem ipsum: it reads as final.
- **A crossed box is an image.**
- **One accent, on the page's one goal:** the primary button in the hero or a CTA block (`accent` border, `accent-tint` fill, `data-accent`). Every other button is outlined in `muted`.
- **Line styles fit this type.** `export.py --line sketch` turns it into a hand-drawn wireframe that nobody mistakes for a design.

## Source data contract

```json
"data": {
  "frame": { "device": "desktop", "x": 32, "y": 24, "w": 480, "h": 712,
             "content_x": 40, "content_w": 464 },
  "blocks": [
    { "id": "nav", "kind": "nav" },
    { "id": "hero", "kind": "hero", "accent": true, "n": 1,
      "note": "Headline from the brief. The button opens the quote form." }
  ]
}
```

Each block's node carries `data-kind`, and `data-note="<n>"` when it has a note. Each badge is `<g data-badge="<n>" data-for="<block id>">`; each note is `<g data-annotation="<n>">`.

## Honesty rules

Checked by `scripts/verify-planning.py`:

- **Blocks sit inside the frame, fill the content width, and stack in the declared order** without overlapping.
- **At most one accent**, and only on the declared hero or CTA.
- **Notes are numbered 1..n top to bottom**, each with one badge on its block and its text printed word for word.

## Anti-patterns

- Brand colour, real photos or icons. The moment it looks designed, the meeting is about the design.
- Two accented buttons. A page with two goals has none.
- Notes that describe the drawing ("a big image"). Say what the block must achieve.
- Blocks narrower than the page to fake a layout grid. Columns live inside a block (`cards`, `split`).

## Example

`scripts/planning_types/wireframe.py` draws the reference example (a manufacturer's home page, 7 blocks, 5 notes).
