/// Odoo's HTML fields, as the forms edit them.
library;

/// Odoo keeps descriptions and notes as HTML; the app edits them as plain
/// text. This is that text: paragraphs and line breaks become new lines, the
/// rest of the markup goes, and the common entities are decoded.
///
/// Whitespace in the source reads as a browser shows it: the newlines and
/// indentation between tags (Odoo's demo notes keep each `<li>` on its own
/// indented line) collapse to a single space, so every line starts at the
/// left edge.
String htmlToPlainText(dynamic value) {
  if (value is! String || value.trim().isEmpty) return '';

  var text = value
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(p|div|li|h[1-6])>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
  text = text
      .split('\n')
      .map((line) => line.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return text.trim();
}

/// [text] as the HTML Odoo stores: one paragraph per line, escaped. Empty text
/// is `false`, how Odoo says "nothing".
Object plainTextToHtml(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  String escape(String line) => line
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  return [
    for (final line in trimmed.split('\n')) '<p>${escape(line)}</p>',
  ].join();
}
