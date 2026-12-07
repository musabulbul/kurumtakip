# WhatsApp mesaj şablonları (Meta onayı)

Mebs AI eklentisi olan ve WhatsApp Business numarası bağlı kurumlarda aşağıdaki mesajlar
arka planda otomatik gider. WhatsApp, işletmenin başlattığı mesajlarda yalnızca Meta'nın
onayladığı şablonlara izin verir. Bu yüzden metin sabittir, yalnızca `{{1}}`, `{{2}}`…
değişkenleri dolar.

Şablonlar her kurumun **kendi WhatsApp Business hesabında (WABA)** ayrı ayrı onaylanmalıdır.
Şablon adı ve dili aşağıdakiyle birebir aynı olmalıdır, çünkü uygulama şablonu adıyla çağırır.

Metinlerin kaynağı `server/whatsapp_messages.js` dosyasıdır. Bu belge ile kod arasında fark
olursa kod geçerlidir.

---

## 1. `randevu_bilgi`: randevu oluşturuldu

- **Kategori:** Utility (Hizmet)
- **Dil:** Türkçe (`tr`)
- **Ne zaman gider:**
  - Online randevu alındığında.
  - Takvimden randevu kaydedilirken "Randevu bilgisini WhatsApp ile gönder" seçiliyse.

```
Merhaba {{1}},

{{2}} randevunuz oluşturulmuştur.
Tarih: {{3}}
Saat: {{4}}
Yer: {{5}}

Değişiklik veya iptal için lütfen bizimle iletişime geçin.
```

| Değişken | Anlamı | Örnek |
|---|---|---|
| `{{1}}` | Müşterinin adı | Ayşe |
| `{{2}}` | Hizmet adı (yoksa kurum adı) | Lazer Epilasyon |
| `{{3}}` | Tarih | 08.12.2026 |
| `{{4}}` | Saat | 15:30 |
| `{{5}}` | Kurum adı | Mebs Güzellik |

## 2. `randevu_hatirlatma`: randevu hatırlatma

- **Kategori:** Utility (Hizmet)
- **Dil:** Türkçe (`tr`)
- **Ne zaman gider:** Randevudan, WhatsApp Şablonları ekranında ayarlanan süre kadar önce.
  Gönderim yalnızca o ekranda seçilen saat aralığında yapılır.

```
Merhaba {{1}},

{{2}} randevunuzu hatırlatırız.
Tarih: {{3}}
Saat: {{4}}
Yer: {{5}}

Gelemeyecekseniz lütfen bizi önceden bilgilendirin.
```

Değişkenler ve örnekler `randevu_bilgi` ile aynıdır.

## 3. `randevu_degisiklik`: randevu saati veya odası değişti

- **Kategori:** Utility (Hizmet)
- **Dil:** Türkçe (`tr`)
- **Ne zaman gider:** Takvimde randevu sürüklenerek taşındığında, onay penceresinde
  "WhatsApp ile bildir" seçiliyse.

```
Merhaba {{1}},

{{2}} randevunuz güncellenmiştir.
Yeni tarih: {{3}}
Yeni saat: {{4}}
Yer: {{5}}

Bu saat size uygun değilse lütfen bizimle iletişime geçin.
```

Değişkenler `randevu_bilgi` ile aynıdır. Örnek: Ayşe / Lazer Epilasyon / 09.12.2026 / 11:00 / Mebs Güzellik.

## 4. `dogum_gunu`: doğum günü kutlaması

- **Kategori:** Marketing (Pazarlama). Meta kutlama mesajlarını pazarlama sayar.
- **Dil:** Türkçe (`tr`)
- **Ne zaman gider:** WhatsApp Şablonları ekranında doğum günü mesajı açıksa, müşterinin
  doğum gününde, seçilen saatte.

```
Sevgili {{1}},

Doğum gününüzü kutlar, sağlıklı ve mutlu bir yaş dileriz.

{{2}} ailesi olarak sizi görmekten her zaman mutluluk duyarız.
```

| Değişken | Anlamı | Örnek |
|---|---|---|
| `{{1}}` | Müşterinin adı | Ayşe |
| `{{2}}` | Kurum adı | Mebs Güzellik |

> Türkiye'de pazarlama amaçlı ticari elektronik iletiler için müşterinin onayı ve İYS
> (İleti Yönetim Sistemi) kaydı gerekir. Doğum günü mesajını yalnızca onay vermiş
> müşterilerin olduğu kurumlarda açın.

## 5–7. Notlu şablonlar: `randevu_bilgi_not`, `randevu_hatirlatma_not`, `randevu_degisiklik_not`

Kurum, WhatsApp Şablonları ekranındaki "Otomatik WhatsApp mesajı notu" alanına tek satırlık
bir not yazabilir. Örnek: "Lütfen randevudan 10 dakika önce gelin." Not, değişken olarak
gönderildiği için değiştirmek yeniden onay gerektirmez.

- **Not doluysa:** Notlu şablon gönderilir. Notlu şablon o hesapta henüz onaylı değilse
  mesaj notsuz şablonla gider.
- **Not boşsa:** Notsuz şablon gider.

Notlu şablonlar, ilk üç şablonla aynıdır. Tek fark, "Yer" satırından sonra bir satır
eklenmesidir:

```
Not: {{6}}
```

Örneğin `randevu_hatirlatma_not`:

```
Merhaba {{1}},

{{2}} randevunuzu hatırlatırız.
Tarih: {{3}}
Saat: {{4}}
Yer: {{5}}
Not: {{6}}

Gelemeyecekseniz lütfen bizi önceden bilgilendirin.
```

| Değişken | Anlamı | Örnek |
|---|---|---|
| `{{6}}` | Kurumun notu (en fazla 150 karakter, tek satır) | Lütfen randevudan 10 dakika önce gelin. |

- **Kategori:** Utility (Hizmet)
- **Dil:** Türkçe (`tr`)

> Nota kampanya, indirim veya hediye gibi ifadeler yazılırsa Meta mesajı pazarlama
> kategorisine taşıyabilir ya da engelleyebilir. Ekran bu durumda uyarı gösterir.

## 8. `giris_kodu`: online randevu giriş kodu

- **Kategori:** Authentication (Kimlik doğrulama)
- **Dil:** Türkçe (`tr`)
- **Ne zaman gider:** Müşteri online randevu sayfasında telefonunu girip kod istediğinde.

Bu türde metni Meta hazır verir; yalnızca şu seçenekler işaretlenir:

- **Kod teslimi:** Kodu kopyala (Copy code). Düğme metni: "Kodu kopyala".
- **Güvenlik uyarısı ekle:** Açık ("Güvenliğiniz için bu kodu paylaşmayın").
- **Geçerlilik süresi:** 5 dakika.

Örnek mesaj: "123456 doğrulama kodunuzdur. Güvenliğiniz için bu kodu paylaşmayın. Bu kodun
süresi 5 dakika içinde dolar."

---

## Şablonları yükleme

Şablonları WhatsApp Manager → Mesaj şablonları ekranından elle girebilirsiniz. Daha hızlısı,
hepsini tek komutla göndermektir:

```
WHATSAPP_ACCESS_TOKEN=<token> node scripts/create_whatsapp_templates.mjs --waba <WABA_ID>
```

- Token'da `whatsapp_business_management` izni olmalıdır.
- `--dry-run` ile gönderilecek tanımları yalnızca görebilirsiniz.
- Önceden yüklenmiş şablonlar atlanır.
- Onay birkaç dakika ile bir gün arası sürer. Durumu WhatsApp Manager'da izleyin.

## Bir kurumu otomatik WhatsApp'a açma

1. Kurumun Mebs AI eklentisi aktif olmalıdır.
2. Firestore'da `serverSecrets/whatsapp_{kurumId}` belgesine şu alanları girin:
   - `phoneNumberId`: WhatsApp Business numarasının kimliği (Phone number ID).
   - `accessToken`: Kuruma özel erişim anahtarı. Boş bırakılırsa backend'deki
     `WHATSAPP_ACCESS_TOKEN` ortam değişkeni kullanılır.
3. Yukarıdaki sekiz şablonu kurumun WABA'sında onaylatın.
4. Kurumun WhatsApp kanal durumunu "Bağlı" yapın: `kurumHesaplari/{kurumId}` belgesinde
   `channels.whatsapp.status` alanı `connected` olmalıdır.

Bu adımlar tamamlanınca:

- Hatırlatma ve doğum günü mesajları SMS yerine WhatsApp'tan gider.
- Randevu bilgisi ve değişiklik mesajları arka planda gider; uygulama WhatsApp'ı elle
  açmaz.
- Otomatik hatırlatma gönderilen randevular takvim listesinde yeşil tikle işaretlenir.
- Gönderilen mesaj sayısı her ay `kurumHesaplari/{kurumId}.whatsappNotifications`
  alanında tutulur.

Bir mesaj gönderilemezse (şablon henüz onaylanmamış, numara WhatsApp kullanmıyor vb.)
randevu kaydı etkilenmez. Taşıma ve kaydetme ekranlarında uygulama WhatsApp'ı hazır
metinle açar. Zamanlanmış görevlerde o mesaj atlanır ve hata kaydı tutulur.

## Kurumların numarayı kendisinin bağlaması (Embedded Signup)

Mebs, Meta'da Tech Provider'dır. Kurum yöneticisi Ayarlar → WhatsApp ve Instagram ekranında
**WhatsApp'ı bağla** düğmesine basar; tarayıcıda `whatsapp-baglan.html` açılır ve Meta'nın
penceresinde işletmesini seçip numarasını SMS koduyla doğrular. Ardından backend
(`server/whatsapp_connect.js`) otomatik olarak:

1. Meta'nın kodunu kurumun erişim anahtarıyla değiştirir.
2. Numaranın kurumun WhatsApp hesabında olduğunu doğrular; başka kuruma bağlıysa reddeder.
3. Hesabı webhook'a abone eder ve numarayı Cloud API'ye kaydeder (6 haneli PIN üretilir).
   "WhatsApp Business uygulamasında kullanmaya devam" seçildiyse kayıt adımı atlanır.
4. Sekiz şablonu onaya gönderir ve kanalı "Bağlı" yapar.

Bir adım başarısız olursa kanal "Talep" durumunda kalır, hata Kanal Talepleri ekranında görünür
ve platform yöneticisi elle tamamlayabilir.

**Ödeme:** WhatsApp hesabı kuruma aittir; şablon mesajlarının ücretini Meta kurumdan alır.
Ödeme yöntemi yoksa Meta şablonları 131042 hatasıyla reddeder; backend bunu
`kurumHesaplari/{kurumId}.whatsappPaymentIssueAt` olarak işaretler ve uygulama yöneticiden
Meta'da ödeme yöntemi eklemesini ister. Bir şablon başarıyla gidince işaret kalkar.

Bir kez yapılacak platform ayarları:

1. Meta işletme doğrulaması (Mebs) ve Tech Provider olarak uygulama incelemesi
   (`whatsapp_business_management`, `whatsapp_business_messaging` izinleri).
2. Meta uygulamasında "Facebook Login for Business" → WhatsApp Embedded Signup yapılandırması
   oluşturun; yapılandırma kimliğini not edin.
3. Uygulama ayarlarında JS SDK için izinli alan adlarına `kurumtakip-admin.web.app` ekleyin.
4. Cloud Run ortam değişkenleri: `META_APP_ID`, `META_ES_CONFIG_ID`, `WHATSAPP_APP_SECRET`,
   `WHATSAPP_VERIFY_TOKEN`. Bunlar yoksa uygulama eski "bağlantı talebi" formunu gösterir.

## Gelen mesajlar ve AI yanıtı

Müşterilerin kurum numarasına yazdığı mesajlar Meta webhook'u ile backend'e gelir
(`POST /whatsapp/webhook`, `server/whatsapp_inbox.js`). AI eklentisi aktifse AI yanıtlar;
personel konuşmaları uygulamadaki **WhatsApp Mesajları** ekranında görür ve yanıtlar.

Bir kez yapılacak platform ayarı (Meta uygulaması):

1. Cloud Run'a iki ortam değişkeni ekleyin:
   - `WHATSAPP_VERIFY_TOKEN`: sizin belirlediğiniz rastgele bir metin.
   - `WHATSAPP_APP_SECRET`: Meta uygulamasının Ayarlar → Temel → Uygulama sırrı.
2. Meta uygulamasında WhatsApp → Yapılandırma → Webhook:
   - Geri arama URL'si: `https://<backend>/whatsapp/webhook`
   - Doğrulama belirteci: `WHATSAPP_VERIFY_TOKEN` ile aynı metin.
   - Webhook alanlarından `messages` aboneliğini açın.
3. Her kurumun WABA'sını uygulamaya abone edin:
   `POST https://graph.facebook.com/v21.0/<WABA_ID>/subscribed_apps` (erişim anahtarıyla).

Numara başka bir Meta uygulamasındaysa o uygulamanın sırrını Kanal Talepleri ekranındaki
"Meta uygulama sırrı" alanına girin. İmzası tutmayan webhook çağrıları reddedilir.

Kurallar:

- AI, online randevu sayfasının kurallarıyla çalışır (müsaitlik, hizmet kuralları, paketler,
  iptal süresi). Randevu ve iptal iki adımlıdır: AI özeti gösterir, müşteri sonraki mesajında
  onaylamadan işlem yapılmaz.
- Kayıtlı olmayan Türkiye cep numarasından ad soyad alınıp müşteri kaydı açılır. Yurt dışı
  numaralara yalnızca bilgi verilir.
- Personel yanıt yazınca veya AI konuşmayı devredince AI o konuşmada 12 saat yanıt vermez.
- Kurum AI yanıtını `kurumlar/{kurumId}.settings.whatsappAiEnabled = false` ile (ekrandaki
  düğme) kapatabilir. Mesajlar yine kaydedilir, personele bildirim gider.
- Sınırlar: kurum başına günde 300 AI yanıtı, konuşma başına saatte 20 yanıt. Aylık AI yanıt
  sayısı `kurumHesaplari/{kurumId}.whatsappAiReplies` alanında tutulur.
- Müşterinin son mesajından 24 saat sonra serbest mesaj gönderilemez (Meta kuralı); bu
  durumda yalnızca onaylı şablonlar gider.
- Konuşmalar `kurumlar/{kurumId}/whatsappKonusmalar` altında tutulur. Yöneticiler ve
  "WhatsApp mesajlarını görme ve yanıtlama" yetkisi olan personel okur; yalnızca backend yazar.

## Ücret

Meta her şablon mesajı için ücret alır. Hizmet (utility) mesajları ucuzdur. Pazarlama
mesajları (doğum günü) daha pahalıdır. Kimlik doğrulama mesajları ayrıca fiyatlanır. Güncel
Türkiye fiyatları için Meta'nın WhatsApp fiyatlandırma sayfasına bakın. Müşteri son 24 saat
içinde kuruma yazmışsa hizmet mesajları ücretsizdir.
