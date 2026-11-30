package com.noteone.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.noteone.android.core.AppRepository
import com.noteone.android.core.ConflictDraft
import com.noteone.android.core.EntityRecord
import com.noteone.android.core.text
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Sessions and message history remain backed by the repository's observable records. */
@Composable
internal fun ChatPage(repository: AppRepository, action: UiAction, dualPane: Boolean) {
    val sessions by remember(repository) { repository.records("chatSession") }.collectAsState(initial = emptyList())
    val records by remember(repository) { repository.records("chatMessage") }.collectAsState(initial = emptyList())
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    var creating by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<EntityRecord?>(null) }
    val selected = sessions.firstOrNull { it.id == selectedId && !it.deleted }
    val visible = sessions.filter { !it.deleted }.sortedByDescending { it.payload.text("updatedAt").ifBlank { it.payload.text("createdAt") } }
    MasterDetail(dualPane, selected != null, { selectedId = null }, list = {
        Column(Modifier.fillMaxSize()) {
            PageHeader("聊天", "从自己的资料开始思考。") {
                IconButton(enabled = !creating, onClick = {
                    creating = true
                    action {
                        try { selectedId = repository.queueMutation("chatSession", null, JSONObject().put("title", "新对话"), "create") }
                        finally { creating = false }
                    }
                }) { if (creating) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) else Icon(Icons.Outlined.Add, "新建聊天") }
            }
            if (visible.isEmpty()) EmptyState("开始一段对话", "创建会话后，可以检索资料和继续讨论。", Icons.Outlined.ChatBubbleOutline)
            else LazyColumn(Modifier.fillMaxSize()) {
                items(visible, key = { it.id }) { record ->
                    RecordRow(record, record.id == selectedId, { selectedId = record.id }, record.payload.text("updatedAt").take(10))
                }
            }
        }
    }, detail = {
        if (selected == null) EmptyState("思考可以接着发生", "从左侧选择对话，或创建新的聊天。", Icons.Outlined.ChatBubbleOutline)
        else {
            val messages = records.filter { !it.deleted && it.payload.text("sessionId") == selected.id && it.payload.text("role") in listOf("user", "assistant") && !it.payload.optBoolean("isSummary") }
                .sortedBy { it.payload.text("createdAt") }
            ChatDetail(repository, selected, messages, action, !dualPane, { selectedId = null }, { deleting = selected })
        }
    })
    deleting?.let { record -> ConfirmDialog("删除这段聊天？", "会话与聊天记录将一起删除。", onDismiss = { deleting = null }, onConfirm = {
        repository.queueMutation("chatSession", record.id, JSONObject(), "delete")
        selectedId = null
    }, action = action) }
}

/** Sending uses the real assistant endpoint while failed messages retain the draft. */
@Composable
private fun ChatDetail(repository: AppRepository, session: EntityRecord, messages: List<EntityRecord>, action: UiAction,
    showBack: Boolean, onBack: () -> Unit, onDelete: () -> Unit) {
    var draft by rememberSaveable(session.id) { mutableStateOf("") }
    var sending by remember(session.id) { mutableStateOf(false) }
    val listState = rememberLazyListState()
    LaunchedEffect(session.id, messages.size) { if (messages.isNotEmpty()) listState.animateScrollToItem(messages.lastIndex) }
    Column(Modifier.fillMaxSize().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (showBack) IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "返回聊天列表") }
            Text(session.title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            IconButton(onClick = onDelete) { Icon(Icons.Outlined.DeleteOutline, "删除聊天") }
        }
        HorizontalDivider()
        if (messages.isEmpty()) Box(Modifier.weight(1f)) { EmptyState("你想聊些什么？", "助手会结合可用资料回答，并保留聊天记录。", Icons.Outlined.ChatBubbleOutline) }
        else LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = listState, contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            items(messages, key = { it.id }) { message ->
                val user = message.payload.text("role") == "user"
                Column(Modifier.fillMaxWidth(), horizontalAlignment = if (user) Alignment.End else Alignment.Start) {
                    Text(if (user) "我" else "壹识助手", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Surface(color = if (user) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
                        shape = MaterialTheme.shapes.medium, modifier = Modifier.widthIn(max = 660.dp).padding(top = 6.dp)) {
                        SelectionContainer { Text(message.content, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(16.dp)) }
                    }
                    if (message.pending) Text("等待同步", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        if (sending) Row(Modifier.padding(horizontal = 20.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            Text("助手正在回复", Modifier.padding(start = 8.dp), style = MaterialTheme.typography.bodySmall)
        }
        Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.Bottom) {
            OutlinedTextField(draft, { draft = it }, placeholder = { Text("输入消息") }, modifier = Modifier.weight(1f), minLines = 1, maxLines = 5, enabled = !sending)
            IconButton(enabled = !sending && draft.isNotBlank(), modifier = Modifier.padding(start = 8.dp, bottom = 4.dp), onClick = {
                val text = draft.trim()
                val sessionId = session.id
                sending = true
                action {
                    try { repository.sendChat(sessionId, text); draft = "" }
                    finally { sending = false }
                }
            }) { Icon(Icons.AutoMirrored.Outlined.Send, "发送消息", tint = if (sending || draft.isBlank()) MaterialTheme.colorScheme.outline else MaterialTheme.colorScheme.primary) }
        }
    }
}

/** Account settings report pending changes and keep conflict resolution explicit. */
@Composable
internal fun AccountPage(repository: AppRepository, action: UiAction) {
    val session by repository.session.collectAsState()
    val status by repository.syncStatus.collectAsState()
    val pending by remember(repository) { repository.pendingCount() }.collectAsState(initial = 0)
    val conflicts by remember(repository) { repository.conflicts() }.collectAsState(initial = emptyList())
    val settings by remember(repository) { repository.records("settings") }.collectAsState(initial = emptyList())
    var selectedConflict by remember { mutableStateOf<ConflictDraft?>(null) }
    var logoutConfirm by remember { mutableStateOf(false) }
    var syncing by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().widthIn(max = 900.dp).verticalScroll(rememberScrollState()).padding(bottom = 28.dp)) {
        PageHeader("我的", session?.username)
        Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Surface(color = MaterialTheme.colorScheme.surfaceVariant, shape = MaterialTheme.shapes.large) {
                Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.CloudSync, null, tint = MaterialTheme.colorScheme.primary)
                        Text("账户同步", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(start = 10.dp))
                    }
                    Text(status.message)
                    Text("待上传 $pending 项 - 冲突草稿 ${conflicts.size} 项", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    status.lastSuccessAt?.let { time -> Text("最近同步 ${SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(time))}", style = MaterialTheme.typography.bodySmall) }
                    Text(session?.server.orEmpty(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    OutlinedButton(enabled = !syncing && !status.running && !status.authExpired, onClick = {
                        syncing = true
                        action { try { repository.sync() } finally { syncing = false } }
                    }) { Text(if (syncing || status.running) "同步中" else "立即同步") }
                }
            }
            if (conflicts.isNotEmpty()) {
                Text("冲突草稿", style = MaterialTheme.typography.titleLarge)
                Text("同一条资料在多台设备修改后，你可以选择保留的版本。", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                conflicts.forEach { conflict ->
                    OutlinedCard(onClick = { selectedConflict = conflict }, modifier = Modifier.fillMaxWidth()) {
                        Column(Modifier.padding(16.dp)) {
                            Text(conflictTitle(conflict.localPayloadJson), style = MaterialTheme.typography.titleMedium)
                            Text(conflict.message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text("查看两个版本", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 8.dp))
                        }
                    }
                }
            }
            HorizontalDivider()
            ModelSettings(repository, settings.firstOrNull { it.id == session?.userId && !it.deleted }, action)
            HorizontalDivider()
            OutlinedButton(onClick = { logoutConfirm = true }, modifier = Modifier.fillMaxWidth()) { Icon(Icons.Outlined.Logout, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text("退出登录") }
        }
    }
    selectedConflict?.let { conflict -> ConflictDialog(repository, conflict, action, { selectedConflict = null }) }
    if (logoutConfirm) ConfirmDialog("退出当前账户？", "本机保存的资料与待同步内容会保留，重新登录后可以继续使用。", "退出登录", { logoutConfirm = false }, { repository.logout() }, action)
}

/** Model credentials are sent directly; a blank key preserves the stored credential. */
@Composable
private fun ModelSettings(repository: AppRepository, settings: EntityRecord?, action: UiAction) {
    var baseUrl by remember { mutableStateOf("https://api.openai.com/v1") }
    var model by remember { mutableStateOf("gpt-4o-mini") }
    var apiKey by remember { mutableStateOf("") }
    var dirty by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var saved by remember { mutableStateOf(false) }
    var clearing by remember { mutableStateOf(false) }
    val llm = settings?.payload?.optJSONObject("llm")
    val hasKey = llm?.optBoolean("hasApiKey") == true
    LaunchedEffect(settings?.id, settings?.version) {
        if (!dirty) {
            baseUrl = llm?.text("baseUrl").orEmpty().ifBlank { "https://api.openai.com/v1" }
            model = llm?.text("model").orEmpty().ifBlank { "gpt-4o-mini" }
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text("AI 模型", style = MaterialTheme.typography.titleLarge)
        Text("填写 OpenAI 兼容接口，聊天和日报会使用这组设置。", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
        OutlinedTextField(baseUrl, { baseUrl = it; dirty = true; saved = false }, label = { Text("接口地址") }, singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth())
        OutlinedTextField(model, { model = it; dirty = true; saved = false }, label = { Text("模型名称") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(apiKey, { apiKey = it; saved = false }, label = { Text("API Key") }, singleLine = true,
            placeholder = { Text(if (hasKey) "已保存密钥，留空可保留" else "输入密钥") }, visualTransformation = PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password), modifier = Modifier.fillMaxWidth())
        if (saved) Text("模型设置已保存。", color = MaterialTheme.colorScheme.primary)
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Button(enabled = !busy && baseUrl.isNotBlank() && model.isNotBlank(), onClick = {
                busy = true
                action {
                    try {
                        repository.updateModelSettings(baseUrl.trim(), model.trim(), apiKey.trim().takeIf { it.isNotEmpty() })
                        apiKey = ""; dirty = false; saved = true
                    } finally { busy = false }
                }
            }) { Text(if (busy) "保存中" else "保存模型设置") }
            if (hasKey) TextButton(enabled = !busy, onClick = { clearing = true }) { Text("清除密钥") }
        }
    }
    if (clearing) ConfirmDialog("清除保存的密钥？", "清除后，AI 功能需要重新配置密钥。", "清除密钥", { clearing = false }, {
        repository.updateModelSettings(baseUrl.trim(), model.trim(), "")
        apiKey = ""; saved = true
    }, action)
}

/** Conflict versions are readable before either resolution is applied. */
@Composable
private fun ConflictDialog(repository: AppRepository, conflict: ConflictDraft, action: UiAction, onDismiss: () -> Unit) {
    var busy by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text("选择保留的版本") }, text = {
        Column(Modifier.heightIn(max = 430.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text("本机草稿", style = MaterialTheme.typography.titleMedium)
            SelectionContainer { Text(readConflict(conflict.localPayloadJson)) }
            HorizontalDivider()
            Text("云端版本", style = MaterialTheme.typography.titleMedium)
            if (conflict.currentDeleted) Text("云端已删除此条资料。") else SelectionContainer { Text(readConflict(conflict.currentPayloadJson)) }
        }
    }, confirmButton = {
        TextButton(enabled = !busy, onClick = {
            busy = true
            action { try { repository.resolveConflict(conflict.id, true); onDismiss() } finally { busy = false } }
        }) { Text("保留本机草稿") }
    }, dismissButton = {
        TextButton(enabled = !busy, onClick = {
            busy = true
            action { try { repository.resolveConflict(conflict.id, false); onDismiss() } finally { busy = false } }
        }) { Text("使用云端版本") }
    })
}

/** Conflict titles use the same record fields shown throughout the app. */
private fun conflictTitle(json: String): String {
    val payload = JSONObject(json)
    return payload.text("title").ifBlank { payload.text("text").ifBlank { "冲突草稿" } }
}

/** Readable version text retains all fields relevant to editing a note or task. */
private fun readConflict(json: String): String {
    val payload = JSONObject(json)
    return listOf(payload.text("title"), payload.text("content"), payload.text("note"), payload.text("text"), payload.text("markdownContent"),
        payload.text("sourceUrl"), payload.text("dueDate"), payload.text("status")).filter { it.isNotBlank() }.joinToString("\n\n").ifBlank { payload.toString(2) }
}
