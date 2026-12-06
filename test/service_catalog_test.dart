import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/pages/onboarding/price_import_rows.dart';
import 'package:kurum_takip/pages/settings/hizmet_katalogu_page.dart';
import 'package:kurum_takip/services/service_catalog_service.dart';
import 'package:kurum_takip/utils/price_list_parser.dart';
import 'package:kurum_takip/utils/service_templates.dart';

http.Response ok(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

void main() {
  tearDown(() {
    ServiceCatalog.current = builtInSectors;
    ServiceCatalog.version = 0;
  });

  test('rooms are guessed from their first word, else generic rooms', () {
    final rooms = ['G5', 'Lazer 1', 'Tırnak', 'kuaför', 'Cilt bakı'];
    PriceRow row(String name, String category) =>
        PriceRow(name: name, category: category);
    final all = [
      row('Tüm bacak', 'Lazer epilasyon'),
      row('G5 masajı', 'Vücut ve incelme'),
      row('Hydrafacial', 'Cilt bakımı'),
      row('Protez tırnak', 'El bakımı ve tırnak'),
      row('Saç kesimi', 'Saç kesimi ve şekillendirme'),
    ];
    Set<String> guess(int i) => defaultRoomsFor(all[i], rooms, all);
    expect(guess(0), {'Lazer 1'});
    expect(guess(1), {'G5'});
    expect(guess(2), {'Cilt bakı'});
    expect(guess(3), {'Tırnak'});
    expect(guess(4), {'kuaför'}); // matches nothing → room nothing else uses
    expect(defaultRoomsFor(all[4], ['Koltuk 1', 'Koltuk 2'], all), {
      'Koltuk 1',
      'Koltuk 2',
    });
  });

  test(
    'server catalog replaces the built-in one; save sends the version',
    () async {
      final sent = <Map<String, dynamic>>[];
      final sector = {
        'id': 'pet',
        'label': 'Pet kuaför',
        'keywords': ['pet'],
        'categories': [
          {
            'name': 'Bakım',
            'services': [
              {'name': 'Banyo', 'minutes': 45},
            ],
          },
        ],
      };
      final service = ServiceCatalogService(
        baseUrl: 'https://api.example',
        token: () async => 'jwt',
        client: MockClient((req) async {
          sent.add({'path': req.url.path, 'body': jsonDecode(req.body)});
          expect(req.headers['Authorization'], 'Bearer jwt');
          return req.url.path.endsWith('/save')
              ? ok({
                  'ok': true,
                  'version': 4,
                  'sectors': [sector],
                })
              : ok({
                  'ok': true,
                  'version': 3,
                  'sectors': [sector],
                });
        }),
      );
      await service.load();
      expect(ServiceCatalog.version, 3);
      expect(serviceSectors.single.label, 'Pet kuaför');
      expect(serviceTemplateFor('Pet kuaförü').single.name, 'Banyo');
      await service.save(serviceSectors);
      expect(sent.last['path'], '/catalog/services/save');
      expect(sent.last['body']['expectedVersion'], 3);
      expect(sent.last['body']['sectors'], [sector]);
      expect(ServiceCatalog.version, 4);
    },
  );

  test(
    'an empty server keeps the built-in catalog; refresh never throws',
    () async {
      await ServiceCatalogService(
        baseUrl: 'https://api.example',
        token: () async => 'jwt',
        client: MockClient(
          (_) async => ok({'ok': true, 'version': 0, 'sectors': null}),
        ),
      ).load();
      expect(identical(serviceSectors, builtInSectors), isTrue);
      await ServiceCatalogService(token: () async => null).refresh();
      expect(
        const CatalogException('forbidden').toString(),
        contains('platform'),
      );
    },
  );

  testWidgets('platform admin edits a service duration and saves', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? saved;
    final service = ServiceCatalogService(
      baseUrl: 'https://api.example',
      token: () async => 'jwt',
      client: MockClient((req) async {
        if (!req.url.path.endsWith('/save')) {
          return ok({'ok': true, 'version': 0, 'sectors': null});
        }
        saved = jsonDecode(req.body) as Map<String, dynamic>;
        return ok({'ok': true, 'version': 1, 'sectors': saved!['sectors']});
      }),
    );
    await tester.pumpWidget(
      MaterialApp(home: HizmetKataloguPage(service: service)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Sunucuda henüz katalog yok'), findsOneWidget);
    expect(find.text('Kuaför'), findsOneWidget);
    await tester.tap(find.text('Diş kliniği'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diş tedavisi'));
    await tester.pumpAndSettle();
    final implant = find.widgetWithText(TextFormField, 'Kanal tedavisi');
    expect(implant, findsOneWidget);
    final row = find.ancestor(of: implant, matching: find.byType(Row)).first;
    await tester.enterText(
      find.descendant(
        of: row,
        matching: find.widgetWithText(TextFormField, '60'),
      ),
      '75',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(saved!['expectedVersion'], 0);
    final dental = (saved!['sectors'] as List).firstWhere(
      (s) => s['id'] == 'dental',
    );
    final treatment = (dental['categories'] as List).firstWhere(
      (c) => c['name'] == 'Diş tedavisi',
    );
    expect(treatment['services'][1], {'name': 'Kanal tedavisi', 'minutes': 75});
    expect(find.textContaining('Katalog kaydedildi'), findsOneWidget);
  });

  testWidgets('catalog editor refuses empty names before saving', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var calls = 0;
    final service = ServiceCatalogService(
      baseUrl: 'https://api.example',
      token: () async => 'jwt',
      client: MockClient((req) async {
        calls++;
        return ok({'ok': true, 'version': 0, 'sectors': null});
      }),
    );
    await tester.pumpWidget(
      MaterialApp(home: HizmetKataloguPage(service: service)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diyetisyen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kategori ekle').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.textContaining('kategori adı boş'), findsOneWidget);
    expect(calls, 1); // only the initial load
  });
}
