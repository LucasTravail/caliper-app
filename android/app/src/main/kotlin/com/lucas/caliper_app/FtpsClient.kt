package com.lucas.caliper_app

import android.util.Log
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

/** The server answered with a code that means a refusal (the code is the FTP reply code). */
class FtpError(val code: Int, message: String) : IOException(message)

/**
 * A client for the FTPS server of a Bambu Lab printer: implicit TLS on port 990 from the first byte.
 *
 * The printer insists that the data connection REUSES the TLS session of the control connection ("522 SSL connection failed:
 * session reuse required"). The Dart sockets cannot do that; Java can: sessions are cached by the (host, port) a socket is created
 * for, so the data socket is declared for the control connection's host and port, and the handshake resumes the session. TLS 1.2
 * is forced because the printer's server does not handle the session tickets of TLS 1.3 for this check.
 *
 * The printer's certificate is its own, so it is accepted as is (the link stays on the home network).
 */
class FtpsClient(private val host: String, private val port: Int = 990) : Closeable {
    private val trustAll = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>?, authType: String?) {}
        override fun checkServerTrusted(chain: Array<X509Certificate>?, authType: String?) {}
        override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
    }

    private val factory: SSLSocketFactory =
        SSLContext.getInstance("TLSv1.2").apply { init(null, arrayOf<TrustManager>(trustAll), null) }.socketFactory

    private var control: SSLSocket? = null
    private lateinit var input: BufferedReader
    private lateinit var output: OutputStream

    private fun log(m: String) = Log.i("FTPS", m)

    private fun hex(b: ByteArray?): String = b?.joinToString("") { "%02x".format(it) }?.take(16) ?: "-"

    /**
     * The name the sockets are declared for. It only serves to find a session in the cache (the TCP connection is made to [host] by
     * hand), and Android does not cache sessions for an address written as digits, so a plain name stands in for it.
     */
    private val sessionName: String = if (Regex("^[0-9.]+$").matches(host)) "printer.local" else host

    private fun secure(raw: Socket): SSLSocket {
        // declared for the control connection's name and port, so that the session is found in the cache and resumed
        val s = factory.createSocket(raw, sessionName, port, true) as SSLSocket
        s.useClientMode = true
        s.enabledProtocols = arrayOf("TLSv1.2")
        s.soTimeout = 20000
        s.startHandshake()
        return s
    }

    /** Reads one reply: its code and its text (a reply of several lines ends with "NNN text"). */
    private fun reply(): Pair<Int, String> {
        val first = input.readLine() ?: throw IOException("connexion fermee par l'imprimante")
        val code = first.take(3).toIntOrNull() ?: throw IOException("reponse inattendue : $first")
        var text = first.drop(4)
        if (first.length > 3 && first[3] == '-') {
            while (true) {
                val l = input.readLine() ?: break
                if (l.startsWith("$code ")) {
                    text = l.drop(4)
                    break
                }
            }
        }
        log("<- $code $text")
        return code to text
    }

    private fun cmd(line: String, shown: String = line): Pair<Int, String> {
        log("-> $shown")
        output.write("$line\r\n".toByteArray(Charsets.UTF_8))
        output.flush()
        return reply()
    }

    private fun expect(r: Pair<Int, String>, vararg codes: Int): Pair<Int, String> {
        if (r.first !in codes) throw FtpError(r.first, r.second)
        return r
    }

    fun connect(user: String, password: String) {
        val raw = Socket()
        raw.connect(InetSocketAddress(host, port), 15000)
        val c = secure(raw)
        control = c
        input = BufferedReader(InputStreamReader(c.inputStream, Charsets.UTF_8))
        output = c.outputStream
        log("control TLS ok, protocol ${c.session.protocol}, session ${hex(c.session.id)}, suite ${c.session.cipherSuite}, peer ${c.session.peerHost}:${c.session.peerPort}")
        expect(reply(), 220)
        var r = cmd("USER $user")
        if (r.first == 331) r = cmd("PASS $password", "PASS ********")
        expect(r, 230)
        expect(cmd("PBSZ 0"), 200)
        expect(cmd("PROT P"), 200)
        expect(cmd("TYPE I"), 200)
    }

    /** Opens the passive data connection for [command] and returns it once the printer has accepted the command and the handshake is done. */
    private fun openData(command: String): SSLSocket {
        val pasv = expect(cmd("PASV"), 227)
        val m = Regex("(\\d+),(\\d+),(\\d+),(\\d+),(\\d+),(\\d+)").find(pasv.second)
            ?: throw IOException("reponse PASV illisible : ${pasv.second}")
        val dataPort = m.groupValues[5].toInt() * 256 + m.groupValues[6].toInt()
        // the data socket tells the TLS layer that it talks to the control port: that is the key under which the session is cached,
        // and the printer wants the session of the control connection to be reused on this one
        val raw = object : Socket() {
            override fun getPort(): Int = this@FtpsClient.port
        }
        raw.connect(InetSocketAddress(host, dataPort), 15000)
        try {
            // the command first, then the handshake: the server only starts its side once it has the command
            expect(cmd(command), 125, 150)
            val data = secure(raw)
            val same = control?.session?.id?.contentEquals(data.session.id) == true
            log("data TLS ok, protocol ${data.session.protocol}, session ${hex(data.session.id)}, same as control: $same, peer ${data.session.peerHost}:${data.session.peerPort}")
            return data
        } catch (e: Exception) {
            raw.close()
            throw e
        }
    }

    fun upload(name: String, bytes: ByteArray, progress: (Int) -> Unit) {
        val data = openData("STOR $name")
        try {
            val out = data.outputStream
            var sent = 0
            while (sent < bytes.size) {
                val n = minOf(16384, bytes.size - sent)
                out.write(bytes, sent, n)
                sent += n
                progress(sent)
            }
            out.flush()
        } finally {
            data.close()
        }
        control?.soTimeout = 30000
        expect(reply(), 226, 250)
    }

    fun list(path: String): List<String> {
        val data = openData(if (path.isEmpty()) "LIST" else "LIST $path")
        val buf = ByteArrayOutputStream()
        try {
            val chunk = ByteArray(4096)
            while (true) {
                val n = data.inputStream.read(chunk)
                if (n < 0) break
                buf.write(chunk, 0, n)
            }
        } finally {
            data.close()
        }
        expect(reply(), 226, 250)
        return buf.toString("UTF-8").split("\r\n", "\n").filter { it.isNotBlank() }
    }

    fun delete(name: String): Boolean = cmd("DELE $name").first == 250

    override fun close() {
        try {
            if (control != null) cmd("QUIT")
        } catch (_: Exception) {
        }
        try {
            control?.close()
        } catch (_: Exception) {
        }
    }
}
