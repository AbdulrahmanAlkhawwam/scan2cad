import 'ar_checks.dart';
import 'ar_common.dart';
import 'ar_room.dart';
import 'ar_scan.dart';

/// Arabic texts, keyed by the English text in the code.
final Map<String, String> arTexts = {
  ...arCommon,
  ...arRoom,
  ...arScan,
  ...arChecks,
};
