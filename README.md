# MEBS Kurum Takip

Flutter yönetim uygulaması, OTP doğrulamalı online randevu uygulaması ve Node.js SMS/rezervasyon servisi.

## Yerel geliştirme

Flutter/Dart sürümü `pubspec.yaml` ile uyumlu olmalıdır. `flutter pub get` sonrasında yönetim için `flutter run -t lib/main.dart`, rezervasyon için `flutter run -t lib/main_booking.dart` çalıştırılır.

Backend: `npm ci` ve `npm start`. Üretimde kimlik doğrulaması Application Default Credentials/Cloud Run hizmet hesabıyla yapılır; servis hesabı anahtarları uygulamaya eklenmez. Sunucu kodunun giriş noktası `index.js`, yardımcı modülleri `server/` dizinidir.

## Yapılandırma

Flutter derleme tanımları: `SMS_SERVICE_URL`, `BOOKING_API_BASE_URL`, `NOTIFICATION_URL`. Aynı güncel backend adresini göstermelidir; verilmeyenler `SMS_SERVICE_URL` (varsayılan Cloud Run adresi) ile aynı backend'i kullanır. Gemini anahtarı Flutter'a verilmez; `.env` asset olarak paketlenmez.

Sunucu değişkenleri: `GEMINI_API_KEY`, isteğe bağlı `GEMINI_TEXT_MODEL`, `GEMINI_TTS_MODEL`, `DEFAULT_TIME_ZONE=Europe/Istanbul`; platform yöneticileri için virgülle ayrılmış `PLATFORM_ADMIN_UIDS`; zamanlayıcı için `JOBS_OIDC_AUDIENCE` ve `JOBS_SERVICE_ACCOUNT_EMAIL`. Gemini/SMS sırları ayrıca yalnız sunucunun eriştiği `serverSecrets` belgelerinde saklanabilir.

Kurum kaydındaki doğrulama kodu, Mebs'in kendi WhatsApp numarası ayarlıysa önce WhatsApp'tan (onaylı `giris_kodu` kimlik doğrulama şablonu) gönderilir; ayarlı değilse, gönderim başarısız olursa veya kullanıcı "SMS ile gönder" derse sistem kurumunun SMS hesabı kullanılır. Ayarlar: `PLATFORM_WHATSAPP_PHONE_NUMBER_ID`, `PLATFORM_WHATSAPP_ACCESS_TOKEN` (yoksa `WHATSAPP_ACCESS_TOKEN`), isteğe bağlı `PLATFORM_WHATSAPP_OTP_TEMPLATE` (varsayılan `giris_kodu`) ve `PLATFORM_WHATSAPP_OTP_LANGUAGE` (varsayılan `tr`).

Hesap ve paket ödemeleri Stripe Checkout ile alınır (satıcı Mebs Tech OÜ): `STRIPE_SECRET_KEY` (`sk_test_…` / `sk_live_…`) ve `STRIPE_WEBHOOK_SECRET` (`whsec_…`). Stripe panelinde webhook adresi `PUBLIC_API_BASE_URL/billing/stripe/webhook`, olaylar `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `checkout.session.async_payment_failed`, `checkout.session.expired`. Stripe ayarlı değilse yedek olarak iyzico kullanılır: `IYZICO_API_KEY`, `IYZICO_SECRET_KEY`, `IYZICO_BASE_URL` (varsayılanı yoktur). Ödeme dönüşü için sunucunun dışarıdan erişilen adresi `PUBLIC_API_BASE_URL` ve yönetim web adresi `ADMIN_WEB_URL` gerekir. Bunlar eksikse Hesabım sayfası açılır ama ödeme kapalı görünür. Paket fiyatları `server/billing_catalog.js` içindedir. Yasal sayfalar `web/yasal/` altındadır (yönetim ve randevu sitelerinde `/yasal/…` olarak yayınlanır); içerikleri değişince `server/billing.js` içindeki `TERMS_VERSION` artırılmalıdır. Satın alma, sözleşme onayı olmadan başlatılamaz; onaylanan sürüm ödeme kaydında saklanır. Hesap ve ödeme kayıtları `kurumHesaplari` koleksiyonunda tutulur ve yalnız sunucu tarafından yazılır.

## Doğrulama

- `flutter analyze --no-pub`: hata ve mevcut lint durumunu gösterir.
- `flutter test --no-pub`: birim, HTTP ve gezinme testleri.
- `npm test`: Node iş kuralı ve yetki testleri. Emulator testi normal çalıştırmada atlanır.
- Java 21+ ile `firebase emulators:exec --config firebase.emulators.json --project demo-kurum --only firestore 'node --test test/firestore_rules.integration.test.js'`: üretime bağlanmadan gerçek Firestore kural testleri.

## Güvenli sürüm geçişi

Backend, uygulama ve kurallar birlikte ele alınmalıdır. Yeni kuralları tek başına dağıtmayın. Ayrıntılı geçiş sırası ve doğrulama sınırları [geçiş belgesinde](docs/guvenlik_gecis_durumu.md) bulunur.

Mevcut verileri hazırlamak için `node scripts/migrate_security_data.mjs --project=PROJECT_ID` salt okunur önizleme yapar. `--apply` kurum alanlarını doldurur, UID eşleştirmelerini/claim'leri hazırlar, eski servis sırlarını özel alana ve personel maaşlarını `kullanicilar/{id}/ozel/maas` kaydına taşır. Script gerçek proje için bu çalışma sırasında çalıştırılmadı.

[İlk inceleme raporu](docs/uygulama_inceleme_raporu_2026-11-14.md) ilk bulguları; [geliştirme durumu](docs/gelistirme_durumu_2026-11-15.md) uygulanan değişiklikleri ve kalan işleri gösterir.
