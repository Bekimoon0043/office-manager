package com.luxurycon.office.domain

import com.luxurycon.office.data.flag
import com.luxurycon.office.data.isPast
import com.luxurycon.office.data.items
import com.luxurycon.office.data.money
import com.luxurycon.office.data.num
import com.luxurycon.office.data.number
import com.luxurycon.office.data.obj
import com.luxurycon.office.data.parseDay
import com.luxurycon.office.data.showDate
import com.luxurycon.office.data.str
import com.luxurycon.office.data.today
import kotlinx.serialization.json.JsonObject

/** One list of a work area: the key in the answer of the database, its title, and what one entry is. */
data class Lane(val key: String, val title: String, val type: String, val states: String? = null, val urgent: Boolean = false)

/** A work area with its lists in the order in which somebody works through them. */
enum class Area(val route: String, val title: String, val rpc: String, val web: String, val note: String, val lanes: List<Lane>) {
    Stock(
        "stock", "Stock and assets", "stock_overview", "/stock", "Receive, check, lend and return.",
        listOf(
            Lane("receive", "Confirm what you received", "stock_issue", "issue", urgent = true), Lane("arrivals", "Transfers to handle", "stock_transfer", "transfer", urgent = true), Lane("confirm", "Returns and use to check", "stock_issue", urgent = true),
            Lane("inspect", "To inspect or on hold", "stock_batch", "stock", urgent = true), Lane("overdue", "Not returned in time", "stock_issue", "issue", urgent = true), Lane("low", "Running low", "stock_item", urgent = true),
            Lane("demands", "Requested", "stock_demand"), Lane("expected", "Expected deliveries", "stock_supply"), Lane("cases", "Missing or damaged", "stock_case"), Lane("going_back", "To give back to the owner", "stock_batch"),
        ),
    ),
    Buying(
        "buying", "Purchasing", "buying_overview", "/purchasing", "From the need to the paid order.",
        listOf(
            Lane("needs", "Needs", "buy_need", "need", urgent = true), Lane("rounds", "Offers being collected", "buy_round", "round"), Lane("orders", "Orders", "buy_order", "order"),
            Lane("shipments", "Shipments", "buy_shipment", "shipment"), Lane("payments", "Payments and advances", "buy_payment", "payment", urgent = true), Lane("cases", "Supplier problems", "buy_case", "supplier_case", urgent = true),
            Lane("checks", "Expenses to check", "buy_settlement", "expense", urgent = true),
        ),
    ),
    Contracts(
        "contracts", "Contracts", "contracts_overview", "/contracts", "Deadlines, notices, offers and money.",
        listOf(
            Lane("clocks", "Deadlines", "com_clock", "clock", urgent = true), Lane("events", "Instructions and delays", "com_event", "event", urgent = true), Lane("notices", "Notices", "com_notice", "notice"),
            Lane("offers", "Submissions to the client", "com_offer", "offer"), Lane("permits", "Changed work that may proceed", "com_permit"), Lane("certs", "Payment certificates", "com_cert", "cert"), Lane("securities", "Guarantees and retentions", "com_security", "security"),
        ),
    ),
    Quality(
        "quality", "Quality", "quality_overview", "/quality", "Inspections and defects.",
        listOf(Lane("defects", "Open defects", "defect", "defect", urgent = true), Lane("inspections", "Inspections", "inspection", "inspection", urgent = true), Lane("closed", "Closed lately", "defect", "defect")),
    ),
    Renewals("renewals", "Renewals", "renewals_overview", "/renewals", "Licences, permits and insurances.", listOf(Lane("items", "Renewals", "renewal", "renewal"))),
    Office(
        "office", "People and office", "office_home", "/office", "Leave, cover and office cases.",
        listOf(Lane("next", "Waiting for you", "office_case", urgent = true), Lane("open_cover", "Duties without cover", "office_case", "office", urgent = true), Lane("mine", "Your cases", "office_case", "office"), Lane("away", "Away in the next two weeks", "")),
    );

    companion object { fun at(route: String?) = entries.firstOrNull { it.route == route } }
}

data class Entry(val type: String, val id: String?, val ref: String?, val title: String, val meta: String, val due: String?, val late: Boolean, val label: Label?, val amount: String?)

private fun JsonObject.first(vararg keys: String) = keys.firstNotNullOfOrNull { str(it) }

/** The lists name the same things differently. This picks the words a person needs in one line. */
fun Lane.entries(data: JsonObject): List<Entry> = data.items(key).filter { key != "items" || it.str("state") != "ended" }.map { o ->
    val unit = o.str("unit")
    val state = o.first("state", "status")
    val currency = o.str("currency")
    fun amountOf(name: String) = o.num(name)?.let { n -> currency?.let { money(n, it) } }
    val advance = o.obj("advance")?.takeIf { it.str("state") == "open" }
    val renewal = if (key == "items") o.obj("case") else null
    val title = o.first("title", "item", "name", "description", "goods", "scope", "check", "contract", "to", "supplier", "person", "reason", "ref") ?: "Record"
    val quantity = (o.num("waiting_quantity") ?: o.num("quantity"))?.takeIf { unit != null }?.let { "${number(it, 2)} $unit" }
    val facts = when (key) {
        "low" -> listOfNotNull(o.num("free")?.let { "${number(it, 2)} ${unit.orEmpty()} left" }, o.num("incoming")?.takeIf { it > 0 }?.let { "${number(it, 2)} coming" }, o.num("reorder_at")?.let { "order at ${number(it, 2)}" }, o.num("suggest")?.let { "buy about ${number(it, 2)}" })
        "away" -> listOfNotNull(listOfNotNull(o.str("starts_on"), o.str("ends_on")).distinct().joinToString(" to ") { showDate(it) } + if (o.str("ends_on") == null) ", last day not known" else "", o.str("cover")?.let { "Covered by $it" })
        "arrivals" -> listOfNotNull(listOfNotNull(o.str("from"), o.str("to")).joinToString(" to "), o.str("reason"))
        else -> listOfNotNull(
            if (o.flag("urgent") || o.str("priority") == "urgent") "Urgent" else o.str("urgent")?.takeIf { it != "false" },
            o.str("waiting")?.let { if (it == "return") "Return to check" else "Use to check" }, quantity,
            o.obj("totals")?.let { t -> "${number(t.num("arrived") ?: 0.0, 2)} of ${number(t.num("ordered") ?: 0.0, 2)} ${unit.orEmpty()} arrived".replace("  ", " ") },
            o.num("uncovered")?.takeIf { it > 0 }?.let { "${number(it, 2)} ${if (type == "office_case") "not covered" else "missing"}" },
            o.str("condition"), o.str("held_by"), o.str("goods"), o.str("reason"), o.str("hold_reason"), o.str("period"), o.str("order"),
            o.str("project") ?: o.str("project_id")?.let { data.obj("projects")?.str(it) }, o.first("place", "location", "where"),
            if (state == "ready" && type == "defect") o.str("verifier") else if (key == "receive") null else renewal?.str("processor") ?: o.first("holder", "supplier", "owner_name", "owner", "requester", "requested_by", "lead", "reviewer", "to", "processor", "coordinator", "accountant"),
            o.str("person"), o.str("step"), o.str("action"),
        )
    }
    val due = when {
        key == "away" || key == "confirm" || o.flag("done") || o.str("arrived_on") != null -> null
        key == "expected" && (o.obj("totals")?.num("undelivered") ?: 1.0) <= 0 -> null
        (key == "rounds" && state != "open") || (key == "offers" && state != "sent") || (key == "inspections" && state == "pending") -> null
        key == "payments" -> advance?.str("settle_by")
        key == "securities" || key == "permits" -> listOfNotNull(o.str("due_on"), o.str("expires_on")).minOrNull()
        else -> o.first("extended_to", "due_at", "due_on", "needed_on", "expected_on", "deadline", "earliest_at", "respond_by", "promised_on", "check_on", "forecast_on", "planned_at", "owner_due_on")
    }
    val amount = when {
        advance != null -> advance.num("balance")?.let { n -> currency?.let { "${money(n, it)} to settle" } }
        key == "offers" && unit == "days" -> o.num("offered")?.let { "${number(it, 2)} days" }
        key == "certs" && state == "certified" -> if ((o.num("open") ?: 0.0) > 0) amountOf("open")?.let { "$it open" } else "Paid"
        else -> amountOf("amount") ?: amountOf("total") ?: amountOf("applied_total") ?: amountOf("offered")
    }
    val late = key != "confirm" && (o.flag("late") || o.flag("overdue") || o.flag("missed") || advance?.flag("late") == true || (key in setOf("next", "notices", "inspections") && isPast(due)) || (key == "items" && parseDay(due)?.isBefore(today()) == true))
    Entry(
        type = if (renewal != null) "renewal_case" else if (type == "office_case") o.str("type") ?: type else type, id = renewal?.str("id") ?: o.str("id"), ref = o.first("po_no") ?: renewal?.str("ref") ?: o.str("ref"),
        title = title, meta = facts.filter { it.isNotBlank() && it != title }.distinct().joinToString(" · "), due = due, late = late,
        label = if (renewal != null) label("renewal_case", renewal.str("state")) else states?.let { label(it, if (advance != null) "open" else state) }, amount = amount,
    )
}
