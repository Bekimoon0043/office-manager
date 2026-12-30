# What is built, and what to set before first use

Implemented from the specification: Volumes 01 to 06 and 08 to 18. Volume 07 (Finance) was not supplied. Core forms have their own screens. The other enabled catalogue forms use one generic record with catalogue-driven fields, review routing and register listing; a generic record has no stock, ledger or payment effect.

From Volume 09, renewals (actions A01 and A02) and custody of originals are implemented under **Renewals** and **Originals**. Before first use, management must:

1. name an owner and a backup for the process "License and permit renewal" under Administration, Processes;
2. grant the external processor role to at least one person, better two, so that a backup exists;
3. grant the independent reviewer role to whoever verifies dates and replacements (a manager can also be the verifier);
4. confirm the two proposed settings `renewals.risk_days` (7) and `renewals.appointment_remind_minutes` (480), which the specification does not fix.

Volume 10 (engineering, operations and quality) is implemented under **Technical and quality** on each project and under **Quality** for all projects: requirements, design inputs, questions, change effects, models and materials, substitutions, expected life, programme and progress, production lots, work fronts, installed positions, quality plan, inspections, defects, concessions and handover by section. Before first use, management must:

1. grant the independent reviewer role to whoever decides inspections and verifies corrections. The person who asked for or did the work cannot decide it;
2. grant the document controller role to whoever issues approved drawings (the project owner can also issue). A work front opens only when its drawing is issued for installation at that place;
3. confirm the proposed setting `engineering.lookahead_days` (21), which the specification does not fix.

Parts of Volume 10 that need other volumes are not there: links to variations, claims and cost (Volumes 07 and 11), and offline capture on site (Volume 12). A production lot counts its own reported, accepted and fitted units and does not change any stock. Goods given out by a store can be named when a position is fitted; the store balance changes when the position is verified.

Volume 08 (inventory, warehouse and assets) is implemented under **Stock and assets** and under **Stock** on each project: item catalogue with duplicate check, places with custodians, deliveries, inspection, project requests and reservations, giving out, use, returns, transfers, service and calibration, labels, opening count and stocktakes, corrections, losses, disposal, owners of borrowed and hired goods, and cost status. Every quantity comes from a movement ledger that is never edited; corrections are new movements approved by a reviewer and finance. Before first use, management must:

1. grant the custodian role (STORE) to at least two people. Nobody can accept their own return or make the second count of their own line;
2. create the places and name a custodian and a backup for each;
3. grant the engineer, independent reviewer and accountant roles, which inspect technical goods, check items and counts, and confirm owners and cost;
4. run an opening count. Stock that is not counted and approved is not available;
5. confirm the proposed settings `stock.case_check_days` (2), `stock.service_notice_days` (14) and `stock.routine_by_engineer` (off, decision D05), which the specification leaves to management.

Labels carry the address in `NEXT_PUBLIC_APP_URL`, so set the final public address before printing them. Scanning opens the record for a signed-in person and never moves anything.

Parts of Volume 08 that need other volumes are not there: accounting entries and depreciation (Volume 07; the cost status and an account reference are kept, nothing is posted) and offline capture (Volume 12).

Volume 06 (procurement and logistics) is implemented under **Purchasing** and under **Purchasing** on each project: purchase requests with a technical check, how offers are asked for, offers and their technical comparison, landed cost, orders with technical and financial approval, sending and confirmation, delivery steps, factory inspections, shipments with papers and customs, invoices, payments, advances and expenses, supplier problems, changes and stops, budget lines, and suppliers with checked bank details. An approved order creates the expected delivery in **Stock and assets**, and accepted quantities there count for the order and its invoices. The app records payments made at the bank; it never moves money. People who need no prices do not receive them from the database. Before first use, management must:

1. grant the buyer role (BUY) and the accountant role (ACC), the processor role (PROC) for shipments, and the independent reviewer role. The person who records a payment cannot check it;
2. register the suppliers. The accountant confirms new bank details with a known contact, then the financial approver and an independent reviewer both approve them. No payment goes to unchecked details;
3. set the budget lines of each running project and of the office. An order needs a budget line;
4. set the places where goods arrive (Stock and assets);
5. decide the settings the specification leaves to management: `buying.amount_rule` (now every amount goes to the financial approver), `buying.fin_ceiling` (empty), `buying.linked_days` (30), `buying.block_overdue_advance` (on), `buying.answer_days` (3), `buying.case_days` (5) and `buying.shipment_papers`.

Parts of Volume 06 that need other volumes are not there: accounting entries and the client side of money (Volume 07) and offline capture (Volume 12).

Volume 11 (contracts, changes and claims) is implemented under **Contracts** and under **Contracts** on each project: contract records with their price list, amendments, people with authority on the client side, obligations and deadlines with their calculation, instructions and delays, notices with proof of delivery for each recipient, measured and valued changes, concessions, submissions and answers line by line, permission for changed work, time and cost claims, demands against us, client applications, certificates and payments, guarantees and retention, settlements and the final account. A project cannot close while contract matters are open. Concessions and our own cost reach only management and accounting. The app records client payments seen at the bank; it never moves money. It calculates dates and amounts but gives no legal opinion. Before first use, management must:

1. grant the signatory role (SIGN) with its mandate. Notices and submissions need that signature before they go out;
2. enter the contract of each running project with its price list. The technical and the financial approver compare it with the signed paper;
3. record who may instruct, measure, accept prices or time, and certify for each client, with the authority letter. Another person checks each entry;
4. copy the clauses that set a deadline, with the exact text, the closing hour and the calendar of that contract. The app does not guess them and does not use our office hours;
5. decide the settings the specification leaves to management: `commercial.work_before_price` (off, so no changed work starts without an accepted price) and `commercial.security_days`.

An instruction can be written down without a connection if the page **Record an instruction or delay** is already open. It stays on that device, marked "Pending synchronization", and is sent once the connection is back and the app is open. The page itself does not load without a connection, and photos are attached afterwards.

Parts of Volume 11 that need other volumes are not there: accounting entries for client invoices and payments (Volume 07).

Volume 13 (reporting, figures and performance reviews) is implemented under **Reports** and **My results**. Every day closes at 18:00, and each project, company process and open case gets one final report. A separate check, 15 minutes after closing (18:15), compares what was published with what was due; a missing day or report becomes a case for the operator and management and can be restored under **Report service**. Every published edition stays; a later fact makes a new edition that names the difference. From the daily reports come the management brief, the money and supply summary, the office summary, the weekly review of each project and the monthly review. Eighteen figures open the records behind them, as recorded each day or as corrected since. An employee sees the same evidence about their work as their manager, answers it and can challenge a record before an independent person. There is no ranking, no total score and no decision about pay or position. Before first use, management must:

1. name an owner and a backup for every company process, and a project manager for every project. They review the daily reports;
2. grant the platform operator role (IT) to whoever restores a failed day;
3. decide under Administration, Processes, whether a process gets one daily report or one for each open case;
4. agree the expected results with each employee before the period begins. A review without them says so;
5. confirm the proposed settings: `reports.publish_minutes` (10), `reports.check_minutes` (15), `reports.week_end_day` (5, Friday), `reports.review_response_days` (5), `reports.check_response_days` (3) and `reports.reviews_trial`. While the trial is on, every review is marked as a trial;
6. name under **Report service** who may export besides management. Every download is recorded and its address works for 15 minutes.

The worker runs the completeness check. Where the database offers `pg_cron`, the migration also schedules the check there, so a stopped worker is still noticed. Without `pg_cron` and without the worker, nobody is told about a missing day.

Parts of Volume 13 that need other volumes are not there: the cash position and cash forecast (Volume 07). The money summary shows only recorded invoices, certificates and payments. A summary produced late shows open items as they are at publication and says so.

The rest of Volume 09 (people and office) is implemented under **People and office**: recruitment with interviews and the appointment, preparation of a new employee, first review, leave with balances and cover for each open duty, moves between divisions, departure and clearance, staff files, letters in and out with proof of delivery, meetings and minutes, notices and company rules with confirmation of receipt, trips, visits to offices, supplies, IT help, regular duties and one calendar. Reasons for absence, pay terms and staff papers reach only the person, their supervisor where needed, and management. A stand-in gets no decision right. Access ends at the time of departure even when the clearance is still open. Before first use, management must:

1. name an owner and a backup for each company process under **People and office**, Setup;
2. name the supervisor of each employee in the staff file. Without a name, the lead of the division decides;
3. enter the approved leave rules under Setup. One manager enters a rule and the other confirms it. The specification states no leave rules, so the app starts with none and nobody can ask for leave until then. Enter the public holidays there too. Until then they count as working days;
4. enter the opening leave balance of each employee from a signed list;
5. grant the document controller, processor, custodian, accountant and operator roles. They register letters, make visits, hand out supplies, settle money and help with IT;
6. confirm the proposed settings `office.cover_notice_days` (2), `office.notice_days` (5) and `office.probation_notice_days` (14).

Parts of Volume 09 that need something else are not there: payroll and tax (Volume 07), attendance records (VA05, which the specification keeps off for the pilot; only its generic form exists), sending letters or email from the app (sending is recorded with its proof), and ending access in systems outside this app, which the operator confirms by hand.

Volume 14 (assistance and automation) is implemented under **Assistance**. Everybody can send a file and gets a receipt number at once. Document control gives the file its place, sees identical files and possible newer versions, and can ask the sender. The details of nine kinds of documents (offers, licences, filing receipts, letters, meeting notes, contract letters, delivery notes, equipment tags, site quantities) are settled one by one beside the paper. There is no button that accepts everything. The platform compares totals, names, dates and versions by fixed rules, and shows differences between offers in the purchase. Questions are answered from the records the person may open, with a link to each source, and change nothing. A record in the wrong place is closed at once and moved by document control. Twelve services can be paused one by one, and somebody else restarts them.

**The language model is off until the company allows it.** Everything above works without one: people type the details. With one, the worker prepares the details of allowed kinds of records and a short explanation of each daily report in English and Amharic. A person still settles each detail. An explanation with a number that is not in the report is not shown. To switch it on:

1. IT proposes the provider under **Assistance**, Services, Language model, with the location, retention and reuse terms from the contract, the kinds of records it may read and the services that may use it. A different person in management allows it.
2. Set `ANTHROPIC_API_KEY` on the worker service. For a worker on your own computer: `ant auth login   # or set ANTHROPIC_API_KEY, ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart`.
3. The proposed model is `claude-opus-5-6`. It needs 30-day data retention at Anthropic, so it is not available to an account with zero data retention. Calls are billed to that account.
4. When the model declines a document, no other model takes over, because management allowed one named model. A person fills in the details.

Before first use, management must name an owner and a backup for each service (Services), confirm the acceptance target for each kind of document (`assist.sample_target`, proposed 100 papers), and test the pause and the return to an earlier instruction. The sample figures appear under Results.

Not there from Volume 14: a direct connection to a mailbox or messaging app (files are sent by hand), Word and spreadsheet files in the model step (people read those), and the JSON catalogue and Python examples that the volume mentions, which were not in the supplied archive.

Volume 16 (implementation, testing, migration and rollout) is implemented under **Rollout**, visible to management, IT, audit and everybody who takes part in an open release. A release names the kinds of work that move, their owners, the records that count before and after, the tests, the problems, the training, the trial days, the recovery rehearsal and the switch-over steps. Thirteen controls show what is still open. Both managers say go on the same evidence. A change of evidence, dates or people brings a new decision. The start moves only the named kinds of work, and the dashboard shows which record counts for each. A stop sends work to a numbered continuity register, and work reopens only after every entry is settled.

Records come in as CSV under Rollout, Records: people, projects, suppliers, stock items and renewals are created, and other records are entered on their own page and linked by number. The source rows are never changed. Every row ends as loaded, already here or left out with a reason. Two rehearsals and the signature of a second person come before the load.

Before first use, management must confirm the proposed limits: 5 trial days in a row, 2 rehearsals of each import, 15 minutes of lost work and 240 minutes to recover.

What Volume 16 does not do here: work that is left out of a release is recorded, but its screens are not switched off. Excel files must be saved as CSV first. Opening stock quantities go through the opening count under Stock and are then linked. The platform records backups, restores and installed versions, and IT carries them out.

Volume 17 (manufacturing, software products and business expansion) is implemented under **Growth**: twelve optional functions, all off at the start. Workshop production covers product definitions, orders, material, inspection by serial number, tracing of lots, and cost. Software products cover builds, releases in groups, installations, recovery, customers and support. Events, bidding, building units, smart spaces and new workplaces complete the list.

A function starts in steps: somebody asks for a trial under **Optional functions**, management approves fixed people, places and dates, and it is switched on with its own release. The database refuses every new use outside that group and time. A stop keeps the records and lets started work be finished.

The fourteen forms X01 to X14 have starting texts under **Forms and templates**. They were written for this platform and are not company rules: what belongs to one case stands in [brackets], and a form with brackets left in it cannot be sent. Every form also prints as a blank page.

Before a function is used, management must settle the open decisions of the specification. The platform sets none of them:

1. ED01 and ED02: the first family of workshop products with a named production lead, how items are tracked, material allowances, alternates and who inspects;
2. ED03: Finance confirms internal rates, the treatment of offcuts and unfinished work, and how shared orders are split;
3. ED04: support, release groups, compatibility and who restores an earlier version, for each software product;
4. ED05: access, places, cancelling and payment exceptions before an event with real guests;
5. ED06: direction, times, equal offers, disputes and fees before a real lot;
6. ED07: reservation rules and purchaser changes before a real commitment on a unit;
7. ED08: a new company or shared product data needs its own decision. A workplace or cost center does not.

Not there from Volume 17: the live acceptance with real users, public pages for buyers, guests or bidders (employees record what they receive), and any payment or accounting entry. Money is only recorded by reference and checked by Finance.

Volume 07 (Finance) was not in the supplied archive and is not implemented, so a renewal holds only a reference to its fee record and never an amount. Volume 18 is the catalogue of forms and registers and is loaded as reference data. Its package is built into **Registers and forms**:

- All 168 templates can be searched by code, name or question. Each has a page with what it asks, who starts and reviews it, where it is filed, a blank page to print and a Word file. A group downloads as one Word file.
- The checks of the package run while a form is filled in and are shown again to the reviewer (`lib/forms/checks.ts`). They compare the numbers and dates of one entry. They advise; the review decides.
- The ten example records of the package fill the "Practise with it" part of their forms. Nothing typed there is saved.
- The 99 filing classes are listed under Filing.

Charts are in `components/graphs`: a pie with depth, block columns, ranked bars and the project buildings. Each shows its numbers in words as well.
