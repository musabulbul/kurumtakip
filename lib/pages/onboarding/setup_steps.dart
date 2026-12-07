import 'package:flutter/material.dart';

import '../../utils/org_terms.dart';
import '../settings/online_booking_settings_page.dart';
import 'setup_widgets.dart';

/// Rough minutes per wizard step, used for the "about N minutes left" line.
const setupStepMinutes = [2, 1, 3, 1, 1, 1];

/// Short, encouraging line shown after a step is saved.
String setupCelebration(String step) => switch (step) {
  'profile' => 'Harika bir başlangıç! İşletmeniz tanımlandı.',
  'hours' =>
    'Çalışma saatleri hazır. Takviminiz artık neye göre çalışacağını biliyor.',
  'services' => 'Hizmetleriniz eklendi. En uzun adımı geride bıraktınız!',
  'team' => 'Ekip adımı tamam. Bitişe çok az kaldı.',
  _ => 'Kaydedildi.',
};

/// "Adım 2 / 6 · yaklaşık 6 dk kaldı" with a progress bar.
class SetupProgressHeader extends StatelessWidget {
  const SetupProgressHeader({super.key, required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    final total = setupStepMinutes.length;
    final left = setupStepMinutes.skip(step).fold<int>(0, (a, b) => a + b);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Adım ${step + 1} / $total · yaklaşık $left dk kaldı',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              minHeight: 8,
              value: (step + 1) / total,
            ),
          ),
        ],
      ),
    );
  }
}

class SetupTeamStep extends StatelessWidget {
  const SetupTeamStep({
    super.key,
    required this.staffCount,
    required this.busy,
    required this.onEditStaff,
  });
  final int staffCount;
  final bool busy;
  final VoidCallback onEditStaff;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SetupHint(
        'Personelinizi takvimde görmek için eklemeniz yeterli. Uygulamaya kendisi girecekse "Giriş hesabı oluştur" seçeneğini açın ve yalnız ihtiyaç duyduğu yetkileri verin; örneğin ödeme alma, fiyat görme veya tüm randevuları görme.',
      ),
      Text(
        staffCount <= 1
            ? 'Şu an yalnız siz varsınız. Tek başınıza çalışıyorsanız bu adımı hemen geçebilirsiniz; ekibinizi daha sonra da ekleyebilirsiniz.'
            : '$staffCount personel var. Yetkilerini şimdi ya da daha sonra kontrol edebilirsiniz.',
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: busy ? null : onEditStaff,
        icon: const Icon(Icons.group_add_outlined),
        label: const Text('Personel ekle veya yetkileri düzenle'),
      ),
    ],
  );
}

/// Final review: what was set up, with a shortcut back to each step.
class SetupSummaryStep extends StatelessWidget {
  const SetupSummaryStep({
    super.key,
    required this.state,
    required this.openDays,
    required this.busy,
    required this.onEdit,
  });
  final Map<String, dynamic> state;
  final int openDays;
  final bool busy;
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context) {
    final p = state['profile'] as Map;
    Widget line(IconData icon, String text, int step) => ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(text),
      trailing: TextButton(
        onPressed: busy ? null : () => onEdit(step),
        child: const Text('Düzenle'),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Her şey hazır görünüyor. Son bir bakış:'),
        line(
          Icons.storefront_outlined,
          '${p['kurumadi']} · ${p['kurumturu']} · ${p['il']}',
          0,
        ),
        line(Icons.schedule_outlined, 'Haftada $openDays gün açık', 1),
        line(
          Icons.content_cut_outlined,
          '${(state['services'] as List).length} hizmet, ${(state['rooms'] as List).length} mekan',
          2,
        ),
        line(Icons.group_outlined, '${state['staffCount']} kullanıcı', 3),
        const SizedBox(height: 4),
        Text(
          'Tamamlamak online randevuyu kendiliğinden açmaz; ${Terms.dativeLower} göstermeye hazır olduğunuzda ayrıca açarsınız.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Shown right after setup is completed: celebrate and point to next steps.
class SetupDoneView extends StatelessWidget {
  const SetupDoneView({super.key, required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget next(IconData icon, String title, String text, VoidCallback onTap) =>
        Card(
          child: ListTile(
            leading: Icon(icon, color: theme.colorScheme.primary),
            title: Text(title),
            subtitle: Text(text),
            trailing: const Icon(Icons.chevron_right),
            onTap: onTap,
          ),
        );
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(
          Icons.celebration_outlined,
          size: 64,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(height: 12),
        Text(
          'Kurumunuz hazır! 🎉',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text(
          'Kurulumu tamamladınız. Şimdi uygulamayı kullanmaya başlayabilirsiniz. İşte önerdiğimiz ilk adımlar:',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        next(
          Icons.event_available_outlined,
          'İlk randevunuzu oluşturun',
          'Takvime gidip boş bir saate dokunmanız yeterli.',
          onClose,
        ),
        next(
          Icons.public_outlined,
          'Online randevuyu açın',
          '${Terms.yourMany} size 7/24 randevu alabilsin.',
          () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const OnlineBookingSettingsPage(),
            ),
          ),
        ),
        next(
          Icons.group_add_outlined,
          'Ekibinizi davet edin',
          'Her çalışan kendi hesabıyla giriş yapsın.',
          () => Navigator.of(context).pushNamed('/kullanicilar'),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: onClose, child: const Text('Uygulamaya geç')),
      ],
    );
  }
}

/// "Mekan ve hizmet": quick list first, a single manual service as fallback.
class SetupServicesStep extends StatelessWidget {
  const SetupServicesStep({
    super.key,
    required this.services,
    required this.roomCount,
    required this.busy,
    required this.addService,
    required this.onAddServiceChanged,
    required this.onQuickList,
    required this.manualFields,
  });
  final List services;
  final int roomCount;
  final bool busy, addService;
  final ValueChanged<bool> onAddServiceChanged;
  final VoidCallback onQuickList;
  final List<Widget> manualFields;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SetupHint(
        'Aynı anda ${Terms.lower} alabileceğiniz her alan ayrı bir mekandır: 3 koltuklu bir kuaförde "Koltuk 1", "Koltuk 2", "Koltuk 3"; bir klinikte her oda ya da cihaz. Böylece çakışan randevular engellenir.',
      ),
      Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: ListTile(
          leading: const Icon(Icons.auto_awesome_outlined),
          title: const Text('Hizmet listemi hızlıca oluştur'),
          subtitle: const Text(
            'Sektörünüze göre hazır liste, fiyat listesi fotoğrafı ya da Excel/CSV. Tek tek yazmanıza gerek yok.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: busy ? null : onQuickList,
        ),
      ),
      const SizedBox(height: 8),
      Text('$roomCount mekan, ${services.length} hizmet tanımlı.'),
      for (final s in services.take(6))
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.check_circle_outline),
          title: Text(s['name'].toString()),
        ),
      if (services.isNotEmpty)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tek bir hizmeti elle eklemek istiyorum'),
          value: addService,
          onChanged: busy ? null : (v) => onAddServiceChanged(v ?? false),
        )
      else
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Ya da tek bir hizmeti burada elle ekleyin:'),
        ),
      if (addService) ...[
        ...manualFields,
        const Text(
          'Süreye hazırlık ve temizlik süresini de ekleyin. Hizmet online randevuya kapalı oluşturulur; ayrıntıları sonra Ayarlar → İşlemler ekranından değiştirebilirsiniz.',
        ),
      ],
    ],
  );
}

void showSetupCelebration(BuildContext context, String step) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          content: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(child: Text(setupCelebration(step))),
            ],
          ),
        ),
      );

class SetupLoadingView extends StatelessWidget {
  const SetupLoadingView({
    super.key,
    required this.busy,
    required this.error,
    required this.onRetry,
  });
  final bool busy;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy) const CircularProgressIndicator(),
        if (error != null) Text(error!),
        const SizedBox(height: 16),
        if (!busy)
          OutlinedButton(onPressed: onRetry, child: const Text('Tekrar dene')),
      ],
    ),
  );
}

/// Question sent to the support assistant by each step's "Yardım al".
const setupHelpQuestions = [
  'Kurulum sihirbazının işletme bilgileri adımındayım. İşletme türünü, hizmet grubunu ve müşterilerime ne diyeceğimi nasıl seçmeliyim?',
  'Kurulumda çalışma saatlerini nasıl ayarlamalıyım? Öğle arası, tatil ve kapalı günleri nereden eklerim?',
  'Kurulumda mekan ve hizmet adımındayım. Mekan ne demek, kaç tane tanımlamalıyım ve hizmet sürelerini nasıl belirlemeliyim?',
  'Ekibimi uygulamaya nasıl eklerim ve personele hangi yetkileri vermeliyim?',
  'WhatsApp ve Instagram hesabımı uygulamaya nasıl bağlarım? Bu adım zorunlu mu?',
  'Kurulumu tamamladıktan sonra online randevuyu nasıl açarım ve neleri kontrol etmeliyim?',
];

/// Profile step's entry point to "describe your business".
class SetupDescribeCard extends StatelessWidget {
  const SetupDescribeCard({super.key, required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.secondaryContainer,
    margin: const EdgeInsets.only(bottom: 12),
    child: ListTile(
      leading: const Icon(Icons.auto_awesome_outlined),
      title: const Text('İşletmenizi anlatın, formu biz dolduralım'),
      subtitle: const Text(
        'Birkaç cümle yazın: türünüz, şehriniz, saatleriniz, koltuk/oda sayınız, hizmetleriniz. Yapay zekâ formları doldursun, siz kontrol edin.',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: busy ? null : onTap,
    ),
  );
}

/// Buttons under the current step; the error sits right above them so it is
/// seen where the manager just tapped.
class SetupControls extends StatelessWidget {
  const SetupControls({
    super.key,
    required this.error,
    required this.busy,
    required this.label,
    required this.onSave,
    required this.onBack,
    required this.onLater,
    required this.onHelp,
  });
  final String? error;
  final bool busy;
  final String label;
  final VoidCallback onSave, onLater, onHelp;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(onPressed: busy ? null : onSave, child: Text(label)),
            if (onBack != null)
              TextButton(
                onPressed: busy ? null : onBack,
                child: const Text('Geri'),
              ),
            TextButton(
              onPressed: busy ? null : onLater,
              child: const Text('Daha sonra devam et'),
            ),
            TextButton.icon(
              onPressed: onHelp,
              icon: const Icon(Icons.support_agent_outlined),
              label: const Text('Yardım al'),
            ),
          ],
        ),
      ],
    ),
  );
}
