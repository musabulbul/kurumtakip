# Güvenlik sürüm geçişi — 15 Kasım 2026

Değişiklikler yereldir. Canlı backend, Hosting, Firestore/Storage kuralları ve gerçek servis anahtarları değiştirilmedi. Bulguların ayrıntılı durumu [geliştirme durumunda](gelistirme_durumu_2026-11-15.md) bulunur.

## Hazırlanan yapı

- `/auth/session`: Firebase UID'sini tek bir aktif personel belgesine bağlar ve `staffDocId` claim'ini sunucuda verir. Platform yöneticisi ayrı `PLATFORM_ADMIN_UIDS` izin listesinden belirlenir.
- Firestore ve Storage kuralları kurum üyeliğini ve canlı kullanıcı durumunu kontrol eder; kendi rol/UID/yetki yükseltmesini, oturumsuz özel veri erişimini ve kurumlar arası erişimi kapatır.
- `/public/bootstrap`: kurum profili, online hizmetler, mekanlar ve yalnız public personel adlarını döndürür; sır/telefon/TCKN içeren personel belgelerini döndürmez.
- OTP kodu yanıt içinde dönmez. Kod süreli/tek kullanımlı ve deneme sınırına tabidir. Doğrulanmış telefon için yarım saatlik kurum oturumu verilir.
- `/booking/customer`, `/booking/customer/save`, `/booking/customer-records`, `/booking/create`, `/booking/cancel`: telefon ve kurum oturumuyla özel veri/kayıt/iptal işlemleri.
- `/registration/provision`: doğrulanmış kayıt oturumuyla kurum/yönetici oluşturur; istemci kurum veya yönetici yetkisini kendi başına oluşturmaz.
- `/admin/reservations/save`, `/admin/reservations/materials`, `/admin/reservations/action`, `/admin/packages/use`: yönetim kaydı, hedefli malzeme değişimi, iptal/bloklama ve ayrılmamış paket hakkı kullanımı.
- `/admin/secrets`: yalnız platform yöneticisi servis sırlarını `serverSecrets` alanına yazar. Public uygulama doğrudan Gemini anahtarı okumaz; `/ai/generate` proxy'sini kullanır.
- Zamanlanmış işler Google OIDC ve tek hizmet hesabıyla korunur. [Zamanlayıcı ayarları](zamanlanmis_is_kimlik_dogrulamasi.md).

## Dağıtım sırası

1. Gerçek proje verisinin yedeğini alın; `PLATFORM_ADMIN_UIDS` için doğru Auth UID'lerini belirleyin. Eksik veya mükerrer kullanıcı UID eşleşmelerini inceleyin.
2. `node scripts/migrate_security_data.mjs --project=PROJECT_ID` ile önizleme yapın. Script gerçek alan değerlerini loglamaz. İnceledikten sonra `--apply`, raporların `kurumId` alanını doldurur, sırları özel belgeye taşır ve personel claim'lerini hazırlar. Bu komut gerçek projede henüz çalıştırılmadı.
3. Güncel `index.js` + `server/` içeren Docker backend'i dağıtın. Gemini ve zamanlayıcı ortam değişkenlerini hazırlayın. Tüm Flutter API adreslerini bu servise yönlendirin.
4. `firestore.indexes.json` indekslerini dağıtıp hazır olmalarını bekleyin. `kurumId` alanı olmayan eski belgeler yeni sorgularda görünmez; migrasyonu atlamayın.
5. Yönetim ve booking uygulamalarını aynı API adresleriyle derleyip dağıtın. `.env` artık asset değildir; eski artefaktları kullanmayın.
6. Oturum, kurum kaydı, personel, danışan, ödeme, paket, randevu, dosya ve bildirim akışlarını test ortamında deneyin. Firestore/Storage kurallarını son olarak birlikte devreye alın; eski uygulama sürümlerini güncelleyin.
7. İstemcilere geçmişte ulaşmış Gemini/SMS anahtarlarını sağlayıcıda yenileyin. Firestore'da `expiresAt` alanı için `otpChallenges`, `verifiedPhoneSessions`, `apiRateLimits` TTL politikalarını tanımlayın. Mevcut Storage indirme token'ları kurallardan bağımsız erişim sağlayabilir; private dosyaların eski public URL/token'larını gözden geçirin.

## Mevcut canlı sunucuyla uyum

Canlı sunucuda `/auth/session` 404 olduğu doğrulandı. Yerel giriş düzeltmesi yalnız bu durumda aktif Firebase kullanıcı kaydını doğrulayarak eski sürümle uyumluluk sağlar. Açık yetki reddinde veya sunucu hatasında geri dönüş kullanılmaz. Yeni özel API'ler için backend dağıtımı gereklidir; yalnız frontend yayınlamak yeterli değildir.

## Doğrulama sınırı

Yerel Firestore emulator testleri oturumsuz erişim, kurum sınırı, pasif kullanıcı, sahte personel belge kimliği ve rol yükseltme reddini doğrular. Node iş kuralı testleri ile Flutter birim/HTTP testleri ayrıca çalıştırılır. Gerçek SMS sağlayıcısı, üretim IAM, Cloud Scheduler, Storage URL iptali ve çok cihazlı eşzamanlı işlemler test edilmiş sayılmaz.
