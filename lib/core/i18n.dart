import '../l10n/ar.dart';

/// Tiny translation layer. Texts are written in English in the code and
/// looked up in the Arabic table when Arabic is on.
///
///   tr('Settings')                       -> 'الإعدادات'
///   tr('Corner {0} moved.', [letter])    -> placeholders {0}, {1}, ...
///
/// Keys are the English texts themselves, so a missing translation simply
/// shows English. CAD files and the PDF are always written in English.
class I18n {
  /// 'en' or 'ar'.
  static String lang = 'en';
  static bool get rtl => lang == 'ar';

  static const supported = ['en', 'ar'];

  /// Runs [f] with English texts (used for files written for CAD / PDF).
  static Future<T> english<T>(Future<T> Function() f) async {
    final before = lang;
    lang = 'en';
    try {
      return await f();
    } finally {
      lang = before;
    }
  }
}

/// English [text] translated to the current language, with {0}, {1}...
/// replaced by [args].
String tr(String text, [List<Object?> args = const []]) {
  var s = I18n.lang == 'ar' ? (arTexts[text] ?? text) : text;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}

/// English text with {0}, {1}... filled in (no translation).
String fill(String text, [List<Object?> args = const []]) {
  var s = text;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}
