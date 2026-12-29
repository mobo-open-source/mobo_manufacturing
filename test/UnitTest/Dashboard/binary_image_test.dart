import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/models/profile.dart';
import 'package:mobo_manufacturing_app/shared/utils/image_utils.dart';

/// A 1x1 PNG, as `image_1920` is stored.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

void main() {
  group('binaryToBase64', () {
    test('keeps the plain base64 string Odoo 17-19 return', () {
      expect(binaryToBase64(_png), _png);
    });

    test('unwraps the {content, size} dict Odoo 20 returns', () {
      expect(binaryToBase64({'content': _png, 'size': 70}), _png);
      expect(
        binaryToBase64({'filename': 'a.png', 'content': _png, 'size': 70}),
        _png,
      );
    });

    test('treats false, null, empty and the text "false" as no image', () {
      expect(binaryToBase64(false), isNull);
      expect(binaryToBase64(null), isNull);
      expect(binaryToBase64(''), isNull);
      expect(binaryToBase64('false'), isNull);
      expect(binaryToBase64({'content': false, 'size': 0}), isNull);
      expect(binaryToBase64(<String, dynamic>{}), isNull);
      expect(binaryToBase64(42), isNull);
    });

    test('recovers a stringified Odoo 20 dict already cached on a device', () {
      // `{content: <b64>, size: 70}` is what toString() on the map produced.
      expect(binaryToBase64('{content: $_png, size: 70}'), _png);
      expect(
        binaryToBase64('{filename: a.png, content: $_png, size: 70}'),
        _png,
      );
      expect(binaryToBase64('{"content": "$_png", "size": 70}'), _png);
    });

    test('rejects text that is not base64', () {
      expect(binaryToBase64('not base64 at all!'), isNull);
      expect(binaryToBase64('{size: 70}'), isNull);
      expect(binaryToBase64('{content: ***, size: 70}'), isNull);
    });
  });

  group('decodeBinaryImage', () {
    test('decodes every shape to the same bytes', () {
      final expected = base64Decode(_png);
      expect(decodeBinaryImage(_png), expected);
      expect(decodeBinaryImage({'content': _png, 'size': 70}), expected);
      expect(decodeBinaryImage('{content: $_png, size: 70}'), expected);
    });

    test('never throws; no image or malformed text is null', () {
      expect(decodeBinaryImage(false), isNull);
      expect(decodeBinaryImage(null), isNull);
      expect(decodeBinaryImage(''), isNull);
      expect(decodeBinaryImage('{content: !!!!, size: 70}'), isNull);
      expect(decodeBinaryImage('garbage'), isNull);
      // Valid alphabet but an impossible length for base64.
      expect(decodeBinaryImage('AAAAA'), isNull);
    });
  });

  group('Profile.fromJson image', () {
    Map<String, dynamic> row(dynamic image) => {
      'id': 7,
      'name': 'Ada',
      'image_1920': image,
    };

    test('is plain base64 for the Odoo 17-19 string form', () {
      expect(Profile.fromJson(row(_png)).image, _png);
    });

    test('is plain base64 for the Odoo 20 dict form', () {
      final image = Profile.fromJson(row({'content': _png, 'size': 70})).image;
      expect(image, _png);
      expect(base64Decode(image), isNotEmpty);
    });

    test('is empty when there is no image', () {
      expect(Profile.fromJson(row(false)).image, '');
      expect(Profile.fromJson(row(null)).image, '');
      expect(Profile.fromJson({'id': 7}).image, '');
    });
  });
}
