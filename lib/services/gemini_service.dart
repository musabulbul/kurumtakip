import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'ai_proxy_service.dart';
import '../models/customer_profile.dart';
import '../models/booking_models.dart';
import '../models/booking_settings.dart';
import '../models/org_public_profile.dart';
import '../models/org_service.dart';
import 'booking_api_service.dart';
import 'phone_verification_service.dart';
import 'package:kurum_takip/widgets/app_states.dart';

// ─── Veri Modelleri ──────────────────────────────────────────────────────────

/// Sohbet ekranında görüntülenen bir mesajı temsil eder.
class AiChatMessage {
  final String role; // 'user' veya 'model'
  final String text;
  final bool isLoading;
  final bool isError;

  const AiChatMessage({
    required this.role,
    required this.text,
    this.isLoading = false,
    this.isError = false,
  });
}

// ─── Gemini Servisi ──────────────────────────────────────────────────────────

/// Gemini Flash 2.0 API entegrasyonu.
/// Konuşma geçmişini dahili olarak yönetir.
/// Firestore araçları (randevu işlemleri) bu sınıf içinde tanımlanmıştır.
class GeminiService {
  GeminiService({
    required this.orgProfile,
    required this.services,
    required this.bookingApiService,
    required this.bookingSettings,
    required this.workingHours,
    this.aiExtraContext,
    this.mekanlar = const [],
    this.availableStaff = const [],
    FirebaseFirestore? firestore,
  }) : _firestore = firestore ?? FirebaseFirestore.instance;

  final OrgPublicProfile orgProfile;
  final List<OrgService> services;
  final BookingApiService bookingApiService;
  final BookingSettings bookingSettings;
  final WorkingHours workingHours;

  /// Yönetici tarafından girilen kuruma özel talimatlar ve ek bilgiler.
  final String? aiExtraContext;

  /// Kurumun mekân listesi.
  final List<Map<String, dynamic>> mekanlar;

  /// Seçili işlem için tanımlı personel listesi (allowStaffSelection aktifse).
  final List<Map<String, dynamic>> availableStaff;
  final FirebaseFirestore _firestore;

  // Dahili konuşma geçmişi (Gemini API formatında)
  final List<Map<String, dynamic>> _history = [];

  // Önbelleğe alınmış API anahtarı ve sistem promptu
  late final BookingAuthService _phoneService =
      BookingAuthService(orgId: orgProfile.id);
  CustomerProfile? _aiCustomer;
  String? _systemPrompt;
  // Platform genelinde geçerli global prompt (sistem/ai_ayarlari)
  String? _globalPrompt;

  // ── Sohbet içi doğrulama durumu ─────────────────────────────────────────────
  String? _otpToken; // OTP modu: gönderilen token
  String? _otpPhone; // Doğrulama için saklanan telefon
  String? _verifiedPhone; // Doğrulanmış telefon
  String? _verifiedName; // Doğrulanmış müşteri adı

  // ── API Anahtarı ────────────────────────────────────────────────────────────

  /// API anahtarını yükler.
  /// Öncelik sırası:
  ///   1. --dart-define=GEMINI_API_KEY=... (web build / CI)
  ///   2. .env dosyası (native geliştirme ortamı)
  // ── Sistem Promptu ──────────────────────────────────────────────────────────

  /// Firestore'dan global talimatları çeker (sistem/ai_ayarlari).
  Future<String> _getGlobalPrompt() async {
    if (_globalPrompt != null) return _globalPrompt!;
    try {
      final doc = await _firestore.doc('sistem/ai_ayarlari').get();
      _globalPrompt = ((doc.data()?['globalSystemPrompt'] as String?) ?? '')
          .trim();
    } catch (_) {
      _globalPrompt = '';
    }
    return _globalPrompt!;
  }

  /// Firestore'dan kampanyaları çekerek dinamik sistem promptu oluşturur.
  Future<String> _getSystemPrompt() async {
    if (_systemPrompt != null) return _systemPrompt!;

    // Platform geneli global talimatları çek
    final globalPrompt = await _getGlobalPrompt();

    // Aktif kampanyaları getir
    String kampanyaBloku = '';
    try {
      final kampSnap = await _firestore
          .collection('kurumlar')
          .doc(orgProfile.id)
          .collection('kampanyalar')
          .get();

      final aktif = kampSnap.docs.where((d) {
        final raw = d.data()['son_tarih'];
        if (raw == null) return true;
        try {
          final dt = (raw as dynamic).toDate() as DateTime;
          return dt.isAfter(DateTime.now());
        } catch (_) {
          return true;
        }
      }).toList();

      if (aktif.isNotEmpty) {
        kampanyaBloku = '\nAktif Kampanyalar:\n';
        for (final k in aktif) {
          final d = k.data();
          kampanyaBloku += '- ${d['baslik'] ?? ''}: ${d['aciklama'] ?? ''}\n';
        }
      }
    } catch (_) {
      // Kampanya verisi alınamazsa sessizce devam et
    }

    // Hizmet listesi metni (fiyat ve süre yalnızca showServicePrices açıksa gösterilir)
    final hizmetler = services
        .map((s) {
          final fiyat = (bookingSettings.showServicePrices && s.price != null)
              ? ' (${s.price!.toStringAsFixed(0)} TL)'
              : '';
          final sure = bookingSettings.showServicePrices
              ? ' – ${s.durationMinutes} dk'
              : '';
          final aciklama = (s.description ?? '').isNotEmpty
              ? '\n    Açıklama: ${s.description}'
              : '';
          final kural = s.eligibilityNote != null
              ? '\n    Kural: ${s.eligibilityNote}'
              : '';
          return '  • ${s.name}$fiyat$sure$aciklama$kural';
        })
        .join('\n');

    // Çalışma saatleri özeti
    const gunAdi = ['', 'Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
    final saatlerBloku = StringBuffer();
    for (var i = 1; i <= 7; i++) {
      final gun = workingHours.days[i];
      if (gun != null && gun.isOpen && gun.windows.isNotEmpty) {
        final aralik = gun.windows.map((w) => '${w.start}-${w.end}').join(', ');
        saatlerBloku.writeln('  ${gunAdi[i]}: $aralik');
      }
    }

    final bugun = DateTime.now();
    final bugunStr = '${bugun.day}.${bugun.month}.${bugun.year}';

    // Yönetici tarafından girilen özel talimatlar/ek bilgiler
    final extraBlok = (aiExtraContext ?? '').trim().isNotEmpty
        ? '\nKuruma Özel Bilgiler ve Talimatlar (bunları mutlaka dikkate al):\n'
              '${aiExtraContext!.trim()}\n'
        : '';

    // Platform geneli global talimatlar (admin tarafından belirlenir)
    final globalBlok = globalPrompt.isNotEmpty
        ? '\nPlatform Kuralları (her durumda uy):\n$globalPrompt\n'
        : '';

    // Mekan listesi
    String mekanBloku = '';
    if (mekanlar.isNotEmpty) {
      final satirlar = mekanlar
          .map((m) => '  • ${m['adi'] ?? m['id']}')
          .join('\n');
      mekanBloku = '\nMekanlar:\n$satirlar\n';
    }

    // Personel listesi (yalnızca personel seçimi aktifse)
    String personelBloku = '';
    if (bookingSettings.allowStaffSelection && availableStaff.isNotEmpty) {
      final satirlar = availableStaff
          .map((p) {
            final ad = (p['ad'] ?? p['adi'] ?? '').toString().trim();
            final soyad = (p['soyad'] ?? p['soyadi'] ?? '').toString().trim();
            final tam = '$ad $soyad'.trim();
            return '  • $tam (id: ${p['id']})';
          })
          .join('\n');
      personelBloku = '\nPersonel Listesi:\n$satirlar\n';
    }

    final authMode = bookingSettings.authMode;

    final fiyatNotu = bookingSettings.showServicePrices
        ? ''
        : '- Fiyat bilgisi verme; fiyat sorarlarsa randevu sonrası iletişime geçmelerini söyle.\n';

    _systemPrompt =
        '''
Sen ${orgProfile.name} işletmesinin samimi ve yardımsever randevu asistanısın.
Türkçe konuş. Kısa ve net cevaplar ver. Bugünün tarihi: $bugunStr.$globalBlok

${(orgProfile.address ?? '').isNotEmpty ? 'Adres: ${orgProfile.address}' : ''}
${(orgProfile.phone ?? '').isNotEmpty ? 'Telefon: ${orgProfile.phone}' : ''}

Çalışma Saatleri:
${saatlerBloku.toString().trim()}

Sunduğumuz Hizmetler:
$hizmetler
$mekanBloku$personelBloku$kampanyaBloku$extraBlok
Görevin:
$fiyatNotu- Önce müşterinin ihtiyacını dinle, hizmetler hakkında bilgi ver, soruları cevapla.
- Hizmet açıklaması yoksa adından yola çıkarak kendi bilginle açıkla.
- Kuruma özel talimatlar varsa onlara uy; cihaz/makine bilgisi varsa kullan.
- Aktif kampanyaları uygun yerde belirt.
- Müşteri doğrulandıktan sonra: dogrulama_kontrol veya dogrulama_gonder sonucunda dönen
  son_rezervasyonlar ve aktif_paketler bilgilerini proaktif olarak kullan.
  Örneğin aktif paketi varsa "X paketinizde Y seans hakkınız var, bu sefer de paketten yapalım mı?" de.
  Son randevuda personel varsa "En son X ile randevunuz vardı, yine aynı kişiyle mi?" diye sor.
- ${bookingSettings.allowStaffSelection ? 'Personel seçimi aktif. Müşteri personel sormadan önce de öneride bulunabilirsin.' : 'Personel seçimi bu kurumda aktif değil.'}
- Müşteri randevu almak isteyince şu sırayı takip et:
  1. Telefon numarasını sor (10 hane, başında 0 olmadan).
  2. dogrulama_gonder ile telefonu gönder.
  ${authMode == 'whatsapp'
            ? '''3. (WhatsApp kodu) Kullanıcıya WhatsApp'a gelen 6 haneli kodu sor, dogrulama_kontrol ile deger=kod olarak doğrula.'''
            : '''3. (Doğum tarihi) Kullanıcıdan GG.AA.YYYY formatında doğum tarihini iste,
     dogrulama_kontrol ile deger=doğum_tarihi olarak doğrula.'''}
  4. Doğrulama başarılıysa: müşteri kayıtlıysa adını zaten bilirsin, kayıtlı değilse adını sor.
  5. Tarih sor${bookingSettings.allowStaffSelection ? ' → isterler ise personel sor' : ''} → musait_saatleri_getir çağır → saati seç.
  6. Özet göster ve onayla → rezervasyon_olustur ile kaydet.
- Kuralı olan hizmetlerde kurala uy: yeni müşteriye yalnızca yeni müşteriler için olan hizmeti (ör. deneme/ön muayene) öner;
  ön koşulu olan hizmet için önce ön koşul hizmetini öner. Randevu sırasında kural hatası dönerse müşteriye nedenini açıkla.
- Müşteri doğrulandıktan sonra paket sorarsa danisan_paketleri_getir çağır.
- Randevu sorgusu veya iptali için ilgili araçları kullan.
''';

    return _systemPrompt!;
  }

  // ── Mesaj Gönderme ──────────────────────────────────────────────────────────

  /// Kullanıcı mesajını konuşma geçmişine ekler ve Gemini'den yanıt alır.
  /// Fonksiyon çağrılarını otomatik olarak yönetir (maksimum 6 tur).
  Future<String> sendMessage(String userText) async {
    final systemPrompt = await _getSystemPrompt();

    // Kullanıcı mesajını geçmişe ekle
    _history.add({
      'role': 'user',
      'parts': [
        {'text': userText},
      ],
    });

    // Araçlar (Gemini function declarations)
    final tools = [
      {
        'function_declarations': [
          _funcDecl(
            name: 'musait_saatleri_getir',
            description:
                'Belirtilen tarih ve hizmet için müsait randevu saatlerini getirir. '
                'Randevu oluşturmadan önce mutlaka çağrılmalıdır.',
            properties: {
              'tarih': {
                'type': 'string',
                'description': 'Tarih (YYYY-MM-DD formatı, örn: 2024-03-15)',
              },
              'personel_id': {
                'type': 'string',
                'description':
                    'Seçilen personelin ID\'si (opsiyonel, personel listesinden alınır)',
              },
              'hizmet_adi': {
                'type': 'string',
                'description': 'İstenen hizmetin adı',
              },
            },
            required: ['tarih', 'hizmet_adi'],
          ),
          _funcDecl(
            name: 'rezervasyon_olustur',
            description:
                'Yeni bir randevu kaydeder. Önce musait_saatleri_getir ile '
                'müsait saat doğrulanmalıdır.',
            properties: {
              'ad_soyad': {
                'type': 'string',
                'description': 'Müşterinin adı ve soyadı',
              },
              'telefon': {
                'type': 'string',
                'description': '10 haneli telefon (başında 0 olmadan)',
              },
              'tarih': {
                'type': 'string',
                'description': 'Randevu tarihi (YYYY-MM-DD)',
              },
              'saat': {
                'type': 'string',
                'description': 'Randevu saati (HH:MM, örn: 10:30)',
              },
              'hizmet_adi': {
                'type': 'string',
                'description': 'Seçilen hizmetin adı',
              },
              'personel_id': {
                'type': 'string',
                'description': 'Atanacak personelin ID\'si (opsiyonel)',
              },
              'personel_adi': {
                'type': 'string',
                'description': 'Atanacak personelin adı soyadı (opsiyonel)',
              },
            },
            required: ['ad_soyad', 'telefon', 'tarih', 'saat', 'hizmet_adi'],
          ),
          _funcDecl(
            name: 'rezervasyon_sorgula',
            description:
                'Bir telefon numarasına ait mevcut randevuları listeler.',
            properties: {
              'telefon': {
                'type': 'string',
                'description': '10 haneli telefon numarası',
              },
            },
            required: ['telefon'],
          ),
          _funcDecl(
            name: 'rezervasyon_iptal',
            description: 'Belirtilen ID\'ye sahip randevuyu iptal eder.',
            properties: {
              'rezervasyon_id': {
                'type': 'string',
                'description':
                    'İptal edilecek randevunun Firestore doküman ID\'si',
              },
            },
            required: ['rezervasyon_id'],
          ),
          _funcDecl(
            name: 'danisan_paketleri_getir',
            description:
                'Doğrulanmış müşterinin aktif paketlerini ve kalan seans haklarını getirir. '
                'Müşteri doğrulandıktan sonra çağrılabilir.',
            properties: {},
            required: [],
          ),
          // ── OTP Doğrulama Araçları ──────────────────────────────────────────
          _funcDecl(
            name: 'dogrulama_gonder',
            description:
                'WhatsApp kodu modunda telefona WhatsApp ile kod gönderir. '
                'Doğum tarihi modunda telefonu kaydeder; ardından doğum tarihi istenir. '
                'Randevu oluşturmadan önce mutlaka çağrılmalıdır.',
            properties: {
              'telefon': {
                'type': 'string',
                'description': '10 haneli telefon (başında 0 olmadan)',
              },
            },
            required: ['telefon'],
          ),
          _funcDecl(
            name: 'dogrulama_kontrol',
            description:
                'WhatsApp kodunu veya doğum tarihini doğrular ve müşteri kaydını sorgular.',
            properties: {
              'deger': {
                'type': 'string',
                'description':
                    'WhatsApp kodu modunda: kullanıcının girdiği 6 haneli kod. '
                    'Doğum tarihi modunda: GG.AA.YYYY formatında doğum tarihi.',
              },
            },
            required: ['deger'],
          ),
        ],
      },
    ];

    String finalText = '';

    // Maksimum 6 tur: metin yanıt alana kadar fonksiyon döngüsü
    for (var tur = 0; tur < 6; tur++) {
      final body = {
        'system_instruction': {
          'parts': [
            {'text': systemPrompt},
          ],
        },
        'contents': _history,
        'tools': tools,
        'generation_config': {'temperature': 0.75, 'max_output_tokens': 1024},
      };

      final resp = await AiProxyService.generate(
        orgId: orgProfile.id,
        request: body,
      );

      if (resp.statusCode != 200) {
        Map<String, dynamic> errJson = {};
        try {
          errJson = jsonDecode(resp.body) as Map<String, dynamic>;
        } catch (_) {}
        final msg =
            (errJson['error']?['message'] as String?) ?? 'Bilinmeyen hata';
        throw Exception('Gemini API hatası (${resp.statusCode}): $msg');
      }

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final candidates = (decoded['candidates'] as List?) ?? [];
      if (candidates.isEmpty) {
        throw Exception('Gemini yanıt vermedi. Lütfen tekrar deneyin.');
      }

      final content =
          candidates.first['content'] as Map<String, dynamic>? ?? {};
      final parts = (content['parts'] as List?) ?? [];

      // Fonksiyon çağrısı var mı?
      final fcPart = parts
          .cast<Map<String, dynamic>>()
          .where((p) => p.containsKey('functionCall'))
          .firstOrNull;

      if (fcPart != null) {
        final fc = fcPart['functionCall'] as Map<String, dynamic>;
        final funcName = fc['name'] as String;
        final funcArgs = (fc['args'] as Map<String, dynamic>?) ?? {};

        // Model fonksiyon çağrısını geçmişe ekle (thought_signature dahil tüm parts)
        _history.add({'role': 'model', 'parts': parts});

        // Fonksiyonu çalıştır
        final sonuc = await _executeFunction(funcName, funcArgs);

        // Fonksiyon sonucunu geçmişe ekle (user rolüyle)
        _history.add({
          'role': 'user',
          'parts': [
            {
              'functionResponse': {
                'name': funcName,
                'response': {'result': sonuc},
              },
            },
          ],
        });

        continue; // Tekrar Gemini'ye gönder
      }

      // Metin yanıtı al
      finalText = parts
          .cast<Map<String, dynamic>>()
          .where((p) => p.containsKey('text'))
          .map((p) => p['text'] as String)
          .join('');

      // Model yanıtını geçmişe ekle
      _history.add({'role': 'model', 'parts': parts});

      break;
    }

    return finalText.isNotEmpty
        ? finalText
        : 'Üzgünüm, bir sorun oluştu. Lütfen tekrar deneyin.';
  }

  /// Konuşma geçmişini sıfırlar (yeni sohbet başlatır).
  void resetConversation() {
    _history.clear();
    // Sistem promptunu koru, konuşma geçmişini temizle
  }

  // ── Fonksiyon Çalıştırıcı ──────────────────────────────────────────────────

  Future<dynamic> _executeFunction(
    String name,
    Map<String, dynamic> args,
  ) async {
    switch (name) {
      case 'musait_saatleri_getir':
        return _musaitSaatleriGetir(args);
      case 'rezervasyon_olustur':
        return _rezervasyonOlustur(args);
      case 'rezervasyon_sorgula':
        return _rezervasyonSorgula(args);
      case 'rezervasyon_iptal':
        return _rezervasyonIptal(args);
      case 'danisan_paketleri_getir':
        return _danisanPaketleriGetir();
      case 'dogrulama_gonder':
        return _dogrulamaGonder(args);
      case 'dogrulama_kontrol':
        return _dogrulamaKontrol(args);
      default:
        return {'hata': 'Bilinmeyen fonksiyon: $name'};
    }
  }

  // ── Araç: Müsait Saatler ───────────────────────────────────────────────────

  Future<dynamic> _musaitSaatleriGetir(Map<String, dynamic> args) async {
    final tarihStr = (args['tarih'] as String?) ?? '';
    final hizmetAdi = (args['hizmet_adi'] as String?) ?? '';
    final personelId = ((args['personel_id'] as String?) ?? '').trim();

    final tarih = DateTime.tryParse(tarihStr);
    if (tarih == null) {
      return {'hata': 'Geçersiz tarih formatı. YYYY-MM-DD kullanın.'};
    }

    // Hizmet adından eşleştir
    final service =
        _hizmetBul(hizmetAdi) ?? (services.isNotEmpty ? services.first : null);
    if (service == null) {
      return {'hata': 'Hizmet listesi boş veya hizmet bulunamadı.'};
    }

    try {
      final slots = await bookingApiService.fetchAvailability(
        query: AvailabilityQuery(
          orgId: orgProfile.id,
          serviceId: service.id,
          date: tarih,
          mekanIds: service.mekanIds,
          staffId: personelId.isNotEmpty ? personelId : null,
        ),
        settings: bookingSettings,
        workingHours: workingHours,
        service: service,
      );

      if (slots.isEmpty) {
        return {
          'musait_saatler': <String>[],
          'hizmet': service.name,
          'mesaj': 'Bu tarihte müsait randevu saati bulunmuyor.',
        };
      }

      return {
        'musait_saatler': slots.map((s) => s.label).toList(),
        'hizmet': service.name,
        'sure': '${service.durationMinutes} dakika',
      };
    } catch (e) {
      return {
        'hata': 'Müsait saatler alınırken hata oluştu: ${friendlyError(e)}',
      };
    }
  }

  // ── Araç: Doğrulama Gönder ─────────────────────────────────────────────────

  Future<dynamic> _dogrulamaGonder(Map<String, dynamic> args) async {
    _verifiedPhone = null;
    _aiCustomer = null;
    _otpToken = null;
    _otpPhone = _telefonNormalize((args['telefon'] ?? '').toString());
    if (bookingSettings.authMode != 'whatsapp') {
      return {
        'basarili': true,
        'dogrulama_gerekli': true,
        'mesaj': 'Doğum tarihini GG.AA.YYYY formatında isteyin.',
      };
    }
    try {
      _otpToken = await _phoneService.requestCode(_otpPhone!);
    } catch (e) {
      return {'hata': e.toString().replaceFirst('Exception: ', '')};
    }
    return {'basarili': true, 'mesaj': 'WhatsApp ile kod gönderildi. Kodu isteyin.'};
  }

  Future<dynamic> _dogrulamaKontrol(Map<String, dynamic> args) async {
    if (_otpPhone == null) return {'hata': 'Önce telefon numarasını alın.'};
    final value = (args['deger'] ?? '').toString().trim();
    if (bookingSettings.authMode != 'whatsapp') {
      final match = RegExp(r'^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$').firstMatch(value);
      final birthDate = match == null
          ? null
          : DateTime(
              int.parse(match.group(3)!),
              int.parse(match.group(2)!),
              int.parse(match.group(1)!),
            );
      if (birthDate == null ||
          birthDate.day != int.parse(match!.group(1)!) ||
          birthDate.month != int.parse(match.group(2)!)) {
        return {'hata': 'Doğum tarihini GG.AA.YYYY formatında isteyin.'};
      }
      try {
        await _phoneService.loginWithBirthDate(
          phone: _otpPhone!,
          birthDate: birthDate,
        );
      } catch (e) {
        return {'hata': e.toString().replaceFirst('Exception: ', '')};
      }
    } else {
      if (_otpToken == null) return {'hata': 'Önce kod gönderin.'};
      if (!await _phoneService.verifyCode(
        verificationToken: _otpToken!,
        smsCode: value,
      )) {
        return {'hata': 'Kod hatalı veya süresi dolmuş.'};
      }
    }
    bookingApiService.setCustomerSession(
      token: _phoneService.sessionToken!,
      baseUrl: _phoneService.baseUrl,
    );
    return _musteriyiDogrula();
  }

  Future<Map<String, dynamic>> _musteriyiDogrula() async {
    _aiCustomer = await _phoneService.fetchVerifiedCustomer();
    _verifiedPhone = _otpPhone;
    _verifiedName = _aiCustomer?.fullName;
    return {
      'basarili': true,
      'musteri_kayitli': _aiCustomer != null,
      'ad_soyad': _verifiedName,
      'mesaj': _aiCustomer == null
          ? 'Ad soyad ve doğum tarihini alarak kaydı tamamlayın.'
          : 'Telefon doğrulandı.',
    };
  }

  Future<dynamic> _danisanPaketleriGetir() async {
    if (_aiCustomer == null) return {'hata': 'Önce telefonunuzu doğrulayın.'};
    final packages = await bookingApiService.fetchCustomerPackages(
      orgId: orgProfile.id,
      customerId: _aiCustomer!.id,
    );
    return {
      'paketler': packages
          .map(
            (p) => {
              'ad': p.paketAdi,
              'id': p.id,
              'islemler': p.islemler
                  .map(
                    (op) => {
                      'id': op.operationId,
                      'kalan': op.kalanSeans,
                      'sinirsiz': op.sinirsiz,
                    },
                  )
                  .toList(),
            },
          )
          .toList(),
    };
  }

  Future<dynamic> _rezervasyonOlustur(Map<String, dynamic> args) async {
    if (_verifiedPhone == null)
      return {'hata': 'Önce telefonunuzu doğrulayın.'};
    // Creation is deliberately performed by the explicit confirmation screen.
    return {
      'hata':
          'Randevuyu kaydetmek için takvimden hizmet ve saati seçip onay ekranındaki Randevuyu Oluştur düğmesine basın.',
      'onerilen_hizmet': args['hizmet_adi'],
      'onerilen_tarih': args['tarih'],
      'onerilen_saat': args['saat'],
    };
  }

  Future<dynamic> _rezervasyonSorgula(Map<String, dynamic> args) async {
    if (_aiCustomer == null) return {'hata': 'Önce telefonunuzu doğrulayın.'};
    final reservations = await bookingApiService.fetchPastReservations(
      orgId: orgProfile.id,
      customerId: _aiCustomer!.id,
    );
    return {
      'rezervasyonlar': reservations
          .map(
            (r) => {
              'id': r['id'],
              'hizmet': r['operationName'],
              'durum': r['status'],
              'tarih': (r['date'] as Timestamp?)?.toDate().toIso8601String(),
            },
          )
          .toList(),
    };
  }

  Future<dynamic> _rezervasyonIptal(Map<String, dynamic> args) async {
    return {
      'mesaj':
          'İptal için Randevularım listesindeki İptal düğmesini kullanın. İşlem açık onayınızla tamamlanır.',
    };
  }

  // ── Yardımcı Metodlar ──────────────────────────────────────────────────────

  /// Hizmet adından OrgService bul (tam veya kısmi eşleşme).
  OrgService? _hizmetBul(String hizmetAdi) {
    if (hizmetAdi.isEmpty) return null;
    final lower = hizmetAdi.toLowerCase().trim();
    // Tam eşleşme önce
    final exact = services
        .where((s) => s.name.toLowerCase() == lower)
        .firstOrNull;
    if (exact != null) return exact;
    // Kısmi eşleşme
    return services
        .where(
          (s) =>
              s.name.toLowerCase().contains(lower) ||
              lower.contains(s.name.toLowerCase()),
        )
        .firstOrNull;
  }

  /// Telefon numarasını +905XXXXXXXXX formatına normalleştirir.
  /// Firestore'daki kayıtlarla uyumlu olması için danisan_ekle ile aynı format kullanılır.
  String _telefonNormalize(String telefon) {
    var digits = telefon.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('00')) digits = digits.substring(2);
    if (digits.startsWith('90')) {
      // zaten ülke koduyla başlıyor
    } else if (digits.startsWith('0')) {
      digits = digits.substring(1);
      digits = '90$digits';
    } else {
      digits = '90$digits';
    }
    return '+$digits';
  }

  /// Gemini function declaration nesnesi oluşturur.
  Map<String, dynamic> _funcDecl({
    required String name,
    required String description,
    required Map<String, dynamic> properties,
    required List<String> required,
  }) {
    return {
      'name': name,
      'description': description,
      'parameters': {
        'type': 'object',
        'properties': properties,
        'required': required,
      },
    };
  }
}
