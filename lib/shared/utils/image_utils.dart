import 'dart:convert';
import 'dart:typed_data';

/// Checks whether the given byte data represents an SVG image.
///
/// This is a lightweight and fast heuristic used to detect SVG files
/// when the MIME type is unknown or unreliable (e.g., when downloading
/// images from Odoo or other backends).
///
/// **How it works:**
/// - Decodes the bytes as UTF-8 (with malformed sequences allowed).
/// - Checks for the presence of the `<svg` substring, which is the standard
///   opening tag for SVG documents.
///
/// **Limitations:**
/// - Not 100% accurate (could have false positives if a text file contains `<svg`).
/// - Does not validate the full SVG structure.
/// - Works well for most real-world cases where binary images (PNG, JPG, WebP)
///   would fail this check.
///
/// Returns `true` if the bytes appear to be an SVG image.
bool isSvgBytes(Uint8List bytes) {
  final str = utf8.decode(bytes, allowMalformed: true);
  return str.contains('<svg');
}

final RegExp _leakedContent = RegExp(
  r'content"?\s*:\s*"?([A-Za-z0-9+/]+={0,2})',
);
final RegExp _base64Text = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

/// Reduces an Odoo Binary field read over RPC (`image_1920`, ...) to plain
/// base64 text, or null when there is no usable image.
///
/// Odoo 17-19 return the base64 string itself. Odoo 20 returns a dict,
/// `{"content": "<base64>", "size": N}` (plus `filename` when set) —
/// `Binary.convert_to_read`. An empty field is `false` on every version.
///
/// A string that is really a stringified dict (`{content: <base64>, size: 70}`,
/// what `toString()` on the Odoo 20 map produced before this was handled and
/// what may already be cached on a device) is unwrapped too, so those caches
/// recover instead of poisoning every decoder. Anything else that is not base64
/// text yields null.
String? binaryToBase64(dynamic value) {
  if (value is Map) return binaryToBase64(value['content']);
  if (value is! String) return null;

  var text = value.trim();
  if (text.isEmpty || text == 'false') return null;
  if (text.startsWith('{')) {
    final match = _leakedContent.firstMatch(text);
    if (match == null) return null;
    text = match.group(1)!;
  }
  return _base64Text.hasMatch(text) ? text : null;
}

/// Decodes an Odoo Binary image value (see [binaryToBase64]) to bytes.
///
/// Never throws: null means "no image", so callers fall back to their
/// placeholder icon.
Uint8List? decodeBinaryImage(dynamic value) {
  final text = binaryToBase64(value);
  if (text == null) return null;
  try {
    final bytes = base64Decode(text);
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}
