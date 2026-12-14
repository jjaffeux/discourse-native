import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/theme/discourse_typography.dart';
import 'package:flutter/material.dart';

import '../styleguide_example.dart';

final sliderExamples = ComponentExamples(
  status: ComponentStatus.implemented,
  description: 'Choose one value, a range, or several ordered values.',
  notes:
      'DSlider is controlled scalar input; '
      'DMultiSlider accepts two values for a range or any positive thumb count. '
      'Values are ordered; pointer input pushes neighbours and keyboard input stops at them. Each thumb is a Tab stop '
      'with its own semantic label. Arrows step; Shift+arrows and Page keys step '
      'by 10 units by default (largeStep overrides this); Home/End select bounds. Horizontal direction follows RTL, '
      'vertical increases upward. step:null enables continuous pointer input. '
      'The timeline preset can show decorative marks aligned to the thumb values. '
      'A null callback disables input. DSliderField and DMultiSliderField support '
      'Form validation, save, reset and external updates. The base-nova 12px '
      'white thumb, 4px track and 3px ring use the visible control bounds. No value tooltip is invented. During a drag controlled values remain authoritative; '
      'parent acceptance, clamping and external updates render immediately. '
      'onChangeCancel does not undo changes already delivered to onChanged.',
  examples: [
    StyleguideExample(
      title: 'Appearance ramps',
      description:
          'Tint, opacity and texture intensity use a colour ramp, checkerboard or wave. The ring, keyboard steps and disabled state share Slider behavior.',
      code:
          'DSlider(value: value, max: 1, step: .01, variant: DSliderVariant.ramp, ramp: DSliderRamp(startColor: background, endColor: accent), onChanged: update)',
      builder: (_) => const _AppearanceRamps(),
    ),
    StyleguideExample(
      title: 'Strength',
      description:
          'A standard slider for effect strength, with the same pointer, keyboard and screen-reader behavior.',
      code:
          'DSlider(value: strength, semanticLabel: "Strength", onChanged: updateStrength)',
      builder: (_) => const _FilledStrength(),
    ),
    for (final example in [
      ('Default', <double>[75], Axis.horizontal, false, false),
      ('Timeline', <double>[25], Axis.horizontal, false, false),
      ('Range', <double>[25, 50], Axis.horizontal, false, false),
      ('Multiple Thumbs', <double>[10, 20, 70], Axis.horizontal, false, false),
      ('Vertical', <double>[25, 75], Axis.vertical, false, false),
      ('Controlled', <double>[0.3, 0.7], Axis.horizontal, false, false),
      ('Disabled', <double>[50], Axis.horizontal, true, false),
      ('RTL', <double>[75], Axis.horizontal, false, true),
      (
        'Overlapping thumbs',
        <double>[50, 50, 50],
        Axis.horizontal,
        false,
        false,
      ),
    ])
      StyleguideExample(
        title: example.$1,
        description: example.$1 == 'Controlled'
            ? 'Temperature, from 0 to 1 in steps of 0.1.'
            : 'Drag the track or thumbs; Tab to each thumb and try arrows, Page Up/Down and Home/End.',
        states: [example.$1, 'Keyboard', 'Live theme'],
        code: example.$1 == 'Vertical'
            ? _verticalCode
            : '''// List<double> values = ${example.$2}; // local State
DMultiSlider(
  values: values,
  ${example.$1 == 'Controlled' ? 'max: 1, step: 0.1,' : 'max: 100, step: ${example.$1 == 'Range'
                        ? 5
                        : example.$1 == 'Multiple Thumbs'
                        ? 10
                        : 1},'}
  ${example.$1 == 'Timeline' ? 'variant: DSliderVariant.timeline,' : ''}
  orientation: Axis.${example.$3.name},
  semanticLabels: ${[for (var i = 0; i < example.$2.length; i++) "'Value ${i + 1}'"]},
  onChanged: ${example.$4 ? 'null' : '(next) => setState(() => values = next)'},
)''',
        builder: (_) => example.$1 == 'Vertical'
            ? const _VerticalReference()
            : _SliderDemo(
                initial: example.$2,
                step: example.$1 == 'Range'
                    ? 5
                    : example.$1 == 'Multiple Thumbs'
                    ? 10
                    : 1,
                axis: example.$3,
                variant: example.$1 == 'Timeline'
                    ? DSliderVariant.timeline
                    : DSliderVariant.standard,
                disabled: example.$4,
                rtl: example.$5,
                temperature: example.$1 == 'Controlled',
              ),
      ),
    for (final policy in DSliderThumbCollisionBehavior.values)
      StyleguideExample(
        title: 'Collision: ${policy.name}',
        description:
            'Drag one thumb through the others. A 10-unit minimum gap stays valid. '
            'Swap follows the accepted value into its new semantic and focus slot.',
        code:
            '''DMultiSlider(values: values, step: 5, minStepsBetweenValues: 2,
  thumbCollisionBehavior: DSliderThumbCollisionBehavior.${policy.name},
  semanticLabels: const ['Low', 'Middle', 'High'],
  onChanged: (next) => setState(() => values = next),
)''',
        states: [policy.name, 'Minimum spacing', 'Controlled acceptance'],
        builder: (_) => _CollisionDemo(policy: policy),
      ),
    StyleguideExample(
      title: 'Form',
      description:
          'Validate a minimum of 20, save it, then reset to 10. Errors wrap at narrow widths.',
      code: '''DSliderField(initialValue: 10, semanticLabel: 'Budget',
  validator: (value) => value! < 20 ? 'Choose at least 20.' : null,
  onSaved: (value) => saved = value,
)''',
      states: const ['Invalid', 'Save', 'Reset'],
      builder: (_) => const _SliderForm(),
    ),
    StyleguideExample(
      title: 'Buffered playback and lifecycle',
      description:
          'A local playback value and buffered position; disable while loading or remove during use.',
      code: '''DSlider(value: position, max: 120, step: null,
  secondaryTrackValue: 90, semanticLabel: 'Playback position',
  onChanged: loading ? null : (next) => setState(() => position = next),
)''',
      states: const ['Continuous', 'Buffered', 'Disabled', 'Removal'],
      builder: (_) => const _PlaybackDemo(),
    ),
  ],
);

class _SliderDemo extends StatefulWidget {
  const _SliderDemo({
    required this.initial,
    required this.step,
    required this.axis,
    this.variant = DSliderVariant.standard,
    required this.disabled,
    required this.rtl,
    required this.temperature,
  });
  final List<double> initial;
  final double step;
  final Axis axis;
  final DSliderVariant variant;
  final bool disabled, rtl, temperature;
  @override
  State<_SliderDemo> createState() => _SliderDemoState();
}

class _SliderDemoState extends State<_SliderDemo> {
  late List<double> _values = widget.initial;
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: widget.rtl ? TextDirection.rtl : Directionality.of(context),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.temperature) ...[
            Row(
              children: [
                const Expanded(child: DLabel(child: Text('Temperature'))),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _values.map((v) => v.toStringAsFixed(1)).join(', '),
                    style: TextStyle(
                      fontSize: DiscourseTypography.sm,
                      color: DTokens.of(context).mutedForeground,
                    ),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(
            height: widget.axis == Axis.vertical ? 160 : 48,
            child: DMultiSlider(
              variant: widget.variant,
              values: _values,
              orientation: widget.axis,
              max: widget.temperature ? 1 : 100,
              step: widget.temperature ? 0.1 : widget.step,
              semanticLabels: [
                for (var i = 0; i < _values.length; i++)
                  widget.temperature
                      ? 'Temperature ${i + 1}'
                      : 'Value ${i + 1}',
              ],
              onChanged: widget.disabled
                  ? null
                  : (values) => setState(() => _values = values),
            ),
          ),
        ],
      ),
    ),
  );
}

class _VerticalReference extends StatefulWidget {
  const _VerticalReference();
  @override
  State<_VerticalReference> createState() => _VerticalReferenceState();
}

class _VerticalReferenceState extends State<_VerticalReference> {
  double _first = 50, _second = 25;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 84,
    height: 160,
    child: Stack(
      children: [
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 48,
          child: DMultiSlider(
            values: [_first],
            orientation: Axis.vertical,
            semanticLabels: const ['First vertical value'],
            onChanged: (v) => setState(() => _first = v.single),
          ),
        ),
        Positioned(
          left: 36,
          top: 0,
          bottom: 0,
          width: 48,
          child: DMultiSlider(
            values: [_second],
            orientation: Axis.vertical,
            semanticLabels: const ['Second vertical value'],
            onChanged: (v) => setState(() => _second = v.single),
          ),
        ),
      ],
    ),
  );
}

class _SliderForm extends StatefulWidget {
  const _SliderForm();
  @override
  State<_SliderForm> createState() => _SliderFormState();
}

class _SliderFormState extends State<_SliderForm> {
  final _key = GlobalKey<FormState>();
  double? _saved;
  @override
  Widget build(BuildContext context) => Form(
    key: _key,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DSliderField(
          initialValue: 10,
          semanticLabel: 'Budget',
          validator: (value) => value! < 20 ? 'Choose at least 20.' : null,
          onSaved: (value) => setState(() => _saved = value),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            DButton(
              label: const Text('Save'),
              onPressed: () {
                if (_key.currentState!.validate()) _key.currentState!.save();
              },
            ),
            DButton(
              label: const Text('Reset'),
              onPressed: () => _key.currentState!.reset(),
            ),
          ],
        ),
        Text('Saved: ${_saved ?? 'none'}'),
      ],
    ),
  );
}

class _PlaybackDemo extends StatefulWidget {
  const _PlaybackDemo();
  @override
  State<_PlaybackDemo> createState() => _PlaybackDemoState();
}

class _PlaybackDemoState extends State<_PlaybackDemo> {
  double _position = 30;
  bool _loading = false, _visible = true;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('${_position.round()} / 120 seconds'),
      if (_visible)
        DSlider(
          value: _position,
          max: 120,
          step: null,
          secondaryTrackValue: 90,
          semanticLabel: 'Playback position',
          semanticFormatterCallback: (value) => '${value.round()} seconds',
          onChanged: _loading
              ? null
              : (value) => setState(() => _position = value),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          DButton(
            label: Text(_loading ? 'Ready' : 'Loading'),
            onPressed: () => setState(() => _loading = !_loading),
          ),
          DButton(
            label: Text(_visible ? 'Remove' : 'Restore'),
            onPressed: () => setState(() => _visible = !_visible),
          ),
        ],
      ),
    ],
  );
}

const _verticalCode =
    "// Two independent vertical sliders, 160px high; 36px between thumb centers.\nSizedBox(width: 84, height: 160, child: Stack(children: [\n  Positioned(left: 0, top: 0, bottom: 0, width: 48,\n    child: DMultiSlider(values: [first], orientation: Axis.vertical,\n      semanticLabels: const ['First vertical value'],\n      onChanged: (v) => setState(() => first = v.single))),\n  Positioned(left: 36, top: 0, bottom: 0, width: 48,\n    child: DMultiSlider(values: [second], orientation: Axis.vertical,\n      semanticLabels: const ['Second vertical value'],\n      onChanged: (v) => setState(() => second = v.single))),\n]))";

class _CollisionDemo extends StatefulWidget {
  const _CollisionDemo({required this.policy});
  final DSliderThumbCollisionBehavior policy;
  @override
  State<_CollisionDemo> createState() => _CollisionDemoState();
}

class _CollisionDemoState extends State<_CollisionDemo> {
  List<double> _values = [20, 40, 60];
  bool _accept = true;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 320),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_values.map((v) => v.round()).join(', ')),
        DMultiSlider(
          values: _values,
          step: 5,
          minStepsBetweenValues: 2,
          thumbCollisionBehavior: widget.policy,
          semanticLabels: const ['Low', 'Middle', 'High'],
          onChanged: (next) {
            if (_accept) setState(() => _values = next);
          },
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            DButton(
              label: Text(
                _accept ? 'Reject proposals' : 'Accept proposals',
                maxLines: 3,
              ),
              onPressed: () => setState(() => _accept = !_accept),
            ),
            DButton(
              label: const Text('Reset'),
              onPressed: () => setState(() => _values = [20, 40, 60]),
            ),
          ],
        ),
      ],
    ),
  );
}

class _FilledStrength extends StatefulWidget {
  const _FilledStrength();
  @override
  State<_FilledStrength> createState() => _FilledStrengthState();
}

class _FilledStrengthState extends State<_FilledStrength> {
  double strength = 57;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 136,
    child: DSlider(
      value: strength,
      variant: DSliderVariant.standard,
      semanticLabel: 'Strength',
      onChanged: (value) => setState(() => strength = value),
    ),
  );
}

class _AppearanceRamps extends StatefulWidget {
  const _AppearanceRamps();
  @override
  State<_AppearanceRamps> createState() => _AppearanceRampsState();
}

class _AppearanceRampsState extends State<_AppearanceRamps> {
  double value = .3;
  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    return Column(
      spacing: 16,
      children: [
        for (final pattern in DSliderRampPattern.values)
          DSlider(
            value: value,
            max: 1,
            step: .01,
            variant: DSliderVariant.ramp,
            semanticLabel: pattern.name,
            ramp: DSliderRamp(
              pattern: pattern,
              startColor: tokens.background.withValues(alpha: .7),
              endColor: tokens.primary,
            ),
            onChanged: (next) => setState(() => value = next),
          ),
        DSlider(
          value: value,
          max: 1,
          variant: DSliderVariant.ramp,
          semanticLabel: 'Disabled ramp',
          onChanged: null,
        ),
      ],
    );
  }
}
