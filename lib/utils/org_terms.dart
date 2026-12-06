import 'package:get/get.dart';

import '../controllers/institution_controller.dart';

/// Kurumun hizmet verdiği grup. `kurumlar/{id}.hizmetGrubu` alanında saklanır.
enum ServiceGroup {
  kadin('kadin', 'Kadın'),
  erkek('erkek', 'Erkek'),
  karma('karma', 'Karma');

  const ServiceGroup(this.key, this.label);
  final String key;
  final String label;

  static ServiceGroup fromKey(Object? value) => ServiceGroup.values.firstWhere(
    (g) => g.key == value?.toString().trim().toLowerCase(),
    orElse: () => ServiceGroup.karma,
  );

  /// Yeni kayıtta cinsiyet alanının ön tanımlı değeri. Karma kurumlarda
  /// `null` döner; alan "Seçiniz" ile boş gelir.
  String? get defaultGender => switch (this) {
    ServiceGroup.kadin => 'KADIN',
    ServiceGroup.erkek => 'ERKEK',
    ServiceGroup.karma => null,
  };
}

/// Kurumun hizmet verdiği kişileri nasıl adlandırdığı.
/// `kurumlar/{id}.danisanTerimi` alanında saklanır.
///
/// Türkçe ekler kelimeye göre değiştiği için her hal ayrı yazılmıştır.
enum ClientTerm {
  danisan(
    'danisan',
    'Danışan',
    'Danışanlar',
    'Danışanı',
    'Danışana',
    'Danışanın',
    'Danışandan',
  ),
  musteri(
    'musteri',
    'Müşteri',
    'Müşteriler',
    'Müşteriyi',
    'Müşteriye',
    'Müşterinin',
    'Müşteriden',
  ),
  hasta(
    'hasta',
    'Hasta',
    'Hastalar',
    'Hastayı',
    'Hastaya',
    'Hastanın',
    'Hastadan',
  ),
  uye('uye', 'Üye', 'Üyeler', 'Üyeyi', 'Üyeye', 'Üyenin', 'Üyeden');

  const ClientTerm(
    this.key,
    this.one,
    this.many,
    this.accusative,
    this.dative,
    this.genitive,
    this.ablative,
  );

  final String key;

  /// "Danışan"
  final String one;

  /// "Danışanlar"
  final String many;

  /// "Danışanı"
  final String accusative;

  /// "Danışana"
  final String dative;

  /// "Danışanın"
  final String genitive;

  /// "Danışandan"
  final String ablative;

  static ClientTerm fromKey(Object? value) => ClientTerm.values.firstWhere(
    (t) => t.key == value?.toString().trim().toLowerCase(),
    orElse: () => ClientTerm.danisan,
  );
}

String _lowerTr(String s) =>
    s.replaceAll('I', 'ı').replaceAll('İ', 'i').toLowerCase();

/// Uygulamanın her yerinde kurum ayarına göre doğru kelimeyi verir.
///
/// ```dart
/// Text('${Terms.one} Ekle')          // "Müşteri Ekle"
/// Text('Yeni ${Terms.lower}')        // "yeni müşteri"
/// ```
class Terms {
  Terms._();

  static Map<dynamic, dynamic> _orgData() {
    if (!Get.isRegistered<InstitutionController>()) return const {};
    return Get.find<InstitutionController>().data;
  }

  static ClientTerm get term => ClientTerm.fromKey(_orgData()['danisanTerimi']);
  static ServiceGroup get group =>
      ServiceGroup.fromKey(_orgData()['hizmetGrubu']);

  static String get one => term.one;
  static String get many => term.many;
  static String get accusative => term.accusative;
  static String get dative => term.dative;
  static String get genitive => term.genitive;
  static String get ablative => term.ablative;

  static String get lower => _lowerTr(term.one);
  static String get manyLower => _lowerTr(term.many);
  static String get accusativeLower => _lowerTr(term.accusative);
  static String get dativeLower => _lowerTr(term.dative);
  static String get genitiveLower => _lowerTr(term.genitive);
  static String get ablativeLower => _lowerTr(term.ablative);

  static bool get _back =>
      term == ClientTerm.danisan || term == ClientTerm.hasta;

  /// "danışanlara" / "müşterilere"
  static String get manyDativeLower => '$manyLower${_back ? 'a' : 'e'}';

  /// "Danışanlara" / "Müşterilere"
  static String get manyDative => '$many${_back ? 'a' : 'e'}';

  /// "danışanların" / "müşterilerin"
  static String get manyGenitiveLower => '$manyLower${_back ? 'ın' : 'in'}';

  /// "danışanlarınız" / "müşterileriniz"
  static String get yourManyLower => '$manyLower${_back ? 'ınız' : 'iniz'}';

  /// "Danışanlarınız" / "Müşterileriniz"
  static String get yourMany => '$many${_back ? 'ınız' : 'iniz'}';

  /// "danışanlarınıza" / "müşterilerinize"
  static String get yourManyDativeLower => '$yourManyLower${_back ? 'a' : 'e'}';

  /// "Danışanlarınıza" / "Müşterilerinize"
  static String get yourManyDative => '$yourMany${_back ? 'a' : 'e'}';

  static String get upper => term.one.replaceAll('i', 'İ').toUpperCase();

  /// Yeni kayıtta cinsiyet ön değeri (karma kurumda `null`).
  static String? get defaultGender => group.defaultGender;
}
