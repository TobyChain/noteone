package com.noteone.android.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.noteone.android.core.AppRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private val Paper = Color(0xFFFAF8F4)
private val Ink = Color(0xFF292D2A)
private val Sage = Color(0xFF516C5A)
private val Scheme = lightColorScheme(
    primary = Sage, onPrimary = Color.White, primaryContainer = Color(0xFFE2EBE0),
    secondary = Color(0xFF786C58), secondaryContainer = Color(0xFFF0EADD),
    background = Paper, onBackground = Ink, surface = Paper, onSurface = Ink,
    surfaceVariant = Color(0xFFF0EEE7), onSurfaceVariant = Color(0xFF696D63),
    outline = Color(0xFFABAFA4), outlineVariant = Color(0xFFE2E3D9),
    error = Color(0xFFA13D34),
)

/** Shared typography and colors keep phone and tablet screens visually consistent. */
@Composable
fun NoteOneTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = Scheme,
        typography = Typography(
            headlineLarge = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Serif, fontSize = 32.sp, fontWeight = FontWeight.Medium),
            headlineMedium = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Serif, fontSize = 27.sp, fontWeight = FontWeight.Medium),
            titleLarge = androidx.compose.ui.text.TextStyle(fontSize = 22.sp, fontWeight = FontWeight.Medium),
            titleMedium = androidx.compose.ui.text.TextStyle(fontSize = 17.sp, fontWeight = FontWeight.Medium),
            bodyLarge = androidx.compose.ui.text.TextStyle(fontSize = 16.sp, lineHeight = 26.sp),
            bodyMedium = androidx.compose.ui.text.TextStyle(fontSize = 14.sp, lineHeight = 22.sp),
            labelLarge = androidx.compose.ui.text.TextStyle(fontSize = 14.sp, fontWeight = FontWeight.Medium),
        ), content = content,
    )
}

private enum class Destination(val label: String, val icon: ImageVector) {
    NOTES("笔记", Icons.Outlined.Description), TODOS("待办", Icons.Outlined.Checklist),
    REPORTS("日报", Icons.Outlined.AutoStories), CHAT("聊天", Icons.Outlined.ChatBubbleOutline),
    ACCOUNT("我的", Icons.Outlined.PersonOutline),
}

typealias UiAction = (suspend () -> Unit) -> Unit

/** The account key recreates all page state when an account changes. */
@Composable
fun NoteOneApp(repository: AppRepository) {
    val session by repository.session.collectAsState()
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val action: UiAction = { operation ->
        scope.launch {
            try { operation() }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { snackbar.showSnackbar(error.message ?: "操作失败，请重试。") }
        }
    }
    NoteOneTheme {
        Scaffold(snackbarHost = { SnackbarHost(snackbar) }) { padding ->
            if (session == null) {
                LoginPage(repository, action, Modifier.padding(padding))
            } else {
                key(session!!.accountKey) {
                    AccountApp(repository, action, Modifier.padding(padding))
                }
            }
        }
    }
}

/** Authentication stays on screen until the repository publishes the session. */
@Composable
private fun LoginPage(repository: AppRepository, action: UiAction, modifier: Modifier) {
    var server by rememberSaveable { mutableStateOf("https://benyg7877.cc") }
    var username by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var register by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    Box(modifier.fillMaxSize().imePadding(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.widthIn(max = 460.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(28.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Text("壹识", style = MaterialTheme.typography.headlineLarge)
            Text("留住此刻，接续思考。", color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(if (register) "创建账户" else "登录账户", style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(top = 24.dp))
            OutlinedTextField(server, { server = it }, label = { Text("服务器地址") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth())
            OutlinedTextField(username, { username = it }, label = { Text("用户名") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            OutlinedTextField(password, { password = it }, label = { Text("密码") }, singleLine = true,
                visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                modifier = Modifier.fillMaxWidth())
            Button(onClick = {
                busy = true
                action {
                    try { repository.authenticate(server.trim(), username.trim(), password, register) }
                    finally { busy = false }
                }
            }, enabled = !busy && username.isNotBlank() && password.isNotBlank() && server.isNotBlank(), modifier = Modifier.fillMaxWidth().height(50.dp)) {
                if (busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                else Text(if (register) "创建并登录" else "登录")
            }
            TextButton(onClick = { register = !register }, enabled = !busy, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                Text(if (register) "已有账户，前往登录" else "创建新账户")
            }
            Text("登录后，资料保存在本机并与账户同步。", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** Navigation expands into a rail from 600 dp and detail panes from 840 dp. */
@Composable
private fun AccountApp(repository: AppRepository, action: UiAction, modifier: Modifier) {
    var destination by rememberSaveable { mutableStateOf(Destination.NOTES) }
    val status by repository.syncStatus.collectAsState()
    BoxWithConstraints(modifier.fillMaxSize()) {
        val rail = maxWidth >= 600.dp
        val dualPane = maxWidth >= 840.dp || (maxWidth > maxHeight && maxWidth >= 600.dp)
        Column(Modifier.fillMaxSize()) {
            if (status.authExpired) {
                Surface(color = MaterialTheme.colorScheme.errorContainer) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("登录已过期，请重新登录。", modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                        TextButton(onClick = { action { repository.logout() } }) { Text("重新登录") }
                    }
                }
            }
            Row(Modifier.weight(1f)) {
                if (rail) {
                    NavigationRail(modifier = Modifier.verticalScroll(rememberScrollState()), containerColor = MaterialTheme.colorScheme.background, header = {
                        Text("壹识", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(vertical = 20.dp))
                    }) {
                        Destination.entries.forEach { page ->
                            NavigationRailItem(selected = page == destination, onClick = { destination = page },
                                icon = { Icon(page.icon, page.label) }, label = { Text(page.label) }, modifier = Modifier.padding(vertical = 6.dp))
                        }
                    }
                    VerticalDivider()
                }
                Box(Modifier.weight(1f).fillMaxHeight()) {
                    when (destination) {
                        Destination.NOTES -> NotesPage(repository, action, dualPane)
                        Destination.TODOS -> TodosPage(repository, action)
                        Destination.REPORTS -> ReportsPage(repository, action, dualPane)
                        Destination.CHAT -> ChatPage(repository, action, dualPane)
                        Destination.ACCOUNT -> AccountPage(repository, action)
                    }
                }
            }
            if (!rail) {
                NavigationBar(containerColor = MaterialTheme.colorScheme.background) {
                    Destination.entries.forEach { page ->
                        NavigationBarItem(selected = destination == page, onClick = { destination = page },
                            icon = { Icon(page.icon, page.label) }, label = { Text(page.label) })
                    }
                }
            }
        }
    }
}

/** Standard page header keeps actions reachable on compact screens. */
@Composable
internal fun PageHeader(title: String, subtitle: String? = null, action: @Composable RowScope.() -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 18.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.headlineMedium)
            if (!subtitle.isNullOrBlank()) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        action()
    }
}

/** A single master-detail component preserves phone back behavior and tablet context. */
@Composable
internal fun MasterDetail(dualPane: Boolean, selected: Boolean, onBack: () -> Unit,
    list: @Composable () -> Unit, detail: @Composable () -> Unit) {
    BackHandler(enabled = selected && !dualPane, onBack = onBack)
    if (dualPane) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val listWidth = if (maxWidth < 740.dp) 250.dp else 300.dp
            Row(Modifier.fillMaxSize()) {
                Box(Modifier.width(listWidth).fillMaxHeight()) { list() }
                VerticalDivider()
                Box(Modifier.weight(1f).fillMaxHeight()) { detail() }
            }
        }
    } else if (selected) detail() else list()
}

/** Empty states describe the next available action without placeholder data. */
@Composable
internal fun EmptyState(title: String, description: String, icon: ImageVector = Icons.Outlined.Description) {
    Column(Modifier.fillMaxSize().padding(32.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.primary)
        Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.padding(top = 18.dp))
        Text(description, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))
    }
}

/** Destructive actions require an explicit final tap and retain the dialog on failure. */
@Composable
internal fun ConfirmDialog(title: String, message: String, confirmLabel: String = "删除", onDismiss: () -> Unit, onConfirm: suspend () -> Unit, action: UiAction) {
    var busy by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text(title) }, text = { Text(message) },
        confirmButton = {
            TextButton(enabled = !busy, onClick = {
                busy = true
                action { try { onConfirm(); onDismiss() } finally { busy = false } }
            }) { Text(if (busy) "处理中" else confirmLabel, color = MaterialTheme.colorScheme.error) }
        }, dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("取消") } })
}
