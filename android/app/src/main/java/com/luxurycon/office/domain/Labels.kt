package com.luxurycon.office.domain

/** How a state is coloured. The words are always printed next to it. */
enum class Tone { Neutral, Info, Ok, Warn, Danger, Gold }
data class Label(val text: String, val tone: Tone)

private fun map(vararg entries: Triple<String, String, Tone>) = entries.associate { it.first to Label(it.second, it.third) }
private infix fun Pair<String, String>.of(tone: Tone) = Triple(first, second, tone)

/** The same words as the website (lib/labels.ts). */
private val LABELS: Map<String, Map<String, Label>> = mapOf(
    "task" to map(
        "draft" to "Draft" of Tone.Neutral, "requested" to "Requested" of Tone.Info, "assigned" to "Assigned" of Tone.Info, "ready" to "Ready" of Tone.Info, "active" to "In progress" of Tone.Info,
        "blocked" to "On hold" of Tone.Danger, "review" to "In review" of Tone.Warn, "correction" to "Correction needed" of Tone.Danger, "approved" to "Approved" of Tone.Ok, "closed" to "Closed" of Tone.Ok,
        "declined" to "Declined" of Tone.Neutral, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "project" to map(
        "draft" to "Draft" of Tone.Neutral, "intake" to "Intake" of Tone.Info, "pursuit" to "Pursuit" of Tone.Info, "submitted" to "Offer submitted" of Tone.Warn, "awarded" to "Awarded" of Tone.Info,
        "mobilizing" to "Mobilizing" of Tone.Info, "executing" to "Executing" of Tone.Ok, "testing" to "Testing" of Tone.Warn, "aftercare" to "Aftercare" of Tone.Info, "closed" to "Closed" of Tone.Neutral,
        "unsuccessful" to "Unsuccessful" of Tone.Neutral, "terminated" to "Terminated" of Tone.Danger,
    ),
    "gate" to map(
        "waiting" to "Not yet open" of Tone.Neutral, "pending" to "Waiting for decision" of Tone.Warn, "held" to "Held" of Tone.Danger, "approved" to "Approved" of Tone.Ok,
        "returned" to "Returned" of Tone.Danger, "refused" to "Refused" of Tone.Danger, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "log" to map("submitted" to "Awaiting review" of Tone.Warn, "accepted" to "Accepted" of Tone.Ok, "returned" to "Returned" of Tone.Danger),
    "report" to map(
        "complete" to "Complete" of Tone.Ok, "pending_review" to "Log awaiting review" of Tone.Warn, "update_missing" to "Update missing" of Tone.Danger, "no_activity_confirmed" to "No activity" of Tone.Neutral,
        "not_required" to "No update due" of Tone.Neutral, "unavailable" to "Source not readable" of Tone.Danger,
    ),
    "stock" to map(
        "inspection" to "To inspect" of Tone.Warn, "accepted" to "Accepted" of Tone.Ok, "quarantine" to "On hold" of Tone.Danger, "rejected" to "Rejected" of Tone.Danger, "issued" to "With a person" of Tone.Info,
        "transit" to "On the way" of Tone.Warn, "repair" to "Away for repair" of Tone.Warn, "installed" to "Installed" of Tone.Ok, "gone" to "No longer with us" of Tone.Neutral, "held" to "With a person" of Tone.Info,
        "open" to "Open" of Tone.Warn,
    ),
    "issue" to map("sent" to "Not confirmed by the holder" of Tone.Warn, "held" to "With the holder" of Tone.Info, "checking" to "Waiting for a check" of Tone.Warn, "cleared" to "Settled" of Tone.Ok),
    "transfer" to map("requested" to "Waiting for decision" of Tone.Warn, "authorized" to "Agreed, to send" of Tone.Info, "sent" to "On the way" of Tone.Info, "closed" to "Settled" of Tone.Ok, "cancelled" to "Cancelled" of Tone.Neutral),
    "need" to map(
        "draft" to "Draft" of Tone.Neutral, "sent" to "Sent" of Tone.Info, "review" to "With the technical approver" of Tone.Warn, "returned" to "To correct" of Tone.Danger, "to_buy" to "To buy" of Tone.Info,
        "at_risk" to "Comes too late" of Tone.Danger, "sourcing" to "Offers asked" of Tone.Info, "ordered" to "Ordered" of Tone.Info, "covered" to "Covered" of Tone.Ok, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "round" to map(
        "draft" to "Draft" of Tone.Neutral, "review" to "With Finance" of Tone.Warn, "returned" to "To correct" of Tone.Danger, "open" to "Collecting offers" of Tone.Info, "awarded" to "Ordered" of Tone.Ok, "cancelled" to "Stopped" of Tone.Neutral,
    ),
    "order" to map(
        "review" to "With Finance" of Tone.Warn, "returned" to "To correct" of Tone.Danger, "approved" to "Approved, not sent" of Tone.Info, "placed" to "Sent, not confirmed" of Tone.Info, "confirmed" to "Confirmed" of Tone.Ok,
        "held" to "Supplier changed it" of Tone.Danger, "closed" to "Closed" of Tone.Neutral, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "payment" to map(
        "review" to "With Finance" of Tone.Warn, "returned" to "To correct" of Tone.Danger, "approved" to "Approved, not paid" of Tone.Info, "held" to "Stopped" of Tone.Danger, "unclear" to "Bank result unclear" of Tone.Danger,
        "reported" to "Paid, not checked" of Tone.Warn, "paid" to "Paid" of Tone.Ok, "cancelled" to "Cancelled" of Tone.Neutral, "open" to "To settle" of Tone.Warn, "settled" to "Settled" of Tone.Ok,
    ),
    "shipment" to map(
        "planned" to "Planned" of Tone.Neutral, "released" to "May leave" of Tone.Info, "moving" to "On the way" of Tone.Info, "arrived" to "Arrived" of Tone.Ok, "closed" to "Closed" of Tone.Neutral, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "supplier_case" to map("open" to "Open" of Tone.Danger, "review" to "Waiting for a decision" of Tone.Warn, "agreed" to "Agreed, not finished" of Tone.Warn, "closed" to "Settled" of Tone.Ok),
    "expense" to map("reported" to "To check" of Tone.Warn, "verified" to "Checked" of Tone.Ok, "disputed" to "Question open" of Tone.Danger),
    "event" to map("new" to "To review" of Tone.Warn, "open" to "Open" of Tone.Warn, "closed" to "Closed" of Tone.Ok, "duplicate" to "Joined to another" of Tone.Neutral),
    "security" to map(
        "review" to "Waiting for a decision" of Tone.Warn, "returned" to "Returned" of Tone.Danger, "live" to "In force" of Tone.Ok, "closing" to "End being checked" of Tone.Warn, "closed" to "Closed" of Tone.Neutral,
    ),
    "clock" to map("unverified" to "Start not confirmed" of Tone.Danger, "running" to "Running" of Tone.Warn, "done" to "Done" of Tone.Ok, "ended" to "Ended" of Tone.Neutral),
    "notice" to map(
        "draft" to "Draft" of Tone.Neutral, "review" to "Waiting for a signature" of Tone.Warn, "returned" to "Returned" of Tone.Danger, "signed" to "Signed, delivery not proved" of Tone.Warn, "served" to "Delivered" of Tone.Ok, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "offer" to map(
        "review" to "Waiting for a decision" of Tone.Warn, "returned" to "Returned" of Tone.Danger, "signing" to "Waiting for a signature" of Tone.Warn, "signed" to "Signed, not sent" of Tone.Warn, "sent" to "With the client" of Tone.Warn,
        "answered" to "Answered" of Tone.Ok, "superseded" to "Replaced" of Tone.Neutral, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "cert" to map(
        "review" to "Waiting for a decision" of Tone.Warn, "returned" to "Returned" of Tone.Danger, "ready" to "Approved, not sent" of Tone.Warn, "applied" to "With the client" of Tone.Warn, "checking" to "Being checked" of Tone.Warn,
        "certified" to "Certified" of Tone.Ok, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "inspection" to map(
        "requested" to "Requested" of Tone.Info, "scheduled" to "Planned" of Tone.Info, "pending" to "Awaiting decision" of Tone.Warn, "accepted" to "Accepted" of Tone.Ok, "partial" to "Partly accepted" of Tone.Warn,
        "failed" to "Failed" of Tone.Danger, "not_performed" to "Not performed" of Tone.Neutral, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "defect" to map(
        "reported" to "Reported" of Tone.Danger, "contained" to "Contained" of Tone.Warn, "correcting" to "Being corrected" of Tone.Info, "ready" to "To reinspect" of Tone.Info, "concession" to "Concession requested" of Tone.Warn,
        "closed" to "Closed" of Tone.Ok, "no_defect" to "No defect found" of Tone.Neutral,
    ),
    "renewal" to map("unverified" to "Not verified" of Tone.Warn, "active" to "Verified" of Tone.Ok, "ended" to "Ended" of Tone.Neutral),
    "renewal_case" to map(
        "open" to "In preparation" of Tone.Info, "filed" to "Filed, awaiting decision" of Tone.Warn, "review" to "With the verifier" of Tone.Warn, "returned" to "Correction needed" of Tone.Danger, "renewed" to "Renewed" of Tone.Ok, "ended" to "Ended" of Tone.Neutral,
    ),
    "office" to map(
        "draft" to "Draft" of Tone.Neutral, "asked" to "Waiting for a decision" of Tone.Warn, "returned" to "Returned" of Tone.Danger, "open" to "Open" of Tone.Info, "outside" to "Waiting for others" of Tone.Warn, "check" to "To confirm" of Tone.Warn,
        "done" to "Finished" of Tone.Ok, "refused" to "Refused" of Tone.Danger, "cancelled" to "Cancelled" of Tone.Neutral,
    ),
    "person" to map("active" to "Active" of Tone.Ok, "suspended" to "Suspended" of Tone.Warn, "departed" to "Left" of Tone.Neutral, "pending" to "Not yet active" of Tone.Warn),
)

fun label(kind: String, state: String?): Label? =
    state?.let { LABELS[kind]?.get(it) ?: Label(it.replace('_', ' ').replaceFirstChar(Char::uppercase), Tone.Neutral) }

val ROLE_NAMES = mapOf(
    "EMP" to "Employee", "MGT" to "Management", "TEC" to "Technical authority", "FIN" to "Financial authority", "LEAD" to "Division lead", "PM" to "Project owner", "ENG" to "Technical contributor",
    "REV" to "Independent reviewer", "ACC" to "Accountant", "BUY" to "Purchasing executor", "PROC" to "External processor", "STORE" to "Custodian", "HOLD" to "Asset holder", "DOC" to "Document controller",
    "SIGN" to "Authorized signatory", "IT" to "Platform operator", "DEV" to "Software contributor", "AUD" to "Read-only reviewer",
)

/** The record on the website, for work the app does not open itself. */
fun webPath(type: String?, id: String?): String? {
    if (type == null || id == null) return null
    val simple = mapOf(
        "submittal" to "/engineering/submittals/", "lot" to "/engineering/lots/", "work_front" to "/engineering/fronts/", "inspection" to "/quality/inspections/", "defect" to "/quality/defects/",
        "form_record" to "/records/", "report" to "/reports/", "report_paper" to "/reports/papers/", "report_correction" to "/reports/corrections/", "review" to "/results/reviews/", "review_challenge" to "/results/challenges/",
        "renewal" to "/renewals/", "renewal_case" to "/renewals/cases/", "stock_item" to "/stock/items/", "stock_batch" to "/stock/units/", "stock_place" to "/stock/places/", "stock_supply" to "/stock/supplies/",
        "stock_demand" to "/stock/requests/", "stock_issue" to "/stock/issues/", "stock_transfer" to "/stock/transfers/", "stock_service" to "/stock/services/", "stock_case" to "/stock/cases/", "stock_count" to "/stock/counts/",
        "stock_adjustment" to "/stock/changes/", "stock_disposal" to "/stock/changes/", "buy_request" to "/purchasing/requests/", "buy_round" to "/purchasing/rounds/", "buy_order" to "/purchasing/orders/",
        "buy_shipment" to "/purchasing/shipments/", "buy_supplier" to "/purchasing/suppliers/", "buy_budget" to "/purchasing/budgets/", "buy_payment" to "/purchasing/payments/", "buy_case" to "/purchasing/cases/",
        "com_contract" to "/contracts/", "com_event" to "/contracts/events/", "com_clock" to "/contracts/deadlines/", "com_notice" to "/contracts/notices/", "com_variation" to "/contracts/variations/", "com_cert" to "/contracts/payments/",
        "office_case" to "/office/cases/", "staff_paper" to "/office/papers/", "ai_intake" to "/assist/files/", "ai_job" to "/assist/readings/", "ai_answer" to "/assist/answers/", "ex_unit" to "/growth/units/",
        "ws_order" to "/workshop/orders/", "ws_definition" to "/workshop/definitions/", "sw_product" to "/products/", "sw_release" to "/products/releases/", "cu_incident" to "/products/incidents/", "cu_customer" to "/products/customers/",
        "ev_event" to "/events/", "bd_listing" to "/bidding/", "es_unit" to "/estate/", "sp_zone" to "/spaces/", "ro_release" to "/rollout/", "ro_item" to "/rollout/tests/", "ro_defect" to "/rollout/problems/", "ro_load" to "/rollout/imports/",
        "task" to "/tasks/", "project" to "/projects/", "document" to "/documents/", "approval" to "/approvals/", "log" to "/reports/logs/", "daily_log" to "/reports/logs/",
    )
    simple[type]?.let { return it + id }
    return when {
        type == "buy_extract" -> "/purchasing/open/buy_offer/$id"
        type.startsWith("com_") -> "/contracts/open/$type/$id"
        type.startsWith("buy_") -> "/purchasing/open/$type/$id"
        type in setOf("requirement", "design_input", "rfi", "activity", "quality_point", "life_record", "handover_section") -> "/engineering/open/$type/$id"
        type in setOf("ex_record", "ws_alternative", "ws_cost", "cu_plan", "cu_entitlement", "es_hold", "es_change") -> "/growth/open/$type/$id"
        type == "engineering_impacts" -> "/projects/$id/engineering?view=basis"
        type == "routing_change" -> "/admin/routing"
        type == "policy" -> "/admin/policies"
        type == "process" -> "/reports"
        type == "custody" -> "/custody#$id"
        type == "ai_provider" || type == "ai_service" -> "/assist/service"
        type == "exception" -> "/admin/exceptions"
        type == "report_run" -> "/reports/service"
        type == "review_standard" -> "/results#standards"
        type == "stock_value" -> "/stock?view=value"
        type == "leave_type" || type == "office_schedule" -> "/office/setup"
        type == "ws_question" -> "/workshop/trace?question=$id"
        type == "ws_rate" -> "/workshop?view=rates"
        type == "ev_organizer" -> "/events?view=organizers"
        type == "bd_rule" -> "/bidding?view=rules"
        type == "bd_account" -> "/bidding?view=accounts"
        else -> null
    }
}

/** These requests are decided beside the goods, figures or papers they concern, as on the website. */
fun decidedOnRecord(type: String?): Boolean = type != null && (type in setOf("renewal_case", "submittal", "defect", "office_case") || Regex("^(stock|buy|com)_").containsMatchIn(type))
