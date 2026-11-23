# Zamanlanmış SMS işleri için kimlik doğrulaması

`/jobs/reminders/send` ve `/jobs/birthdays/send` yalnız Google tarafından imzalanmış OIDC kimlik belirteciyle çalışır. Yönetim uygulamasının Firebase oturumu bu uçlar için kullanılmaz.

## Sunucu ayarları

- `JOBS_OIDC_AUDIENCE`: Cloud Run servisinin tam HTTPS temel adresi. Değer, zamanlayıcıdaki OIDC audience ile birebir aynı olmalıdır.
- `JOBS_SERVICE_ACCOUNT_EMAIL`: yalnız bu işleri çalıştıracak hizmet hesabının tam e-posta adresi (`...gserviceaccount.com`).

Yapılandırma eksikse uçlar `503 job_auth_not_configured` döner ve veri okumaz/SMS göndermez. Belirteç yoksa veya imza, süre, issuer ya da audience doğrulaması başarısızsa `401`; hesap eşleşmezse `403` döner. Belirteçler loglanmaz.

## Cloud Scheduler ayarları

İki iş için de HTTP yöntemi POST olmalı. URL olarak servis adresine ilgili yol eklenir. Kimlik doğrulama türü OIDC seçilir; yukarıdaki hizmet hesabı ve audience kullanılır. JSON gövdesi tüm kurumları işlemek için `{}`, tek kurum için `{"kurum_id":"KURUM_KODU"}` olabilir. İçerik türü `application/json` olmalıdır.

Cloud Run ayrıca IAM ile korunuyorsa zamanlayıcının hizmet hesabına o servis için çağırma yetkisi verilmelidir. Mevcut servis herkese açık olsa bile bu iki yol uygulama içinde OIDC kontrolü yapar.

## Geçiş ve doğrulama

Yeni sürümü dağıtmadan önce zamanlayıcının OIDC ayarları ve iki ortam değişkeni birlikte hazırlanmalıdır. Eski kimliksiz zamanlayıcı çağrıları bu sürümde reddedilir. Bu çalışma canlı zamanlayıcıyı veya Cloud Run ayarlarını değiştirmez.

Yerel testler yetki ara katmanını sahte kimlik doğrulayıcıyla sınar; gerçek Google imzası ve Cloud Scheduler/Cloud Run bağlantısı test ortamında ayrıca doğrulanmalıdır. Doğrulama komutu: `node --test test/*.test.js`.
