package com.wagerproof.app.nav

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import com.wagerproof.core.design.tokens.AppColors
import kotlinx.coroutines.delay

@Composable
internal fun WhatsNew(done: () -> Unit) {
    Dialog(onDismissRequest = done) {
        Surface(shape = RoundedCornerShape(28.dp), color = AppColors.appSurface, contentColor = AppColors.appTextPrimary) {
            Column(Modifier.padding(22.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                Text("What’s New", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(18.dp)) {
                    Feature(Icons.Rounded.ViewStream, AppColors.appPrimary, "One unified feed",
                        "Find game picks and player props from every sport in one place.")
                    Feature(Icons.Rounded.Bolt, AppColors.appAccentBlue, "Swipe to save",
                        "Swipe left on a pick to add it to your Watchlist.")
                    SaveDemo()
                    Feature(Icons.Rounded.AutoAwesome, Color(0xFF9172EE), "Agents v4",
                        "Follow your agents’ research as they review picks. With Pro, create unlimited agents and keep up to 10 active each day.")
                }
                Button(done, Modifier.fillMaxWidth(), colors = ButtonDefaults.buttonColors(containerColor = AppColors.appPrimary, contentColor = Color.Black)) {
                    Text("Got it", fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

@Composable
private fun Feature(icon: ImageVector, tint: Color, title: String, detail: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, Modifier.background(tint.copy(alpha = .13f), RoundedCornerShape(12.dp)).padding(8.dp), tint)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text(detail, color = AppColors.appTextSecondary, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
private fun SaveDemo() {
    val swipe = remember { Animatable(0f) }
    var saved by remember { mutableStateOf(false) }
    val enabled = android.animation.ValueAnimator.areAnimatorsEnabled()
    LaunchedEffect(enabled) {
        if (enabled) while (true) {
            delay(800)
            swipe.animateTo(1f, tween(800))
            delay(300)
            swipe.animateTo(0f, tween(320))
            saved = true
            delay(1600)
            saved = false
        }
    }
    val progress = if (enabled) swipe.value else 1f
    Box(Modifier.fillMaxWidth().clearAndSetSemantics { }.clip(RoundedCornerShape(16.dp))
        .background(AppColors.appAccentBlue), contentAlignment = Alignment.CenterEnd) {
        Column(Modifier.width(72.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Rounded.Bolt, null, tint = Color.White)
            Text("Save", color = Color.White, fontSize = 12.sp)
        }
        Row(Modifier.fillMaxWidth().absoluteOffset(x = (-72 * progress).dp)
            .background(AppColors.appSurfaceElevated).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).absoluteOffset(x = (72 * progress).dp)) {
                Text("BOS  @  NYK", fontSize = 12.sp, color = AppColors.appTextSecondary)
                Text(if (saved) "Saved to Watchlist" else "Boston +3.5", fontWeight = FontWeight.Bold)
            }
            Icon(if (saved) Icons.Rounded.CheckCircle else Icons.Rounded.TouchApp, null,
                tint = if (saved) AppColors.appPrimary else AppColors.appTextSecondary)
        }
    }
}
