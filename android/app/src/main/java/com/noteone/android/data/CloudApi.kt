package com.noteone.android.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit

internal class CloudHttpException(val status: Int, message: String) : IOException(message)

/** Disable redirects so bearer credentials and model keys remain on the selected origin. */
internal class CloudApi {
    private val client = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
        .connectTimeout(20, TimeUnit.SECONDS).readTimeout(180, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS).build()

    fun url(server: String, endpoint: String, query: Map<String, String> = emptyMap()): HttpUrl {
        val builder = (server + endpoint).toHttpUrl().newBuilder()
        query.forEach { (key, value) -> builder.addQueryParameter(key, value) }
        return builder.build()
    }

    suspend fun json(server: String, endpoint: String, token: String? = null, method: String = "GET", body: String? = null, query: Map<String, String> = emptyMap()): JSONObject =
        call(url(server, endpoint, query), token, method, body?.toRequestBody("application/json; charset=utf-8".toMediaType()))

    /** Build the multipart body once so a 401 replay preserves its boundary and file bytes. */
    fun imageBody(file: File, mimeType: String): RequestBody = MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("file", file.name, file.asRequestBody(mimeType.toMediaType())).build()

    suspend fun upload(server: String, token: String, body: RequestBody): JSONObject {
        return call(url(server, "/api/uploads/image"), token, "POST", body)
    }

    private suspend fun call(url: HttpUrl, token: String?, method: String, body: RequestBody?): JSONObject = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(url).header("Accept", "application/json").apply {
            token?.let { header("Authorization", "Bearer $it") }
        }.method(method, body).build()
        client.newCall(request).execute().use { response ->
            val text = response.body?.string().orEmpty()
            if (!response.isSuccessful) throw CloudHttpException(response.code, message(response.code, text))
            if (text.isBlank()) JSONObject() else JSONObject(text)
        }
    }

    /** Write a complete temporary file before publishing its private cache entry. */
    suspend fun download(url: HttpUrl, token: String, destination: File) = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(url).header("Authorization", "Bearer $token").build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw CloudHttpException(response.code, message(response.code, response.body?.string().orEmpty()))
            val body = response.body ?: throw IOException("资源响应为空")
            val temporary = File(destination.parentFile, destination.name + ".partial")
            try {
                body.byteStream().use { input -> temporary.outputStream().use { output -> input.copyTo(output) } }
                if (!temporary.renameTo(destination)) throw IOException("资源缓存写入失败")
            } finally {
                temporary.delete()
            }
        }
    }

    private fun message(status: Int, body: String): String {
        if (status == 401 || status == 403) return "登录已失效，请重新登录"
        return try {
            val value = JSONObject(body)
            value.optString("message").ifBlank { value.optString("error") }.take(240).ifBlank { "云服务返回 $status" }
        } catch (_: Exception) { "云服务返回 $status" }
    }
}
