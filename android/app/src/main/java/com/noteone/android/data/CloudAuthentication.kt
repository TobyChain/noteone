package com.noteone.android.data

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/** Each account has one refresh lock shared by synchronization, resources and direct cloud actions. */
internal class CloudAuthentication(
    private val vault: CredentialVault,
    private val api: CloudApi,
    private val expired: (String, String) -> Unit,
) {
    private val locks = ConcurrentHashMap<String, Mutex>()

    /** Replay the same operation once after a 401; the caller retains its original request body. */
    suspend fun <T> request(account: AccountRow, operation: suspend (String) -> T): T {
        val access = accessToken(account)
        try {
            return operation(access)
        } catch (error: CloudHttpException) {
            if (error.status != 401) throw error
        }
        val replacement = lock(account.accountKey).withLock {
            val current = credentials(account.accountKey)
            if (current.accessToken != access) current.accessToken else refresh(account, current)
        }
        try {
            return operation(replacement)
        } catch (error: CloudHttpException) {
            if (error.status == 401) invalidate(account.accountKey, replacement, "设备会话已失效，请重新登录；本机编辑已保留")
            throw error
        }
    }

    /** A request arriving during a refresh adopts the already rotated access token. */
    suspend fun accessToken(account: AccountRow): String {
        val observed = credentials(account.accountKey)
        if (observed.expiresAt > System.currentTimeMillis() + 60_000) return observed.accessToken
        return lock(account.accountKey).withLock {
            val current = credentials(account.accountKey)
            if (current.accessToken != observed.accessToken || current.expiresAt > System.currentTimeMillis() + 60_000) current.accessToken
            else refresh(account, current)
        }
    }

    private suspend fun refresh(account: AccountRow, current: AccountCredentials): String {
        try {
            // The server revokes a session when a spent refresh secret is replayed.
            // Transport ambiguity therefore requires a new login rather than another refresh call.
            val response = api.json(account.server, "/auth/refresh", method = "POST",
                body = JSONObject().put("refreshToken", current.refreshToken).toString())
            val rotated = AccountCredentials.fromResponse(current.account, response)
            require(rotated.sessionId == current.sessionId) { "刷新响应设备会话不一致" }
            val saved = withContext(NonCancellable + Dispatchers.IO) { vault.rotate(account.accountKey, current.refreshToken, rotated) }
            if (!saved) throw CloudHttpException(401, "设备凭据已变化，请重新登录")
            return rotated.accessToken
        } catch (error: CancellationException) {
            invalidate(account.accountKey, current.accessToken, "刷新结果尚未确认，请重新登录；本机编辑已保留")
            throw error
        } catch (error: Exception) {
            val message = if (error is CloudHttpException && error.status == 401) "设备会话已失效，请重新登录；本机编辑已保留"
                else "刷新结果尚未确认，请重新登录；本机编辑已保留"
            invalidate(account.accountKey, current.accessToken, message)
            throw CloudHttpException(401, message)
        }
    }

    private fun credentials(key: String): AccountCredentials = vault.account(key) ?: run {
        val message = "请重新登录，本机编辑已保留"
        expired(key, message)
        throw CloudHttpException(401, message)
    }

    private suspend fun invalidate(key: String, access: String, message: String) {
        val removed = withContext(NonCancellable + Dispatchers.IO) { vault.invalidate(key, access) }
        if (removed || vault.account(key) == null) expired(key, message)
    }

    private fun lock(key: String): Mutex = locks.computeIfAbsent(key) { Mutex() }
}
