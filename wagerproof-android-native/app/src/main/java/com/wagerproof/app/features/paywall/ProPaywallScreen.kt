package com.wagerproof.app.features.paywall

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.revenuecat.purchases.Offering
import com.revenuecat.purchases.PurchasesErrorCode
import com.revenuecat.purchases.PurchasesTransactionException
import com.revenuecat.purchases.Store
import com.revenuecat.purchases.models.SubscriptionOption
import com.wagerproof.app.BuildConfig
import com.wagerproof.app.R
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentMascot
import com.wagerproof.core.models.ProOffer
import com.wagerproof.core.services.AnalyticsService
import com.wagerproof.core.services.PaywallConversionTracker
import com.wagerproof.core.services.PicksExpiryService
import com.wagerproof.core.services.RevenueCatService
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private val Mint = Color(0xFF87F6A9)
private val Page = Color(0xFF090B0C)
private val Secondary = Color(0xFFB1BBB8)

/** US App Store listing, verified 2026-12-31. Labelled as App Store on Android. */
private const val RATING = 4.7f
private const val RATING_COUNT = 206
private val Reviews = listOf(
    "So much information to help you make better decisions." to "EveeD525",
    "…it takes complicated data and makes it easy to read…" to "SpaceGuy4",
    "…tons of data for every game…" to "Esoler393",
)

/**
 * The single WagerProof Pro membership, billed monthly or annually.
 * Design reference: docs/wagerproof-pro/iPhone.
 *
 * Google Play Billing is the only checkout here. Prices come from Play, and the
 * trial appears only when Play returns that offer for this shopper.
 */
@Composable
fun ProPaywallScreen(
    offering: Offering? = null,
    preview: Boolean = false,
    initialAnnual: Boolean = false,
    showsPicksExpiry: Boolean = false,
    source: String = "generic_feature",
    onRetry: () -> Unit = {},
    onDismiss: () -> Unit,
) {
    val graph = appGraph()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val scroll = rememberScrollState()
    val designPreview = preview && BuildConfig.DEBUG

    var period by remember { mutableStateOf(if (initialAnnual) ProOffer.Period.ANNUAL else ProOffer.Period.MONTHLY) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var manageUrl by remember { mutableStateOf<Uri?>(null) }
    var reaction by remember { mutableIntStateOf(0) }
    var dockHeight by remember { mutableIntStateOf(0) }

    val catalogReady = offering?.identifier == ProOffer.OFFERING_ID && offering.metadata[ProOffer.READY_KEY] == true
    fun pkg(item: ProOffer.Period) = offering?.takeIf { catalogReady }?.availablePackages?.firstOrNull {
        it.identifier == item.packageId && it.product.id == item.productId
    }
    // Play omits an offer the shopper cannot use, so presence is eligibility.
    val trialOption: SubscriptionOption? = pkg(ProOffer.Period.MONTHLY)?.product?.subscriptionOptions?.freeTrial
        ?.takeIf { ProOffer.isPromisedTrial(it.freePhase?.billingPeriod?.iso8601) }
    val trialEligible = designPreview || trialOption != null
    val showsTrial = period == ProOffer.Period.MONTHLY && trialEligible
    val selectedOption: SubscriptionOption? = when {
        period == ProOffer.Period.MONTHLY && trialOption != null -> trialOption
        else -> pkg(period)?.product?.subscriptionOptions?.basePlan
    }
    fun price(item: ProOffer.Period) = pkg(item)?.product?.subscriptionOptions?.basePlan?.fullPricePhase?.price?.formatted
        ?: if (designPreview) ProOffer.usd(item.usdCents) else "—"
    val annualSavings: Int? = if (designPreview) {
        ProOffer.savingsPercent(ProOffer.Period.ANNUAL.usdCents.toLong(), ProOffer.Period.MONTHLY.usdCents * 12L)
    } else {
        val monthly = pkg(ProOffer.Period.MONTHLY)?.product?.subscriptionOptions?.basePlan?.fullPricePhase?.price
        val annual = pkg(ProOffer.Period.ANNUAL)?.product?.subscriptionOptions?.basePlan?.fullPricePhase?.price
        if (monthly != null && annual != null && monthly.currencyCode == annual.currencyCode)
            ProOffer.savingsPercent(annual.amountMicros, monthly.amountMicros * 12) else null
    }
    val canBuy = designPreview || selectedOption != null
    val billingLine = if (canBuy) ProOffer.billingLine(period, price(period), trialEligible) else ""

    fun record(event: String) {
        if (!designPreview) AnalyticsService.track(event, mapOf(
            "source" to source, "variant" to "pro_v1", "plan" to "pro",
            "yearly" to (period == ProOffer.Period.ANNUAL), "trial" to showsTrial,
        ))
    }
    fun open(url: String) = context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    fun close() { record("paywall_dismissed"); onDismiss() }

    fun purchase() {
        if (designPreview) { message = "Design preview. No purchase was started."; return }
        val option = selectedOption
        val selected = pkg(period)
        if (busy || option == null || selected == null) return
        val current = graph.revenueCat.customerInfo
        val store = RevenueCatService.activeStore(current)
        // Play can replace its own plan. A plan billed elsewhere keeps charging.
        if (store != null && store != Store.PLAY_STORE) {
            manageUrl = current?.managementURL
            message = "Your current plan is billed outside Google Play. Cancel it there first so you aren't charged twice, then come back to upgrade."
            return
        }
        val activity = context.paywallActivity() ?: run { message = "Checkout is unavailable. Please try again."; return }
        busy = true
        scope.launch {
            try {
                record("paywall_checkout_started")
                PaywallConversionTracker.trackCheckoutStarted(source, selected)
                val result = RevenueCatService.purchasePro(activity, option, current)
                PaywallConversionTracker.trackConversion(source, result.storeTransaction, result.customerInfo, selected, offering)
                graph.revenueCat.refreshCustomerInfo()
                if (RevenueCatService.hasProEntitlement(result.customerInfo)) {
                    record("paywall_converted")
                    PicksExpiryService.cancel()
                    onDismiss()
                } else {
                    message = "Your purchase is processing. Restore purchases to refresh your access."
                }
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (error: PurchasesTransactionException) {
                when {
                    error.userCancelled -> record("paywall_purchase_cancelled")
                    error.code == PurchasesErrorCode.PaymentPendingError -> {
                        record("paywall_purchase_pending")
                        message = "Your payment is pending. Pro unlocks as soon as Google Play confirms it."
                    }
                    else -> { record("paywall_purchase_failed"); message = error.message }
                }
            } catch (error: Exception) {
                record("paywall_purchase_failed")
                message = error.localizedMessage ?: "Checkout failed. Please try again."
            } finally { busy = false }
        }
    }

    fun restore() {
        if (designPreview) { message = "Restore is available with the live subscription catalog."; return }
        if (busy) return
        busy = true
        scope.launch {
            try {
                record("paywall_restore_tapped")
                val info = RevenueCatService.restorePurchases()
                graph.revenueCat.refreshCustomerInfo()
                val tier = RevenueCatService.subscriptionTier(info)
                when {
                    RevenueCatService.hasProEntitlement(info) || graph.proAccess.isPro -> {
                        record("paywall_restore_completed")
                        PicksExpiryService.cancel()
                        onDismiss()
                    }
                    tier != null -> message = "Your WagerProof ${tier.title} plan was restored. Upgrade to Pro for full access."
                    else -> message = "No active WagerProof subscription was found for this Google account."
                }
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (error: Exception) {
                message = error.localizedMessage ?: "Purchases could not be restored. Please try again."
            } finally { busy = false }
        }
    }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP && showsPicksExpiry && !designPreview && !graph.proAccess.hasSubscription) {
                PicksExpiryService.showCountdown()
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(offering) {
        if (catalogReady && !designPreview) {
            AnalyticsService.track("paywall_presented", mapOf("source" to source, "variant" to "pro_v1", "trial_eligible" to trialEligible))
            PaywallConversionTracker.trackPaywallView(source, offering)
        }
    }
    BackHandler { if (!busy) close() }

    Box(Modifier.fillMaxSize().background(Page), contentAlignment = Alignment.TopCenter) {
        Image(
            painterResource(R.drawable.pro_paywall_hero), null,
            Modifier.fillMaxWidth().height(270.dp)
                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen; translationY = -scroll.value.toFloat() }
                .drawWithContent {
                    drawContent()
                    drawRect(Brush.verticalGradient(0.1f to Color.Black, 0.85f to Color.Transparent), blendMode = BlendMode.DstIn)
                },
            contentScale = ContentScale.Crop, alpha = .6f,
        )
        Column(
            Modifier.widthIn(max = 560.dp).fillMaxSize().verticalScroll(scroll).statusBarsPadding().padding(horizontal = 17.dp)
                .padding(bottom = with(LocalDensity.current) { dockHeight.toDp() } + 14.dp),
        ) {
            Wordmark()
            Column(Modifier.padding(top = 26.dp, bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Benefit("Build your own agents", "Set their sports, markets and strategy.") {
                    Box(Modifier.size(54.dp).clickable(remember { MutableInteractionSource() }, null) { reaction++ }
                        .semantics { role = Role.Button; contentDescription = "Make the agent react" }) {
                        AgentMascot(7, "#8981ff", 54.dp, identity = "pro-paywall", reaction = reaction, floating = true)
                    }
                }
                Benefit("Get daily picks on autopilot", "See the reasoning behind each pick.") {
                    Image(painterResource(R.drawable.pro_paywall_picks), null, Modifier.size(54.dp))
                }
                Benefit("Copy top winning agents globally", "Use their setup or customize it.") {
                    Image(painterResource(R.drawable.pro_paywall_agents), null, Modifier.size(54.dp))
                }
            }
            HorizontalDivider(color = Color.White.copy(.1f))
            Row(
                Modifier.fillMaxWidth().heightIn(min = 53.dp).clickable(onClickLabel = "Read reviews") { scope.launch { scroll.animateScrollTo(scroll.maxValue) } }
                    .semantics(mergeDescendants = true) { contentDescription = "$RATING out of 5 from $RATING_COUNT App Store ratings" },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center,
            ) {
                Text("$RATING", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.width(9.dp))
                Stars()
                Spacer(Modifier.width(9.dp))
                Text("$RATING_COUNT App Store ratings", color = Secondary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                Reviews.forEach { (quote, author) ->
                    Column(
                        Modifier.fillMaxWidth().background(Color(0xFF131718), RoundedCornerShape(16.dp))
                            .border(1.dp, Color.White.copy(.07f), RoundedCornerShape(16.dp)).padding(16.dp).semantics(mergeDescendants = true) {},
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text("“$quote”", color = Color.White, fontSize = 15.5.sp, lineHeight = 21.sp)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(author, color = Color(0xFFDCE6E2), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                            Text("App Store", color = Secondary, fontSize = 12.sp)
                        }
                    }
                }
            }
            if (!catalogReady && !designPreview) {
                Column(Modifier.fillMaxWidth().padding(vertical = 14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("Subscription options could not be loaded.", color = Color.White, fontSize = 14.sp)
                    TextButton(onClick = onRetry) { Text("Try again", color = Mint) }
                    TextButton(onClick = ::close) { Text("Continue with free access", color = Secondary) }
                }
            }
        }
        Box(
            Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(end = 8.dp, top = 4.dp).size(48.dp)
                .clickable(remember { MutableInteractionSource() }, null, enabled = !busy, onClick = ::close)
                .semantics { role = Role.Button; contentDescription = "Close paywall and continue with free access" },
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.size(32.dp).background(Color.Black.copy(.7f), CircleShape).border(1.dp, Color.White.copy(.19f), CircleShape), contentAlignment = Alignment.Center) {
                Text("✕", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clearAndSetSemantics {})
            }
        }
        val dock = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)
        Column(
            Modifier.align(Alignment.BottomCenter).widthIn(max = 560.dp).fillMaxWidth().onSizeChanged { dockHeight = it.height }
                .background(Color(0xF80E1111), dock).border(1.dp, Color.White.copy(.13f), dock)
                .navigationBarsPadding().padding(horizontal = 17.dp).padding(top = 20.dp, bottom = 6.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                PlanCard("Monthly", price(ProOffer.Period.MONTHLY), ProOffer.Period.MONTHLY, period, if (trialEligible) "${ProOffer.TRIAL_DAYS} days free" else null, !busy, Modifier.weight(1f)) {
                    period = it; record("paywall_plan_selected")
                }
                PlanCard("Annual", price(ProOffer.Period.ANNUAL), ProOffer.Period.ANNUAL, period, annualSavings?.let { "Save $it%" }, !busy, Modifier.weight(1f)) {
                    period = it; record("paywall_plan_selected")
                }
            }
            val enabled = canBuy && !busy
            Box(
                Modifier.padding(top = 10.dp).fillMaxWidth().height(48.dp).graphicsLayer { alpha = if (canBuy) 1f else .5f }
                    .clip(RoundedCornerShape(14.dp)).background(Brush.horizontalGradient(listOf(Color(0xFFA2F7A9), Color(0xFF69EF9E))))
                    .clickable(enabled = enabled, role = Role.Button, onClick = ::purchase),
                contentAlignment = Alignment.Center,
            ) {
                Text(if (busy) "Processing…" else ProOffer.purchaseLabel(showsTrial), color = Color(0xFF07160E), fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(billingLine, color = Color(0xFFCCD6D1), fontSize = 12.5.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 9.dp))
            Text("Renews automatically until canceled in Google Play.", color = Secondary.copy(.85f), fontSize = 10.5.sp, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 2.dp))
            Row(horizontalArrangement = Arrangement.Center) {
                TextButton(onClick = { open("https://wagerproof.bet/terms-and-conditions") }) { Text("Terms", color = Secondary, fontSize = 12.sp) }
                TextButton(onClick = { open("https://wagerproof.bet/privacy-policy") }) { Text("Privacy", color = Secondary, fontSize = 12.sp) }
                TextButton(onClick = ::restore, enabled = !busy) { Text("Restore purchases", color = Secondary, fontSize = 12.sp) }
            }
        }
    }

    message?.let { text ->
        val url = manageUrl
        val dismissMessage = { message = null; manageUrl = null }
        AlertDialog(
            onDismissRequest = dismissMessage, title = { Text("WagerProof Pro") }, text = { Text(text) },
            confirmButton = { TextButton(onClick = dismissMessage) { Text("OK") } },
            dismissButton = if (url == null) null else {
                { TextButton(onClick = { dismissMessage(); context.startActivity(Intent(Intent.ACTION_VIEW, url)) }) { Text("Manage plan") } }
            },
        )
    }
}

@Composable
private fun Wordmark() {
    Column(
        Modifier.fillMaxWidth().padding(top = 34.dp).clearAndSetSemantics { contentDescription = "WagerProof Pro"; heading() },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(buildAnnotatedString {
            append("Wager")
            withStyle(SpanStyle(color = Color(0xFF00E676))) { append("Proof") }
        }, color = Color.White, fontSize = 36.sp, fontWeight = FontWeight.ExtraBold, letterSpacing = (-1.8).sp)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val green = Color(0xB370F399)
            Box(Modifier.size(34.dp, 1.dp).background(Brush.horizontalGradient(listOf(Color.Transparent, green))))
            Text("PRO", color = Color(0xFFC1FFDB), fontSize = 13.sp, fontWeight = FontWeight.Bold, letterSpacing = 3.sp)
            Box(Modifier.size(34.dp, 1.dp).background(Brush.horizontalGradient(listOf(green, Color.Transparent))))
        }
    }
}

@Composable
private fun Benefit(title: String, detail: String, art: @Composable () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        art()
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Text(detail, color = Secondary, fontSize = 13.sp)
        }
    }
}

/** Clips the gold row to the true rating instead of rounding up to five. */
@Composable
private fun Stars() {
    Box(Modifier.clearAndSetSemantics {}) {
        Text("★★★★★", color = Color(0xFF625739), fontSize = 16.sp)
        Text("★★★★★", color = Color(0xFFFFCE59), fontSize = 16.sp, modifier = Modifier.drawWithContent {
            clipRect(right = size.width * RATING / 5f) { this@drawWithContent.drawContent() }
        })
    }
}

@Composable
private fun PlanCard(
    title: String, price: String, item: ProOffer.Period, current: ProOffer.Period, tag: String?,
    enabled: Boolean, modifier: Modifier, onSelect: (ProOffer.Period) -> Unit,
) {
    val isSelected = item == current
    val shape = RoundedCornerShape(14.dp)
    val spoken = listOfNotNull(title, "$price per ${if (item == ProOffer.Period.MONTHLY) "month" else "year"}", tag).joinToString(", ")
    Box(modifier) {
        Column(
            Modifier.fillMaxWidth().clip(shape).background(if (isSelected) Color(0xFF11271D) else Color(0xFF191C1E))
                .border(if (isSelected) 1.5.dp else 1.dp, if (isSelected) Mint else Color.White.copy(.14f), shape)
                .clickable(enabled = enabled) { onSelect(item) }
                .clearAndSetSemantics { contentDescription = spoken; selected = isSelected; role = Role.RadioButton }
                .padding(start = 12.dp, end = 12.dp, top = 14.dp, bottom = 9.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                Box(
                    Modifier.size(17.dp).background(if (isSelected) Mint else Color.Transparent, CircleShape)
                        .border(1.5.dp, if (isSelected) Mint else Color(0xFF747D79), CircleShape),
                    contentAlignment = Alignment.Center,
                ) { if (isSelected) Text("✓", color = Color(0xFF0A2516), fontSize = 10.sp, lineHeight = 11.sp, fontWeight = FontWeight.Black) }
            }
            Row(verticalAlignment = Alignment.Bottom) {
                Text(price, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                Text(item.suffix, color = Color(0xFFC8D1CE), fontSize = 12.sp, maxLines = 1, modifier = Modifier.padding(bottom = 3.dp))
            }
        }
        if (tag != null) Text(
            tag.uppercase(), color = if (isSelected) Color(0xFF0E321B) else Color(0xFFA0FFC0), fontSize = 10.sp, lineHeight = 12.sp,
            fontWeight = FontWeight.ExtraBold, maxLines = 1,
            modifier = Modifier.offset(x = 12.dp, y = (-9).dp).background(if (isSelected) Mint else Color(0xFF244934), RoundedCornerShape(6.dp))
                .padding(horizontal = 7.dp, vertical = 3.dp).clearAndSetSemantics {},
        )
    }
}

private tailrec fun Context.paywallActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.paywallActivity()
    else -> null
}
