# Yönetim arayüzü tasarım düzenlemesi

- Ortak yönetim teması `lib/core/theme/admin_theme.dart` dosyasına taşındı; mavi-yeşil vurgu, açık gri zemin, ortak form ve kart stili kullanılıyor.
- Ana ekrandaki yinelenen kurum şeridi kaldırıldı; temsil modu şeridi korunuyor.
- Alt gezinme / dar yan menü / geniş yan menü ekran ölçüsüne göre seçiliyor. Kısa yatay ekranlarda alt gezinme kullanılıyor.
- Ana ekran telefonda günlük liste, geniş ekranda tabloyla açılıyor; kullanıcının görünüm seçimi korunuyor.
- Liste ve tablo aynı seçili günü ve ortak tarih kontrollerini kullanıyor. Önceki 67 günlük liste yerine seçili gün gösteriliyor; tarihe dokunarak başka bir güne gidilebiliyor.
- Arama ve danışan ekleme tek satıra alındı; büyük metinde alt alta yerleşiyor. Ctrl/Cmd+K arama alanına odaklanıyor.
- Saat seçimi sonrasında yetkili kullanıcıya belirgin “Randevu oluştur” düğmesi gösteriliyor.
- Danışan filtreleri açılır bölüme taşındı; aramanın yüklenmiş kayıtlarla sınırlı olduğu bilgisi korundu.
- Rapor kartlarından tekrar eden açıklamalar kaldırıldı; ayarlar ekranı kullanılabilir genişliğe göre 1–3 sütuna yerleşiyor.

## Kontrol kapsamı

Tarih kontrolleri 320, 768, 1440 pikselde iki kat metin boyutuyla; takvim ve gezinme 320×568, 844×390, 768×1024, 1440×900 ölçülerinde widget testleriyle denetleniyor. Canlı kullanıcı hesabıyla tarayıcı ve gerçek cihaz görsel kabul testi yapılmadı. Ortak tema tüm yönetim ekranlarına uygulanır; tüm alt ekranların özel yerleşimlerinin tek tek yeniden tasarlandığı anlamına gelmez. Yayınlama bu çalışmanın parçası değildir.
