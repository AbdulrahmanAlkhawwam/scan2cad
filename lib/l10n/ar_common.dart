/// Arabic texts (common).
const Map<String, String> arCommon = {
  // Home screen (lib/main.dart)
  '{0} room(s) from the unfinished scan added. '
          'Open each one to check its walls.':
      'تمت إضافة {0} غرف من المسح غير المكتمل. افتح كل غرفة لفحص جدرانها.',
  'Discard the unfinished scan?': 'تجاهل المسح غير المكتمل؟',
  'Its rooms are deleted and cannot be brought back.':
      'ستُحذف غرفه ولا يمكن استعادتها.',
  'Keep': 'إبقاء',
  'Discard': 'تجاهل',
  'Unfinished scan saved as a draft': 'تم حفظ المسح غير المكتمل كمسودة',
  '{0} room(s) · {1} m² · '
          'saved {2}/{3} {4}:{5} '
          'when the app was closed during the scan.':
      '{0} غرف · {1} م² · حُفظ في {2}/{3} {4}:{5} '
      'عندما أُغلق التطبيق أثناء المسح.',
  'Add to project': 'إضافة إلى المشروع',
  '{0} rooms added and placed as scanned · '
          'home total {1} m²':
      'تمت إضافة {0} غرف ووضعها كما مُسحت · مساحة المنزل الكلية {1} م²',
  '"{0}" deleted': 'تم حذف "{0}"',
  'UNDO': 'تراجع',
  'Scan a room first.': 'امسح غرفة أولاً.',
  'CAD files created': 'تم إنشاء ملفات CAD',
  'Saved on the phone in:\n{0}\n': 'تم الحفظ على الهاتف في:\n{0}\n',
  'Could not save to Downloads: {0}\n': 'تعذّر الحفظ في التنزيلات: {0}\n',
  'Units: {0}. '
          'Open the .dxf in AutoCAD and Save As .dwg if needed.':
      'الوحدات: {0}. افتح ملف .dxf في AutoCAD واحفظه بصيغة .dwg عند الحاجة.',
  'millimetres': 'مليمتر',
  'metres': 'متر',
  'Close': 'إغلاق',
  'Share': 'مشاركة',
  'Export failed: {0}': 'فشل التصدير: {0}',
  'Project name': 'اسم المشروع',
  'OK': 'حسناً',
  '{0} m²  ·  {1} walls  ·  H {2} m': '{0} م²  ·  {1} جدران  ·  ارتفاع {2} م',
  'Open / edit': 'فتح / تعديل',
  'Join to home by door': 'ربط بالمنزل عبر الباب',
  'Delete room': 'حذف الغرفة',
  'rooms': 'غرف',
  '{0} m²': '{0} م²',
  'total area': 'المساحة الكلية',
  'verified': 'تم التحقق',
  'Scan your first room': 'امسح غرفتك الأولى',
  'Turn rooms into AutoCAD plans in a few minutes.':
      'حوّل الغرف إلى مخططات AutoCAD في دقائق.',
  'Point the camera at the floor and move slowly.':
      'وجّه الكاميرا نحو الأرضية وتحرّك ببطء.',
  'Tap + on each corner where the walls meet the floor.':
      'اضغط + عند كل زاوية يلتقي فيها الجدار بالأرضية.',
  'Add doors, windows and stairs, then export CAD files.':
      'أضف الأبواب والنوافذ والدرج، ثم صدّر ملفات CAD.',
  'Settings': 'الإعدادات',
  'Rooms': 'الغرف',
  'Scan room': 'مسح غرفة',
  'Export CAD': 'تصدير CAD',

  // Settings (lib/ui/settings_screen.dart)
  'Cancel': 'إلغاء',
  'Save': 'حفظ',
  'Language': 'اللغة',
  'App language': 'لغة التطبيق',
  'Phone language': 'لغة الهاتف',
  'Scanning': 'المسح',
  'Find doors and windows automatically': 'اكتشاف الأبواب والنوافذ تلقائياً',
  'Boxes appear on doors and windows; you confirm them.':
      'تظهر مربعات على الأبواب والنوافذ، وأنت تؤكدها.',
  'Sensitivity': 'الحساسية',
  'Fewer': 'أقل',
  'Normal': 'عادي',
  'More': 'أكثر',
  'Suggested corners from the camera': 'زوايا مقترحة من الكاميرا',
  'A green dot on wall/floor corners near the ring; press + to take it.':
      'نقطة خضراء على زوايا الجدار والأرضية قرب الحلقة؛ اضغط + لاعتمادها.',
  'Hold-still check': 'فحص الثبات',
  'Each point is the average of several readings. Points whose '
          'readings spread more than {0} cm are refused.':
      'كل نقطة هي متوسط عدة قراءات. تُرفض النقاط التي '
      'تتباعد قراءاتها أكثر من {0} سم.',
  'Limit': 'الحد',
  '{0} cm': '{0} سم',
  'Flash in the dark': 'الفلاش في الظلام',
  'Turns the flash on by itself when the room is too dark.':
      'يشغّل الفلاش تلقائياً عندما تكون الغرفة مظلمة جداً.',
  'Step notes': 'ملاحظات الخطوات',
  'Short notes at the start of each step (always under Help).':
      'ملاحظات قصيرة في بداية كل خطوة (متاحة دائماً في المساعدة).',
  'New rooms': 'الغرف الجديدة',
  'Ceiling height until measured': 'ارتفاع الغرفة حتى يُقاس',
  'Used when the height is not measured or typed.':
      'يُستخدم عندما لا يُقاس الارتفاع أو يُكتب.',
  '{0} m': '{0} م',
  'Ceiling height': 'ارتفاع الغرفة',
  'm': 'م',
  'Wall thickness': 'سماكة الجدار',
  'Drawn in the CAD files; each room can change it.':
      'تُرسم في ملفات CAD، ويمكن تغييرها لكل غرفة.',
  'Export': 'التصدير',
  'DXF units': 'وحدات DXF',
  'Millimetres': 'مليمتر',
  'Metres': 'متر',
  'About': 'حول التطبيق',
  'Door/window model: YOLOv8n (Open Images V7), AGPL-3.0.':
      'نموذج الأبواب والنوافذ: YOLOv8n (Open Images V7)، AGPL-3.0.',
  'Reset settings': 'إعادة ضبط الإعدادات',

  // Home plan (lib/ui/home_plan.dart)
  'Home plan · {0} room(s) · {1} m²': 'مخطط المنزل · {0} غرف · {1} م²',
  'Whole home in 3D: drag to rotate, pinch to zoom.':
      'المنزل كاملاً بالـ 3D: اسحب للتدوير، وباعد إصبعيك للتكبير.',
  'Scan more rooms: they are joined here into one home.':
      'امسح غرفاً أخرى: ستُربط هنا في منزل واحد.',
  'All rooms joined. Tap a room to select, drag to move.':
      'كل الغرف مربوطة. اضغط على غرفة لتحديدها، واسحبها لتحريكها.',
  '{0} room(s) not joined yet: select one, then "Join by door".':
      '{0} غرف غير مربوطة بعد: حدّد واحدة، ثم "ربط عبر الباب".',
  'Join by door': 'ربط عبر الباب',
  'Rotate 90°': 'تدوير 90°',
  'Open room': 'فتح الغرفة',
  'No shared door found': 'لم يُعثر على باب مشترك',
  'To join "{0}", both rooms need the connecting door marked '
          '(Doors step of the scan). You can also drag the room into place on the home plan.':
      'لربط "{0}" يجب تحديد الباب الواصل في الغرفتين '
      '(خطوة الأبواب في المسح). ويمكنك أيضاً سحب الغرفة إلى مكانها في مخطط المنزل.',
  'Join "{0}" to the home?': 'ربط "{0}" بالمنزل؟',
  'Which door joins "{0}"?': 'أي باب يربط "{0}"؟',
  'This door looks like the same door as one in another room. '
          'Joining puts both rooms on the two sides of that wall.':
      'يبدو أن هذا الباب هو نفسه باب في غرفة أخرى. '
      'الربط يضع الغرفتين على جانبي ذلك الجدار.',
  'Pick the same door seen from both rooms.':
      'اختر الباب نفسه كما يظهر من الغرفتين.',
  '{0} (W{1}, {2} m)  ↔  {3} (W{4}, {5} m)':
      '{0} (جدار {1}، {2} م)  ↔  {3} (جدار {4}، {5} م)',
  'Same width: best match': 'العرض نفسه: أفضل تطابق',
  'Width differs by {0} cm': 'يختلف العرض بمقدار {0} سم',
  'Later': 'لاحقاً',
  '(not joined)': '(غير مربوطة)',

  // 3D view (lib/ui/room_3d_view.dart)
  '{0}  ·  {1} room(s)  ·  drag to rotate, pinch to zoom':
      '{0}  ·  {1} غرف  ·  اسحب للتدوير، وباعد إصبعيك للتكبير',
  '{0}  ·  H {1} m  ·  drag to rotate, pinch to zoom':
      '{0}  ·  ارتفاع {1} م  ·  اسحب للتدوير، وباعد إصبعيك للتكبير',

  // Status chips (lib/ui/theme.dart)
  'Verified': 'تم التحقق',
  'Check': 'فحص',
  'Needs fixes': 'يحتاج إصلاح',
};
