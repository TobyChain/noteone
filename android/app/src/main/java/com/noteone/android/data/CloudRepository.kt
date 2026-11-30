package com.noteone.android.data

import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.room.Room
import androidx.room.withTransaction
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import com.noteone.android.core.AppRepository
import com.noteone.android.core.ConflictDraft
import com.noteone.android.core.EntityRecord
import com.noteone.android.core.Session
import com.noteone.android.core.SyncStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit

internal enum class SyncOutcome { SUCCESS, RETRY, AUTH_REQUIRED }

/** Room transactions protect local edits; the shared mutex serializes cloud synchronization. */
@OptIn(ExperimentalCoroutinesApi::class)
class CloudRepository private constructor(private val context: Context) : AppRepository {
    private val database = Room.databaseBuilder(context, CloudDatabase::class.java, "cloud-data.db")
        .addMigrations(CloudDatabase.MIGRATION_1_2).build()
    private val dao = database.dao()
    private val credentials = CredentialVault(context)
    private val api = CloudApi()
    private val authentication = CloudAuthentication(credentials, api) { key, message ->
        updateStatus(key, status.value.copy(running = false, message = message, authExpired = true))
    }
    private val syncMutex = Mutex()
    private val resourcesMutex = Mutex()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val activeSession = MutableStateFlow(credentials.active())
    private val status = MutableStateFlow(SyncStatus(
        authExpired = activeSession.value?.let { credentials.account(it.accountKey) == null } == true,
        message = if (activeSession.value?.let { credentials.account(it.accountKey) == null } == true) "请重新登录，本机编辑已保留" else "本机数据已就绪",
    ))
    override val session: StateFlow<Session?> = activeSession.asStateFlow()
    override val syncStatus: StateFlow<SyncStatus> = status.asStateFlow()

    init {
        activeSession.value?.let { account ->
            scope.launch {
                dao.putAccount(account.row())
                val previous = dao.cursor(account.accountKey)
                status.value = status.value.copy(lastSuccessAt = previous?.lastSuccessAt)
                schedule(account.accountKey)
            }
        }
    }

    override fun records(kind: String): Flow<List<EntityRecord>> = session.flatMapLatest { account ->
        if (account == null) flowOf(emptyList()) else dao.entities(account.accountKey, kind).map { rows ->
            rows.map { EntityRecord(it.kind, it.entityId, it.version, it.payloadJson, it.deleted, it.pending) }
                .sortedByDescending { it.payload.optString("updatedAt", it.payload.optString("createdAt")) }
        }.onStart { emit(emptyList()) }
    }

    override fun conflicts(): Flow<List<ConflictDraft>> = session.flatMapLatest { account ->
        if (account == null) flowOf(emptyList()) else dao.conflicts(account.accountKey).map { rows ->
            rows.map { ConflictDraft(it.id, it.kind, it.entityId, it.localPayloadJson, it.currentPayloadJson,
                it.currentVersion, it.currentDeleted, it.message) }
        }.onStart { emit(emptyList()) }
    }

    override fun pendingCount(): Flow<Int> = session.flatMapLatest { account ->
        if (account == null) flowOf(0) else dao.pendingCount(account.accountKey).onStart { emit(0) }
    }

    /** Resolve the account from the authenticated response, never from a username alone. */
    override suspend fun authenticate(server: String, username: String, password: String, register: Boolean) {
        require(username.isNotBlank() && password.isNotEmpty()) { "请输入用户名和密码" }
        val origin = normalizeServer(server)
        val device = withContext(Dispatchers.IO) { credentials.device() }
        val response = api.json(origin, if (register) "/auth/register" else "/auth/login", method = "POST",
            body = JSONObject().put("username", username.trim()).put("password", password)
                .put("deviceId", device.id).put("deviceName", device.name).toString())
        val user = response.getJSONObject("user")
        val userId = user.getString("id")
        val token = response.getString("token")
        require(userId.isNotBlank() && token.isNotBlank()) { "登录响应缺少账号信息" }
        val account = Session(hash("$origin\n$userId"), origin, userId,
            user.optString("username").ifBlank { user.optString("name").ifBlank { username.trim() } })
        require(response.getJSONObject("session").getString("deviceId") == device.id) { "认证响应设备身份不一致" }
        val savedCredentials = AccountCredentials.fromResponse(account, response)
        dao.putAccount(account.row())
        withContext(Dispatchers.IO) { credentials.activate(savedCredentials) }
        activeSession.value = account
        status.value = SyncStatus(message = "登录成功，本机数据已就绪", lastSuccessAt = dao.cursor(account.accountKey)?.lastSuccessAt)
        schedule(account.accountKey)
    }

    override suspend fun logout() {
        val active = activeSession.value
        val key = active?.accountKey
        var revoked = false
        try {
            if (active != null && hasNetwork() && credentials.account(active.accountKey) != null) {
                authenticatedJson(active.row(), "/auth/logout", method = "POST", body = "{}")
                revoked = true
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // Local exit remains available when the service cannot confirm device revocation.
        } finally {
            withContext(kotlinx.coroutines.NonCancellable + Dispatchers.IO) { credentials.logout(key) }
            key?.let {
                WorkManager.getInstance(context).cancelUniqueWork("cloud-poll-$it")
                WorkManager.getInstance(context).cancelUniqueWork("cloud-sync-$it")
            }
            activeSession.value = null
            status.value = SyncStatus(message = if (revoked) "已退出并撤销设备会话，待传数据仍保存在本机"
                else "已退出，本机数据已保留；远端会话按服务端期限失效")
        }
    }

    /** A caller can retain the capture account while the active UI switches accounts. */
    override suspend fun queueMutation(kind: String, id: String?, payload: JSONObject, operation: String, accountKey: String?): String {
        require(kind in entityKinds) { "实体类型无效" }
        require(operation in operations) { "编辑操作无效" }
        if (kind == "settings") require(!containsApiKey(payload)) { "模型密钥请通过设置接口提交" }
        val account = account(accountKey)
        val entityId = if (kind == "settings") account.userId else id ?: UUID.randomUUID().toString()
        database.withTransaction {
            val row = dao.entity(account.accountKey, kind, entityId)
            val pending = dao.pending(account.accountKey, kind, entityId)
            val drafts = dao.entityConflicts(account.accountKey, kind, entityId)
            val actualOperation = if (operation == "update" && row == null && pending.isEmpty()) "create" else operation
            val patch = copy(payload)
            if (actualOperation == "restore" && kind == "note") patch.put("status", "active").put("deletedAt", JSONObject.NULL)
            val local = merge(row?.payloadJson?.let(::JSONObject) ?: JSONObject(), patch)
            if (kind == "note" && patch.has("tagIds")) {
                val tagIds = patch.getJSONArray("tagIds")
                val tags = JSONArray()
                for (index in 0 until tagIds.length()) {
                    val tagId = tagIds.getString(index)
                    val tag = dao.entity(account.accountKey, "tag", tagId)?.payloadJson?.let(::JSONObject) ?: JSONObject()
                    tags.put(tag.put("tagId", tagId).put("id", tagId).put("isManual", true))
                }
                local.put("tags", tags)
            }
            if (!local.has("createdAt")) local.put("createdAt", Instant.now().toString())
            local.put("updatedAt", Instant.now().toString())
            val mutation = MutationRow(accountKey = account.accountKey, mutationId = UUID.randomUUID().toString(),
                kind = kind, entityId = entityId, operation = actualOperation,
                payloadJson = wirePayload(kind, patch).toString(), localPayloadJson = local.toString(),
                baseVersion = if (pending.isEmpty()) row?.version ?: 0 else null,
                state = if (drafts.isNotEmpty() || (row?.deleted == true && actualOperation != "delete") || row?.serverDeleted == true) "conflict" else "queued")
            val sequence = dao.putMutation(mutation)
            val remote = row ?: EntityRow(account.accountKey, kind, entityId, 0, "{}", false, local.toString(), false, true)
            dao.putEntity(remote.copy(payloadJson = local.toString(), deleted = actualOperation == "delete", pending = true))
            if (mutation.state == "conflict") dao.putConflict(conflictFor(mutation.copy(sequence = sequence), remote,
                if (row?.deleted == true || row?.serverDeleted == true) "删除后的编辑已保存为草稿" else "编辑已保存，等待解决已有冲突"))
            refreshVisible(account.accountKey, kind, entityId)
        }
        updateStatus(account.accountKey, status.value.copy(message = "已保存到本机，等待同步"))
        schedule(account.accountKey)
        return entityId
    }

    override suspend fun sync() {
        val key = activeSession.value?.accountKey ?: return
        syncAccount(key)
    }

    /** WorkManager and foreground callers enter exactly the same synchronization mutex. */
    internal suspend fun syncAccount(accountKey: String): SyncOutcome = syncMutex.withLock {
        val account = dao.account(accountKey) ?: return@withLock SyncOutcome.AUTH_REQUIRED
        val previous = dao.cursor(accountKey)?.lastSuccessAt
        updateStatus(accountKey, SyncStatus(running = true, message = "正在同步", lastSuccessAt = previous))
        try {
            synchronize(account)
            val finished = System.currentTimeMillis()
            database.withTransaction { dao.putCursor((dao.cursor(accountKey) ?: CursorRow(accountKey)).copy(lastSuccessAt = finished)) }
            updateStatus(accountKey, SyncStatus(message = "同步完成", lastSuccessAt = finished))
            SyncOutcome.SUCCESS
        } catch (error: CancellationException) {
            updateStatus(accountKey, status.value.copy(running = false,
                message = if (status.value.authExpired) status.value.message else "同步已暂停，本机编辑已保留", lastSuccessAt = previous))
            throw error
        } catch (error: CloudHttpException) {
            val expired = error.status == 401 || error.status == 403
            updateStatus(accountKey, SyncStatus(message = error.message ?: "云同步失败", lastSuccessAt = previous, authExpired = expired))
            if (expired) SyncOutcome.AUTH_REQUIRED else SyncOutcome.RETRY
        } catch (error: Exception) {
            updateStatus(accountKey, SyncStatus(message = error.message ?: "连接失败，本机编辑已保留", lastSuccessAt = previous))
            SyncOutcome.RETRY
        }
    }

    private suspend fun synchronize(account: AccountRow) {
        authentication.accessToken(account)
        bootstrap(account)
        pullChanges(account)
        uploadImages(account)
        while (true) {
            val mutation = database.withTransaction {
                val queued = dao.nextMutation(account.accountKey) ?: return@withTransaction null
                if (queued.requestJson != null) queued else {
                    val version = queued.baseVersion ?: dao.entity(account.accountKey, queued.kind, queued.entityId)?.version ?: 0
                    val item = JSONObject().put("mutationId", queued.mutationId).put("entity", queued.kind)
                        .put("entityId", queued.entityId).put("operation", queued.operation).put("baseVersion", version)
                        .put("payload", JSONObject(queued.payloadJson))
                    queued.copy(baseVersion = version, requestJson = JSONObject().put("mutations", JSONArray().put(item)).toString())
                        .also { dao.putMutation(it) }
                }
            } ?: break
            val response = authenticatedJson(account, "/api/sync/mutations", "POST", mutation.requestJson)
            protocol(response)
            val results = response.getJSONArray("results")
            require(results.length() == 1) { "同步响应数量与请求不一致" }
            val result = results.getJSONObject(0)
            require(result.getString("mutationId") == mutation.mutationId) { "同步响应编号不一致" }
            acceptResult(account, mutation, result)
        }
        pullChanges(account)
    }

    /** Commit each snapshot page together with its continuation token. */
    private suspend fun bootstrap(account: AccountRow) {
        while (true) {
            val state = dao.cursor(account.accountKey) ?: CursorRow(account.accountKey)
            if (state.bootstrapped) return
            val query = mutableMapOf("limit" to "200")
            state.nextPage?.let { query["pageToken"] = it }
            val response = authenticatedJson(account, "/api/sync/bootstrap", query = query)
            protocol(response)
            require(response.getJSONObject("user").getString("id") == account.userId) { "同步账号与登录账号不一致" }
            val cursor = response.getString("cursor")
            require(state.snapshotCursor == null || state.snapshotCursor == cursor) { "分页快照游标发生变化" }
            val next = response.nullableString("nextPage")
            require(next == null || next != state.nextPage) { "初次同步分页未前进" }
            database.withTransaction {
                val entities = response.getJSONArray("entities")
                for (index in 0 until entities.length()) mergeEnvelope(account.accountKey, entities.getJSONObject(index))
                dao.putCursor(state.copy(snapshotCursor = cursor, nextPage = next, bootstrapped = next == null,
                    cursor = if (next == null) cursor else null))
            }
        }
    }

    /** Advance the cursor only after every change in the page is durable. */
    private suspend fun pullChanges(account: AccountRow) {
        while (true) {
            val state = dao.cursor(account.accountKey) ?: throw IOException("本机同步游标缺失")
            val cursor = state.cursor ?: throw IOException("初次同步尚未完成")
            val response = authenticatedJson(account, "/api/sync/changes", query = mapOf("cursor" to cursor, "limit" to "200"))
            protocol(response)
            val next = response.getString("cursor")
            val more = response.getBoolean("hasMore")
            require(next.toBigIntegerOrNull() != null && cursor.toBigIntegerOrNull() != null && next.toBigInteger() >= cursor.toBigInteger()) { "云端变化游标无效" }
            require(!more || next != cursor) { "云端变化游标未前进" }
            database.withTransaction {
                val changes = response.getJSONArray("changes")
                for (index in 0 until changes.length()) mergeEnvelope(account.accountKey, changes.getJSONObject(index))
                dao.putCursor(state.copy(cursor = next))
            }
            if (!more) return
        }
    }

    private suspend fun acceptResult(account: AccountRow, sent: MutationRow, result: JSONObject) {
        database.withTransaction {
            val row = dao.mutation(sent.mutationId) ?: throw IOException("发送记录缺失")
            val storedResult = storedPayload(sent.kind, result).toString()
            when (result.getString("status")) {
                "applied" -> {
                    val envelope = result.getJSONObject("entity")
                    require(envelope.getString("entity") == sent.kind && envelope.getString("entityId") == sent.entityId) { "确认实体与请求不一致" }
                    dao.putMutation(row.copy(state = "applied", resultJson = storedResult))
                    mergeEnvelope(account.accountKey, envelope)
                    val following = dao.pending(account.accountKey, sent.kind, sent.entityId).firstOrNull()
                    if (following != null && following.requestJson == null && following.baseVersion == null) {
                        dao.putMutation(following.copy(baseVersion = envelope.getLong("version")))
                    }
                    for (upload in dao.mutationUploads(account.accountKey, sent.mutationId)) {
                        dao.putUpload(upload.copy(confirmed = true))
                    }
                    refreshVisible(account.accountKey, sent.kind, sent.entityId)
                }
                "conflict", "rejected" -> {
                    result.optJSONObject("current")?.let { mergeEnvelope(account.accountKey, it) }
                    val current = dao.entity(account.accountKey, sent.kind, sent.entityId)
                        ?: EntityRow(account.accountKey, sent.kind, sent.entityId, 0, "{}", false, sent.localPayloadJson, false, true)
                    val message = result.optString("message").ifBlank {
                        if (result.getString("status") == "conflict") "云端版本已变化，本机编辑已保存为草稿" else "云端拒绝编辑，本机草稿已保留"
                    }
                    val pending = dao.pending(account.accountKey, sent.kind, sent.entityId)
                    for (local in pending) {
                        dao.putMutation(local.copy(state = "conflict", resultJson = if (local.mutationId == sent.mutationId) storedResult else local.resultJson))
                        dao.putConflict(conflictFor(local, current, message))
                    }
                    refreshVisible(account.accountKey, sent.kind, sent.entityId)
                }
                else -> throw IOException("云端返回未知编辑状态")
            }
        }
    }

    /** Keep the newest confirmed envelope while preserving every pending local snapshot. */
    private suspend fun mergeEnvelope(key: String, envelope: JSONObject) {
        val kind = envelope.getString("entity")
        require(kind in entityKinds) { "云端实体类型无效" }
        val id = envelope.getString("entityId")
        val version = envelope.getLong("version")
        require(version > 0) { "云端实体版本无效" }
        val existing = dao.entity(key, kind, id)
        if (existing != null && existing.version > version) return
        val payload = storedPayload(kind, envelope.getJSONObject("payload")).toString()
        val deleted = envelope.getBoolean("deleted")
        val row = existing?.copy(version = version, serverPayloadJson = payload, serverDeleted = deleted)
            ?: EntityRow(key, kind, id, version, payload, deleted, payload, deleted, false)
        dao.putEntity(row)
        val resourcePath = JSONObject(payload).optString("resourcePath")
        if (resourcePath.isNotBlank()) {
            val account = dao.account(key) ?: throw IOException("资源所属账号缺失")
            val revision = JSONObject(payload).optString("resourceRevision").ifBlank { version.toString() }
            dao.putResourceVersion(ResourceVersionRow(key, requireSameOrigin(account, resourcePath).toString(), revision))
        }
        for (draft in dao.entityConflicts(key, kind, id)) {
            dao.putConflict(draft.copy(currentPayloadJson = payload, currentVersion = version, currentDeleted = deleted))
        }
        refreshVisible(key, kind, id)
    }

    private suspend fun refreshVisible(key: String, kind: String, id: String) {
        val row = dao.entity(key, kind, id) ?: return
        val mutations = dao.pending(key, kind, id)
        val pending = mutations.lastOrNull()
        val draft = dao.entityConflicts(key, kind, id).lastOrNull()
        val deleted = row.serverDeleted || mutations.any { it.operation == "delete" }
        if (pending != null && (draft == null || pending.sequence > draft.sequence)) {
            dao.putEntity(row.copy(payloadJson = pending.localPayloadJson, deleted = deleted || pending.operation == "delete", pending = true))
        } else if (draft != null) {
            dao.putEntity(row.copy(payloadJson = draft.localPayloadJson, deleted = deleted || draft.operation == "delete", pending = true))
        } else dao.putEntity(row.copy(payloadJson = row.serverPayloadJson, deleted = row.serverDeleted, pending = false))
    }

    /** Resolving a draft creates a new mutation; its former request remains immutable. */
    override suspend fun resolveConflict(draftId: String, keepLocal: Boolean) {
        val account = account(null)
        database.withTransaction {
            val draft = dao.conflict(account.accountKey, draftId) ?: return@withTransaction
            val old = dao.mutation(draftId) ?: throw IOException("冲突对应编辑缺失")
            dao.removeConflict(account.accountKey, draftId)
            dao.putMutation(old.copy(state = "resolved"))
            if (keepLocal) {
                // A permanently removed UUID entity is preserved as a fresh local entity.
                val recreate = draft.currentDeleted && draft.operation != "delete"
                val id = if (recreate) UUID.randomUUID().toString() else draft.entityId
                val preceding = dao.pending(account.accountKey, draft.kind, id)
                val operation = when {
                    recreate -> "create"
                    draft.operation == "update" && draft.currentVersion == 0L && preceding.isEmpty() -> "create"
                    draft.operation == "create" && (draft.currentVersion > 0 || preceding.isNotEmpty()) -> "update"
                    else -> draft.operation
                }
                val local = JSONObject(draft.localPayloadJson)
                if (recreate) {
                    local.put("id", id)
                    if (draft.kind == "note") local.put("status", "active").put("deletedAt", JSONObject.NULL)
                }
                val upload = dao.mutationUploads(account.accountKey, draftId).firstOrNull()
                    ?: if (recreate) dao.entityUploads(account.accountKey, draft.entityId).firstOrNull() else null
                val waitingImage = upload != null && (upload.url == null || recreate)
                val mutation = MutationRow(accountKey = account.accountKey, mutationId = UUID.randomUUID().toString(),
                    kind = draft.kind, entityId = id, operation = operation,
                    payloadJson = wirePayload(draft.kind, local).toString(), localPayloadJson = local.toString(),
                    baseVersion = if (preceding.isNotEmpty()) null else if (operation == "create") 0 else draft.currentVersion,
                    state = if (waitingImage) "waitingUpload" else "queued")
                dao.putMutation(mutation)
                if (waitingImage) dao.putUpload(upload!!.copy(id = UUID.randomUUID().toString(), entityId = id,
                    mutationId = mutation.mutationId, url = if (recreate) null else upload.url, confirmed = false))
                val current = if (recreate) EntityRow(account.accountKey, draft.kind, id, 0, "{}", false, local.toString(), false, true)
                    else dao.entity(account.accountKey, draft.kind, id) ?: throw IOException("冲突实体缺失")
                dao.putEntity(current.copy(payloadJson = local.toString(), deleted = operation == "delete", pending = true))
                refreshVisible(account.accountKey, draft.kind, id)
            }
            refreshVisible(account.accountKey, draft.kind, draft.entityId)
        }
        schedule(account.accountKey)
    }

    /** Copy the granted URI immediately and bind the durable capture to its original account. */
    override suspend fun stageImage(uri: Uri, title: String, content: String, accountKey: String): String {
        val account = account(accountKey)
        val mimeType = context.contentResolver.getType(uri) ?: "image/jpeg"
        val extension = imageTypes[mimeType] ?: throw IOException("图片格式暂未支持")
        val id = UUID.randomUUID().toString()
        val mutationId = UUID.randomUUID().toString()
        val destination = File(accountDirectory(account.accountKey, "captures"), "$id.$extension")
        withContext(Dispatchers.IO) {
            try {
                val input = context.contentResolver.openInputStream(uri) ?: throw IOException("无法读取分享图片")
                input.use { source -> destination.outputStream().use { output ->
                    val buffer = ByteArray(8192)
                    var total = 0L
                    while (true) {
                        val size = source.read(buffer)
                        if (size < 0) break
                        total += size
                        require(total <= 10 * 1024 * 1024) { "图片大小需在 10 MB 内" }
                        output.write(buffer, 0, size)
                    }
                    require(total > 0) { "图片内容为空" }
                } }
            } catch (error: Exception) { destination.delete(); throw error }
        }
        val local = JSONObject().put("title", title).put("content", content).put("contentType", "image")
            .put("sourceUrl", Uri.fromFile(destination).toString())
            .put("sourceApp", "Android").put("_localImagePath", destination.absolutePath)
            .put("createdAt", Instant.now().toString()).put("updatedAt", Instant.now().toString())
        try {
            database.withTransaction {
                dao.putEntity(EntityRow(account.accountKey, "note", id, 0, "{}", false, local.toString(), false, true))
                dao.putMutation(MutationRow(accountKey = account.accountKey, mutationId = mutationId, kind = "note", entityId = id,
                    operation = "create", payloadJson = wirePayload("note", local).toString(), localPayloadJson = local.toString(), baseVersion = 0, state = "waitingUpload"))
                dao.putUpload(UploadRow(id, account.accountKey, id, mutationId, destination.absolutePath, mimeType))
            }
        } catch (error: Exception) { destination.delete(); throw error }
        updateStatus(account.accountKey, status.value.copy(message = "图片已保存到本机，等待上传"))
        schedule(account.accountKey)
        return id
    }

    private suspend fun uploadImages(account: AccountRow) {
        for (upload in dao.uploads(account.accountKey)) {
            val mutation = dao.mutation(upload.mutationId) ?: continue
            if (mutation.state != "waitingUpload") continue
            val url = upload.url ?: authenticatedUpload(account, File(upload.localPath), upload.mimeType).getString("url")
            requireSameOrigin(account, url)
            database.withTransaction {
                val waiting = dao.mutation(upload.mutationId) ?: throw IOException("图片待传编辑缺失")
                require(waiting.requestJson == null) { "图片编辑已开始发送" }
                val wire = JSONObject(waiting.payloadJson).put("sourceUrl", url)
                if (wire.optString("content").isBlank()) wire.put("content", url)
                val local = JSONObject(waiting.localPayloadJson).put("sourceUrl", url)
                if (local.optString("content").isBlank()) local.put("content", url)
                dao.putUpload(upload.copy(url = url))
                dao.putResource(ResourceRow(account.accountKey, requireSameOrigin(account, url).toString(), upload.localPath))
                dao.putMutation(waiting.copy(payloadJson = wire.toString(), localPayloadJson = local.toString(), state = "queued"))
                // Later edits retain their own text while receiving the uploaded source reference.
                for (later in dao.pending(account.accountKey, "note", upload.entityId)) {
                    if (later.mutationId != waiting.mutationId && later.requestJson == null) {
                        val laterLocal = JSONObject(later.localPayloadJson)
                        if (laterLocal.optString("sourceUrl").isBlank() || laterLocal.optString("sourceUrl").startsWith("file:")) laterLocal.put("sourceUrl", url)
                        dao.putMutation(later.copy(localPayloadJson = laterLocal.toString()))
                    }
                }
                refreshVisible(account.accountKey, "note", upload.entityId)
            }
        }
    }

    /** Cache only authenticated resources from the selected account's own service origin. */
    override suspend fun resourceFile(sourceUrl: String): File = resourcesMutex.withLock {
        val account = account(null)
        if (sourceUrl.startsWith("file:")) {
            val file = File(Uri.parse(sourceUrl).path ?: throw IOException("图片路径无效")).canonicalFile
            val directory = accountDirectory(account.accountKey, "captures").canonicalPath + File.separator
            require(file.path.startsWith(directory) && file.isFile) { "图片属于其他账号或文件已丢失" }
            return@withLock file
        }
        val url = requireSameOrigin(account, sourceUrl)
        val revision = dao.resourceVersion(account.accountKey, url.toString())?.revision.orEmpty()
        val cached = dao.resource(account.accountKey, url.toString())
        if (cached != null && cached.revision == revision && File(cached.localPath).isFile) return@withLock File(cached.localPath)
        val destination = File(accountDirectory(account.accountKey, "resources"), hash(url.toString() + "\n" + revision))
        authentication.request(account) { access -> api.download(url, access, destination) }
        dao.putResource(ResourceRow(account.accountKey, url.toString(), destination.absolutePath, revision))
        destination
    }

    /** AI interaction uses the real chat endpoint after synchronizing the selected session. */
    override suspend fun sendChat(sessionId: String, text: String) = syncMutex.withLock {
        require(text.isNotBlank()) { "请输入消息" }
        val account = account(null)
        synchronize(account)
        require(dao.pending(account.accountKey, "chatSession", sessionId).isEmpty() && dao.entityConflicts(account.accountKey, "chatSession", sessionId).isEmpty()) { "会话仍有待处理编辑" }
        try {
            authenticatedJson(account, "/api/chat-sessions/$sessionId/messages", "POST", JSONObject().put("message", text).toString())
        } finally {
            // The server can commit a user message before an interrupted AI response.
            schedule(account.accountKey)
        }
        pullChanges(account)
    }

    override suspend fun generateReport(date: String) = syncMutex.withLock {
        require(Regex("\\d{4}-\\d{2}-\\d{2}").matches(date)) { "日期格式应为 YYYY-MM-DD" }
        val account = account(null)
        synchronize(account)
        try {
            authenticatedJson(account, "/api/reports/daily", "POST", JSONObject().put("date", date).toString())
        } finally { schedule(account.accountKey) }
        pullChanges(account)
    }

    /** Model secrets travel over HTTPS directly and never enter Room or the mutation outbox. */
    override suspend fun updateModelSettings(baseUrl: String, model: String, apiKey: String?) = syncMutex.withLock {
        val account = account(null)
        require(account.server.toHttpUrl().isHttps) { "模型密钥需要 HTTPS 云服务" }
        val settings = JSONObject().put("baseUrl", baseUrl).put("model", model)
        apiKey?.let { settings.put("apiKey", it) }
        authenticatedJson(account, "/api/settings", "PATCH", JSONObject().put("llm", settings).toString())
        schedule(account.accountKey)
        Unit
    }

    private suspend fun account(requested: String?): AccountRow {
        val active = activeSession.value
        val key = requested ?: active?.accountKey ?: throw CloudHttpException(401, "请先登录")
        dao.account(key)?.let { return it }
        if (active?.accountKey == key) return active.row().also { dao.putAccount(it) }
        throw IOException("分享账号尚未在本机保存，请重新登录该账号")
    }

    private suspend fun authenticatedJson(account: AccountRow, endpoint: String, method: String = "GET", body: String? = null, query: Map<String, String> = emptyMap()): JSONObject =
        authentication.request(account) { access -> api.json(account.server, endpoint, access, method, body, query) }

    private suspend fun authenticatedUpload(account: AccountRow, file: File, mimeType: String): JSONObject {
        val body = api.imageBody(file, mimeType)
        return authentication.request(account) { access -> api.upload(account.server, access, body) }
    }

    private fun hasNetwork(): Boolean {
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork ?: return false
        return manager.getNetworkCapabilities(network)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
    }

    private fun schedule(key: String) {
        val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
        val request = OneTimeWorkRequestBuilder<SyncWorker>()
            .setConstraints(constraints)
            .setInputData(workDataOf(SyncWorker.ACCOUNT_KEY to key)).build()
        val manager = WorkManager.getInstance(context)
        manager.enqueueUniqueWork("cloud-sync-$key", ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        if (credentials.account(key) != null) {
            val periodic = PeriodicWorkRequestBuilder<SyncWorker>(15, TimeUnit.MINUTES)
                .setConstraints(constraints).setInputData(workDataOf(SyncWorker.ACCOUNT_KEY to key)).build()
            manager.enqueueUniquePeriodicWork("cloud-poll-$key", ExistingPeriodicWorkPolicy.KEEP, periodic)
        }
    }

    private fun accountDirectory(key: String, child: String): File = File(context.filesDir, "cloud/$key/$child").apply {
        if (!isDirectory && !mkdirs()) throw IOException("本机数据目录创建失败")
    }

    private fun normalizeServer(input: String): String {
        val url = input.trim().trimEnd('/').toHttpUrl()
        require(url.username.isEmpty() && url.password.isEmpty() && url.query == null && url.fragment == null && url.encodedPath == "/") { "请输入云服务根地址" }
        val debugLocal = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 && url.host in setOf("localhost", "127.0.0.1", "::1", "10.0.2.2")
        require(url.isHttps || debugLocal) { "云服务地址需要 HTTPS" }
        return url.toString().trimEnd('/')
    }

    private fun requireSameOrigin(account: AccountRow, source: String): okhttp3.HttpUrl {
        val origin = account.server.toHttpUrl()
        val url = origin.resolve(source) ?: throw IOException("资源地址无效")
        require(url.scheme == origin.scheme && url.host == origin.host && url.port == origin.port && url.username.isEmpty() && url.password.isEmpty()) { "资源地址需属于当前云服务" }
        return url
    }

    private fun updateStatus(key: String, value: SyncStatus) {
        if (activeSession.value?.accountKey == key) status.value = value
    }

    private fun protocol(value: JSONObject) { require(value.getInt("protocolVersion") == 1) { "同步协议版本不兼容" } }
    private fun Session.row() = AccountRow(accountKey, server, userId, username)
    private fun JSONObject.nullableString(key: String): String? = if (isNull(key) || !has(key)) null else getString(key).takeIf { it.isNotBlank() }
    private fun copy(value: JSONObject) = JSONObject(value.toString())
    private fun merge(base: JSONObject, patch: JSONObject): JSONObject = copy(base).apply { patch.keys().forEach { key -> put(key, patch.get(key)) } }
    private fun conflictFor(local: MutationRow, current: EntityRow, message: String) = ConflictRow(local.mutationId, local.accountKey,
        local.kind, local.entityId, local.localPayloadJson, current.serverPayloadJson, current.version, current.serverDeleted,
        message, local.operation, local.sequence)

    private fun wirePayload(kind: String, value: JSONObject): JSONObject = storedPayload(kind, value).apply {
        remove("_localImagePath")
        remove("_localImageMimeType")
        if (optString("sourceUrl").startsWith("file:")) remove("sourceUrl")
        if (kind == "note" && has("tagIds")) remove("tags")
    }

    private fun storedPayload(kind: String, value: JSONObject): JSONObject = copy(value).also {
        if (kind == "settings") removeApiKeys(it)
    }

    private fun containsApiKey(value: Any?): Boolean = when (value) {
        is JSONObject -> value.keys().asSequence().any { key -> key.equals("apiKey", true) || containsApiKey(value.get(key)) }
        is JSONArray -> (0 until value.length()).any { containsApiKey(value.get(it)) }
        else -> false
    }

    private fun removeApiKeys(value: Any?) {
        when (value) {
            is JSONObject -> value.keys().asSequence().toList().forEach { key ->
                if (key.equals("apiKey", true)) value.remove(key) else removeApiKeys(value.get(key))
            }
            is JSONArray -> for (index in 0 until value.length()) removeApiKeys(value.get(index))
        }
    }

    companion object {
        @Volatile private var instance: CloudRepository? = null
        private val entityKinds = setOf("note", "todo", "tag", "settings", "chatSession", "chatMessage", "dailyReport", "newloreReport", "weeklySummary", "highlight")
        private val operations = setOf("create", "update", "delete", "restore")
        private val imageTypes = mapOf("image/png" to "png", "image/jpeg" to "jpg", "image/gif" to "gif", "image/webp" to "webp", "image/heic" to "heic", "image/heif" to "heif")
        private fun hash(value: String): String = MessageDigest.getInstance("SHA-256").digest(value.toByteArray()).joinToString("") { "%02x".format(it) }

        fun get(context: Context): CloudRepository = instance ?: synchronized(this) {
            instance ?: CloudRepository(context.applicationContext).also { instance = it }
        }
    }
}
