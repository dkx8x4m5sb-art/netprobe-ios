import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_paths.dart';
import '../../core/date_format.dart';
import '../../core/store.dart';
import 'node_manager_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static const String docsBase =
      'https://github.com/dkx8x4m5sb-art/netprobe-ios/blob/main';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListenableBuilder(
        listenable: nodeCatalog,
        builder: (context, _) {
          final catalog = nodeCatalog;
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              _Header('节点管理'),
              ListTile(
                leading: const Icon(Icons.list_alt),
                title: const Text('自定义节点'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${catalog.customNodes.length}', style: muted),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const NodeManagerPage(),
                )),
              ),
              ListTile(
                leading: const Icon(Icons.add_circle_outline),
                title: const Text('添加节点'),
                onTap: () async {
                  final added = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => const AddNodePage()),
                  );
                  if (added == true && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已添加节点')));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: const Text('从 JSON 导入'),
                onTap: () => _importJson(context),
              ),
              if (catalog.customNodes.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.file_upload_outlined),
                  title: const Text('导出为 JSON'),
                  onTap: () => _exportJson(context),
                ),
              _Footer(
                  '内置节点的地址是公开镜像源，只测下行。需要测上传、或想指定运营商节点时，在这里添加自己的端点。'),

              _Header('运营商节点（实验）'),
              ListTile(
                dense: true,
                title: const Text('已缓存'),
                trailing: Text('${catalog.carrierNodes.length} 个', style: muted),
              ),
              if (catalog.carrierUpdatedAt != null)
                ListTile(
                  dense: true,
                  title: const Text('上次刷新'),
                  trailing: Text(
                    formatDateShort(catalog.carrierUpdatedAt!),
                    style: muted,
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('刷新运营商节点'),
                trailing: catalog.carrierLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: catalog.carrierLoading
                    ? null
                    : () => catalog.refreshCarriers(),
              ),
              if (catalog.carrierNodes.isNotEmpty)
                ListTile(
                  leading: Icon(Icons.delete_outline, color: scheme.error),
                  title: Text('清空运营商节点',
                      style: TextStyle(color: scheme.error)),
                  onTap: () => catalog.clearCarriers(),
                ),
              if (catalog.carrierError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    catalog.carrierError!,
                    style: text.bodySmall?.copyWith(color: Colors.orange),
                  ),
                ),
              _Footer(
                  '数据来自 speedtest.net 网页端自用的服务器列表，取离你最近的一批，按 电信/联通/移动/广电/教育网 归类。它不是公开 API：没有文档、随时可能失效，节点也由第三方运营，质量参差。拉取失败会保留上一次的缓存，不会影响内置节点。'),

              _Header('选点规则'),
              const _RuleBlock(
                title: '自动选点',
                lines: [
                  '开始测速时，对全部节点并发发一个 Range: bytes=0-0 的请求，只取 1 字节。',
                  '按首字节时间升序排列，取最快的一个；不做带内打流，避免选点本身吃掉流量。',
                  '方向为上行或双向时，只在提供上传端点的节点里挑，否则选了也跑不起来。',
                  '探测超时 4 秒即判为不可用，直接排除，不会重试。',
                ],
              ),
              const _RuleBlock(
                title: '手动锁定',
                lines: [
                  '在节点列表里点选任意节点后，「自动选择」自动关闭，后续测速固定用它。',
                  '想恢复自动，回到节点列表重新打开开关即可。',
                  '选中的节点如果不支持上传，界面上会标「仅下行」，此时跑上行会直接报错而不是静默降级。',
                ],
              ),
              const _RuleBlock(
                title: '节点失效',
                lines: [
                  '内置节点用的是公开镜像源，长期可用，但个别地区或时段可能被限速、拒绝。',
                  '这类情况表现为吞吐异常低或探测失败，换一个节点即可判断是节点问题还是本地网络问题。',
                  '镜像站返回 403 通常是对方按 UA 或地区限流，不代表你的网络有问题。',
                ],
              ),
              _Footer('规则是固定的，没有可调参数。这样同一个节点在不同时间测出的数字才有可比性。'),

              _Header('测量口径'),
              const _RuleBlock(
                title: '吞吐怎么算',
                lines: [
                  '下行：按响应流每收到一段数据就累加，数的是真正落地的字节。',
                  '上行：按写入请求体的字节累加，可能含少量尚在发送缓冲中的数据，会略微偏高。',
                  '请求一律带 Accept-Encoding: identity 并关闭自动解压，避免把解压后的大小当成链路流量。',
                  '剔除预热段后取稳态均值，同时给出中位数、P95 和峰值，不用峰值当成绩。',
                ],
              ),
              const _RuleBlock(
                title: '建连耗时',
                lines: [
                  '单独对节点做一次 TCP（https 时含 TLS）握手并计时，不含 DNS。',
                  '数值偏大通常意味着节点路由绕行或链路拥塞，和带宽高低是两回事。',
                ],
              ),
              const _RuleBlock(
                title: '「探测失败」是什么',
                lines: [
                  '测速结束后串行发 20 个 1 字节请求，统计超时或被拒的比例。',
                  'HTTP 跑在 TCP 上，真实丢包会被重传补掉，所以这个数字低于物理丢包率。',
                  '它能用来横向比较节点稳定性，但不能当成线路丢包率写进报告。',
                ],
              ),
              _Footer('口径说明的完整版在 docs/METRICS.md，下面的文档链接可以直接打开。'),

              _Header('文档'),
              _DocTile(
                icon: Icons.description_outlined,
                title: '节点说明与自定义方法',
                url: '$docsBase/docs/NODES.md',
              ),
              _DocTile(
                icon: Icons.bar_chart_outlined,
                title: '指标口径与判读',
                url: '$docsBase/docs/METRICS.md',
              ),
              _DocTile(
                icon: Icons.checklist,
                title: '验证步骤与常见问题',
                url: '$docsBase/docs/TESTING.md',
              ),
              _DocTile(
                icon: Icons.menu_book_outlined,
                title: '项目说明',
                url: '$docsBase/README.md',
              ),
              _Footer('文档在仓库里随代码更新，这里只是快捷入口。'),

              _Header('关于'),
              ListTile(
                dense: true,
                title: const Text('内置节点'),
                trailing: Text('8 个', style: muted),
              ),
              ListTile(
                dense: true,
                title: const Text('运营商节点'),
                trailing: Text('${catalog.carrierNodes.length} 个', style: muted),
              ),
              ListTile(
                dense: true,
                title: const Text('自定义节点'),
                trailing: Text('${catalog.customNodes.length} 个', style: muted),
              ),
              ListTile(
                dense: true,
                title: const Text('版本'),
                trailing: Text('1.0.0', style: muted),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _importJson(BuildContext context) async {
    String? text;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final f = res.files.first;
      if (f.bytes != null) {
        text = utf8.decode(f.bytes!);
      } else if (f.path != null) {
        text = await File(f.path!).readAsString();
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('读取文件失败：$e')));
      }
      return;
    }
    if (!context.mounted) return;
    try {
      final n = nodeCatalog.importJsonString(text ?? '');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已导入 $n 个节点')));
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _exportJson(BuildContext context) async {
    try {
      final f = File('${AppPaths.temp.path}/netprobe-nodes.json');
      f.writeAsStringSync(nodeCatalog.exportJsonString());
      await Share.shareXFiles([XFile(f.path)], text: 'NetProbe 自定义节点');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    }
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Text(
        text,
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _RuleBlock extends StatelessWidget {
  const _RuleBlock({required this.title, required this.lines});

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('·', style: TextStyle(color: scheme.outline)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      line,
                      style: text.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DocTile extends StatelessWidget {
  const _DocTile({
    required this.icon,
    required this.title,
    required this.url,
  });

  final IconData icon;
  final String title;
  final String url;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () async {
        final uri = Uri.parse(url);
        try {
          final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
          if (!ok && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('无法打开链接：$url')));
          }
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('无法打开链接：$url')));
          }
        }
      },
    );
  }
}
