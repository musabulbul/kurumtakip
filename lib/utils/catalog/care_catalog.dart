/// Service catalog for health, wellness, sports and education businesses.
/// (category, [(service, typical minutes)]). Prices are left to the business.
library;

import 'beauty_catalog.dart' show CatalogCategory;

const dentalCatalog = <CatalogCategory>[
  (
    'Muayene ve tanı',
    [
      ('Muayene', 20),
      ('Kontrol muayenesi', 15),
      ('Konsültasyon', 30),
      ('Panoramik röntgen', 10),
      ('Diş tomografisi', 15),
    ],
  ),
  (
    'Koruyucu tedavi',
    [
      ('Diş taşı temizliği', 30),
      ('Diş eti tedavisi', 45),
      ('Flor uygulaması', 15),
      ('Fissür örtücü', 20),
    ],
  ),
  (
    'Diş tedavisi',
    [
      ('Dolgu', 45),
      ('Kanal tedavisi', 60),
      ('Diş çekimi', 30),
      ('Gömülü yirmi yaş dişi çekimi', 60),
    ],
  ),
  (
    'Protez ve estetik',
    [
      ('Zirkonyum kaplama', 60),
      ('Porselen kaplama', 60),
      ('Lamina', 60),
      ('Diş beyazlatma', 60),
      ('İmplant', 90),
      ('Hareketli protez', 45),
      ('Gece plağı', 30),
    ],
  ),
  (
    'Ortodonti',
    [
      ('Ortodonti muayenesi', 30),
      ('Tel tedavisi kontrolü', 20),
      ('Şeffaf plak', 30),
    ],
  ),
  (
    'Çocuk diş hekimliği',
    [('Çocuk muayenesi', 20), ('Süt dişi dolgusu', 30), ('Yer tutucu', 30)],
  ),
];

const physioCatalog = <CatalogCategory>[
  (
    'Fizyoterapi',
    [
      ('Değerlendirme seansı', 45),
      ('Fizik tedavi seansı', 45),
      ('Manuel terapi', 45),
      ('Bel fıtığı tedavisi', 45),
      ('Boyun fıtığı tedavisi', 45),
      ('Ameliyat sonrası rehabilitasyon', 50),
      ('Sporcu rehabilitasyonu', 50),
      ('Skolyoz egzersizleri', 50),
      ('Klinik pilates', 50),
      ('Lenf ödem tedavisi', 45),
      ('Kinezyo bantlama', 20),
      ('Kuru iğneleme', 30),
    ],
  ),
  (
    'Terapötik masaj',
    [('Medikal masaj', 45), ('Spor masajı', 45), ('Klasik masaj', 60)],
  ),
];

const dietCatalog = <CatalogCategory>[
  (
    'Beslenme danışmanlığı',
    [
      ('İlk görüşme', 60),
      ('Kontrol görüşmesi', 30),
      ('Online görüşme', 30),
      ('Vücut analizi', 15),
      ('Gebelik ve emzirme beslenmesi', 45),
      ('Çocuk beslenmesi', 45),
      ('Sporcu beslenmesi', 45),
      ('Hastalıklarda beslenme', 45),
    ],
  ),
];

const therapyCatalog = <CatalogCategory>[
  (
    'Psikolojik danışmanlık',
    [
      ('Ön görüşme', 30),
      ('Bireysel terapi', 50),
      ('Online seans', 50),
      ('Çift terapisi', 60),
      ('Aile terapisi', 75),
      ('Çocuk ve ergen terapisi', 50),
      ('EMDR', 60),
      ('Grup terapisi', 90),
      ('Psikolojik test', 60),
    ],
  ),
];

const clinicCatalog = <CatalogCategory>[
  (
    'Muayene',
    [
      ('Muayene', 20),
      ('Kontrol muayenesi', 15),
      ('Danışmanlık görüşmesi', 30),
      ('Online görüşme', 20),
    ],
  ),
  (
    'Uygulamalar',
    [
      ('Enjeksiyon', 15),
      ('Serum', 45),
      ('Pansuman', 15),
      ('Kan alma', 10),
      ('Aşı', 15),
    ],
  ),
  (
    'Medikal estetik',
    [
      ('Botoks', 30),
      ('Dolgu', 45),
      ('PRP', 45),
      ('Mezoterapi', 30),
      ('Gençlik aşısı', 45),
      ('İp askı', 60),
    ],
  ),
];

const vetCatalog = <CatalogCategory>[
  (
    'Veteriner hizmetleri',
    [
      ('Muayene', 20),
      ('Kontrol', 15),
      ('Aşı', 15),
      ('İç - dış parazit uygulaması', 15),
      ('Mikroçip', 10),
      ('Kan tahlili', 15),
      ('Ultrason', 20),
      ('Kısırlaştırma', 90),
      ('Diş taşı temizliği', 60),
    ],
  ),
  (
    'Pet kuaför',
    [('Banyo', 45), ('Tıraş ve bakım', 60), ('Tırnak kesimi', 15)],
  ),
];

const fitnessCatalog = <CatalogCategory>[
  (
    'Dersler',
    [
      ('Birebir reformer pilates', 50),
      ('Düet pilates', 50),
      ('Grup reformer pilates', 50),
      ('Mat pilates', 50),
      ('Hamile pilatesi', 50),
      ('Birebir yoga', 60),
      ('Grup yoga', 60),
      ('Kişisel antrenman', 60),
      ('Fonksiyonel grup dersi', 50),
      ('Deneme dersi', 50),
      ('Vücut analizi', 20),
    ],
  ),
];

const educationCatalog = <CatalogCategory>[
  (
    'Dersler',
    [
      ('Birebir ders', 60),
      ('Grup dersi', 90),
      ('Online ders', 60),
      ('Etüt', 60),
      ('Deneme dersi', 45),
      ('Seviye tespit', 30),
      ('Sınav provası', 120),
      ('Veli görüşmesi', 30),
    ],
  ),
];
