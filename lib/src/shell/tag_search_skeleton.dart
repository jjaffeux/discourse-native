import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/widgets.dart';

import 'skeleton_fill.dart';

class TagSearchSkeleton extends StatelessWidget {
  const TagSearchSkeleton({super.key});

  @override
  Widget build(BuildContext context) => DSkeletonRegion(
    semanticsLabel: context.l10n.findingTags,
    color: skeletonFill(context, on: SkeletonSurface.floating),
    child: Padding(
      padding: DInsets.menu,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            for (
              var index = 0;
              (index + 1) * DControlStyle.rowHeight <= constraints.maxHeight;
              index++
            )
              SizedBox(
                height: DControlStyle.rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DSpacing.sm),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DSkeleton(
                      width: index.isEven ? 104 : 72,
                      height: 14,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
