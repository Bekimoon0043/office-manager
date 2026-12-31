package com.luxurycon.office

import com.luxurycon.office.data.Decision
import com.luxurycon.office.data.Grant
import com.luxurycon.office.data.Me
import com.luxurycon.office.data.json
import com.luxurycon.office.domain.AllProfiles
import com.luxurycon.office.domain.Area
import com.luxurycon.office.domain.Page
import com.luxurycon.office.domain.Panel
import com.luxurycon.office.domain.decidedOnRecord
import com.luxurycon.office.domain.entries
import com.luxurycon.office.domain.rolesOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RulesTest {
    private fun me(vararg roles: String, tec: Boolean = false, pm: Boolean = false, mgt: Boolean = false) =
        Me("1", "Abel Tesfaye", null, null, null, null, roles.map { Grant(it, "company") }, mgt, tec, false, false, pm, false, false, 0, false)

    @Test fun `every role has its own pages`() {
        assertEquals(AllProfiles.size, AllProfiles.map { Triple(it.tabs, it.quick, it.panels) }.toSet().size)
        AllProfiles.forEach { p ->
            assertEquals(p.code, 5, p.tabs.size)
            assertEquals(p.code, 5, p.tabs.toSet().size)
            assertEquals(Page.Home to Page.More, p.tabs.first() to p.tabs.last())
            p.panels.filterIsInstance<Panel.Work>().forEach { w -> assertTrue("${p.code} ${w.lanes}", w.area.lanes.map { it.key }.containsAll(w.lanes)) }
        }
    }

    @Test fun `authorities and project ownership count as roles, and nobody is without a page`() {
        assertEquals(listOf("TEC", "PM", "ENG"), rolesOf(me("ENG", tec = true, pm = true)).map { it.code })
        assertEquals(listOf("EMP"), rolesOf(me()).map { it.code })
        assertEquals("MGT", rolesOf(me("EMP", mgt = true)).first().code)
    }

    @Test fun `requests that need their papers are decided on the website`() {
        listOf("stock_transfer", "buy_payment", "com_cert", "defect", "renewal_case", "submittal").forEach { assertTrue(it, decidedOnRecord(it)) }
        listOf("task", "project", "document", "routing_change", null).forEach { assertFalse("$it", decidedOnRecord(it)) }
    }

    @Test fun `the steps of one request are one decision`() {
        fun gate(request: String, mine: Boolean, label: String) = json("request_id" to request, "ref" to request, "title" to "T", "mine" to mine, "state" to "pending", "label" to label, "due_at" to null)
        val list = Decision.group(listOf(gate("B", false, "Finance"), gate("A", true, "Technical"), gate("A", false, "Management")))
        assertEquals(listOf("A", "B"), list.map { it.id })
        assertEquals("Technical", list.first().steps)
    }

    @Test fun `a short item says what is left and what to buy`() {
        val lane = Area.Stock.lanes.first { it.key == "low" }
        val row = lane.entries(json("low" to listOf(json("id" to "1", "name" to "Cable", "free" to 4, "unit" to "m", "reorder_at" to 10, "suggest" to 16)))).single()
        assertEquals("Cable", row.title)
        assertEquals("4 m left · order at 10 · buy about 16", row.meta)
    }
}
