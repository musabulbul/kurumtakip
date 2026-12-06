# Geliştirme ve doğrulama durumu — 15 Kasım 2026

Bu belge 14 Kasım tarihli ilk incelemenin güncel durumudur. Kaynak kod değişiklikleri canlı dağıtım anlamına gelmez.

| Bulgu | Kaynak kodunda yapılan düzeltme | Sınır / doğrulama |
|---|---|---|
| B01 | Özel belgelerde kurum üyeliği; UID ile bağlı sunucu claim'i; kendi rolünü yükseltme yasağı; Storage kurum/dosya sınırları | Firestore emulator erişim testi geçti. Storage ve gerçek proje geçişi ayrıca doğrulanmalı |
| B02 | `.env` asset kaldırıldı; Gemini/TTS proxy; SMS/Gemini sırlarını özel belgelere taşıma; sır yazımı platform yöneticisine özel | Eski dağıtımlara ulaşmış gerçek anahtarlar sağlayıcı tarafında yenilenmeli; eski indirme URL'leri ayrıca gözden geçirilmeli |
| B03 | Tüm public ayarlarda OTP zorunlu; süre/deneme/gönderim sınırı; sunucuda telefon oturumu; AI'da da doğrulanmış veri erişimi | Gerçek SMS sağlayıcısıyla uçtan uca deneme yapılmadı |
| B04 | Yönetim API oturumu/kurum kontrolü; yönetici SMS yetkisi; zamanlayıcı OIDC; public istek sınırı | Canlı IAM ve Scheduler ayarları değiştirilmedi |
| B05 | Transaction'da bütün okumalar yazımdan önce | Gerçek eşzamanlı Firestore rezervasyon testi henüz yok |
| B06 | Doğrudan rezervasyon yazımı kaldırıldı; kalıcı tekrar deneme anahtarı; önceki sonucu erken döndürme | HTTP tekrar testleri geçti; cihazlar arası aynı anahtar paylaşılmaz |
| B07 | Hizmet/süre/saat/mekan/personel/paket kontrolü; kaynak çakışmaları; yerel saat dönüşümü | Yönetim randevularında mevcut esneklik korunur; tüm online kurallar yönetim override akışında uygulanmaz |
| B08 | Giriş/geri yükleme ve kurallarda aktiflik; eski backend 404 için kontrollü geçiş | Canlı oturum ucu 404 tespit edildi, giriş regresyon testi eklendi; gerçek hesapla giriş yapılmadı |
| B09 | Pozitif borç/negatif danışan alacağı ortak anlamı ve testleri | Mevcut para alanları hâlâ double; tüm geçmişi kuruşa dönüştüren finans migrasyonu yapılmadı |
| B10 | Hizmet/bakiye/paket/stok/hareket aynı transaction; sabit işlem kimliği; stok ekranı yolları da atomik | Eski uygulama sürümleriyle karışık kullanım ve bağlantı kesilmesi ayrıca test edilmeli |
| B11 | Kalıcı silme yerine arşivleme ve geri alma; mali geçmiş korunur | Saklama/anonimleştirme politikası ayrıca işletme kararı gerektirir |
| B12 | Kurum ve tarih filtreli raporlar; takvimde tarih sınırı; indeksler; eski kayıtlar için migrasyon | Geçmiş alan taşıması canlı projede uygulanmadan yeni rapor sorguları eski verileri göstermez |
| B13 | Danışan başına paket sorgusu kaldırıldı; tek kurum paket sorgusu; sürüm kontrolü; 100'lük yükleme | Metin araması yüklenen kayıtlar içindedir; tüm veri üzerinde tam metin arama servisi eklenmedi |
| B14 | Başarısız kurum geçişi reddediliyor; ilk yüklemede eski veri temizleniyor; aktif kurum/rol bandı | Canlı kurum değiştirme uçtan uca denemesi yapılmadı |
| B15 | Adresin istemeden silinmesi önlendi; telefon başına sabit kimlik ve atomik oluşturma | Geçmişteki mükerrer kayıtların birleştirilmesi yapılmadı |
| B16 | Profilim bağlantısı; sekme durumu korunması; mobil liste; ortak giriş teması | Gizli sekmeler durum korumak için mounted kalır; abonelikleri tamamen durdurma optimizasyonu yapılmadı |

## Tasarım ve işlevler

Danışan profili Genel/Randevular/Paketler/İşlemler sekmelerine ayrıldı; borç özeti görünür tutuldu. Rapor ana sayfasına bugünkü/dünkü tahsilat, randevu, açık alacak ve kritik stok özetleri eklendi. Kurum/rol bandı, profil bağlantısı, arşiv geri alma, yüklenen arama kapsamı ve yeniden deneme davranışları iyileştirildi. Müşteri randevu iptali doğrulanmış oturum ve açık onay üzerinden sunucuya bağlandı. AI doğrudan yazmak yerine açık randevu onay ekranına yönlendirir.

İlk raporun 5. bölümündeki bekleme listesi, kapsamlı randevu durum makinesi, dönemsel doluluk/gelmeme analizi, gelişmiş kurulum sihirbazı, iade/iskonto mutabakatı ve toplu aktarım önizlemesi yeni ürün kapsamlarıdır. Bunların tamamı bu değişiklik paketinde uygulanmış değildir. Bu belge bu önerileri tamamlandı olarak işaretlemez.

## Giriş regresyonu

`/auth/session` henüz canlıda olmadığı için yeni zorunlu doğrulama girişte `Bad state` hatasına yol açıyordu. Yalnız 404 yanıtında mevcut Firebase oturumu ve aktif kullanıcı kaydıyla uyum yolu eklendi. 401/403, ağ hatası ve 5xx yanıtında doğrulama atlanmaz; HTML hata sayfası JSON olarak kullanıcıya gösterilmez. Kullanıcı UID'si veya rolü bu yolda değiştirilmez.

### Ana ekran oluşturma regresyonu

`Ara.initState` içine yanlışlıkla eklenen kullanıcı/kurum temizliği, üst `Obx` oluşturulurken reaktif durumu değiştiriyordu. Temizlik yalnız başarılı çıkışa taşındı. `search_page_lifecycle_test.dart` hatayı düzeltmeden önce yeniden üretti; düzeltmeden sonra kullanıcı ve kurum durumunun korunduğunu doğrulayarak geçti.

## Canlıya geçmeden önce

Veri migrasyonu önizlemesi, kurum alanı doldurma, sır taşıma, claim hazırlığı ve indeks dağıtımı gerekir. Backend ve uygulama birlikte güncellenir; erişim kuralları son olarak daraltılır. Gerçek servis sırları ve üretim ayarları bu çalışma sırasında değiştirilmedi. Hesap şifresi kullanılmadı ve gerçek kullanıcı hesabına giriş yapılmadı.

## Son doğrulama

- Flutter: 25 test başarılı.
- Node: 18 test başarılı; emulator testi standart çalıştırmada atlanır.
- Firestore emulator: gerçek kural erişim testi ayrıca başarılı.
- Yönetim ve booking web release paketleri derlendi; `.env` asset bulunmadı.
- Son Dart analizinde 0 error, 25 warning ve 227 info var. Lint temizliği tamamlanmış sayılmaz.
- Canlı `/auth/session` kimlik bilgisi gönderilmeden kontrol edildi ve 404 yanıtı görüldü. Gerçek kullanıcı hesabına giriş yapılmadı.
