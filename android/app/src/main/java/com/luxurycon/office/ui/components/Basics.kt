package com.luxurycon.office.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.luxurycon.office.R
import com.luxurycon.office.domain.Label
import com.luxurycon.office.domain.Tone
import com.luxurycon.office.ui.theme.Chrome
import com.luxurycon.office.ui.theme.palette

enum class ButtonKind { Primary, Secondary, Danger, Light }

/** Every button of the app: 52 dp high, gives way under the finger, and says when it works. */
@Composable
fun BigButton(
    text: String, onClick: () -> Unit, modifier: Modifier = Modifier, kind: ButtonKind = ButtonKind.Primary, @DrawableRes icon: Int? = null, busy: Boolean = false, enabled: Boolean = true,
) {
    val press = remember { MutableInteractionSource() }
    val down by press.collectIsPressedAsState()
    val scale by animateFloatAsState(if (down) 0.965f else 1f, spring(dampingRatio = 0.55f, stiffness = 700f), label = "press")
    val haptic = LocalHapticFeedback.current
    val p = palette
    val colors = when (kind) {
        ButtonKind.Primary -> ButtonDefaults.buttonColors(p.brand, p.onBrand, p.sunken, p.muted)
        ButtonKind.Secondary -> ButtonDefaults.buttonColors(p.paper, p.ink, p.paper, p.muted)
        ButtonKind.Danger -> ButtonDefaults.buttonColors(p.dangerSoft, p.danger, p.sunken, p.muted)
        ButtonKind.Light -> ButtonDefaults.buttonColors(Color.White, Chrome.base, Color.White.copy(alpha = 0.6f), Chrome.base)
    }
    Button(
        onClick = { if (!busy) { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove); onClick() } },
        modifier = modifier.heightIn(min = 52.dp).scale(scale), enabled = enabled, shape = RoundedCornerShape(16.dp), colors = colors, interactionSource = press,
        border = if (kind == ButtonKind.Secondary) BorderStroke(1.dp, p.control) else null, contentPadding = PaddingValues(horizontal = 18.dp, vertical = 12.dp),
        elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp, 0.dp, 0.dp),
    ) {
        AnimatedContent(busy, label = "busy") { working ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (working) CircularProgressIndicator(Modifier.size(20.dp), color = colors.contentColor, strokeWidth = 2.dp)
                else if (icon != null) Icon(painterResource(icon), null, Modifier.size(20.dp))
                if (working || icon != null) Spacer(Modifier.width(10.dp))
                Text(if (working) "Working…" else text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center)
            }
        }
    }
}

@Composable
fun Badge(label: Label, modifier: Modifier = Modifier) {
    val (ink, soft) = palette.of(label.tone)
    Row(modifier.clip(RoundedCornerShape(8.dp)).background(soft).padding(horizontal = 8.dp, vertical = 3.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(6.dp).background(ink, CircleShape))
        Text(label.text, Modifier.padding(start = 6.dp), color = ink, style = MaterialTheme.typography.labelMedium, maxLines = 1)
    }
}

@Composable
fun CardBox(modifier: Modifier = Modifier, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val p = palette
    val shape = MaterialTheme.shapes.large
    val body = @Composable { Column(Modifier.animateContentSize(), content = content) }
    if (onClick == null) Surface(modifier.fillMaxWidth(), shape, p.paper, p.ink, border = BorderStroke(1.dp, p.rule), content = body)
    else Surface(onClick, modifier.fillMaxWidth(), shape = shape, color = p.paper, contentColor = p.ink, border = BorderStroke(1.dp, p.rule), content = body)
}

@Composable
fun SectionTitle(title: String, count: Int? = null, action: String? = null, onAction: () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 8.dp, top = 6.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f, fill = false).semantics { heading() }, style = MaterialTheme.typography.titleMedium)
            if (count != null) Text(count.toString(), Modifier.padding(start = 8.dp).clip(CircleShape).background(palette.sunken).padding(horizontal = 9.dp, vertical = 2.dp), color = palette.muted, style = MaterialTheme.typography.labelMedium)
        }
        if (action != null) TextLink(action, onAction)
    }
}

@Composable
fun TextLink(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, color: Color = palette.brand) {
    Box(modifier.clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button, onClick = onClick).heightIn(min = 48.dp).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
        Text(text, color = color, style = MaterialTheme.typography.titleSmall)
    }
}

/** A titled card with rows. Long lists start folded, so that one page stays easy to read. */
@Composable
fun <T> ListCard(title: String, items: List<T>, empty: String, modifier: Modifier = Modifier, shown: Int = 4, action: String? = null, onAction: () -> Unit = {}, row: @Composable (T) -> Unit) {
    var open by rememberSaveable(title) { mutableStateOf(false) }
    CardBox(modifier) {
        SectionTitle(title, items.size, action, onAction)
        if (items.isEmpty()) Text(empty, Modifier.padding(start = 18.dp, end = 18.dp, bottom = 18.dp), color = palette.muted, style = MaterialTheme.typography.bodyMedium)
        else {
            (if (open) items else items.take(shown)).forEach { HorizontalDivider(color = palette.rule); row(it) }
            if (items.size > shown) {
                HorizontalDivider(color = palette.rule)
                Box(Modifier.fillMaxWidth().clickable(role = Role.Button) { open = !open }.heightIn(min = 50.dp), contentAlignment = Alignment.Center) {
                    Text(if (open) "Show less" else "Show all ${items.size}", color = palette.brand, style = MaterialTheme.typography.titleSmall)
                }
            }
        }
    }
}

@Composable
fun RecordRow(title: String, modifier: Modifier = Modifier, over: String? = null, meta: String? = null, badge: Label? = null, late: Boolean = false, end: String? = null, external: Boolean = false, onClick: (() -> Unit)? = null) {
    val p = palette
    Row(
        modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).heightIn(min = 64.dp).padding(horizontal = 18.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            if (!over.isNullOrBlank()) Text(over, color = p.muted, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(title, style = MaterialTheme.typography.titleSmall.copy(fontSize = MaterialTheme.typography.bodyLarge.fontSize), maxLines = 3, overflow = TextOverflow.Ellipsis)
            if (!meta.isNullOrBlank()) Text(meta, color = p.muted, style = MaterialTheme.typography.bodySmall, maxLines = 3, overflow = TextOverflow.Ellipsis)
            if (badge != null || !end.isNullOrBlank() || late) {
                Row(Modifier.padding(top = 3.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (late) Badge(Label("Late", Tone.Danger))
                    if (badge != null) Badge(badge, Modifier.weight(1f, fill = false))
                    if (!end.isNullOrBlank()) Text(end, color = if (late) p.danger else p.muted, style = MaterialTheme.typography.labelMedium, maxLines = 1)
                }
            }
        }
        if (onClick != null) Icon(painterResource(if (external) R.drawable.ic_external else R.drawable.ic_next), if (external) "Opens on the website" else null, Modifier.padding(start = 10.dp).size(20.dp), tint = p.muted)
    }
}

/** A line of a record: what it is, and what it says. */
@Composable
fun Fact(name: String, value: String?, tone: Color = Color.Unspecified) {
    if (value.isNullOrBlank()) return
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 7.dp)) {
        Text(name, color = palette.muted, style = MaterialTheme.typography.labelMedium)
        Text(value, color = tone, style = MaterialTheme.typography.bodyLarge)
    }
}

/** The green card on top of a page. */
@Composable
fun GreenCard(modifier: Modifier = Modifier, photo: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    Surface(modifier.fillMaxWidth(), MaterialTheme.shapes.extraLarge, Chrome.base, Color.White) {
        Box {
            if (photo) Image(painterResource(R.drawable.hero), null, Modifier.matchParentSize(), alignment = Alignment.CenterEnd, contentScale = ContentScale.Crop, alpha = 0.55f)
            Box(Modifier.matchParentSize().background(Brush.horizontalGradient(listOf(Chrome.base.copy(alpha = if (photo) 0.93f else 1f), Chrome.active.copy(alpha = if (photo) 0.62f else 1f)))))
            Column(Modifier.padding(20.dp), content = content)
        }
    }
}

@Composable
fun Message(title: String, text: String, @DrawableRes icon: Int = R.drawable.ic_done, action: String? = null, onAction: () -> Unit = {}) {
    Column(Modifier.fillMaxWidth().padding(28.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.size(64.dp).background(palette.brandSoft, CircleShape), contentAlignment = Alignment.Center) { Icon(painterResource(icon), null, Modifier.size(28.dp), tint = palette.brand) }
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        Text(text, color = palette.muted, style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center)
        if (action != null) BigButton(action, onAction, Modifier.padding(top = 8.dp), ButtonKind.Secondary)
    }
}

@Composable
fun NoticeBox(text: String, tone: Tone, modifier: Modifier = Modifier, title: String? = null) {
    val (ink, soft) = palette.of(tone)
    Row(modifier.fillMaxWidth().clip(MaterialTheme.shapes.medium).background(soft).padding(14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(painterResource(if (tone == Tone.Ok) R.drawable.ic_done else R.drawable.ic_warning), null, Modifier.size(20.dp), tint = ink)
        Column {
            if (title != null) Text(title, color = ink, style = MaterialTheme.typography.titleSmall)
            Text(text, color = if (title == null) ink else palette.ink, style = MaterialTheme.typography.bodyMedium, fontWeight = if (title == null) FontWeight.Medium else null)
        }
    }
}

/** The shape of the page while it loads. */
@Composable
fun Skeleton(cards: Int = 3) {
    val alpha by rememberInfiniteTransition(label = "wait").animateFloat(0.45f, 1f, infiniteRepeatable(tween(850), RepeatMode.Reverse), label = "wait")
    val tint = palette.sunken.copy(alpha = alpha)
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        repeat(cards) { i ->
            Column(Modifier.fillMaxWidth().border(1.dp, palette.rule, MaterialTheme.shapes.large).background(palette.paper, MaterialTheme.shapes.large).padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.width(150.dp).height(18.dp).background(tint, RoundedCornerShape(6.dp)))
                repeat(if (i == 0) 3 else 2) { Box(Modifier.fillMaxWidth(if (it % 2 == 0) 1f else 0.7f).height(14.dp).background(tint, RoundedCornerShape(6.dp))) }
            }
        }
    }
}
