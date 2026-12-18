import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../../foundation/icons/d_native_icons.dart';
import '../styleguide_example.dart';

final commandExamples = ComponentExamples(
  status: ComponentStatus.implemented,
  description: 'Searchable command menus for navigation and quick actions.',
  notes:
      'This is the frozen base-nova/cmdk composition mapped to native Flutter '
      'editing, focus and semantics. DCommand owns query, filtering, highlight '
      'and keyboard navigation; DCommandDialog uses the Native adaptive menu sheet '
      'on touch platforms and a centered DDialog on desktop. '
      'DCommandInput uses the quiet search pill with a leading magnifier and '
      'an inline clear action. '
      'DCommandInputDensity.menuFilter wraps DFilterToken pills beside a compact '
      '13px query. DFilterToken keeps edit and remove as independent keyboard '
      'actions inside one 12px accent-tinted pill. Reference text scaling '
      'retains platform accessibility and app zoom without reading-text uplift. '
      'Use a transparent backgroundColor inside a containing sheet or menu; the results '
      'scrollbar shares that color. '
      'DCommandGroup.showGuide indents kinds beneath a heading along a faint directional rule, in both short and lazy lists. '
      'Search uses case-insensitive ranked matching across value and keywords, '
      'or accepts a filtering opt-out (shouldFilter) for server-owned results. '
      'Arrow, Home/End, modified-arrow and Ctrl-N/P/J/K navigation keeps the '
      'text editor focused; IME composition suppresses command bindings, Return '
      'activates after commit, and highlights scroll into view. Separators hide '
      'while filtering, and DCommandLoading announces a loading status. Borrowed '
      'command and text controllers and focus nodes are never disposed. Because '
      'Flutter cannot inspect arbitrary child text, non-string '
      'values should provide searchValue. '
      'The existing anchored shell action menu now uses these public rows while '
      'retaining its distinct overlay placement and route-result adapter.',
  examples: [
    StyleguideExample(
      title: 'Composition',
      description:
          'Embedded outlined command with icons, disabled state, groups, empty result and shortcuts.',
      code: _compositionCode,
      states: const [
        'Default',
        'Hover',
        'Focused',
        'Selected',
        'Disabled',
        'Empty',
      ],
      builder: (_) => const SizedBox(width: 384, child: _EmbeddedCommand()),
    ),
    StyleguideExample(
      title: 'Basic dialog',
      description:
          'Opens an adaptive menu sheet on mobile and a centered dialog on desktop, focuses its native editor and restores trigger focus when closed.',
      code: _dialogCode,
      states: const ['Dialog', 'Focus trap', 'Escape', 'Restoration'],
      builder: (_) => const _DialogCommand(),
    ),
    StyleguideExample(
      title: 'Keywords and loading',
      description:
          'Aliases participate in ranking; a loading row shows while externally supplied asynchronous results arrive.',
      code: _customCode,
      states: const [
        'Keywords',
        'Loading',
        'Progress semantics',
        'Dynamic results',
      ],
      builder: (_) => const SizedBox(width: 384, child: _CustomCommand()),
    ),
    StyleguideExample(
      title: 'Scrollable',
      description:
          'A 288px result viewport keeps the highlighted item visible across many grouped actions.',
      code: _scrollableCode,
      states: const ['Scrollable', 'Keyboard', 'Reduced motion'],
      builder: (_) => const SizedBox(width: 384, child: _ScrollableCommand()),
    ),
    StyleguideExample(
      title: 'Filter tokens',
      description:
          'Compact query with independently editable and removable filters.',
      code:
          "DCommandInput<String>(density: DCommandInputDensity.menuFilter, tokens: [DFilterToken(label: 'Category', value: 'baking', editLabel: 'Change category', removeLabel: 'Remove category', onEdited: edit, onRemoved: remove)])",
      states: const [
        'Editable',
        'Removable',
        'Wrapping',
        'RTL',
        'Text scaling',
      ],
      builder: (_) => const SizedBox(width: 384, child: _FilterTokenCommand()),
    ),
    StyleguideExample(
      title: 'RTL',
      description:
          'Arabic query, logical icon and shortcut placement, filtering and selection.',
      code: _rtlCode,
      states: const ['RTL', 'Text scaling', 'Narrow'],
      builder: (_) => const Directionality(
        textDirection: TextDirection.rtl,
        child: SizedBox(width: 384, child: _ArabicCommand()),
      ),
    ),
  ],
);

class _EmbeddedCommand extends StatefulWidget {
  const _EmbeddedCommand();
  @override
  State<_EmbeddedCommand> createState() => _EmbeddedCommandState();
}

class _EmbeddedCommandState extends State<_EmbeddedCommand> {
  String _message = 'Choose a command';
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DCommand<String>(
        outlined: true,
        backgroundColor: DTokens.of(context).background,
        loop: true,
        onSelected: (value) => setState(() => _message = 'Selected $value'),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DCommandInput<String>(placeholder: 'Type a command or search...'),
            DCommandList<String>(
              children: [
                DCommandEmpty(child: Text('No results found.')),
                DCommandGroup<String>(
                  heading: Text('Suggestions'),
                  items: [
                    DCommandItem(
                      value: 'Calendar',
                      leading: DIcon(DIcons.calendarDays),
                      child: Text('Calendar'),
                    ),
                    DCommandItem(
                      value: 'Search Emoji',
                      keywords: ['smile', 'emoji'],
                      leading: DIcon(DIcons.faceSmile),
                      child: Text('Search Emoji'),
                    ),
                    DCommandItem(
                      value: 'Calculator',
                      enabled: false,
                      leading: DIcon(DNativeIcons.calculator),
                      child: Text('Calculator'),
                    ),
                  ],
                ),
                DCommandSeparator<String>(),
                DCommandGroup<String>(
                  heading: Text('Settings'),
                  items: [
                    DCommandItem(
                      value: 'Profile',
                      leading: DIcon(DIcons.user),
                      trailing: DCommandShortcut(Text('⌘P')),
                      child: Text('Profile'),
                    ),
                    DCommandItem(
                      value: 'Billing',
                      leading: DIcon(DNativeIcons.creditCard),
                      trailing: DCommandShortcut(Text('⌘B')),
                      child: Text('Billing'),
                    ),
                    DCommandItem(
                      value: 'Settings',
                      leading: DIcon(DIcons.gear),
                      trailing: DCommandShortcut(Text('⌘S')),
                      child: Text('Settings'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: DSpacing.sm),
      Text(_message, textAlign: TextAlign.center),
    ],
  );
}

class _DialogCommand extends StatefulWidget {
  const _DialogCommand();
  @override
  State<_DialogCommand> createState() => _DialogCommandState();
}

class _DialogCommandState extends State<_DialogCommand> {
  final _dialog = DDialogController<String>();
  String _result = 'Nothing selected';
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DCommandDialog<String>(
        controller: _dialog,
        trigger: DDialogTrigger(
          builder: (context, open) => DButton(
            variant: DButtonVariant.outline,
            onPressed: open,
            label: const Text('Open Menu'),
          ),
        ),
        onOpenChanged: (details) {
          if (!details.open && details.result != null) {
            setState(() => _result = 'Ran ${details.result}');
          }
        },
        command: DCommand<String>(
          onSelected: _dialog.close,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DCommandInput<String>(),
              DCommandList<String>(
                children: [
                  DCommandEmpty(child: Text('No results found.')),
                  DCommandGroup<String>(
                    heading: Text('Suggestions'),
                    items: [
                      DCommandItem(value: 'Calendar', child: Text('Calendar')),
                      DCommandItem(
                        value: 'Search Emoji',
                        child: Text('Search Emoji'),
                      ),
                      DCommandItem(
                        value: 'Calculator',
                        child: Text('Calculator'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: DSpacing.sm),
      Text(_result),
    ],
  );
  @override
  void dispose() {
    _dialog.dispose();
    super.dispose();
  }
}

class _CustomCommand extends StatefulWidget {
  const _CustomCommand();
  @override
  State<_CustomCommand> createState() => _CustomCommandState();
}

class _CustomCommandState extends State<_CustomCommand> {
  bool _loading = false;
  List<String> _results = const ['General', 'Appearance', 'Notifications'];

  Future<void> _refresh() async {
    setState(() => _loading = true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (mounted) {
      setState(() {
        _loading = false;
        _results = const ['Privacy', 'Security', 'Devices'];
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DCommand<String>(
        outlined: true,
        loading: _loading,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DCommandInput<String>(placeholder: 'Search settings...'),
            DCommandList<String>(
              children: [
                const DCommandLoading(child: Text('Fetching settings…')),
                const DCommandEmpty(child: Text('No matching settings.')),
                DCommandGroup<String>(
                  heading: const Text('Settings'),
                  items: [
                    for (final result in _results)
                      DCommandItem(
                        value: result,
                        keywords: result == 'Appearance'
                            ? const ['theme', 'dark mode']
                            : const [],
                        child: Text(result),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: DSpacing.sm),
      DButton(
        variant: DButtonVariant.outline,
        onPressed: _loading ? null : _refresh,
        label: const Text('Load remote results'),
      ),
    ],
  );
}

class _ScrollableCommand extends StatelessWidget {
  const _ScrollableCommand();
  @override
  Widget build(BuildContext context) => DCommand<String>(
    outlined: true,
    loop: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const DCommandInput<String>(),
        DCommandList<String>(
          children: [
            const DCommandEmpty(child: Text('No results found.')),
            for (final section in [
              'Navigation',
              'Actions',
              'View',
              'Account',
            ]) ...[
              DCommandGroup<String>(
                heading: Text(section),
                items: [
                  for (var index = 1; index <= 6; index++)
                    DCommandItem(
                      value: '$section $index',
                      leading: const DIcon(DIcons.circle),
                      trailing: DCommandShortcut(Text('⌘$index')),
                      child: Text('$section action $index'),
                    ),
                ],
              ),
              const DCommandSeparator<String>(),
            ],
          ],
        ),
      ],
    ),
  );
}

class _ArabicCommand extends StatelessWidget {
  const _ArabicCommand();
  @override
  Widget build(BuildContext context) => const DCommand<String>(
    outlined: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DCommandInput<String>(placeholder: 'اكتب أمرًا أو ابحث...'),
        DCommandList<String>(
          children: [
            DCommandEmpty(child: Text('لم يتم العثور على نتائج.')),
            DCommandGroup<String>(
              heading: Text('اقتراحات'),
              items: [
                DCommandItem(
                  value: 'التقويم',
                  leading: DIcon(DIcons.calendarDays),
                  child: Text('التقويم'),
                ),
                DCommandItem(
                  value: 'البحث عن الرموز التعبيرية',
                  leading: DIcon(DIcons.faceSmile),
                  child: Text('البحث عن الرموز التعبيرية'),
                ),
              ],
            ),
            DCommandSeparator<String>(),
            DCommandGroup<String>(
              heading: Text('الإعدادات'),
              items: [
                DCommandItem(
                  value: 'الملف الشخصي',
                  trailing: DCommandShortcut(Text('⌘P')),
                  child: Text('الملف الشخصي'),
                ),
                DCommandItem(value: 'الفوترة', child: Text('الفوترة')),
              ],
            ),
          ],
        ),
      ],
    ),
  );
}

const _compositionCode = '''DCommand<String>(
  outlined: true,
  backgroundColor: DTokens.of(context).background,
  loop: true,
  onSelected: run,
  child: Column(children: [
    DCommandInput<String>(placeholder: 'Type a command or search...'),
    DCommandList<String>(children: [
      DCommandEmpty(child: Text('No results found.')),
      DCommandGroup<String>(heading: Text('Suggestions'), items: [
        DCommandItem(value: 'Calendar', child: Text('Calendar')),
      ]),
      DCommandSeparator<String>(),
    ]),
  ]),
)''';

const _dialogCode = '''DCommandDialog<String>(
  controller: dialog,
  trigger: DDialogTrigger(builder: (_, open) =>
    DButton(onPressed: open, label: Text('Open Menu'))),
  command: DCommand<String>(
    onSelected: dialog.close,
    child: Column(children: [DCommandInput<String>(), results]),
  ),
)''';

const _customCode =
    "DCommand<String>(\n  loading: loading,\n  child: DCommandList<String>(children: [\n    DCommandLoading(child: Text('Fetching…')),\n    DCommandGroup<String>(items: remoteItems),\n  ]),\n)";

const _scrollableCode =
    "DCommandList<String>(\n  maxHeight: 288,\n  children: groupedActions,\n)";

const _rtlCode = '''Directionality(
  textDirection: TextDirection.rtl,
  child: DCommand<String>(child: Column(children: [
    DCommandInput<String>(placeholder: 'اكتب أمرًا أو ابحث...'),
    arabicResults,
  ])),
)''';

class _FilterTokenCommand extends StatefulWidget {
  const _FilterTokenCommand();
  @override
  State<_FilterTokenCommand> createState() => _FilterTokenCommandState();
}

class _FilterTokenCommandState extends State<_FilterTokenCommand> {
  String? _category = 'baking';
  @override
  Widget build(BuildContext context) => DCommand<String>(
    onSelected: (value) => setState(() => _category = value),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DCommandInput<String>(
          density: DCommandInputDensity.menuFilter,
          tokens: [
            if (_category case final category?)
              DFilterToken(
                label: 'Category',
                value: category,
                editLabel: 'Change category',
                removeLabel: 'Remove category',
                onEdited: () => setState(() => _category = null),
                onRemoved: () => setState(() => _category = null),
              ),
          ],
        ),
        const DCommandList<String>(
          children: [
            DCommandItem(value: 'baking', child: Text('baking')),
            DCommandItem(value: 'bread', child: Text('bread')),
          ],
        ),
      ],
    ),
  );
}
