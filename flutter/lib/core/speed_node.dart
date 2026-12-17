/// 节点所属区域。分组的顺序即是界面里的展示顺序。
enum NodeRegion {
  mainland,
  carrier,
  hkmo,
  asia,
  europe,
  america,
  global,
  custom,
}

extension NodeRegionX on NodeRegion {
  String get title {
    switch (this) {
      case NodeRegion.mainland:
        return '中国大陆';
      case NodeRegion.carrier:
        return '运营商（实验）';
      case NodeRegion.hkmo:
        return '中国港澳台';
      case NodeRegion.asia:
        return '亚太其他';
      case NodeRegion.europe:
        return '欧洲';
      case NodeRegion.america:
        return '美洲';
      case NodeRegion.global:
        return '全球（Anycast）';
      case NodeRegion.custom:
        return '自定义';
    }
  }

  int get order => index;
}

/// 统一请求头。
///
/// 内置镜像站与 Ookla 节点都按 UA 做过过滤：给个普通浏览器 UA 最省事。
class HTTPHeaders {
  HTTPHeaders._();

  static const browserUA =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';
}

/// 一个可测速的端点。
///
/// 下载地址支持两种取数方式：
/// - URL 里含 `{bytes}` 占位符（按参数返回定长数据）；
/// - 不含占位符时改用 HTTP `Range` 请求，读满指定字节即断开。
class SpeedNode {
  final String id;
  final String name;
  final NodeRegion region;

  /// 运营方或 ISP 名称，界面上作为副标题
  final String carrier;
  final String downloadURL;

  /// 上传端点；为空表示该节点只能测下行
  final String? uploadURL;

  /// 延迟探测地址，通常是一个极小的响应
  final String latencyURL;
  final String? note;
  final bool builtin;

  const SpeedNode({
    required this.id,
    required this.name,
    required this.region,
    required this.carrier,
    required this.downloadURL,
    this.uploadURL,
    required this.latencyURL,
    this.note,
    this.builtin = false,
  });

  /// 手写解码：导入模板里通常不写 `builtin` 与 `region`，缺失即用默认值；
  /// `region` 无法识别时退回 custom，不因为一个字段写错就让整批导入失败。
  factory SpeedNode.fromJson(Map<String, dynamic> j) {
    final regionRaw = j['region'];
    var region = NodeRegion.custom;
    for (final r in NodeRegion.values) {
      if (r.name == regionRaw) {
        region = r;
        break;
      }
    }
    return SpeedNode(
      id: j['id'] is String ? j['id'] as String : '',
      name: j['name'] is String ? j['name'] as String : '',
      region: region,
      carrier: j['carrier'] is String ? j['carrier'] as String : '',
      downloadURL: j['downloadURL'] is String ? j['downloadURL'] as String : '',
      uploadURL: j['uploadURL'] is String ? j['uploadURL'] as String : null,
      latencyURL: j['latencyURL'] is String ? j['latencyURL'] as String : '',
      note: j['note'] is String ? j['note'] as String : null,
      builtin: j['builtin'] is bool ? j['builtin'] as bool : false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'region': region.name,
        'carrier': carrier,
        'downloadURL': downloadURL,
        'uploadURL': uploadURL,
        'latencyURL': latencyURL,
        'note': note,
        'builtin': builtin,
      };

  SpeedNode copyWith({
    String? id,
    String? name,
    NodeRegion? region,
    String? carrier,
    String? downloadURL,
    String? uploadURL,
    bool clearUploadURL = false,
    String? latencyURL,
    String? note,
    bool? builtin,
  }) {
    return SpeedNode(
      id: id ?? this.id,
      name: name ?? this.name,
      region: region ?? this.region,
      carrier: carrier ?? this.carrier,
      downloadURL: downloadURL ?? this.downloadURL,
      uploadURL: clearUploadURL ? null : (uploadURL ?? this.uploadURL),
      latencyURL: latencyURL ?? this.latencyURL,
      note: note ?? this.note,
      builtin: builtin ?? this.builtin,
    );
  }

  bool get supportsUpload => uploadURL != null && uploadURL!.isNotEmpty;

  /// 下载地址是否为参数式（而非 Range 式）。
  bool get usesByteParameter => downloadURL.contains('{bytes}');

  Uri? downloadRequestUri(int bytes) => _makeUri(downloadURL, bytes);

  Uri? uploadRequestUri() {
    final u = uploadURL;
    if (u == null || u.isEmpty) return null;
    return _makeUri(u, 0);
  }

  Uri? get latencyRequestUri => _makeUri(latencyURL, 1);

  static Uri? _makeUri(String template, int bytes) {
    final s = template.replaceAll('{bytes}', '${bytes < 0 ? 0 : bytes}');
    final uri = Uri.tryParse(s);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return null;
    if (uri.host.isEmpty) return null;
    return uri;
  }
}

/// 内置节点清单。
/// 选点原则：只用**路径长期稳定**的公开资源，避免把某个版本号写死导致几个月后全变死链。
/// 镜像站统一用 Ubuntu 仓库的标准索引文件 `ls-lR.gz`，通过 Range 请求读固定字节。
class BuiltinNodes {
  BuiltinNodes._();

  static const List<SpeedNode> mainland = [
    SpeedNode(
      id: 'aliyun-cn',
      name: '阿里云 · 北京',
      region: NodeRegion.mainland,
      carrier: '阿里云',
      downloadURL: 'https://mirrors.aliyun.com/ubuntu/ls-lR.gz',
      latencyURL: 'https://mirrors.aliyun.com/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
    SpeedNode(
      id: 'tencent-cn',
      name: '腾讯云 · 上海',
      region: NodeRegion.mainland,
      carrier: '腾讯云',
      downloadURL: 'https://mirrors.cloud.tencent.com/ubuntu/ls-lR.gz',
      latencyURL: 'https://mirrors.cloud.tencent.com/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
    SpeedNode(
      id: 'huawei-cn',
      name: '华为云 · 北京',
      region: NodeRegion.mainland,
      carrier: '华为云',
      downloadURL: 'https://mirrors.huaweicloud.com/ubuntu/ls-lR.gz',
      latencyURL: 'https://mirrors.huaweicloud.com/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
  ];

  static const List<SpeedNode> asia = [
    SpeedNode(
      id: 'jaist-jp',
      name: 'JAIST · 日本石川',
      region: NodeRegion.asia,
      carrier: 'JAIST',
      downloadURL: 'https://ftp.jaist.ac.jp/pub/Linux/ubuntu/ls-lR.gz',
      latencyURL: 'https://ftp.jaist.ac.jp/pub/Linux/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
    SpeedNode(
      id: 'kaist-kr',
      name: 'KAIST · 韩国大田',
      region: NodeRegion.asia,
      carrier: 'KAIST',
      downloadURL: 'https://ftp.kaist.ac.kr/ubuntu/ls-lR.gz',
      latencyURL: 'https://ftp.kaist.ac.kr/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
  ];

  static const List<SpeedNode> europe = [
    SpeedNode(
      id: 'fau-de',
      name: 'FAU · 德国埃尔朗根',
      region: NodeRegion.europe,
      carrier: 'Friedrich-Alexander-Universität',
      downloadURL: 'https://ftp.fau.de/ubuntu/ls-lR.gz',
      latencyURL: 'https://ftp.fau.de/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
  ];

  static const List<SpeedNode> america = [
    SpeedNode(
      id: 'kernel-us',
      name: 'Kernel.org · 美国',
      region: NodeRegion.america,
      carrier: 'Kernel.org',
      downloadURL: 'https://mirrors.kernel.org/ubuntu/ls-lR.gz',
      latencyURL: 'https://mirrors.kernel.org/ubuntu/ls-lR.gz',
      note: '公共镜像源，仅测下行',
      builtin: true,
    ),
  ];

  static const List<SpeedNode> global = [
    SpeedNode(
      id: 'cloudflare-anycast',
      name: 'Cloudflare · 就近接入',
      region: NodeRegion.global,
      carrier: 'Cloudflare',
      downloadURL: 'https://speed.cloudflare.com/__down?bytes={bytes}',
      uploadURL: 'https://speed.cloudflare.com/__up',
      latencyURL: 'https://speed.cloudflare.com/__down?bytes=1',
      note: 'Anycast，自动落到最近的边缘节点；支持上下行',
      builtin: true,
    ),
  ];

  static const List<SpeedNode> all = [
    ...mainland,
    ...asia,
    ...europe,
    ...america,
    ...global,
  ];

  /// 自定义节点导入模板，供文档和设置页展示。
  static const String importTemplate = '''
[
  {
    "id": "my-node-1",
    "name": "我的 VPS",
    "region": "custom",
    "carrier": "自建",
    "downloadURL": "https://example.com/100mb.bin",
    "uploadURL": "https://example.com/upload",
    "latencyURL": "https://example.com/1kb.bin",
    "note": "自建节点"
  }
]''';
}
