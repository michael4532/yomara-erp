import 'package:flutter_test/flutter_test.dart';
import 'package:yomara_erp/ui/widgets/yo_emoji_panel.dart';

void main() {
  test('message fait seulement d\'émojis', () {
    expect(isEmojiOnly('😂'), isTrue);
    expect(isEmojiOnly('👍🏽 🔥'), isTrue);
    expect(isEmojiOnly('❤️❤️❤️'), isTrue);
    expect(isEmojiOnly('🇨🇮'), isTrue);
    expect(isEmojiOnly('😂😂😂😂'), isFalse);
    expect(isEmojiOnly('ok 👍'), isFalse);
    expect(isEmojiOnly('123'), isFalse);
    expect(isEmojiOnly(''), isFalse);
  });
}
