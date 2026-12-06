import 'package:flutter/material.dart';

import '../utils/org_terms.dart';

/// Kurulum sihirbazı ve Kurum Tercihleri ekranında ortak kullanılan
/// "hangi gruba hizmet veriyorsunuz" ve "bu grubu nasıl tanımlarsınız" soruları.
class OrgAudienceFields extends StatelessWidget {
  const OrgAudienceFields({
    super.key,
    required this.group,
    required this.term,
    required this.onGroupChanged,
    required this.onTermChanged,
    this.enabled = true,
  });

  final ServiceGroup? group;
  final ClientTerm? term;
  final ValueChanged<ServiceGroup> onGroupChanged;
  final ValueChanged<ClientTerm> onTermChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Hangi gruba hizmet veriyorsunuz?',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          'Yeni kayıtlarda cinsiyet alanı buna göre gelir: kadın seçerseniz '
          '"Kadın", erkek seçerseniz "Erkek" ön tanımlı olur; karma seçerseniz '
          'her kayıtta ayrıca seçilir.',
          style: muted,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in ServiceGroup.values)
              ChoiceChip(
                label: Text(g.label),
                selected: group == g,
                onSelected: enabled ? (_) => onGroupChanged(g) : null,
              ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'Hizmet verdiğiniz kişileri nasıl tanımlarsınız?',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          'Seçtiğiniz kelime uygulamanın her yerinde kullanılır; örneğin '
          '"${(term ?? ClientTerm.danisan).one} Ekle", '
          '"${(term ?? ClientTerm.danisan).many}".',
          style: muted,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in ClientTerm.values)
              ChoiceChip(
                label: Text(t.one),
                selected: term == t,
                onSelected: enabled ? (_) => onTermChanged(t) : null,
              ),
          ],
        ),
      ],
    );
  }
}
