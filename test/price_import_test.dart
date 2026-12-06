import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kurum_takip/pages/onboarding/price_import_page.dart';
import 'package:kurum_takip/services/onboarding_service.dart';
import 'package:kurum_takip/services/price_import_service.dart';
import 'package:kurum_takip/utils/price_list_parser.dart';
import 'package:kurum_takip/pages/onboarding/price_import_rows.dart';

final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0]);

class SaveFixture extends OnboardingService {
  SaveFixture() : super(token: () async => 'fixture');
  final payloads = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> save({
    required String orgId,
    required int revision,
    required String step,
    required Map<String, dynamic> payload,
  }) async {
    expect(step, 'services');
    expect(revision, 7);
    payloads.add(payload);
    return {'ok': true, 'services': payload['items']};
  }
}

void main() {
  test('Turkish prices and durations are normalized', () {
    expect(parsePrice('1.250,00 TL'), 1250);
    expect(parsePrice('₺85'), 85);
    expect(parsePrice('1.250'), 1250);
    expect(parsePrice('12,5'), 12.5);
    expect(parsePrice('1,250.75'), 1250.75);
    expect(parsePrice('ücretsiz'), isNull);
    expect(parsePrice('2.000.000'), isNull); // above the server limit
    expect(parseDuration('1 saat 30 dk'), 90);
    expect(parseDuration('45 dk'), 45);
    expect(parseDuration('45'), 45);
    expect(parseDuration('1,5 saat'), 90);
    expect(parseDuration('2'), isNull); // below 5 minutes
    expect(parseDuration('belirsiz'), isNull);
  });

  test('CSV with Turkish headers, semicolons and quotes becomes rows', () {
    final csv =
        '﻿Hizmet Adı;Fiyat (TL);Süre;Kategori\r\n'
        '"Saç kesimi; kısa";"1.250,00";45 dk;Saç\r\n'
        'Fön;300;;\r\n'
        ';;;\r\n'
        'Manikür;abc;1 saat;El & Ayak\r\n';
    final rows = parseSpreadsheet(
      Uint8List.fromList(utf8.encode(csv)),
      'liste.csv',
    );
    expect(rows.map((r) => r.name), ['Saç kesimi; kısa', 'Fön', 'Manikür']);
    expect(rows[0].price, 1250);
    expect(rows[0].durationMinutes, 45);
    expect(rows[0].category, 'Saç');
    expect(rows[1].durationMinutes, isNull);
    expect(rows[2].price, isNull);
    expect(rows[2].problem(), contains('Fiyat'));
    expect(rows[0].problem(), isNull);
  });

  test(
    'headerless sheet uses column order; data like "Fön (kadın)" is not a header',
    () {
      final rows = rowsFromTable([
        ['Fön (kadın)', '250', '30'],
        ['Ağda', '400', ''],
      ]);
      expect(rows.length, 2);
      expect(rows.first.name, 'Fön (kadın)');
      expect(rows.first.price, 250);
    },
  );

  test('xlsx is read with the excel package', () {
    final book = Excel.createExcel();
    final sheet = book[book.getDefaultSheet()!];
    sheet.appendRow(['Kategori', 'İşlem', 'Ücret', 'Dakika']);
    sheet.appendRow(['Cilt', 'Cilt bakımı', 900, 60]);
    sheet.appendRow(['Cilt', 'Peeling', 650.5, null]);
    final bytes = Uint8List.fromList(book.encode()!);
    final rows = parseSpreadsheet(bytes, 'Fiyatlar.XLSX');
    expect(rows.map((r) => r.name), ['Cilt bakımı', 'Peeling']);
    expect(rows.first.price, 900);
    expect(rows.first.durationMinutes, 60);
    expect(rows.first.category, 'Cilt');
    expect(rows.last.price, 650.5);
  });

  test('file type and size are validated before parsing', () {
    PriceImportException err(void Function() f) {
      try {
        f();
      } on PriceImportException catch (e) {
        return e;
      }
      fail('expected PriceImportException');
    }

    final big = Uint8List(maxSpreadsheetBytes + 1);
    expect(err(() => parseSpreadsheet(big, 'a.csv')).code, 'file_too_large');
    expect(
      err(() => parseSpreadsheet(png, 'a.pdf')).code,
      'unsupported_file_type',
    );
    expect(err(() => parseSpreadsheet(png, 'a.xls')).code, 'legacy_xls');
    // A renamed image is not a spreadsheet.
    expect(
      err(() => parseSpreadsheet(png, 'a.xlsx')).code,
      'unsupported_file_type',
    );
    expect(
      err(() => parseSpreadsheet(png, 'a.csv')).code,
      'unsupported_file_type',
    );
    final empty = Uint8List.fromList(utf8.encode('Hizmet;Fiyat\n'));
    expect(err(() => parseSpreadsheet(empty, 'a.csv')).code, 'no_rows');
    expect(imageMediaType(png), 'image/png');
    expect(
      imageMediaType(Uint8List.fromList([0xff, 0xd8, 0xff, 0])),
      'image/jpeg',
    );
    expect(imageMediaType(Uint8List.fromList(utf8.encode('%PDF-1.7'))), isNull);
  });

  test('existing services are flagged and unselected', () {
    final rows = [
      PriceRow(name: 'SAÇ KESİMİ', price: 1),
      PriceRow(name: 'Fön', price: 1),
    ];
    markExisting(rows, ['Saç kesimi']);
    expect(rows.first.existing, isTrue);
    expect(rows.first.selected, isFalse);
    expect(rows.last.selected, isTrue);
  });

  test(
    'photo goes to the AI platform as raw bytes with the Firebase token',
    () async {
      late http.Request sent;
      final service = PriceImportService(
        orgId: 'org1',
        baseUrl: 'https://ai.example',
        token: () async => 'firebase-jwt',
        client: MockClient((req) async {
          sent = req;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'rows': [
                  {
                    'name': 'Saç kesimi',
                    'price': 400,
                    'durationMinutes': 30,
                    'category': 'Saç',
                  },
                  {
                    'name': '',
                    'price': 1,
                    'durationMinutes': null,
                    'category': null,
                  },
                ],
              }),
            ),
            200,
          );
        }),
      );
      final rows = await service.readPhoto(png);
      expect(
        sent.url.toString(),
        'https://ai.example/v1/support/price-import?tenantId=org1',
      );
      expect(sent.headers['Content-Type'], 'image/png');
      expect(sent.headers['X-Firebase-Token'], 'firebase-jwt');
      expect(sent.bodyBytes, png);
      expect(rows.single.name, 'Saç kesimi');
      expect(rows.single.price, 400);

      final limited = PriceImportService(
        orgId: 'org1',
        baseUrl: 'https://ai.example',
        token: () async => 't',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {'code': 'price_import_daily_limit'},
            }),
            429,
          ),
        ),
      );
      await expectLater(
        limited.readPhoto(png),
        throwsA(
          isA<PriceImportException>().having(
            (e) => e.code,
            'code',
            'price_import_daily_limit',
          ),
        ),
      );
      var called = false;
      final guarded = PriceImportService(
        orgId: 'org1',
        baseUrl: 'https://ai.example',
        token: () async => 't',
        client: MockClient((_) async {
          called = true;
          return http.Response('{}', 200);
        }),
      );
      await expectLater(
        guarded.readPhoto(Uint8List.fromList(utf8.encode('%PDF'))),
        throwsA(isA<PriceImportException>()),
      );
      await expectLater(
        guarded.readPhoto(Uint8List(maxImageBytes + 1)),
        throwsA(isA<PriceImportException>()),
      );
      expect(called, isFalse);
    },
  );

  testWidgets('preview lets the manager fix rows before saving', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final onboarding = SaveFixture();
    Object? popped;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => popped = await Navigator.of(context).push(
              MaterialPageRoute<Map<String, dynamic>>(
                builder: (_) => PriceImportPage(
                  orgId: 'org1',
                  revision: 7,
                  onboarding: onboarding,
                  existingServices: const ['Fön'],
                  rooms: const ['Koltuk 1'],
                  importer: PriceImportService(
                    orgId: 'org1',
                    token: () async => 't',
                  ),
                  initialRows: [
                    PriceRow(
                      name: 'Saç kesimi',
                      price: 400,
                      durationMinutes: 30,
                      category: 'Saç',
                    ),
                    PriceRow(name: 'Manikür', price: null),
                    PriceRow(name: 'Fön', price: 250),
                  ],
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Zaten tanımlı'), findsOneWidget);
    expect(find.text('Seçili 2 hizmeti kaydet'), findsOneWidget);

    await tester.tap(find.text('Seçili 2 hizmeti kaydet'));
    await tester.pump();
    expect(onboarding.payloads, isEmpty); // Manikür has no price yet
    expect(
      find.text('İşaretli satırlardaki hataları düzeltin.'),
      findsOneWidget,
    );

    final price = find.widgetWithText(TextFormField, 'Fiyat (TL)').at(1);
    await tester.enterText(price, '1.250,50');
    await tester.tap(find.text('Seçili 2 hizmeti kaydet'));
    await tester.pumpAndSettle();
    final items = onboarding.payloads.single['items'] as List;
    expect(items, [
      {
        'name': 'Saç kesimi',
        'rooms': ['Koltuk 1'],
        'price': 400.0,
        'durationMinutes': 30,
        'category': 'Saç',
      },
      {
        'name': 'Manikür',
        'rooms': ['Koltuk 1'],
        'price': 1250.5,
        'durationMinutes': 30,
        'category': '',
      },
    ]);
    expect(popped, isA<Map<String, dynamic>>());
  });

  testWidgets(
    'catalog rows merge into imported rows; a category can be ticked at once',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: PriceImportPage(
            orgId: 'org1',
            revision: 7,
            onboarding: SaveFixture(),
            importer: PriceImportService(orgId: 'org1', token: () async => 't'),
            initialRows: [
              PriceRow(name: 'Pedikür', price: 500, category: 'Ayak bakımı'),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Hazır listeden ekle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tırnak stüdyosu').last);
      await tester.pumpAndSettle();
      // The imported "Pedikür" keeps its price and tick; the catalog copy is skipped.
      expect(find.text('1 / 7 seçili'), findsOneWidget);
      expect(find.text('0 / 14 seçili'), findsOneWidget);
      final hands = find.widgetWithText(
        PriceCategoryGroup,
        'El bakımı ve tırnak',
      );
      await tester.tap(
        find.descendant(of: hands, matching: find.byType(Checkbox)).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('14 / 14 seçili'), findsOneWidget);
      expect(find.text('Seçili 15 hizmeti kaydet'), findsOneWidget);
      await tester.tap(
        find.descendant(of: hands, matching: find.byType(Checkbox)).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Seçili 1 hizmeti kaydet'), findsOneWidget);
    },
  );
}
