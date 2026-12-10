import 'package:flutter/material.dart';

import '../core/dxf_writer.dart';
import '../core/settings.dart';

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
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final x = double.tryParse(c.text.replaceAll(',', '.'));
              if (x != null && x >= min && x <= max) Navigator.pop(ctx, x);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (v != null) _set(() => on(v));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _header('Scanning'),
          _group([
            _switch(
              Icons.auto_awesome_outlined,
              'Find doors and windows automatically',
              'Boxes appear on doors and windows; you confirm them.',
              s.autoDetect,
              (v) => s.autoDetect = v,
            ),
            if (s.autoDetect)
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 4, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Sensitivity'),
                    const SizedBox(height: 6),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 0, label: Text('Fewer')),
                        ButtonSegment(value: 1, label: Text('Normal')),
                        ButtonSegment(value: 2, label: Text('More')),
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
              'Suggested corners from the camera',
              'A green dot on wall/floor corners near the ring; press + to take it.',
              s.cameraCorners,
              (v) => s.cameraCorners = v,
            ),
            _switch(
              Icons.pan_tool_outlined,
              'Hold-still check',
              'Each point is the average of several readings. Points whose '
                  'readings spread more than ${s.steadyCm.toStringAsFixed(1)} cm are refused.',
              s.steadyCheck,
              (v) => s.steadyCheck = v,
            ),
            if (s.steadyCheck)
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 0, 16, 8),
                child: Row(
                  children: [
                    const Text('Limit'),
                    Expanded(
                      child: Slider(
                        value: s.steadyCm,
                        min: 1,
                        max: 5,
                        divisions: 8,
                        label: '${s.steadyCm.toStringAsFixed(1)} cm',
                        onChanged: (v) => setState(() => s.steadyCm = v),
                        onChangeEnd: (_) => AppSettings.save(),
                      ),
                    ),
                    Text('${s.steadyCm.toStringAsFixed(1)} cm'),
                  ],
                ),
              ),
            _switch(
              Icons.flashlight_on_outlined,
              'Flash in the dark',
              'Turns the flash on by itself when the room is too dark.',
              s.autoFlash,
              (v) => s.autoFlash = v,
            ),
            _switch(
              Icons.tips_and_updates_outlined,
              'Step notes',
              'Short notes at the start of each step (always under Help).',
              s.tips,
              (v) => s.tips = v,
            ),
          ]),
          _header('New rooms'),
          _group([
            ListTile(
              leading: const Icon(Icons.height),
              title: const Text('Ceiling height until measured'),
              subtitle: const Text(
                'Used when the height is not measured or typed.',
              ),
              trailing: Text('${s.defaultHeight.toStringAsFixed(2)} m'),
              onTap: () => _editNumber(
                'Ceiling height',
                'm',
                s.defaultHeight,
                1.8,
                8,
                (v) => s.defaultHeight = v,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.view_week_outlined),
              title: const Text('Wall thickness'),
              subtitle: const Text(
                'Drawn in the CAD files; each room can change it.',
              ),
              trailing: Text('${s.wallThickness.toStringAsFixed(2)} m'),
              onTap: () => _editNumber(
                'Wall thickness',
                'm',
                s.wallThickness,
                0.05,
                0.6,
                (v) => s.wallThickness = v,
              ),
            ),
          ]),
          _header('Export'),
          _group([
            ListTile(
              leading: const Icon(Icons.straighten),
              title: const Text('DXF units'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<DxfUnits>(
                  segments: const [
                    ButtonSegment(
                      value: DxfUnits.millimeters,
                      label: Text('Millimetres'),
                    ),
                    ButtonSegment(
                      value: DxfUnits.meters,
                      label: Text('Metres'),
                    ),
                  ],
                  selected: {s.units},
                  onSelectionChanged: (v) => _set(() => s.units = v.first),
                ),
              ),
            ),
          ]),
          _header('About'),
          _group([
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('scan2cad 1.0.0'),
              subtitle: Text(
                'Door/window model: YOLOv8n (Open Images V7), AGPL-3.0.',
              ),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('Reset settings'),
              onTap: () => _set(() => AppSettings.i = AppSettings()),
            ),
          ]),
        ],
      ),
    );
  }
}
