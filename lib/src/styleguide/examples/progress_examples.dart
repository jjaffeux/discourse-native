import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';

import '../styleguide_example.dart';

final progressExamples = ComponentExamples(
  status: ComponentStatus.implemented,
  description: 'Completion and ongoing work, with optional labels and values.',
  notes:
      'Default range is 0–100; use max: 1 for fractional '
      'application values. Null/non-finite values are unknown; finite values clamp '
      'between zero and max. Progress is read-only and does not take keyboard focus. '
      'Use semanticsLabel for the accessible name. When DProgressLabel repeats '
      'that name visually, wrap it in ExcludeSemantics. DProgressValue supports '
      'localized builders. '
      'A 150ms fill transition respects reduced motion. Unknown work uses a '
      'one-third moving segment (static with reduced motion), a documented native '
      'adaptation for existing async strips. DButton controls temporarily replace '
      'the upstream demonstrative Slider; Slider remains its own catalogue task.',
  examples: [
    StyleguideExample(
      title: 'Basic',
      description:
          'The reference 60% width example advances from 13 to 66 after 500ms. Replay it locally.',
      states: const ['Determinate', 'Controlled'],
      code: "DProgress(value: 13, semanticsLabel: 'Loading content')",
      builder: (_) => const _Basic(),
    ),
    StyleguideExample(
      title: 'With label and value',
      description:
          'Show the upload name and percentage above a full-width track. '
          'The progress indicator announces the name and current value.',
      states: const ['Label', 'Value', 'Composition'],
      code: '''const DProgress(
  value: 56,
  semanticsLabel: 'Upload progress',
  track: Column(
    mainAxisSize: MainAxisSize.min,
    spacing: DSpacing.sm,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: DSpacing.sm,
        children: [
          Expanded(
            child: ExcludeSemantics(
              child: DProgressLabel(child: Text('Upload progress')),
            ),
          ),
          DProgressValue(),
        ],
      ),
      DProgressTrack(),
    ],
  ),
)''',
      builder: (_) => const _ReferenceFrame(
        child: DProgress(
          value: 56,
          semanticsLabel: 'Upload progress',
          track: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: DSpacing.sm,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: DSpacing.sm,
                children: [
                  Expanded(
                    child: ExcludeSemantics(
                      child: DProgressLabel(child: Text('Upload progress')),
                    ),
                  ),
                  DProgressValue(),
                ],
              ),
              DProgressTrack(),
            ],
          ),
        ),
      ),
    ),
    StyleguideExample(
      title: 'Controlled',
      description:
          'Change local progress with pointer, touch, Tab and Return. '
          'The value survives live theme, direction and text-size changes.',
      states: const ['Controlled', 'Keyboard', 'Clamping'],
      code:
          "DProgress(value: value,\n  track: const Column(children: [DProgressTrack(), DProgressValue()]))\n// Caller owns value; DButton updates it with setState.\n// Later compose the independently implemented Slider here.",
      builder: (_) => const _ReferenceFrame(child: _Controlled()),
    ),
    StyleguideExample(
      title: 'RTL',
      description: 'Logical-start fill in a right-to-left direction.',
      states: const ['RTL'],
      code:
          "Directionality(textDirection: TextDirection.rtl,\n  child: DProgress(value: 56))",
      builder: (_) => const _ReferenceFrame(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: DProgress(value: 56),
        ),
      ),
    ),
    StyleguideExample(
      title: 'Async and range edges',
      description:
          'Unknown, zero, complete and out-of-range data. Reduced motion '
          'stops unknown-work animation.',
      states: const ['Indeterminate', 'Reduced motion', 'Min/max'],
      code:
          "const DProgress(value: null)\nconst DProgress(value: 150, max: 200)",
      builder: (_) => const Column(
        children: [
          DProgress(),
          SizedBox(height: 24),
          DProgress(value: 150, max: 200),
          SizedBox(height: 24),
          DProgress(value: -10),
          SizedBox(height: 24),
          DProgress(value: 120),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Explicit parts',
      description:
          'The root can supply state and semantics to a caller-owned '
          'layout. Track and indicator colors remain live tokens.',
      states: const ['Track', 'Custom composition'],
      code: '''const DProgress(
  value: 40,
  semanticsLabel: 'Processing attachments',
  track: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(
        child: DProgressLabel(child: Text('Processing attachments')),
      ),
      SizedBox(height: 12),
      DProgressTrack(),
      SizedBox(height: 12),
      DProgressValue(),
    ],
  ),
)''',
      builder: (_) => const DProgress(
        value: 40,
        semanticsLabel: 'Processing attachments',
        track: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: DProgressLabel(child: Text('Processing attachments')),
            ),
            SizedBox(height: 12),
            DProgressTrack(),
            SizedBox(height: 12),
            DProgressValue(),
          ],
        ),
      ),
    ),
  ],
);

class _Basic extends StatefulWidget {
  const _Basic();
  @override
  State<_Basic> createState() => _BasicState();
}

class _BasicState extends State<_Basic> {
  double value = 13;
  Timer? timer;
  void advance() {
    timer?.cancel();
    timer = Timer(
      const Duration(milliseconds: 500),
      () => setState(() => value = 66),
    );
  }

  @override
  void initState() {
    super.initState();
    advance();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      FractionallySizedBox(
        widthFactor: .6,
        child: DProgress(value: value, semanticsLabel: 'Loading content'),
      ),
      const SizedBox(height: 24),
      DButton(
        onPressed: () {
          setState(() => value = 13);
          advance();
        },
        label: const Text('Replay'),
      ),
    ],
  );
}

class _Controlled extends StatefulWidget {
  const _Controlled();
  @override
  State<_Controlled> createState() => _ControlledState();
}

class _ControlledState extends State<_Controlled> {
  double? value = 50;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      DProgress(
        value: value,
        track: const Column(children: [DProgressTrack(), DProgressValue()]),
      ),
      const SizedBox(height: 24),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          DButton(
            onPressed: () => setState(() => value = (value ?? 0) - 10),
            label: const Text('Decrease'),
          ),
          DButton(
            onPressed: () => setState(() => value = (value ?? 0) + 10),
            label: const Text('Increase'),
          ),
          DButton(
            onPressed: () => setState(() => value = value == null ? 50 : null),
            label: const Text('Unknown / resume'),
          ),
        ],
      ),
    ],
  );
}

class _ReferenceFrame extends StatelessWidget {
  const _ReferenceFrame({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 384),
      child: child,
    ),
  );
}
