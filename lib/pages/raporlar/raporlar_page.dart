import 'package:get/get.dart';
import 'package:kurum_takip/utils/org_terms.dart';
import '../../controllers/institution_controller.dart';
import '../../widgets/operational_overview.dart';
import 'package:flutter/material.dart';
import 'package:kurum_takip/widgets/home_icon_button.dart';

import 'islemler_raporu_page.dart';
import 'odemeler_raporu_page.dart';
import 'giderler_raporu_page.dart';
import 'danisan_hesaplari_page.dart';
import '../stok/stok_page.dart';
import 'package:kurum_takip/widgets/support_chat.dart';

class RaporlarPage extends StatelessWidget {
  const RaporlarPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Raporlar'),
        actions: const [SupportChatButton(), HomeIconButton()],
      ),
      // Kurum bilgisi gelince yeniden çizilir: mobilde sayfa açılışta, veri
      // yüklenmeden oluşturuluyor (özet boş kurum kimliğiyle ve "Danışan" terimiyle kalıyordu).
      body: Obx(() {
        final institution = Get.find<InstitutionController>();
        institution.data.length;
        if ((institution.currentInstitutionId ?? '').isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        return SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1100
                  ? 3
                  : constraints.maxWidth >= 650
                  ? 2
                  : 1;
              final reports = <(IconData, String, String, Widget)>[
                (
                  Icons.receipt_long_outlined,
                  'İşlemler',
                  'Tüm işlemleri görüntüleyin ve filtreleyin.',
                  const IslemlerRaporuPage(),
                ),
                (
                  Icons.payments_outlined,
                  'Gelirler',
                  'Gelirlerinizi ve tahsilatlarınızı takip edin.',
                  const OdemelerRaporuPage(),
                ),
                (
                  Icons.trending_down_outlined,
                  'Giderler',
                  'Kurum giderlerini inceleyin ve filtreleyin.',
                  const GiderlerRaporuPage(),
                ),
                (
                  Icons.account_balance_wallet_outlined,
                  '${Terms.one} Hesapları',
                  'Borç, ödeme ve bakiye özetlerine ulaşın.',
                  const DanisanHesaplariPage(),
                ),
                (
                  Icons.inventory_2_outlined,
                  'Stok',
                  'Ürünlerinizi ve stok hareketlerini yönetin.',
                  const StokPage(),
                ),
              ];
              return SingleChildScrollView(
                padding: EdgeInsets.all(constraints.maxWidth < 650 ? 16 : 32),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: LayoutBuilder(
                      builder: (context, content) {
                        final cs = Theme.of(context).colorScheme;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            OperationalOverview(
                              key: ValueKey(
                                Get.find<InstitutionController>()
                                    .currentInstitutionId,
                              ),
                              orgId:
                                  Get.find<InstitutionController>()
                                      .currentInstitutionId ??
                                  '',
                              onOpen: (index) => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => index == 2
                                      ? const DanisanHesaplariPage()
                                      : index == 3
                                      ? const StokPage()
                                      : index == 0
                                      ? const IslemlerRaporuPage()
                                      : const OdemelerRaporuPage(),
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            Wrap(
                              spacing: 16,
                              runSpacing: 16,
                              children: reports
                                  .map(
                                    (report) => SizedBox(
                                      width:
                                          (content.maxWidth -
                                              (columns - 1) * 16) /
                                          columns,
                                      child: Card(
                                        margin: EdgeInsets.zero,
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          onTap: () =>
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) => report.$4,
                                                ),
                                              ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(20),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  report.$1,
                                                  color: cs.primary,
                                                ),
                                                const SizedBox(width: 16),
                                                Expanded(
                                                  child: Text(
                                                    report.$2,
                                                    style: Theme.of(
                                                      context,
                                                    ).textTheme.titleMedium,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                const Icon(
                                                  Icons.chevron_right,
                                                  size: 20,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }),
    );
  }
}
