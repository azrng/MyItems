/// 一笔消耗的实际批次扣量，以及耗尽时随该笔操作生成的归档流水。
class ConsumeReceipt {
  const ConsumeReceipt(this.amounts, this.archiveLogId);

  final Map<String, double> amounts;
  final String? archiveLogId;

  Map<String, Object> toJson() => {
        'batches': amounts,
        if (archiveLogId case final String id) 'archiveLogId': id,
      };

  factory ConsumeReceipt.fromJson(Object? json, {required double quantity}) {
    if (json is! Map<String, dynamic> ||
        json['batches'] is! Map<String, dynamic>) {
      throw const FormatException('批次扣减明细格式无效');
    }
    final amounts = <String, double>{};
    for (final entry in (json['batches'] as Map<String, dynamic>).entries) {
      final amount = entry.value;
      if (entry.key.isEmpty ||
          amount is! num ||
          !amount.isFinite ||
          amount <= 0) {
        throw const FormatException('批次扣减量无效');
      }
      amounts[entry.key] = amount.toDouble();
    }
    final total = amounts.values.fold<double>(0, (a, b) => a + b);
    if (amounts.isEmpty ||
        !total.isFinite ||
        !quantity.isFinite ||
        quantity <= 0 ||
        (total - quantity).abs() > quantity * 1e-12) {
      throw const FormatException('批次扣减合计与消耗流水不符');
    }
    final archive = json['archiveLogId'];
    if (archive != null && (archive is! String || archive.isEmpty)) {
      throw const FormatException('关联归档流水号无效');
    }
    return ConsumeReceipt(amounts, archive as String?);
  }
}
