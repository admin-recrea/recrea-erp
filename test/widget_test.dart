import 'package:flutter_test/flutter_test.dart';
import 'package:recrea_app/core/constants/app_theme.dart';

void main() {
  test('RecreaTheme lightTheme initializes properly', () {
    final theme = RecreaTheme.lightTheme;
    expect(theme.primaryColor, RecreaTheme.turquesa);
  });
}
