import 'dart:async';

import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';

import '../models/sidebar.dart';
import 'content_reading_lane.dart';
import 'open_link.dart';
import 'shell_scope.dart';

class MobileShortcutsPage extends StatelessWidget {
  const MobileShortcutsPage({super.key, required this.siteUrl});

  final String siteUrl;

  @override
  Widget build(BuildContext context) {
    final shell = ShellScope.read(context);
    return ListenableBuilder(
      listenable: shell,
      builder: (context, _) {
        final instance = shell.instanceFor(siteUrl);
        final sections = sidebarShortcutSections(
          instance == null ? const [] : shell.sidebarSectionsFor(instance),
          communityId: 'mobile-shortcuts',
        );
        return DPageSurface.headed(
          title: Text(context.l10n.shortcutsInstancesidebar),
          bodyBuilder: (context, header) => ContentReadingLane(
            basePadding: const EdgeInsets.all(16),
            builder: (context, lane) => ListView(
              key: ValueKey(('mobile-shortcuts-page', siteUrl)),
              padding: lane.padding.add(
                EdgeInsets.only(bottom: DScrollChrome.bottomInsetOf(context)),
              ),
              children: [
                header.spacer,
                if (sections.every((section) => section.destinations.isEmpty))
                  Text(context.l10n.noLinksYet),
                for (final section in sections)
                  if (section.destinations.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 8),
                      child: Semantics(
                        header: true,
                        child: Text(
                          section.title,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                    ),
                    for (final link in section.destinations)
                      if (link.url case final url?)
                        DItem(
                          key: ValueKey(link.id),
                          shape: DItemShape.fullWidth,
                          enabled: link.enabled,
                          link: true,
                          onPressed: () => unawaited(
                            openLink(
                              context,
                              url,
                              title: link.label,
                              siteUrl: siteUrl,
                            ),
                          ),
                          children: [
                            DItemMedia(child: DIcon(link.icon)),
                            DItemContent(
                              children: [DItemTitle(child: Text(link.label))],
                            ),
                          ],
                        ),
                  ],
              ],
            ),
          ),
        );
      },
    );
  }
}
