bool isActiveStaffAccount(Map<String, dynamic> data) {
  final status = (data['durum'] ?? 'aktif')
      .toString()
      .trim()
      .toLowerCase()
      .replaceAll('i̇', 'i')
      .replaceAll('ı', 'i');
  return status != 'pasif' && status != 'ayrildi';
}
