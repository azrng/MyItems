import 'package:flutter/material.dart';

/// 录入仍使用原有日期范围，编辑或再次入库时把已保存的日期纳入日历。
Future<DateTime?> showExpiryDatePicker(
  BuildContext context, {
  required DateTime? selectedDate,
  bool allowYesterday = false,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final today = DateUtils.dateOnly(DateTime.now());
  final first = allowYesterday ? DateUtils.addDaysToDate(today, -1) : today;
  final last = DateUtils.addDaysToDate(today, 3650);
  final initial = selectedDate == null
      ? DateUtils.addDaysToDate(today, 7)
      : DateUtils.dateOnly(selectedDate);
  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: initial.isBefore(first) ? initial : first,
    lastDate: initial.isAfter(last) ? initial : last,
  );
}
