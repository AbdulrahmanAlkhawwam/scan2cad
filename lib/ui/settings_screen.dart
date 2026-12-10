import 'package:flutter/material.dart';

import '../core/dxf_writer.dart';
import '../core/i18n.dart';
import '../core/settings.dart';
import '../main.dart' show languageChanged;

/// All app options in one place. Changes are saved at once.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings get s => AppSettings.i;

  void _set(VoidCallback f) {
    setState(f);
    AppSettings.save();
  }

  /// Saves the language and rebuilds the app in it.
  void _setLanguage(String lang) {
    if (lang == s.language) return;
    _set(() => s.language = lang);
    languageChanged.value++;
  }

  Widget _header(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 16, 6),
    child: Text(
      t,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _group(List<Widget> children) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 16),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(height: 1, indent: 56),
          children[i],
        ],
      ],
    ),
  );

  Widget _switch(
    IconData icon,
    String title,
    String sub,
    bool v,
    ValueChanged<bool> on,
  ) => SwitchListTile(
    secondary: Icon(icon),
    title: Text(title),
    subtitle: Text(sub),
    value: v,
    onChanged: (x) => _set(() => on(x)),
  );

  Future<void> _editNumber(
    String title,
    String unit,
    double value,
    double min,
    double max,
    ValueChanged<double> on,
  ) async {
    final c = TextEditingController(text: value.toStringAsFixed(2));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            suffixText: unit,
            helperText:
                '${min.toStringAsFixed(2)} – ${max.toStringAsFixed(2)} $unit',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () {
              final x = double.tryParse(c.text.replaceAll(',', '.'));
              if (x != null && x >= min && x <= max) Navigator.pop(ctx, x);
            },
            child: Text(tr('Save')),
          ),
        ],
      ),
    );
    if (v != null) _set(() => on(v));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Settings'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _header(tr('Language')),
          _group([
            ListTile(
              leading: const Icon(Icons.language),
              title: Text(tr('App language')),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'system',
                      label: Text(tr('Phone language')),
                    ),
                    // Each language name is shown in its own language.
                    const ButtonSegment(value: 'en', label: Text('English')),
                    const ButtonSegment(value: 'ar', label: Text('العربية')),
                  ],
                  selected: {s.language},
                  onSelectionChanged: (v) => _setLanguage(v.first),
                ),
              ),
            ),
          ]),
          _header(tr('Scanning')),
          _group([
            _switch(
              Icons.auto_awesome_outlined,
              tr('Find doors and windows automatically'),
              tr('Boxes appear on doors and windows; you confirm them.'),
              s.autoDetect,
              (v) => s.autoDetect = v,
            ),
            if (s.autoDetect)
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 4, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Sensitivity')),
                    const SizedBox(height: 6),
                    SegmentedButton<int>(
                      segments: [
                        ButtonSegment(value: 0, label: Text(tr('Fewer'))),
                        ButtonSegment(value: 1, label: Text(tr('Normal'))),
                        ButtonSegment(value: 2, label: Text(tr('More'))),
                      ],
                      selected: {s.detectLevel},
                      onSelectionChanged: (v) =>
                          _set(() => s.detectLevel = v.first),
                    ),
                  ],
                ),
              ),
            _switch(
              Icons.grid_goldenratio,
              tr('Suggested corners from the camera'),
              tr(
                'A green dot on wall/floor corners near the ring; press + to take it.',
              ),
              s.cameraCorners,
              (v) => s.cameraCorners = v,
            ),
            _switch(
              Icons.pan_tool_outlined,
              tr('Hold-still check'),
              tr(
                'Each point is the average of several readings. Points whose '
                'readings spread more than {0} cm are refused.',
                [s.steadyCm.toStringAsFixed(1)],
              ),
              s.steadyCheck,
              (v) => s.steadyCheck = v,
            ),
            if (s.steadyCheck)
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 0, 16, 8),
                child: Row(
                  children: [
                    Text(tr('Limit')),
                    Expanded(
                      child: Slider(
                        value: s.steadyCm,
                        min: 1,
                        max: 5,
                        divisions: 8,
                        label: tr('{0} cm', [s.steadyCm.toStringAsFixed(1)]),
                        onChanged: (v) => setState(() => s.steadyCm = v),
                        onChangeEnd: (_) => AppSettings.save(),
                      ),
                    ),
                    Text(tr('{0} cm', [s.steadyCm.toStringAsFixed(1)])),
                  ],
                ),
              ),
            _switch(
              Icons.flashlight_on_outlined,
              tr('Flash in the dark'),
              tr('Turns the flash on by itself when the room is too dark.'),
              s.autoFlash,
              (v) => s.autoFlash = v,
            ),
            _switch(
              Icons.tips_and_updates_outlined,
              tr('Step notes'),
              tr('Short notes at the start of each step (always under Help).'),
              s.tips,
              (v) => s.tips = v,
            ),
          ]),
          _header(tr('New rooms')),
          _group([
            ListTile(
              leading: const Icon(Icons.height),
              title: Text(tr('Ceiling height until measured')),
              subtitle: Text(
                tr('Used when the height is not measured or typed.'),
              ),
              trailing: Text(tr('{0} m', [s.defaultHeight.toStringAsFixed(2)])),
              onTap: () => _editNumber(
                tr('Ceiling height'),
                tr('m'),
                s.defaultHeight,
                1.8,
                8,
                (v) => s.defaultHeight = v,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.view_week_outlined),
              title: Text(tr('Wall thickness')),
              subtitle: Text(
                tr('Drawn in the CAD files; each room can change it.'),
              ),
              trailing: Text(tr('{0} m', [s.wallThickness.toStringAsFixed(2)])),
              onTap: () => _editNumber(
                tr('Wall thickness'),
                tr('m'),
                s.wallThickness,
                0.05,
                0.6,
                (v) => s.wallThickness = v,
              ),
            ),
          ]),
          _header(tr('Export')),
          _group([
            ListTile(
              leading: const Icon(Icons.straighten),
              title: Text(tr('DXF units')),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<DxfUnits>(
                  segments: [
                    ButtonSegment(
                      value: DxfUnits.millimeters,
                      label: Text(tr('Millimetres')),
                    ),
                    ButtonSegment(
                      value: DxfUnits.meters,
                      label: Text(tr('Metres')),
                    ),
                  ],
                  selected: {s.units},
                  onSelectionChanged: (v) => _set(() => s.units = v.first),
                ),
              ),
            ),
          ]),
          _header(tr('About')),
          _group([
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('scan2cad 1.0.0'),
              subtitle: Text(
                tr('Door/window model: YOLOv8n (Open Images V7), AGPL-3.0.'),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: Text(tr('Reset settings')),
              onTap: () {
                final lang = s.language;
                _set(() => AppSettings.i = AppSettings());
                // The reset language must show at once too.
                if (s.language != lang) languageChanged.value++;
              },
            ),
          ]),
        ],
      ),
    );
  }
}
