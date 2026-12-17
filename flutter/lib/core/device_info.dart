import 'dart:io';

import 'package:flutter/services.dart';

/// 设备环境信息：结果页的「运行环境」与 JSON 的 deviceModel / osVersion /
/// thermalState / lowPowerMode 都取自这里。
///
/// Android 侧通过 MethodChannel `netprobe/device` 调用 MainActivity 读取
/// `Build` 与 `PowerManager`：机型、系统版本、热状态（API 29+）、省电模式。
/// 通道不可用（单元测试、非 Android 环境）时退化为 dart:io 的粗略值。
class DeviceInfo {
  DeviceInfo._();

  static const MethodChannel _channel = MethodChannel('netprobe/device');

  static String deviceModel = Platform.isAndroid ? 'Android' : Platform.operatingSystem;
  static String osVersion = Platform.operatingSystemVersion.trim();
  static String thermalState = '未知';
  static bool lowPowerMode = false;

  /// 启动时与每次测试收尾时各刷新一次（热状态会随测试过程变化）。
  /// 通道不可用时静默保留旧值。
  static Future<void> refresh() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      if (raw == null) return;
      final model = _str(raw['model']);
      final os = _str(raw['osVersion']);
      final thermal = _str(raw['thermalState']);
      if (model.isNotEmpty) deviceModel = model;
      if (os.isNotEmpty) osVersion = os;
      if (thermal.isNotEmpty) thermalState = thermal;
      lowPowerMode = raw['lowPowerMode'] == true;
    } catch (_) {
      // 非 Android 或通道缺失：保留 dart:io 的退化值
    }
  }

  static String _str(Object? v) => v is String ? v : '';
}
