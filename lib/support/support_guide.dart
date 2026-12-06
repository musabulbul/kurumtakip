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
    'Kurum yöneticisi Ayarlar → Yönetici Ayarları → Hesabım ve Paketler ekranında ana paketi, Mebs AI eklentisini, bu ayki WhatsApp kullanımını, fatura bilgilerini ve ödeme geçmişini görür. Satın alma web yönetim panelinden iyzico güvenli ödeme sayfasıyla yapılır; mobil uygulamada buton web panelini açar.',
    [
      'paket',
      'ödeme',
      'fatura',
      'abonelik',
      'hesabım',
      'kalan',
      'yenile',
      'iyzico',
    ],
    action: 'account',
  ),
  SupportArticle(
    'move_reservation',
    'Randevuyu sürükleyerek taşıma',
    'Takvimde randevu kartına basılı tutup başka bir saate veya odaya sürükleyin. Bırakılabilecek hücreler yeşil, dolu hücreler kırmızı görünür. Bıraktıktan sonra onay penceresinde müşteriye WhatsApp ile bildirmeyi seçebilirsiniz; alttaki "Geri al" ile taşımayı geri alabilirsiniz. Taşıma için randevu düzenleme yetkisi gerekir; işlemi tamamlanmış randevular taşınamaz. Başka bir güne almak için randevuyu açıp düzenleyin.',
    ['taşı', 'sürükle', 'saat değiştir', 'oda değiştir', 'randevu değiştir', 'ertele'],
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
    'Ayarlar → Yönetici Ayarları → WhatsApp ve Instagram ekranından kurumunuzun WhatsApp Business numarası ve Instagram hesabı için bağlantı talebi gönderilir. Bu bağlantı Mebs AI eklentisi kapsamındadır; Meta hesap doğrulamasıyla birlikte kurulumu destek ekibi tamamlar ve durum "Bağlı" olur.',
    ['instagram', 'bağla', 'bağlantı', 'whatsapp business', 'kanal', 'numara'],
    action: 'channels',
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
