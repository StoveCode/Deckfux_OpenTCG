package com.stovecode.tcg_collector

import android.content.Context
import android.os.Build
import android.os.PowerManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                    else -> result.notImplemented()
                }
            }
    }
}
