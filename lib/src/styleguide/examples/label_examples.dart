import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../styleguide_example.dart';

final labelExamples = ComponentExamples(
  topLevelExampleIndex: 4,
  description: 'An accessible label for a form control.',
  status: ComponentStatus.implemented,
  notes:
      'Import package:discourse_native/discourse_ui.dart. DLabel accepts child, '
      'style and enabled. Registry metrics: 14px, weight 500, line height 1, '
      '8px composition gap, no padding/border/radius, and disabled opacity 0.5. '
      'The host supplies the font family, text scaler and live foreground tokens. '
      'Flutter has no element id registry, so the control slot replaces htmlFor: '
      'DCheckbox.title, DSwitchTile.title and DRadioGroupItem.label toggle their '
      'control and merge one accessible name; DFieldLabel, DInput.labelText, '
      'DTextarea.labelText and DSelect.label focus their editor. A '
      'standalone DLabel is ordinary text. A slot owner wraps the label in its '
      'own DLabel for line height, invalid color and the control-derived '
      'disabled treatment; a nested DLabel inherits those metrics, merges only '
      'its style and dims once. Keep interactive links outside a slot. The form '
      'example composes the accepted DField and DInput owners. '
      'The larger reference FieldDemo belongs to Field; its neighboring '
      'outline, horizontal and submit props are not Label variants.',
  examples: [
    StyleguideExample(
      title: 'Control association and disabled state',
      description:
          'Tap the label or its row to toggle the checkbox. Tab reaches the '
          'native control once; Space toggles it. Disable the control to keep '
          'its value while removing activation. The control derives the '
          'label\'s disabled treatment from its null callback, as the '
          'reference peer-disabled selector does. Sample state is local to '
          'this preview.',
      states: const ['Default', 'Checked', 'Disabled', 'Keyboard', 'Touch'],
      code: '''// Inside a State with bool accepted = false and enabled = true.
DCheckbox(
  contentPadding: EdgeInsets.zero,
  value: accepted,
  onChanged: enabled
      ? (value) => setState(() => accepted = value ?? false)
      : null,
  title: const DLabel(
    child: Text('Accept terms and conditions'),
  ),
)''',
      builder: (_) => const _ControlPreview(),
    ),
    StyleguideExample(
      title: 'Rich labels and wrapping',
      description:
          'A decorative icon and emphasized spans share the label style in a '
          'centered row with the reference 8px gap. '
          'The label wraps at narrow widths and large text sizes. The separate '
          'terms action retains its own focus and semantics; the label does '
          'not contain a second interactive control.',
      states: const ['Rich content', 'Wrapping', 'Text scaling', 'Composition'],
      code: '''// Inside a State with bool updates = false.
DCheckbox(
  contentPadding: EdgeInsets.zero,
  value: updates,
  onChanged: (value) => setState(() => updates = value ?? false),
  title: const DLabel(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: DSpacing.sm,
      children: [
        ExcludeSemantics(child: DIcon(DIcons.envelope, size: 20)),
        Expanded(child: Text.rich(TextSpan(children: [
          TextSpan(text: 'Send me '),
          TextSpan(
            text: 'community updates',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(text: ' with highlights from discussions I follow.'),
        ]))),
      ],
    ),
  ),
)''',
      builder: (_) => const _RichPreview(),
    ),
    StyleguideExample(
      title: 'Label in a form',
      description:
          'This demonstrates Label with the accepted Field and Input owners. '
          'Tap the email label to focus its DInput. Submit an empty or invalid '
          'address to see the shared error and accessible required state. '
          'Submit a valid address, then reset. Form and DInput own validation, '
          'reset and editing; the example keeps the submitted address itself, '
          'and DLabel remains presentational.',
      states: const ['Field composition', 'Required', 'Error', 'Save', 'Reset'],
      code:
          "// Inside a State:\nfinal formKey = GlobalKey<FormState>();\nfinal emailFocus = FocusNode();\nbool updates = false;\nString email = '';\nString? savedEmail;\n\n@override\nvoid dispose() {\n  emailFocus.dispose();\n  super.dispose();\n}\n\nForm(\n  key: formKey,\n  child: Column(children: [\n    DField(children: [\n      DFieldLabel(focusNode: emailFocus, excludeSemantics: true,\n        child: const Text('Your email address')),\n      const DFieldDescription(\n        child: Text('Required. Used only in this local example.')),\n      DFieldControl(label: 'Your email address',\n        description: 'Required. Used only in this local example.',\n        required: true,\n        child: DInput(focusNode: emailFocus,\n          keyboardType: TextInputType.emailAddress, isRequired: true,\n        validator: (value) => (value ?? '').contains('@')\n            ? null : 'Enter an email address containing @.',\n        onChanged: (value) => setState(() { email = value; savedEmail = null; }),\n      )),\n    ]),\n    DCheckbox(\n      value: updates,\n      onChanged: (value) => setState(() => updates = value ?? false),\n      title: const DLabel(child: Text('Send me product updates')),\n    ),\n    DButton(\n      label: const Text('Submit example'),\n      onPressed: () {\n        if (formKey.currentState!.validate()) {\n          setState(() => savedEmail = email);\n        }\n      },\n    ),\n    DButton(\n      label: const Text('Reset form'),\n      onPressed: () {\n        formKey.currentState!.reset();\n        setState(() { updates = false; savedEmail = null; });\n      },\n    ),\n  ]),\n)",
      builder: (_) => const _FormPreview(),
    ),
    StyleguideExample(
      title: 'RTL labels',
      description:
          'Arabic and Hebrew labels inherit DDirection. Leading controls, '
          'wrapping and text alignment follow the reading direction. Both '
          'checkboxes remain interactive and keep their state when the '
          'styleguide theme, width or text scale changes.',
      states: const ['RTL', 'Arabic', 'Hebrew', 'Wrapping'],
      code: '''// Inside a State with bool accepted = false.
DDirection(
  textDirection: TextDirection.rtl,
  child: DCheckbox(
    contentPadding: EdgeInsets.zero,

    value: accepted,
    onChanged: (value) => setState(() => accepted = value ?? false),
    title: const DLabel(child: Text('قبول الشروط والأحكام')),
  ),
)''',
      builder: (_) => const _RtlPreview(),
    ),
    StyleguideExample(
      title: 'Reference demo',
      description:
          'The canonical checkbox and associated label share one activation and accessible name.',
      states: const ['Checkbox', 'Label association', 'Keyboard', 'Touch'],
      code: '''DCheckbox(
  value: accepted,
  onChanged: (value) => setState(() => accepted = value ?? false),
  title: const DLabel(
    child: Text('Accept terms and conditions'),
  ),
)''',
      builder: (_) => const _LabelReferenceDemo(),
    ),
  ],
);

class _LabelReferenceDemo extends StatefulWidget {
  const _LabelReferenceDemo();

  @override
  State<_LabelReferenceDemo> createState() => _LabelReferenceDemoState();
}

class _LabelReferenceDemoState extends State<_LabelReferenceDemo> {
  bool _accepted = false;

  @override
  Widget build(BuildContext context) => DCheckbox(
    contentPadding: EdgeInsets.zero,
    value: _accepted,
    onChanged: (value) => setState(() => _accepted = value ?? false),
    title: const DLabel(child: Text('Accept terms and conditions')),
  );
}

class _ControlPreview extends StatefulWidget {
  const _ControlPreview();

  @override
  State<_ControlPreview> createState() => _ControlPreviewState();
}

class _ControlPreviewState extends State<_ControlPreview> {
  bool _accepted = false;
  bool _enabled = true;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DCheckbox(
        key: const ValueKey('label-terms'),
        contentPadding: EdgeInsets.zero,

        value: _accepted,
        onChanged: _enabled
            ? (value) => setState(() => _accepted = value ?? false)
            : null,
        title: const DLabel(child: Text('Accept terms and conditions')),
      ),
      DSwitchTile(
        key: const ValueKey('label-enable'),
        contentPadding: EdgeInsets.zero,
        title: const DLabel(child: Text('Enable terms control')),
        value: _enabled,
        onChanged: (value) => setState(() => _enabled = value),
      ),
      Text(_accepted ? 'Terms accepted' : 'Terms not accepted'),
    ],
  );
}

class _RichPreview extends StatefulWidget {
  const _RichPreview();

  @override
  State<_RichPreview> createState() => _RichPreviewState();
}

class _RichPreviewState extends State<_RichPreview> {
  bool _updates = false;
  bool _showTerms = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DCheckbox(
        contentPadding: EdgeInsets.zero,

        value: _updates,
        onChanged: (value) => setState(() => _updates = value ?? false),
        title: const DLabel(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: DSpacing.sm,
            children: [
              ExcludeSemantics(child: DIcon(DIcons.envelope, size: 20)),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: 'Send me '),
                      TextSpan(
                        text: 'community updates',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      TextSpan(
                        text: ' with highlights from discussions I follow.',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: DSpacing.sm),
      DButton(
        onPressed: () => setState(() => _showTerms = !_showTerms),
        label: DefaultTextStyle(
          style: DText.styleOf(context, DTextVariant.small),
          child: Text(_showTerms ? 'Hide example terms' : 'Read example terms'),
        ),
      ),
      if (_showTerms) ...[
        const SizedBox(height: DSpacing.sm),
        const DText(
          'You can change this local preference at any time. '
          'No email is sent by this example.',
          variant: DTextVariant.muted,
        ),
      ],
    ],
  );
}

class _FormPreview extends StatefulWidget {
  const _FormPreview();

  @override
  State<_FormPreview> createState() => _FormPreviewState();
}

class _FormPreviewState extends State<_FormPreview> {
  final _formKey = GlobalKey<FormState>();
  final _emailFocus = FocusNode();
  bool _updates = false;
  String? _savedEmail;
  String _email = '';

  @override
  void dispose() {
    _emailFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _formKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DField(
          children: [
            DFieldLabel(
              focusNode: _emailFocus,
              excludeSemantics: true,
              child: const Text('Your email address'),
            ),
            const DFieldDescription(
              child: Text('Required. Used only in this local example.'),
            ),
            DFieldControl(
              label: 'Your email address',
              description: 'Required. Used only in this local example.',
              required: true,
              child: DInput(
                key: const ValueKey('label-email'),
                focusNode: _emailFocus,
                keyboardType: TextInputType.emailAddress,
                isRequired: true,
                validator: (value) => (value ?? '').contains('@')
                    ? null
                    : 'Enter an email address containing @.',
                onChanged: (value) => setState(() {
                  _email = value;
                  _savedEmail = null;
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: DSpacing.md),
        DCheckbox(
          contentPadding: EdgeInsets.zero,

          value: _updates,
          onChanged: (value) => setState(() => _updates = value ?? false),
          title: const DLabel(child: Text('Send me product updates')),
        ),
        const SizedBox(height: DSpacing.md),
        Wrap(
          spacing: DSpacing.sm,
          runSpacing: DSpacing.sm,
          children: [
            DButton(
              key: const ValueKey('label-submit'),
              label: const Text('Submit example'),
              onPressed: () {
                if (_formKey.currentState!.validate()) {
                  setState(() => _savedEmail = _email);
                }
              },
            ),
            DButton(
              key: const ValueKey('label-form-reset'),
              label: const Text('Reset form'),
              onPressed: () {
                _formKey.currentState!.reset();
                setState(() {
                  _updates = false;
                  _savedEmail = null;
                });
              },
            ),
          ],
        ),
        if (_savedEmail case final email?) ...[
          const SizedBox(height: DSpacing.md),
          Semantics(liveRegion: true, child: Text('Saved locally: $email')),
        ],
      ],
    ),
  );
}

class _RtlPreview extends StatefulWidget {
  const _RtlPreview();

  @override
  State<_RtlPreview> createState() => _RtlPreviewState();
}

class _RtlPreviewState extends State<_RtlPreview> {
  bool _arabic = false;
  bool _hebrew = false;

  @override
  Widget build(BuildContext context) => DDirection(
    textDirection: TextDirection.rtl,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DCheckbox(
          key: const ValueKey('label-arabic'),
          contentPadding: EdgeInsets.zero,

          value: _arabic,
          onChanged: (value) => setState(() => _arabic = value ?? false),
          title: const DLabel(child: Text('قبول الشروط والأحكام')),
        ),
        DCheckbox(
          key: const ValueKey('label-hebrew'),
          contentPadding: EdgeInsets.zero,

          value: _hebrew,
          onChanged: (value) => setState(() => _hebrew = value ?? false),
          title: const DLabel(child: Text('קבל תנאים והגבלות')),
        ),
      ],
    ),
  );
}
