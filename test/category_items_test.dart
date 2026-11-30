import 'package:flutter_test/flutter_test.dart';
import 'package:streamred_android/services/api_service.dart';

void main() {
  test('uploaded videos are playable', () {
    expect(categoryItemIsPlayable({'videoUrl': '/uploadedvids/a.mp4'}), isTrue);
    expect(categoryItemIsPlayable({'hlsUrl': 'https://hls.example/a.m3u8'}), isTrue);
  });

  test('embedded videos without a file are playable', () {
    expect(categoryItemIsPlayable({'inlineEmbedHtml': '<iframe src="https://x"></iframe>'}), isTrue);
    expect(categoryItemIsPlayable({'videoType': 2}), isTrue);
    expect(categoryItemIsPlayable({'videoType': '2'}), isTrue);
  });

  test('empty entries are not playable', () {
    expect(categoryItemIsPlayable({'videoUrl': null, 'inlineEmbedHtml': ''}), isFalse);
    expect(categoryItemIsPlayable({'videoUrl': 'null'}), isFalse);
    expect(categoryItemIsPlayable({'title': 'nothing'}), isFalse);
  });
}
