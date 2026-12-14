import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../../foundation/icons/d_native_icons.dart';
import '../styleguide_example.dart';
import 'toggle_reference_icons.dart';

final toggleExamples = ComponentExamples(
  description: 'A two-state button that can be either on or off.',
  status: ComponentStatus.implemented,
  notes:
      'Audited against the current base-nova Toggle source, examples and Base UI API. '
      'DToggle accepts controlled pressed/onPressedChanged state, or owns state that starts unpressed, or at the last pressed value when the parent stops supplying one. '
      'Controlled state remains interactive when its optional callback is omitted. Borrowed focus nodes are never disposed. '
      'Read-only toggles keep focus and secondary long-press inspection while preventing value changes. '
      'Long press never toggles the value and is suppressed when disabled. '
      'Space, Enter, pointer and native semantics toggle the value; disabled controls do not enter traversal or activate. '
      'Visual surfaces are 24/28/32px with hit areas matching their surfaces, 12/14/16px icons, exact icon-side padding, '
      'and an inline window control with a 32px surface and 18px icon. Inline hover and press change only color; selection uses the accent color. '
      'Split-view controls use a neutral 20×15 layout glyph in a 36px circle, with a flat translucent hover fill. Animated previews respect reduced motion. '
      'Lucide example artwork, live palette/font/radius, RTL composition and reduced motion.',
  examples: [
    StyleguideExample(
      title: 'Disclosure',
      description:
          'A compact circular foreground outline for expanding and collapsing a branch.',
      states: const ['Collapsed', 'Expanded', 'Focus', 'Disabled'],
      code: '''DToggle.iconOnly(
  density: DToggleDensity.disclosure,
  semanticLabel: 'Expand replies',
  icon: const DIcon(DIcons.minus),
  selectedIcon: const DIcon(DIcons.plus),
)''',
      builder: (_) => const Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          DToggle.iconOnly(
            density: DToggleDensity.disclosure,
            semanticLabel: 'Collapse replies',
            icon: DIcon(DIcons.minus),
            selectedIcon: DIcon(DIcons.plus),
          ),
          DToggle.iconOnly(
            density: DToggleDensity.disclosure,
            pressed: true,
            semanticLabel: 'Expand replies',
            icon: DIcon(DIcons.minus),
            selectedIcon: DIcon(DIcons.plus),
          ),
          DToggle.iconOnly(
            density: DToggleDensity.disclosure,
            enabled: false,
            semanticLabel: 'Replies unavailable',
            icon: DIcon(DIcons.minus),
          ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Post reactions',
      description:
          'Flat 30px pills with accent selection and a circular add action.',
      code:
          "DToggle(density: DToggleDensity.postReaction, icon: DIcon(DIcons.heart), child: Text('3'))",
      builder: (_) => Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const DToggle(
            density: DToggleDensity.postReaction,
            icon: DIcon(DIcons.heart),
            child: Text('3'),
          ),
          const DToggle(
            density: DToggleDensity.postReaction,
            pressed: true,
            icon: DIcon(DNativeIcons.thumbsUp),
            child: Text('1'),
          ),
          DButton(
            density: DButtonDensity.postReaction,
            label: const Text('+3'),
            onPressed: () {},
          ),
          DButton.iconOnly(
            density: DButtonDensity.postReaction,
            tooltip: 'Add reaction',
            icon: const DIcon(DIcons.faceSmile),
            onPressed: () {},
          ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Reaction',
      description:
          'Compact emoji and count with a matching hit area on mobile.',
      code:
          "DToggle(density: DToggleDensity.standard, variant: DToggleVariant.outline, icon: DIcon(DIcons.heart), child: Text('1'))",
      builder: (_) => const DToggle(
        density: DToggleDensity.standard,
        variant: DToggleVariant.outline,
        semanticLabel: '1 heart reaction',
        icon: DIcon(DIcons.heart),
        child: Text('1'),
      ),
    ),
    StyleguideExample(
      title: 'Chat reaction',
      description:
          'A flat 24px outlined pill with 12px emoji and regular-weight count, matching chat channels and threads.',
      code:
          "DToggle(density: DToggleDensity.chatReaction, variant: DToggleVariant.outline, icon: DIcon(DIcons.heart), child: Text('1'))",
      builder: (_) => const DToggle(
        density: DToggleDensity.chatReaction,
        variant: DToggleVariant.outline,
        semanticLabel: '1 heart reaction',
        icon: DIcon(DIcons.heart),
        child: Text('1'),
      ),
    ),
    StyleguideExample(
      title: 'Window control',
      description:
          'An 18px icon in a 32px control. Hover and press change only the icon color; selection uses the accent, and keyboard focus retains its ring.',
      states: const ['Inline', 'Hover', 'Pressed', 'Focus', 'Icon only'],
      code: '''DToggle.iconOnly(
  density: DToggleDensity.chrome,
  variant: DToggleVariant.inline,
  semanticLabel: 'Split view',
  icon: const DIcon(DNativeIcons.openTopicPane),
  selectedIcon: const DIcon(DNativeIcons.closeTopicPane),
)''',
      builder: (_) => const DToggle.iconOnly(
        density: DToggleDensity.chrome,
        variant: DToggleVariant.inline,
        semanticLabel: 'Split view',
        icon: DIcon(DNativeIcons.openTopicPane),
        selectedIcon: DIcon(DNativeIcons.closeTopicPane),
      ),
    ),
    StyleguideExample(
      title: 'Panel layout preview',
      description:
          'A neutral 20×15 window frame in a 36px circular control. Hover adds a flat palette tint. The panel preview animates on hover and keyboard focus.',
      code:
          "DToggle.iconOnly(density: DToggleDensity.splitView, icon: DLayoutGlyph(mainVisible: true, secondaryVisible: true, changingPanel: 0), interactiveIcon: DLayoutGlyph(mainVisible: false, secondaryVisible: true, changingPanel: 0), semanticLabel: 'Hide split view')",
      builder: (_) => const DToggle.iconOnly(
        density: DToggleDensity.splitView,
        semanticLabel: 'Hide split view',
        pressed: true,
        icon: DLayoutGlyph(
          mainVisible: true,
          secondaryVisible: true,
          changingPanel: 0,
        ),
        interactiveIcon: DLayoutGlyph(
          mainVisible: false,
          secondaryVisible: true,
          changingPanel: 0,
        ),
      ),
    ),
    StyleguideExample(
      title: 'Default',
      description:
          'The frozen lead example: a small outline bookmark toggle with a filled pressed icon.',
      states: const ['Outline', 'Small', 'Pressed', 'Icon and text'],
      code: '''DToggle(
  pressed: bookmarked,
  onPressedChanged: (value) => setState(() => bookmarked = value),
  variant: DToggleVariant.outline,
  size: DToggleSize.small,
  semanticLabel: 'Toggle bookmark',
  icon: const ToggleReferenceIcon(ToggleReferenceIcon.bookmark),
  selectedIcon: const ToggleReferenceIcon(ToggleReferenceIcon.bookmark, filled: true),
  child: const Text('Bookmark'),
)''',
      builder: (_) => const _BookmarkDemo(),
    ),
    StyleguideExample(
      title: 'Outline',
      description:
          'Two independent outline formatting preferences; each keeps its own state.',
      states: const ['Outline', 'Icon and text', 'Independent values'],
      code:
          "DToggle(pressed: italic, onPressedChanged: setItalic, variant: DToggleVariant.outline, icon: const ToggleReferenceIcon(ToggleReferenceIcon.italic), child: const Text('Italic'))",
      builder: (_) => const _OutlineDemo(),
    ),
    StyleguideExample(
      title: 'With Text',
      description:
          'Default treatment with the documented italic icon and label.',
      states: const ['Default', 'Icon and text', 'Hover', 'Focus'],
      code:
          "DToggle(pressed: italic, onPressedChanged: setItalic, semanticLabel: 'Toggle italic', icon: const ToggleReferenceIcon(ToggleReferenceIcon.italic), child: const Text('Italic'))",
      builder: (_) => const _TextDemo(),
    ),
    StyleguideExample(
      title: 'Size',
      description:
          'Small, default and large preserve the measured base-nova bounds.',
      states: const ['Small 24px', 'Default 30px', 'Large 40px'],
      code:
          "DToggle(size: DToggleSize.small, variant: DToggleVariant.outline, child: const Text('Small'))",
      builder: (_) => const _SizeDemo(),
    ),
    StyleguideExample(
      title: 'Disabled',
      description:
          'Both variants retain pressed semantics while blocking every activation path.',
      states: const ['Disabled', 'Default', 'Outline', 'Pressed'],
      code:
          "DToggle(enabled: false, child: const Text('Disabled'))\nDToggle(pressed: true, enabled: false, variant: DToggleVariant.outline, child: const Text('Disabled'))",
      builder: (_) => const Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          DToggle(enabled: false, child: Text('Disabled')),
          DToggle(
            pressed: true,
            enabled: false,
            variant: DToggleVariant.outline,
            child: Text('Disabled'),
          ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Secondary long press',
      description:
          'Tap to toggle; hold to inspect. The read-only example supports inspection without changing its value.',
      states: const ['Long press', 'Read-only', 'Semantics'],
      code:
          "DToggle(readOnly: true, pressed: true, onLongPress: inspect, semanticLongPressHint: 'show details', child: const Text('Reaction'))",
      builder: (_) => const _LongPressDemo(),
    ),
    StyleguideExample(
      title: 'RTL',
      description:
          'The Arabic bookmark composition uses logical icon placement and spacing.',
      states: const ['RTL', 'Arabic', 'Outline', 'Small'],
      code:
          "Directionality(textDirection: TextDirection.rtl, child: DToggle(variant: DToggleVariant.outline, size: DToggleSize.small, icon: const ToggleReferenceIcon(ToggleReferenceIcon.bookmark), child: const Text('إشارة مرجعية')))",
      builder: (_) => const Directionality(
        textDirection: TextDirection.rtl,
        child: _BookmarkDemo(arabic: true),
      ),
    ),
    StyleguideExample(
      title: 'Ownership and states',
      description:
          'Compare controlled and uncontrolled state, an icon-only button and invalid semantics.',
      states: const [
        'Controlled',
        'Uncontrolled',
        'Icon-only',
        'Invalid',
        'External update',
      ],
      code:
          "DToggle(pressed: controlled, onPressedChanged: setControlled, child: const Text('Controlled'));\nDToggle(onPressedChanged: observe, child: const Text('Uncontrolled'));\nDToggle.iconOnly(semanticLabel: 'Toggle bold', icon: const ToggleReferenceIcon(ToggleReferenceIcon.bold));",
      builder: (_) => const _OwnershipDemo(),
    ),
  ],
);

class _BookmarkDemo extends StatefulWidget {
  const _BookmarkDemo({this.arabic = false});
  final bool arabic;

  @override
  State<_BookmarkDemo> createState() => _BookmarkDemoState();
}

class _BookmarkDemoState extends State<_BookmarkDemo> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => DToggle(
    pressed: _pressed,
    onPressedChanged: (value) => setState(() => _pressed = value),
    variant: DToggleVariant.outline,
    size: DToggleSize.small,
    semanticLabel: 'Toggle bookmark',
    icon: const ToggleReferenceIcon(ToggleReferenceIcon.bookmark),
    selectedIcon: const ToggleReferenceIcon(
      ToggleReferenceIcon.bookmark,
      filled: true,
    ),
    child: Text(widget.arabic ? 'إشارة مرجعية' : 'Bookmark'),
  );
}

class _OutlineDemo extends StatefulWidget {
  const _OutlineDemo();

  @override
  State<_OutlineDemo> createState() => _OutlineDemoState();
}

class _OutlineDemoState extends State<_OutlineDemo> {
  bool _italic = false;
  bool _bold = false;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      DToggle(
        pressed: _italic,
        onPressedChanged: (value) => setState(() => _italic = value),
        variant: DToggleVariant.outline,
        semanticLabel: 'Toggle italic',
        icon: const ToggleReferenceIcon(ToggleReferenceIcon.italic),
        child: const Text('Italic'),
      ),
      DToggle(
        pressed: _bold,
        onPressedChanged: (value) => setState(() => _bold = value),
        variant: DToggleVariant.outline,
        semanticLabel: 'Toggle bold',
        icon: const ToggleReferenceIcon(ToggleReferenceIcon.bold),
        child: const Text('Bold'),
      ),
    ],
  );
}

class _TextDemo extends StatefulWidget {
  const _TextDemo();

  @override
  State<_TextDemo> createState() => _TextDemoState();
}

class _TextDemoState extends State<_TextDemo> {
  bool _italic = false;

  @override
  Widget build(BuildContext context) => DToggle(
    pressed: _italic,
    onPressedChanged: (value) => setState(() => _italic = value),
    semanticLabel: 'Toggle italic',
    icon: const ToggleReferenceIcon(ToggleReferenceIcon.italic),
    child: const Text('Italic'),
  );
}

class _SizeDemo extends StatelessWidget {
  const _SizeDemo();

  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      DToggle(
        size: DToggleSize.small,
        variant: DToggleVariant.outline,
        child: Text('Small'),
      ),
      DToggle(variant: DToggleVariant.outline, child: Text('Default')),
      DToggle(
        size: DToggleSize.large,
        variant: DToggleVariant.outline,
        child: Text('Large'),
      ),
    ],
  );
}

class _OwnershipDemo extends StatefulWidget {
  const _OwnershipDemo();

  @override
  State<_OwnershipDemo> createState() => _OwnershipDemoState();
}

class _OwnershipDemoState extends State<_OwnershipDemo> {
  bool _controlled = false;
  String _observed = 'Uncontrolled changes: 0';
  int _changes = 0;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DToggle(
            pressed: _controlled,
            onPressedChanged: (value) => setState(() => _controlled = value),
            child: const Text('Controlled'),
          ),
          DToggle(
            onPressedChanged: (_) => setState(() {
              _changes++;
              _observed = 'Uncontrolled changes: $_changes';
            }),
            variant: DToggleVariant.outline,
            child: const Text('Uncontrolled'),
          ),
          const DToggle.iconOnly(
            semanticLabel: 'Toggle bold',
            icon: ToggleReferenceIcon(ToggleReferenceIcon.bold),
            variant: DToggleVariant.outline,
          ),
          const DToggle(invalid: true, child: Text('Invalid')),
          DButton(
            size: DButtonSize.small,
            variant: DButtonVariant.secondary,
            onPressed: () => setState(() => _controlled = !_controlled),
            label: const Text('Change externally'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(_observed),
    ],
  );
}

class _LongPressDemo extends StatefulWidget {
  const _LongPressDemo();
  @override
  State<_LongPressDemo> createState() => _LongPressDemoState();
}

class _LongPressDemoState extends State<_LongPressDemo> {
  String _details = 'Hold either toggle to inspect.';
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          DToggle(
            onLongPress: () =>
                setState(() => _details = 'Editable reaction inspected.'),
            semanticLongPressHint: 'show details',
            child: const Text('Editable'),
          ),
          DToggle(
            readOnly: true,
            pressed: true,
            onLongPress: () =>
                setState(() => _details = 'Read-only reaction inspected.'),
            semanticLongPressHint: 'show details',
            child: const Text('Read-only'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(_details),
    ],
  );
}
