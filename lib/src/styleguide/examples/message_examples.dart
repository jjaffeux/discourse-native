import 'package:discourse_native/discourse_ui.dart';
import 'package:flutter/material.dart';

import '../../foundation/icons/d_icons.dart';
import '../../foundation/icons/d_native_icons.dart';
import '../styleguide_example.dart';

final messageExamples = ComponentExamples(
  status: ComponentStatus.implemented,
  description:
      'Conversation rows with logical alignment, avatars, rich surfaces, metadata, actions, attachments, and status updates.',
  notes:
      'Frozen base-nova source: 8px row/group gap, 10px content gap, 32px avatar slot and footer shift, 12px metadata inset, 14/20 row text, and 12/16 medium metadata. '
      'Message is presentational: identity, scrolling, delivery, permissions and network work stay with callers. '
      'Use matching DMessageAlign and DBubbleAlign values because Bubble owns its own content alignment. '
      'Icon-only actions retain independent labels. DMessageStatus is always a live region; DMarker live regions are opt-in. '
      'The app adapter may explicitly keep top-anchored avatars and existing spacing; the default remains the reference bottom anchoring. '
      'The conversation example uses neutral incoming bubbles, accent outgoing bubbles, an inset reply quote, and independent menu and reaction controls.',
  examples: [
    StyleguideExample(
      title: 'Conversation bubbles and quoted replies',
      description:
          'The chat composition uses a corner menu, a separate reaction button, an inset source quote and metadata aligned with each sender.',
      states: const ['Incoming', 'Outgoing', 'Reply quote', 'Menu', 'React'],
      code:
          "DMessage(align: DMessageAlign.end, children: [\n  DMessageAvatar(child: DAvatar(...)),\n  DMessageContent(children: [\n    DMessageHeader(followMessageAlignment: true, children: [Text('you · 10:16 am')]),\n    DBubble.conversation(align: DBubbleAlign.end, joinsPrevious: false, joinsNext: false, children: [\n      DBubbleContent(\n        quote: DBubbleQuote(author: Text('Olivia'), child: Text('Where should this live?'), onPressed: jump),\n        child: Text('Let’s put it in the docs.'),\n      ),\n    ]),\n  ]),\n])",
      builder: (_) => const _QuotedConversationExample(),
    ),
    StyleguideExample(
      title: 'Message hover',
      description:
          'Hover either row for a faint theme-aware background across its padding. Message actions remain independent.',
      states: const ['Rest', 'Hover'],
      code: '''DMessageSurface(
  child: Padding(
    padding: EdgeInsets.all(DSpacing.lg),
    child: DMessage(children: [
      DMessageContent(children: [Text('Hover this message.')]),
    ]),
  ),
)''',
      builder: (_) => const Column(
        children: [
          DMessageSurface(
            child: Padding(
              padding: EdgeInsets.all(DSpacing.lg),
              child: DMessage(
                children: [
                  DMessageContent(children: [Text('Hover this message.')]),
                ],
              ),
            ),
          ),
          DMessageSurface(
            child: Padding(
              padding: EdgeInsets.all(DSpacing.lg),
              child: DMessage(
                children: [
                  DMessageContent(children: [Text('Then hover this reply.')]),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    StyleguideExample(
      title: 'Overview and composition',
      description:
          'The frozen conversation composition with sender/receiver alignment, delivery metadata, a same-sender bubble group, reactions, and typing status.',
      states: const ['Start', 'End', 'Footer', 'Group', 'Status'],
      code:
          "DMessage(\n  align: DMessageAlign.end,\n  children: [\n    DMessageAvatar(child: DAvatar(...)),\n    DMessageContent(children: [\n      DBubble(align: DBubbleAlign.end, children: [\n        DBubbleContent(child: Text(\"It's a one-line change.\")),\n      ]),\n      DMessageFooter(children: [\n        DMessageStatus(state: DMessageDeliveryState.delivered),\n      ]),\n    ]),\n  ],\n)",
      builder: (_) => const _OverviewExample(),
    ),
    StyleguideExample(
      title: 'Avatar alignment',
      description:
          'Start and end avatars stay at the bottom of single and multiline bubble content, including a two-bubble response.',
      states: const ['Avatar', 'Start', 'End', 'Multiline content'],
      code: '''DMessage(children: [
  DMessageAvatar(child: DAvatar(...)),
  DMessageContent(children: [
    DBubbleGroup(children: [DBubble(...), DBubble(...)]),
  ]),
])''',
      builder: (_) => const _AvatarExample(),
    ),
    StyleguideExample(
      title: 'Avatar and message groups',
      description:
          'Empty avatar slots preserve the 32px column for earlier messages; the final message provides the actual Avatar owner.',
      states: const ['Avatar', 'Empty slot', 'Consecutive sender'],
      code: '''DMessageGroup(children: [
  DMessage(children: [
    DMessageAvatar(),
    DMessageContent(children: [DBubble(...)]),
  ]),
  DMessage(children: [
    DMessageAvatar(child: DAvatar(...)),
    DMessageContent(children: [DBubble(...)]),
  ]),
])''',
      builder: (_) => const _GroupExample(),
    ),
    StyleguideExample(
      title: 'Header and footer',
      description:
          'Headers stay at logical start; footer metadata follows the message side and wraps under large text.',
      states: const ['Sender', 'Timestamp', 'Read status'],
      code: '''DMessage(
  children: [DMessageContent(children: [
    DMessageHeader(children: [Text('Olivia')]),
    DBubble(variant: DBubbleVariant.muted, children: [...]),
  ])],
)
DMessage(
  align: DMessageAlign.end,
  children: [DMessageContent(children: [
    DBubble(align: DBubbleAlign.end, children: [...]),
    DMessageFooter(children: [Text('Read Yesterday')]),
  ])],
)''',
      builder: (_) => const _MetadataExample(),
    ),
    StyleguideExample(
      title: 'Actions and delivery states',
      description:
          'Copy, feedback and retry actions are real independently labeled buttons. Retry transitions controlled failed state to delivered.',
      states: const ['Copy', 'Like', 'Dislike', 'Failed', 'Retry'],
      code: '''DMessageFooter(children: [
  DMessageStatus(state: DMessageDeliveryState.failed),
  DButton.iconOnly(
    icon: DIcon(DIcons.arrowRotateRight), tooltip: 'Retry', onPressed: retry,
    variant: DButtonVariant.ghost, size: DButtonSize.small,
  ),
])''',
      builder: (_) => const _ActionsExample(),
    ),
    StyleguideExample(
      title: 'Attachments',
      description:
          'Final Attachment cards compose beside bubbles; image and file actions remain separately labeled and locally controlled.',
      states: const ['Vertical image', 'File', 'Download'],
      code: '''DMessageContent(children: [
  DAttachment(
    orientation: DAttachmentOrientation.vertical,
    children: [DAttachmentMedia(variant: DAttachmentMediaVariant.image, ...)],
  ),
  DBubble(...),
])''',
      builder: (_) => const _AttachmentExample(),
    ),
    StyleguideExample(
      title: 'Accessibility and status updates',
      description:
          'Toggle pending, failed, deleted and complete states. Every DMessageStatus is a live region and the marker opts in; ordinary message content stays presentational.',
      states: const ['Pending', 'Failed', 'Deleted', 'Marker live status'],
      code:
          "DMarker(\n  liveRegion: true,\n  child: DMarkerContent(child: Text('Checking the logs...')),\n)\nDMessageStatus(\n  state: DMessageDeliveryState.deleted,\n)",
      builder: (_) => const _StatusExample(),
    ),
  ],
);

class _Conversation extends StatelessWidget {
  const _Conversation({required this.children, this.gap = 24});
  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 384),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: children,
      ),
    ),
  );
}

class _OverviewExample extends StatelessWidget {
  const _OverviewExample();

  @override
  Widget build(BuildContext context) => const _Conversation(
    children: [
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'ME', name: 'You'),
          ),
          DMessageContent(
            children: [
              DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(child: Text('Deploying to prod real quick.')),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'R', name: 'Rabbit'),
          ),
          DMessageContent(
            children: [
              DBubble(
                variant: DBubbleVariant.muted,
                children: [
                  DBubbleContent(child: Text("It's 4:55 PM. On a Friday.")),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'ME', name: 'You'),
          ),
          DMessageContent(
            children: [
              DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(child: Text("It's a one-line change.")),
                ],
              ),
              DMessageFooter(
                children: [
                  DMessageStatus(state: DMessageDeliveryState.delivered),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'R', name: 'Rabbit'),
          ),
          DMessageContent(
            children: [
              DBubbleGroup(
                children: [
                  DBubble(
                    variant: DBubbleVariant.muted,
                    children: [
                      DBubbleContent(
                        child: Text("It's always a one-line change 😭."),
                      ),
                    ],
                  ),
                  DBubble(
                    variant: DBubbleVariant.muted,
                    children: [
                      DBubbleContent(
                        child: Text('Alright, let me take a look.'),
                      ),
                      DBubbleReactions(
                        semanticLabel: 'Reactions: thumbs up',
                        children: [Text('👍')],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      DMarker(
        liveRegion: true,
        child: DMarkerContent(child: Text('Oliver is typing...')),
      ),
    ],
  );
}

class _AvatarExample extends StatelessWidget {
  const _AvatarExample();

  @override
  Widget build(BuildContext context) => const _Conversation(
    children: [
      DMessage(
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'CN', name: 'Contributor'),
          ),
          DMessageContent(
            children: [
              DBubble(
                variant: DBubbleVariant.muted,
                children: [
                  DBubbleContent(
                    child: Text(
                      'The build failed during dependency installation.',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'ME', name: 'You'),
          ),
          DMessageContent(
            children: [
              DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(child: Text('Can you share the exact error?')),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        children: [
          DMessageAvatar(
            child: _Avatar(label: 'CN', name: 'Contributor'),
          ),
          DMessageContent(
            children: [
              DBubbleGroup(
                children: [
                  DBubble(
                    variant: DBubbleVariant.muted,
                    children: [
                      DBubbleContent(
                        child: Text("Here's the error from the logs"),
                      ),
                    ],
                  ),
                  DBubble(
                    variant: DBubbleVariant.muted,
                    children: [
                      DBubbleContent(
                        child: Text(
                          'Something went wrong with the build. The libraries are not installed correctly. Try running the build again.',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

class _GroupExample extends StatelessWidget {
  const _GroupExample();

  @override
  Widget build(BuildContext context) => const _Conversation(
    children: [
      DMessageGroup(
        children: [
          DMessage(
            children: [
              DMessageAvatar(),
              DMessageContent(
                children: [
                  DBubble(
                    variant: DBubbleVariant.muted,
                    children: [
                      DBubbleContent(
                        child: Text('I checked the registry addresses.'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          DMessage(
            children: [
              DMessageAvatar(
                child: _Avatar(label: 'CN', name: 'Contributor'),
              ),
              DMessageContent(
                children: [
                  DBubble(
                    variant: DBubbleVariant.muted,
                    children: [
                      DBubbleContent(
                        child: Text(
                          'The component and example JSON now live under the UI registry.',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

class _MetadataExample extends StatelessWidget {
  const _MetadataExample();

  @override
  Widget build(BuildContext context) => const _Conversation(
    gap: 32,
    children: [
      DMessage(
        children: [
          DMessageContent(
            children: [
              DMessageHeader(children: [Text('Olivia')]),
              DBubble(
                variant: DBubbleVariant.muted,
                children: [
                  DBubbleContent(child: Text('I already checked the logs.')),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageContent(
            children: [
              DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(
                    child: Text(
                      'Send the report to the team. Ping @alex if you need help.',
                    ),
                  ),
                ],
              ),
              DMessageFooter(children: [Text('Read Yesterday')]),
            ],
          ),
        ],
      ),
    ],
  );
}

class _ActionsExample extends StatefulWidget {
  const _ActionsExample();
  @override
  State<_ActionsExample> createState() => _ActionsExampleState();
}

class _ActionsExampleState extends State<_ActionsExample> {
  var copied = false;
  bool? helpful;
  var delivery = DMessageDeliveryState.failed;

  void _toggleFeedback(bool value) {
    setState(() => helpful = helpful == value ? null : value);
  }

  @override
  Widget build(BuildContext context) => _Conversation(
    gap: 32,
    children: [
      DMessage(
        children: [
          DMessageContent(
            children: [
              const DBubble(
                variant: DBubbleVariant.muted,
                children: [
                  DBubbleContent(
                    child: Text(
                      'The install failure is coming from the workspace package.',
                    ),
                  ),
                ],
              ),
              DMessageFooter(
                spacing: 2,
                children: [
                  DButton.iconOnly(
                    icon: DIcon(copied ? DIcons.check : DIcons.copy),
                    tooltip: 'Copy',
                    onPressed: () => setState(() => copied = !copied),
                    variant: DButtonVariant.ghost,
                    size: DButtonSize.small,
                  ),
                  DButton.iconOnly(
                    icon: const DIcon(DNativeIcons.thumbsUp),
                    tooltip: 'Like',
                    onPressed: () => _toggleFeedback(true),
                    variant: DButtonVariant.ghost,
                    size: DButtonSize.small,
                  ),
                  DButton.iconOnly(
                    icon: const DIcon(DNativeIcons.thumbsDown),
                    tooltip: 'Dislike',
                    onPressed: () => _toggleFeedback(false),
                    variant: DButtonVariant.ghost,
                    size: DButtonSize.small,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageContent(
            children: [
              const DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(
                    child: Text('Okay, drop me a link. Taking a look...'),
                  ),
                ],
              ),
              DMessageFooter(
                spacing: 8,
                children: [
                  DMessageStatus(state: delivery),
                  DButton.iconOnly(
                    icon: const DIcon(DIcons.arrowRotateRight),
                    tooltip: 'Retry',
                    onPressed: delivery == DMessageDeliveryState.failed
                        ? () => setState(
                            () => delivery = DMessageDeliveryState.delivered,
                          )
                        : null,
                    variant: DButtonVariant.ghost,
                    size: DButtonSize.small,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      Text(
        copied ? 'Message copied' : 'Copy has not run',
        key: const ValueKey('message-action-result'),
      ),
      Text(switch (helpful) {
        true => 'Helpful feedback selected',
        false => 'Not helpful feedback selected',
        null => 'No feedback selected',
      }, key: const ValueKey('message-feedback-result')),
    ],
  );
}

class _AttachmentExample extends StatefulWidget {
  const _AttachmentExample();
  @override
  State<_AttachmentExample> createState() => _AttachmentExampleState();
}

class _AttachmentExampleState extends State<_AttachmentExample> {
  var downloaded = false;

  @override
  Widget build(BuildContext context) => _Conversation(
    gap: 32,
    children: [
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageContent(
            children: [
              DAttachment(
                orientation: DAttachmentOrientation.vertical,
                children: [
                  DAttachmentMedia(
                    variant: DAttachmentMediaVariant.image,
                    semanticLabel: 'Workspace',
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            DTokens.of(context).muted,
                            DTokens.of(context).primary,
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: const Center(child: DIcon(DNativeIcons.image)),
                    ),
                  ),
                ],
              ),
              const DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(
                    child: Text(
                      "Here's the image. Can you add it to the PDF? Use it for the cover page.",
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        children: [
          DMessageContent(
            children: [
              const DBubble(
                variant: DBubbleVariant.muted,
                children: [
                  DBubbleContent(
                    child: Text(
                      "Done. Here's the PDF with the image added as the cover page.",
                    ),
                  ),
                ],
              ),
              DAttachment(
                children: [
                  const DAttachmentMedia(child: DIcon(DIcons.fileLines)),
                  const DAttachmentContent(
                    children: [
                      DAttachmentTitle(child: Text('sales-dashboard.pdf')),
                      DAttachmentDescription(child: Text('PDF · 2.4 MB')),
                    ],
                  ),
                  DAttachmentActions(
                    children: [
                      DAttachmentAction(
                        icon: DIcon(
                          downloaded ? DIcons.check : DIcons.download,
                        ),
                        tooltip: 'Download',
                        onPressed: () => setState(() => downloaded = true),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      const DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageContent(
            children: [
              DBubble(
                align: DBubbleAlign.end,
                children: [DBubbleContent(child: Text('Thanks. Looks good.'))],
              ),
            ],
          ),
        ],
      ),
      Text(
        downloaded ? 'Download started' : 'Download has not started',
        key: const ValueKey('message-attachment-result'),
      ),
    ],
  );
}

class _StatusExample extends StatefulWidget {
  const _StatusExample();
  @override
  State<_StatusExample> createState() => _StatusExampleState();
}

class _StatusExampleState extends State<_StatusExample> {
  var state = DMessageDeliveryState.pending;

  @override
  Widget build(BuildContext context) => _Conversation(
    children: [
      DMessage(
        align: DMessageAlign.end,
        children: [
          DMessageContent(
            children: [
              const DBubble(
                align: DBubbleAlign.end,
                children: [
                  DBubbleContent(child: Text('Publish the release notes.')),
                ],
              ),
              DMessageFooter(children: [DMessageStatus(state: state)]),
            ],
          ),
        ],
      ),
      const DMessage(
        children: [
          DMessageContent(
            children: [
              DBubble(
                variant: DBubbleVariant.ghost,
                children: [
                  DBubbleContent(child: Text('This message was removed.')),
                ],
              ),
              DMessageFooter(
                children: [
                  DMessageStatus(state: DMessageDeliveryState.deleted),
                ],
              ),
            ],
          ),
        ],
      ),
      const DMarker(
        liveRegion: true,
        child: DMarkerContent(child: Text('Checking the logs...')),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final next in DMessageDeliveryState.values)
            DButton(
              label: Text(next.name),
              onPressed: () => setState(() => state = next),
              variant: state == next
                  ? DButtonVariant.secondary
                  : DButtonVariant.outline,
              size: DButtonSize.small,
            ),
        ],
      ),
    ],
  );
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.label, required this.name});
  final String label;
  final String name;

  @override
  Widget build(BuildContext context) => DAvatar(
    semanticLabel: name,
    fallback: DAvatarFallback(child: Text(label)),
  );
}

class _QuotedConversationExample extends StatefulWidget {
  const _QuotedConversationExample();
  @override
  State<_QuotedConversationExample> createState() =>
      _QuotedConversationExampleState();
}

class _QuotedConversationExampleState
    extends State<_QuotedConversationExample> {
  String result = 'Choose an action or follow the quoted message.';
  void show(String value) => setState(() => result = value);

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: DSpacing.lg,
    children: [
      DMessage(
        children: [
          const DMessageAvatar(
            child: DAvatar(child: DAvatarFallback(child: Text('O'))),
          ),
          DMessageContent(
            spacing: 4,
            flushMetadata: true,
            children: [
              const DMessageHeader(children: [Text('Olivia · 10:12 am')]),
              DBubble.conversation(
                align: DBubbleAlign.start,
                joinsPrevious: false,
                joinsNext: false,
                children: const [
                  DBubbleContent(child: Text('Where should this live?')),
                ],
              ),
            ],
          ),
        ],
      ),
      DMessage(
        align: DMessageAlign.end,
        children: [
          const DMessageAvatar(
            child: DAvatar(child: DAvatarFallback(child: Text('Y'))),
          ),
          DMessageContent(
            spacing: 4,
            flushMetadata: true,
            children: [
              const DMessageHeader(
                followMessageAlignment: true,
                children: [Text('you · 10:16 am')],
              ),
              DBubble.conversation(
                align: DBubbleAlign.end,
                joinsPrevious: false,
                joinsNext: false,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: DSpacing.controlGap,
                    children: [
                      DButton.iconOnly(
                        icon: const DIcon(DIcons.farFaceSmile),
                        tooltip: 'React to message',
                        size: DButtonSize.small,
                        variant: DButtonVariant.ghost,
                        onPressed: () => show('Reaction added'),
                      ),
                      Flexible(
                        child: DBubbleContent(
                          trailingAction: DDropdownMenu(
                            content: DDropdownMenuContent(
                              children: [
                                DDropdownMenuItem(
                                  onPressed: () => show('Reply selected'),
                                  child: const Text('Reply'),
                                ),
                                DDropdownMenuItem(
                                  onPressed: () => show('Reaction added'),
                                  child: const Text('React'),
                                ),
                              ],
                            ),
                            child: DDropdownMenuTrigger(
                              builder: (context, state) => DButton.iconOnly(
                                icon: const DIcon(DIcons.chevronDown),
                                tooltip: 'Message options',
                                size: DButtonSize.small,
                                variant: DButtonVariant.ghost,
                                focusNode: state.focusNode,
                                hasPopup: true,
                                expanded: state.open,
                                onPressed: state.toggle,
                              ),
                            ),
                          ),
                          quote: DBubbleQuote(
                            author: const Text('Olivia'),
                            semanticLabel: 'Jump to Olivia’s message',
                            onPressed: () => show('Original message selected'),
                            child: const Text('Where should this live?'),
                          ),
                          child: const Text('Let’s put it in the docs.'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      Text(result),
    ],
  );
}
