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
    'Menü → Ayarlar → Saatler ekranı takvimdeki çalışma saatlerini, Menü → Ayarlar → Online Randevu ekranı ise müşterilerin randevu alabileceği günleri, saatleri ve kapalı tarihleri belirler. Öğle arası gibi ek saat aralıkları kaydederken korunur.',
    ['saat', 'gün', 'çalışma', 'kapalı'],
    action: 'hours',
  ),
  SupportArticle(
    'services',
    'Hizmet, fiyat ve seans tanımları',
    'Menü → Ayarlar → İşlemler ekranından hizmet kategorilerini ve hizmetleri düzenleyin. Süre, fiyat, mekan ve personel eşleştirmelerini kontrol edin. Hizmetin online randevu sayfasında görünmesi için hizmette online görünürlük ayrıca açılmalıdır.',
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
    'Menü → Ayarlar → Online Randevu ekranında en üstteki anahtarın açık olduğunu kontrol edin. Menü → Ayarlar → İşlemler ekranında hizmette "Online randevuda aktif" açık olmalı, hizmete oda ve personel atanmış olmalıdır. Çalışma saatleri, personelin çalışma saati ve izinleri, "Minimum önceden (saat)", "İleri tarih sınırı", "Aynı gün randevuya izin ver" ve "Kapalı gün ekle" ayarları da görünen saatleri etkiler. Müşterilerle paylaşılacak adres, aynı ekrandaki Randevu Linki\'dir (randevu.mebs.com.tr/…); "Linki kopyala" ile alın.',
    ['online', 'randevu', 'müsait', 'görünmüyor', 'link', 'bağlantı'],
    action: 'booking-settings',
  ),
  SupportArticle(
    'online-flow',
    'Müşteri online randevuyu nasıl alır?',
    'Müşteri randevu linkini açar, telefon numarası ve doğum tarihiyle giriş yapar; ilk kez geliyorsa ad soyadını tamamlar. Hizmeti, personeli (ya da "Farketmez"), günü ve saati seçip onaylar; ekranda kısa bir randevu kodu görünür. Randevu takvime hemen düşer ve yöneticilere bildirim gider. Müşteriye otomatik WhatsApp onayı yalnız Mebs AI eklentisi etkin ve WhatsApp numarası bağlıysa gider. Müşteri, Online iptal süresi izin veriyorsa randevusunu sayfadan iptal edebilir.',
    ['online', 'müşteri', 'randevu al', 'doğum tarihi', 'kod', 'onay'],
  ),
  SupportArticle(
    'customer',
    'Müşteri kayıtları',
    'Takvim ekranındaki "Müşteri ekle" ile ad soyad ve telefon girerek kayıt açın; doğum tarihi online randevu girişinde kullanıldığı için girilmesi önerilir. Müşteriler sekmesinde arama, filtre ve Excel/PDF dışa aktarma vardır. Profilin üstünde "Kalan borç", "Alacak (fazla ödeme)" veya "Bakiye" görünür. Uygulamadaki "Müşteri" kelimesi Menü → Ayarlar → Hizmet Grubu ve Terimler ekranından "Danışan", "Hasta" veya "Üye" yapılabilir. Kayıt ekleme ve düzenleme yetkiye bağlıdır. Destek sohbetine müşteri adı, telefon, kimlik numarası veya sağlık bilgisi göndermeyin.',
    ['müşteri', 'danışan', 'kayıt', 'arama', 'terim', 'borç', 'bakiye'],
  ),
  SupportArticle(
    'reservation',
    'Randevu oluşturma ve iptal',
    'Takvimin tablo görünümünde odanın boş saatine dokunup "Randevu oluştur"a basın, müşteriyi seçin, Randevu Kartı\'nda hizmet, ücret ve personeli girin. Hizmetlerin toplam süresi seçilen saatten uzunsa bitiş saati otomatik uzar ("hizmet süresine göre"). "Randevu bilgisini WhatsApp ile gönder" varsayılan olarak kapalıdır. Kaydettikten sonra takvime dönülür. İptal için müşteri profilinde randevu kartındaki ⋮ → "İptal et"i seçin; randevu takvimden kalkar, saat boşalır, kayıt geçmişte iptal olarak kalır. İşlemi tamamlanmış randevu iptal edilemez. Saatleri randevuya kapatmak için boş saatleri seçip kilit simgesine basın.',
    ['randevu', 'oluştur', 'ekle', 'iptal', 'sil', 'süre', 'kapat'],
  ),
  SupportArticle(
    'packages',
    'Paketler ve kalan seanslar',
    'Paket tanımları Menü → Ayarlar → Paketler ekranındadır; en az bir hizmet ve seans sayısı gerekir. Müşteri profilinde Aktif Paketler → "+ Ekle" tanımlı paketi satar, "Oluştur" müşteriye özel paket hazırlar. Seans kullanmak için paket kartında "İşlem Yap"a basıp mekanı ve işlemi yapan personeli seçin; seans paketten düşer ve işlem o personelin adına kaydedilir. Paketten yapılan seanslar İşlemler raporunda 0 TL görünür. Bu destek ekranı sizin adınıza paket veya ödeme kaydı değiştirmez.',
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
    'Yetkiniz varsa Raporlar bölümünden İşlemler, Gelirler, Giderler, Müşteri Hesapları veya Stok raporunu ve tarih aralığını seçin; raporlar Excel ya da PDF olarak paylaşılabilir. Üstteki özet bugünkü randevu, tahsilat, açık alacak ve kritik stoğu gösterir; bir kutu "—" gösteriyorsa o veri yüklenememiştir. İşlemler raporu yalnız tamamlanmış işlemleri sayar. Ödeme ve hizmet kayıtlarını müşteri profilinden de kontrol edebilirsiniz. Destek rehberi mali kayıt değiştirmez.',
    ['rapor', 'gelir', 'gider', 'ödeme', 'tahsilat', 'stok', 'özet'],
  ),
  SupportArticle(
    'account',
    'Paketim, ödeme ve kalan kullanım',
    'Kurum yöneticisi Menü → Ayarlar → Hesabım ve Paketler ekranında ana paketi, Mebs AI eklentisini, bu ayki WhatsApp kullanımını, fatura bilgilerini ve ödeme geçmişini görür. Ana paket ve Mebs AI aylık veya yıllık alınabilir; indirimli fiyat yıllık alımda geçerlidir ve alınan süre mevcut bitiş tarihine eklenir. Satın alma web yönetim panelinden kartla, güvenli ödeme sayfasında (Stripe) yapılır; ödemeden önce hizmet sözleşmesi ve iptal-iade koşulları onaylanır. Mobil uygulamada buton web panelini açar. Sözleşmeler ve iade koşulları sayfanın altındaki bağlantılardadır.',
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
    'Randevu kartındaki WhatsApp düğmesi ve randevu kaydederken seçilen "Randevu bilgisini WhatsApp ile gönder" seçeneği, hazır mesajı WhatsApp\'ta açar; mesajı siz gönderirsiniz. Takvimin liste görünümünde hatırlatma gönderilen randevuda WhatsApp simgesinde yeşil tik görünür; isterseniz tekrar gönderebilirsiniz. Mesaj metinleri Menü → Ayarlar → WhatsApp Şablonları ekranındadır. Mebs AI eklentisi ve bağlı WhatsApp numarası varsa randevu bilgisi, hatırlatma, randevu değişikliği ve doğum günü mesajları WhatsApp\'tan otomatik gider; otomatik hatırlatma gönderilen randevular da yeşil tikle işaretlenir. Eklenti yoksa otomatik mesajlar yalnızca kurumunuz için SMS açıldıysa SMS ile gider.',
    ['whatsapp', 'mesaj', 'hatırlatma', 'bildirim', 'şablon', 'sms'],
    action: 'templates',
  ),
  SupportArticle(
    'channels',
    'WhatsApp ve Instagram bağlama',
    'Menü → Ayarlar → WhatsApp ve Instagram ekranında "WhatsApp\'ı bağla" düğmesine basın. Açılan Meta (Facebook) sayfasında hesabınızla giriş yapıp işletmenizi seçin, numaranızı girin ve SMS kodunu yazın; kurulum otomatik tamamlanır. Bu bağlantı Mebs AI eklentisi kapsamındadır. '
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
        'Ekranın üstündeki düğmeyle AI yanıtını kurum genelinde kapatabilirsiniz; Mebs AI eklentisi etkin değilse bu düğme pasif görünür. Asistanın bilmesi gerekenleri Menü → Ayarlar → AI Asistan Talimatları ekranına yazın. WhatsApp kuralları gereği müşterinin son mesajından 24 saat sonra serbest mesaj gönderilemez. Personelin bu ekranı görmesi için Personel Yönetimi\'nde "WhatsApp mesajlarını görme ve yanıtlama" yetkisini verin.',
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
