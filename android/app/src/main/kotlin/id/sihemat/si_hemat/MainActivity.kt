package id.sihemat.si_hemat

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.rendering.ImageType
import com.tom_roush.pdfbox.rendering.PDFRenderer
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private val pdfChannelName = "id.sihemat/pdf_renderer"
    private val voiceChannelName = "id.sihemat/voice_input"
    private val keepAwakeChannelName = "id.sihemat/keep_awake"
    private val reqRecordAudio = 4102
    private val reqSpeechIntent = 4103

    private val pdfExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var pdfBoxReady = false

    private var voiceChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingVoiceLocale: String = "id-ID"
    private var pendingVoiceStartResult: MethodChannel.Result? = null

    private fun ensurePdfBoxInitialized() {
        if (!pdfBoxReady) {
            PDFBoxResourceLoader.init(applicationContext)
            pdfBoxReady = true
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        setupPdfChannel(flutterEngine)
        setupVoiceChannel(flutterEngine)
        setupKeepAwakeChannel(flutterEngine)
    }

    private fun setupKeepAwakeChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, keepAwakeChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val title = call.argument<String>("title")
                            ?: "Si-Hemat sedang memproses AI"
                        val text = call.argument<String>("text")
                            ?: "Proses tetap berjalan walau layar dimatikan..."
                        val keepScreenOn = call.argument<Boolean>("keepScreenOn") ?: true
                        val useForegroundService =
                            call.argument<Boolean>("useForegroundService") ?: true
                        mainHandler.post {
                            if (keepScreenOn) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            if (useForegroundService) {
                                try {
                                    val intent = Intent(this, ImportKeepAliveService::class.java).apply {
                                        action = ImportKeepAliveService.ACTION_START
                                        putExtra(ImportKeepAliveService.EXTRA_TITLE, title)
                                        putExtra(ImportKeepAliveService.EXTRA_TEXT, text)
                                    }
                                    ContextCompat.startForegroundService(this, intent)
                                } catch (_: Exception) {
                                    // FLAG_KEEP_SCREEN_ON still protects active screen even if FGS blocked
                                }
                            }
                            result.success(true)
                        }
                    }

                    "update" -> {
                        val title = call.argument<String>("title")
                        val text = call.argument<String>("text") ?: ""
                        mainHandler.post {
                            if (ImportKeepAliveService.isRunning) {
                                try {
                                    val intent = Intent(this, ImportKeepAliveService::class.java).apply {
                                        action = ImportKeepAliveService.ACTION_UPDATE
                                        if (!title.isNullOrBlank()) {
                                            putExtra(ImportKeepAliveService.EXTRA_TITLE, title)
                                        }
                                        putExtra(ImportKeepAliveService.EXTRA_TEXT, text)
                                    }
                                    startService(intent)
                                } catch (_: Exception) {
                                }
                            }
                            result.success(true)
                        }
                    }

                    "stop" -> {
                        mainHandler.post {
                            stopKeepAwakeInternal()
                            result.success(true)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun stopKeepAwakeInternal() {
        try {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } catch (_: Exception) {
        }
        if (ImportKeepAliveService.isRunning) {
            try {
                val intent = Intent(this, ImportKeepAliveService::class.java).apply {
                    action = ImportKeepAliveService.ACTION_STOP
                }
                startService(intent)
            } catch (_: Exception) {
                try {
                    stopService(Intent(this, ImportKeepAliveService::class.java))
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun setupPdfChannel(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pdfChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "inspectPdf" -> {
                        val path = call.argument<String>("path")
                        val password = call.argument<String>("password") ?: ""
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "Path file PDF kosong.", null)
                            return@setMethodCallHandler
                        }
                        pdfExecutor.execute {
                            try {
                                ensurePdfBoxInitialized()
                                val file = File(path)
                                PDDocument.load(file, password).use { doc ->
                                    val count = doc.numberOfPages
                                    mainHandler.post {
                                        result.success(mapOf("pageCount" to count))
                                    }
                                }
                            } catch (e: InvalidPasswordException) {
                                mainHandler.post {
                                    result.error(
                                        "INVALID_PASSWORD",
                                        "File PDF memerlukan password yang benar.",
                                        null,
                                    )
                                }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "PDF_ERROR",
                                        e.message ?: "Gagal membuka file PDF.",
                                        null,
                                    )
                                }
                            }
                        }
                    }

                    "renderPage" -> {
                        val path = call.argument<String>("path")
                        val password = call.argument<String>("password") ?: ""
                        val pageIndex = call.argument<Int>("pageIndex") ?: 0
                        val dpi = (call.argument<Number>("dpi")?.toFloat() ?: 150f)
                            .coerceIn(72f, 220f)
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "Path file PDF kosong.", null)
                            return@setMethodCallHandler
                        }
                        pdfExecutor.execute {
                            try {
                                ensurePdfBoxInitialized()
                                val file = File(path)
                                PDDocument.load(file, password).use { doc ->
                                    if (pageIndex < 0 || pageIndex >= doc.numberOfPages) {
                                        mainHandler.post {
                                            result.error(
                                                "OUT_OF_RANGE",
                                                "Indeks halaman PDF tidak valid.",
                                                null,
                                            )
                                        }
                                        return@execute
                                    }
                                    val renderer = PDFRenderer(doc)
                                    val bitmap = renderer.renderImageWithDPI(
                                        pageIndex,
                                        dpi,
                                        ImageType.RGB,
                                    )
                                    val jpegBytes = try {
                                        val baos = ByteArrayOutputStream()
                                        bitmap.compress(
                                            Bitmap.CompressFormat.JPEG,
                                            86,
                                            baos,
                                        )
                                        baos.toByteArray()
                                    } finally {
                                        bitmap.recycle()
                                    }
                                    mainHandler.post {
                                        result.success(jpegBytes)
                                    }
                                }
                            } catch (e: InvalidPasswordException) {
                                mainHandler.post {
                                    result.error(
                                        "INVALID_PASSWORD",
                                        "Password PDF salah.",
                                        null,
                                    )
                                }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "PDF_RENDER_ERROR",
                                        e.message ?: "Gagal merender halaman PDF.",
                                        null,
                                    )
                                }
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun setupVoiceChannel(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, voiceChannelName)
        voiceChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "isAvailable" -> {
                    result.success(isSpeechAvailable())
                }

                "startListening" -> {
                    val locale = call.argument<String>("locale") ?: "id-ID"
                    pendingVoiceLocale = locale
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.RECORD_AUDIO,
                    ) == PackageManager.PERMISSION_GRANTED
                    if (!granted) {
                        pendingVoiceStartResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            reqRecordAudio,
                        )
                        return@setMethodCallHandler
                    }
                    startSpeechRecognition(locale, result)
                }

                "stopListening" -> {
                    mainHandler.post {
                        try {
                            speechRecognizer?.stopListening()
                        } catch (_: Exception) {
                        }
                        result.success(true)
                    }
                }

                "cancelListening" -> {
                    mainHandler.post {
                        try {
                            speechRecognizer?.cancel()
                        } catch (_: Exception) {
                        }
                        voiceChannel?.invokeMethod("onState", "idle")
                        result.success(true)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun isSpeechAvailable(): Boolean {
        if (SpeechRecognizer.isRecognitionAvailable(this)) return true
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        return intent.resolveActivity(packageManager) != null
    }

    private fun startSpeechRecognition(locale: String, result: MethodChannel.Result) {
        mainHandler.post {
            if (SpeechRecognizer.isRecognitionAvailable(this)) {
                try {
                    speechRecognizer?.destroy()
                    val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
                    speechRecognizer = recognizer
                    recognizer.setRecognitionListener(object : RecognitionListener {
                        override fun onReadyForSpeech(params: Bundle?) {
                            voiceChannel?.invokeMethod("onState", "listening")
                        }

                        override fun onBeginningOfSpeech() {}

                        override fun onRmsChanged(rmsdB: Float) {
                            voiceChannel?.invokeMethod("onRms", rmsdB.toDouble())
                        }

                        override fun onBufferReceived(buffer: ByteArray?) {}

                        override fun onEndOfSpeech() {
                            voiceChannel?.invokeMethod("onState", "processing")
                        }

                        override fun onError(error: Int) {
                            voiceChannel?.invokeMethod("onState", "idle")
                            val message = mapSpeechError(error)
                            voiceChannel?.invokeMethod(
                                "onError",
                                mapOf("code" to error, "message" to message),
                            )
                        }

                        override fun onResults(results: Bundle?) {
                            val matches = results
                                ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            val text = matches?.firstOrNull()?.trim().orEmpty()
                            voiceChannel?.invokeMethod("onState", "idle")
                            if (text.isNotEmpty()) {
                                voiceChannel?.invokeMethod("onResult", text)
                            }
                        }

                        override fun onPartialResults(partialResults: Bundle?) {
                            val matches = partialResults
                                ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            val text = matches?.firstOrNull()?.trim().orEmpty()
                            if (text.isNotEmpty()) {
                                voiceChannel?.invokeMethod("onPartial", text)
                            }
                        }

                        override fun onEvent(eventType: Int, params: Bundle?) {}
                    })

                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                        putExtra(
                            RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                            RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                        )
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                        putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
                        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                        putExtra(
                            RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS,
                            2200L,
                        )
                    }
                    recognizer.startListening(intent)
                    result.success("inline")
                    return@post
                } catch (_: Exception) {
                    // Fall through to system speech dialog fallback
                }
            }

            // Fallback: system speech recognition dialog (for devices without inline service)
            val dialogIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                )
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                putExtra(RecognizerIntent.EXTRA_PROMPT, "Ucapkan transaksi atau pertanyaan Anda...")
            }
            if (dialogIntent.resolveActivity(packageManager) != null) {
                @Suppress("DEPRECATION")
                startActivityForResult(dialogIntent, reqSpeechIntent)
                result.success("dialog")
            } else {
                result.error(
                    "SPEECH_UNAVAILABLE",
                    "Layanan pengenalan suara (Google Speech Services) tidak tersedia di perangkat ini.",
                    null,
                )
            }
        }
    }

    private fun mapSpeechError(error: Int): String {
        return when (error) {
            SpeechRecognizer.ERROR_AUDIO -> "Gagal merekam audio dari mikrofon."
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                "Izin mikrofon belum diaktifkan untuk Si-Hemat."
            SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
                "Koneksi internet dibutuhkan untuk pengenalan suara."
            SpeechRecognizer.ERROR_NO_MATCH ->
                "Suara belum terdengar jelas. Coba ucapkan lagi lebih dekat ke mikrofon."
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY ->
                "Layanan suara sedang sibuk, coba sebentar lagi."
            SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
                "Tidak ada suara terdeteksi. Ketuk ikon mikrofon lalu langsung bicara."
            else -> "Gagal mengenali suara (kode $error)."
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqRecordAudio) {
            val pending = pendingVoiceStartResult
            pendingVoiceStartResult = null
            if (pending != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    startSpeechRecognition(pendingVoiceLocale, pending)
                } else {
                    pending.error(
                        "PERMISSION_DENIED",
                        "Izin mikrofon ditolak. Aktifkan izin Mikrofon untuk Si-Hemat di Setelan Aplikasi HP.",
                        null,
                    )
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == reqSpeechIntent) {
            voiceChannel?.invokeMethod("onState", "idle")
            if (resultCode == Activity.RESULT_OK && data != null) {
                val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                val text = matches?.firstOrNull()?.trim().orEmpty()
                if (text.isNotEmpty()) {
                    voiceChannel?.invokeMethod("onResult", text)
                }
            }
        }
    }

    override fun onDestroy() {
        stopKeepAwakeInternal()
        try {
            speechRecognizer?.destroy()
        } catch (_: Exception) {
        }
        speechRecognizer = null
        pdfExecutor.shutdownNow()
        super.onDestroy()
    }
}
