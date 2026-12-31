package com.luxurycon.office.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.luxurycon.office.domain.Tone

/** The colours of the website (app/globals.css), so that both look like one product. */
@Immutable
data class Palette(
    val paper: Color, val ground: Color, val sunken: Color, val ink: Color, val muted: Color, val rule: Color, val control: Color,
    val brand: Color, val brandSoft: Color, val onBrand: Color, val gold: Color, val goldInk: Color, val goldSoft: Color,
    val ok: Color, val okSoft: Color, val warn: Color, val warnSoft: Color, val danger: Color, val dangerSoft: Color, val info: Color, val infoSoft: Color,
    val chart: Color, val chartRest: Color, val dark: Boolean,
) {
    fun of(tone: Tone): Pair<Color, Color> = when (tone) {
        Tone.Neutral -> muted to sunken
        Tone.Info -> info to infoSoft
        Tone.Ok -> ok to okSoft
        Tone.Warn -> warn to warnSoft
        Tone.Danger -> danger to dangerSoft
        Tone.Gold -> goldInk to goldSoft
    }
}

private val Light = Palette(
    paper = Color(0xFFFFFFFF), ground = Color(0xFFF1F4F0), sunken = Color(0xFFEBEFEA), ink = Color(0xFF12211A), muted = Color(0xFF4A5A50), rule = Color(0xFFD5DDD6), control = Color(0xFF728378),
    brand = Color(0xFF0B4A26), brandSoft = Color(0xFFE4EFE7), onBrand = Color.White, gold = Color(0xFFA67C52), goldInk = Color(0xFF7A5530), goldSoft = Color(0xFFF6EDE2),
    ok = Color(0xFF17693A), okSoft = Color(0xFFE3F3E8), warn = Color(0xFF855000), warnSoft = Color(0xFFFDF0D5), danger = Color(0xFFB3261E), dangerSoft = Color(0xFFFCE8E6), info = Color(0xFF1F5C99), infoSoft = Color(0xFFE5EFF9),
    chart = Color(0xFF17804A), chartRest = Color(0xFF8B9A90), dark = false,
)
private val Dark = Palette(
    paper = Color(0xFF121E18), ground = Color(0xFF0B1410), sunken = Color(0xFF22342A), ink = Color(0xFFE8EEE9), muted = Color(0xFFA9B8AE), rule = Color(0xFF2A3B31), control = Color(0xFF728A7C),
    brand = Color(0xFF7CC79A), brandSoft = Color(0xFF1B3326), onBrand = Color(0xFF04200F), gold = Color(0xFFC99F76), goldInk = Color(0xFFDDB892), goldSoft = Color(0xFF33281C),
    ok = Color(0xFF7FD19B), okSoft = Color(0xFF14341F), warn = Color(0xFFF0BD62), warnSoft = Color(0xFF3A2A0C), danger = Color(0xFFFF9F96), dangerSoft = Color(0xFF451A17), info = Color(0xFF93C2F2), infoSoft = Color(0xFF152F49),
    chart = Color(0xFF38A169), chartRest = Color(0xFF6F8277), dark = true,
)

/** The green frame is the same in both themes. */
object Chrome {
    val base = Color(0xFF032A14)
    val active = Color(0xFF0F4224)
    val rule = Color(0x33A9C0B1)
    val muted = Color(0xFFA9C0B1)
    val gold = Color(0xFFD9B48F)
    val alert = Color(0xFFFF9F96)
}

private val LocalPalette = staticCompositionLocalOf { Light }
val palette: Palette @Composable @ReadOnlyComposable get() = LocalPalette.current

private val type = Typography(
    headlineMedium = TextStyle(fontSize = 26.sp, lineHeight = 31.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.4).sp),
    headlineSmall = TextStyle(fontSize = 21.sp, lineHeight = 26.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.2).sp),
    titleLarge = TextStyle(fontSize = 19.sp, lineHeight = 24.sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
    titleSmall = TextStyle(fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 16.sp, lineHeight = 23.sp),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 20.sp),
    bodySmall = TextStyle(fontSize = 13.sp, lineHeight = 18.sp),
    labelLarge = TextStyle(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
    labelMedium = TextStyle(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold),
    labelSmall = TextStyle(fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Medium),
)

@Composable
fun LuxuryTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val p = if (dark) Dark else Light
    val base = if (dark) darkColorScheme() else lightColorScheme()
    val scheme = base.copy(
        primary = p.brand, onPrimary = p.onBrand, primaryContainer = p.brandSoft, onPrimaryContainer = p.ink, secondary = p.gold, onSecondary = p.paper, secondaryContainer = p.brandSoft, onSecondaryContainer = p.ink,
        tertiary = p.info, background = p.ground, onBackground = p.ink, surface = p.paper, onSurface = p.ink, surfaceVariant = p.sunken, onSurfaceVariant = p.muted, surfaceTint = p.paper,
        surfaceContainerLowest = p.paper, surfaceContainerLow = p.paper, surfaceContainer = p.paper, surfaceContainerHigh = p.paper, surfaceContainerHighest = p.sunken,
        outline = p.control, outlineVariant = p.rule, error = p.danger, onError = p.paper, errorContainer = p.dangerSoft, onErrorContainer = p.danger,
    )
    CompositionLocalProvider(LocalPalette provides p) {
        MaterialTheme(colorScheme = scheme, typography = type, shapes = Shapes(small = RoundedCornerShape(10.dp), medium = RoundedCornerShape(14.dp), large = RoundedCornerShape(20.dp), extraLarge = RoundedCornerShape(26.dp)), content = content)
    }
}
