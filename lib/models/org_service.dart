class OrgService {
  final String id;
  final String orgId;
  final String name;
  final int durationMinutes;
  final double? price;
  final bool active;
  final String? category;
  final String? categoryName;
  final String? description;
  final List<String> mekanIds;
  final List<String> personelIds;
  /// Personel adları denormalize halde ({id, ad}) — booking sayfası kimlik
  /// doğrulaması gerektiren kullanicilar koleksiyonuna erişemez, bu alan
  /// üzerinden personel listesini okur.
  final List<Map<String, dynamic>> personelBilgi;

  /// Online kural notu (ör. "Yalnızca ilk kez gelecek müşteriler içindir.").
  final String? eligibilityNote;

  const OrgService({
    required this.id,
    required this.orgId,
    required this.name,
    required this.durationMinutes,
    required this.active,
    this.price,
    this.category,
    this.categoryName,
    this.description,
    this.mekanIds = const [],
    this.personelIds = const [],
    this.personelBilgi = const [],
    this.eligibilityNote,
  });

  factory OrgService.fromMap(String id, Map<String, dynamic> map) {
    final rawMekanIds = map['mekanIds'];
    final rawPersonelIds = map['personelIds'];
    final rawPersonelBilgi = map['personelBilgi'];
    return OrgService(
      id: id,
      orgId: (map['orgId'] as String?) ?? '',
      name: (map['name'] as String?) ?? '',
      durationMinutes: (map['durationMinutes'] as num?)?.toInt() ?? 30,
      price: (map['price'] as num?)?.toDouble(),
      active: map['active'] != false,
      category: map['category'] as String?,
      categoryName: map['categoryName'] as String?,
      description: map['description'] as String?,
      eligibilityNote: (map['eligibilityNote'] as String?)?.trim().isNotEmpty == true
          ? (map['eligibilityNote'] as String).trim()
          : null,
      mekanIds: rawMekanIds is List
          ? rawMekanIds.whereType<String>().toList()
          : const [],
      personelIds: rawPersonelIds is List
          ? rawPersonelIds.whereType<String>().toList()
          : const [],
      personelBilgi: rawPersonelBilgi is List
          ? rawPersonelBilgi.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : const [],
    );
  }

  /// Creates an [OrgService] from a legacy `islemler` document map.
  factory OrgService.fromIslem(
    String id,
    String orgId,
    Map<String, dynamic> map,
  ) {
    final rawMekanIds = map['mekanIds'];
    final rawPersonelIds = map['personelIds'];
    final rawPersonelBilgi = map['personelBilgi'];
    return OrgService(
      id: id,
      orgId: orgId,
      name: (map['adi'] as String?) ?? '',
      durationMinutes: (map['sureDakika'] as num?)?.toInt() ?? 30,
      price: (map['fiyat'] as num?)?.toDouble(),
      active: map['onlineAktif'] == true,
      category: map['kategoriId'] as String?,
      categoryName: map['kategoriAdi'] as String?,
      description: map['aciklama'] as String?,
      mekanIds: rawMekanIds is List
          ? rawMekanIds.whereType<String>().toList()
          : const [],
      personelIds: rawPersonelIds is List
          ? rawPersonelIds.whereType<String>().toList()
          : const [],
      personelBilgi: rawPersonelBilgi is List
          ? rawPersonelBilgi.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : const [],
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'orgId': orgId,
      'name': name,
      'durationMinutes': durationMinutes,
      'price': price,
      'active': active,
      'category': category,
      'description': description,
      'mekanIds': mekanIds,
      'personelIds': personelIds,
      'personelBilgi': personelBilgi,
    };
  }
}
