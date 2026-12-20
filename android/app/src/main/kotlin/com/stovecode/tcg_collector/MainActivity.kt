package com.stovecode.tcg_collector

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    // Texterkennung für den Scan: zwei Erkenner mit je eigenem Thread. So
    // laufen die beiden Lesedurchgänge eines Kamerabilds (ganzes Bild und
    // vergrößerter Ausschnitt mit der kleinen Schrift) gleichzeitig statt
    // nacheinander. Über das ML-Kit-Plugin teilen sich alle Aufrufe einen
    // einzigen Thread.
    private val readers = arrayOfNulls<TextRecognizer>(2)
    private val readerThreads = arrayOfNulls<ExecutorService>(2)

    private fun reader(slot: Int): TextRecognizer {
        readers[slot]?.let { return it }
        val thread = Executors.newSingleThreadExecutor()
        val created = TextRecognition.getClient(TextRecognizerOptions.Builder().setExecutor(thread).build())
        readerThreads[slot] = thread
        readers[slot] = created
        return created
    }

    private fun closeReaders() {
        for (i in readers.indices) {
            readers[i]?.close()
            readers[i] = null
            readerThreads[i]?.shutdown()
            readerThreads[i] = null
        }
    }

    override fun onDestroy() {
        closeReaders()
        super.onDestroy()
    }

    // Dateien, die von außen an die App gehen: Wer eine geteilte Sammlung
    // (eine HTML-Datei) antippt und unter „Öffnen mit“ Deckfux wählt, landet
    // hier. Die Adresse der Datei wartet, bis Flutter mit „wartend“ nach ihr
    // fragt (Kanal tcg_collector/datei, lib/share/incoming_file.dart): Dann
    // wird sie in den Zwischenspeicher der App kopiert, und Flutter bekommt
    // den Pfad. Kommt eine Datei, während die App läuft, sagt „neu“ Bescheid.
    private val waitingFiles = ArrayList<Uri>()
    private var fileChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) takeFile(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        takeFile(intent)
    }

    private fun takeFile(intent: Intent?) {
        // Aus der Liste der letzten Apps zurückgeholt: Die Datei von damals
        // wird nicht noch einmal geöffnet.
        if (intent == null || (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val uri: Uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            else -> null
        } ?: return
        waitingFiles.add(uri)
        fileChannel?.invokeMethod("neu", null)
    }

    // Mehr als 64 MB liest die App nicht ein: Jede HTML-Datei lässt sich mit
    // Deckfux öffnen, eine geteilte Sammlung mit Bildern hat wenige Megabyte.
    private fun copyIncoming(uri: Uri): String? {
        val target = File(File(cacheDir, "eingang").apply { mkdirs() }, UUID.randomUUID().toString() + ".html")
        return try {
            val input = contentResolver.openInputStream(uri) ?: return null
            var total = 0L
            input.use { source ->
                target.outputStream().use { sink ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = source.read(buffer)
                        if (n < 0) break
                        total += n
                        if (total > 64L * 1024 * 1024) throw IllegalStateException("zu groß")
                        sink.write(buffer, 0, n)
                    }
                }
            }
            target.absolutePath
        } catch (e: Exception) {
            target.delete()
            null
        }
    }

    // Kennwerte einer Kamera, aus denen die App den Zoom für den Scan
    // berechnet: Brennweite und Sensorgröße (Bildwinkel) und die
    // Naheinstellgrenze in Dioptrien (10 heißt: scharf ab 10 cm).
    private fun facts(c: CameraCharacteristics): HashMap<String, Any?> {
        val size = c.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
        return hashMapOf(
            "brennweite" to c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()?.toDouble(),
            "sensorBreite" to size?.width?.toDouble(),
            "sensorHoehe" to size?.height?.toDouble(),
            "nahDioptrien" to c.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)?.toDouble(),
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        fileChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tcg_collector/datei").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "wartend") {
                    val files = ArrayList(waitingFiles)
                    waitingFiles.clear()
                    if (files.isEmpty()) {
                        result.success(ArrayList<String>())
                    } else {
                        // Kopiert wird abseits des Haupt-Threads; die Antwort
                        // kommt, wenn alle Dateien liegen.
                        Thread {
                            val paths = ArrayList<String>()
                            for (file in files) copyIncoming(file)?.let { paths.add(it) }
                            runOnUiThread { result.success(paths) }
                        }.start()
                    }
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tcg_collector/lesen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Liest ein NV21-Bild und gibt nur die Zeilen zurück: Text
                    // und Rechteck im aufrechten Bild, je Zeile fünf Werte.
                    "lesen" -> {
                        try {
                            val bytes = call.argument<ByteArray>("bytes")!!
                            val width = call.argument<Int>("breite")!!
                            val height = call.argument<Int>("hoehe")!!
                            val rotation = call.argument<Int>("drehung") ?: 0
                            val slot = (call.argument<Int>("kanal") ?: 0).coerceIn(0, readers.size - 1)
                            val image = InputImage.fromByteArray(bytes, width, height, rotation, InputImage.IMAGE_FORMAT_NV21)
                            reader(slot).process(image)
                                .addOnSuccessListener { text ->
                                    val lines = ArrayList<Any>()
                                    for (block in text.textBlocks) {
                                        for (line in block.lines) {
                                            val box = line.boundingBox ?: continue
                                            lines.add(line.text)
                                            lines.add(box.left)
                                            lines.add(box.top)
                                            lines.add(box.right)
                                            lines.add(box.bottom)
                                        }
                                    }
                                    result.success(lines)
                                }
                                .addOnFailureListener { e -> result.error("lesen", e.message, null) }
                        } catch (e: Exception) {
                            result.error("lesen", e.message, null)
                        }
                    }
                    "schliessen" -> {
                        closeReaders()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Lange Downloads der Kartendaten: Solange einer läuft, bleibt der
        // Bildschirm an. Sonst geht das Handy schlafen und der Download bricht ab.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tcg_collector/wach")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    // Hält die App den Bildschirm gerade an? Für die Prüfung am Gerät.
                    "wach" -> result.success(
                        (window.attributes.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) != 0
                    )
                    // Läuft der Energiesparmodus? Für die Aufzeichnung des Wachhaltens.
                    "sparmodus" -> result.success(
                        (getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode
                    )
                    // Wie warm das Gerät ist, auf die Stufen des iPhones
                    // gebracht: 0 normal, 1 erhöht, 2 das System bremst, 3 kritisch.
                    "thermal" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                            result.success(
                                when (power.currentThermalStatus) {
                                    PowerManager.THERMAL_STATUS_NONE -> 0
                                    PowerManager.THERMAL_STATUS_LIGHT, PowerManager.THERMAL_STATUS_MODERATE -> 1
                                    PowerManager.THERMAL_STATUS_SEVERE -> 2
                                    else -> 3
                                }
                            )
                        } else {
                            result.success(null)
                        }
                    }
                    // Den Nahbereich des Autofokus stellt nur das iPhone ein.
                    "nahfokus" -> result.success(null)
                    // Schärfe von Hand: Das Kamera-Plugin unter Android gibt
                    // die Linse nicht frei. Dort gibt es nur das Antippen.
                    "linse" -> result.success(false)
                    // Die Seite der App in den Einstellungen des Handys: Hat Android die
                    // Kamera verweigert und fragt nicht mehr, wird sie nur dort erlaubt.
                    "einstellungen" -> {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    // Kennwerte der Kamera mit dieser Kennung. Bei einer
                    // Kamera aus mehreren Linsen zusätzlich die der einzelnen.
                    "kamera" -> {
                        try {
                            val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
                            val whole = manager.getCameraCharacteristics(call.arguments as String)
                            val out = facts(whole)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                out["teile"] = whole.physicalCameraIds.mapNotNull { id ->
                                    try {
                                        facts(manager.getCameraCharacteristics(id))
                                    } catch (e: Exception) {
                                        null
                                    }
                                }
                            }
                            result.success(out)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
