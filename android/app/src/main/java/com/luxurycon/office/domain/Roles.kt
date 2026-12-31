package com.luxurycon.office.domain

import androidx.annotation.DrawableRes
import com.luxurycon.office.R
import com.luxurycon.office.data.Me

/** A page that can stand on the bottom bar or in the menu. */
enum class Page(val route: String, val label: String, @DrawableRes val icon: Int) {
    Home("home", "Home", R.drawable.ic_home),
    Tasks("tasks", "Tasks", R.drawable.ic_tasks),
    Decisions("decisions", "Decisions", R.drawable.ic_decisions),
    Projects("projects", "Projects", R.drawable.ic_projects),
    Reports("reports", "Reports", R.drawable.ic_reports),
    People("people", "People", R.drawable.ic_people),
    Documents("documents", "Documents", R.drawable.ic_documents),
    Stock("area/stock", "Stock", R.drawable.ic_stock),
    Buying("area/buying", "Buying", R.drawable.ic_buying),
    Contracts("area/contracts", "Contracts", R.drawable.ic_contracts),
    Quality("area/quality", "Quality", R.drawable.ic_quality),
    Renewals("area/renewals", "Renewals", R.drawable.ic_renewals),
    Office("area/office", "Office", R.drawable.ic_office),
    More("more", "More", R.drawable.ic_more),
}

/** The large buttons of a role: what it does most. */
enum class Quick(val route: String, val label: String, @DrawableRes val icon: Int) {
    WriteLog("create/log", "Write daily log", R.drawable.ic_log),
    Reminder("create/task?mode=personal", "New reminder", R.drawable.ic_calendar),
    Request("create/task?mode=request", "Request work", R.drawable.ic_send),
    Assign("create/task?mode=assign", "Assign work", R.drawable.ic_user_add),
    AddUser("people?add=true", "Add a user", R.drawable.ic_user_add),
    Decide("decisions", "Decide", R.drawable.ic_decisions),
    TeamTasks("tasks?view=Team", "Team tasks", R.drawable.ic_tasks),
    CheckStock("area/stock", "Open the store", R.drawable.ic_stock),
    OpenBuying("area/buying", "Open purchasing", R.drawable.ic_buying),
    FindDocument("documents", "Find a document", R.drawable.ic_search),
    Inspect("area/quality", "Open quality", R.drawable.ic_quality),
    Deadlines("area/contracts", "Contract deadlines", R.drawable.ic_calendar),
    Renew("area/renewals", "Open renewals", R.drawable.ic_renewals),
    ReadReports("reports", "Read reports", R.drawable.ic_reports),
}

/** What a home page shows below the first card, in this order. */
sealed interface Panel {
    data object Decisions : Panel
    data object Todo : Panel
    /** the company's or the person's tasks as a ring */
    data object TaskRing : Panel
    /** projects as buildings */
    data object Skyline : Panel
    data object Attention : Panel
    data object Team : Panel
    data object ReportDays : Panel
    /** accounts without a login, suspended accounts, background service */
    data object Accounts : Panel
    data object Exceptions : Panel
    data class Work(val area: Area, val lanes: List<String>) : Panel
}

data class RoleProfile(val code: String, val duty: String, val tabs: List<Page>, val quick: List<Quick>, val panels: List<Panel>) {
    val name get() = ROLE_NAMES[code] ?: code
}

private fun role(code: String, duty: String, tabs: List<Page>, quick: List<Quick>, vararg panels: Panel) = RoleProfile(code, duty, listOf(Page.Home) + tabs + Page.More, quick, panels.toList())

private val PROFILES = listOf(
    role(
        "MGT", "Decide, clear what is stuck and keep the company moving.", listOf(Page.Decisions, Page.Projects, Page.People), listOf(Quick.Decide, Quick.Assign, Quick.TeamTasks, Quick.AddUser),
        Panel.Decisions, Panel.Todo, Panel.Skyline, Panel.TaskRing, Panel.Attention, Panel.Team, Panel.ReportDays,
    ),
    role(
        "TEC", "Protect technical quality and give the technical decisions.", listOf(Page.Decisions, Page.Quality, Page.Projects), listOf(Quick.Decide, Quick.Inspect, Quick.Request, Quick.FindDocument),
        Panel.Decisions, Panel.Work(Area.Quality, listOf("defects", "inspections")), Panel.Skyline, Panel.Todo,
    ),
    role(
        "FIN", "Control budgets, orders, contracts and payments.", listOf(Page.Decisions, Page.Buying, Page.Contracts), listOf(Quick.Decide, Quick.OpenBuying, Quick.Deadlines, Quick.Request),
        Panel.Decisions, Panel.Work(Area.Buying, listOf("payments", "orders")), Panel.Work(Area.Contracts, listOf("certs", "securities")), Panel.Todo,
    ),
    role(
        "IT", "Keep people, access and the platform working.", listOf(Page.People, Page.Tasks, Page.Office), listOf(Quick.AddUser, Quick.Request, Quick.Reminder, Quick.FindDocument),
        Panel.Accounts, Panel.Exceptions, Panel.Todo, Panel.ReportDays,
    ),
    role(
        "AUD", "Read the record and follow the evidence.", listOf(Page.Reports, Page.Projects, Page.Documents), listOf(Quick.ReadReports, Quick.FindDocument),
        Panel.ReportDays, Panel.Skyline, Panel.TaskRing, Panel.Attention, Panel.Todo,
    ),
    role(
        "LEAD", "Give your team clear work and accept what it delivers.", listOf(Page.Tasks, Page.Projects, Page.Reports), listOf(Quick.Assign, Quick.TeamTasks, Quick.WriteLog, Quick.Request),
        Panel.Team, Panel.Decisions, Panel.Todo, Panel.Skyline, Panel.Work(Area.Office, listOf("next", "open_cover")),
    ),
    role(
        "PM", "Move your projects forward and keep the record complete.", listOf(Page.Projects, Page.Tasks, Page.Reports), listOf(Quick.WriteLog, Quick.Assign, Quick.Request, Quick.Inspect),
        Panel.Skyline, Panel.Decisions, Panel.Todo, Panel.Attention, Panel.Work(Area.Quality, listOf("defects")),
    ),
    role(
        "REV", "Review the evidence independently and decide.", listOf(Page.Decisions, Page.Quality, Page.Documents), listOf(Quick.Decide, Quick.Inspect, Quick.FindDocument, Quick.ReadReports),
        Panel.Decisions, Panel.Work(Area.Quality, listOf("inspections", "defects")), Panel.Todo,
    ),
    role(
        "DOC", "Keep documents current and in the right hands.", listOf(Page.Documents, Page.Tasks, Page.Renewals), listOf(Quick.FindDocument, Quick.Renew, Quick.Request, Quick.Reminder),
        Panel.Todo, Panel.Work(Area.Renewals, listOf("items")), Panel.Decisions, Panel.TaskRing,
    ),
    role(
        "SIGN", "Sign what is ready, with the full record in view.", listOf(Page.Decisions, Page.Contracts, Page.Documents), listOf(Quick.Decide, Quick.Deadlines, Quick.FindDocument),
        Panel.Decisions, Panel.Work(Area.Contracts, listOf("notices", "clocks")), Panel.Todo,
    ),
    role(
        "ACC", "Keep payments and records complete and traceable.", listOf(Page.Buying, Page.Contracts, Page.Tasks), listOf(Quick.OpenBuying, Quick.Deadlines, Quick.Decide, Quick.Request),
        Panel.Work(Area.Buying, listOf("payments", "orders")), Panel.Work(Area.Contracts, listOf("certs", "securities")), Panel.Decisions, Panel.Todo,
    ),
    role(
        "BUY", "Turn needs into orders that arrive on time.", listOf(Page.Buying, Page.Stock, Page.Tasks), listOf(Quick.OpenBuying, Quick.CheckStock, Quick.Request, Quick.Reminder),
        Panel.Work(Area.Buying, listOf("needs", "rounds", "orders", "cases")), Panel.Todo, Panel.Work(Area.Stock, listOf("expected", "low")),
    ),
    role(
        "STORE", "Receive, check, lend and count. Every piece has a place.", listOf(Page.Stock, Page.Buying, Page.Tasks), listOf(Quick.CheckStock, Quick.OpenBuying, Quick.Request, Quick.Reminder),
        Panel.Work(Area.Stock, listOf("receive", "arrivals", "confirm", "inspect", "overdue", "low", "demands")), Panel.Todo,
    ),
    role(
        "HOLD", "Look after what is in your hands and return it in time.", listOf(Page.Stock, Page.Tasks, Page.Documents), listOf(Quick.CheckStock, Quick.Request, Quick.Reminder),
        Panel.Work(Area.Stock, listOf("confirm", "overdue")), Panel.Todo,
    ),
    role(
        "PROC", "Handle the filings and shipments given to you.", listOf(Page.Renewals, Page.Tasks, Page.Buying), listOf(Quick.Renew, Quick.OpenBuying, Quick.FindDocument, Quick.Reminder),
        Panel.Todo, Panel.Work(Area.Renewals, listOf("items")), Panel.Work(Area.Buying, listOf("shipments")),
    ),
    role(
        "DEV", "Deliver software work with a clear record.", listOf(Page.Tasks, Page.Projects, Page.Documents), listOf(Quick.WriteLog, Quick.Request, Quick.Reminder, Quick.FindDocument),
        Panel.TaskRing, Panel.Todo, Panel.Skyline,
    ),
    role(
        "ENG", "Do the technical work, prove it and hand it over.", listOf(Page.Tasks, Page.Projects, Page.Quality), listOf(Quick.WriteLog, Quick.Inspect, Quick.Request, Quick.Reminder),
        Panel.Todo, Panel.TaskRing, Panel.Work(Area.Quality, listOf("defects", "inspections")), Panel.Skyline,
    ),
    role(
        "EMP", "Your work for today, in one place.", listOf(Page.Tasks, Page.Reports, Page.Documents), listOf(Quick.WriteLog, Quick.Request, Quick.Reminder, Quick.FindDocument),
        Panel.Todo, Panel.TaskRing, Panel.Decisions,
    ),
)

/** Every role somebody holds, the leading one first. Authorities and project ownership are not grants, so the account says them apart. */
fun rolesOf(me: Me): List<RoleProfile> {
    val held = buildSet {
        addAll(me.roles.map { it.role })
        if (me.isManager) add("MGT")
        if (me.isTechnical) add("TEC")
        if (me.isFinancial) add("FIN")
        if (me.isOperator) add("IT")
        if (me.isAuditor) add("AUD")
        if (me.isLead) add("LEAD")
        if (me.isProjectOwner) add("PM")
    }
    return PROFILES.filter { it.code in held }.ifEmpty { listOf(PROFILES.last()) }
}

fun profile(code: String) = PROFILES.first { it.code == code }
val AllProfiles get() = PROFILES
