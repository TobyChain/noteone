package com.noteone.android.ui

import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.noteone.android.core.EntityRecord
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** Cached report HTML renders without network requests; only user-selected text creates marks. */
@Composable
internal fun HtmlReportReader(html: String, allowHighlights: Boolean, highlights: List<EntityRecord>, onSelection: (ReportSelection) -> Unit, onError: (String) -> Unit, action: UiAction) {
    var browser by remember { mutableStateOf<WebView?>(null) }
    var loaded by remember(html) { mutableStateOf(false) }
    val uriHandler = LocalUriHandler.current
    val currentSelection by rememberUpdatedState(onSelection)
    val currentError by rememberUpdatedState(onError)
    val currentAction by rememberUpdatedState(action)
    val marksJson = remember(highlights) { JSONArray(highlights.map { it.payload }).toString() }
    LaunchedEffect(loaded, marksJson) {
        if (loaded) browser?.evaluateJavascript("(function(){const marks=$marksJson;" + RestoreMarksScript + "})();", null)
    }
    DisposableEffect(Unit) { onDispose { browser?.destroy(); browser = null } }
    Column(Modifier.fillMaxSize()) {
        if (allowHighlights) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("长按选择一段文字。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
                TextButton(enabled = loaded, onClick = {
                    browser?.evaluateJavascript(DailySelectionScript) { result ->
                        try {
                            val selected = JSONTokener(result).nextValue() as? JSONObject ?: error("选中文字读取失败。")
                            if (selected.has("error")) currentError(selected.getString("error"))
                            else currentSelection(ReportSelection(selected.getString("text"), selected.getJSONArray("segments")))
                        } catch (error: Exception) { currentError(error.message ?: "选中文字读取失败。") }
                    }
                }) { Text("标注所选") }
            }
        }
        AndroidView(modifier = Modifier.weight(1f).fillMaxWidth(), factory = { context ->
            WebView(context).apply {
                browser = this
                settings.javaScriptEnabled = true
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                settings.blockNetworkLoads = true
                settings.blockNetworkImage = true
                settings.domStorageEnabled = false
                settings.builtInZoomControls = true
                settings.displayZoomControls = false
                setBackgroundColor(android.graphics.Color.rgb(250, 248, 244))
                webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView, url: String) { loaded = true }
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                        val url = request.url.toString()
                        if (url.startsWith("https://") || url.startsWith("http://")) currentAction { uriHandler.openUri(url) }
                        return true
                    }
                }
            }
        }, update = { view ->
            if (view.tag != html) {
                view.tag = html
                loaded = false
                // The reader owns script execution so embedded report scripts cannot access selection callbacks.
                val clean = html.replace(Regex("<script\\b[^>]*>[\\s\\S]*?</script\\s*>", RegexOption.IGNORE_CASE), "")
                    .replace(Regex("\\son[a-z]+\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)", RegexOption.IGNORE_CASE), "")
                val head = """<meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; script-src 'none'"><style>html,body{background:#faf8f4!important;color:#292d2a!important;font-size:16px;line-height:1.7;margin:0;overflow-wrap:anywhere}body{padding:20px!important}body>*{max-width:100%!important}img{max-width:100%;height:auto}pre,table{max-width:100%;overflow:auto}h1{font-size:28px}h2{font-size:23px}h3,h4{font-size:19px}.container,.report-container{width:auto!important;max-width:100%!important;padding:0!important}</style>"""
                val document = if (clean.contains("<head>", ignoreCase = true)) clean.replaceFirst(Regex("<head>", RegexOption.IGNORE_CASE), "<head>$head") else "<html><head>$head</head><body>$clean</body></html>"
                view.loadDataWithBaseURL("https://noteone.local/", document, "text/html", "UTF-8", null)
            }
        })
    }
}

/** Mirrors the report service's material keys and UTF-16 field text without altering the HTML. */
private val DailySelectionScript = """
(function () {
  const selection = window.getSelection();
  if (!selection || selection.isCollapsed || !selection.rangeCount) return {error:'请先长按选择正文中的文字。'};
  const range = selection.getRangeAt(0);
  const element = node => node.nodeType === 1 ? node : node.parentElement;
  const startElement = element(range.startContainer), endElement = element(range.endContainer);
  const card = startElement.closest('.card');
  const reasonLabel = /^(核心洞察|核心推荐|值得关注|Core Insight|Core Recommendation|Worth Following)[:：]/i;
  let heading, fields, section, urls;
  if (card && endElement.closest('.card') === card) {
    heading = Array.from(card.querySelectorAll('h3,h4,h2')).find(node => !node.closest('.summary-block,.abstract-cn'));
    if (!heading) return {error:'这段内容没有可标注的资料标题。'};
    urls = Array.from(card.querySelectorAll('a[href]')).map(node => node.getAttribute('href')).filter(url => /^https?:\/\//i.test(url));
    section = card.closest('.report-section');
    const paragraphs = Array.from(card.children).filter(node => node.tagName === 'P');
    const insight = paragraphs.find(node => node.classList.contains('recommendation') || reasonLabel.test(node.textContent.trim()));
    const intro = paragraphs.find(node => !node.matches('.meta,.meta-list,.links,.recommendation,.muted,.empty-state') && !reasonLabel.test(node.textContent.trim()));
    const oneLiner = card.querySelector('p.lead') || intro;
    let summaries = Array.from(card.querySelectorAll('.abstract-cn p'));
    if (!summaries.length) summaries = Array.from(card.querySelectorAll('.summary-block p'));
    fields = {title:[heading],oneLiner:oneLiner ? [oneLiner] : [],summary:summaries,insight:insight ? [insight] : []};
  } else {
    const row = startElement.closest('tr');
    if (!row || endElement.closest('tr') !== row || !row.closest('table.summary-table')) return {error:'请在同一篇资料的标题、摘要或洞察中选择文字。'};
    const cells = Array.from(row.children).filter(node => node.tagName === 'TD');
    if (cells.length < 3) return {error:'这段表格内容暂时无法标注。'};
    heading = cells[1];
    urls = Array.from(heading.querySelectorAll('a[href]')).map(node => node.getAttribute('href')).filter(url => /^https?:\/\//i.test(url));
    section = row.closest('.report-section');
    fields = {title:[heading],oneLiner:cells[3] ? [cells[3]] : []};
  }
  const titleLink = Array.from(heading.querySelectorAll('a[href]')).map(node => node.getAttribute('href')).find(url => /^https?:\/\//i.test(url));
  const source = (titleLink || urls[0] || heading.textContent).trim();
  if (!source) return {error:'资料来源为空，无法保存标注。'};
  const sectionHeading = section && Array.from(section.children).find(node => node.tagName === 'H2');
  const module = section && (section.getAttribute('data-module-id') || section.getAttribute('id') || (sectionHeading && sectionHeading.textContent.trim())) || 'standalone';
  const materialKey = JSON.stringify([module, source]);
  function offset(nodes, point, position) {
    let total = 0;
    for (const node of nodes) {
      if (node === point || node.contains(point)) {
        const prefix = document.createRange(); prefix.selectNodeContents(node); prefix.setEnd(point,position);
        return total + prefix.toString().length;
      }
      total += node.textContent.length;
    }
    return -1;
  }
  for (const field of Object.keys(fields)) {
    const nodes = fields[field];
    const start = offset(nodes,range.startContainer,range.startOffset), end = offset(nodes,range.endContainer,range.endOffset);
    const fullText = nodes.map(node => node.textContent).join('');
    if (start < 0 || end <= start || end > fullText.length) continue;
    const text = fullText.slice(start,end);
    if (!text.trim()) return {error:'请选择包含文字的片段。'};
    const segment = {materialKey,field,start,end,text,contextBefore:fullText.slice(Math.max(0,start-24),start),contextAfter:fullText.slice(end,end+24)};
    return {text,segments:[segment]};
  }
  return {error:'请在同一个标题、摘要或洞察字段内选择文字。'};
})();
""".trimIndent()

/** Saved spans are reapplied only when their field text still matches the original segment. */
private val RestoreMarksScript = """
  document.querySelectorAll('[data-noteone-mark]').forEach(span => {
    const parent=span.parentNode; const fragment=document.createDocumentFragment();
    while(span.firstChild) fragment.appendChild(span.firstChild);
    parent.replaceChild(fragment,span); parent.normalize();
  });
  const reasonLabel=/^(核心洞察|核心推荐|值得关注|Core Insight|Core Recommendation|Worth Following)[:：]/i;
  const materials=[];
  function register(root,heading,fields) {
    if(!heading) return;
    const urls=Array.from(root.querySelectorAll('a[href]')).map(node=>node.getAttribute('href')).filter(url=>/^https?:\/\//i.test(url));
    const titleUrl=Array.from(heading.querySelectorAll('a[href]')).map(node=>node.getAttribute('href')).find(url=>/^https?:\/\//i.test(url));
    const source=(titleUrl||urls[0]||heading.textContent).trim(); if(!source) return;
    const section=root.closest('.report-section');
    const sectionHeading=section&&Array.from(section.children).find(node=>node.tagName==='H2');
    const module=section&&(section.getAttribute('data-module-id')||section.getAttribute('id')||(sectionHeading&&sectionHeading.textContent.trim()))||'standalone';
    materials.push({key:JSON.stringify([module,source]),fields});
  }
  document.querySelectorAll('.card').forEach(card=>{
    const heading=Array.from(card.querySelectorAll('h3,h4,h2')).find(node=>!node.closest('.summary-block,.abstract-cn'));
    const paragraphs=Array.from(card.children).filter(node=>node.tagName==='P');
    const insight=paragraphs.find(node=>node.classList.contains('recommendation')||reasonLabel.test(node.textContent.trim()));
    const intro=paragraphs.find(node=>!node.matches('.meta,.meta-list,.links,.recommendation,.muted,.empty-state')&&!reasonLabel.test(node.textContent.trim()));
    const oneLiner=card.querySelector('p.lead')||intro;
    let summary=Array.from(card.querySelectorAll('.abstract-cn p')); if(!summary.length) summary=Array.from(card.querySelectorAll('.summary-block p'));
    register(card,heading,{title:heading?[heading]:[],oneLiner:oneLiner?[oneLiner]:[],summary,insight:insight?[insight]:[]});
  });
  document.querySelectorAll('.report-section').forEach(section=>{
    if(section.querySelector('.card')) return;
    section.querySelectorAll('table.summary-table tbody tr').forEach(row=>{
      const cells=Array.from(row.children).filter(node=>node.tagName==='TD');
      if(cells.length>=3) register(cells[1],cells[1],{title:[cells[1]],oneLiner:cells[3]?[cells[3]]:[]});
    });
  });
  for(const mark of marks) for(const segment of mark.segments||[]) {
    const material=materials.find(item=>item.key===segment.materialKey);
    const roots=material&&material.fields[segment.field]; if(!roots) continue;
    const fullText=roots.map(node=>node.textContent).join('');
    if(segment.start<0||segment.end<=segment.start||segment.end>fullText.length||fullText.slice(segment.start,segment.end)!==segment.text) continue;
    const cuts=[]; let offset=0;
    for(const root of roots) {
      const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT); let node;
      while(node=walker.nextNode()) {
        const length=node.textContent.length;
        const start=Math.max(0,segment.start-offset),end=Math.min(length,segment.end-offset);
        if(start<end) cuts.push({node,start,end});
        offset+=length;
      }
    }
    cuts.reverse().forEach(cut=>{
      const range=document.createRange(); range.setStart(cut.node,cut.start); range.setEnd(cut.node,cut.end);
      const span=document.createElement('span'); span.dataset.noteoneMark=mark.id||'saved';
      if(mark.style==='bold') span.style.fontWeight='700';
      else if(mark.style==='underline') span.style.textDecoration='underline';
      else span.style.backgroundColor='#f1dea6';
      range.surroundContents(span);
    });
  }
""".trimIndent()
