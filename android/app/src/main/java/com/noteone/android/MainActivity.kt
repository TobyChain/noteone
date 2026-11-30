package com.noteone.android

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.noteone.android.core.AppRepository
import com.noteone.android.ui.NoteOneApp
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject

/** Hosts one responsive interface and records Android share requests. */
class MainActivity : ComponentActivity() {
    private val repository: AppRepository get() = (application as NoteOneApplication).repository
    private var shareHandled = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        shareHandled = savedInstanceState?.getBoolean("shareHandled") ?: false
        setContent { NoteOneApp(repository) }
        if (!shareHandled) receiveShare(intent)
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                repository.session.collectLatest { account ->
                    if (account != null) {
                        while (isActive) {
                            try {
                                repository.sync()
                            } catch (error: kotlinx.coroutines.CancellationException) {
                                throw error
                            } catch (error: Exception) {
                                android.util.Log.i("NoteOne", "Foreground sync deferred: ${error.javaClass.simpleName}")
                            }
                            delay(30_000)
                        }
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        shareHandled = false
        receiveShare(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("shareHandled", shareHandled)
        super.onSaveInstanceState(outState)
    }

    /** Captures account ownership before any file copy or network operation. */
    @Suppress("DEPRECATION")
    private fun receiveShare(incoming: Intent) {
        if (incoming.action !in listOf(Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE)) return
        shareHandled = true
        val app = application as NoteOneApplication
        val repo = app.repository
        val capturedAccount = repo.session.value
        val text = incoming.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        val title = incoming.getStringExtra(Intent.EXTRA_SUBJECT).orEmpty()
        val images: List<Uri> = if (incoming.action == Intent.ACTION_SEND_MULTIPLE) {
            incoming.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.toList().orEmpty()
        } else {
            listOfNotNull(incoming.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }
        if (capturedAccount == null) {
            Toast.makeText(this, "登录后将保存分享内容", Toast.LENGTH_LONG).show()
        }
        app.shareScope.launch {
            val account = capturedAccount ?: repo.session.filterNotNull().first()
            try {
                if (images.isNotEmpty()) {
                    images.forEach { repo.stageImage(it, title, text, account.accountKey) }
                } else if (text.isNotBlank()) {
                    val source = text.trim().takeIf { it.startsWith("https://") || it.startsWith("http://") }
                    val payload = JSONObject()
                        .put("content", text)
                        .put("title", title.ifBlank { text.lineSequence().first().take(80) })
                        .put("sourceApp", "Android 分享")
                        .put("contentType", if (source == null) "text" else "link")
                    if (source != null) payload.put("sourceUrl", source)
                    repo.queueMutation("note", null, payload, "create", account.accountKey)
                }
                Toast.makeText(app, "分享内容已保存至本机", Toast.LENGTH_SHORT).show()
            } catch (error: Exception) {
                Toast.makeText(app, error.message ?: "分享保存失败", Toast.LENGTH_LONG).show()
            }
        }
    }
}
