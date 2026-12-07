import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../widgets/app_states.dart';

/// Limits shared by the onboarding price-list import. The server validates
/// again: the AI platform checks image type/size, Kurum Takip the rows.
const maxSpreadsheetBytes = 2 * 1024 * 1024;
const maxImageBytes = 5 * 1024 * 1024;
const maxImportRows = 200;
const maxSaveRows = 100;

class PriceImportException implements UserFacingException {
  const PriceImportException(this.code);
  final String code;
  @override
  String toString() => switch (code) {
    'file_too_large' =>
      'Dosya çok büyük. Excel/CSV en fazla 2 MB, fotoğraf en fazla 5 MB olabilir.',
    'unsupported_file_type' =>
      'Bu dosya türü desteklenmiyor. Excel (.xlsx), CSV ya da JPG/PNG/WebP fotoğraf yükleyin.',
    'legacy_xls' =>
      'Eski .xls biçimi desteklenmiyor. Dosyayı Excel\'de ".xlsx" olarak kaydedip tekrar yükleyin.',
    'unreadable_file' =>
      'Dosya okunamadı. Bozuk olmadığından emin olup tekrar deneyin.',
    'no_rows' =>
      'Dosyada hizmet satırı bulunamadı. İlk sütunda hizmet adı, ikincide fiyat olmalı.',
    'price_import_forbidden' ||
    'setup_assist_forbidden' ||
    'staff_unauthorized' => 'Bu işlemi yalnız kurum yöneticisi yapabilir.',
    'setup_assist_daily_limit' =>
      'Bugünkü yapay zekâ yardımı hakkınız doldu. Yarın tekrar deneyebilir ya da formu elle doldurabilirsiniz.',
    'setup_assist_not_configured' =>
      'Yapay zekâ yardımı şu an kullanılamıyor. Formu elle doldurabilir ya da hazır listeyi kullanabilirsiniz.',
    'no_suggestions' =>
      'Bu işletme türü için öneri bulunamadı. Türü biraz daha açık yazmayı deneyin.',
    'nothing_understood' =>
      'Anlatımınızdan forma yazılacak bilgi çıkaramadım. İşletme türü, şehir, çalışma saatleri ve hizmetlerinizden söz etmeyi deneyin.',
    'assist_failed' =>
      'Yapay zekâ şu an yanıt veremedi. Biraz sonra tekrar deneyin ya da formu elle doldurun.',
    'price_import_daily_limit' =>
      'Bugünkü fotoğraf okuma hakkınız doldu. Yarın tekrar deneyin ya da Excel/CSV yükleyin.',
    'price_import_not_configured' || 'support_not_configured' =>
      'Fotoğraftan okuma şu an kullanılamıyor. Excel/CSV yükleyebilir ya da hizmetleri elle girebilirsiniz.',
    'ai_refused' || 'ai_incomplete' =>
      'Fotoğraf okunamadı. Daha net, düz ve iyi ışıkta çekilmiş bir fotoğraf deneyin.',
    _ => 'Fiyat listesi okunamadı. Bağlantınızı kontrol edip tekrar deneyin.',
  };
}

/// One editable line of the import preview.
class PriceRow {
  PriceRow({
    required this.name,
    this.price,
    this.durationMinutes,
    this.category = '',
    this.selected = true,
    this.existing = false,
  });
  String name;
  double? price;
  int? durationMinutes;
  String category;
  bool selected;

  /// A service with the same name is already defined for the organization.
  bool existing;

  /// Rooms this service is offered in; null until the preview assigns its
  /// default (see `defaultRoomsFor`).
  Set<String>? rooms;

  factory PriceRow.fromJson(Map<String, dynamic> m) => PriceRow(
    name: (m['name'] ?? '').toString().trim(),
    price: (m['price'] as num?)?.toDouble(),
    durationMinutes: (m['durationMinutes'] as num?)?.toInt(),
    category: (m['category'] ?? '').toString().trim(),
  );

  /// Null when the row can be saved, otherwise a short Turkish reason.
  String? problem() {
    if (name.trim().isEmpty) return 'Hizmet adı gerekli.';
    if (name.trim().length > 120) return 'Hizmet adı en fazla 120 karakter.';
    if (price == null || price! < 0 || price! > 1000000) {
      return 'Fiyat 0 ile 1.000.000 arasında olmalı.';
    }
    final d = durationMinutes;
    if (d != null && (d < 5 || d > 720)) return 'Süre 5–720 dakika olmalı.';
    if (category.trim().length > 80) return 'Kategori en fazla 80 karakter.';
    return null;
  }
}

String _lower(String s) =>
    s.replaceAll('I', 'ı').replaceAll('İ', 'i').toLowerCase().trim();

/// Marks rows whose name is already a service and leaves them unselected.
void markExisting(List<PriceRow> rows, Iterable<String> existingNames) {
  final known = existingNames.map(_lower).toSet();
  for (final r in rows) {
    r.existing = known.contains(_lower(r.name));
    if (r.existing) r.selected = false;
  }
}

/// Turkish price text to a number: "1.250,00 TL" → 1250, "₺85" → 85.
double? parsePrice(String raw) {
  var s = raw.replaceAll(RegExp(r'[^0-9.,]'), '');
  if (s.isEmpty) return null;
  final dot = s.lastIndexOf('.'), comma = s.lastIndexOf(',');
  bool thousands(String sep) =>
      s.split(sep).skip(1).every((g) => g.length == 3);
  if (dot >= 0 && comma >= 0) {
    final decimal = dot > comma ? '.' : ',';
    final group = decimal == '.' ? ',' : '.';
    s = s.replaceAll(group, '').replaceAll(decimal, '.');
  } else if (dot >= 0 || comma >= 0) {
    final sep = dot >= 0 ? '.' : ',';
    s = thousands(sep) ? s.replaceAll(sep, '') : s.replaceAll(sep, '.');
  }
  final v = double.tryParse(s);
  return v == null || v < 0 || v > 1000000 ? null : v;
}

/// "1 saat 30 dk" → 90, "45 dk" → 45, "45" → 45, "1,5 saat" → 90.
int? parseDuration(String raw) {
  final s = _lower(raw);
  if (s.isEmpty) return null;
  final hours = RegExp(r'(\d+(?:[.,]\d+)?)\s*(saat|sa\b|h\b)').firstMatch(s);
  final mins = RegExp(r'(\d+)\s*(dakika|dak|dk|min)').firstMatch(s);
  double total = 0;
  if (hours != null) {
    total += double.parse(hours.group(1)!.replaceAll(',', '.')) * 60;
  }
  if (mins != null) total += int.parse(mins.group(1)!);
  if (hours == null && mins == null) {
    final plain = RegExp(r'^\d+$').firstMatch(s);
    if (plain == null) return null;
    total = double.parse(plain.group(0)!);
  }
  final v = total.round();
  return v < 5 || v > 720 ? null : v;
}

/// Minimal RFC 4180 reader; the delimiter (`;`, `,` or tab) is detected
/// from the first line because Turkish Excel saves CSV with `;`.
List<List<String>> parseCsv(String text) {
  if (text.startsWith('﻿')) text = text.substring(1);
  final first = text.split('\n').first;
  final delimiter = [';', '\t', ',']
      .map((d) => (d, d.allMatches(first).length))
      .reduce((a, b) => b.$2 > a.$2 ? b : a)
      .$1;
  final rows = <List<String>>[];
  var row = <String>[], cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"' && i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else if (ch == '"') {
        quoted = false;
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == delimiter) {
      row.add(cell.toString());
      cell = StringBuffer();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      rows.add(row);
      row = <String>[];
      cell = StringBuffer();
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) rows.add([...row, cell.toString()]);
  return rows;
}

const _headers = {
  'name': ['hizmet', 'işlem', 'islem', 'ad', 'adı', 'name', 'ürün', 'urun'],
  'price': ['fiyat', 'ücret', 'ucret', 'tutar', 'price', 'tl'],
  'duration': ['süre', 'sure', 'dakika', 'dk', 'duration'],
  'category': ['kategori', 'grup', 'category', 'bölüm', 'bolum'],
};

String? _column(String cell) {
  final c = _lower(cell);
  for (final e in _headers.entries) {
    // Short words must match exactly so a data row like "Fön (kadın)" is
    // not mistaken for a header.
    if (e.value.any((w) => c == w || (w.length >= 4 && c.startsWith(w)))) {
      return e.key;
    }
  }
  return null;
}

/// Turns a sheet into rows. With a header row columns are matched by name
/// (Hizmet, Fiyat, Süre, Kategori); without one the order is assumed.
List<PriceRow> rowsFromTable(List<List<String>> table) {
  final body = table
      .where((r) => r.any((c) => c.trim().isNotEmpty))
      .toList(growable: false);
  if (body.isEmpty) return [];
  var columns = {'name': 0, 'price': 1, 'duration': 2, 'category': 3};
  final header = <String, int>{};
  for (var i = 0; i < body.first.length; i++) {
    final key = _column(body.first[i]);
    if (key != null && !header.containsKey(key)) header[key] = i;
  }
  final hasHeader = header.containsKey('name') || header.containsKey('price');
  if (hasHeader) columns = {...header};
  String cell(List<String> r, String key) {
    final i = columns[key];
    return i == null || i >= r.length ? '' : r[i].trim();
  }

  final rows = <PriceRow>[];
  for (final r in body.skip(hasHeader ? 1 : 0)) {
    final name = cell(r, 'name');
    if (name.isEmpty) continue;
    rows.add(
      PriceRow(
        name: name.length > 120 ? name.substring(0, 120) : name,
        price: parsePrice(cell(r, 'price')),
        durationMinutes: parseDuration(cell(r, 'duration')),
        category: cell(r, 'category'),
      ),
    );
    if (rows.length >= maxImportRows) break;
  }
  return rows;
}

String _excelText(dynamic v) {
  if (v == null || v is Formula) return '';
  if (v is num) return v == v.roundToDouble() ? '${v.toInt()}' : '$v';
  return v.toString();
}

/// Validates name/size/signature, then reads an .xlsx or .csv file.
List<PriceRow> parseSpreadsheet(Uint8List bytes, String fileName) {
  if (bytes.length > maxSpreadsheetBytes) {
    throw const PriceImportException('file_too_large');
  }
  final ext = fileName.toLowerCase().split('.').last;
  if (ext == 'xls') throw const PriceImportException('legacy_xls');
  final isZip =
      bytes.length > 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4b &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;
  List<List<String>> table;
  if (ext == 'xlsx') {
    if (!isZip) throw const PriceImportException('unsupported_file_type');
    try {
      final sheets = Excel.decodeBytes(bytes).tables.values;
      final sheet = sheets.firstWhere(
        (s) => s.rows.isNotEmpty,
        orElse: () => sheets.first,
      );
      table = [
        for (final r in sheet.rows) [for (final c in r) _excelText(c?.value)],
      ];
    } catch (_) {
      throw const PriceImportException('unreadable_file');
    }
  } else if (ext == 'csv' || ext == 'txt') {
    if (isZip || bytes.contains(0)) {
      throw const PriceImportException('unsupported_file_type');
    }
    table = parseCsv(utf8.decode(bytes, allowMalformed: true));
  } else {
    throw const PriceImportException('unsupported_file_type');
  }
  final rows = rowsFromTable(table);
  if (rows.isEmpty) throw const PriceImportException('no_rows');
  return rows;
}

/// JPEG, PNG or WebP by signature; null for anything else.
String? imageMediaType(Uint8List b) {
  if (b.length >= 3 && b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff) {
    return 'image/jpeg';
  }
  if (b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4e &&
      b[3] == 0x47) {
    return 'image/png';
  }
  if (b.length >= 12 &&
      String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

/// Yeni satırları listeye katar. Aynı adlı satır varsa yenisi eklenmez ama
/// dosyadan/fotoğraftan gelen fiyat ve süre mevcut satıra işlenir ve satır
/// seçilir (kurumda zaten tanımlı hizmetler hariç). Dönen değer: eklenen ve
/// güncellenen satır sayısı.
({int added, int updated}) mergePriceRows(List<PriceRow> target, List<PriceRow> incoming) {
  final byName = <String, PriceRow>{
    for (final r in target) r.name.trim().toLowerCase(): r,
  };
  var added = 0, updated = 0;
  for (final r in incoming) {
    final key = r.name.trim().toLowerCase();
    if (key.isEmpty) continue;
    final current = byName[key];
    if (current == null) {
      byName[key] = r;
      target.add(r);
      added++;
      continue;
    }
    var changed = false;
    if (r.price != null && r.price != current.price) {
      current.price = r.price;
      changed = true;
    }
    if (r.durationMinutes != null && r.durationMinutes != current.durationMinutes) {
      current.durationMinutes = r.durationMinutes;
      changed = true;
    }
    if (current.category.trim().isEmpty && r.category.trim().isNotEmpty) {
      current.category = r.category;
    }
    if (r.price != null && !current.existing) {
      current.selected = true;
      changed = true;
    }
    if (changed) updated++;
  }
  return (added: added, updated: updated);
}
