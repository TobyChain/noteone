@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package com.noteone.android.ui

import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.noteone.android.core.AppRepository
import com.noteone.android.core.EntityRecord
import com.noteone.android.core.text
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** Note search and trash share the account's local records, including queued edits. */
@Composable
internal fun NotesPage(repository: AppRepository, action: UiAction, dualPane: Boolean) {
    val notes by remember(repository) { repository.records("note") }.collectAsState(initial = emptyList())
    val tags by remember(repository) { repository.records("tag") }.collectAsState(initial = emptyList())
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    var search by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf("all") }
    var editor by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<EntityRecord?>(null) }
    var imageAccountKey by remember { mutableStateOf<String?>(null) }
    var importingImage by remember { mutableStateOf(false) }
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        val accountKey = imageAccountKey
        imageAccountKey = null
        if (uri != null && accountKey != null) {
            importingImage = true
            action {
                try {
                    val id = repository.stageImage(uri, "图片笔记", "", accountKey)
                    if (repository.session.value?.accountKey == accountKey) selectedId = id
                } finally { importingImage = false }
            }
        }
    }
    val selected = notes.firstOrNull { it.id == selectedId && !it.deleted }
    val filtered = notes.filter { record ->
        !record.deleted && when (filter) {
            "trashed" -> record.payload.text("status") == "trashed"
            "archived" -> record.payload.text("status") == "archived"
            else -> record.payload.text("status") != "trashed"
        } && (search.isBlank() || (record.title + record.content + noteTags(record).joinToString { it.second }).contains(search, ignoreCase = true))
    }.sortedByDescending { it.payload.text("updatedAt").ifBlank { it.payload.text("createdAt") } }
    MasterDetail(dualPane, selected != null, { selectedId = null }, list = {
        Column(Modifier.fillMaxSize()) {
            PageHeader("笔记", if (filter == "trashed") "回收站 ${filtered.size} 篇" else "${filtered.size} 篇资料") {
                IconButton(enabled = !importingImage, onClick = {
                    imageAccountKey = repository.session.value?.accountKey
                    imagePicker.launch("image/*")
                }) { if (importingImage) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) else Icon(Icons.Outlined.AddPhotoAlternate, "添加图片") }
                IconButton(onClick = { editing = null; editor = true }) { Icon(Icons.Outlined.Add, "新建笔记") }
            }
            OutlinedTextField(search, { search = it }, placeholder = { Text("搜索标题、正文、标签") }, leadingIcon = { Icon(Icons.Outlined.Search, null) },
                singleLine = true, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp))
            FlowRow(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("all" to "全部", "archived" to "归档", "trashed" to "回收站").forEach { (value, label) ->
                    FilterChip(selected = filter == value, onClick = { filter = value; selectedId = null }, label = { Text(label) })
                }
            }
            if (filtered.isEmpty()) EmptyState(if (filter == "trashed") "回收站为空" else "记录第一篇笔记", "文字、链接和图片都可以保存。")
            else LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 20.dp)) {
                items(filtered, key = { it.id }) { record -> RecordRow(record, record.id == selectedId, { selectedId = record.id }) }
            }
        }
    }, detail = {
        if (selected == null) EmptyState("留一份自己的资料", "从左侧选择笔记，继续阅读和整理。")
        else NoteDetail(repository, selected, action, !dualPane, { selectedId = null }, { editing = selected; editor = true })
    })
    if (editor) NoteEditor(repository, editing, tags.filter { !it.deleted }, action, onDismiss = { editor = false }, onSaved = { id -> selectedId = id; editor = false; filter = "all" })
}

/** List rows show real summaries, processing status, and pending upload state. */
@Composable
internal fun RecordRow(record: EntityRecord, selected: Boolean, onClick: () -> Unit, label: String? = null, title: String = record.title) {
    Column(Modifier.fillMaxWidth().background(if (selected) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.5f) else MaterialTheme.colorScheme.background)
        .clickable(onClick = onClick).padding(horizontal = 20.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (record.pending) Icon(Icons.Outlined.CloudUpload, "待同步", Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
        }
        val preview = record.payload.text("aiSummary").ifBlank { record.payload.text("summary").ifBlank { plainText(record.content) } }
        if (preview.isNotBlank()) Text(preview, maxLines = 2, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
        Text(label ?: listOf(record.payload.text("createdAt").take(10), statusLabel(record.payload.text("status"))).filter { it.isNotBlank() }.joinToString(" - "),
            style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        val tags = noteTags(record)
        if (tags.isNotEmpty()) Text(tags.joinToString(" ") { "#${it.second}" }, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
    }
    HorizontalDivider(Modifier.padding(horizontal = 20.dp))
}

/** The detail screen exposes reversible trash separately from permanent deletion. */
@Composable
private fun NoteDetail(repository: AppRepository, record: EntityRecord, action: UiAction, showBack: Boolean, onBack: () -> Unit, onEdit: () -> Unit) {
    var confirm by remember(record.id) { mutableStateOf<String?>(null) }
    val trashed = record.payload.text("status") == "trashed"
    val uriHandler = LocalUriHandler.current
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (showBack) IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "返回笔记列表") }
            Text(if (trashed) "回收站" else "笔记详情", Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            if (trashed) {
                TextButton(onClick = { action { repository.queueMutation("note", record.id, JSONObject(), "restore"); onBack() } }) { Text("恢复") }
                IconButton(onClick = { confirm = "permanent" }) { Icon(Icons.Outlined.DeleteForever, "永久删除") }
            } else {
                IconButton(onClick = onEdit) { Icon(Icons.Outlined.Edit, "编辑笔记") }
                IconButton(onClick = { confirm = "trash" }) { Icon(Icons.Outlined.DeleteOutline, "移入回收站") }
            }
        }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(record.title, style = MaterialTheme.typography.headlineMedium)
            Text(listOf(statusLabel(record.payload.text("status")), if (record.pending) "等待同步" else "已保存", record.payload.text("createdAt").take(10)).filter { it.isNotBlank() }.joinToString(" - "),
                color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                noteTags(record).forEach { (_, name) -> SuggestionChip(onClick = onEdit, label = { Text("#$name") }, enabled = !trashed) }
            }
            val source = record.payload.text("sourceUrl")
            val imageNote = record.payload.text("contentType") == "image"
            if (imageNote && source.isNotBlank()) ResourceImage(repository, source)
            val images = Regex("!\\[[^]]*]\\(([^)]+)\\)").findAll(record.content).map { it.groupValues[1] }.toList()
            images.filter { it != source }.forEach { ResourceImage(repository, it) }
            if (record.content.isNotBlank() && (!imageNote || record.content != source)) SelectionContainer { Text(record.content, style = MaterialTheme.typography.bodyLarge) }
            if (!imageNote && (source.startsWith("http://") || source.startsWith("https://"))) {
                OutlinedButton(onClick = { action { uriHandler.openUri(source) } }) { Icon(Icons.Outlined.OpenInNew, null, Modifier.size(16.dp)); Spacer(Modifier.width(8.dp)); Text("打开原文") }
                Text(source, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            val summary = record.payload.text("aiSummary")
            if (summary.isNotBlank()) {
                HorizontalDivider()
                Text("摘要", style = MaterialTheme.typography.titleMedium)
                SelectionContainer { Text(summary, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
            Spacer(Modifier.height(24.dp))
        }
    }
    if (confirm != null) {
        val permanent = confirm == "permanent"
        ConfirmDialog(if (permanent) "永久删除这篇笔记？" else "移入回收站？",
            if (permanent) "笔记和关联图片将永久删除，删除后无法恢复。" else "笔记会保留在回收站中，你可以随时恢复。",
            if (permanent) "永久删除" else "移入回收站", { confirm = null }, {
                if (permanent) repository.queueMutation("note", record.id, JSONObject(), "delete")
                else repository.queueMutation("note", record.id, JSONObject().put("status", "trashed").put("deletedAt", isoNow()))
                onBack()
            }, action)
    }
}

/** Editors submit the current tag IDs and retain unsaved text when submission fails. */
@Composable
private fun NoteEditor(repository: AppRepository, record: EntityRecord?, tags: List<EntityRecord>, action: UiAction, onDismiss: () -> Unit, onSaved: (String) -> Unit) {
    var title by remember(record?.id) { mutableStateOf(record?.payload?.text("title") ?: "") }
    var content by remember(record?.id) { mutableStateOf(record?.content ?: "") }
    var source by remember(record?.id) { mutableStateOf(record?.payload?.text("sourceUrl") ?: "") }
    var status by remember(record?.id) { mutableStateOf(record?.payload?.text("status")?.takeIf { it in listOf("active", "archived", "pending_ai") } ?: "active") }
    var tagIds by remember(record?.id) { mutableStateOf(record?.let { noteTags(it).map { tag -> tag.first }.toSet() } ?: emptySet()) }
    var busy by remember { mutableStateOf(false) }
    val imageNote = record?.payload?.text("contentType") == "image"
    EditorSurface(if (record == null) "新建笔记" else "编辑笔记", busy, onDismiss, enabled = content.isNotBlank() || imageNote, onSave = {
        busy = true
        action {
            try {
                val payload = JSONObject().put("title", title.trim()).put("sourceUrl", source.trim()).put("status", status).put("tagIds", JSONArray(tagIds.toList()))
                if (content.isNotBlank() || !imageNote) payload.put("content", content)
                if (record == null) payload.put("contentType", if (source.isNotBlank()) "link" else "text").put("sourceApp", "android")
                onSaved(repository.queueMutation("note", record?.id, payload, if (record == null) "create" else "update"))
            } finally { busy = false }
        }
    }) {
        OutlinedTextField(title, { title = it }, label = { Text("标题") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(content, { content = it }, label = { Text("正文") }, minLines = 7, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(source, { source = it }, label = { Text("来源链接") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        Text("状态", style = MaterialTheme.typography.titleMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("active" to "已整理", "pending_ai" to "等待整理", "archived" to "已归档").forEach { (value, label) ->
                FilterChip(selected = status == value, onClick = { status = value }, label = { Text(label) })
            }
        }
        Text("标签", style = MaterialTheme.typography.titleMedium)
        if (tags.isEmpty()) Text("同步后可选择已有标签。", color = MaterialTheme.colorScheme.onSurfaceVariant)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            tags.sortedBy { it.payload.text("name") }.forEach { tag ->
                FilterChip(selected = tag.id in tagIds, onClick = { tagIds = if (tag.id in tagIds) tagIds - tag.id else tagIds + tag.id }, label = { Text(tag.payload.text("name")) })
            }
        }
    }
}

/** A compact dialog gives editors a scrollable body and fixed save controls. */
@Composable
internal fun EditorSurface(title: String, busy: Boolean, onDismiss: () -> Unit, enabled: Boolean, onSave: () -> Unit, body: @Composable ColumnScope.() -> Unit) {
    Dialog(onDismissRequest = { if (!busy) onDismiss() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.widthIn(max = 720.dp).fillMaxWidth(0.96f).fillMaxHeight(0.92f).imePadding(), shape = MaterialTheme.shapes.large) {
            Column {
                Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    TextButton(enabled = !busy, onClick = onDismiss) { Text("取消") }
                    Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                    Button(enabled = enabled && !busy, onClick = onSave) { Text(if (busy) "保存中" else "保存") }
                }
                HorizontalDivider()
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp), content = body)
            }
        }
    }
}

/** Decoding stays off the UI thread and samples large photographs before allocation. */
@Composable
internal fun ResourceImage(repository: AppRepository, source: String) {
    var bitmap by remember(source) { mutableStateOf<ImageBitmap?>(null) }
    var error by remember(source) { mutableStateOf<String?>(null) }
    LaunchedEffect(repository, source) {
        try {
            bitmap = withContext(Dispatchers.IO) {
                val file = repository.resourceFile(source)
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(file.absolutePath, bounds)
                val options = BitmapFactory.Options().apply { inSampleSize = 1 }
                while (bounds.outWidth / options.inSampleSize > 1800 || bounds.outHeight / options.inSampleSize > 1800) options.inSampleSize *= 2
                val decoded = BitmapFactory.decodeFile(file.absolutePath, options) ?: error("图片文件无法读取。")
                decoded.asImageBitmap()
            }
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) { error = failure.message ?: "图片下载失败。" }
    }
    when {
        bitmap != null -> Image(bitmap!!, "笔记图片", Modifier.fillMaxWidth().heightIn(max = 440.dp), contentScale = ContentScale.Fit)
        error != null -> Text(error!!, color = MaterialTheme.colorScheme.error)
        else -> Row(Modifier.padding(20.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp); Text("加载图片", Modifier.padding(start = 12.dp)) }
    }
}

/** To-do completion uses the server's open and done status values. */
@Composable
internal fun TodosPage(repository: AppRepository, action: UiAction) {
    val todos by remember(repository) { repository.records("todo") }.collectAsState(initial = emptyList())
    var filter by rememberSaveable { mutableStateOf("open") }
    var editor by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<EntityRecord?>(null) }
    var deleting by remember { mutableStateOf<EntityRecord?>(null) }
    val visible = todos.filter { !it.deleted && (filter == "all" || it.payload.text("status") == filter) }.sortedWith(compareBy<EntityRecord> {
        it.payload.text("dueDate").ifBlank { "9999" }
    }.thenByDescending { it.payload.text("createdAt") })
    Column(Modifier.fillMaxSize().widthIn(max = 1000.dp)) {
        PageHeader("待办", "把想法落到今天。") { IconButton(onClick = { editing = null; editor = true }) { Icon(Icons.Outlined.Add, "新建待办") } }
        FlowRow(Modifier.padding(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("open" to "待完成", "done" to "已完成", "all" to "全部").forEach { (value, label) ->
                FilterChip(selected = filter == value, onClick = { filter = value }, label = { Text(label) })
            }
        }
        if (visible.isEmpty()) EmptyState("当前清单为空", "点击右上角，记下下一件事。", Icons.Outlined.Checklist)
        else LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(12.dp)) {
            items(visible, key = { it.id }) { record ->
                Row(Modifier.fillMaxWidth().clickable { editing = record; editor = true }.padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = record.payload.text("status") == "done", onCheckedChange = { completed ->
                        action { repository.queueMutation("todo", record.id, JSONObject().put("status", if (completed) "done" else "open")) }
                    })
                    Column(Modifier.weight(1f)) {
                        Text(record.title, style = MaterialTheme.typography.titleMedium)
                        val note = record.payload.text("note")
                        if (note.isNotBlank()) Text(note, maxLines = 2, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        val due = listOf(record.payload.text("dueDate"), record.payload.text("dueTime")).filter { it.isNotBlank() }.joinToString(" ")
                        if (due.isNotBlank()) Text("截止 $due", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
                        if (record.payload.text("status") == "cancelled") Text("已取消", style = MaterialTheme.typography.bodySmall)
                    }
                    if (record.pending) Icon(Icons.Outlined.CloudUpload, "待同步", Modifier.size(16.dp))
                    IconButton(onClick = { deleting = record }) { Icon(Icons.Outlined.DeleteOutline, "删除待办") }
                }
                HorizontalDivider()
            }
        }
    }
    if (editor) TodoEditor(repository, editing, action, { editor = false })
    deleting?.let { record -> ConfirmDialog("删除这项待办？", record.title, onDismiss = { deleting = null }, onConfirm = { repository.queueMutation("todo", record.id, JSONObject(), "delete") }, action = action) }
}

/** A to-do starts on today's date and always submits an actual calendar day. */
@Composable
private fun TodoEditor(repository: AppRepository, record: EntityRecord?, action: UiAction, onDismiss: () -> Unit) {
    var title by remember { mutableStateOf(record?.payload?.text("title") ?: "") }
    var note by remember { mutableStateOf(record?.payload?.text("note") ?: "") }
    var due by remember { mutableStateOf(record?.payload?.text("dueDate") ?: SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())) }
    var completed by remember { mutableStateOf(record?.payload?.text("status") == "done") }
    var busy by remember { mutableStateOf(false) }
    val validDate = isCalendarDate(due)
    EditorSurface(if (record == null) "新建待办" else "编辑待办", busy, onDismiss, title.isNotBlank() && validDate, {
        busy = true
        action {
            try {
                val payload = JSONObject().put("title", title.trim()).put("note", note).put("dueDate", due)
                    .put("status", if (completed) "done" else "open")
                if (record == null) payload.put("source", "manual").put("allDay", true).put("dueTime", JSONObject.NULL).put("endDate", JSONObject.NULL).put("endTime", JSONObject.NULL)
                repository.queueMutation("todo", record?.id, payload, if (record == null) "create" else "update")
                onDismiss()
            } finally { busy = false }
        }
    }) {
        OutlinedTextField(title, { title = it }, label = { Text("待办标题") }, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(note, { note = it }, label = { Text("补充说明") }, minLines = 3, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(due, { due = it }, label = { Text("截止日期") }, placeholder = { Text("YYYY-MM-DD") }, singleLine = true,
            isError = !validDate, supportingText = { Text(if (validDate) "日期为必填项。" else "请输入有效日期，例如 2026-12-01。") }, modifier = Modifier.fillMaxWidth())
        Row(verticalAlignment = Alignment.CenterVertically) { Checkbox(completed, { completed = it }); Text("已完成") }
    }
}

/** Note tags preserve IDs while presenting their human-readable names. */
internal fun noteTags(record: EntityRecord): List<Pair<String, String>> {
    val tags = record.payload.optJSONArray("tags") ?: return emptyList()
    return (0 until tags.length()).mapNotNull { index ->
        val tag = tags.optJSONObject(index) ?: return@mapNotNull null
        val id = tag.text("tagId").ifBlank { tag.text("id") }
        if (id.isBlank()) null else id to tag.text("name").ifBlank { id }
    }
}

/** Status labels cover the persisted note and report values. */
internal fun statusLabel(status: String): String = when (status) {
    "pending_ai" -> "等待整理"; "active" -> "已整理"; "archived" -> "已归档"; "trashed" -> "回收站"
    "generating" -> "生成中"; "completed" -> "已生成"; "failed" -> "生成失败"; else -> ""
}

/** Plain previews avoid displaying document markup in the master list. */
internal fun plainText(content: String): String = if (content.contains("<")) android.text.Html.fromHtml(content, android.text.Html.FROM_HTML_MODE_COMPACT).toString().trim() else content

/** Timestamp formatting matches the sync protocol's ISO-8601 date strings. */
internal fun isoNow(): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date())

/** Calendar validation rejects overflow dates rather than normalizing them. */
internal fun isCalendarDate(value: String): Boolean {
    if (!Regex("\\d{4}-\\d{2}-\\d{2}").matches(value)) return false
    return try { SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { isLenient = false }.parse(value) != null } catch (_: java.text.ParseException) { false }
}
