package app.scoretrackrr.mobile

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource as tr
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.core.view.WindowCompat
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalResources
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver

class MainActivity : ComponentActivity() {
    private val engine by viewModels<Engine>()
    private var resumePending by mutableStateOf(false)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == RESUME_GAME) resumePending = true
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        resumePending = savedInstanceState?.getBoolean("resumePending") ?: (intent.action == RESUME_GAME)
        enableEdgeToEdge()
        setContent {
            val configuration = LocalConfiguration.current.withLanguage(engine.locale)
            val local = remember(configuration) { createConfigurationContext(configuration) }
            val dark = when (engine.theme) {
                "dark" -> true
                "light" -> false
                else -> isSystemInDarkTheme()
            }
            val gameTheme = if (engine.current != null) engine.gameTheme else "standard"
            val colors = remember(dark, engine.accent, gameTheme) { scoreColors(dark, engine.accent, gameTheme) }
            SideEffect {
                val bars = WindowCompat.getInsetsController(window, window.decorView)
                bars.isAppearanceLightStatusBars = !colors.night
                bars.isAppearanceLightNavigationBars = !colors.night
            }
            CompositionLocalProvider(
                LocalConfiguration provides configuration,
                LocalLeftHanded provides engine.leftHanded,
                LocalResources provides local.resources,
            ) {
                MaterialTheme(colorScheme = colors) {
                    if (engine.failed || !engine.view.has("games")) {
                        Startup(engine)
                    } else {
                        DisposableEffect(engine) {
                            val drive = engine.drive
                            val observer = LifecycleEventObserver { _, event ->
                                if (event == Lifecycle.Event.ON_RESUME) drive.foreground = true
                                if (event == Lifecycle.Event.ON_PAUSE) drive.foreground = false
                            }
                            lifecycle.addObserver(observer)
                            onDispose {
                                lifecycle.removeObserver(observer)
                                drive.foreground = false
                            }
                        }
                        BoardLifecycle(engine.board)
                        GameFeedback(engine)
                        ExternalScores(this@MainActivity, lifecycle, engine)
                        App(engine, resumePending) { resumePending = false }
                    }
                }
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("resumePending", resumePending)
        super.onSaveInstanceState(outState)
    }
}

@Composable
private fun Startup(store: Engine) {
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Box(Modifier.safeDrawingPadding().padding(24.dp), contentAlignment = Alignment.Center) {
            Column(Modifier.widthIn(max = 420.dp).verticalScroll(rememberScrollState()),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Brand()
                if (store.failed) {
                    Text(tr(R.string.load_failed))
                    Primary(tr(R.string.retry), LineIcons.Replay, !store.busy) { store.start() }
                } else {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                    Text(tr(R.string.loading_library))
                }
            }
        }
    }
}

private enum class Tab(val title: Int, val icon: ImageVector) {
    Games(R.string.games, LineIcons.Dice),
    Players(R.string.players, LineIcons.Teams),
    Matches(R.string.matches, LineIcons.Matches),
    Stats(R.string.stats, LineIcons.Stats),
    Settings(R.string.settings, LineIcons.Settings)
}

@Composable
private fun App(store: Engine, resumePending: Boolean, resumeHandled: () -> Unit) {
    val wide = wideScreen()
    val layout = navigationLayout()
    val browser = rememberSaveableStateHolder()
    // Keep manual Stats filters across tab switches, but reset them when the device owner changes.
    val statsBrowser = key(store.primaryPlayerId) { rememberSaveableStateHolder() }
    var tab by rememberSaveable { mutableStateOf(if (store.current == null) Tab.Games else Tab.Matches) }
    var setup by rememberSaveable { mutableStateOf<String?>(null) }
    var club by rememberSaveable { mutableStateOf("") }
    var events by rememberSaveable { mutableStateOf(false) }
    var eventId by rememberSaveable { mutableStateOf("") }
    val view = store.view
    val current = store.current
    val match = current.takeIf { tab == Tab.Matches }
    val game = view.list("games").find { it.id == setup }
    val history = remember(view) { GameHistory(view.list("matches")) }
    val active = view.activeMatch()
    DriveHost(store.drive)
    if (setup != null || events || club.isNotEmpty()) BlockDriveEdits(store.drive)
    val host = remember { SnackbarHostState() }
    val notice = if (store.message != 0) tr(store.message) else store.error
    LaunchedEffect(notice) {
        if (notice.isNotBlank()) {
            host.showSnackbar(notice)
            store.message = 0
            store.error = ""
        }
    }
    fun navigate(next: Tab, fullHistory: Boolean = false) {
        if (store.busy) return
        tab = next
        club = ""
        events = false
        setup = null
        if (fullHistory) browser.removeState(Tab.Matches.name)
        if (!fullHistory && next == Tab.Matches && active != null) store.run("match", "id" to active.id)
        else if (current != null) store.run("view")
    }
    fun openMatch(row: JSONObject) {
        store.run(if (row.optString("status") in listOf("paused","draft")) "resume" else "match",
            "id" to row.id) { tab = Tab.Matches; setup = null; events = false; club = "" }
    }

    LaunchedEffect(resumePending, store.busy) {
        if (resumePending && !store.busy) {
            // Resolve the live library here. An old notification must not resume a paused game.
            if (active == null) navigate(Tab.Games)
            else if (match?.id != active.id || setup != null || events || club.isNotEmpty()) navigate(Tab.Matches)
            resumeHandled()
        }
    }

    BackHandler(enabled = tab != Tab.Games || setup != null) {
        if (store.busy) return@BackHandler
        when {
            setup != null -> setup = null
            match != null && match.optString("status") != "in_progress" -> store.run("view")
            else -> navigate(Tab.Games)
        }
    }
    Scaffold(
        snackbarHost = { SnackbarHost(host) },
        topBar = {
            if (layout == NavigationLayout.Top) Surface {
                Box(Modifier.fillMaxWidth().statusBarsPadding(), contentAlignment = Alignment.Center) {
                    Row(Modifier.widthIn(max = 1280.dp).fillMaxWidth().padding(horizontal = 24.dp)
                        .heightIn(min = 76.dp), verticalAlignment = Alignment.CenterVertically) {
                        Brand()
                        Spacer(Modifier.weight(1f))
                        Surface(color = MaterialTheme.colorScheme.background, shape = cardShape,
                            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)) {
                            Row(Modifier.padding(4.dp).horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                for (item in Tab.entries) NavigationItem(item, item == tab,
                                    active != null && item == Tab.Matches, layout) { navigate(item) }
                            }
                        }
                    }
                }
            }
        },
        bottomBar = {
            if (layout == NavigationLayout.Bottom) Surface(color = MaterialTheme.colorScheme.surface, shadowElevation = 5.dp) {
                Box(Modifier.fillMaxWidth().navigationBarsPadding().padding(vertical = 6.dp),
                    contentAlignment = Alignment.Center) {
                    Row(Modifier.widthIn(max = 780.dp).fillMaxWidth()) {
                        for (item in Tab.entries) NavigationItem(item, item == tab,
                            active != null && item == Tab.Matches, layout, Modifier.weight(1f)) { navigate(item) }
                    }
                }
            }
        }
    ) { insets ->
        Box(Modifier.fillMaxSize().padding(insets).consumeWindowInsets(insets).imePadding(), contentAlignment = Alignment.TopCenter) {
            Column(Modifier.widthIn(max = 1280.dp).fillMaxSize()
                .padding(horizontal = if (wide) 24.dp else 14.dp).padding(top = 12.dp)) {
                val rail = layout.railWidth > 0.dp
                if (rail && match == null && !(events && layout == NavigationLayout.Icons)) {
                    Brand(compact = layout == NavigationLayout.Icons)
                    Spacer(Modifier.height(if (layout == NavigationLayout.Icons) 8.dp else 16.dp))
                }
                Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(layout.gap)) {
                    if (rail) CardFrame(Modifier.width(layout.railWidth)) {
                        Column(Modifier.padding(4.dp).verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(if (layout == NavigationLayout.Icons) 0.dp else 4.dp)) {
                            for (item in Tab.entries) NavigationItem(item, item == tab,
                                active != null && item == Tab.Matches, layout, Modifier.fillMaxWidth()) { navigate(item) }
                        }
                    }
                    Column(Modifier.weight(1f)) {
                        when {
                            club == "tables" -> TablesScreen(store, { club = "" }, ::openMatch) {
                                club = ""
                                tab = Tab.Matches
                            }
                            events -> CompetitionScreen(store, eventId, { events = false }, ::openMatch) {
                                events = false
                                tab = Tab.Matches
                            }
                            game != null -> key(game.id) {
                                SetupScreen(store, game, { setup = null }, { setup = null; tab = Tab.Matches })
                            }
                            match != null -> key(match.id) {
                                MatchScreen(store, match, { club = "tables" }) { eventId = it; events = true }
                            }
                            else -> key(tab) {
                                when (tab) {
                                    Tab.Games -> browser.SaveableStateProvider(tab.name) {
                                        GamesScreen(store, history, { club = "tables" }, { navigate(Tab.Matches, fullHistory = true) },
                                            ::openMatch, { eventId = ""; events = true }, { setup = null; tab = Tab.Matches }) { setup = it }
                                    }
                                    Tab.Players -> RosterScreen(store)
                                    Tab.Matches -> browser.SaveableStateProvider(tab.name) {
                                        MatchesScreen(store, { club = "tables" }, { navigate(Tab.Games) }, ::openMatch, { eventId = ""; events = true })
                                    }
                                    Tab.Stats -> statsBrowser.SaveableStateProvider(tab.name) { StatsScreen(view, store) }
                                    Tab.Settings -> SettingsScreen(store)
                                }
                            }
                        }
                    }
                }
            }
            if (store.busy) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp))
        }
    }
}

@Composable
private fun NavigationItem(tab: Tab, selected: Boolean, active: Boolean, layout: NavigationLayout,
                           modifier: Modifier = Modifier, onClick: () -> Unit) {
    val c = MaterialTheme.colorScheme
    val bottom = layout == NavigationLayout.Bottom
    val top = layout == NavigationLayout.Top
    val icons = layout == NavigationLayout.Icons
    val color = when {
        !selected -> c.onSurfaceVariant
        bottom -> c.primary
        else -> c.onPrimary
    }
    val item = modifier.clip(controlShape).then(if (!bottom && selected)
        Modifier.background(c.primary) else Modifier)
        .selectable(selected, onClick = onClick, role = Role.Tab)
    val symbol = @Composable {
        Box(Modifier.width(if (bottom) 52.dp else 36.dp).height(32.dp)
            .background(if (bottom && selected) c.primaryContainer else Color.Transparent, CircleShape),
            contentAlignment = Alignment.Center) {
            Icon(tab.icon, if (icons) tr(tab.title) else null, Modifier.size(23.dp), tint = color)
            if (active) Box(Modifier.align(Alignment.TopEnd).padding(end = if (bottom) 4.dp else 0.dp)
                .size(12.dp).clip(CircleShape).background(c.tertiary)
                .border(1.dp, c.surface, CircleShape), contentAlignment = Alignment.Center) {
                Icon(LineIcons.Play, tr(R.string.active_match), Modifier.size(9.dp), tint = c.surface)
            }
        }
    }
    val label = @Composable {
        val size = if (top) 14.sp else 12.sp
        Text(tr(tab.title), color = color, autoSize = TextAutoSize.StepBased(minFontSize = 8.sp, maxFontSize = size),
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    if (top) {
        Row(item.heightIn(min = 48.dp).padding(horizontal = 13.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            symbol()
            label()
        }
    } else {
        Column(item.padding(vertical = if (bottom) 0.dp else if (icons) 8.dp else 5.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            symbol()
            if (!icons) label()
        }
    }
}
