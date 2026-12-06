import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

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
  late Future<List<num>> _future = _load();
  Future<List<num>> _load() async {
    final db = FirebaseFirestore.instance,
        org = db.collection('kurumlar').doc(widget.orgId);
    final today = DateUtils.dateOnly(DateTime.now()),
        tomorrow = DateUtils.dateOnly(
          DateTime.now(),
        ).add(const Duration(days: 1));
    final payments = db
        .collectionGroup('odemeler')
        .where('kurumId', isEqualTo: widget.orgId);
    final dayBookings = org
        .collection('rezervasyonlar')
        .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(today))
        .where('date', isLessThan: Timestamp.fromDate(tomorrow));
    final results = await Future.wait([
      dayBookings.count().get(),
      payments
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(today))
          .where('createdAt', isLessThan: Timestamp.fromDate(tomorrow))
          .aggregate(sum('amount'))
          .get(),
      org
          .collection('danisanlar')
          .where('bakiye', isGreaterThan: 0)
          .aggregate(sum('bakiye'))
          .get(),
      org
          .collection('stokUrunler')
          .where('stok', isLessThanOrEqualTo: 5)
          .count()
          .get(),
      org
          .collection('tuketimUrunler')
          .where('stok', isLessThanOrEqualTo: 5)
          .count()
          .get(),
      payments
          .where(
            'createdAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(
              today.subtract(const Duration(days: 1)),
            ),
          )
          .where('createdAt', isLessThan: Timestamp.fromDate(today))
          .aggregate(sum('amount'))
          .get(),
    ]);
    return [
      results[0].count ?? 0,
      results[1].getSum('amount') ?? 0,
      results[2].getSum('bakiye') ?? 0,
      (results[3].count ?? 0) + (results[4].count ?? 0),
      results[5].getSum('amount') ?? 0,
    ];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<num>>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.hasError)
        return TextButton.icon(
          onPressed: () => setState(() => _future = _load()),
          icon: const Icon(Icons.refresh),
          label: const Text('Özet yüklenemedi. Yeniden dene'),
        );
      if (!snapshot.hasData)
        return const LinearProgressIndicator(
          semanticsLabel: 'Kurum özeti yükleniyor',
        );
      final data = snapshot.data!;
      final labels = [
        'Bugünkü randevu',
        'Bugünkü tahsilat',
        'Açık alacak',
        'Kritik stok (≤5)',
        'Dünkü tahsilat',
      ];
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
                          index == 0 || index == 3
                              ? '${data[index]}'
                              : '${data[index].toStringAsFixed(2)} TL',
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
