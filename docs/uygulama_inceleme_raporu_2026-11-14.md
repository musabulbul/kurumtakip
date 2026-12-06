# Kurum Takip — Uygulama İnceleme ve Geliştirme Raporu

> Bu belge ilk incelemenin anlık görüntüsüdür. 15 Kasım güncel uygulama ve doğrulama durumu için [geliştirme durumuna](gelistirme_durumu_2026-11-15.md) bakın.

Tarih: 14 Kasım 2026  
Kapsam: Flutter yönetim uygulaması, online rezervasyon uygulaması, Node.js servisi, Firestore/Storage kuralları ve mevcut testler.

## 1. Genel değerlendirme

Uygulama; danışan, randevu, paket/seans, tahsilat, stok, personel, prim, SMS ve online rezervasyon gibi birbirini tamamlayan birçok işlevi içeriyor. Bu nedenle en yüksek getirili sonraki adım, yeni modüllerden önce mevcut iş akışlarının güvenilirliğini ve kullanılabilirliğini artırmak.

**Öncelik sırası: veri erişimini güvenceye almak → rezervasyon ve hesap tutarlılığını düzeltmek → sorguları ölçeklendirmek → ekranları sadeleştirmek → yeni özellikler.**

Güçlü taraflar:

- Yönetim ve online rezervasyon için ayrı uygulama girişleri var.
- Yönetim arayüzünde Material 3, ortak alan/buton stilleri ve ekran genişliğine uyarlanan gezinme bulunuyor.
- Takvimde liste görünümü, danışan arama, paket takibi ve raporlar mevcut.
- Bazı parasal işlemlerde batch/transaction ve `FieldValue.increment` kullanılmış; tutarlılık için iyi bir başlangıç.
- Online rezervasyonda adım göstergesi, personel/hizmet seçimi ve hesap bilgileri düşünülmüş.
- Ekran düzeyinde ayrıntılı yetki yardımcıları var; bunların sunucu/veritabanı tarafına taşınması gerekiyor.

## 2. İnceleme yöntemi ve doğrulama sınırları

İnceleme, çalışma dizinindeki mevcut dosyaları esas alır; henüz commit edilmemiş değişiklikler de buna dahildir. Uygulama kodu değiştirilmedi. Yalnızca bu rapor eklendi.

| Kontrol | Sonuç |
|---|---|
| `flutter analyze --no-pub` | 0 error, 22 warning, 223 info; toplam 245 bulgu |
| `flutter test --no-pub` | 4/4 test başarılı |
| Mevcut test kapsamı | Gezinmenin 320, 760, 1440 px genişliklere uyumu ve telefonda büyütülmüş metin |
| `node --check index.js` | Sözdizimi kontrolü başarılı |
| Firestore transaction SDK kontrolü | Yazımdan sonra okumanın hata verdiği yerel SDK üzerinde doğrulandı |

**Sınır:** Gerçek hesapla ekranlar açılarak uçtan uca kullanım, cihazda görsel inceleme, canlı Firebase kurallarının dağıtım durumu ve Cloud Run erişim politikası doğrulanmadı. Tasarım değerlendirmesi widget yapıları ve tema koduna dayanır. “Kodda doğrulandı” ifadesi, canlı sistemde istismar veya üretim verisi üzerinde test yapıldığı anlamına gelmez. Dört testin geçmesi, rezervasyon/finans/güvenlik akışlarının doğrulandığı anlamına gelmiyor.

## 3. Mevcut hatalar ve riskler

Öncelikler: **P0:** veri güvenliği için acil; **P1:** temel iş akışını veya veri doğruluğunu etkileyen; **P2:** performans, bakım ve kullanım kalitesini etkileyen.

### B01 — P0: Kurum verileri herkese açık; kurumlar arası yetki sınırı yok

**Kanıt:** [firestore.rules](../firestore.rules), satır 43, 75–113; [storage.rules](../storage.rules), satır 8.

`kurumlar/{kurumId}/{document=**}` için `allow read: if true` tanımlı. Danışan okumasını oturumla sınırlayan daha özel kural bu geniş izni iptal etmiyor; eşleşen izinlerden biri yeterli. Böylece danışanlar ve alt koleksiyonlardaki veriler de kamuya açık hale geliyor. Kurum belgeleri de açık okunuyor.

Yazma kontrolleri çoğunlukla yalnızca oturum açılmış olmasına bakıyor. Kullanıcı, kurum üyeliği ve rolü denetlenmediği için bir hesabın başka kurumun verilerini veya kullanıcıların rol/yetki alanlarını değiştirmesini kurallar engellemiyor. Storage'da da tüm dosyalar herhangi bir oturum açmış kullanıcıya okunabilir/yazılabilir.

**Öneri:** Varsayılan erişimi kapat; herkese açık kurum profilini ayrı belgede tut. Her özel veri erişiminde kullanıcı UID'si, aktif üyelik, kurum ve işlem yetkisini doğrula. Rol/yetki değişikliklerini güvenilir sunucuya veya dar yönetici kurallarına bağla. Dosya yollarına kurum/kayıt kapsamı, dosya türü ve boyut kontrolleri ekle.

**Kabul ölçütü:** Oturumsuz kullanıcı danışan/finans/personel belgelerini okuyamamalı; A kurumunun kullanıcısı B kurumuna erişememeli; kullanıcı kendi rolünü yükseltememeli. Bunlar emulator testleriyle kanıtlanmalı.

### B02 — P0: Servis sırları istemciye ve açık belgelere taşınıyor

**Kanıt:** [pubspec.yaml](../pubspec.yaml), `.env` asset kaydı; [gemini_api_key_resolver.dart](../lib/core/gemini_api_key_resolver.dart), satır 12–99; [ai_platform_settings_page.dart](../lib/pages/settings/ai_platform_settings_page.dart), satır 85; [kurumlar.dart](../lib/pages/kurumlar.dart), satır 464.

Gemini anahtarı istemci tarafından `.env`, derleme tanımı veya `sistem/ai_ayarlari` belgesinden okunuyor. Bu belge mevcut kurallarda herkese açık. SMS sağlayıcı şifresi de açık okunabilen kurum belgesine kaydediliyor. Alanlar gerçek sırlarla doldurulmuşsa bu sırlar açığa çıkar. Gerçek anahtar değerleri incelenmedi veya rapora alınmadı.

**Öneri:** Gemini/SMS çağrılarını yetkilendirilmiş backend üzerinden yap; sırları sunucuda tut. Genel ayarları gizli ayarlardan ayır. İstemciye ulaşmış gerçek anahtarları taşıma sonrasında yenile. Firebase istemci yapılandırması ile ücretli servis sırlarını aynı kategoride değerlendirme.

### B03 — P0: SMS doğrulaması telefon sahipliğini kanıtlamıyor

**Kanıt:** [index.js](../index.js), satır 725 ve 826; [phone_verification_service.dart](../lib/services/phone_verification_service.dart), satır 68–88.

OTP uçları üretilen kodu HTTP yanıtında `code` olarak döndürüyor. İstemci doğrulamayı iki metni karşılaştırarak yapıyor. Dolayısıyla SMS'i almadan ağ yanıtındaki kodla doğrulamayı geçmek mümkün. Aynı yaklaşım kurum kayıt akışında da bulunuyor.

Ek olarak `phone_only` akışı telefon bilgisiyle müşteri hesabına ilerliyor; doğum tarihi boş olan kayıtta girilen tarih doğrulama yerine kayda yazılabiliyor: [booking_flow_controller.dart](../lib/booking/controllers/booking_flow_controller.dart), satır 140–196. Bu akışlar hesap ekstresi gibi özel bilgilere erişim için yeterli güven sağlamıyor.

**Öneri:** Kod yerine challenge ID döndür; kodu sunucuda süreli ve tek kullanımlık doğrula. Deneme/gönderim sınırı uygula. Başarıda kurum ve danışanla sınırlı kısa ömürlü oturum üret. Hesap bilgilerini bu oturumla sun. Telefon/doğum tarihi modunu özel veriye erişim yetkisi olarak kullanma.

### B04 — P0: SMS ve bildirim API'lerinde uygulama düzeyinde yetkilendirme yok

**Kanıt:** [index.js](../index.js), satır 563, 666, 763, 835, 888, 1026, 1606 ve 1643.

Servis; gelen kurum/kullanıcı kimliklerini kullanıyor, fakat dosyada Firebase token doğrulaması ve kurum üyeliği kontrolü bulunmuyor. HTTP katmanı dışarıdan erişilebiliyorsa yetkisiz SMS gönderimi, bildirim üretimi ve iş tetikleme riski var. Kodda OTP gönderimi için hız sınırı da görülmüyor. Canlı IAM/API gateway koruması incelenmediğinden dış erişimin mevcut durumu kesinleştirilmedi.

**Öneri:** Yönetim uçlarına token + aktif kurum üyeliği + işlem yetkisi; zamanlanmış işlere servis kimliği; herkese açık OTP/rezervasyona doğrulama ve kötüye kullanım sınırları uygula. CORS ayarını kimlik doğrulama yerine kullanma.

### B05 — P1: Birden fazla zaman dilimli rezervasyonda transaction sırası hatalı

**Kanıt:** [index.js](../index.js), satır 1190 ve 1512–1532.

Kilit döngüsü `tx.get(lockRef)` ardından `tx.set(lockRef, ...)` yapıyor. İkinci kilide geçildiğinde ilk yazımdan sonra okuma deneniyor. Örneğin 15 dakikalık dilimlerle 30 dakikalık randevu bu yolu tetikler. Kurulu Firestore SDK'sı bu sırada “Firestore transactions require all reads to be executed before all writes.” hatası üretiyor; davranış yerel olarak doğrulandı.

**Öneri:** Önce bütün kilitleri/ilgili belgeleri oku ve doğrula; ardından bütün yazmaları gerçekleştir. 15/30/60 dakikalık randevu ve eşzamanlı iki istek için entegrasyon testi ekle.

### B06 — P1: Backend başarısız olunca rezervasyon korumaları atlanıyor

**Kanıt:** [booking_api_service.dart](../lib/services/booking_api_service.dart), satır 83–195.

Tanımlı iş hataları dışındaki HTTP hataları ve ağ hataları doğrudan Firestore yazımına düşüyor. Bu yazımda atomik müsaitlik kontrolü veya kilit yok. API adresi verilmediğinde de aynı yol kullanılıyor. B05'in ürettiği 500 hatası bu yolu tetikleyebilir. Sunucu kaydı oluşturup yanıt kaybolursa yeniden doğrudan yazım ikinci kayıt üretebilir.

**Öneri:** Rezervasyon oluşturmada tek yetkili sunucu yolu kullan. Hata durumunda güvenli tekrar deneme ve anlaşılır mesaj göster. Her istek için benzersiz işlem anahtarı kullan; tekrar gönderim aynı rezervasyonu dönmeli. Doğrudan public rezervasyon oluşturma iznini kapat.

### B07 — P1: Rezervasyon oluşturma uç noktası iş kurallarını tam doğrulamıyor

**Kanıt:** [index.js](../index.js), `/booking/availability` satır 1201 ve `/booking/create` satır 1384.

Müsaitlik hesabında hizmet ve çalışma saatleri okunurken oluşturma yolunda hizmetin aktifliği, süre, çalışma saati, danışanın kuruma aitliği ve paket hakkı aynı kapsamda doğrulanmıyor. Birçok alan doğrudan istek gövdesinden kabul ediliyor. Ayrıca farklı mekan olduğunda çakışma kontrolü erken çıkıyor; aynı personelin farklı mekanlarda eşzamanlı atanması ayrıca değerlendirilmelidir.

**Öneri:** Oluşturma sırasında hizmet/personel/mekan/paket bilgilerini sunucudan çöz; süreyi sunucu hesaplasın. Personel meşguliyeti ve mekan kapasitesini ayrı kaynak kısıtları olarak kontrol et. İstek saati ve `bookingDate` tutarlılığını da doğrula.

### B08 — P1: Pasif hesap kontrolü oturum geri yüklemede uygulanmıyor

**Kanıt:** [auth_service.dart](../lib/services/auth_service.dart), satır 58–86; [admin_app.dart](../lib/admin/admin_app.dart), `_handleAuthState`; [home_page.dart](../lib/pages/home_page.dart), `_recoverSessionFromAuth`.

Şifreyle girişte `pasif` ve `ayrildi` durumları reddediliyor. Mevcut Auth oturumundan açılışta ise kullanıcı bulunup ana ekrana yönlendiriliyor; aynı durum kontrolü yapılmıyor. Daha önce giriş yapmış ve sonra pasifleştirilmiş kullanıcı bu yoldan uygulamaya girebilir. Mevcut veritabanı kuralları da aktiflik denetlemiyor.

**Öneri:** UID temelli tek oturum/yetki doğrulama katmanı oluştur. Açılış, bağlantı yenileme ve hassas işlemlerde aktifliği kontrol et; asıl erişim engelini backend/kurallarda uygula.

### B09 — P1: Online hesap ekranında borç işareti ters yorumlanıyor

**Kanıt:** [danisan_profil.dart](../lib/pages/danisan_profil.dart), satır 4839 ve 7378; [org_booking_page.dart](../lib/booking/pages/org_booking_page.dart), satır 2445–2455.

Tamamlanan ücretli işlem `bakiye` değerini artırıyor; ödeme azaltıyor. Buna karşın online ekran negatif değeri kırmızı ve “borç”, pozitif değeri yeşil ve “bakiye” olarak gösteriyor.

**Örnek:** 1.000 TL hizmet, ödeme yok → veri `+1000`; mevcut online ekran yeşil bakiye gösterir. Fazla ödeme sonrası `-200` → “borç” gösterir.

**Öneri:** Tek işaret standardı belirle; `borç`, `tahsilat`, `net bakiye`, `danışan alacağı` anlamlarını tüm ekranlarda ortak hesaplama/sunum işleviyle kullan. Bu iki örneği test et.

### B10 — P1: İşlem tamamlama, stok ve stok hareketi aynı bütünlükte kaydedilmiyor

**Kanıt:** [danisan_profil.dart](../lib/pages/danisan_profil.dart), satır 4789–4910.

Hizmet ve bakiye önce kaydediliyor; malzeme stok düşümü sonradan yapılıyor; stok hareketi de ayrı yazılıyor. Malzeme hataları sessizce yutuluyor. Böylece “işlem başarılı” olduğu halde stok değişmemiş veya stok düşmüşken hareket kaydı yazılmamış olabilir. Bu tüketim yolunda yeterli stok kontrolü de yok.

İşlem belgesi her çağrıda rastgele ID alıyor. İki personelin aynı randevu işlemini eşzamanlı tamamlamasını engelleyen sunucu tarafı benzersizlik kontrolü bu metotta yok; arayüzde düğmenin kapatılması bunu tek başına çözmez.

**Öneri:** Randevu + işlem kimliğinden benzersiz tamamlama anahtarı üret. Bakiye, paket hakkı, stok ve hareketi tek atomik iş akışında kaydet; ayrık yapılacaksa açık “stok eşitleme bekliyor” durumu ve yeniden işleme mekanizması kullan.

### B11 — P1: “Danışanı kalıcı sil” işlemi ilişkili verileri kapsamıyor

**Kanıt:** [danisan_profil.dart](../lib/pages/danisan_profil.dart), satır 8437–8474.

Silme işlemi ek bilgi belgeleri ve ana danışan belgesini siliyor. İşlemler, ödemeler, paketler ve kurum seviyesindeki randevular için kapsamlı temizleme/ilişki çözme yapılmıyor. Sonuçta danışan listeden kaybolurken rapor ve randevularda artık kayıtlar kalabilir.

**Öneri:** Operasyonel kullanımda arşivle/pasifleştir yaklaşımı kullan. Kalıcı silmeyi ilişkili kayıtların etkisini gösteren, sunucuda kontrollü yürütülen ayrı süreç yap. Finansal geçmişi rastgele silmek yerine saklama ve anonimleştirme kararlarını ayrıca tanımla.

### B12 — P1/P2: Takvim ve raporlar tüm kurumların koleksiyonlarını indiriyor

**Kanıt:** [ara.dart](../lib/pages/ara.dart), satır 990; [islemler_raporu_page.dart](../lib/pages/raporlar/islemler_raporu_page.dart), satır 49; [odemeler_raporu_page.dart](../lib/pages/raporlar/odemeler_raporu_page.dart), satır 66.

`collectionGroup('islemler').snapshots()` ve ödeme eşdeğeri kurum/tarih sınırı olmadan çalışıyor. Raporlar sonradan istemcide kuruma göre ayıklıyor. Bu, verinin cihaza gelmesini engellemez; ayrıca geçmiş büyüdükçe okuma maliyeti ve ekran açılış yükü artar.

**Öneri:** İşlem belgelerine güvenilir `kurumId` alanı ekle; kurum ve tarih aralığını sorguda uygula. Uygun indeksler, sayfalama ve özet belgeleri kullan. Kural sıkılaştırmasıyla sorgu değişikliklerini birlikte planla; aksi halde mevcut ekranlar erişim hatası verir.

### B13 — P2: Detaylı aramada her danışan için ayrı paket sorgusu var

**Kanıt:** [detayli_ara.dart](../lib/pages/detayli_ara.dart), satır 85–145.

Tüm danışanlar dinleniyor; her güncellemede her danışan için sırayla aktif paket sorgusu yapılıyor. Örneğin 1.000 danışan, ilk liste sorgusuna ek 1.000 paket sorgusu anlamına geliyor. Önceki asenkron çağrının kurum değişiminden sonra sonuç yazmasını engelleyen istek/kurum sürümü kontrolü de yok.

**Öneri:** Danışan özetinde aktif paket sayısını güvenilir biçimde güncelle; listeyi sayfala. Güncel sorguya ait olmayan sonuçları reddet. Önce okuma sayısını ve açılış süresini ölç, sonra hedef koy.

### B14 — P2: Kurum yükleme başarısızlığında eski kurum verisi kalıyor

**Kanıt:** [institution_controller.dart](../lib/controllers/institution_controller.dart), satır 14–49.

Belge yoksa veya okuma hata verirse mevcut `data` ve `currentInstitutionId` temizlenmiyor; hata sessizce yutuluyor. `switchInstitution` ise yüklemenin başarısını bilmeden geçiş bilgisini güncelliyor. Ekranda seçilen kurumla kullanılan veri farklılaşabilir.

**Öneri:** Yükleme işlemi başarı/hata sonucu dönsün. Kurum geçişini tüm durum verileri hazır olduğunda atomik uygula; başarısızlıkta eski kuruma dönüldüğünü açıkça göster veya ekranı bloke et.

### B15 — P2: Danışan güncellemesi adresi istemeden silebilir

**Kanıt:** [customer_service.dart](../lib/services/customer_service.dart), satır 123–145.

`upsertCustomer`, adres verilmediğinde `adres: ''` yazıyor. Mevcut kaydı adres alanı olmadan güncellemek kayıtlı adresi boşaltır. Telefonla varlık sorgusu ve yeni kayıt yazımı da atomik değil; eşzamanlı istekler mükerrer danışan oluşturabilir.

**Öneri:** Güncellemede yalnızca gönderilen alanları değiştir; açık “temizle” eylemini ayrı temsil et. Kurum + normalize telefon için sunucuda benzersizlik/transaction stratejisi kur.

### B16 — P2: Kullanıcıya sunulan bazı gezinme davranışları eksik

**Kanıt:** [ara.dart](../lib/pages/ara.dart), satır 302–305; [home_page.dart](../lib/pages/home_page.dart), satır 236–258.

Menüde “Profilim” var fakat `onTap` yorum satırında; öğe çalışmıyor. Ana sekmede yalnız seçili widget tutulduğu için sekme değişimlerinde alt ekran durumu yeniden oluşabilir; arama ve takvim seçimlerinin korunması test edilmeli.

**Öneri:** Profil bağlantısını tamamla. Sekme durumunu kontrollü sakla; görünmeyen sayfalarda gereksiz veri aboneliklerini açık bırakmadan tarih/filtre/arama durumunu koru.

## 4. Tasarım ve kullanıcı deneyimi önerileri

Bu öneriler kodda görülen yapıya dayanır. Gerçek cihazda taşma, kontrast ve dokunma kolaylığı ayrıca doğrulanmalıdır.

| Alan | Mevcut gözlem | Önerilen geliştirme | Kullanıcıya katkı |
|---|---|---|---|
| Bilgi mimarisi | Takvim, Detaylı Arama, Raporlar ana menüde; stok raporların içinde | Masaüstünde Takvim, Danışanlar, Finans, Stok, Personel, Ayarlar grupları; mobilde ana 3–4 eylem ve Diğer | Operasyonel işlemler kolay bulunur |
| Takvim | Arama girilince takvim alanı sonuç listesine dönüşüyor | Masaüstünde takvim yanında danışan paneli; mobilde hızlı arama katmanı | Kullanıcı randevu bağlamını kaybetmez |
| Mobil takvim | Izgara ve liste modu var; bazı hücre metinleri 9 px | Telefonda günlük ajanda modunu öne çıkar; ızgarayı seçenek olarak koru; ayrıntıları dokunmayla aç | Küçük ekranda okunabilirlik artar |
| Danışan profili | Çok sayıda iş akışı aynı büyük sayfada | Üstte isim/iletişim/borç özeti; altında Genel, Randevular, Paketler, Hesap, Fotoğraflar bölümleri | Bilgi tarama ve işlem bulma hızlanır |
| Rapor ana sayfası | “Genel bakış” başlığı altında yönlendirme kartları var | Bugünkü tahsilat, açık alacak, doluluk, iptal ve azalan stok özetleri; karta dokununca ilgili filtreli rapor | Sayfa karar vermeyi destekler |
| Ana eylemler | Randevu oluşturma ikon ve slot seçimine bağlı | Bağlama göre “Randevu oluştur”, “Ödeme al”, “İşlemi tamamla” metinli birincil eylemler | Öğrenme ihtiyacı azalır |
| Tema tutarlılığı | Ana uygulama Material 3; giriş için ayrı eski tema; bazı sabit renkler | Ortak renk, boşluk, yazı ve durum bileşenlerini giriş dahil yaygınlaştır | Ürün bütünlüğü artar |
| Hata/yükleme durumları | Bazı hatalar konsolda veya sessiz; bazı ekranlarda yalnız mesaj var | Hata + tekrar dene; boş durum + sonraki adım; uzun işlemde yükleme durumu | Kullanıcı ne yapacağını bilir |
| Kurum geçişi | Temsil/geçiş desteği var | Sürekli görünür aktif kurum/rol etiketi; temsil modunda belirgin bant | Yanlış kurumda işlem yapma riski azalır |
| Erişilebilirlik | Gezinmede büyütülmüş metin testi var | Ana akışlarda %200 metin, klavye odağı, ekran okuyucu etiketleri ve renge ek durum metinleri | Daha geniş kullanıcı kitlesi ve daha az hata |

Önerilen görsel yön: mevcut mavi temayı koruyan sade bir işletme paneli; açık zemin, belirgin bölüm başlıkları, az sayıda vurgu rengi, tutarlı durum rozetleri. Koyu tema eklemeden önce sabit renkleri ve mevcut ekran tutarlılığını düzeltmek daha faydalı.

## 5. İşlevsel geliştirme fırsatları

Mevcut paket, stok, prim, SMS, dışa aktarma ve rezervasyon özelliklerini yeniden eklemek yerine aşağıdaki tamamlamalar önerilir.

| Öncelik | Geliştirme | Kapsam / beklenen fayda |
|---|---|---|
| Yüksek | Randevu yaşam döngüsü | Bekliyor, onaylandı, geldi, tamamlandı, iptal, gelmedi durumları; izinli geçişler; değişiklik geçmişi |
| Yüksek | Güvenli müşteri portalı | Doğrulanmış oturumla yalnız kendi randevu/paket/hesabı; süre kurallı iptal ve yeniden planlama |
| Yüksek | İşlem denetim kaydı | Kim, hangi kurumda, hangi kaydı, ne zaman değiştirdi; fiyat, tahsilat, yetki ve stok hareketlerinde izlenebilirlik |
| Yüksek | Hesap mutabakatı | Tahakkuk/tahsilat/iade/iskonto ayrımı; dönem ekstresi; bakiye ile hareket toplamının otomatik karşılaştırılması |
| Yüksek | Kurulum rehberi | Mevcut bilgilendirme penceresini tamamlanabilir kontrol listesine dönüştür: kurum, mekan, hizmet, personel, saat, mesaj, rezervasyon testi |
| Orta | Bekleme listesi | İptal olan saat için uygun danışanları sıraya göre öner; çakışmasız onay süreci |
| Orta | Paket ve stok uyarıları | Seansı azalan/süresi yaklaşan paketler, kritik stok ve başarısız stok eşitlemeleri için eylem listesi |
| Orta | Hatırlatma operasyonu | Mevcut SMS hatırlatmalarına gönderim geçmişi, tekrar deneme, hata nedeni ve mükerrer gönderim koruması |
| Orta | Dönem karşılaştırmalı göstergeler | Doluluk, gelmeme oranı, hizmet/personel dağılımı, tahsilat ve açık alacak; ciro ve tahsilatı ayrı sun |
| Orta | Veri aktarım kalitesi | Toplu aktarımda önizleme, satır bazlı hata, telefon normalizasyonu ve mükerrer kontrolü |
| Sonraki | Yapay zekâ asistanının güvenilirliği | Gerçek müsaitliği araç çağrısıyla sorgula; kayıt öncesi özet/onay; başarısız çağrıda açık hata; maliyet ve işlem kaydı |

## 6. Teknik bakım ve mimari

`danisan_profil.dart` 10.403, `ara.dart` 3.194, `org_booking_page.dart` 2.828, `stok_page.dart` 2.595 satır. Sorun yalnız uzunluk değil: veri erişimi, hesaplama ve arayüz aynı yerde olduğunda aynı iş kuralı farklı ekranlarda farklı uygulanabiliyor.

Önerilen küçük ve kademeli ayrıştırma:

1. Rezervasyon oluşturma/tamamlama, ödeme ve stok hareketini test edilebilir iş servislerine ayır.
2. Danışan, randevu, ödeme, paket ve stok için ortak tipli modeller kullan; dağınık `Map<String, dynamic>` alanlarını azalt.
3. Borç işareti, telefon, tarih/saat, rol ve rezervasyon durumlarını tek yerde tanımla. Farklı saat dilimlerinde rezervasyon görüntüleme/bildirim testi ekle.
4. Para hesabında kuruş bazlı tamsayı veya kesin ondalık yaklaşımı değerlendir; mevcut veriler için kontrollü dönüşüm planı oluştur.
5. `kurumlar`/`orgs` ve `rezervasyonlar`/`bookings` yollarının hangi amaçla kullanıldığını belgeleyip tek doğruluk kaynağını belirle.
6. Sessiz `catch` bloklarını, kullanıcıya uygun hata durumu ve kişisel veri içermeyen yapılandırılmış hata kaydıyla değiştir.
7. Analizde önce 22 uyarıyı ve asenkron bağlam kullanımını ele al; 223 bilgi/lint bulgusunu topluca “çalışma hatası” olarak değerlendirme.
8. README'yi gerçek kurulum, üç giriş dosyası, backend ayarları, emulator, test ve dağıtım adımlarıyla yenile. Sır değerlerini örnek dosyalara koyma.

## 7. Uygulama sırası ve tamamlanma ölçütleri

Süreler tek geliştirici için kaba planlama aralıklarıdır; veri taşıma, canlı dağıtım ve tasarım kararlarıyla değişir.

| Aşama | İşler | Yaklaşık süre | Çıkış ölçütü |
|---|---|---|---|
| 1 — Güvenlik | B01–B04; özel/genel belge ayrımı; güvenli OTP; API yetkileri | 1–2 hafta | Kurumlar arası ve oturumsuz erişim testleri geçer; istemcide servis sırrı yok |
| 2 — İşlem doğruluğu | B05–B11, B15; tek rezervasyon yolu; tekrar gönderim koruması; bakiye ve stok | 1–2 hafta | Eşzamanlı istekler çift kayıt üretmez; hesap/stok senaryoları tutarlı |
| 3 — Performans ve durum | B12–B14, B16; sınırlı sorgu, sayfalama, kurum/sekme durumu | 1 hafta | Veri hacmi büyüdüğünde yalnız gerekli sayfa/aralık okunur; eski kurum sonucu görünmez |
| 4 — Kullanıcı deneyimi | Danışan profili, mobil ajanda, özet göstergeler, hata durumları | 1–2 hafta | Mobil/masaüstü ana akış testleri ve büyütülmüş metin kontrolleri geçer |
| 5 — Yeni işlevler | Portal, bekleme listesi, operasyon uyarıları ve rapor derinliği | Ayrı kapsam | Kullanım verisine göre seçilen özelliklerin başarı ölçütleri sağlanır |

Güvenlik kurallarını tek başına sıkılaştırıp dağıtmak mevcut public rezervasyon ve genel koleksiyon sorgularını bozabilir. Önce yeni API/veri yolları ve uygun sorgular hazırlanmalı, emulator üzerinde birlikte doğrulanmalı, ardından kontrollü geçiş yapılmalıdır.

## 8. Öncelikli doğrulama senaryoları

- A kurumu kullanıcısı B kurumunun danışan, dosya, finans ve personel verilerini okuyamaz/yazamaz.
- Oturumsuz kullanıcı genel profil/hizmet dışında özel veri alamaz; OTP HTTP yanıtında kod bulunmaz.
- Süresi dolmuş veya daha önce kullanılmış OTP reddedilir; farklı danışan için oturum kullanılamaz.
- Aynı saate iki eşzamanlı rezervasyon isteğinden yalnız uygun olan kabul edilir; 30/60 dakikalık randevular transaction hatası üretmez.
- Sunucu kaydı yaptıktan sonra yanıt kaybolsa bile tekrar deneme tek rezervasyon döndürür.
- Kapalı gün, izinli personel, geçersiz hizmet/süre ve tükenmiş paket hakkı sunucuda reddedilir.
- Önceden giriş yapmış pasif personel uygulamayı yenileyerek erişim kazanamaz.
- 1.000 TL hizmet + 400 TL ödeme = 600 TL borç; 1.200 TL ödeme = 200 TL danışan alacağı; bütün ekranlar aynı sonucu gösterir.
- İki personel aynı işlemi tamamlayınca tek tahakkuk, tek paket kullanımı ve tek stok hareketi oluşur.
- Stok hatası başarı olarak gizlenmez; silinen/arşivlenen danışanın ilişkili kayıt davranışı tanımlıdır.
- Kurum değişirken geciken sorgu eski kurum verisini yeni ekrana taşımaz.
- 320 px telefon, 760 px tablet ve geniş masaüstünde randevu, ödeme ve profil ana akışları; %200 metin ve klavye erişimi denenir.

**İlk geliştirme paketi önerisi:** B01–B06 ile B09'u öne al. Bunlar hem veri güvenliği hem de günlük rezervasyon/tahsilat güveni açısından en yüksek etkiye sahip. Görsel yenilemeyi bu temel üzerinde yapmak, sonradan ekranları tekrar değiştirme ihtiyacını azaltır.
