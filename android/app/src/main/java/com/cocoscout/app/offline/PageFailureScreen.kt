package com.cocoscout.app.offline

import android.content.Context
import android.content.ContextWrapper
import android.view.View
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.coerceAtMost
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.cocoscout.app.R
import androidx.fragment.app.FragmentActivity
import com.cocoscout.app.ui.ButtonSize
import com.cocoscout.app.ui.ButtonVariant
import com.cocoscout.app.ui.SharedButton
import com.cocoscout.app.ui.Tailwind
import dev.hotwire.core.turbo.errors.HttpError
import dev.hotwire.core.turbo.errors.VisitError
import dev.hotwire.core.turbo.errors.WebError
import kotlinx.coroutines.delay

private val Coustard = FontFamily(Font(R.font.coustard_regular))
private val Gray200 = Color(0xFFE5E7EB)
private val Gray500 = Color(0xFF6A7282)
/** Coco's artwork is 721 × 768. */
private const val COCO_RATIO = 768f / 721f

/**
 * What a page shows when it can't load, in place of Hotwire Native's own
 * "Error loading page" and the raw reason under it (Tim, 2026-12-03: "show
 * when the app is offline better than just with the error message. Perhaps
 * with coco on it"). Like PageFailureScreen.swift in the iOS app.
 *
 * Offline (the phone has no connection): Coco, "Your phone is offline", and
 * Try again. The page also loads by itself as soon as the connection is back
 * (Connectivity).
 *
 * Online, and the page still didn't load (CocoScout couldn't be reached, took
 * too long, or answered with an error): the same screen with words that say
 * so, and never that the phone is offline. It only loads again from Try
 * again, or by pulling down.
 *
 * Working the door with no connection: when the page didn't load for want of
 * a connection (or CocoScout couldn't be reached), the card also offers each
 * page for working the door this phone kept tonight (SavedDoor). That is how
 * the door opens with the phone offline, from whatever page the app was
 * trying to show.
 *
 * Coco is the card size (Tim's rule): exactly as wide as the white card she
 * rises behind, cut through her shirt as on Welcome back (SignInOverlay).
 * Where there's no room for her she steps off and the card stands alone,
 * as it always does in a sheet.
 */
object PageFailure {
    /**
     * The view a web screen hands Hotwire for a page that failed
     * (WebFragment, WebBottomSheetFragment). [inFront] says whether that
     * screen is the one showing, so only it loads itself again. [inSheet]:
     * a sheet is as tall as what's in it, so there the card stands alone
     * and the sheet stays short.
     */
    fun view(context: Context, error: VisitError, inSheet: Boolean = false, inFront: () -> Boolean, onRetry: () -> Unit): View =
        ComposeView(context).apply {
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnViewTreeLifecycleDestroyed)
            setContent { PageFailureScreen(error, inSheet, inFront, onRetry) }
        }
}

@Composable
private fun PageFailureScreen(error: VisitError, inSheet: Boolean, inFront: () -> Boolean, onRetry: () -> Unit) {
    val online by Connectivity.online.collectAsState()
    // Decided when the page failed, then kept up with the connection: a page
    // that failed for another reason turns into the offline screen if the
    // phone goes offline while it's showing.
    var offline by remember { mutableStateOf(!Connectivity.online.value) }
    var trying by remember { mutableStateOf(false) }
    val retry = {
        trying = true
        onRetry()
    }
    LaunchedEffect(online) {
        if (!online) offline = true
        // Back online: the page loads by itself.
        else if (offline && inFront()) retry()
    }
    // A page that fails again gets a new screen from Hotwire, and one that
    // loads has this one taken away. If neither happens, the button comes
    // back, and the screen stops saying offline once the phone isn't.
    LaunchedEffect(trying) {
        if (trying) {
            delay(15_000)
            trying = false
            if (Connectivity.online.value) offline = false
        }
    }

    val words = words(error, offline)
    val saved by SavedDoor.entries.collectAsState()
    val doors = if (offline || unreachable(error)) saved else emptyList()
    if (inSheet) {
        // At the top: the sheet opens part way, and its lower end is off the screen.
        Box(Modifier.fillMaxSize().background(Color.White).padding(horizontal = 20.dp, vertical = 24.dp), contentAlignment = Alignment.TopCenter) {
            FailureCard(words, trying, retry, doors, Modifier.widthIn(max = 420.dp).fillMaxWidth())
        }
        return
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.White).padding(vertical = 16.dp), contentAlignment = Alignment.Center) {
        val cardWidth = (maxWidth - 40.dp).coerceAtMost(420.dp)
        val imageHeight = cardWidth * COCO_RATIO
        val showing = cardWidth * (260f / 350f)
        // The card's own height isn't known yet; 220 covers its two lines and the button.
        val roomForCoco = constraints.hasBoundedHeight && maxHeight >= showing + 220.dp
        Column(Modifier.width(cardWidth), horizontalAlignment = Alignment.CenterHorizontally) {
            if (roomForCoco) {
                Image(painterResource(R.drawable.coco), contentDescription = "Coco, the CocoScout cat", contentScale = ContentScale.FillWidth,
                    modifier = Modifier.width(cardWidth).overlapBelow(imageHeight - showing))
            }
            FailureCard(words, trying, retry, doors, Modifier.fillMaxWidth())
        }
    }
}

/** The white card: the title, the sentence under it, Try again, and the copies of tonight's pages for working the door. */
@Composable
private fun FailureCard(words: Pair<String, String>, trying: Boolean, retry: () -> Unit, doors: List<SavedDoor.Entry>, modifier: Modifier) {
    Column(
        modifier
            .shadow(10.dp, RoundedCornerShape(22.dp))
            .background(Color.White, RoundedCornerShape(22.dp))
            .border(1.dp, Gray200, RoundedCornerShape(22.dp))
            .padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(words.first, modifier = Modifier.semantics { heading() },
                style = TextStyle(fontFamily = Coustard, fontSize = 26.sp, lineHeight = 30.sp, color = Tailwind.Gray900))
            Text(words.second, fontSize = 16.sp, lineHeight = 22.sp, color = Gray500)
        }
        if (trying) {
            Box(Modifier.fillMaxWidth().height(44.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.width(24.dp).height(24.dp), color = Tailwind.Pink500, strokeWidth = 3.dp)
            }
        } else {
            SharedButton("Try again", onClick = retry, size = ButtonSize.Large, fullWidth = true)
        }
        if (doors.isNotEmpty()) SavedDoors(doors)
    }
}

/** Working the door with no connection: each copy kept tonight, to open. */
@Composable
private fun SavedDoors(doors: List<SavedDoor.Entry>) {
    val activity = LocalContext.current.findActivity()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        HorizontalDivider(color = Gray200)
        Text("Working the door tonight?", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Tailwind.Gray900)
        Text("This phone kept a copy of each page for working the door it opened tonight. It works with no connection and sends everything to CocoScout once the connection is back.",
            fontSize = 15.sp, lineHeight = 21.sp, color = Gray500)
        doors.forEach { entry ->
            SharedButton("Work the door for ${entry.title}", onClick = { activity?.let { SavedDoorDialogFragment.open(it, entry) } },
                variant = ButtonVariant.Secondary, size = ButtonSize.Large, fullWidth = true)
        }
    }
}

private tailrec fun Context.findActivity(): FragmentActivity? = when (this) {
    is FragmentActivity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/** The page didn't load for want of an answer from CocoScout, rather than CocoScout's own answer. */
private fun unreachable(error: VisitError): Boolean =
    error is WebError || (error is HttpError && error.statusCode in setOf(0, -1))

/** The title and the sentence under it. */
private fun words(error: VisitError, offline: Boolean): Pair<String, String> = when {
    offline -> "Your phone is offline" to "This page will load by itself as soon as the connection is back."
    error is WebError.Timeout -> "This page didn't load" to "CocoScout took too long to answer. Please try again in a moment."
    // Turbo's own codes for a request that never got an answer (0 and -1), not the server's.
    error is HttpError && error.statusCode in setOf(0, -1) -> "This page didn't load" to "CocoScout couldn't be reached. Please try again in a moment."
    error is HttpError && error.statusCode in setOf(404, 410) -> "This page couldn't be found" to "It may have been moved or removed."
    error is HttpError && error.statusCode >= 500 -> "Something went wrong" to "CocoScout ran into a problem loading this page. Please try again in a moment."
    error is HttpError -> "This page didn't load" to "CocoScout couldn't open this page. Please try again in a moment."
    error is WebError -> "This page didn't load" to "CocoScout couldn't be reached. Please try again in a moment."
    else -> "This page didn't load" to "CocoScout couldn't open this page. Please try again in a moment."
}

/** Reports a shorter height than it draws, so what comes next overlaps its bottom. */
private fun Modifier.overlapBelow(overlap: Dp) = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints)
    layout(placeable.width, (placeable.height - overlap.roundToPx()).coerceAtLeast(0)) { placeable.place(0, 0) }
}
