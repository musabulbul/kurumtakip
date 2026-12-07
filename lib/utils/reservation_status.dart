/// Sunucu silinen randevuyu "iptal" olarak işaretler; takvim ve listelerde gösterilmez.
bool isCancelledReservationStatus(Object? status) {
  final value = (status ?? '').toString().trim();
  return value == 'iptal' || value == 'cancelled';
}
