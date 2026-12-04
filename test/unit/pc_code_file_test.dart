import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/services/pc_code_file.dart';

// A throwaway key made only for this test (NOT the app's DeviceCodeKey).
const _testKey = 'z+jwsjOcbFgN/1KB+6O+fBXONTB9nWz6q/zOlVctWXA=';

// Made by the request-device-code function's own code (encryptPayload +
// codeFile, run under Node with _testKey), exactly as the attached file arrives.
const _blob =
    'ambt5Tlrf6tdYuh0EMCNgvEiZs878Wgd5UK2SsjR4fbwV9cB4e87HVVVqWWD9whvpAg5WKFW8Jhx1jcIIBKDwDq8A5FMU4YNhvHwbqzLjWjXQAkA7HsjcPHZpvm+uL0KbB/ITFV5TP1ed5gYCUk2OZ+bjx0rZvgNANuA+2cURdgPShlLRQ4Yck8OQwCzoaFgdo6G7+mlkx36H+9KGZRhkPWRL8U7yYG8NWMGrLAKCphQD64AszhBSVMoZIIKjSPGuc0Sx2YjkpjyIalmNdzDrrV+AakQcmNbjzHqB4YIEJe8I61aKxQ1qv1KGT1ibbrYfMmymgn1xC3YJj3pcGv7oouC3Xx1uk/ksBVthafmuV+Wb+jxN8mR2wssXmTKxMO4WWaqMkvjyIZNlDR83JjCH/UUOGFQDflH4eVs/ijgCD7Pd4dRMRsRprX0ugsllMQ=';
const _attachedFile = '''{
  "type": "fit_school_pc_code",
  "school": "Sri Vidya Matric School",
  "pc": "OFFICE PC/1",
  "note": "Open FIT School, Activate This PC, Enter Code, Import Code File, and pick this file.",
  "activation": "-----BEGIN ACTIVATION-----$_blob-----END ACTIVATION-----"
}''';
const _code = 'AB12-CD34-EF56-7890';

/// The import as it was before 2026-12-03 (still in installed apps): the
/// block between the markers, else the whole file.
String _oldImportBlob(String content) {
  content = content.trim();
  const begin = '-----BEGIN ACTIVATION-----';
  const end = '-----END ACTIVATION-----';
  final bi = content.indexOf(begin);
  final ei = content.indexOf(end);
  return (bi != -1 && ei != -1 && ei > bi)
      ? content.substring(bi + begin.length, ei).trim()
      : content;
}

void main() {
  test('the attached .json file gives the code', () async {
    expect(await activationCodeFromFile(_attachedFile, _testKey), _code);
  });

  test('apps already installed read the attached file too', () async {
    final blob = _oldImportBlob(_attachedFile);
    expect(blob, _blob);
    final payload = jsonDecode(await decryptActivationBlob(blob, _testKey));
    expect(payload['code'], _code);
  });

  test('the email text saved as a file still works', () async {
    const email = 'A device activation code has been requested.\n\n'
        'Name : Sri Vidya Matric School\n\n'
        '-----BEGIN ACTIVATION-----\n$_blob\n-----END ACTIVATION-----\n';
    expect(await activationCodeFromFile(email, _testKey), _code);
  });

  test('a file saved with a BOM or escaped slashes works', () async {
    final escaped = '﻿${_attachedFile.replaceAll('/', r'\/')}';
    expect(await activationCodeFromFile(escaped, _testKey), _code);
  });

  test('plain JSON from a server with no key gives the code', () async {
    const plain = '{"type": "device_code_request", "code": " $_code "}';
    expect(await activationCodeFromFile(plain, _testKey), _code);
  });

  test('a file with no code gives null; a wrong file throws', () async {
    expect(await activationCodeFromFile('{"type": "x"}', _testKey), isNull);
    expect(() => activationCodeFromFile('hello', _testKey), throwsA(anything));
  });
}
