import 'package:flutter/material.dart';

/// 说明页：三种口径、外网怎么读、自动选点、局域网与回环、接收端统计、使用前提、可信度。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('说明')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('NetProbe',
              style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('外网 / 局域网 / 回环  三种口径的吞吐与时延测量',
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 20),

          _Card(
            title: '先分清三种「速度」',
            children: [
              _para('外网测速：对互联网上的节点打流，反映宽带到该节点的能力。这是唯一能代表「网速」的数字。'),
              _para('局域网测速：本机与另一台设备的链路能力，受 Wi-Fi 与 CPU 双重限制，与宽带无关。'),
              _para('回环测速：流量不出本机，测的是用户态拷贝与协议栈上限，通常数 GB/s。它只有一个用途——给出基线，帮你排除「是不是代码太慢」。'),
              _para('三者不可横向比较。把它们混在一起看，是解读测速结果最常见的错误。'),
            ],
          ),
          _Card(
            title: '外网测速怎么读',
            children: [
              _bullet(context, '节点决定上限',
                  '同一个宽带连不同节点，结果可以差一倍以上。跨省、跨境、跨运营商的路径完全不同。'),
              _bullet(context, '先看延迟',
                  '建连耗时反映路由质量。延迟 20 ms 以内是同城或同网，100 ms 以上通常已经绕行。'),
              _bullet(context, '再看稳态',
                  '峰值只说明瞬时能力，稳态均值才是你能持续用到的带宽。'),
              _bullet(context, '「探测失败」不是丢包率',
                  'HTTP 跑在 TCP 上，真丢包被重传补掉了。这个数字只能横向比较节点稳定性。'),
            ],
          ),
          _Card(
            title: '自动选点做了什么',
            children: [
              _para('开始时对所有节点并发发一个 1 字节请求，按首字节时间排序取最快。不做带内打流，所以选点本身不消耗流量。'),
              _para('选上行或双向时，只在支持上传的节点里挑——内置节点中只有 Cloudflare 提供上传端点，其余是镜像站，只测下行。'),
            ],
          ),
          _Card(
            title: '局域网与回环（附属能力）',
            children: [
              _bullet(context, '局域网 + TCP',
                  '受 Wi-Fi 链路与 CPU 双重限制。单流常常先撞 CPU 上限，多流才能压出链路带宽。'),
              _bullet(context, '局域网 + UDP',
                  '测丢包与抖动。不限速打流时丢包反映的是缓冲区溢出，不代表链路质量。'),
              _bullet(context, '回环 + TCP',
                  '协议栈吞吐上限，数字最大，也最容易被误读。'),
              _bullet(context, '回环 + UDP',
                  '结果主要受接收缓冲影响，跑不满往往说明接收缓冲太小。'),
            ],
          ),
          _Card(
            title: '为什么强调「接收端统计」',
            children: [
              _para('TCP 的 send() 只要把数据拷进内核发送缓冲就返回，此时数据还没上链路。按下发字节算吞吐，会稳定虚高一个缓冲区的量。'),
              _para('所以上行测试必须由对端统计收到的字节再回传；下行测试本机就是接收端，天然准确。外网测速的上行按已写入请求体的字节统计，仍可能含少量发送缓冲，界面上会标注。'),
            ],
          ),
          _Card(
            title: '使用前提',
            children: [
              _bullet(context, '前台运行',
                  'Android 不允许后台持续打流。测试期间请保持屏幕常亮，不要切到后台。'),
              _bullet(context, '蜂窝流量',
                  '一次 10 秒的千兆测试可能跑掉 1 GB 以上流量，注意套餐。'),
              _bullet(context, '局域网权限',
                  '局域网模式需要设备与对端在同一 Wi-Fi 下，且路由器未开启客户端隔离。'),
            ],
          ),
          _Card(
            title: '结果可信度',
            children: [
              _para('跨设备的数字没有可比性。请连同设备型号、热状态、是否低电量一并记录——过热降频可以让同一台机器的成绩相差 30% 以上。'),
              _para('测速期间请勿同时下载、更新系统或播放视频，否则测到的是被抢占后的剩余带宽。'),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _para(String s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(s, style: const TextStyle(height: 1.45)),
    );
  }

  Widget _bullet(BuildContext context, String k, String v) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('·', style: TextStyle(color: scheme.outline, fontSize: 18)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(k,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(v,
                    style: TextStyle(
                        color: scheme.onSurfaceVariant, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}
