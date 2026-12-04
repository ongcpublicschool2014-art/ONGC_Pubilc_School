import 'dart:convert';

import 'package:cryptography/cryptography.dart';

// Reading the PC code file the office sends for Activate This PC.
// Kept apart from the screen so it can be tested on its own.

/// The activation part of a PC code file the office sends. Reads:
///   * the attached .json file (2026-12-03): {"activation": "-----BEGIN ...-----<blob>-----END ...-----"}
///   * the email text saved as a file: the block between the markers
///   * plain JSON with a "code" field (a server with no encryption key)
/// Returns the encrypted base64 blob, or the plain JSON text.
String activationBlobFrom(String content) {
  var text = content.trim();
  if (text.startsWith('﻿')) text = text.substring(1).trim();
  if (text.startsWith('{')) {
    try {
      final m = jsonDecode(text);
      if (m is Map && m['activation'] is String) text = (m['activation'] as String).trim();
    } catch (_) {}
  }
  const begin = '-----BEGIN ACTIVATION-----';
  const end = '-----END ACTIVATION-----';
  final bi = text.indexOf(begin);
  final ei = text.indexOf(end);
  return (bi != -1 && ei != -1 && ei > bi)
      ? text.substring(bi + begin.length, ei).trim()
      : text;
}

/// AES-256-GCM decrypt of a PC code blob: base64( 12-byte IV || ciphertext ||
/// 16-byte GCM tag ), the layout made by the request-device-code function.
Future<String> decryptActivationBlob(String b64, String keyBase64) async {
  final combined = base64Decode(b64.replaceAll(RegExp(r'\s'), ''));
  final iv = combined.sublist(0, 12);
  final rest = combined.sublist(12);
  final tag = rest.sublist(rest.length - 16);
  final cipherText = rest.sublist(0, rest.length - 16);
  final clear = await AesGcm.with256bits().decrypt(
    SecretBox(cipherText, nonce: iv, mac: Mac(tag)),
    secretKey: SecretKey(base64Decode(keyBase64)),
  );
  return utf8.decode(clear);
}

/// The activation code inside a PC code file, or null when there is none.
Future<String?> activationCodeFromFile(String content, String keyBase64) async {
  final blob = activationBlobFrom(content);
  final jsonStr = blob.startsWith('{') ? blob : await decryptActivationBlob(blob, keyBase64);
  final decoded = jsonDecode(jsonStr);
  final code = (decoded is Map ? decoded['code'] : null)?.toString().trim();
  return (code == null || code.isEmpty) ? null : code;
}
