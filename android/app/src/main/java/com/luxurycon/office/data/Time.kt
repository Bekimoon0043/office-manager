package com.luxurycon.office.data

import java.text.NumberFormat
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

/** Everybody reads and enters the time of the company, wherever the phone is. */
val CompanyZone: ZoneId = ZoneId.of("Africa/Addis_Ababa")
private val dayFormat = DateTimeFormatter.ofPattern("d MMM yyyy", Locale.ENGLISH)
private val timeFormat = DateTimeFormatter.ofPattern("d MMM yyyy, HH:mm", Locale.ENGLISH)

fun parseInstant(text: String?): Instant? = text?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.recoverCatching { _ -> Instant.parse(it) }.getOrNull() }
fun parseDay(text: String?): LocalDate? = text?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
fun isPast(text: String?): Boolean = parseInstant(text)?.isBefore(Instant.now()) ?: false
fun today(): LocalDate = LocalDate.now(CompanyZone)
fun hourNow(): Int = ZonedDateTime.now(CompanyZone).hour
fun LocalDateTime.toIso(): String = atZone(CompanyZone).toInstant().toString()

fun showDay(day: LocalDate): String = when (day) {
    today() -> "Today"
    today().plusDays(1) -> "Tomorrow"
    today().minusDays(1) -> "Yesterday"
    else -> day.format(dayFormat)
}

/** A date or a moment, whichever the text holds. */
fun showDate(text: String?): String = parseDay(text)?.let(::showDay) ?: parseInstant(text)?.atZone(CompanyZone)?.format(timeFormat) ?: ""
fun showMoment(at: LocalDateTime): String = at.format(timeFormat)

fun relative(text: String?): String {
    val at = parseInstant(text) ?: return showDate(text)
    val minutes = Duration.between(Instant.now(), at).toMinutes()
    val n = abs(minutes)
    val words = when {
        n < 1 -> return "now"
        n < 60 -> "$n min"
        n < 60 * 36 -> "${(n + 30) / 60} h"
        else -> "${(n + 720) / 1440} days"
    }
    return if (minutes < 0) "$words ago" else "in $words"
}

fun number(v: Double, digits: Int = 1): String = NumberFormat.getNumberInstance(Locale.ENGLISH).apply { maximumFractionDigits = digits }.format(v)
fun percent(v: Double): String = "${number(v)}%"
fun money(v: Double, currency: String?): String = "${currency ?: "ETB"} ${number(v, 2)}"
