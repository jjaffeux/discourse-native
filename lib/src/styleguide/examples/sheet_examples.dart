import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../styleguide_example.dart';

final sheetExamples = ComponentExamples(
  status: ComponentStatus.implemented,
  description:
      'A Dialog-backed panel that complements the current screen from an edge.',
  notes:
      'Sheet preserves Dialog controller, typed-result, focus, nesting and '
      'dismissal ownership while matching base-nova edge geometry and motion. '
      'Physical sides remain physical in RTL; start and end are also available '
      'for native direction-aware layouts. Mobile bottom sheets slide up '
      'over a stationary page. When one opens over another, the sheet below '
      'shrinks and darkens. Pulling down the top sheet reverses both effects. '
      'Mobile bottom sheets dismiss with a downward touch swipe from their '
      'header or continued pulling down beyond the top of their content. '
      'Mobile bottom sheets also accept downward swipes on the empty backdrop '
      'above them. '
      'Upward movement at the bottom keeps the sheet open; '
      'dismissOnSwipe can disable downward dismissal gestures. '
      'Release before 30% of the distance to the screen bottom to restore the '
      'open position, including after a fast flick. '
      'The exit preserves release velocity, accelerating slower swipes until '
      'the sheet clears the screen. The backdrop fades with swipe progress '
      'to reveal the screen underneath and restores if the swipe is cancelled. '
      'Phone topic viewports use readerStart inside DSheetDragScope: the top bar reports its extent, '
      'and the reader lowers the rounded edge as it scrolls. Retained DSheetViewport surfaces enable swipes with onDismiss; the host '
      'removes the sheet after its exit or leaves it mounted to restore it. '
      'onSwipeDismissRequested instead restores the sheet as soon as the swipe '
      'reaches the dismissal threshold, then lets the host show close actions. '
      'DSheetDragRegion lets a pinned header drag independently of scrolling. '
      'DSheetDragScope connects a stationary header to the active page sheet. '
      'Retained page sheets use DSheetVariant.page to fill their host with '
      '31px top corners, 22px bottom corners and a 36 by 5px overlaid handle. '
      'Reading pages slide up from below the viewport while their previous '
      'page shrinks and darkens inside matching rounded corners. '
      'Pulling down restores its size and brightness. '
      'The underlay is hidden at rest and excluded from input, focus and '
      'semantics while revealed. Reduced motion skips entrance and depth. '
      'History returns and completed edge swipes do not replay the entrance. '
      'Reading-page content requires a fresh downward gesture at the top; '
      'a gesture that scrolls to the top cannot also dismiss the page. '
      'A pull beyond 120 logical pixels dismisses the page, regardless of '
      'release speed. Header and handle drags remain directly available '
      'while the reader is scrolled. '
      'Adaptive menu sheets open at 55% for tall content and can be pulled '
      'to their full height. That upward gesture only expands the sheet; a '
      'subsequent gesture scrolls its content. Their 6px side margins, bottom '
      'clearance, and rounded foot follow the upward pull and settle together. '
      'They also animate to 6px side margins '
      'and float above the home indicator at the end of their content, for short '
      'content. With the system keyboard visible, the surface continues behind it '
      'while its scroll viewport and actions stop above it. '
      'The scroll viewport extends through the bottom safe area. '
      'Set sizeToContent: false to keep a 55% opening viewport through '
      'asynchronous loading and result changes, and contentLoading: true '
      'while waiting so placeholders do not trigger short-content margins. '
      'Set initiallyExpanded: true to open at the content height, capped by '
      'the available viewport, without a lower detent for that opening. '
      'A card can set restAt to the GlobalKey on its content: the lower detent '
      'ends six points above the bottom safe area. Following content '
      'shows below it to the screen edge. '
      'Card expansion hands excess movement to the content in the same gesture. '
      'Other snap-point compositions use Drawer.',
  examples: [
    StyleguideExample(
      title: 'Resting card with activity',
      description:
          'The sheet initially ends at the card. Swipe or scroll upward to reveal more.',
      code:
          'DSheetContent(variant: DSheetVariant.adaptiveMenu, restAt: cardKey, scrollWholeSheet: true, children: [card], slivers: [activity])',
      builder: (_) => const _RestingCardSheet(),
    ),
    StyleguideExample(
      title: 'Corner actions',
      description:
          'The handle stays at the top edge. Header actions share the built-in '
          'close button style and keep their corner positions as titles wrap.',
      code:
          'DSheetHeader(leading: DModalHeaderAction(icon: backIcon, '
          'tooltip: backLabel, onPressed: goBack), trailing: '
          'DModalHeaderAction.close(onPressed: close), children: [title])',
      builder: (_) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (context, open) => _trigger('Open sheet actions', open),
        ),
        content: DSheetContent(
          side: DSheetSide.bottom,
          variant: DSheetVariant.menu,
          showCloseButton: false,
          children: [
            DSheetClose<void>(
              builder: (context, close) => DSheetHeader(
                leading: DModalHeaderAction(
                  icon: const DIcon(DIcons.arrowLeft),
                  tooltip: 'Back',
                  onPressed: close,
                ),
                trailing: DModalHeaderAction.close(onPressed: close),
                children: const [DSheetTitle(child: Text('Sheet actions'))],
              ),
            ),
            const DSheetBody(
              child: Padding(
                padding: EdgeInsets.only(bottom: DSpacing.lg),
                child: Text('The same header is used by forms and pickers.'),
              ),
            ),
          ],
        ),
      ),
    ),
    StyleguideExample(
      title: 'Retained reading page',
      description:
          'A reading page slides up as the previous page recedes. Pull down '
          'from the handle or the top of the reader to restore the previous page.',
      code:
          'DSheetViewport(onDismiss: closePage, underlay: previousPage, '
          'content: DSheetContent(side: DSheetSide.bottom, '
          'variant: DSheetVariant.page, '
          'showCloseButton: false, '
          'children: [Expanded(child: reader)]))',
      builder: (_) => const _PageSheetExample(),
      states: const [
        'entrance',
        'open',
        'pull',
        'cancel',
        'dismissed',
        'reduced motion',
      ],
    ),
    StyleguideExample(
      title: 'Adaptive menu sheet',
      description:
          'Open the nested sheet and drag it down to reveal the menu. '
          'Pull upward to expand while the sheet fills the viewport foot. '
          'Reserve a stable opening height for asynchronous results. '
          'The surface continues behind a visible keyboard while content stays above it.',
      code: '''DSheetContent(
  variant: DSheetVariant.adaptiveMenu,
  side: DSheetSide.bottom,
  sizeToContent: false,
  showCloseButton: false,
  scrollWholeSheet: false,
  children: [
    DSheet<void>(
      trigger: DSheetTrigger(
        builder: (_, open) => DButton(
          label: const Text('Open nested sheet'),
          onPressed: open,
        ),
      ),
      content: const DSheetContent(
        variant: DSheetVariant.adaptiveMenu,
        side: DSheetSide.bottom,
        showCloseButton: false,
        children: [DSheetBody(child: Text('Swipe down to return to the menu.'))],
      ),
    ),
    Flexible(child: menu),
  ],
)''',
      builder: (_) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (context, open) => _trigger('Open adaptive menu', open),
        ),
        content: DSheetContent(
          variant: DSheetVariant.adaptiveMenu,
          sizeToContent: false,
          side: DSheetSide.bottom,
          showCloseButton: false,
          scrollWholeSheet: false,
          children: [
            Flexible(
              child: DScrollArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DSheet<void>(
                      trigger: DSheetTrigger(
                        builder: (_, open) =>
                            _trigger('Open nested sheet', open),
                      ),
                      content: const DSheetContent(
                        variant: DSheetVariant.adaptiveMenu,
                        side: DSheetSide.bottom,
                        showCloseButton: false,
                        children: [
                          DSheetHeader(
                            children: [
                              DSheetTitle(child: Text('Nested sheet')),
                            ],
                          ),
                          DSheetBody(
                            child: Text('Swipe down to return to the menu.'),
                          ),
                        ],
                      ),
                    ),
                    for (var index = 0; index < 30; index++)
                      DButton(
                        label: Text('Option ${index + 1}'),
                        onPressed: () {},
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      states: const [
        'collapsed',
        'expanded',
        'nested',
        'scroll end',
        'keyboard',
        'reduced motion',
      ],
    ),
    StyleguideExample(
      title: 'Content-height adaptive menu',
      description:
          'Open at the content height and scroll immediately when the options '
          'need more than the available viewport.',
      code:
          'DSheetContent(variant: DSheetVariant.adaptiveMenu, initiallyExpanded: true, side: DSheetSide.bottom, showCloseButton: false, children: [Flexible(child: menu)])',
      builder: (_) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (context, open) =>
              _trigger('Open content-height menu', open),
        ),
        content: DSheetContent(
          variant: DSheetVariant.adaptiveMenu,
          initiallyExpanded: true,
          side: DSheetSide.bottom,
          showCloseButton: false,
          children: [
            Flexible(
              child: DScrollArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < 12; index++)
                      DButton(
                        label: Text('Option ${index + 1}'),
                        onPressed: () {},
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      states: const ['content height', 'scroll', 'swipe dismissal'],
    ),
    StyleguideExample(
      title: 'Mobile menu sheet',
      description:
          'A full-width menu with proportionally enlarged phone text, rows, icons, and fields. The handle and viewport corners keep their own sizes. Swipe down to dismiss.',
      code:
          'DSheetContent(variant: DSheetVariant.menu, side: DSheetSide.bottom, inset: true, showCloseButton: false, children: [body])',
      builder: (_) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (context, open) => _trigger('Open menu sheet', open),
        ),
        content: const DSheetContent(
          variant: DSheetVariant.menu,
          side: DSheetSide.bottom,
          inset: true,
          showCloseButton: false,
          children: [
            Padding(
              padding: EdgeInsets.all(16),
              child: Text('A menu at phone text sizes over the current page.'),
            ),
          ],
        ),
      ),
      states: const ['safe area', 'swipe', 'outside dismissal'],
    ),
    StyleguideExample(
      title: 'Behind the keyboard',
      description:
          'A rounded sheet over a darker opaque background. The content scrolls '
          'behind the system keyboard; bottom scroll padding keeps the final '
          'field reachable above it.',
      code: '''DSheetContent(
  side: DSheetSide.bottom,
  fillAvailableHeight: true,
  extendBehindKeyboard: true,
  scrollWholeSheet: false,
  children: [Expanded(child: scrollableEditor)],
)''',
      builder: (_) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (context, open) => _trigger('Open writing sheet', open),
        ),
        content: DSheetContent(
          side: DSheetSide.bottom,
          fillAvailableHeight: true,
          extendBehindKeyboard: true,
          scrollWholeSheet: false,
          children: [
            Expanded(
              child: Builder(
                builder: (context) => SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    DSpacing.lg,
                    DSpacing.xxl,
                    DSpacing.lg,
                    MediaQuery.viewInsetsOf(context).bottom +
                        MediaQuery.paddingOf(context).bottom +
                        DSpacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const DSheetHeader(
                        children: [DSheetTitle(child: Text('Write a draft'))],
                      ),
                      for (var index = 0; index < 12; index++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: DSpacing.lg),
                          child: DInput(
                            semanticLabel: 'Paragraph ${index + 1}',
                            hintText: 'Paragraph ${index + 1}',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      states: const ['keyboard', 'scrolling', 'opaque backdrop'],
    ),
    StyleguideExample(
      title: 'Centered reading panel',
      description:
          'A full-height inset panel using the page background, centered within its workspace.',
      code:
          'DSheetContent(backgroundColor: DTokens.of(context).background, side: DSheetSide.center, inset: true, children: [body])',
      builder: (context) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (context, open) => _trigger('Open centered sheet', open),
        ),
        content: DSheetContent(
          backgroundColor: DTokens.of(context).background,
          side: DSheetSide.center,
          inset: true,
          children: const [
            DSheetHeader(
              children: [DSheetTitle(child: Text('Centered reader'))],
            ),
            DSheetBody(
              child: Text('The panel stays centered as the workspace changes.'),
            ),
          ],
        ),
      ),
    ),
    StyleguideExample(
      title: 'Identity card sheet',
      description:
          'Cards keep their own artwork sizes. Full-height composer sheets also retain their existing scale.',
      code:
          'DSheetContent(variant: DSheetVariant.menu, card: true, side: DSheetSide.bottom, children: [body])',
      builder: (_) => DSheet<void>(
        trigger: DSheetTrigger(
          builder: (_, open) => _trigger('Open identity card', open),
        ),
        content: const DSheetContent(
          variant: DSheetVariant.menu,
          card: true,
          side: DSheetSide.bottom,
          showCloseButton: false,
          children: [
            DSheetHeader(children: [DSheetTitle(child: Text('User card'))]),
            DSheetBody(child: Text('Identity artwork retains its own sizing.')),
          ],
        ),
      ),
    ),
    StyleguideExample(
      title: 'Side panel width',
      description:
          'An inset sheet with an exact side panel width, clamped to its maximum and the viewport.',
      code:
          'DSheetContent(inset: true, sidePanelWidth: 500, sidePanelMaxWidth: 500, children: [body])',
      builder: (_) => const _AccessorySheet(),
      states: const ['fixed width'],
    ),
    StyleguideExample(
      title: 'Inset over controls',
      description:
          'An inset sheet over a background with its own controls. The sheet is modal: an outside click or Escape dismisses it.',
      code:
          "DSheet<void>(\n  trigger: trigger,\n  content: DSheetContent(\n    inset: true,\n    children: [header, DSheetBody(child: editor)],\n  ),\n)",
      builder: (_) => const _NonModalSheet(),
      states: const ['open', 'outside dismissal', 'focus'],
    ),
    StyleguideExample(
      title: 'Edit profile',
      description:
          'Frozen default right-side form with local Form validation and typed save.',
      code: _profileCode,
      builder: (_) => const _ProfileSheet(),
      states: const ['open', 'focused', 'invalid', 'submitting', 'saved'],
    ),
    StyleguideExample(
      title: 'Side',
      description:
          'The documented long content on the top, right, bottom and left physical sides.',
      code: _sideCode,
      builder: (_) => const _SideSheets(),
      states: const ['top', 'right', 'bottom', 'left'],
    ),
    StyleguideExample(
      title: 'Scrollable body',
      description:
          'Long complementary content scrolls independently without moving the header or actions.',
      code: _scrollableCode,
      builder: (_) => const _ScrollableSheet(),
      states: const ['long content', 'fixed header', 'fixed footer'],
    ),
    StyleguideExample(
      title: 'No Close Button',
      description:
          'The compact corner X is omitted; outside click and Escape still close.',
      code: _noCloseCode,
      builder: (_) => const _NoCloseSheet(),
    ),
    StyleguideExample(
      title: 'RTL',
      description:
          'Arabic form on the documented physical left side. The registry close remains physically right.',
      code: _rtlCode,
      builder: (_) => const Directionality(
        textDirection: TextDirection.rtl,
        child: _ProfileSheet(arabic: true),
      ),
      states: const ['RTL', 'physical side', 'logical text'],
    ),
    StyleguideExample(
      title: 'Controlled and typed result',
      description:
          'External state observes dismissal reasons; the imperative helper returns a typed value.',
      code: _controlledCode,
      builder: (_) => const _ControlledSheet(),
      states: const ['controlled', 'typed result', 'dismissal policy'],
    ),
    StyleguideExample(
      title: 'Inset and expanding',
      description:
          'An opt-in floating sheet keeps its content mounted as its width changes.',
      code:
          "DSheet<void>(\n  trigger: trigger,\n  content: DSheetContent(\n    inset: true,\n    sidePanelWidth: expanded ? 700 : 400,\n    sidePanelMaxWidth: 900,\n    children: [header, DSheetBody(child: editor)],\n  ),\n)",
      builder: (_) => const _ExpandingSheet(),
      states: const ['reading', 'expanded', 'retained input'],
    ),
  ],
);

class _PageSheetExample extends StatefulWidget {
  const _PageSheetExample();

  @override
  State<_PageSheetExample> createState() => _PageSheetExampleState();
}

class _PageSheetExampleState extends State<_PageSheetExample> {
  bool _open = false;

  @override
  Widget build(BuildContext context) =>
      DSheetDragScope(child: Builder(builder: _buildExample));

  Widget _buildExample(BuildContext context) {
    final previous = DPageSurface(
      border: false,
      borderRadius: DSheetViewport.pageBorderRadius(context),
      depth: DSurfaceDepth.panel,
      child: Center(
        child: DButton(
          label: const Text('Open reading page'),
          onPressed: () => setState(() => _open = true),
        ),
      ),
    );
    return SizedBox(
      height: 420,
      child: Column(
        children: [
          const DSheetDragRegion(
            child: DSheetHeader(
              children: [DSheetTitle(child: Text('Community header'))],
            ),
          ),
          Expanded(
            child: _open
                ? DSheetViewport(
                    onDismiss: () => setState(() => _open = false),
                    underlay: previous,
                    content: DSheetContent(
                      side: DSheetSide.bottom,
                      variant: DSheetVariant.page,
                      semanticLabel: 'Reading page',
                      showCloseButton: false,
                      children: [
                        Expanded(
                          child: DScrollArea(
                            child: Padding(
                              padding: const EdgeInsets.all(DSpacing.lg),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: DSpacing.lg,
                                children: [
                                  const Text('A community discussion'),
                                  DButton(
                                    label: const Text('Close reading page'),
                                    onPressed: () =>
                                        setState(() => _open = false),
                                  ),
                                  for (var i = 1; i <= 20; i++)
                                    Text('Post $i in the discussion.'),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : previous,
          ),
        ],
      ),
    );
  }
}

class _NonModalSheet extends StatefulWidget {
  const _NonModalSheet();

  @override
  State<_NonModalSheet> createState() => _NonModalSheetState();
}

class _NonModalSheetState extends State<_NonModalSheet> {
  int _clicks = 0;

  @override
  Widget build(BuildContext context) => DSheet<void>(
    trigger: DSheetTrigger(
      builder: (_, open) => Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: DSpacing.md,
            children: [
              DButton(
                onPressed: open,
                label: const Text('Open sheet over controls'),
              ),
              DButton(
                onPressed: () => setState(() => _clicks++),
                variant: DButtonVariant.outline,
                label: Text('Background clicks: $_clicks'),
              ),
              DInput(semanticLabel: 'Background input', hintText: 'Type here'),
            ],
          ),
        ),
      ),
    ),
    content: DSheetContent(
      inset: true,
      children: [
        const DSheetHeader(
          children: [DSheetTitle(child: Text('Sheet over controls'))],
        ),
        DSheetBody(
          child: DInput(semanticLabel: 'Sheet input', hintText: 'Type a draft'),
        ),
      ],
    ),
  );
}

class _ExpandingSheet extends StatefulWidget {
  const _ExpandingSheet();
  @override
  State<_ExpandingSheet> createState() => _ExpandingSheetState();
}

class _ExpandingSheetState extends State<_ExpandingSheet> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) => DSheet<void>(
    trigger: DSheetTrigger(
      builder: (_, open) => DButton(
        onPressed: open,
        variant: DButtonVariant.outline,
        label: const Text('Open expanding sheet'),
      ),
    ),
    content: DSheetContent(
      inset: true,
      sidePanelWidth: _expanded ? 700 : 400,
      sidePanelMaxWidth: 900,
      children: [
        const DSheetHeader(
          children: [DSheetTitle(child: Text('Conversation'))],
        ),
        DSheetBody(
          child: DInput(
            semanticLabel: 'Retained draft',
            hintText: 'Type, then change the sheet width…',
          ),
        ),
        DSheetFooter(
          children: [
            DButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              label: Text(_expanded ? 'Reading width' : 'Expand for reply'),
            ),
          ],
        ),
      ],
    ),
  );
}

const _profileCode = '''DSheet<String>(
  controller: controller,
  trigger: DSheetTrigger(builder: (context, open) =>
    DButton(onPressed: open, variant: DButtonVariant.outline,
      label: const Text('Open Sheet'))),
  content: DSheetContent(children: [
    const DSheetHeader(children: [
      DSheetTitle(child: Text('Edit profile')),
      DSheetDescription(child: Text('Make changes to your profile here. Click save when you’re done.')),
    ]),
    DSheetBody(child: DFieldGroup(children: profileFields)),
    DSheetFooter(children: [
      DButton(onPressed: saving ? null : submit, loading: saving, label: const Text('Save changes')),
      DSheetClose<String>(builder: closeButton),
    ]),
  ]),
)''';

const _sideCode = '''for (final side in const [
  DSheetSide.top, DSheetSide.right, DSheetSide.bottom, DSheetSide.left,
]) DSheet<void>(
  trigger: sideButton,
  content: DSheetContent(
    side: side,
    topBottomMaxHeightFactor: side == DSheetSide.top || side == DSheetSide.bottom
        ? .5
        : null,
    children: [header, DSheetBody(child: longContent), footer],
  ),
)''';

const _scrollableCode = '''DSheet<void>(
  trigger: trigger,
  content: DSheetContent(children: [
    header,
    DSheetBody(child: longContent),
    footer,
  ]),
)''';

const _noCloseCode = '''DSheet<void>(
  trigger: trigger,
  content: DSheetContent(showCloseButton: false, children: [
    DSheetHeader(children: [
      DSheetTitle(child: Text('No Close Button')),
      DSheetDescription(child: Text('Click outside to close.')),
    ]),
  ]),
)''';

const _rtlCode = '''Directionality(
  textDirection: TextDirection.rtl,
  child: DSheet<void>(
    trigger: arabicTrigger,
    content: DSheetContent(side: DSheetSide.left, children: arabicForm),
  ),
)''';

const _controlledCode = '''DSheet<String>(
  open: open,
  controller: controller, // borrowed; caller disposes it
  onOpenChanged: (details) => setState(() {
    open = details.open;
    lastReason = details.reason;
  }),
  trigger: trigger,
  content: contentWithControllerCloseResult,
)

final result = await showDSheet<String>(
  context: context,
  builder: (_, controller) => typedContent,
);''';

Widget _trigger(String label, VoidCallback open) => DButton(
  onPressed: open,
  variant: DButtonVariant.outline,
  label: Text(label),
  hasPopup: true,
);

Widget _closeButton(BuildContext context, VoidCallback close) => DButton(
  onPressed: close,
  variant: DButtonVariant.outline,
  label: const Text('Close'),
);

class _ProfileSheet extends StatefulWidget {
  const _ProfileSheet({this.arabic = false});

  final bool arabic;

  @override
  State<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<_ProfileSheet> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(text: 'Pedro Duarte');
  final _username = TextEditingController(text: '@peduarte');
  final _controller = DSheetController<String>();
  String _status = '';
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final result = await _save();
      if (mounted && _controller.isOpen) _controller.close(result);
    } on FormatException {
      // The form displays its own validation errors.
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String> _save() async {
    if (!_form.currentState!.validate()) throw const FormatException('invalid');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (mounted) {
      setState(
        () => _status = widget.arabic ? 'تم الحفظ محلياً' : 'Saved locally',
      );
    }
    return _name.text;
  }

  @override
  Widget build(BuildContext context) {
    final ar = widget.arabic;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DSheet<String>(
          controller: _controller,
          trigger: DSheetTrigger(
            builder: (context, open) =>
                _trigger(ar ? 'فتح' : 'Open Sheet', open),
          ),
          content: DSheetContent(
            side: ar ? DSheetSide.left : DSheetSide.right,
            semanticLabel: ar ? 'تعديل الملف الشخصي' : 'Edit profile',
            children: [
              DSheetHeader(
                children: [
                  DSheetTitle(
                    child: Text(ar ? 'تعديل الملف الشخصي' : 'Edit profile'),
                  ),
                  DSheetDescription(
                    child: Text(
                      ar
                          ? 'قم بإجراء تغييرات على ملفك الشخصي هنا. انقر حفظ عند الانتهاء.'
                          : 'Make changes to your profile here. Click save when you’re done.',
                    ),
                  ),
                ],
              ),
              DSheetBody(
                child: Form(
                  key: _form,
                  child: DFieldGroup(
                    children: [
                      DField(
                        children: [
                          DInput(
                            controller: _name,
                            labelText: ar ? 'الاسم' : 'Name',
                            validator: (value) =>
                                (value?.trim().isEmpty ?? true)
                                ? (ar ? 'الاسم مطلوب' : 'Name is required')
                                : null,
                          ),
                        ],
                      ),
                      DField(
                        children: [
                          DInput(
                            controller: _username,
                            labelText: ar ? 'اسم المستخدم' : 'Username',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => DSheetFooter(
                  children: [
                    DButton(
                      onPressed: _saving ? null : () => unawaited(_submit()),
                      loading: _saving,
                      label: Text(ar ? 'حفظ التغييرات' : 'Save changes'),
                    ),
                    DSheetClose<String>(
                      builder: (context, close) => DButton(
                        onPressed: close,
                        variant: DButtonVariant.outline,
                        label: Text(ar ? 'إغلاق' : 'Close'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_status.isNotEmpty) ...[const SizedBox(height: 8), Text(_status)],
      ],
    );
  }
}

class _SideSheets extends StatelessWidget {
  const _SideSheets();

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final side in const [
        DSheetSide.top,
        DSheetSide.right,
        DSheetSide.bottom,
        DSheetSide.left,
      ])
        DSheet<void>(
          trigger: DSheetTrigger(
            builder: (context, open) => _trigger(side.name, open),
          ),
          content: DSheetContent(
            side: side,
            topBottomMaxHeightFactor:
                side == DSheetSide.top || side == DSheetSide.bottom ? .5 : null,
            semanticLabel: '${side.name} sheet',
            children: [
              const DSheetHeader(
                children: [
                  DSheetTitle(child: Text('Edit profile')),
                  DSheetDescription(
                    child: Text(
                      'Make changes to your profile here. Click save when you’re done.',
                    ),
                  ),
                ],
              ),
              DSheetBody(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var index = 0; index < 10; index++) ...[
                      if (index > 0) const SizedBox(height: 8),
                      const Text(
                        'Lorem ipsum dolor sit amet, consectetur adipiscing '
                        'elit. Sed do eiusmod tempor incididunt ut labore et '
                        'dolore magna aliqua. Ut enim ad minim veniam, quis '
                        'nostrud exercitation ullamco laboris nisi ut aliquip '
                        'ex ea commodo consequat. Duis aute irure dolor in '
                        'reprehenderit in voluptate velit esse cillum dolore '
                        'eu fugiat nulla pariatur. Excepteur sint occaecat '
                        'cupidatat non proident, sunt in culpa qui officia '
                        'deserunt mollit anim id est laborum.',
                      ),
                    ],
                  ],
                ),
              ),
              DSheetFooter(
                children: [
                  DButton(onPressed: () {}, label: const Text('Save changes')),
                  DSheetClose<void>(
                    builder: (context, close) => DButton(
                      onPressed: close,
                      variant: DButtonVariant.outline,
                      label: const Text('Cancel'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
    ],
  );
}

class _ScrollableSheet extends StatelessWidget {
  const _ScrollableSheet();

  @override
  Widget build(BuildContext context) => DSheet<void>(
    trigger: DSheetTrigger(
      builder: (context, open) => _trigger('Open long sheet', open),
    ),
    content: DSheetContent(
      semanticLabel: 'Scrollable sheet',
      children: [
        const DSheetHeader(
          children: [
            DSheetTitle(child: Text('Scrollable body')),
            DSheetDescription(
              child: Text('The header and footer remain fixed.'),
            ),
          ],
        ),
        DSheetBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < 14; index++) ...[
                if (index > 0) const SizedBox(height: 8),
                Text(
                  'Section ${index + 1}: complementary details remain reachable.',
                ),
              ],
            ],
          ),
        ),
        const DSheetFooter(
          children: [DSheetClose<void>(builder: _closeButton)],
        ),
      ],
    ),
  );
}

class _NoCloseSheet extends StatelessWidget {
  const _NoCloseSheet();

  @override
  Widget build(BuildContext context) => DSheet<void>(
    trigger: DSheetTrigger(
      builder: (context, open) => _trigger('Open Sheet', open),
    ),
    content: const DSheetContent(
      showCloseButton: false,
      semanticLabel: 'No Close Button',
      children: [
        DSheetHeader(
          children: [
            DSheetTitle(child: Text('No Close Button')),
            DSheetDescription(
              child: Text(
                'This sheet doesn’t have a close button in the top-right corner. Click outside to close.',
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _ControlledSheet extends StatefulWidget {
  const _ControlledSheet();

  @override
  State<_ControlledSheet> createState() => _ControlledSheetState();
}

class _ControlledSheetState extends State<_ControlledSheet> {
  final _controller = DSheetController<String>();
  bool _open = false;
  String _status = 'Closed';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          DSheet<String>(
            controller: _controller,
            open: _open,
            onOpenChanged: (details) => setState(() {
              _open = details.open;
              _status = details.open
                  ? 'Opened: ${details.reason.name}'
                  : 'Closed: ${details.reason.name} ${details.result ?? ''}'
                        .trim();
            }),
            trigger: DSheetTrigger(
              builder: (context, open) => _trigger('Controlled', open),
            ),
            content: DSheetContent(
              side: DSheetSide.start,
              semanticLabel: 'Controlled sheet',
              children: [
                const DSheetHeader(
                  children: [DSheetTitle(child: Text('Controlled sheet'))],
                ),
                DSheetFooter(
                  children: [
                    DButton(
                      onPressed: () => _controller.close('accepted'),
                      label: const Text('Return result'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          DButton(
            onPressed: () async {
              final result = await showDSheet<String>(
                context: context,
                side: DSheetSide.end,
                builder: (context, controller) => DSheetContent(
                  side: DSheetSide.end,
                  semanticLabel: 'Typed helper',
                  children: [
                    const DSheetHeader(
                      children: [DSheetTitle(child: Text('Typed helper'))],
                    ),
                    DSheetFooter(
                      children: [
                        DButton(
                          onPressed: () => controller.close('helper result'),
                          label: const Text('Return helper result'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
              if (mounted) setState(() => _status = result ?? 'Dismissed');
            },
            variant: DButtonVariant.outline,
            label: const Text('Typed helper'),
            hasPopup: true,
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(_status),
    ],
  );
}

class _AccessorySheet extends StatelessWidget {
  const _AccessorySheet();

  @override
  Widget build(BuildContext context) => DSheet<void>(
    trigger: DSheetTrigger(
      builder: (context, open) =>
          DButton(label: const Text('Open inset sheet'), onPressed: open),
    ),
    content: const DSheetContent(
      inset: true,
      sidePanelWidth: 500,
      sidePanelMaxWidth: 500,
      children: [
        DSheetHeader(children: [DSheetTitle(child: Text('Fixed width'))]),
        DSheetBody(child: Text('This inset sheet is up to 500px wide.')),
      ],
    ),
  );
}

class _RestingCardSheet extends StatefulWidget {
  const _RestingCardSheet();
  @override
  State<_RestingCardSheet> createState() => _RestingCardSheetState();
}

class _RestingCardSheetState extends State<_RestingCardSheet> {
  final _card = GlobalKey();
  @override
  Widget build(BuildContext context) => DSheet<void>(
    trigger: DSheetTrigger(
      builder: (_, open) =>
          DButton(label: const Text('Open card'), onPressed: open),
    ),
    content: DSheetContent(
      side: DSheetSide.bottom,
      variant: DSheetVariant.adaptiveMenu,
      restAt: _card,
      card: true,
      showCloseButton: false,
      scrollWholeSheet: true,
      slivers: [
        SliverList.builder(
          itemCount: 12,
          itemBuilder: (context, i) => DItem(
            children: [
              DItemContent(
                children: [
                  DItemTitle(child: Text('Activity ${i + 1}')),
                  const DItemDescription(
                    child: Text('A post in the community'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
      children: [
        Padding(
          key: _card,
          padding: const EdgeInsets.fromLTRB(16, 32, 16, 56),
          child: const DEmpty(
            children: [
              DEmptyHeader(
                children: [
                  DEmptyTitle('Sam Example'),
                  DEmptyDescription('@sam · Community guide'),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
