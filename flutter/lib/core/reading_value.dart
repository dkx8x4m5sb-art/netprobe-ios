/// 把 bps 换算成「最多 4 位整数 + 1~2 位小数」的显示量，保证读数永远装得进圆环。
class ReadingValue {
  final double value;
  final String unit;
  final int decimals;

  const ReadingValue({
    required this.value,
    required this.unit,
    required this.decimals,
  });

  factory ReadingValue.fromBps(double bps) {
    final m = bps <= 0 ? 0.0 : bps / 1000000;
    if (m >= 1000) {
      final g = m / 1000;
      return ReadingValue(
        value: g,
        unit: 'Gbps',
        decimals: g >= 100 ? 1 : 2,
      );
    }
    return ReadingValue(
      value: m,
      unit: 'Mbps',
      decimals: m < 100 ? 1 : 0,
    );
  }

  String get text => value.toStringAsFixed(decimals);

  @override
  bool operator ==(Object other) =>
      other is ReadingValue &&
      other.value == value &&
      other.unit == unit &&
      other.decimals == decimals;

  @override
  int get hashCode => Object.hash(value, unit, decimals);
}
