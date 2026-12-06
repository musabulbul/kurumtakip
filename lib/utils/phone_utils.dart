String normalizePhone(String? raw) {
  if (raw == null) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';

  final digitsOnly = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
  if (digitsOnly.isEmpty) return '';

  // Kullanıcı açıkça + ile başlayan bir ülke kodu girdiyse ve bu +90 değilse
  // yabancı numara olarak aynen sakla.
  if (trimmed.startsWith('+') && !digitsOnly.startsWith('90')) {
    return '+$digitsOnly';
  }

  var normalized = digitsOnly;

  if (normalized.startsWith('00')) {
    normalized = normalized.substring(2);
  }

  if (normalized.startsWith('90') && normalized.length == 12) {
    normalized = normalized.substring(2);
  } else if (normalized.startsWith('0') && normalized.length == 11) {
    normalized = normalized.substring(1);
  }

  if (!normalized.startsWith('90')) {
    normalized = '90$normalized';
  }

  return '+$normalized';
}
