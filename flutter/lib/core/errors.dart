/// 统一的用户可读错误（等价于 iOS 版 `ProbeError` / `LocalizedError`）。
class ProbeException implements Exception {
  final String message;

  const ProbeException(this.message);

  @override
  String toString() => message;
}

/// 自定义节点导入失败（整批校验，任何一条不合法都不写入）。
class NodeImportException implements Exception {
  final String message;

  const NodeImportException(this.message);

  @override
  String toString() => message;
}
