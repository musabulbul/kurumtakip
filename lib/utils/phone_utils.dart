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

/// Ekranda okunur telefon: "+905550000001" → "+90 555 000 00 01".
/// Türkiye dışı ya da beklenmeyen biçimdeki numaralar olduğu gibi kalır.
String formatPhoneForDisplay(String? raw) {
  final value = (raw ?? '').trim();
  final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length == 12 && digits.startsWith('90')) {
    final n = digits.substring(2);
    return '+90 ${n.substring(0, 3)} ${n.substring(3, 6)} ${n.substring(6, 8)} ${n.substring(8)}';
  }
  return value;
}
