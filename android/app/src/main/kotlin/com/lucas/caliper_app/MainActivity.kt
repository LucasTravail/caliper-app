package com.lucas.caliper_app

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val pool = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // file transfers to a Bambu Lab printer: FTPS with TLS session reuse, which Dart cannot do
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "linea/ftps")
        channel.setMethodCallHandler { call, result ->
            val host = call.argument<String>("host")
            val password = call.argument<String>("password")
            if (host == null || password == null) {
                result.error("args", "host or password missing", null)
                return@setMethodCallHandler
            }
            val port = call.argument<Int>("port") ?: 990
            val user = call.argument<String>("user") ?: "bblp"
            pool.execute {
                try {
                    FtpsClient(host, port).use { c ->
                        c.connect(user, password)
                        when (call.method) {
                            "upload" -> {
                                val name = call.argument<String>("name")!!
                                val bytes = call.argument<ByteArray>("bytes")!!
                                var last = 0L
                                c.upload(name, bytes) { sent ->
                                    // not on every chunk: a few updates a second are plenty
                                    val now = System.currentTimeMillis()
                                    if (now - last > 120 || sent == bytes.size) {
                                        last = now
                                        main.post {
                                            channel.invokeMethod("progress", mapOf("sent" to sent, "total" to bytes.size))
                                        }
                                    }
                                }
                                main.post { result.success(true) }
                            }
                            "list" -> {
                                val lines = c.list(call.argument<String>("path") ?: "")
                                main.post { result.success(lines) }
                            }
                            "delete" -> {
                                val ok = c.delete(call.argument<String>("name")!!)
                                main.post { result.success(ok) }
                            }
                            else -> main.post { result.notImplemented() }
                        }
                    }
                } catch (e: FtpError) {
                    main.post { result.error("ftp_${e.code}", e.message, null) }
                } catch (e: Exception) {
                    main.post { result.error("io", "${e.javaClass.simpleName}: ${e.message}", null) }
                }
            }
        }
    }
}
