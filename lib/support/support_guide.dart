class SupportArticle {
  const SupportArticle(
    this.id,
    this.title,
    this.text,
    this.keywords, {
    this.action,
  });
  final String id, title, text;
  final List<String> keywords;
  final String? action;
}

const supportArticles = <SupportArticle>[
  SupportArticle(
    'setup',
    'Kurumumu nasıl kurarım?',
    'Kurum yöneticisi Kurulum sihirbazını açarak işletme bilgileri, çalışma saatleri, mekan ve hizmetler ile ekip adımlarını kaydedebilir. Kurulum yarıda kalırsa aynı kurumda kaldığı yerden devam eder. Online randevu ayrıca etkinleştirilir.',
    ['kurulum', 'kurum', 'başlangıç', 'sihirbaz'],
    action: 'setup',
  ),
  SupportArticle(
    'hours',
    'Çalışma saatleri',
    'Ayarlar → Yönetici Ayarları → Saatler ekranı takvimdeki çalışma saatlerini, Ayarlar → Yönetici Ayarları → Online Randevu ekranı ise müşterilerin randevu alabileceği günleri, saatleri ve kapalı tarihleri belirler. Öğle arası gibi ek saat aralıkları kaydederken korunur.',
    ['saat', 'gün', 'çalışma', 'kapalı'],
    action: 'hours',
  ),
  SupportArticle(
    'services',
    'Hizmet, fiyat ve seans tanımları',
    'Ayarlar → Yönetici Ayarları → İşlemler ekranından hizmet kategorilerini ve hizmetleri düzenleyin. Süre, fiyat, mekan ve personel eşleştirmelerini kontrol edin. Hizmetin online randevu sayfasında görünmesi için hizmette online görünürlük ayrıca açılmalıdır.',
    ['hizmet', 'işlem', 'fiyat', 'kategori', 'süre'],
    action: 'services',
  ),
  SupportArticle(
    'team',
    'Personel ve kullanıcı yetkileri',
    'Yönetici, menüdeki Personel Yönetimi bölümünden personel ekler, rol ve yetkilerini düzenler. Her kullanıcıya yalnız görevi için gerekli yetkileri verin. Tek kişilik işletmede mevcut yönetici hesabıyla başlanabilir.',
    ['personel', 'kullanıcı', 'yetki', 'rol', 'ekip'],
    action: 'team',
  ),
  SupportArticle(
    'booking',
    'Online randevu görünmüyor',
    'Ayarlar → Yönetici Ayarları → Online Randevu ekranında online randevunun açık olduğunu, hizmetin online görünürlüğünü, çalışma saatlerini ve mekan/personel eşleştirmelerini birlikte kontrol edin. En erken randevu süresi ve kaç gün ileriye randevu alınabileceği de saatleri etkiler.',
    ['online', 'randevu', 'müsait', 'görünmüyor'],
    action: 'booking-settings',
  ),
  SupportArticle(
    'customer',
    'Müşteri ve danışan kayıtları',
    'Danışan kayıtlarını uygulamadaki arama ve profil ekranlarından açabilirsiniz. Kayıt ekleme ve düzenleme işlemleri kullanıcı yetkilerine bağlıdır. Destek sohbetine müşteri adı, telefon, kimlik numarası veya sağlık bilgisi göndermeyin.',
    ['müşteri', 'danışan', 'kayıt', 'arama'],
  ),
  SupportArticle(
    'packages',
    'Paketler ve kalan seanslar',
    'İlgili danışanın profilindeki paket ve işlem kayıtlarını kontrol edin. Paket tanımlama, satış ve seans işlemleri için hesabınızın ilgili yetkileri bulunmalıdır. Bu destek ekranı sizin adınıza paket veya ödeme kaydı değiştirmez.',
    ['paket', 'seans', 'kalan', 'satış'],
  ),
  SupportArticle(
    'login',
    'Giriş ve erişim sorunları',
    'E-posta adresinizi ve bağlantınızı kontrol edin. Hesabınız pasifse veya kurum üyeliğiniz kaldırıldıysa kurum yöneticisine başvurun. Şifrenizi ve telefon doğrulama kodunu destek sohbetinde paylaşmayın.',
    ['giriş', 'şifre', 'oturum', 'pasif', 'erişim'],
  ),
  SupportArticle(
    'reporting',
    'Raporlar ve ödemeler',
    'Yetkiniz varsa alt menüdeki Raporlar bölümünden İşlemler, Gelirler, Giderler, Danışan Hesapları veya Stok raporunu ve tarih aralığını seçin. Ödeme ve hizmet kayıtlarını danışan profilinden de kontrol edebilirsiniz. Destek rehberi mali kayıt değiştirmez.',
    ['rapor', 'gelir', 'gider', 'ödeme', 'tahsilat'],
  ),
  SupportArticle(
    'account',
    'Paketim, ödeme ve kalan kullanım',
    'Kurum yöneticisi Ayarlar → Yönetici Ayarları → Hesabım ve Paketler ekranında ana paketi, Mebs AI eklentisini, bu ayki WhatsApp kullanımını, fatura bilgilerini ve ödeme geçmişini görür. Satın alma web yönetim panelinden kartla, güvenli ödeme sayfasında (Stripe) yapılır; ödemeden önce hizmet sözleşmesi ve iptal-iade koşulları onaylanır. Mobil uygulamada buton web panelini açar. Sözleşmeler ve iade koşulları sayfanın altındaki bağlantılardadır.',
    [
      'paket',
      'ödeme',
      'fatura',
      'abonelik',
      'hesabım',
      'kalan',
      'yenile',
      'stripe',
      'kart',
      'iade',
      'sözleşme',
    ],
    action: 'account',
  ),
  SupportArticle(
    'move_reservation',
    'Randevuyu sürükleyerek taşıma',
    'Takvimde randevu kartına basılı tutup başka bir saate veya odaya sürükleyin. Bırakılabilecek hücreler yeşil, dolu hücreler kırmızı görünür. Bıraktıktan sonra onay penceresinde müşteriye WhatsApp ile bildirmeyi seçebilirsiniz; alttaki "Geri al" ile taşımayı geri alabilirsiniz. Taşıma için randevu düzenleme yetkisi gerekir; işlemi tamamlanmış randevular taşınamaz. Başka bir güne almak için randevuyu açıp düzenleyin.',
    [
      'taşı',
      'sürükle',
      'saat değiştir',
      'oda değiştir',
      'randevu değiştir',
      'ertele',
    ],
  ),
  SupportArticle(
    'notifications',
    'Müşteriye WhatsApp bildirimi',
    'Randevu kartındaki WhatsApp düğmesi ve randevu kaydederken seçilen "Randevu bilgisini WhatsApp ile gönder" seçeneği, hazır mesajı WhatsApp\'ta açar; mesajı siz gönderirsiniz. Takvimin liste görünümünde hatırlatma gönderilen randevuda WhatsApp simgesinde yeşil tik görünür; isterseniz tekrar gönderebilirsiniz. Mesaj metinleri Ayarlar → Yönetici Ayarları → WhatsApp Şablonları ekranındadır. Mebs AI eklentisi ve bağlı WhatsApp numarası varsa randevu bilgisi, hatırlatma, randevu değişikliği ve doğum günü mesajları WhatsApp\'tan otomatik gider; otomatik hatırlatma gönderilen randevular da yeşil tikle işaretlenir. Eklenti yoksa otomatik mesajlar yalnızca kurumunuz için SMS açıldıysa SMS ile gider.',
    ['whatsapp', 'mesaj', 'hatırlatma', 'bildirim', 'şablon', 'sms'],
    action: 'templates',
  ),
  SupportArticle(
    'channels',
    'WhatsApp ve Instagram bağlama',
    'Ayarlar → Yönetici Ayarları → WhatsApp ve Instagram ekranında "WhatsApp\'ı bağla" düğmesine basın. Açılan Meta (Facebook) sayfasında hesabınızla giriş yapıp işletmenizi seçin, numaranızı girin ve SMS kodunu yazın; kurulum otomatik tamamlanır. Bu bağlantı Mebs AI eklentisi kapsamındadır. '
        'WhatsApp hesabı işletmenize aittir: hatırlatma ve bildirim gibi şablon mesajlarının ücretini Meta sizden alır, bu yüzden bağladıktan sonra Meta\'da (Faturalandırma) ödeme yöntemi ekleyin. Müşterilerin yazdığı mesajlara verilen yanıtlar ücretsizdir. '
        'Bağlamadan önce numaranın şu an nerede kullanıldığını seçin: WhatsApp Business uygulamasındaki numara telefonda da kullanılmaya devam eder; normal WhatsApp\'taki numarayı önce WhatsApp Business\'a geçirmeniz önerilir. Görünen ad (müşterinin gördüğü isim) Meta tarafından incelenir; işletme adınızla uyumlu olmalıdır. Instagram için bağlantı talebi gönderilir.',
    ['instagram', 'bağla', 'bağlantı', 'whatsapp business', 'kanal', 'numara'],
    action: 'channels',
  ),
  SupportArticle(
    'whatsapp-inbox',
    'WhatsApp mesajları ve AI yanıtı',
    'WhatsApp numaranız bağlıysa ve Mebs AI eklentiniz aktifse müşterilerin yazdığı mesajları AI yanıtlar: hizmet ve çalışma saati bilgisi verir, müsait saatleri söyler, müşteri onaylayınca randevu oluşturur, iptal süresi içinde iptal eder. Kayıtlı olmayan numaradan ad soyad alıp müşteri kaydı açar. '
        'Tüm konuşmalar menüdeki WhatsApp Mesajları ekranındadır. Siz yanıt yazınca AI o konuşmada 12 saat susar; menüden "AI yanıtlamaya devam etsin" ile hemen geri açabilirsiniz. AI çözemediği konuları (ödeme, iade, şikâyet) size devreder ve bildirim gelir. '
        'Ekranın üstündeki düğmeyle AI yanıtını kurum genelinde kapatabilirsiniz. WhatsApp kuralları gereği müşterinin son mesajından 24 saat sonra serbest mesaj gönderilemez. Personelin bu ekranı görmesi için Personel Yönetimi\'nde "WhatsApp mesajlarını görme ve yanıtlama" yetkisini verin.',
    ['whatsapp', 'mesaj', 'yanıt', 'ai', 'devral', 'konuşma', 'gelen'],
  ),
];

String normalizeSupportText(String s) => s
    .toLowerCase()
    .replaceAll('ı', 'i')
    .replaceAll('ş', 's')
    .replaceAll('ğ', 'g')
    .replaceAll('ü', 'u')
    .replaceAll('ö', 'o')
    .replaceAll('ç', 'c');

List<SupportArticle> searchSupport(String query) {
  final words = normalizeSupportText(
    query,
  ).split(RegExp(r'\s+')).where((w) => w.length > 2).toList();
  if (words.isEmpty) return supportArticles;
  final ranked =
      supportArticles
          .map((a) {
            final haystack = normalizeSupportText(
              '${a.title} ${a.keywords.join(' ')}',
            );
            return (
              article: a,
              score: words.where((w) => haystack.contains(w)).length,
            );
          })
          .where((r) => r.score > 0)
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));
  return ranked.map((r) => r.article).toList();
}
