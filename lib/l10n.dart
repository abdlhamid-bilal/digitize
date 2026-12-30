import 'dart:ui';

import 'l10n_de.dart';

/// German on German devices, English everywhere else.
bool get isGerman => PlatformDispatcher.instance.locale.languageCode == 'de';

/// UI text. The English text is its own key; `{0}`, `{1}` … are filled from [args].
String tr(String english, [List<Object?> args = const []]) => (isGerman ? german[english] ?? english : english)
    .replaceAllMapped(RegExp(r'\{(\d+)\}'), (m) => '${args[int.parse(m[1]!)]}');
