import 'package:flutter/painting.dart';

/// Asistan cevabındaki basit Markdown'ı (kalın, madde, başlık) metne çevirir;
/// yıldızlar düz metin olarak görünmez.
TextSpan supportReplySpan(String text, TextStyle? style) {
  final bold = (style ?? const TextStyle()).copyWith(fontWeight: FontWeight.w700);
  final spans = <TextSpan>[];
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    final heading = RegExp(r'^\s{0,3}#{1,6}\s+').firstMatch(line);
    var lineStyle = style;
    if (heading != null) {
      line = line.substring(heading.end);
      lineStyle = bold;
    }
    final bullet = RegExp(r'^(\s*)[*\-•]\s+').firstMatch(line);
    if (bullet != null) {
      line = '${bullet.group(1)}• ${line.substring(bullet.end)}';
    }
    final parts = line.split(RegExp(r'\*\*|__'));
    for (var p = 0; p < parts.length; p++) {
      if (parts[p].isEmpty) continue;
      spans.add(TextSpan(text: parts[p], style: p.isOdd ? bold : lineStyle));
    }
    if (i < lines.length - 1) spans.add(TextSpan(text: '\n', style: style));
  }
  return TextSpan(style: style, children: spans);
}
