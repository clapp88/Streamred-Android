import 'dart:typed_data';

import 'package:argon2/argon2.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mirrors the BasedFlare solver used by SiteHttp.
String solvePow({
  required String ch,
  required int difficulty,
  required int timeCost,
  required int memoryKb,
}) {
  final parts = ch.split('#');
  final h1 = parts[0];
  final h2 = parts[1];
  final ts = parts[2];
  final h3 = parts[3];
  final prefix = '0' * difficulty;
  final salt = Uint8List.fromList(h1.codeUnits);
  final params = Argon2Parameters(
    Argon2Parameters.ARGON2_id,
    salt,
    iterations: timeCost,
    memory: memoryKb,
    lanes: 1,
    version: Argon2Parameters.ARGON2_VERSION_13,
  );
  final gen = Argon2BytesGenerator()..init(params);
  final out = Uint8List(32);
  var nonce = 0;
  while (true) {
    gen.generateBytes(Uint8List.fromList('$h2$nonce'.codeUnits), out, 0, out.length);
    final hex = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    if (hex.startsWith(prefix)) {
      return '$h1#$h2#$ts#$h3#$nonce';
    }
    nonce++;
  }
}

void main() {
  test('solves a low-difficulty argon2id challenge', () {
    // Fixed challenge inputs with difficulty 2 so the test stays fast.
    const h1 = '0123456789abcdef0123456789abcdef';
    const h2 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const ts = '1700000000';
    const h3 = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    final solution = solvePow(
      ch: '$h1#$h2#$ts#$h3',
      difficulty: 2,
      timeCost: 1,
      memoryKb: 32,
    );
    expect(solution.split('#').length, 5);
    expect(solution.startsWith('$h1#$h2#$ts#$h3#'), isTrue);

    final nonce = solution.split('#').last;
    final params = Argon2Parameters(
      Argon2Parameters.ARGON2_id,
      Uint8List.fromList(h1.codeUnits),
      iterations: 1,
      memory: 32,
      lanes: 1,
      version: Argon2Parameters.ARGON2_VERSION_13,
    );
    final out = Uint8List(32);
    Argon2BytesGenerator()
      ..init(params)
      ..generateBytes(Uint8List.fromList('$h2$nonce'.codeUnits), out, 0, out.length);
    final hex = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(hex.startsWith('00'), isTrue);
  });
}
