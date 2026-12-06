# Entegre geliştirme — 23 Kasım 2026

Kapsam: AI Platform Gateway ve kaynaklı destek rehberi; Mebysoft satış istemcisi; Kurum Takip yönetici kurulum sihirbazı ve her ekrandan destek. Üç uygulama ve veritabanı yetkileri ayrı kalır. Bu çalışma ücretli model çağrısı, üretim verisi değişikliği veya otomatik randevu işlemi içermez.

| İş | Sorumlu | Çalışma alanı | Kabul ölçütü |
| --- | --- | --- | --- |
| Gateway, kimlik ve kota | ai_gateway_support | İzole AI candidate | Başka işletme/oturum reddedilir; uygulama bütçesi uygulanır; mock testler |
| Satış sitesi ve katalog | marketing_integration | İzole marketing candidate | Gerçek sözleşme, token yalnız bellekte, doğru kaynaklı fiyatlar, statik build |
| Kurulum, destek, mevcut backend | Entegrasyon yürütücüsü | kurum_takip | Yönetici kontrolü, idempotent kayıt, devam edebilme, görünür destek |
| Kaynak ve yetki incelemesi | kurum_review | Salt okunur | Mevcut şema ve route bağlantıları doğrulanır |
| Birleştirme ve doğrulama | Entegrasyon yürütücüsü | Her projenin kendi kökü | Önceki değişiklikler korunur; kaynak hash kontrolü; test ve build kanıtı |

Kurulum kurum bilgileri, haftalık saatler, ilk mekan/hizmet, ekip ve son kontrol adımlarını içerir. Kaydetme yalnız yetkili backend üzerinden, güncel kullanıcı/işletme ve yönetici rolü yeniden kontrol edilerek yapılır. İstek kimliği ve sürüm çakışması koruması kullanılır. Online randevu kendiliğinden açılmaz. Şifre, telefon doğrulama kodu ve sağlayıcı sırları destek bağlamına alınmaz.

Destek ikonu kullanım rehberini, kurulum sihirbazını ve mevcut ayar sayfalarını açar. Merkezi destek bağlantısı yapılandırılmışsa ayrı sohbet açılır; bağlantı yokken yerel rehber çalışır ve canlı AI yanıtıymış gibi gösterilmez.

Mevcut çalışma ağacı daha önceki değişiklikler içeriyor. Geri alma/sıfırlama yapılmaz. Başlangıçtaki ilgili dosyaların hash ve kopyaları çalışma süresince /private/tmp/mebs-integration/kurum-baseline altında saklanır. Agent'lar özgün komşu projelere yazmaz; aday dosyalar birleştirme öncesi denetlenir.

Ruflo harici bellek sorgusu otomatik incelemede iç mimari aktarımı gerekçesiyle reddedildi. Sorgu tekrarlanmaz; görev takibi bu yerel belge ve Codex görevleriyle sürer. Bu kayıt, bir dağıtım veya ücretli işlem için yeni yetki oluşturmaz.
