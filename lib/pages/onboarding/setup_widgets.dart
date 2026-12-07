import 'package:flutter/material.dart';
import 'package:kurum_takip/utils/org_terms.dart';

/// Explanation box shown at the top of setup wizard steps.
class SetupHint extends StatelessWidget {
  const SetupHint(this.text, {super.key, this.icon = Icons.lightbulb_outline});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

/// Optional "İletişim kanalları" step: WhatsApp templates and channel links.
class SetupChannelsContent extends StatelessWidget {
  const SetupChannelsContent({super.key, required this.busy});
  final bool busy;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SetupHint(
        '${Terms.yourManyDative} randevu bilgisi, hatırlatma ve doğum günü mesajlarını WhatsApp ile gönderirsiniz. Mebs AI eklentisi yoksa mesaj hazır şablonla WhatsApp\'ta açılır, gönder tuşuna siz basarsınız.',
        icon: Icons.chat_outlined,
      ),
      const SetupHint(
        'Mebs AI eklentisiyle kurumunuzun WhatsApp Business numarası ve Instagram hesabı bağlanır; randevu bildirimleri WhatsApp\'tan otomatik gider, müşterilerin mesajlarını AI yanıtlar. Bu adım isteğe bağlıdır, daha sonra Ayarlar\'dan da yapılabilir.',
        icon: Icons.auto_awesome_outlined,
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () => Navigator.of(context).pushNamed('/whatsapp-sablonlari'),
            icon: const Icon(Icons.edit_note),
            label: const Text('WhatsApp şablonları'),
          ),
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () => Navigator.of(context).pushNamed('/kanallar'),
            icon: const Icon(Icons.link),
            label: const Text('WhatsApp ve Instagram bağla'),
          ),
        ],
      ),
    ],
  );
}
