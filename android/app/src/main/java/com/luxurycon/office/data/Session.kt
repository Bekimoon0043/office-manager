package com.luxurycon.office.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject

data class Session(val access: String, val refresh: String, val expiresAt: Long, val userId: String, val email: String) {
    fun encode() = json("access" to access, "refresh" to refresh, "expires" to expiresAt, "user" to userId, "email" to email).toString()
    override fun toString() = "Session($userId)" // never the tokens

    companion object {
        fun decode(text: String): Session? = runCatching {
            val o = AppJson.parseToJsonElement(text).jsonObject
            Session(o.str("access")!!, o.str("refresh")!!, o.num("expires")!!.toLong(), o.str("user")!!, o.str("email").orEmpty())
        }.getOrNull()

        /** The answer of the sign-in service. */
        fun from(o: JsonObject): Session? {
            val user = o.obj("user") ?: return null
            // counted on the clock of this phone, which may be wrong
            val expires = o.num("expires_in")?.let { System.currentTimeMillis() / 1000 + it.toLong() } ?: o.num("expires_at")?.toLong() ?: return null
            return Session(o.str("access_token") ?: return null, o.str("refresh_token") ?: return null, expires, user.str("id") ?: return null, user.str("email").orEmpty())
        }
    }
}

interface SessionStore {
    fun read(): Session?
    fun write(session: Session?)
}

/** Keeps the session encrypted with a key that never leaves the secure hardware of the phone. */
class KeystoreSessionStore(context: Context) : SessionStore {
    private val prefs = context.getSharedPreferences("session", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build(),
            )
        }.generateKey()
    }

    override fun read(): Session? = runCatching {
        val (iv, body) = prefs.getString(NAME, null)!!.split(":").map { Base64.decode(it, Base64.NO_WRAP) }
        val cipher = Cipher.getInstance(MODE).apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv)) }
        Session.decode(String(cipher.doFinal(body)))
    }.getOrNull()

    override fun write(session: Session?) {
        if (session == null) return prefs.edit().remove(NAME).apply()
        // without the secure key the person signs in again next time; the session is never stored in the clear
        runCatching {
            val cipher = Cipher.getInstance(MODE).apply { init(Cipher.ENCRYPT_MODE, key()) }
            val text = listOf(cipher.iv, cipher.doFinal(session.encode().toByteArray())).joinToString(":") { Base64.encodeToString(it, Base64.NO_WRAP) }
            prefs.edit().putString(NAME, text).apply()
        }.onFailure { prefs.edit().remove(NAME).apply() }
    }

    private companion object {
        const val ALIAS = "luxurycon-session"
        const val NAME = "session"
        const val MODE = "AES/GCM/NoPadding"
    }
}
