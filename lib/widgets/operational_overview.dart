import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:kurum_takip/utils/money_format.dart';
import 'package:kurum_takip/utils/reservation_status.dart';

class OperationalOverview extends StatefulWidget {
  const OperationalOverview({
    super.key,
    required this.orgId,
    required this.onOpen,
  });
  final String orgId;
  final ValueChanged<int> onOpen;
  @override
  State<OperationalOverview> createState() => _OperationalOverviewState();
}

class _OperationalOverviewState extends State<OperationalOverview> {
  late Future<List<num?>> _future = _load();

  /// Her özet ayrı yüklenir: biri başarısız olursa (ör. eksik indeks) diğerleri yine görünür.
  Future<num?> _safe(String label, Future<num?> Function() query) async {
    try {
      return await query();
    } catch (error) {
      debugPrint('Özet "$label" yüklenemedi: $error');
      return null;
    }
  }

  Future<List<num?>> _load() async {
    final db = FirebaseFirestore.instance,
        org = db.collection('kurumlar').doc(widget.orgId);
    final today = DateUtils.dateOnly(DateTime.now()),
        tomorrow = today.add(const Duration(days: 1)),
        yesterday = today.subtract(const Duration(days: 1));
    final payments = db
        .collectionGroup('odemeler')
        .where('kurumId', isEqualTo: widget.orgId);
    Future<num?> paymentsBetween(DateTime from, DateTime to) async =>
        (await payments
                .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
                .where('createdAt', isLessThan: Timestamp.fromDate(to))
                .aggregate(sum('amount'))
                .get())
            .getSum('amount') ??
        0;
    return Future.wait([
      _safe('randevu', () async {
        final snap = await org
            .collection('rezervasyonlar')
            .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(today))
            .where('date', isLessThan: Timestamp.fromDate(tomorrow))
            .get();
        return snap.docs
            .where((doc) {
              final data = doc.data();
              return !isCancelledReservationStatus(data['status']) &&
                  data['status'] != 'blocked' &&
                  data['customerId'] != '__blocked__';
            })
            .length;
      }),
      _safe('bugünkü tahsilat', () => paymentsBetween(today, tomorrow)),
      _safe('açık alacak', () async =>
          (await org
                  .collection('danisanlar')
                  .where('bakiye', isGreaterThan: 0)
                  .aggregate(sum('bakiye'))
                  .get())
              .getSum('bakiye') ??
          0),
      _safe('kritik stok', () async {
        final counts = await Future.wait([
          org.collection('stokUrunler').where('stok', isLessThanOrEqualTo: 5).count().get(),
          org.collection('tuketimUrunler').where('stok', isLessThanOrEqualTo: 5).count().get(),
        ]);
        return (counts[0].count ?? 0) + (counts[1].count ?? 0);
      }),
      _safe('dünkü tahsilat', () => paymentsBetween(yesterday, today)),
    ]);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<num?>>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.hasError || (snapshot.hasData && snapshot.data!.every((v) => v == null))) {
        return TextButton.icon(
          onPressed: () => setState(() => _future = _load()),
          icon: const Icon(Icons.refresh),
          label: const Text('Özet yüklenemedi. Yeniden dene'),
        );
      }
      if (!snapshot.hasData) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Kurum özeti yükleniyor',
        );
      }
      final data = snapshot.data!;
      final labels = [
        'Bugünkü randevu',
        'Bugünkü tahsilat',
        'Açık alacak',
        'Kritik stok (≤5)',
        'Dünkü tahsilat',
      ];
      String valueText(int index) {
        final value = data[index];
        if (value == null) return '—';
        return index == 0 || index == 3 ? '$value' : formatTl(value);
      }

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: List.generate(
            labels.length,
            (index) => SizedBox(
              width: 180,
              child: Card(
                child: InkWell(
                  onTap: () => widget.onOpen(index),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          labels[index],
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          valueText(index),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
