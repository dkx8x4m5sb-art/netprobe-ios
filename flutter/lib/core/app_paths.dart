import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 应用私有目录。Android 上位于 `/data/user/0/<package>/files` 与 `cache`。
class AppPaths {
  AppPaths._();

  static late Directory support;
  static late Directory temp;

  static Future<void> init() async {
    support = await getApplicationSupportDirectory();
    temp = await getTemporaryDirectory();
  }
}
