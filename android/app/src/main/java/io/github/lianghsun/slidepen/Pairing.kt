package io.github.lianghsun.slidepen

import android.content.Context
import android.util.Base64
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** What the Mac hands us (over USB, or in its QR code) so we can connect over Wi‑Fi. */
data class PairInfo(val name: String, val key: ByteArray, val hosts: List<String>, val port: Int) {
    val pairId: ByteArray get() = MessageDigest.getInstance("SHA-256").digest(key).copyOf(8)

    fun toJson(): String = JSONObject()
        .put("v", 1).put("name", name).put("port", port)
        .put("key", Base64.encodeToString(key, Base64.NO_WRAP))
        .put("hosts", org.json.JSONArray(hosts)).toString()

    companion object {
        private const val PREFS = "slidepen"

        fun parse(text: String): PairInfo? = runCatching {
            val o = JSONObject(text.removePrefix("slidepen:"))
            val key = Base64.decode(o.getString("key"), Base64.DEFAULT)
            require(key.size == 32)
            val hosts = o.optJSONArray("hosts")?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList()
            PairInfo(o.optString("name", "Mac"), key, hosts, o.optInt("port", 7789))
        }.getOrNull()

        fun load(ctx: Context): PairInfo? =
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("pair", null)?.let(::parse)

        fun save(ctx: Context, p: PairInfo?) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().apply {
                if (p == null) remove("pair") else putString("pair", p.toJson())
            }.apply()
        }
    }
}

/** Per-session AES-256-GCM, keys derived with HKDF-SHA256 from the pairing key and both salts. */
object SessionCrypto {
    private val rng = SecureRandom()
    fun salt(): ByteArray = ByteArray(16).also(rng::nextBytes)

    fun hkdf(ikm: ByteArray, salt: ByteArray, info: String): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(salt, "HmacSHA256"))
        val prk = mac.doFinal(ikm)
        mac.init(SecretKeySpec(prk, "HmacSHA256"))
        mac.update(info.toByteArray()); mac.update(1)
        return mac.doFinal()   // 32 bytes = one HKDF block
    }

    fun nonce(ctr: Long): ByteArray = ByteArray(12).also { n -> for (i in 0 until 8) n[4 + i] = (ctr ushr (56 - 8 * i)).toByte() }

    /** Returns nonce | ciphertext | tag (same layout as CryptoKit's `combined`). */
    fun seal(key: ByteArray, ctr: Long, plain: ByteArray): ByteArray {
        val n = nonce(ctr)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, n))
        return n + c.doFinal(plain)
    }

    fun open(key: ByteArray, ctr: Long, rec: ByteArray): ByteArray {
        val n = rec.copyOfRange(0, 12)
        require(n.contentEquals(nonce(ctr))) { "unexpected nonce" }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, n))
        return c.doFinal(rec, 12, rec.size - 12)
    }
}
