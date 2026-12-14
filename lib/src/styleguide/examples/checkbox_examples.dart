import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/src/theme/discourse_typography.dart';
import 'package:flutter/material.dart';

import '../styleguide_example.dart';

final checkboxExamples = ComponentExamples(
  status: ComponentStatus.implemented,
  description: 'Choose one or more options with a checkbox.',
  notes:
      'DCheckbox owns one focus and semantic target, including its optional '
      'title and subtitle. Use value/onChanged for controlled state, or '
      'DCheckbox.defaultValue for local default state. Null is mixed with '
      'tristate enabled. DCheckboxFormField integrates validation, save and reset. '
      'Independent actions belong outside title/subtitle. Reference control is '
      '16px with a DIcon check or mixed-state minus in the selected icon family. '
      'DCheckboxSize.large is 24px; DCheckboxSize.compact is 14px for menu rows. '
      'All sizes have matching hit areas. '
      'Use the shared preview controls for live light/dark/custom palettes, '
      '360px width, 200% text, RTL and reduced motion.',
  examples: [
    StyleguideExample(
      title: 'Sizes',
      description:
          'Standard 16px, large 24px and compact 14px checkboxes. Mobile todos use the large size; inline spacing stays outside the hit area.',
      states: const [
        'Standard',
        'Large',
        'Compact',
        'Unchecked',
        'Checked',
        'Mixed',
      ],
      code:
          "DCheckbox(value: false, onChanged: onChanged, size: DCheckboxSize.large)\nDCheckbox(value: true, onChanged: onChanged, size: DCheckboxSize.large)\nDCheckbox(value: null, onChanged: onChanged, size: DCheckboxSize.large, tristate: true)",
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final size in DCheckboxSize.values)
            Padding(
              padding: const EdgeInsets.only(bottom: DSpacing.md),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final value in <bool?>[false, true, null])
                    DCheckbox(
                      value: value,
                      onChanged: (_) {},
                      size: size,
                      inline: true,
                      tristate: true,

                      semanticLabel: '${size.name} checkbox',
                    ),
                  Text(switch (size) {
                    DCheckboxSize.compact => '14px',
                    DCheckboxSize.standard => '16px',
                    DCheckboxSize.large => '24px',
                  }),
                ],
              ),
            ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Basic and description',
      description:
          'Click the label or press Space while focused. Each checkbox keeps its own local state.',
      states: const ['Default', 'Checked', 'Description', 'Disabled'],
      code:
          "DCheckbox.defaultValue(title: DLabel(child: Text('Accept terms and conditions')))\nDCheckbox.defaultValue(\n  title: Text('Accept terms and conditions'),\n  subtitle: Text('By clicking this checkbox, you agree to the terms.'),\n)\nDCheckbox.defaultValue(enabled: false, title: Text('Enable notifications'))",
      builder: (_) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DCheckbox.defaultValue(
            title: DLabel(child: Text('Accept terms and conditions')),
          ),
          SizedBox(height: 20),
          DCheckbox.defaultValue(
            title: Text('Accept terms and conditions'),
            subtitle: Text(
              'By clicking this checkbox, you agree to the terms.',
            ),
          ),
          SizedBox(height: 20),
          DCheckbox.defaultValue(
            enabled: false,
            title: Text('Enable notifications'),
          ),
          SizedBox(height: 20),
          _NotificationCard(),
        ],
      ),
    ),
    StyleguideExample(
      title: 'All states',
      description:
          'The first three controls start unchecked, checked and mixed. Mixed activates to checked. Invalid controls retain their value and remain interactive.',
      states: const [
        'Unchecked',
        'Checked',
        'Indeterminate',
        'Disabled',
        'Read only',
        'Invalid',
        'Focus',
      ],
      code:
          "// State owns bool? mixed, which starts null.\nDCheckbox(value: mixed, tristate: true,\n  onChanged: (value) => setState(() => mixed = value),\n  title: Text('Mixed selection'))\nDCheckbox.defaultValue(invalid: true, title: Text('Accept terms and conditions'))",
      builder: (_) => const _AllStates(),
    ),
    StyleguideExample(
      title: 'Inline text alignment',
      description:
          'Align artwork with the first text line and keep spacing outside its hit area.',
      states: const ['Inline', 'Wrapped label'],
      code:
          '''const style = TextStyle(fontSize: DiscourseTypography.sm, height: 1.6);
Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
  DCheckbox.defaultValue(inline: true, inlineTextStyle: style,
    semanticLabel: 'Review the task'),
  Expanded(child: Text('Review the task\\nKeep its continuation aligned.', style: style)),
])''',
      builder: (_) => const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DCheckbox.defaultValue(
            inline: true,
            inlineTextStyle: TextStyle(
              fontSize: DiscourseTypography.sm,
              height: 1.6,
            ),
            semanticLabel: 'Review the task',
          ),
          Expanded(
            child: Text(
              'Review the task\nKeep its continuation aligned.',
              style: TextStyle(fontSize: DiscourseTypography.sm, height: 1.6),
            ),
          ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Group',
      description: 'Choose which local devices appear on the desktop.',
      states: const ['Group', 'Independent choices'],
      code:
          "Column(children: [\n  DLabel(child: Text('Show these items on the desktop:')),\n  DCheckbox.defaultValue(title: Text('Hard disks')),\n  DCheckbox.defaultValue(title: Text('Connected servers')),\n])",
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DLabel(
            style: TextStyle(height: 20 / 14),
            child: Text('Show these items on the desktop:'),
          ),
          const SizedBox(height: 2),
          Text(
            'Select the items you want to show on the desktop.',
            style: TextStyle(
              fontSize: DiscourseTypography.sm,
              height: 1.5,
              color: DTokens.of(context).mutedForeground,
            ),
          ),
          const SizedBox(height: 16),
          for (final (index, name) in [
            'Hard disks',
            'External disks',
            'CDs, DVDs, and iPods',
            'Connected servers',
          ].indexed) ...[
            if (index > 0) const SizedBox(height: 12),
            DCheckbox.defaultValue(
              title: DLabel(
                style: const TextStyle(
                  height: 1.375,
                  fontWeight: FontWeight.w400,
                ),
                child: Text(name),
              ),
            ),
          ],
        ],
      ),
    ),
    StyleguideExample(
      title: 'Table selection',
      description:
          'Select people individually or toggle all. Partial selection makes the '
          'header mixed. Scroll horizontally to see every column in a narrow preview.',
      states: const ['Controlled', 'Table', 'Select all', 'Indeterminate'],
      code: '''final selectAll = DCheckbox(
  value: selected.isEmpty ? false : selected.length == people.length ? true : null,
  tristate: true,
  semanticLabel: 'Select all people',
  onChanged: (_) => setState(() {
    selected = selected.length == people.length ? {} : people.toSet();
  }),
);

DScrollViewport(
  controller: scrollController,
  axis: Axis.horizontal,
  child: SizedBox(
    width: 560,
    child: Table(children: [
      TableRow(children: [
        selectAll,
        const Text('Name'),
        const Text('Email'),
        const Text('Role'),
      ]),
      ...personRows,
    ]),
  ),
)''',
      builder: (_) => const _SelectionTable(),
    ),
    StyleguideExample(
      title: 'Validation and recovery',
      description:
          'Save without accepting to show an error. Accept and save again, then reset the native Form.',
      states: const ['Form', 'Invalid', 'Recovery', 'Save', 'Reset'],
      code: '''DCheckboxFormField(
  title: Text('Accept terms and conditions'),
  validator: (value) => value == true ? null : 'Please accept the terms.',
  autovalidateMode: AutovalidateMode.onUserInteraction,
  onSaved: (value) => accepted = value == true,
)
// formKey.currentState!.validate();
// formKey.currentState!.save();
// formKey.currentState!.reset();''',
      builder: (_) => const _CheckboxForm(),
    ),
    StyleguideExample(
      title: 'Long labels and RTL',
      description:
          'Labels and descriptions wrap naturally at 360px and 200% text. Change the preview palette without losing selection.',
      states: const ['RTL', '200%', 'Narrow', 'Live theme'],
      code: '''Directionality(textDirection: TextDirection.rtl,
  child: DCheckbox.defaultValue(
    title: Text('قبول الشروط والأحكام'),
    subtitle: Text('بالنقر على هذا المربع، فإنك توافق على الشروط.'),
  ),
)''',
      builder: (_) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DCheckbox.defaultValue(
            title: Text(
              'Receive occasional product updates, community announcements, and important information about the spaces I follow.',
            ),
            subtitle: Text(
              'You can change these preferences at any time. This choice is stored only in this example.',
            ),
          ),
          SizedBox(height: 24),
          Directionality(
            textDirection: TextDirection.rtl,
            child: DCheckbox.defaultValue(
              title: Text('قبول الشروط والأحكام'),
              subtitle: Text('بالنقر على هذا المربع، فإنك توافق على الشروط.'),
            ),
          ),
          SizedBox(height: 12),
          Directionality(
            textDirection: TextDirection.rtl,
            child: DCheckbox.defaultValue(title: Text('תנאים והגבלות')),
          ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Start-aligned marker',
      description:
          'Align an unlabelled marker with surrounding content while keeping its full click target.',
      code:
          'Align(alignment: AlignmentDirectional.centerStart, child: DCheckbox.defaultValue())',
      builder: (_) => const Align(
        alignment: AlignmentDirectional.centerStart,
        child: DCheckbox.defaultValue(),
      ),
    ),
    StyleguideExample(
      title: 'Inline',
      description:
          'An 8px gap separates the checkbox from text and stays outside its hit area.',
      code: 'DCheckbox.defaultValue(inline: true, semanticLabel: "To-do")',
      builder: (_) => const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DCheckbox.defaultValue(inline: true, semanticLabel: 'To-do'),
          Text('To-do'),
        ],
      ),
    ),
  ],
);

class _AllStates extends StatefulWidget {
  const _AllStates();
  @override
  State<_AllStates> createState() => _AllStatesState();
}

class _AllStatesState extends State<_AllStates> {
  static const _starts = <bool?>[false, true, null];
  final _values = List<bool?>.of(_starts);
  bool _checkedInvalid = true;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (index, start) in _starts.indexed)
        DCheckbox(
          value: _values[index],
          tristate: true,
          onChanged: (value) => setState(() => _values[index] = value),
          title: Text(
            start == null
                ? 'Mixed selection'
                : start
                ? 'Checked'
                : 'Unchecked',
          ),
        ),
      for (final value in _starts)
        DCheckbox(
          value: value,
          tristate: true,
          onChanged: null,
          title: Text('Disabled ${value ?? 'mixed'}'),
        ),
      DCheckbox(
        value: true,
        readOnly: true,
        onChanged: (_) {},
        title: const Text('Read only selection'),
      ),
      const DCheckbox.defaultValue(
        invalid: true,
        title: Text('Accept terms and conditions'),
      ),
      DCheckbox(
        value: _checkedInvalid,
        invalid: true,
        onChanged: (value) => setState(() => _checkedInvalid = value == true),
        title: const Text('Checked invalid'),
      ),
    ],
  );
}

class _SelectionTable extends StatefulWidget {
  const _SelectionTable();
  @override
  State<_SelectionTable> createState() => _SelectionTableState();
}

class _SelectionTableState extends State<_SelectionTable> {
  static const people = [
    'Sarah Chen',
    'Marcus Rodriguez',
    'Priya Patel',
    'David Kim',
  ];
  final _scrollController = ScrollController();
  Set<String> selected = {'Sarah Chen'};

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DScrollViewport(
        controller: _scrollController,
        axis: Axis.horizontal,
        child: SizedBox(
          width: 560,
          child: DefaultTextStyle.merge(
            style: const TextStyle(
              fontSize: DiscourseTypography.sm,
              height: 20 / 14,
            ),
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: FixedColumnWidth(32),
                1: FlexColumnWidth(2),
                2: FlexColumnWidth(3),
                3: FlexColumnWidth(),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: DTokens.of(context).border),
              ),
              children: [
                TableRow(
                  children: [
                    DCheckbox(
                      value: selected.isEmpty
                          ? false
                          : selected.length == people.length
                          ? true
                          : null,
                      tristate: true,
                      semanticLabel: 'Select all people',
                      onChanged: (_) => setState(
                        () => selected = selected.length == people.length
                            ? {}
                            : people.toSet(),
                      ),
                    ),
                    const SizedBox(
                      height: 40,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text('Name'),
                      ),
                    ),
                    const Text('Email'),
                    const Text('Role'),
                  ],
                ),
                for (final (index, person) in people.indexed)
                  TableRow(
                    decoration: BoxDecoration(
                      color: selected.contains(person)
                          ? DTokens.of(context).muted.withValues(
                              alpha: DTokens.of(context).muted.a * .5,
                            )
                          : null,
                    ),
                    children: [
                      DCheckbox(
                        value: selected.contains(person),
                        semanticLabel: 'Select $person',
                        onChanged: (value) => setState(() {
                          value == true
                              ? selected.add(person)
                              : selected.remove(person);
                        }),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8.5),
                        child: Text(
                          person,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      Text(
                        '${person.toLowerCase().replaceAll(' ', '.')}@example.com',
                      ),
                      Text(const ['Admin', 'User', 'User', 'Editor'][index]),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
      Text('${selected.length} selected'),
    ],
  );
}

class _CheckboxForm extends StatefulWidget {
  const _CheckboxForm();
  @override
  State<_CheckboxForm> createState() => _CheckboxFormState();
}

class _CheckboxFormState extends State<_CheckboxForm> {
  final form = GlobalKey<FormState>();
  String result = '';
  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DCheckboxFormField(
          title: const Text('Accept terms and conditions'),
          validator: (value) =>
              value == true ? null : 'Please accept the terms.',
          autovalidateMode: AutovalidateMode.onUserInteraction,
          onSaved: (value) => result = 'Saved: $value',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            DButton(
              label: const Text('Save'),
              onPressed: () {
                if (form.currentState!.validate()) {
                  form.currentState!.save();
                  setState(() {});
                }
              },
            ),
            DButton(
              label: const Text('Reset'),
              onPressed: () {
                form.currentState!.reset();
                setState(() => result = '');
              },
            ),
          ],
        ),
        if (result.isNotEmpty) Text(result),
      ],
    ),
  );
}

class _NotificationCard extends StatefulWidget {
  const _NotificationCard();
  @override
  State<_NotificationCard> createState() => _NotificationCardState();
}

class _NotificationCardState extends State<_NotificationCard> {
  bool checked = false;
  bool hovered = false;
  @override
  Widget build(BuildContext context) {
    final tokens = DTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(tokens.radius),
          border: Border.all(
            color: checked
                ? tokens.primary.withValues(
                    alpha: tokens.primary.a * (dark ? .2 : .3),
                  )
                : tokens.border,
          ),
          color: hovered
              ? tokens.muted.withValues(alpha: tokens.muted.a * .5)
              : checked
              ? tokens.primary.withValues(
                  alpha: tokens.primary.a * (dark ? .1 : .05),
                )
              : null,
        ),
        child: DCheckbox(
          value: checked,
          onChanged: (value) => setState(() => checked = value == true),
          contentPadding: const EdgeInsets.all(10),
          title: const DLabel(
            style: TextStyle(height: 20 / 14),
            child: Text('Enable notifications'),
          ),
          subtitle: const Text(
            'You can enable or disable notifications at any time.',
          ),
        ),
      ),
    );
  }
}
