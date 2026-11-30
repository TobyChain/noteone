@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package com.noteone.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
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

internal data class ReportSelection(val text: String, val segments: JSONArray)

/** Personal reports, NewLore issues, and weekly summaries share one reader workspace. */
@Composable
internal fun ReportsPage(repository: AppRepository, action: UiAction, dualPane: Boolean) {
    val daily by remember(repository) { repository.records("dailyReport") }.collectAsState(initial = emptyList())
    val newlore by remember(repository) { repository.records("newloreReport") }.collectAsState(initial = emptyList())
    val weekly by remember(repository) { repository.records("weeklySummary") }.collectAsState(initial = emptyList())
    var kind by rememberSaveable { mutableStateOf("dailyReport") }
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    var generate by remember { mutableStateOf(false) }
    val records = when (kind) { "newloreReport" -> newlore; "weeklySummary" -> weekly; else -> daily }
    val visible = records.filter { !it.deleted }.sortedByDescending { it.payload.text("date").ifBlank { it.payload.text("createdAt") } }
    val selected = visible.firstOrNull { it.id == selectedId }
    MasterDetail(dualPane, selected != null, { selectedId = null }, list = {
        Column(Modifier.fillMaxSize()) {
            PageHeader("日报", "重读资料，发现新的联系。") {
                IconButton(onClick = { generate = true }) { Icon(Icons.Outlined.AutoAwesome, "生成个人日报") }
            }
            FlowRow(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf("dailyReport" to "我的日报", "newloreReport" to "新知日报", "weeklySummary" to "周摘要").forEach { (value, label) ->
                    FilterChip(selected = kind == value, onClick = { kind = value; selectedId = null }, label = { Text(label) })
                }
            }
            if (visible.isEmpty()) EmptyState("这里还没有报告", if (kind == "dailyReport") "选择日期，生成一份自己的资料日报。" else "同步后，已有的报告会出现在这里。", Icons.Outlined.AutoStories)
            else LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 20.dp)) {
                items(visible, key = { it.id }) { report -> RecordRow(report, report.id == selectedId, { selectedId = report.id },
                    listOf(report.payload.text("date").ifBlank { report.payload.text("generatedAt").ifBlank { report.payload.text("createdAt") }.take(10) }, statusLabel(report.payload.text("status"))).filter { it.isNotBlank() }.joinToString(" - "), title = reportTitle(report)) }
            }
        }
    }, detail = {
        if (selected == null) EmptyState("给思考留一点时间", "从左侧选择报告，阅读正文和标注。", Icons.Outlined.AutoStories)
        else key(selected.kind, selected.id) { ReportDetail(repository, selected, action, !dualPane, { selectedId = null }) }
    })
    if (generate) GenerateReportDialog(repository, action, { generate = false }, { kind = "dailyReport"; selectedId = null; generate = false })
}

/** Generation validates the requested date and displays server errors through the app action. */
@Composable
private fun GenerateReportDialog(repository: AppRepository, action: UiAction, onDismiss: () -> Unit, onGenerated: () -> Unit) {
    var date by remember { mutableStateOf(SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())) }
    var busy by remember { mutableStateOf(false) }
    val valid = isCalendarDate(date)
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text("生成个人日报") }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("选择日期，助手会整理当天收集的资料。")
            OutlinedTextField(date, { date = it }, label = { Text("日期") }, placeholder = { Text("YYYY-MM-DD") }, singleLine = true, isError = !valid,
                supportingText = { if (!valid) Text("请输入有效的日期。") })
        }
    }, confirmButton = {
        TextButton(enabled = valid && !busy, onClick = {
            busy = true
            action { try { repository.generateReport(date); onGenerated() } finally { busy = false } }
        }) { Text(if (busy) "生成中" else "生成日报") }
    }, dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("取消") } })
}

/** Report files use the authenticated cache; marks retain original document offsets. */
@Composable
private fun ReportDetail(repository: AppRepository, report: EntityRecord, action: UiAction, showBack: Boolean, onBack: () -> Unit) {
    val highlights by remember(repository) { repository.records("highlight") }.collectAsState(initial = emptyList())
    var content by remember(report.id) { mutableStateOf(report.content) }
    var loading by remember(report.id) { mutableStateOf(false) }
    var error by remember(report.id) { mutableStateOf<String?>(null) }
    var reload by remember { mutableIntStateOf(0) }
    var selection by remember { mutableStateOf<ReportSelection?>(null) }
    var showHighlights by remember { mutableStateOf(false) }
    val weekly = report.kind == "weeklySummary"
    val canHighlight = weekly || report.kind == "newloreReport"
    val documentType = if (weekly) "weekly" else "daily"
    val documentId = if (weekly) report.id else report.id.replace("-", "")
    val savedMarks = highlights.filter { !it.deleted && it.payload.text("documentType") == documentType && it.payload.text("documentId") == documentId }
        .sortedByDescending { it.payload.text("createdAt") }
    LaunchedEffect(repository, report.id, report.version, reload) {
        loading = true; error = null
        try {
            content = report.content
            val resource = report.payload.text("resourcePath")
            if (content.isBlank() && resource.isNotBlank()) content = withContext(Dispatchers.IO) {
                val cached = repository.resourceFile(resource).readText()
                if (report.kind == "newloreReport") JSONObject(cached).text("html") else cached
            }
            if (content.isBlank() && report.payload.text("status") == "failed") error = report.payload.text("errorMessage").ifBlank { "日报生成失败，请重新生成。" }
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) { error = failure.message ?: "正文下载失败。" }
        finally { loading = false }
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (showBack) IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "返回报告列表") }
            Column(Modifier.weight(1f).padding(horizontal = 8.dp)) {
                Text(reportTitle(report), style = MaterialTheme.typography.titleMedium)
                Text(when (report.kind) { "newloreReport" -> "新知日报"; "weeklySummary" -> "周摘要"; else -> "我的日报" }, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (canHighlight) TextButton(onClick = { showHighlights = true }) { Text("标注 ${savedMarks.size}") }
        }
        HorizontalDivider()
        when {
            loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            error != null -> Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center) {
                Text(error!!, color = MaterialTheme.colorScheme.error)
                OutlinedButton(onClick = { reload++ }, modifier = Modifier.padding(top = 12.dp)) { Text("重新加载") }
            }
            content.isBlank() -> EmptyState(if (report.payload.text("status") == "generating") "日报正在生成" else "正文尚未同步", "同步完成后，再打开这份报告。", Icons.Outlined.AutoStories)
            weekly -> WeeklyReader(content, savedMarks, { selection = it })
            content.trimStart().startsWith("<") || content.contains("<html", ignoreCase = true) -> HtmlReportReader(content, canHighlight, savedMarks, { selection = it }, { message -> action { throw IllegalArgumentException(message) } }, action)
            else -> SelectionContainer { Text(content, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp)) }
        }
    }
    selection?.let { mark -> MarkDialog(repository, documentType, documentId, report.version, mark, action, { selection = null }) }
    if (showHighlights) HighlightsDialog(repository, savedMarks, action, { showHighlights = false })
}

/** Weekly reports identify their actual date range when the payload has no title. */
private fun reportTitle(report: EntityRecord): String {
    if (report.kind != "weeklySummary") return report.title
    val from = report.payload.text("from").take(10)
    val to = report.payload.text("to").take(10)
    return if (from.isNotBlank() && to.isNotBlank()) "$from 至 $to" else "周摘要 ${report.payload.text("generatedAt").take(10)}".trim()
}

/** Weekly selection and restored marks use exact offsets in the stored document text. */
@Composable
private fun WeeklyReader(content: String, highlights: List<EntityRecord>, onSelection: (ReportSelection) -> Unit) {
    val annotated = remember(content, highlights) {
        buildAnnotatedString {
            append(content)
            highlights.forEach { mark ->
                val segments = mark.payload.optJSONArray("segments") ?: return@forEach
                for (index in 0 until segments.length()) {
                    val segment = segments.optJSONObject(index) ?: continue
                    val start = segment.optInt("start", -1)
                    val end = segment.optInt("end", -1)
                    if (start < 0 || end <= start || end > content.length || content.substring(start, end) != segment.text("text")) continue
                    val span = when (mark.payload.text("style")) {
                        "bold" -> SpanStyle(fontWeight = FontWeight.Bold)
                        "underline" -> SpanStyle(textDecoration = TextDecoration.Underline)
                        else -> SpanStyle(background = Color(0xFFF1DEA6))
                    }
                    addStyle(span, start, end)
                }
            }
        }
    }
    var value by remember(content) { mutableStateOf(TextFieldValue(annotated)) }
    LaunchedEffect(annotated) { value = TextFieldValue(annotated, value.selection) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("长按选择文字后标注。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
            TextButton(enabled = !value.selection.collapsed, onClick = {
                val start = value.selection.min
                val end = value.selection.max
                val text = content.substring(start, end)
                val segments = JSONArray().put(JSONObject().put("start", start).put("end", end).put("text", text)
                    .put("contextBefore", content.substring((start - 24).coerceAtLeast(0), start))
                    .put("contextAfter", content.substring(end, (end + 24).coerceAtMost(content.length))))
                onSelection(ReportSelection(text, segments))
            }) { Text("标注所选") }
        }
        BasicTextField(value, { value = it }, readOnly = true, textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface),
            modifier = Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 16.dp))
    }
}

/** Mark creation stores selection provenance and one of the three supported visual styles. */
@Composable
private fun MarkDialog(repository: AppRepository, documentType: String, documentId: String, documentVersion: Long, selection: ReportSelection, action: UiAction, onDismiss: () -> Unit) {
    var style by remember { mutableStateOf("highlight") }
    var busy by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = { if (!busy) onDismiss() }, title = { Text("保存标注") }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SelectionContainer { Text(selection.text, modifier = Modifier.heightIn(max = 240.dp).verticalScroll(rememberScrollState())) }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("highlight" to "高亮", "bold" to "加粗", "underline" to "划线").forEach { (value, label) ->
                    FilterChip(selected = style == value, onClick = { style = value }, label = { Text(label) })
                }
            }
        }
    }, confirmButton = {
        TextButton(enabled = !busy, onClick = {
            busy = true
            action {
                try {
                    repository.queueMutation("highlight", null, JSONObject().put("documentType", documentType).put("documentId", documentId)
                        .put("documentVersion", documentVersion).put("text", selection.text).put("style", style).put("segments", selection.segments), "create")
                    onDismiss()
                } finally { busy = false }
            }
        }) { Text(if (busy) "保存中" else "保存") }
    }, dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { Text("取消") } })
}

/** The mark shelf makes all synced selections readable and individually removable. */
@Composable
private fun HighlightsDialog(repository: AppRepository, highlights: List<EntityRecord>, action: UiAction, onDismiss: () -> Unit) {
    var deleting by remember { mutableStateOf<EntityRecord?>(null) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text("我的标注") }, text = {
        if (highlights.isEmpty()) Text("还没有标注，选择正文中的文字即可保存。")
        else LazyColumn(Modifier.heightIn(max = 460.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(highlights, key = { it.id }) { mark ->
                Column {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(when (mark.payload.text("style")) { "bold" -> "加粗"; "underline" -> "划线"; else -> "高亮" }, color = MaterialTheme.colorScheme.primary, modifier = Modifier.weight(1f))
                        if (mark.pending) Icon(Icons.Outlined.CloudUpload, "待同步", Modifier.size(16.dp))
                        IconButton(onClick = { deleting = mark }) { Icon(Icons.Outlined.DeleteOutline, "删除标注") }
                    }
                    SelectionContainer { Text(mark.payload.text("text")) }
                    HorizontalDivider(Modifier.padding(top = 12.dp))
                }
            }
        }
    }, confirmButton = { TextButton(onClick = onDismiss) { Text("完成") } })
    deleting?.let { mark -> ConfirmDialog("删除这条标注？", mark.payload.text("text").take(120), onDismiss = { deleting = null }, onConfirm = {
        repository.queueMutation("highlight", mark.id, JSONObject(), "delete")
    }, action = action) }
}
