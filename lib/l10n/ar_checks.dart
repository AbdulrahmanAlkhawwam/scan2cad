/// Arabic texts (checks).
const Map<String, String> arChecks = {
  // Check titles
  'Outline': 'المخطط الخارجي',
  'Extra corners': 'زوايا زائدة',
  'Capture quality': 'جودة الالتقاط',
  'Corner angles': 'زوايا الأركان',
  'Diagonals': 'الأقطار',
  'Floor level / drift': 'مستوى الأرضية / الانحراف',
  'Re-measure W{0}': 'إعادة القياس W{0}',
  'Re-measure': 'إعادة القياس',
  'Tape / laser check': 'فحص الشريط / الليزر',
  'Ceiling height': 'ارتفاع الغرفة',
  '{0}: riser evenness': '{0}: انتظام ارتفاع الدرجات',
  '{0}: riser height': '{0}: ارتفاع الدرجة',
  '{0}: tread depth': '{0}: عمق الدرجة',
  '{0}: 2R + T rule': '{0}: قاعدة 2R + T',
  '{0}: width': '{0}: العرض',
  // Details
  '{0} cm': '{0} سم',
  'Less than 3 corners': 'أقل من 3 زوايا',
  '{0} corners, all walls ≥ 25 cm': '{0} زوايا، كل الجدران ≥ 25 سم',
  'Very short wall(s): {0}. Possible double tap.':
      'جدار (جدران) قصير جدًا: {0}. ربما نقرة مكررة.',
  '{0} corner(s) in the middle of a straight wall: {1}':
      '{0} زاوية في منتصف جدار مستقيم: {1}',
  ', {0} averaged from repeated readings (within ±{1} cm)':
      '، {0} محسوبة كمتوسط لقراءات متكررة (ضمن ±{1} سم)',
  '{0} of {1} corners within 3.5 m': '{0} من {1} زوايا ضمن 3.5 م',
  ', {0} on extended surface': '، {0} على سطح ممتد',
  'Max deviation from 90°: {0}°. Squaring moved corners by up to {1}.':
      'أقصى انحراف عن 90°: {0}°. التربيع حرّك الزوايا حتى {1}.',
  'Measured angles: {0}': 'الزوايا المقاسة: {0}',
  'D1 {0} m, D2 {1} m, difference {2}': 'D1 {0} م، D2 {1} م، الفرق {2}',
  'Corner heights differ by {0}': 'ارتفاعات الزوايا تختلف بمقدار {0}',
  'Scan {0} m, second measure {1} m, difference {2}':
      'المسح {0} م، القياس الثاني {1} م، الفرق {2}',
  'No wall measured twice. Use "Check wall" during the scan.':
      'لم يُقَس أي جدار مرتين. استخدم "تحقق من الجدار" أثناء المسح.',
  'No reference length entered. Add one on a wall for certified sizes.':
      'لم يُدخَل طول مرجعي. أضف طولًا لجدار للحصول على مقاسات موثقة.',
  'W{0}: tape {1}, scan {2}': 'W{0}: شريط {1}، مسح {2}',
  '{0}. Scale correction {1}%': '{0}. تصحيح المقياس {1}%',
  ', worst residual {0}': '، أكبر فرق متبقٍ {0}',
  'Measured in AR: {0} m': 'مقاس بالـ AR: {0} م',
  'Typed in: {0} m': 'مُدخل يدويًا: {0} م',
  'Not measured: {0} m is only a default': 'غير مقاس: {0} م قيمة افتراضية فقط',
  '{0} steps, risers {1} – {2} (difference {3})':
      '{0} درجات، ارتفاع الدرجة {1} – {2} (الفرق {3})',
  'Average {0} (comfortable 15–19 cm)': 'المتوسط {0} (المريح 15–19 سم)',
  'Average {0} (at least 25 cm, 28 cm recommended)':
      'المتوسط {0} (25 سم على الأقل، ويُنصح بـ 28 سم)',
  '{0} (comfortable 60–65 cm), slope {1}°': '{0} (المريح 60–65 سم)، الميل {1}°',
  '{0} m (at least 0.90 m for homes)': '{0} م (0.90 م على الأقل للمساكن)',
  // Help
  'Corners almost on top of each other (the same corner measured twice). '
          'Clean up removes all of them at once.':
      'زوايا فوق بعضها تقريبًا (الزاوية نفسها قيست مرتين). '
      'التنظيف يحذفها كلها مرة واحدة.',
  'A point on a straight wall splits it in two in the drawing. Clean up removes them '
          '(keep them only if a wall really bends there).':
      'نقطة على جدار مستقيم تقسمه إلى جزأين في الرسم. التنظيف يحذفها '
      '(أبقها فقط إذا كان الجدار ينحني فعلًا هناك).',
  'Orange/red corners were measured from far away or off a detected surface. '
          'Drag them to the right place on the plan, or confirm a wall with a tape.':
      'الزوايا البرتقالية/الحمراء قيست من مسافة بعيدة أو خارج سطح مكتشف. '
      'اسحبها إلى مكانها الصحيح على المخطط، أو تحقق من جدار بالشريط.',
  'The room is not quite square, or a corner was placed badly. If the walls really are '
          'angled, turn off squaring. Otherwise drag the highlighted corners.':
      'الغرفة ليست قائمة الزوايا تمامًا، أو وُضعت زاوية بشكل خاطئ. إذا كانت الجدران مائلة '
      'فعلًا فأوقف التربيع. وإلا فاسحب الزوايا المميزة.',
  'Unequal diagonals mean one corner is off. Measure the walls with a tape, '
          'or drag the corner that looks wrong.':
      'عدم تساوي القُطرين يعني أن زاوية ما منحرفة. قس الجدران بالشريط، '
      'أو اسحب الزاوية التي تبدو خاطئة.',
  'AR tracking drifted while scanning (the highlighted corners are higher/lower). '
          'Check those walls with a tape, or re-scan the room slowly.':
      'حدث انحراف في تتبع AR أثناء المسح (الزوايا المميزة أعلى/أخفض). '
      'تحقق من هذه الجدران بالشريط، أو أعد مسح الغرفة ببطء.',
  'The two AR measurements of this wall disagree. Enter the real length from a tape '
          '(this fixes the room size), or remove the second measurement if it was taken badly.':
      'قياسا AR لهذا الجدار غير متطابقين. أدخل الطول الحقيقي من الشريط '
      '(هذا يصحح مقاس الغرفة)، أو احذف القياس الثاني إذا أُخذ بشكل خاطئ.',
  'Without a second measurement errors can not be seen. A tape length on any wall works too.': 'بدون قياس ثانٍ لا يمكن كشف الأخطاء. طول بالشريط لأي جدار يفي بالغرض أيضًا.',
  'Measure the longest wall (W{0}) with a tape or laser and type it in. '
          'The whole room is scaled to match.':
      'قس أطول جدار (W{0}) بالشريط أو الليزر وأدخل الطول. '
      'تُعدَّل مقاسات الغرفة كلها لتطابقه.',
  'Tape lengths disagree with each other after scaling: one wall or one tape value is wrong. '
          'Re-type the tape value, or drag that wall\'s corners.':
      'أطوال الشريط غير متطابقة بعد التعديل: جدار أو قيمة شريط خاطئة. '
      'أعد إدخال قيمة الشريط، أو اسحب زوايا ذلك الجدار.',
  'If this is a measuring mistake, delete the stair and measure it again in the Stairs step. '
          'If the stair really is like this, accept it: it is reported as a defect.':
      'إذا كان هذا خطأ قياس فاحذف الدرج وقسه مجددًا في خطوة الدرج. '
      'وإذا كان الدرج هكذا فعلًا فاقبله: سيُسجَّل كعيب.',
  'This is the wall height: from the floor up to the ceiling. '
          'Measure it with a tape or laser and tap "Enter height", or measure it '
          'in the scan (Walls step: aim at the top of a wall, just under the ceiling, and press +).':
      'هذا ارتفاع الجدار: من الأرضية حتى السقف. '
      'قسه بالشريط أو الليزر واضغط "إدخال الارتفاع"، أو قسه '
      'في المسح (خطوة الجدران: صوّب إلى أعلى الجدار تحت السقف مباشرة واضغط +).',
};
