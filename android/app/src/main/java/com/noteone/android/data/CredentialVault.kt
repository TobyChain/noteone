package com.noteone.android.data

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import com.noteone.android.core.Session
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.time.Instant
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal data class DeviceIdentity(val id: String, val name: String)

internal data class AccountCredentials(
    val account: Session, val accessToken: String, val refreshToken: String,
    val expiresAt: Long, val sessionId: String,
) {
    fun json(): JSONObject = JSONObject().put("account", account.json()).put("accessToken", accessToken)
        .put("refreshToken", refreshToken).put("expiresAt", expiresAt).put("sessionId", sessionId)

    companion object {
        fun fromResponse(account: Session, response: JSONObject): AccountCredentials {
            require(response.getJSONObject("user").getString("id") == account.userId) { "认证响应账号不一致" }
            val access = response.getString("token")
            val refresh = response.getString("refreshToken")
            val expires = Instant.parse(response.getString("expiresAt")).toEpochMilli()
            val sessionId = response.getJSONObject("session").getString("id")
            require(access.isNotBlank() && refresh.isNotBlank() && sessionId.isNotBlank() && expires > 0) { "认证响应缺少设备凭据" }
            return AccountCredentials(account, access, refresh, expires, sessionId)
        }

        fun fromJson(value: JSONObject) = AccountCredentials(sessionFromJson(value.getJSONObject("account")),
            value.getString("accessToken"), value.getString("refreshToken"), value.getLong("expiresAt"), value.getString("sessionId"))
    }
}

private fun Session.json(): JSONObject = JSONObject().put("accountKey", accountKey).put("server", server)
    .put("userId", userId).put("username", username)

private fun sessionFromJson(value: JSONObject) = Session(value.getString("accountKey"), value.getString("server"),
    value.getString("userId"), value.getString("username"))

/** Device credentials share one encrypted atomic file; passwords stay in memory. */
internal class CredentialVault(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "cloud-credentials.bin"))
    private val alias = "noteone.cloud.credentials.v1"
    private var values: JSONObject = read()

    @Synchronized fun active(): Session? = values.optJSONObject("active")?.let(::sessionFromJson)

    @Synchronized fun account(accountKey: String): AccountCredentials? = values.optJSONObject("accounts")
        ?.optJSONObject(accountKey)?.let { AccountCredentials.fromJson(it) }

    @Synchronized fun device(): DeviceIdentity {
        values.optJSONObject("device")?.let { return DeviceIdentity(it.getString("id"), it.getString("name")) }
        val identity = DeviceIdentity(UUID.randomUUID().toString(), "${Build.MANUFACTURER} ${Build.MODEL}".trim().take(120))
        commit { it.put("device", JSONObject().put("id", identity.id).put("name", identity.name)) }
        return identity
    }

    /** Persist credentials before making an authenticated account visible. */
    @Synchronized fun activate(credentials: AccountCredentials) = commit { next ->
        val accounts = next.optJSONObject("accounts") ?: JSONObject().also { next.put("accounts", it) }
        accounts.put(credentials.account.accountKey, credentials.json())
        next.put("active", credentials.account.json())
        next.remove("tokens")
    }

    /** Compare the refresh generation so a finished refresh cannot restore logged-out credentials. */
    @Synchronized fun rotate(key: String, expectedRefresh: String, credentials: AccountCredentials): Boolean {
        if (account(key)?.refreshToken != expectedRefresh) return false
        commit { it.getJSONObject("accounts").put(key, credentials.json()) }
        return true
    }

    @Synchronized fun invalidate(key: String, expectedAccess: String): Boolean {
        if (account(key)?.accessToken != expectedAccess) return false
        commit { it.optJSONObject("accounts")?.remove(key) }
        return true
    }

    /** Clear the current device credentials while every account's Room data remains intact. */
    @Synchronized fun logout(key: String?) {
        commit { next ->
            key?.let { next.optJSONObject("accounts")?.remove(it); next.optJSONObject("tokens")?.remove(it) }
            next.remove("active")
        }
    }

    private fun commit(change: (JSONObject) -> Unit) {
        val next = JSONObject(values.toString())
        change(next)
        write(next)
        values = next
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    private fun read(): JSONObject {
        if (!file.baseFile.exists()) return JSONObject()
        return try {
            val bytes = file.openRead().use { it.readBytes() }
            require(bytes.size > 13 && bytes[0].toInt() == 1)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(1, 13)))
            JSONObject(String(cipher.doFinal(bytes.copyOfRange(13, bytes.size)), Charsets.UTF_8))
        } catch (_: Exception) {
            // A lost device key requires a new login, without touching Room or captures.
            JSONObject()
        }
    }

    private fun write(snapshot: JSONObject) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val output = file.startWrite()
        try {
            output.write(byteArrayOf(1) + cipher.iv + cipher.doFinal(snapshot.toString().toByteArray(Charsets.UTF_8)))
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
    }
}
