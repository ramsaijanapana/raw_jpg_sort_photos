/// 3000 as `3,000`.
String formatCount(int count) {
  final digits = count.toString();
  final result = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) result.write(',');
    result.write(digits[i]);
  }
  return result.toString();
}

/// `1 photo`, `2 photos`, `3,000 photos`.
String counted(int count, String noun) =>
    '${formatCount(count)} $noun${count == 1 ? '' : 's'}';
