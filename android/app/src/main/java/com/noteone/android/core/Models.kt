package com.noteone.android.core

import android.net.Uri
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONObject
import java.io.File

data class Session(val accountKey: String, val server: String, val userId: String, val username: String)

data class EntityRecord(
    val kind: String,
    val id: String,
    val version: Long,
    val payloadJson: String,
    val deleted: Boolean = false,
    val pending: Boolean = false,
) {
    val payload: JSONObject get() = JSONObject(payloadJson)
    val title: String get() = payload.text("title").ifBlank {
        payload.text("date").ifBlank { payload.text("text").ifBlank { "未命名" } }
    }
    val content: String get() = payload.text("content").ifBlank {
        payload.text("markdownContent").ifBlank { payload.text("htmlContent").ifBlank { payload.text("text") } }
    }
}

/** Handles nullable cloud strings without displaying JSON null in the interface. */
fun JSONObject.text(key: String): String = if (isNull(key)) "" else optString(key)

data class ConflictDraft(
    val id: String,
    val kind: String,
    val entityId: String,
    val localPayloadJson: String,
    val currentPayloadJson: String,
    val currentVersion: Long,
    val currentDeleted: Boolean,
    val message: String,
)

data class SyncStatus(
    val running: Boolean = false,
    val message: String = "本机数据已就绪",
    val lastSuccessAt: Long? = null,
    val authExpired: Boolean = false,
)

/** The foreground and WorkManager share one account-isolated repository. */
interface AppRepository {
    val session: StateFlow<Session?>
    val syncStatus: StateFlow<SyncStatus>
    fun records(kind: String): Flow<List<EntityRecord>>
    fun conflicts(): Flow<List<ConflictDraft>>
    fun pendingCount(): Flow<Int>
    suspend fun authenticate(server: String, username: String, password: String, register: Boolean)
    suspend fun logout()
    suspend fun queueMutation(kind: String, id: String?, payload: JSONObject, operation: String = "update", accountKey: String? = null): String
    suspend fun sync()
    suspend fun resolveConflict(draftId: String, keepLocal: Boolean)
    suspend fun stageImage(uri: Uri, title: String, content: String, accountKey: String): String
    suspend fun resourceFile(sourceUrl: String): File
    suspend fun sendChat(sessionId: String, text: String)
    suspend fun generateReport(date: String)
    suspend fun updateModelSettings(baseUrl: String, model: String, apiKey: String?)
}
