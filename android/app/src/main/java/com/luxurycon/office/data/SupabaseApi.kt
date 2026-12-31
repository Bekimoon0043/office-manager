package com.luxurycon.office.data

import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

data class ApiConfig(val url: String, val key: String, val web: String) {
    val ready get() = url.isNotBlank() && key.isNotBlank()
}

/** The server answered and refused. The message is written for the person. */
class ApiException(message: String, val status: Int, val code: String? = null) : Exception(message)

/** The server could not be reached. Whether a sent command was saved is unknown. */
class OfflineException : Exception("No connection. Check your internet and try again.")

/** HTTP access to Supabase as the signed-in person. Row rules and commands in the database decide everything else. */
class SupabaseApi(private val config: ApiConfig, private val store: SessionStore) {
    private val http = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(40, TimeUnit.SECONDS).writeTimeout(90, TimeUnit.SECONDS).build()
    private val refreshing = Mutex()
    private val current = MutableStateFlow(store.read())
    val session: StateFlow<Session?> = current

    @Synchronized
    fun keep(session: Session?) {
        store.write(session)
        current.value = session
    }

    /** Only while nobody signed out or passed the second step in the meantime. */
    @Synchronized
    private fun swap(old: Session, new: Session?): Boolean = (current.value === old).also { if (it) keep(new) }

    private class Answer(val status: Int, val body: String) {
        val ok get() = status in 200..299
        val json: JsonElement get() = if (body.isBlank()) JsonNull else runCatching { AppJson.parseToJsonElement(body) }.getOrDefault(JsonNull)

        fun refused(): ApiException {
            val o = json as? JsonObject
            val text = o?.str("message") ?: o?.str("msg") ?: o?.str("error_description")
            return ApiException(if (status >= 500 || text == null) "The service did not answer properly. Try again in a moment." else text, status, o?.str("error_code") ?: o?.str("code"))
        }
    }

    private suspend fun send(method: String, url: String, body: RequestBody? = null, token: String? = null): Answer = withContext(Dispatchers.IO) {
        val request = Request.Builder().url(url).method(method, body ?: if (method == "GET" || method == "DELETE") null else EMPTY)
            .header("apikey", config.key).header("Authorization", "Bearer ${token ?: config.key}").build()
        try {
            http.newCall(request).execute().use { Answer(it.code, it.body?.string().orEmpty()) }
        } catch (_: IOException) {
            throw OfflineException()
        }
    }

    /** A token that is still valid for a minute. Several screens may ask at once; only one of them renews it. */
    private suspend fun token(renew: String? = null): String = refreshing.withLock {
        val s = current.value ?: throw ApiException("Sign in again.", 401)
        if (s.access != renew && s.expiresAt - 60 > System.currentTimeMillis() / 1000) return s.access
        // the answer replaces the refresh token: leaving the page must not lose it
        withContext(NonCancellable) {
            val answer = send("POST", "${config.url}/auth/v1/token?grant_type=refresh_token", json("refresh_token" to s.refresh).body())
            if (!answer.ok) {
                if (answer.status == 400 || answer.status == 403) swap(s, null)
                throw answer.refused()
            }
            val fresh = (answer.json as? JsonObject)?.let(Session::from) ?: throw answer.refused()
            if (swap(s, fresh)) fresh.access else current.value?.takeIf { it.userId == s.userId }?.access ?: throw ApiException("Sign in again.", 401)
        }
    }

    private suspend fun asPerson(method: String, url: String, body: RequestBody? = null): Answer {
        val token = token()
        val first = send(method, url, body, token)
        return if (first.status == 401) send(method, url, body, token(renew = token)) else first
    }

    private fun Answer.orThrow(): JsonElement = if (ok) json else throw refused()

    suspend fun rpc(name: String, args: JsonObject = EmptyObject): JsonElement = asPerson("POST", "${config.url}/rest/v1/rpc/$name", args.body()).orThrow()
    suspend fun read(name: String, args: JsonObject = EmptyObject): JsonObject = rpc(name, args) as? JsonObject ?: EmptyObject

    /** Reads a table. Every pair becomes one query parameter, in the notation of PostgREST. */
    suspend fun select(table: String, vararg query: Pair<String, String>): List<JsonObject> =
        asPerson("GET", "${config.url}/rest/v1/$table?" + query.joinToString("&") { (k, v) -> "$k=${v.url()}" }).orThrow().objects()

    suspend fun upload(bucket: String, path: String, bytes: ByteArray, type: String) {
        asPerson("POST", "${config.url}/storage/v1/object/$bucket/${path.split("/").joinToString("/") { it.url() }}", bytes.toRequestBody(type.toMediaType())).orThrow()
    }

    suspend fun signedUrl(bucket: String, path: String): String {
        val o = asPerson("POST", "${config.url}/storage/v1/object/sign/$bucket/${path.split("/").joinToString("/") { it.url() }}", json("expiresIn" to 60).body()).orThrow() as? JsonObject
        return "${config.url}/storage/v1${o?.str("signedURL") ?: throw ApiException("The file could not be opened. Try again.", 500)}"
    }

    // ---- the login itself

    suspend fun signIn(email: String, password: String) {
        val answer = send("POST", "${config.url}/auth/v1/token?grant_type=password", json("email" to email, "password" to password).body())
        if (answer.status == 429) throw ApiException("Too many attempts. Wait a few minutes and try again.", 429)
        if (answer.status in 400..403) throw ApiException("The email address or password is not correct.", answer.status)
        keep((answer.orThrow() as? JsonObject)?.let(Session::from) ?: throw answer.refused())
    }

    /** Checks a password without touching the session, which would lose the second step it already passed. */
    suspend fun passwordIsRight(password: String): Boolean {
        // read again: an administrator may have changed the sign-in email since this session began
        val email = (asPerson("GET", "${config.url}/auth/v1/user").orThrow() as? JsonObject)?.str("email") ?: return false
        val answer = send("POST", "${config.url}/auth/v1/token?grant_type=password", json("email" to email, "password" to password).body())
        if (answer.status == 429) throw ApiException("Too many attempts. Wait a few minutes and try again.", 429)
        if (answer.status >= 500) throw answer.refused()
        return answer.ok
    }

    suspend fun changePassword(password: String) {
        asPerson("PUT", "${config.url}/auth/v1/user", json("password" to password).body()).orThrow()
        // whoever knew the old password is signed out everywhere else
        try { asPerson("POST", "${config.url}/auth/v1/logout?scope=others") } catch (_: OfflineException) {} catch (_: ApiException) {}
    }

    suspend fun factors(): List<JsonObject> = (asPerson("GET", "${config.url}/auth/v1/user").orThrow() as? JsonObject)?.items("factors").orEmpty()

    suspend fun verifyCode(factor: String, code: String) = withContext(NonCancellable) {
        val challenge = asPerson("POST", "${config.url}/auth/v1/factors/$factor/challenge", EmptyObject.body()).orThrow() as? JsonObject
        val answer = asPerson("POST", "${config.url}/auth/v1/factors/$factor/verify", json("challenge_id" to challenge?.str("id"), "code" to code).body())
        if (answer.status == 400 || answer.status == 422) throw ApiException("That code is not correct. Wait for the next one and try again.", answer.status)
        val fresh = (answer.orThrow() as? JsonObject)?.let(Session::from) ?: throw answer.refused()
        if (current.value?.userId != fresh.userId) throw ApiException("Sign in again.", 401)
        keep(fresh)
    }

    /** Starts two-step sign-in and returns the key for the authenticator app. An unfinished earlier attempt is discarded. */
    suspend fun enrol(): JsonObject {
        val old = factors()
        if (old.any { it.str("status") == "verified" }) throw ApiException("Two-step sign-in is already on.", 400)
        old.forEach { removeFactor(it.str("id")!!) }
        return asPerson("POST", "${config.url}/auth/v1/factors", json("factor_type" to "totp", "issuer" to "Luxurycon", "friendly_name" to "Authenticator app").body()).orThrow() as? JsonObject ?: EmptyObject
    }

    suspend fun removeFactor(id: String) { asPerson("DELETE", "${config.url}/auth/v1/factors/$id").orThrow() }

    suspend fun renew() { token(renew = current.value?.access) }

    suspend fun signOut() {
        runCatching { asPerson("POST", "${config.url}/auth/v1/logout?scope=local") }
        keep(null)
    }

    /** Login administration needs the service key, which only the website's server has. */
    suspend fun loginAdministration(body: JsonObject): JsonObject = asPerson("POST", "${config.web}/api/mobile/logins", body.body()).let {
        if (it.status >= 500 && it.json !is JsonObject) throw it.refused()
        if (it.status == 404 || it.json !is JsonObject) throw ApiException("The website does not offer this yet. Deploy its newest version first.", it.status)
        it.json as JsonObject
    }

    private fun JsonObject.body() = toString().toRequestBody(JSON)
    private fun String.url() = URLEncoder.encode(this, "UTF-8").replace("+", "%20")

    private companion object {
        val JSON = "application/json".toMediaType()
        val EMPTY = ByteArray(0).toRequestBody(null)
    }
}
