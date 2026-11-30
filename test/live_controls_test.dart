import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:streamred_android/widgets/live_controls.dart';
import 'package:video_player/video_player.dart';

VideoPlayerValue _value({required int durationSec, required int positionSec, bool initialized = true}) {
  return VideoPlayerValue(
    duration: Duration(seconds: durationSec),
    position: Duration(seconds: positionSec),
    size: initialized ? const Size(1280, 720) : Size.zero,
    isInitialized: initialized,
  );
}

void main() {
  test('at the live edge is not behind', () {
    expect(isBehindLive(_value(durationSec: 840, positionSec: 834)), isFalse);
  });

  test('after a 15 second rewind from the live edge is behind', () {
    expect(isBehindLive(_value(durationSec: 840, positionSec: 819)), isTrue);
  });

  test('uninitialized or unknown duration is never behind', () {
    expect(isBehindLive(_value(durationSec: 0, positionSec: 0)), isFalse);
    expect(isBehindLive(_value(durationSec: 840, positionSec: 10, initialized: false)), isFalse);
  });
}
