# Type studio
How to make a diagram type worth looking at. A line style changes how a
diagram looks; a studio variant changes what it **encodes**. Most dull
diagrams are dull because they answer no question: boxes, arrows, done.

Reference build: `gallery/lab/diagram-lab.html` in the skill's repo, sections
"Type studio". Not part of the installed skill.

## The method

1. **Pick the question.** One per diagram. "Where are the walls?" "Where
   does the time go?" "Why did this email go where it went?"
2. **Spend the visual channels on it.** Position, size, line width,
   grouping, order and colour each answer one part of that question, and
   nothing else.
3. **Give it one signature.** A single element only this variant has: ports
   on a boundary, a numbered path, a forecast cone, a pulsing node.

Then state it: every variant below has a one-line answer to "Encodes …" and
"Best for …". If you cannot write both, the variant is not chosen yet.

### Selection rule (add to SKILL.md §3)

After choosing the visual type, read the request for its question. If it
matches a variant here, use that variant's encoding and signature; ★ marks
the default when the request names no question. Data the variant needs that
the user did not give is asked for (or the variant is dropped); never invent
numbers.

### Shared rules

- **Real units on the page**: ms, req/s, days, $, %, n. A variant whose
  signature is a number must show the number.
- **One hero**: the accent goes to the answer (critical path, the slow step,
  the failing node), nowhere else.
- **Fade the rest**: off-question elements drop to about 30% opacity rather
  than disappearing.
- **Semantic dashes beat variety**: these variants use dashes for meaning, so
  Lines stays on `weights` (see `output-options.md`).
- **Text floor**: the lab panels use 10.5 to 11 px labels to fit six variants
  on one page. Deliverables keep the 12 px floor (§5); if a variant does not
  fit at 12 px, cut content (§7), not type size.
- **Collision check**: every studio panel in the lab needed a label moved on
  first render. Check labels against lines, boxes and the canvas edge before
  export.

---

## Network (architecture · deployment)
Sample: checkout platform, 9–11 services.

| Variant | Question | Encoding | Signature | Data needed | Best for | Type file |
|---|---|---|---|---|---|---|
| ★ Zones, not boxes | Where are the walls? | Position = trust zone (internet, edge, app subnet, data subnet, vendors); small pill nodes inside | Port markers where traffic crosses a boundary (`:443`, `mTLS`), zone footnotes ("no public route") | zones, ports, boundary crossings | security reviews | type-deployment.md |
| Traffic as width | Where does the load go? | Line width = requests/s; circle size = load | Rate labels on every link; the busiest path is visually obvious | per-link rates, per-node load | capacity planning | type-architecture.md (+ sankey rules) |
| One request, step by step | What happens on one click? | One path in accent, the rest faded; numbered hops | Per-hop latency and the total (p95 312 ms) with a note on the dominant hop | hop latencies | incident reviews, explainers | type-sequence.md / architecture |
| Hub and rings | How coupled is it? | Radial: hub at centre, services inner ring, clients and dependencies outer ring | Ring labels; fan-out readable at a glance | dependency list | architecture overviews | type-dependency.md |
| Routes, not wires | Which journeys share stops? | Subway map: one coloured route per journey, 45° and orthogonal only | Interchange stations where routes share a service | journeys as ordered service lists | onboarding, docs | type-architecture.md |
| Live state | What's healthy right now? | Status strip per node, SLO bar, connector colour = error state | One pulsing degraded node (the only `loop`) | status, SLO, error rate | ops reviews, status pages | type-architecture.md |

## Flowchart
Sample: card checkout, 10,000 starts → 8,514 receipts.

| Variant | Question | Encoding | Signature | Data needed | Best for | Type file |
|---|---|---|---|---|---|---|
| ★ Spine first | What's the normal path? | One straight main line; exceptions hang below as chips | Exception chips with their share (Leave 3.6%); retry loop back to the spine | step order, exception rates | process docs, onboarding | type-flowchart.md |
| Branch weight | How often does each branch run? | Line width = sessions; % at every decision | Headline conversion (85.1%) | branch counts | conversion work | type-flowchart.md + type-sankey.md |
| Who does what | Who owns each step? | Swimlanes by actor; elbow handoffs | Vendor handoffs as dash-dot; "7 handoffs · 3 asks of the customer" | owner per step | cross-team processes | type-swimlane.md |
| Time as width | Where does the time go? | Box width = median duration on a seconds axis | "49% of the wait" bracket on the slowest step | step durations | speed work, SLAs | type-flowchart.md + type-gantt.md |
| Where people drop | Where do we lose people? | Vertical funnel; box width = sessions left | Red exits per step; green recovered line | counts per step | funnels, growth reviews | type-pyramid.md |
| The failure story | Why does it fail, and what wins people back? | Reason → recovery action → recovery rate; branch width = count | Recovery-rate badges with ok/warn strips | failure reasons, recovery rates | post-mortems, support playbooks | type-tree.md |

## Workflow (process · swimlane)
Sample: invoice approval, 1,240 a month.

| Variant | Question | Encoding | Signature | Data needed | Best for | Type file |
|---|---|---|---|---|---|---|
| ★ Recipe cards | What triggers what? | Stacked cards typed trigger / condition / action, colour-coded tiles | The condition splitting into branches with their share | rules | automation builders, no-code docs | type-process.md |
| Human or machine | Who touches it? | Lanes: automated vs people; machine steps dashed | "5 of 7 automated · 6 min hands-on" bar | actor per step, touch time | automation ROI, staffing | type-swimlane.md |
| Waiting is the work | Where does the time go? | Day axis; hatched bars = queue time, thin solid bars = work | Elapsed vs work headline (3.1 days vs 6 minutes) | wait and work durations | lean reviews | type-timeline.md |
| Fork and join | What runs in parallel? | BPMN-style events and `+` gateways | The join waits for the slowest branch (2 h), critical branch in accent | branch durations | runbooks | type-process.md |
| The clock | When does it escalate? | 72 h axis in ok / late / escalated zones; events above and below | Outcome split bar (92% / 6% / 2%) | SLA thresholds, event times, outcome shares | service agreements, policy docs | type-timeline.md |
| Where work sits | What's stuck right now? | Columns = states; one dot per item, coloured by age | "Oldest 3.4 d" flag on the worst queue | items per state with age | standups, ops dashboards | type-kanban.md |

## Decision tree
Sample: routing support email, 1,000 a day.

| Variant | Question | Encoding | Signature | Data needed | Best for | Type file |
|---|---|---|---|---|---|---|
| ★ Questions down, answers out | What gets asked, in what order? | Top-down yes/no tree; outcomes as colour-coded pills | "5 questions · 6 outcomes · never more than 3 deep" | questions, outcomes | policies, routing rules | type-tree.md |
| Weighted branches | How often does each answer happen? | Left-to-right; branch width = volume; outcome bars | Share labels at the first split (62% / 38%) | counts per branch | tuning rules, staffing queues | type-tree.md + type-sankey.md |
| Expected value | Which option should we pick? | Decision-analysis notation: ■ decision, ● chance, ◁ payoff; EV rolled back | Rejected branch struck through (//); "Pick: Build, $480k net" | options, probabilities, payoffs | investment decisions, board memos | type-tree.md |
| One path, walked | Why did this case go where it went? | Question cards with the chosen answer; rail of steps | The case itself at the top (email subject), the outcome card in accent | one real case | explainers, agent playbooks | type-tree.md |
| Icicle | What does the whole tree look like at scale? | Space-filling partition; height = volume, depth = column | No lines at all | counts per node | dense trees, audits | type-treemap.md |
| Rule table | What are all the rules side by side? | Decision table: rows = outcomes, dots = yes / no / not asked | "6 rules, same logic as the tree" | the tree | specs, handing to engineering | type-heatmap.md (matrix rules) |

## Project and operations
Sample: 12-week site relaunch, week 8, running late.

| Variant | Question | Encoding | Signature | Data needed | Best for | Type file |
|---|---|---|---|---|---|---|
| ★ Gantt, honestly | Are we on schedule? | Actual bars filled to % done over thin baseline bars; FS dependency elbows; critical path in accent | Slip labels (+1.5 wk); planned vs forecast launch diamonds; today line | plan dates, actual dates, % done, dependencies | delivery reviews, client updates | type-gantt.md |
| Now, next, later | What's coming, how sure are we? | Three columns, no dates past the quarter | Solidity = confidence (solid → outline → dashed and faded) | items with owner and status | stakeholder roadmaps | type-story-map.md / kanban |
| Burn-up with a cone | When will we really finish? | Stepped scope line, done line, forecast cone from today | Scope growth label (+43%); best and likely finish markers | scope and done per week, velocity range | steering meetings, scope talks | type-line.md |
| Who is overloaded | Who's stretched, and when? | People × weeks heatmap; shade = % allocated; red over 100% | The pairing to fix ("Sam peaks at 130% in the week Rui frees up") | allocation per person per week | staffing calls | type-heatmap.md |
| Risks on the move | Which risks are getting worse? | 3×3 likelihood × impact matrix | Arrows from last week's position; dashed ring on new risks | risk scores now and last period | RAID logs, steering packs | type-quadrant.md |
| Status with memory | What's the trend, not just today's colour? | Rows = workstreams; RAG chip, six-week history dots, % done, next milestone | "CMS went red two weeks ago" | weekly RAG history | weekly status, portfolio views | type-heatmap.md (matrix) |

---

## Adding a studio for another type

1. Write six questions a real reader of that type asks.
2. Keep the ones the data can answer; drop the rest.
3. For each, fill the row: encoding, signature, data needed, best for.
4. Build all of them on **one** sample dataset, so the reader compares
   encodings, not data.
5. Render in Clean and one hand style; fix collisions; mark the default ★.

Candidates not built yet: timeline, org chart, data flow, ER, sequence,
user journey.
