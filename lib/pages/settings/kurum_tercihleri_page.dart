import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/widgets/home_icon_button.dart';

import '../../controllers/institution_controller.dart';
import '../../controllers/user_controller.dart';
import '../../utils/org_terms.dart';
import '../../utils/permission_utils.dart';
import '../../widgets/app_states.dart';
import '../../widgets/org_audience_fields.dart';

/// Yöneticinin hizmet grubu (kadın/erkek/karma) ve hizmet verilen kişiler için
/// kullanılan kelimeyi (danışan/müşteri/hasta/üye) değiştirdiği ekran.
class KurumTercihleriPage extends StatefulWidget {
  const KurumTercihleriPage({super.key});

  @override
  State<KurumTercihleriPage> createState() => _KurumTercihleriPageState();
}

class _KurumTercihleriPageState extends State<KurumTercihleriPage> {
  final InstitutionController _kurum = Get.find<InstitutionController>();
  final UserController _user = Get.find<UserController>();

  late ServiceGroup _group = Terms.group;
  late ClientTerm _term = Terms.term;
  bool _saving = false;

  String get _orgId =>
      _kurum.currentInstitutionId ?? (_user.data['kurumkodu'] ?? '').toString();

  Future<void> _save() async {
    if (_saving) return;
    if (!isManagerUser(_user.data) || _orgId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bu ayarları yalnız yöneticiler değiştirebilir.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance.collection('kurumlar').doc(_orgId).set({
        'hizmetGrubu': _group.key,
        'danisanTerimi': _term.key,
      }, SetOptions(merge: true));
      _kurum.data.value = {
        ..._kurum.data,
        'hizmetGrubu': _group.key,
        'danisanTerimi': _term.key,
      };
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Tercihler kaydedildi.')));
      Navigator.of(context).maybePop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kaydedilemedi: ${friendlyError(e)}')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hizmet Grubu ve Terimler'),
        actions: const [HomeIconButton()],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: OrgAudienceFields(
                      group: _group,
                      term: _term,
                      enabled: !_saving,
                      onGroupChanged: (g) => setState(() => _group = g),
                      onTermChanged: (t) => setState(() => _term = t),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Kaydediliyor…' : 'Kaydet'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
