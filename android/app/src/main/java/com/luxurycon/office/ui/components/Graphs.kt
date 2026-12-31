package com.luxurycon.office.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.luxurycon.office.data.Project
import com.luxurycon.office.data.percent
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.ui.theme.palette
import kotlin.math.ceil

@Composable
private fun grow(key: Any?, millis: Int = 900): Float {
    val a = remember(key) { Animatable(0f) }
    LaunchedEffect(key) { a.animateTo(1f, tween(millis, easing = FastOutSlowInEasing)) }
    return a.value
}

data class Slice(val label: String, val value: Int, val color: Color, val onClick: (() -> Unit)? = null)

/** One whole and its parts. The ring has a thickness below it, but its face is a true circle, so depth never makes a part look larger. */
@Composable
fun TaskRing(slices: List<Slice>, empty: String) {
    val total = slices.sumOf { it.value }
    val turn = grow(slices.map { it.value })
    val p = palette
    val solid = slices.filter { it.value > 0 }
    Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 14.dp, bottom = 18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Box(Modifier.size(132.dp, 142.dp), contentAlignment = Alignment.TopCenter) {
            Canvas(Modifier.matchParentSize()) {
                val thick = size.width * 0.17f
                val depth = 9.dp.toPx()
                val box = Size(size.width - thick, size.width - thick)
                drawOval(Color.Black.copy(alpha = if (p.dark) 0.35f else 0.10f), Offset(size.width * 0.06f, size.height - 17.dp.toPx()), Size(size.width * 0.88f, 17.dp.toPx()))
                fun ring(y: Float, side: Boolean) {
                    val at = Offset(thick / 2, thick / 2 + y)
                    if (total == 0) return drawArc(if (side) lerp(p.sunken, Color.Black, 0.2f) else p.sunken, 0f, 360f, false, at, box, style = Stroke(thick))
                    val gap = if (solid.size > 1) 2.5f else 0f
                    var from = -90f
                    solid.forEach { s ->
                        val sweep = s.value * 360f / total * turn
                        drawArc(if (side) lerp(s.color, Color.Black, 0.38f) else s.color, from + gap / 2, (sweep - gap).coerceAtLeast(1.5f), false, at, box, style = Stroke(thick))
                        from += sweep
                    }
                }
                var y = depth
                while (y > 0f) { ring(y, side = true); y -= 1f }
                ring(0f, side = false)
            }
            Column(Modifier.size(132.dp), Arrangement.Center, Alignment.CenterHorizontally) {
                Text("$total", style = MaterialTheme.typography.headlineMedium)
                Text(if (total == 1) "task" else "tasks", color = p.muted, style = MaterialTheme.typography.labelMedium)
            }
        }
        Column(Modifier.weight(1f)) {
            if (total == 0) Text(empty, color = p.muted, style = MaterialTheme.typography.bodyMedium)
            else slices.forEach { s ->
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).then(if (s.onClick != null && s.value > 0) Modifier.clickable(onClick = s.onClick) else Modifier).heightIn(min = if (s.onClick != null) 48.dp else 34.dp).padding(horizontal = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.size(11.dp).background(s.color, RoundedCornerShape(3.dp)))
                    Text(s.label, Modifier.weight(1f).padding(horizontal = 9.dp), color = if (s.value == 0) p.muted else p.ink, style = MaterialTheme.typography.bodyMedium)
                    Text("${s.value}", fontWeight = FontWeight.SemiBold, color = if (s.value == 0) p.muted else p.ink, style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
    }
}

/** A project as a building, drawn like the one on the website. One floor is ten percent; only the height carries the value. */
@Composable
fun Building(done: Double, plan: Double?, modifier: Modifier = Modifier) {
    val rise = grow(done to plan, 1000)
    val p = palette
    Canvas(modifier.aspectRatio(120f / 200f)) {
        val u = size.width / 120f
        val built = (done.coerceIn(0.0, 100.0) * rise).toFloat()
        fun y(percent: Float) = 172f - percent * 1.5f
        fun shape(vararg points: Pair<Float, Float>) = Path().apply { points.forEachIndexed { i, (x, yy) -> if (i == 0) moveTo(x * u, yy * u) else lineTo(x * u, yy * u) }; close() }
        fun lid(yy: Float) = shape(60f to yy - 20f, 100f to yy, 60f to yy + 20f, 20f to yy)
        fun body(from: Float, to: Float) = shape(20f to from, 20f to to, 60f to to + 20f, 100f to to, 100f to from, 60f to from + 20f)
        val line = Stroke(0.8f * u, join = StrokeJoin.Round)
        val frame = p.control.copy(alpha = 0.7f)

        drawOval(Color.Black.copy(alpha = if (p.dark) 0.4f else 0.10f), Offset(10f * u, 161f * u), Size(112f * u, 38f * u))
        drawPath(lid(172f), p.sunken); drawPath(lid(172f), frame, style = line)
        // the whole building, still to come
        drawPath(body(y(0f), y(100f)), frame, style = line)
        drawPath(lid(y(100f)), frame, style = line)
        drawLine(frame, Offset(60f * u, 192f * u), Offset(60f * u, (y(100f) + 20f) * u), 0.8f * u)
        // what the plan expects today and is not built
        val target = plan?.toFloat()?.coerceIn(0f, 100f)
        if (target != null && target > built && rise == 1f) {
            drawPath(body(y(built), y(target)), p.gold.copy(alpha = 0.28f)); drawPath(lid(y(target)), p.gold.copy(alpha = 0.35f))
        }
        repeat(ceil(built / 10f).toInt()) { i -> floor(i, built, p.chart, u, ::y, ::shape, ::lid) }
        if (target != null) drawPath(
            Path().apply { moveTo(20f * u, y(target) * u); lineTo(60f * u, (y(target) + 20f) * u); lineTo(100f * u, y(target) * u) }, p.gold, style = Stroke(2.5f * u, join = StrokeJoin.Round),
        )
    }
}

private fun DrawScope.floor(i: Int, built: Float, color: Color, u: Float, y: (Float) -> Float, shape: (Array<out Pair<Float, Float>>) -> Path, lid: (Float) -> Path) {
    val low = y(i * 10f) - if (i > 0) 2f else 0f
    val high = minOf(low - 0.5f, y(minOf(built, i * 10f + 10f)))
    drawPath(shape(arrayOf(20f to low, 20f to high, 60f to high + 20f, 60f to low + 20f)), lerp(color, Color.Black, 0.18f))
    drawPath(shape(arrayOf(100f to low, 100f to high, 60f to high + 20f, 60f to low + 20f)), lerp(color, Color.Black, 0.40f))
    drawPath(lid(high), lerp(color, Color.White, 0.28f))
    if (low - high > 8f) listOf(0.2f, 0.5f, 0.8f).forEach { k ->
        val window = Color.White.copy(alpha = 0.3f)
        val left = 20f + 40f * k to low - 5f + 20f * k
        val right = 60f + 40f * k to low + 17f - 20f * k
        drawPath(shape(arrayOf(left.first - 4 to left.second, left.first - 4 to left.second - 6, left.first + 4 to left.second - 2, left.first + 4 to left.second + 4)), window)
        drawPath(shape(arrayOf(right.first - 4 to right.second, right.first - 4 to right.second - 6, right.first + 4 to right.second - 10, right.first + 4 to right.second - 4)), window)
    }
}

fun standing(project: Project): Label = when {
    project.paused -> Label("Paused", Tone.Danger)
    project.done == null -> Label("No progress basis", Tone.Warn)
    project.plan == null -> Label("No plan dates", Tone.Neutral)
    project.behind > 0 -> Label("Behind plan", Tone.Danger)
    else -> Label("On plan", Tone.Ok)
}

@Composable
fun Skyline(projects: List<Project>, onOpen: (Project) -> Unit) {
    if (projects.isEmpty()) {
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, bottom = 18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Building(0.0, null, Modifier.width(84.dp))
            Text("You see no running project yet. Each project becomes a building here and fills floor by floor as work is accepted.", color = palette.muted, style = MaterialTheme.typography.bodyMedium)
        }
        return
    }
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(start = 12.dp, end = 12.dp, bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        projects.forEach { project ->
            Column(
                Modifier.width(138.dp).clip(MaterialTheme.shapes.medium).clickable { onOpen(project) }.padding(8.dp).semantics(mergeDescendants = true) { contentDescription = "${project.name}: ${project.done?.let(::percent) ?: "unknown"} done" },
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Building(project.done ?: 0.0, project.plan, Modifier.width(104.dp))
                Text(project.name, style = MaterialTheme.typography.titleSmall, maxLines = 2, minLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                Text((project.done?.let(::percent) ?: "?") + " done" + (project.plan?.let { ", plan ${percent(it)}" } ?: ""), color = palette.muted, style = MaterialTheme.typography.labelMedium)
                Badge(standing(project))
            }
        }
    }
}

data class Day(val label: String, val value: Int, val of: Int)

/** Complete reports per day. The frame is what was due. */
@Composable
fun DayBlocks(days: List<Day>) {
    val top = days.maxOfOrNull { maxOf(it.of, it.value) }?.coerceAtLeast(1) ?: 1
    val rise = grow(days)
    val p = palette
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 16.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        days.forEach { d ->
            Column(Modifier.weight(1f).semantics(mergeDescendants = true) { contentDescription = "${d.label}: ${d.value} of ${d.of} reports complete" }, horizontalAlignment = Alignment.CenterHorizontally) {
                Text("${d.value}", color = if (d.value > 0) p.ink else p.muted, style = MaterialTheme.typography.labelMedium)
                Canvas(Modifier.fillMaxWidth().height(104.dp)) {
                    val lean = 6.dp.toPx()
                    val w = (size.width - lean).coerceAtMost(26.dp.toPx())
                    val x = (size.width - w - lean) / 2
                    val room = size.height - lean
                    val frame = room * d.of / top
                    drawRect(p.sunken, Offset(x, size.height - frame), Size(w, frame)); drawRect(p.control.copy(alpha = 0.6f), Offset(x, size.height - frame), Size(w, frame), style = Stroke(1f))
                    val h = room * d.value / top * rise
                    if (h > 0) {
                        val y = size.height - h
                        drawPath(Path().apply { moveTo(x, y); lineTo(x + lean, y - lean); lineTo(x + w + lean, y - lean); lineTo(x + w, y); close() }, lerp(p.chart, Color.White, 0.3f))
                        drawPath(Path().apply { moveTo(x + w, y); lineTo(x + w + lean, y - lean); lineTo(x + w + lean, size.height - lean); lineTo(x + w, size.height); close() }, lerp(p.chart, Color.Black, 0.4f))
                        drawRect(p.chart, Offset(x, y), Size(w, h))
                    }
                }
                Box(Modifier.fillMaxWidth().height(1.dp).background(p.control))
                Text(d.label, Modifier.padding(top = 4.dp), color = p.muted, style = MaterialTheme.typography.labelSmall)
            }
        }
    }
}

/** Open work per person on one scale; the red part is late. */
@Composable
fun WorkBar(name: String, open: Int, late: Int, most: Int) {
    val p = palette
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 9.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row {
            Text(name, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (late > 0) Text("$late late", Modifier.padding(end = 10.dp), color = p.danger, style = MaterialTheme.typography.titleSmall)
            Text("$open", style = MaterialTheme.typography.titleSmall)
        }
        Row(Modifier.fillMaxWidth().height(10.dp).clip(RoundedCornerShape(5.dp)).background(p.sunken)) {
            if (late > 0) Box(Modifier.weight(late.toFloat()).height(10.dp).background(p.danger))
            if (open > late) Box(Modifier.weight((open - late).toFloat()).height(10.dp).background(p.chart))
            if (most > open) Box(Modifier.weight((most - open).toFloat()))
        }
    }
}

@Composable
fun PlanBar(done: Double, plan: Double?, modifier: Modifier = Modifier) {
    val rise = grow(done)
    val p = palette
    Canvas(modifier.fillMaxWidth().height(12.dp)) {
        val r = androidx.compose.ui.geometry.CornerRadius(size.height / 2)
        drawRoundRect(p.sunken, cornerRadius = r)
        if (done > 0) drawRoundRect(p.chart, size = Size(size.width * (done.toFloat() / 100f).coerceIn(0f, 1f) * rise, size.height), cornerRadius = r)
        if (plan != null) drawRect(p.gold, Offset((size.width * (plan.toFloat() / 100f).coerceIn(0f, 1f) - 1.5.dp.toPx()).coerceAtLeast(0f), 0f), Size(3.dp.toPx(), size.height))
    }
}
