import 'history_store.dart';
import 'node_catalog.dart';

/// 进程内单例：节点目录与历史记录。
final NodeCatalog nodeCatalog = NodeCatalog();
final HistoryStore historyStore = HistoryStore();

/// 在 `AppPaths.init()` 之后调用，从磁盘读取自定义节点、运营商缓存与历史。
void loadStores() {
  nodeCatalog.load();
  historyStore.load();
}
