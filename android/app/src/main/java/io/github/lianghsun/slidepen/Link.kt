package io.github.lianghsun.slidepen

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.util.Log
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Connection to the Mac. Tries USB first (127.0.0.1:7788, forwarded by `adb reverse`), then
 * Wi‑Fi if paired (Bonjour `_slidepen._tcp`, encrypted with the pairing key). See PROTOCOL.md.
 */
class Link(
    private val ctx: Context,
    private val onFrame: (Bitmap) -> Unit,
    private val onClear: () -> Unit,
    private val onState: (String?) -> Unit,          // "USB" / "Wi‑Fi" / null
    private val onPaired: (PairInfo) -> Unit,
    private val onMode: (Boolean) -> Unit = {},      // true = drawing-tablet mode
) {
    private val queue = LinkedBlockingQueue<ByteArray>()
    @Volatile private var running = true
    @Volatile private var socket: Socket? = null
    @Volatile var pair: PairInfo? = PairInfo.load(ctx)
        private set
    private val discovered = ConcurrentHashMap<String, InetSocketAddress>()
    private var nsd: NsdManager? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null

    fun setPairing(p: PairInfo?) {
        PairInfo.save(ctx, p); pair = p
        if (p != null) onPaired(p)
        runCatching { socket?.close() }   // reconnect with the new pairing
    }

    /** Stop for good (activity destroyed). Otherwise two links fight and kick each other off. */
    fun stop() {
        running = false
        runCatching { socket?.close() }
        runCatching { discoveryListener?.let { nsd?.stopServiceDiscovery(it) } }
    }

    fun start() {
        startDiscovery()
        thread(name = "slidepen-link", isDaemon = true) {
            while (running) {
                if (!session(InetSocketAddress("127.0.0.1", 7788), secure = false)) {
                    val p = pair
                    if (p != null) {
                        val candidates = LinkedHashSet<InetSocketAddress>()
                        candidates += discovered.values
                        p.hosts.forEach { candidates += InetSocketAddress(it, p.port) }
                        for (addr in candidates) { if (!running || session(addr, secure = true)) break }
                    }
                }
                if (running) Thread.sleep(800)
            }
        }
    }

    /** Runs one connection until it drops. Returns true if it got as far as talking to the Mac. */
    private fun session(addr: InetSocketAddress, secure: Boolean): Boolean {
        var talked = false
        try {
            Socket().also { socket = it }.use { s ->
                s.tcpNoDelay = true
                s.connect(addr, if (secure) 1500 else 600)
                // The Mac greets immediately and then pings every second. If nothing arrives for a
                // few seconds (adb forwarding to nothing, or a Wi‑Fi link that died silently), reconnect.
                s.soTimeout = 3000
                val out = DataOutputStream(s.getOutputStream().buffered())
                val inp = DataInputStream(s.getInputStream().buffered())
                var sendKey: ByteArray? = null
                var recvKey: ByteArray? = null
                if (secure) {
                    val p = pair ?: return false
                    val saltT = SessionCrypto.salt()
                    out.write("SPW1".toByteArray()); out.write(p.pairId); out.write(saltT); out.flush()
                    val saltM = ByteArray(16); inp.readFully(saltM)
                    sendKey = SessionCrypto.hkdf(p.key, saltT + saltM, "slidepen t2m")
                    recvKey = SessionCrypto.hkdf(p.key, saltT + saltM, "slidepen m2t")
                }
                val sk = sendKey
                val rk = recvKey
                queue.clear()
                thread(name = "slidepen-writer", isDaemon = true) {
                    var ctr = 0L
                    try {
                        while (!s.isClosed) {
                            // nothing to send for a second → PING, so the Mac knows we're alive
                            var msg = queue.poll(1000, TimeUnit.MILLISECONDS) ?: byteArrayOf(8, 0, 0, 0, 0)
                            while (true) {
                                if (sk != null) {
                                    val rec = SessionCrypto.seal(sk, ctr++, msg)
                                    out.writeInt(rec.size); out.write(rec)
                                } else out.write(msg)
                                msg = queue.poll() ?: break
                            }
                            out.flush()
                        }
                    } catch (e: Exception) { runCatching { s.close() } }
                }
                var rctr = 0L
                while (running) {
                    val frame: ByteArray = if (rk != null) {
                        val len = inp.readInt()
                        require(len in 28..(16 shl 20)) { "bad record length" }
                        val rec = ByteArray(len); inp.readFully(rec)
                        SessionCrypto.open(rk, rctr++, rec)
                    } else {
                        val type = inp.readUnsignedByte(); val len = inp.readInt()
                        val buf = ByteArray(5 + len); buf[0] = type.toByte()
                        ByteBuffer.wrap(buf, 1, 4).putInt(len); inp.readFully(buf, 5, len); buf
                    }
                    if (!talked) { talked = true; s.soTimeout = 4000; onState(if (secure) "Wi‑Fi" else "USB") }
                    when (frame[0].toInt() and 0xff) {
                        20 -> BitmapFactory.decodeByteArray(frame, 5, frame.size - 5)?.let(onFrame)
                        5 -> onClear()
                        24 -> onMode(frame.size > 5 && frame[5].toInt() != 0)
                        22 -> PairInfo.parse(String(frame, 5, frame.size - 5))?.let { p ->
                            val cur = pair
                            if (cur == null || !cur.key.contentEquals(p.key) || cur.hosts != p.hosts) {
                                PairInfo.save(ctx, p); pair = p; onPaired(p)
                            }
                        }
                    }
                }
            }
        } catch (e: Exception) {
            if (talked || secure) Log.w("SlidePen", "link ${if (talked) "dropped" else "failed"} (${if (secure) "wifi $addr" else "usb"}): $e")
        }
        if (talked && running) onState(null)
        return talked
    }

    // ---- Bonjour discovery of Macs on the LAN ----
    private val resolveQueue = LinkedBlockingQueue<NsdServiceInfo>()

    private fun startDiscovery() {
        val m = ctx.getSystemService(Context.NSD_SERVICE) as NsdManager
        nsd = m
        val l = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) { resolveQueue.offer(info) }
            override fun onServiceLost(info: NsdServiceInfo) { discovered.remove(info.serviceName) }
            override fun onDiscoveryStarted(t: String) {}
            override fun onDiscoveryStopped(t: String) {}
            override fun onStartDiscoveryFailed(t: String, e: Int) { Log.w("SlidePen", "nsd start failed $e") }
            override fun onStopDiscoveryFailed(t: String, e: Int) {}
        }
        discoveryListener = l
        runCatching { m.discoverServices("_slidepen._tcp", NsdManager.PROTOCOL_DNS_SD, l) }
        // NsdManager resolves one service at a time, so do it from a single thread.
        thread(name = "slidepen-nsd", isDaemon = true) {
            while (running) {
                val info = resolveQueue.poll(1, TimeUnit.SECONDS) ?: continue
                val done = java.util.concurrent.CountDownLatch(1)
                @Suppress("DEPRECATION")
                m.resolveService(info, object : NsdManager.ResolveListener {
                    override fun onServiceResolved(r: NsdServiceInfo) {
                        @Suppress("DEPRECATION")
                        r.host?.let { discovered[r.serviceName] = InetSocketAddress(it, r.port) }
                        done.countDown()
                    }
                    override fun onResolveFailed(r: NsdServiceInfo, e: Int) { done.countDown() }
                })
                done.await(5, TimeUnit.SECONDS)
            }
        }
    }

    // ---- outgoing messages ----
    private fun frame(type: Int, payloadSize: Int, fill: ByteBuffer.() -> Unit) {
        val bb = ByteBuffer.allocate(5 + payloadSize)
        bb.put(type.toByte()); bb.putInt(payloadSize); bb.fill()
        queue.offer(bb.array())
    }

    fun begin(id: Int, color: Int, width: Float, x: Float, y: Float, p: Float) =
        frame(1, 24) { putInt(id); putInt(color); putFloat(width); putFloat(x); putFloat(y); putFloat(p) }
    fun point(id: Int, x: Float, y: Float, p: Float) =
        frame(2, 16) { putInt(id); putFloat(x); putFloat(y); putFloat(p) }
    fun end(id: Int) = frame(3, 4) { putInt(id) }
    fun erase(id: Int) = frame(4, 4) { putInt(id) }
    fun clear() = frame(5, 0) {}
    fun hover(x: Float, y: Float) = frame(6, 8) { putFloat(x); putFloat(y) }
    fun key(next: Boolean) = frame(7, 4) { putInt(if (next) 1 else 0) }
}
