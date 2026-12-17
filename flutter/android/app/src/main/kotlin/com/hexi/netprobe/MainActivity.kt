package com.hexi.netprobe

import android.content.Context
import android.os.Build
import android.os.PowerManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "netprobe/device")
            .setMethodCallHandler { call, result ->
                if (call.method != "getDeviceInfo") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                val info = HashMap<String, Any>()
                info["model"] = "${Build.MANUFACTURER} ${Build.MODEL}".trim()
                info["osVersion"] = "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})"
                info["thermalState"] = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    thermalText(pm.currentThermalStatus)
                } else {
                    "未知"
                }
                info["lowPowerMode"] = pm.isPowerSaveMode
                result.success(info)
            }
    }

    // 与 iOS ProcessInfo.ThermalState 的取值档位对齐：正常 / 轻微 / 中等 / 严重 / 临界
    private fun thermalText(status: Int): String {
        return when (status) {
            PowerManager.THERMAL_STATUS_NONE -> "正常"
            PowerManager.THERMAL_STATUS_LIGHT -> "轻微"
            PowerManager.THERMAL_STATUS_MODERATE -> "中等"
            PowerManager.THERMAL_STATUS_SEVERE -> "严重"
            PowerManager.THERMAL_STATUS_CRITICAL -> "临界"
            PowerManager.THERMAL_STATUS_EMERGENCY -> "紧急"
            PowerManager.THERMAL_STATUS_SHUTDOWN -> "关机"
            else -> "未知"
        }
    }
}
