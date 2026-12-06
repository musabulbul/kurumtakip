import 'catalog/beauty_catalog.dart';
import 'catalog/care_catalog.dart';
import 'price_list_parser.dart';

/// A business sector with its categorized service catalog.
class ServiceSector {
  const ServiceSector(this.id, this.label, this.keywords, this.categories);
  final String id, label;
  final List<String> keywords;
  final List<CatalogCategory> categories;

  factory ServiceSector.fromJson(Map<String, dynamic> m) => ServiceSector(
    m['id'] as String,
    m['label'] as String,
    [for (final k in m['keywords'] as List) k as String],
    [
      for (final c in m['categories'] as List)
        (
          c['name'] as String,
          [
            for (final s in c['services'] as List)
              (s['name'] as String, (s['minutes'] as num).toInt()),
          ],
        ),
    ],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'keywords': keywords,
    'categories': [
      for (final (name, services) in categories)
        {
          'name': name,
          'services': [
            for (final (n, minutes) in services)
              {'name': n, 'minutes': minutes},
          ],
        },
    ],
  };
}

/// The catalog in use: the platform's edited copy once loaded from the
/// server, otherwise the one built into the app.
class ServiceCatalog {
  static List<ServiceSector> current = builtInSectors;
  static int version = 0;
}

List<ServiceSector> get serviceSectors => ServiceCatalog.current;

/// Order matters: the first sector whose keyword appears in the business
/// type wins ("Erkek kuaförü" → barber before "kuaför" → women's hair).
const builtInSectors = <ServiceSector>[
  ServiceSector('barber', 'Berber / erkek kuaförü', [
    'berber',
    'erkek kuaf',
    'barber',
  ], barberCatalog),
  ServiceSector('hair', 'Kuaför', [
    'kuaför',
    'kuafor',
    'saç',
    'sac ',
    'hair',
  ], womenHairCatalog),
  ServiceSector('nail', 'Tırnak stüdyosu', [
    'tırnak',
    'tirnak',
    'nail',
    'manikür',
    'manikur',
  ], nailCatalog),
  ServiceSector('beauty', 'Güzellik merkezi', [
    'güzellik',
    'guzellik',
    'estetisyen',
    'cilt',
    'epilasyon',
    'lazer',
    'spa',
    'masaj',
    'beauty',
  ], beautyCatalog),
  ServiceSector('dental', 'Diş kliniği', [
    'diş',
    'dis klin',
    'dental',
    'ağız',
  ], dentalCatalog),
  ServiceSector('physio', 'Fizyoterapi', [
    'fizyoterapi',
    'fizik tedavi',
    'rehabilitasyon',
  ], physioCatalog),
  ServiceSector('diet', 'Diyetisyen', ['diyet', 'beslenme'], dietCatalog),
  ServiceSector('therapy', 'Psikolog / danışman', [
    'psikolog',
    'terapi',
    'danışman',
    'danisman',
  ], therapyCatalog),
  ServiceSector('vet', 'Veteriner / pet kuaför', [
    'veteriner',
    'pet',
    'hayvan',
  ], vetCatalog),
  ServiceSector('clinic', 'Klinik / muayenehane', [
    'klinik',
    'muayene',
    'doktor',
    'hekim',
    'medikal',
    'poliklinik',
  ], clinicCatalog),
  ServiceSector('fitness', 'Pilates / spor stüdyosu', [
    'pilates',
    'yoga',
    'spor',
    'fitness',
    'gym',
    'stüdyo',
    'studyo',
  ], fitnessCatalog),
  ServiceSector('education', 'Kurs / eğitim', [
    'kurs',
    'etüt',
    'etut',
    'eğitim',
    'egitim',
    'dershane',
    'akademi',
  ], educationCatalog),
];

String _norm(String s) =>
    s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();

ServiceSector? sectorById(String id) =>
    serviceSectors.where((s) => s.id == id).firstOrNull;

/// Sectors that fit the business type. [group] is the profile's
/// hizmetGrubu: a men's hair salon gets the barber list, a mixed one both.
List<ServiceSector> sectorsFor(String businessType, {String? group}) {
  final type = ' ${_norm(businessType)} ';
  if (type.trim().isEmpty) return [];
  final hit = serviceSectors
      .where((s) => s.keywords.any(type.contains))
      .firstOrNull;
  if (hit == null) return [];
  if (hit.id == 'hair' && group == 'erkek') return [sectorById('barber')!];
  if (hit.id == 'hair' && group == 'karma') {
    return [hit, sectorById('barber')!];
  }
  // Beauty centres usually also do nails; nail studios stay focused.
  if (hit.id == 'beauty') return [hit, sectorById('nail')!];
  return [hit];
}

/// Catalog rows, unticked: the business ticks what it offers and adds a
/// price. Names already in [existing] are skipped, except that a barber
/// list added to a women's list gets "(erkek)" so both can be kept.
List<PriceRow> catalogRows(
  List<ServiceSector> sectors, {
  Iterable<String> existing = const [],
}) {
  final seen = existing.map(_norm).toSet();
  final rows = <PriceRow>[];
  for (final sector in sectors) {
    for (final (category, services) in sector.categories) {
      for (final (service, minutes) in services) {
        var name = service;
        if (seen.contains(_norm(name))) {
          if (sector.id != 'barber' || seen.contains(_norm('$name (erkek)'))) {
            continue;
          }
          name = '$name (erkek)';
        }
        seen.add(_norm(name));
        rows.add(
          PriceRow(
            name: name,
            durationMinutes: minutes,
            category: category,
            selected: false,
          ),
        );
      }
    }
  }
  return rows;
}

/// Suggested starting rows for [businessType] ("Kuaför", "Diş kliniği"…);
/// empty when no sector matches.
List<PriceRow> serviceTemplateFor(String businessType, {String? group}) =>
    catalogRows(sectorsFor(businessType, group: group));
