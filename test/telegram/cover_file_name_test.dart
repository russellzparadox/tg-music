import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/telegram/download_service.dart';

void main() {
  test('cover file name changes with content, is stable otherwise', () {
    final a = DownloadService.coverFileName('u', [1, 2, 3]);
    expect(DownloadService.coverFileName('u', [1, 2, 3]), a);
    expect(DownloadService.coverFileName('u', [1, 2, 4]), isNot(a));
    expect(a, startsWith('u_'));
    expect(a, endsWith('.jpg'));
  });
}
