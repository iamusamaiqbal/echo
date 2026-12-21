import 'package:flutter_test/flutter_test.dart';
import 'package:local_ai/services/model_manager.dart';

void main() {
  test('download errors are explained in plain words', () {
    const String noDns =
        "LlamaException: Failed to download Qwen3.5-0.8B-Q4_K_M.gguf. "
        "(HttpException: SocketException: Failed host lookup: "
        "'huggingface.co' (OS Error: No address associated with hostname, "
        'errno = 7))';
    expect(isNetworkError(noDns), isTrue);
    expect(friendlyDownloadError(noDns), startsWith("Can't reach"));
    expect(friendlyDownloadError(noDns), isNot(contains('Exception')));
    expect(isNetworkError('SocketException: Connection reset by peer'), isTrue);
    expect(
      friendlyDownloadError('FileSystemException: No space left on device'),
      startsWith('Not enough storage'),
    );
    expect(friendlyDownloadError('HTTP 404'), contains("couldn't be found"));
    expect(isNetworkError('HTTP 404'), isFalse);
    expect(friendlyDownloadError(null), startsWith('The download stopped'));
  });
}
