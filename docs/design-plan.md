# Design plan

How the platform should look and behave, why, and who builds what. The company logo sets the character. The specification (Volume 12) sets the limits.

## 1. What must stay (Volume 12)

- Green for the navigation shell and primary actions. Gold only for emphasis.
- Phone bottom bar: Home, Tasks, Projects, Reports, Inbox. Specialist tools are in the menu.
- Every status colour comes with words. Every chart has its values in text.
- Touch targets of at least 44 by 44 px. Widths of 320, 390, 768 and 1366 px. 200% text. Keyboard use. Visible focus.
- "My actions" and exceptions come first. The words on screen, the rules and the data do not change.

## 2. Direction

**A calm, bright work surface inside a deep green frame.** The frame carries the brand: forest green, the bronze shield, Roman capitals. The work area stays neutral, so status and next steps are the strongest things on the page. Luxury comes from spacing, alignment and restraint. It does not come from ornament.

The logo appears in the shell and on the sign-in pages. The artwork is cut from the supplied file and is not redrawn.

The one memorable element is the **next step panel**. It is the only panel with the logo green and the bronze line inside the work area, and only when the move is yours.

## 3. What the research says and what we do

| Finding | Decision |
|---|---|
| Hidden navigation made desktop tasks at least 39% slower ([NN/g](https://www.nngroup.com/articles/hamburger-menus/)) | Sidebar is always visible on desktop, with six named groups. Icons-only is a choice, never the default |
| Phone navigation works best when part of it is visible (same source) | Bottom bar of five, plus a menu with the same groups |
| Lists are easier to scan than cards ([NN/g](https://www.nngroup.com/articles/cards-component/)) | Work lists stay lists. Tables stay tables, with a fixed header |
| Single-column forms cause fewer mistakes ([Baymard](https://baymard.com/blog/avoid-multi-column-forms)) | One column. Two fields share a line only when they belong together |
| Name buttons by outcome, confirm only serious actions ([NN/g](https://www.nngroup.com/articles/confirmation-dialog/)) | Kept from the present dialogs |
| Latest news first, say what happens next ([NN/g](https://www.nngroup.com/articles/status-tracker-progress-update/)) | Each record opens with status, next step, holder and date |
| Light mode reads better for most people, some need dark ([NN/g](https://www.nngroup.com/articles/dark-mode/)) | Light and dark. The device decides unless the person chooses |
| Sources disagree on short pop-up messages ([Primer](https://primer.style/accessibility/toasts/)) | None. Results show in place, errors stay visible |
| Glass effects and AI sparkle cost legibility ([NN/g](https://www.nngroup.com/articles/liquid-glass/)) | Not used |
| Motion of 70 to 240 ms, exits shorter ([Carbon](https://carbondesignsystem.com/elements/motion/overview/)) | Used, and off when the device asks for less motion |

Not proven: no source tested command search with non-expert staff, or phones on building sites. Search is therefore an extra, never the only way. Try the shell and one approval with about five staff, some on site, before full use.

## 4. Tokens

Contrast is computed with the WCAG formula, on the page background and on white or dark surfaces. Text is at least 4.5:1 and control borders are at least 3:1.

| Token | Light | Dark | Use |
|---|---|---|---|
| ground | #F5F7F4 | #0B1410 | page |
| paper | #FFFFFF | #121E18 | cards |
| raised | #FFFFFF | #1A2921 | menus, dialogs |
| sunken | #EBEFEA | #22342A | hover, table heads |
| ink | #12211A | #E8EEE9 | text |
| muted | #4A5A50 | #A9B8AE | secondary text |
| rule | #D5DDD6 | #2A3B31 | dividers, card edges |
| control | #728378 | #728A7C | input borders |
| brand | #0B4A26 | #7CC79A | primary actions, links |
| brand-strong | #07381C | #97D8B0 | hover |
| on-brand | #FFFFFF | #04200F | text on brand |
| brand-soft | #E4EFE7 | #1B3326 | selected |
| gold | #A67C52 | #C99F76 | thin accents |
| gold-ink | #7A5530 | #DDB892 | gold text |
| gold-soft | #F6EDE2 | #33281C | gold surface |
| ok / soft | #17693A / #E3F3E8 | #7FD19B / #14341F | done |
| warn / soft | #855000 / #FDF0D5 | #F0BD62 / #3A2A0C | attention |
| danger / soft | #B3261E / #FCE8E6 | #FF9F96 / #451A17 | overdue, refused |
| info / soft | #1F5C99 / #E5EFF9 | #93C2F2 / #152F49 | in progress |
| chrome / active | #032A14 / #0F4224 | same | shell in both themes |
| chrome-muted / chrome-gold | #A9C0B1 / #D9B48F | same | shell text, markers |

Gold never means "warning", never carries body text and is never a primary button.

**Type.** Inter for the interface, Noto Sans Ethiopic for Amharic, Cinzel only for the company name. All are open licence and served from the app itself. Page title 24/30 on phones and 28/36 on desktops, section title 16/24 semibold in sentence case, body 14/20 on desktops and 16/24 on phones, inputs 16, smallest 12. Figures line up in columns.

**Shape.** Corners of 6 px for controls, 10 px for cards, 14 px for dialogs. Cards have an edge and no shadow. Only menus and dialogs float.

## 5. Shell

- **Sidebar groups.** Work: Home, Tasks, Decisions, Inbox. Projects: Projects, Reports, Quality, Contracts. Supply: Purchasing, Stock and assets. Records: Documents, Assistance, Registers and forms, Originals, Renewals. Company: Dashboard, People and office, My results, Who decides, Administration (when permitted).
- **Top bar (desktop).** Search with Ctrl K, a "New" menu, the inbox with its count, and an account menu with name, authority, sign-in security, theme and sign out.
- **Phone.** Green top bar with shield, search and menu. Bottom bar of five.
- **Search.** Ctrl K or the search field opens a panel: jump to a section, or search records for the typed words. The search page stays.

## 6. Shared parts

`PageHeader` (with a way back), `Section` (card), `RowLink` and `Row`, `Table`, `StatTiles`, `Split` (main and side column), `NextStep`, `Facts`, `Tabs`, `FilterChips`, `Badge`, `Notice`, `Empty`, `Modal`, `FormPanel`, `FormError`, `Field` and controls, `Button`. Pages use these and never set their own colours.

## 7. Page types

1. **Work list** (Home, Tasks, Decisions, Inbox): figures that filter, then rows. On wide screens other people's work sits beside mine.
2. **Record** (project, task, document, order, contract, case): header with status, next step panel, then `Split`. Main column: the content and the work. Side column: facts, people, dates, history. On phones the next step comes first and the facts follow.

   Rules for the next step panel, added after the independent review:
   - Its main button does exactly what its sentence says. Other actions go in their own card.
   - When a decision is open on the record, the panel names it and leads to it, and the decision card comes first in the main column.
   - When the move is yours, the sentence is a command and does not name you as holder. When nothing is due, the panel is titled "Status".
   - Evidence against an approval (missing records, failed requirements, unknown costs) is visible next to the decision, on every width.
3. **Hub** (Purchasing, Stock, Contracts, Office): tabs, filters, rows.
4. **Overview** (Dashboard, report figures): figures first, then charts, then tables.
   - The Dashboard answers three questions in the open: what needs attention, what waits for my decision, how the projects stand against the plan. Lists show five rows and the rest folds.
   - Everything else stands under "More details" as one line with its answer, and opens to the figures. A line turns red when its answer is a problem.
5. **Form**: one column, grouped, action bar at the end.
6. **Paper** (daily report): prints clean on A4, in black on white.

### Which header a page gets

One rule, so that the reader knows from the top of a page what kind of page it is:

| Header | Pages | Why |
|---|---|---|
| Green hero, with figures and one focus item | Home, Dashboard, Reports, a project, a daily report | The page sums up many records. The first question is "how do things stand". |
| Plain title, then one green card | Every other page where something waits for the reader: records (the next step), hubs and lists such as Tasks, Decisions, Quality, Documents, Renewals, Purchasing, Stock, Contracts and Office ("Look here first" or the next step) | The page is a place of work. The first question is "what do I do here". |
| Plain title only | The same pages when nothing waits for the reader, and forms, settings, search and menus | Green is kept for what needs somebody. |

- A page never has both a hero and a green card. On a hero the focus item stands inside it or, on a project, on a bright card over its edge.
- The first item of a list comes from the records the page already shows. If it is with somebody else, the card stays white and names the holder.
- The bronze ring is on the first item of Home. Elsewhere it is only for overdue work and for a decision that is the reader's.
- Requests to decide stand in one order everywhere: mine, then by review target, then by reference (`lib/decisions.ts`).
- The reminder to set up two-step sign-in is written out on Home only. Other pages show a small shield in the top bar, and phones show it on Home only.

## 8. Loading

No loading screens. They would make the server answer "found" before it knows whether a record exists or may be opened. A thin line on the pressed link shows that the tap registered, and buttons say "Working…".

## 9. Who builds what

| Agent | Work |
|---|---|
| Research 1, Research 2, Audit | Sources, tokens, present code (done) |
| Foundation | Tokens, fonts, logo, shell, shared parts, sign-in pages |
| Screens A | Home, Dashboard, Tasks, Decisions, Inbox, Search, My results, Who decides |
| Screens B | Projects, Engineering, Quality, Reports |
| Screens C | Documents, Records, Registers, Forms, Originals, Renewals, Assistance |
| Screens D | Purchasing, Contracts, Stock, People and office, Administration |
| Review | Independent check of design, accessibility and phone use |

## 10. Done when

- Type check, lint, build and all existing tests pass.
- Every page every role can reach opens without an error (crawler).
- No sideways scrolling at 320, 390, 768 and 1366 px. Light and dark both checked.
- The reviewer's serious findings are fixed.

## 11. Second direction: a living operating system (owner's brief of 29 December 2026)

This section replaces section 2 ("flat, no glass"), the shape rules of section 4 and section 8 wherever they differ. Colours, contrast, words, the next step rules and Volume 12 stay.

**What was wrong with the first version.** It is orderly but static. Cards are outlined boxes with equal weight. Nothing shows that a decision has just changed something. Home is a list with counters above it. A decision is read far from its evidence. Files open in another tab.

**Idea: the frame is the building, the work is lit inside it.** Deep green glass forms the frame. Work sits on soft raised surfaces in daylight. Bronze is the light: it appears where your attention belongs and moves when something changes.

### Motion (library: `motion`, the present name of Framer Motion)

| What happens | Motion | Why |
|---|---|---|
| Page opens | fade and scale .992 to 1, 220 ms | you went somewhere |
| Lists and cards | rise 8 px, 35 ms apart, first 10 only, 260 ms | reading order |
| Status changes | old word leaves, new word arrives, one ring of light | the act had an effect |
| Item is settled | row folds away, the rest close up | one less to do |
| Figures on Home | count up once, 600 ms | they are current |
| First item of Home, overdue work, a decision that is yours | one slow bronze ring, three times, then still | look here first |
| Tabs, chips, menu marker | the marker slides | where you are |
| Rows open | height spring, chevron turns | detail belongs to the row |
| Panels and dialogs | spring from the edge or the button, exit faster | where they came from |
| Press | scale .98 | the tap was felt |
| Next page is loading | the bronze line of the link grows once, slower and slower | it is on its way |

Limits: only transform and opacity (height for opening rows). Nothing loops. Text is readable without scripts and on slow phones, so entrances of server content are plain CSS. "Reduce motion" on the device turns all of it off. No motion delays a tap.

### Depth

- Four levels: ground, card (soft two-layer shadow, no hard edge), raised (hover, active), floating (panels, dialogs).
- Glass only for things that float over content: top bar, phone bars, menus, side panel, the figures on the Home header. Menus are nearly solid (97%), so that nothing below them can be read. Text on glass keeps 4.5:1 over the worst background. Solid when the device asks for less transparency or more contrast.
- Corners: 8 controls, 14 cards, 20 panels. Spacing in steps of 4, card padding 20.
- Page titles are larger and tighter. Metadata is quieter. One primary button per view.

### Charts and 3D

- A chart stands where it answers a question faster than the list below it: how the work is split, how it changes by day or month, who or what has most, how far a building is. No chart for one or two values.
- Four colours tell kinds apart (green, blue, gold, plum), checked for colour blindness in light and dark. A state wears the colour of its badge. Every value is also written as text.
- Depth never changes a value: the pie is a true circle with a rim below it, the front of a column has the true height, all project buildings have the same footprint and one floor is ten percent.
- Cards with a link lean toward the mouse, up to 7 degrees, and the emblem turns. Not on touch screens and not with "reduce motion".
- Blocks rise, floors settle and the pie is drawn once, when the picture is first seen.

### The screens management sees first

1. **Home.** A green header with the greeting and one focus item: the most urgent thing, its reason, its deadline and its button. Then **Needs your decision**, **Available actions**, **Blocked** and **Recent changes**. A decision row opens in place to show the question, the facts and the evidence; one more click opens the record. Deciding happens on the record, where every rule applies.
2. **Decisions.** A review desk: queue on the left, the selected request on the right with facts, gates and evidence preview. On phones the queue opens the record.
3. **Project.** A header with the stage journey, accepted against planned progress, and what blocks the next stage. Packages open in place.
4. **Record pages.** Evidence opens in a side panel beside the record, never in a lost tab. Download stays.

### Done when, in addition

- Management screens answer "what needs me" and "what can I do" in the first view at 1366 by 768 and 390 by 844.
- Every status change, settled item and opened row has its motion, and none remains with "reduce motion".
- No blank page without scripts. No layout jump. First load grows by less than 60 kB.
