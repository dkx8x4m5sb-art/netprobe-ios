import 'package:flutter/material.dart';

import 'core/app_paths.dart';
import 'core/device_info.dart';
import 'core/store.dart';
import 'ui/pages/about_page.dart';
import 'ui/pages/config_page.dart';
import 'ui/pages/history_page.dart';
import 'ui/pages/settings_page.dart';

const Color kAccent = Color(0xFF0A84FF);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppPaths.init();
  await DeviceInfo.refresh();
  loadStores();
  runApp(const NetProbeApp());
}

class NetProbeApp extends StatelessWidget {
  const NetProbeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NetProbe',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomeShell(),
    );
  }
}

ThemeData _theme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: kAccent, brightness: b).copyWith(
    primary: kAccent,
    onPrimary: Colors.white,
    secondary: kAccent,
  );
  final bg = b == Brightness.light ? const Color(0xFFF2F2F7) : const Color(0xFF000000);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: b == Brightness.light
          ? const Color(0xFFF9F9FB)
          : const Color(0xFF111111),
      surfaceTintColor: Colors.transparent,
      indicatorColor: kAccent.withValues(alpha: 0.16),
    ),
  );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 首次启动或缓存超过 7 天时静默拉一次；失败不打扰，设置页里可以手动重试。
      if (nodeCatalog.carrierNodes.isEmpty || nodeCatalog.carriersStale) {
        nodeCatalog.refreshCarriers();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          ConfigPage(),
          HistoryPage(),
          SettingsPage(),
          AboutPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.speed_outlined),
            selectedIcon: Icon(Icons.speed),
            label: '测速',
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            label: '历史',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: '设置',
          ),
          NavigationDestination(
            icon: Icon(Icons.info_outline),
            selectedIcon: Icon(Icons.info),
            label: '说明',
          ),
        ],
      ),
    );
  }
}
