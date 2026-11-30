import 'dart:async';

import 'package:discourse_native/discourse_plugin_sdk.dart';
import 'package:discourse_native/discourse_ui.dart';
import 'package:discourse_native/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import 'assign_services.dart';
import 'assignment.dart';
import 'assignment_write_feedback.dart';
import 'assignment_write_result.dart';

typedef AssignmentSuggestionsLoader = Future<AssignmentSuggestions> Function();
typedef AssignmentAssigneeSearch =
    Future<List<AssignmentAssignee>> Function(
      AssignmentSuggestions suggestions,
      String term,
    );
typedef AssignmentSave =
    Future<AssignmentWriteResult> Function(
      AssignmentAssignee assignee, {
      String? note,
      String? status,
    });
typedef AssignmentRemove = Future<AssignmentWriteResult> Function();

Future<void> showAssignmentEditor({
  required BuildContext context,
  required String siteUrl,
  required AssignmentTarget target,
  Assignment? existing,
}) {
  final controller = PluginUiScope.require(
    context,
    assignmentControllerService,
  );
  final session = controller.beginPicker(siteUrl, target);

  bool currentPicker() =>
      controller.isPickerCurrent(session) &&
      (!context.mounted ||
          identical(
            PluginUiScope.maybe(context, assignmentControllerService),
            controller,
          ));

  Future<T> fromPicker<T>(Future<T> Function() operation) async {
    if (!currentPicker()) {
      throw const WriteException(WriteFailure.forbidden);
    }
    return operation();
  }

  Future<AssignmentWriteResult> writeFromPicker(
    Future<AssignmentWriteResult> Function() operation,
  ) async {
    final result = await fromPicker(operation);
    if (currentPicker()) return result;
    return result.accepted
        ? const AssignmentWriteResult.acceptedRetired()
        : const AssignmentWriteResult.inactive();
  }

  final statusOptions = controller.statusOptions(siteUrl);
  final targetName = target.type == AssignmentTargetType.topic
      ? 'topic'
      : 'post';
  final title = existing == null
      ? appL10n.assign((targetName).toString())
      : appL10n.editAssignment((targetName).toString());
  // Keep the opening presentation for this route's lifetime so a resize does
  // not remount the form or discard its draft and in-flight operations.
  final drawer = MediaQuery.sizeOf(context).width < 768;
  final editorKey = GlobalKey<_AssignmentEditorState>();
  bool canDismiss() => !(editorKey.currentState?._saving ?? false);
  Widget editor(VoidCallback close, {Widget? sheet}) => AssignmentEditor(
    siteUrl: siteUrl,
    key: editorKey,
    title: title,
    drawer: drawer && sheet == null,
    sheet: sheet,
    existing: existing,
    statusesEnabled: statusOptions.enabled,
    statuses: statusOptions.values,
    loadSuggestions: () => fromPicker(
      () => controller.suggestions(session.siteUrl, session.target),
    ),
    searchAssignees: (suggestions, term) => fromPicker(
      () =>
          controller.search(session.siteUrl, session.target, suggestions, term),
    ),
    save: (assignee, {note, status}) => writeFromPicker(
      () => controller.assign(
        session.siteUrl,
        session.target,
        assignee,
        note: note,
        status: status,
      ),
    ),
    remove: existing == null
        ? null
        : () => writeFromPicker(
            () => controller.unassign(session.siteUrl, session.target),
          ),
    onComplete: () {
      if (currentPicker()) close();
    },
    onCancel: close,
  );
  if (drawer && context.isTouch) {
    void closeSheet() {
      if (editorKey.currentContext case final context?) {
        DDialogClose.close<void>(context);
      }
    }

    return showShellSheet<void>(
      context: context,
      title: title,
      canDismiss: canDismiss,
      fillAvailableHeight: true,
      surfaceBuilder: (_, sheet) => editor(closeSheet, sheet: sheet),
      builder: (context) => ShellSheetForm.of<_AssignmentEditorState>(
        context,
      )._sheetBody(context),
      footerBuilder: (context) => ShellSheetActions(
        children: ShellSheetForm.of<_AssignmentEditorState>(
          context,
        )._actions(context),
      ),
    );
  }
  if (drawer) {
    return showDDrawer<void>(
      context: context,
      barrierLabel: appL10n.dismissAssignment((targetName).toString()),
      showSwipeHandle: true,
      requestInitialFocus: false,
      canDismiss: canDismiss,
      builder: (_, controller) => editor(controller.close),
    );
  }
  return showDDialog<void>(
    context: context,
    barrierLabel: appL10n.dismissAssignment((targetName).toString()),
    canDismiss: canDismiss,
    builder: (_, controller) => editor(controller.close),
  );
}

class AssignmentEditor extends StatefulWidget {
  const AssignmentEditor({
    super.key,
    required this.siteUrl,
    required this.loadSuggestions,
    required this.searchAssignees,
    required this.save,
    this.remove,
    this.existing,
    this.statusesEnabled = false,
    this.statuses = const [],
    this.onComplete,
    this.onCancel,
    this._title,
    this.drawer = false,
    this.sheet,
    this.searchDebounce = const Duration(milliseconds: 300),
  }) : assert(!drawer || sheet == null);

  final String siteUrl;
  final AssignmentSuggestionsLoader loadSuggestions;
  final AssignmentAssigneeSearch searchAssignees;
  final AssignmentSave save;
  final AssignmentRemove? remove;
  final Assignment? existing;
  final bool statusesEnabled;
  final List<String> statuses;
  final VoidCallback? onComplete;
  final VoidCallback? onCancel;
  final String? _title;
  String get title => _title ?? appL10n.assignTopic;
  final bool drawer;

  /// The phone sheet's surface, whose body and actions read this form.
  final Widget? sheet;
  final Duration searchDebounce;

  @override
  State<AssignmentEditor> createState() => _AssignmentEditorState();
}

class _AssignmentEditorState extends State<AssignmentEditor> {
  late final TextEditingController _searchController;
  late final TextEditingController _noteController;
  final _assigneesScroll = ScrollController();
  final _assigneesList = ListController();
  final _searchFocus = FocusNode();
  final _noteFocus = FocusNode();
  final _errorKey = GlobalKey();
  AssignmentSuggestions? _suggestions;
  final Map<String, AssignmentAssignee> _knownAssignees = {};
  List<AssignmentAssignee> _results = const [];
  AssignmentAssignee? _selected;
  String? _status;
  String? _error;
  Timer? _searchTimer;
  int _searchEpoch = 0;
  bool _loadingSuggestions = true;
  bool _searching = false;
  bool _saving = false;
  bool _searchFailed = false;
  late bool _noteOpen;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _noteController = TextEditingController(text: widget.existing?.note ?? '');
    _noteOpen = _nullableText(widget.existing?.note) != null;
    _selected = widget.existing?.assignee;
    final advertisedStatuses = widget.statuses
        .map((status) => status.trim())
        .where((status) => status.isNotEmpty)
        .toList(growable: false);
    final existingStatus = _nullableText(widget.existing?.status);
    _status =
        existingStatus ??
        (advertisedStatuses.isEmpty ? null : advertisedStatuses.first);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A phone keeps its keyboard closed until a person asks for search.
      if (mounted && !widget.drawer && widget.sheet == null) {
        _searchFocus.requestFocus();
      }
    });
    unawaited(_loadSuggestions());
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    _noteController.dispose();
    _assigneesList.dispose();
    _assigneesScroll.dispose();
    _searchFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestions() async {
    try {
      final suggestions = await widget.loadSuggestions();
      if (!mounted) return;
      setState(() {
        _suggestions = suggestions;
        _loadingSuggestions = false;
        _error = null;
        _results = _withSelected(suggestions.initialAssignees);
        _knownAssignees.clear();
        _rememberAssignees(_results);
      });
      final term = _searchController.text.trim();
      if (term.isNotEmpty) _scheduleSearch(term, immediate: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingSuggestions = false;
        _error = _errorText(error);
      });
    }
  }

  void _retrySuggestions() {
    if (_loadingSuggestions || _saving) return;
    _searchTimer?.cancel();
    ++_searchEpoch;
    setState(() {
      _loadingSuggestions = true;
      _searching = false;
      _error = null;
      _results = const [];
      _knownAssignees.clear();
    });
    unawaited(_loadSuggestions());
  }

  void _onSearchChanged(String rawTerm) {
    _searchFailed = false;
    final term = rawTerm.trim();
    if (term.isEmpty) {
      _searchTimer?.cancel();
      ++_searchEpoch;
      setState(() {
        _searching = false;
        _error = null;
        _results = _withSelected(
          _suggestions?.initialAssignees ?? const <AssignmentAssignee>[],
        );
      });
      return;
    }
    _scheduleSearch(term);
  }

  void _scheduleSearch(String term, {bool immediate = false}) {
    _searchTimer?.cancel();
    if (_suggestions == null) return;
    final epoch = ++_searchEpoch;
    setState(() {
      _searching = true;
      _error = null;
      _results = _knownMatches(term);
    });
    if (immediate || widget.searchDebounce == Duration.zero) {
      unawaited(_runSearch(epoch, term));
      return;
    }
    _searchTimer = Timer(
      widget.searchDebounce,
      () => unawaited(_runSearch(epoch, term)),
    );
  }

  Future<void> _runSearch(int epoch, String term) async {
    final suggestions = _suggestions;
    if (suggestions == null || !mounted || epoch != _searchEpoch) return;
    try {
      final results = await widget.searchAssignees(suggestions, term);
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _rememberAssignees(results);
        _results = _withSelected([
          ...results,
          ..._knownMatches(term),
        ], includeSelected: false);
        _searching = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _searching = false;
        _searchFailed = true;
        _error = _errorText(error);
      });
    }
  }

  void _rememberAssignees(Iterable<AssignmentAssignee> assignees) {
    for (final assignee in assignees) {
      _knownAssignees[_assigneeKey(assignee)] = assignee;
    }
  }

  List<AssignmentAssignee> _knownMatches(String term) {
    final query = term.toLowerCase();
    return [
      for (final assignee in _knownAssignees.values)
        if (assignee.identifier.toLowerCase().contains(query) ||
            assignee
                .labelFor(NamePolicy.nameFirst)
                .toLowerCase()
                .contains(query))
          assignee,
    ];
  }

  List<AssignmentAssignee> _withSelected(
    Iterable<AssignmentAssignee> assignees, {
    bool includeSelected = true,
  }) {
    final unique = <String, AssignmentAssignee>{};
    if (includeSelected && _selected != null) {
      final selected = _selected!;
      unique[_assigneeKey(selected)] = selected;
    }
    for (final assignee in assignees) {
      unique.putIfAbsent(_assigneeKey(assignee), () => assignee);
    }
    return List.unmodifiable(unique.values);
  }

  Future<void> _save() async {
    final selected = _selected;
    if (_saving || selected == null) return;
    _searchTimer?.cancel();
    ++_searchEpoch;
    final note = _noteController.text;
    setState(() {
      _saving = true;
      _searching = false;
      _error = null;
    });
    String? error;
    var completed = false;
    try {
      final result = await widget.save(
        selected,
        note: note.trim().isEmpty ? null : note,
        // Preserve serialized status until independently loaded settings arrive.
        status: widget.statusesEnabled
            ? _nullableText(_status)
            : widget.existing?.status,
      );
      completed = result.kind == AssignmentWriteKind.applied;
      error = assignmentWriteMessage(result);
    } catch (caught) {
      error = _errorText(caught);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = error;
    });
    if (completed) {
      // PopScope exposes the successful write's canPop state next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onComplete?.call();
      });
    } else if (error != null) {
      _revealError();
    }
  }

  Future<void> _remove() async {
    final remove = widget.remove;
    if (_saving || remove == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    var completed = false;
    try {
      final result = await remove();
      completed = result.kind == AssignmentWriteKind.applied;
      error = assignmentWriteMessage(result);
    } catch (caught) {
      error = _errorText(caught);
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = error;
    });
    if (completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onComplete?.call();
      });
    } else if (error != null) {
      _revealError();
    }
  }

  void _revealError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _errorKey.currentContext;
      if (mounted && errorContext != null) {
        unawaited(Scrollable.ensureVisible(errorContext));
      }
    });
  }

  Widget _body(BuildContext context) {
    final statuses = <String>{
      ...widget.statuses
          .map((status) => status.trim())
          .where((status) => status.isNotEmpty),
      ?_nullableText(widget.existing?.status),
    }.toList(growable: false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: DSpacing.md,
      children: [
        _assignees(),
        _note(),
        if (widget.statusesEnabled && statuses.isNotEmpty)
          DRadioGroup<String>.controlled(
            key: const Key('assignment-status'),
            groupValue: _status,
            initialValue: _status,
            enabled: !_saving,
            onChanged: (value) => setState(() => _status = value),
            label: Text(context.l10n.status),
            child: Column(
              spacing: DSpacing.sm,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final status in statuses)
                  DRadioGroupItem(value: status, label: Text(status)),
              ],
            ),
          ),
        if (_error != null)
          KeyedSubtree(key: _errorKey, child: _errorMessage()),
      ],
    );
  }

  Widget _sheetBody(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: DSpacing.md,
    children: [
      DSheetDescription(child: Text(context.l10n.chooseOnePersonOrGroup)),
      _search(),
      _body(context),
    ],
  );

  DControlSize get _controlSize =>
      widget.drawer ? DControlSize.large : DControlSize.regular;

  DButton _cancelButton(BuildContext context) => DButton(
    key: const Key('assignment-cancel'),
    label: Text(context.l10n.cancel),
    onPressed: _saving ? null : widget.onCancel,
    variant: DButtonVariant.outline,
    size: _controlSize,
  );

  DButton _saveButton(BuildContext context) => DButton(
    key: const Key('assignment-save'),
    label: Text(
      widget.existing != null
          ? context.l10n.saveChanges
          : _selected == null
          ? context.l10n.assignAssignmentsheet
          : context.l10n.assignTo((_selected!.identifier).toString()),
      maxLines: null,
    ),
    onPressed: _saving || _selected == null ? null : _save,
    icon: const DIcon(DIcons.check),
    variant: DButtonVariant.primary,
    size: _controlSize,
    loading: _saving,
  );

  DButton? _removeButton(BuildContext context) => widget.remove == null
      ? null
      : DButton(
          key: const Key('assignment-unassign'),
          label: Text(context.l10n.unassign),
          onPressed: _saving ? null : _remove,
          variant: DButtonVariant.destructive,
          size: _controlSize,
        );

  List<Widget> _actions(BuildContext context) => [
    ?_removeButton(context),
    _cancelButton(context),
    _saveButton(context),
  ];

  @override
  Widget build(BuildContext context) {
    if (widget.sheet case final sheet?) {
      return PopScope(
        canPop: !_saving,
        child: ShellSheetForm<_AssignmentEditorState>(
          state: this,
          child: sheet,
        ),
      );
    }
    final body = _body(context);
    final cancel = _cancelButton(context);
    final save = _saveButton(context);
    final remove = _removeButton(context);
    final close = DModalHeaderAction.close(
      buttonKey: const Key('assignment-close'),
      onPressed: _saving ? null : widget.onCancel,
      tooltip: context.l10n.close,
      semanticLabel: context.l10n.closeAssignment,
    );
    final viewportSize = MediaQuery.sizeOf(context);
    // Let the header and search scroll when large text or the keyboard would
    // otherwise leave no room for the form. The draft and focus nodes stay owned
    // by this editor as the available space changes.
    final scrollHeader =
        (viewportSize.height - MediaQuery.viewInsetsOf(context).bottom) /
            MediaQuery.textScalerOf(context).scale(1) <
        600;
    final drawerHeader = DDrawerHeader(
      textAlign: TextAlign.start,
      children: [
        Row(
          children: [
            Expanded(child: DDrawerTitle(child: Text(widget.title))),
            close,
          ],
        ),
        DDrawerDescription(child: Text(context.l10n.chooseOnePersonOrGroup)),
      ],
    );
    final drawerForm = Padding(
      padding: const EdgeInsets.symmetric(horizontal: DSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: DSpacing.md,
        children: [if (scrollHeader) _search(), body],
      ),
    );

    return PopScope(
      canPop: !_saving,
      child: widget.drawer
          ? DDrawerContent(
              key: const Key('assignment-drawer'),
              semanticLabel: widget.title,
              children: [
                if (!scrollHeader) ...[
                  drawerHeader,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      DSpacing.md,
                      0,
                      DSpacing.md,
                      DSpacing.md,
                    ),
                    child: _search(),
                  ),
                ],
                DDrawerScrollArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [if (scrollHeader) drawerHeader, drawerForm],
                  ),
                ),
                DDrawerFooter(children: [save, cancel, ?remove]),
              ],
            )
          : DDialogContent(
              key: const Key('assignment-dialog'),
              maxWidth: 480,
              semanticLabel: widget.title,
              showCloseButton: widget.onCancel != null,
              closeButton: close,
              children: [
                DDialogHeader(
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: DSpacing.xl,
                      ),
                      child: DDialogTitle(child: Text(widget.title)),
                    ),
                    DDialogDescription(
                      child: Text(context.l10n.chooseOnePersonOrGroup),
                    ),
                  ],
                ),
                _search(),
                DDialogScrollArea(maxHeightFactor: .5, child: body),
                DDialogFooter(children: [?remove, cancel, save]),
              ],
            ),
    );
  }

  Widget _search() => DField(
    enabled: !_saving,
    children: [
      DFieldLabel(
        focusNode: _searchFocus,
        child: Text(appL10n.assignToAssignmentsheet),
      ),
      DInputGroup(
        children: [
          DInputGroupInput(
            key: const Key('assignment-search'),
            controller: _searchController,
            focusNode: _searchFocus,
            semanticLabel: appL10n.searchUsersOrGroups,
            hintText: appL10n.searchUsersOrGroupsAssignmentsheet,
            enabled: !_saving,
            onChanged: _onSearchChanged,
            onSubmitted: _onSearchChanged,
          ),
          const DInputGroupAddon(child: DIcon(DIcons.magnifyingGlass)),
        ],
      ),
    ],
  );

  Widget _assignees() {
    if (_loadingSuggestions) {
      return const SizedBox.shrink();
    }
    if (_suggestions == null) return const SizedBox.shrink();
    final selected = _selected;
    final searchEpoch = _searchEpoch;
    final results = _results;
    final stackGroupBadge =
        MediaQuery.sizeOf(context).width /
            MediaQuery.textScalerOf(context).scale(1) <
        360;
    final groupBadge = DBadge(
      variant: DBadgeVariant.outline,
      child: Text(appL10n.group),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: DSpacing.sm,
      children: [
        DFieldDescription(
          child: Text(
            _searchController.text.trim().isEmpty
                ? appL10n.suggested
                : appL10n.searchResults,
          ),
        ),
        if (_results.isEmpty && !_searching && !_searchFailed)
          Semantics(
            key: const Key('assignment-empty-results'),
            container: true,
            liveRegion: true,
            child: DEmpty(
              children: [
                DEmptyHeader(
                  children: [
                    DEmptyTitle(appL10n.noMatchingUsersOrGroups),
                    DEmptyDescription(appL10n.tryADifferentNameOrUsername),
                  ],
                ),
              ],
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: DScrollBar(
              controller: _assigneesScroll,
              child: DRadioGroup<String>.controlled(
                groupValue: selected == null ? null : _assigneeKey(selected),
                navigation: DRadioGroupNavigation<String>(
                  values: results.map(_assigneeKey),
                  revision: searchEpoch,
                  reveal: (value, isCurrent) async {
                    if (!mounted ||
                        !isCurrent() ||
                        searchEpoch != _searchEpoch ||
                        !identical(results, _results) ||
                        !_assigneesList.isAttached ||
                        !_assigneesScroll.hasClients) {
                      return;
                    }
                    final index = results.indexWhere(
                      (item) => _assigneeKey(item) == value,
                    );
                    if (index < 0) return;
                    _assigneesList.jumpToItem(
                      index: index * 2,
                      scrollController: _assigneesScroll,
                      alignment: .5,
                    );
                    await WidgetsBinding.instance.endOfFrame;
                  },
                ),
                enabled: !_saving,
                onChanged: (value) {
                  // A mounted row can retain its enabled state until repaint.
                  if (_saving || searchEpoch != _searchEpoch) {
                    return;
                  }
                  final assignee = _results
                      .where((item) => _assigneeKey(item) == value)
                      .firstOrNull;
                  if (assignee != null) {
                    setState(() {
                      _selected = assignee;
                      _error = null;
                    });
                  }
                },
                child: SuperListView.separated(
                  listController: _assigneesList,
                  controller: _assigneesScroll,
                  shrinkWrap: true,
                  itemCount: results.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: DSpacing.sm),
                  itemBuilder: (context, index) {
                    final assignee = results[index];
                    return DRadioGroupItem<String>(
                      key: Key('assignment-assignee-${_assigneeKey(assignee)}'),
                      value: _assigneeKey(assignee),
                      card: true,
                      semanticLabel: appL10n.messageAssignmentsheet(
                        (assignee.isGroup).toString(),
                        assignee.labelFor(
                          assignNamePolicy(context, widget.siteUrl),
                        ),
                        (assignee.identifier).toString(),
                      ),
                      label: ExcludeSemantics(
                        child: Row(
                          children: [
                            AssignmentAssigneeAvatar(
                              assignee: assignee,
                              size: 32,
                            ),
                            const SizedBox(width: DSpacing.md),
                            Expanded(
                              child: DItemContent(
                                children: [
                                  DItemTitle(
                                    maxLines: null,
                                    child: AssigneeName(
                                      siteUrl: widget.siteUrl,
                                      assignee: assignee,
                                      builder: (context, label) => Text(label),
                                    ),
                                  ),
                                  DItemDescription(
                                    maxLines: null,
                                    child: Text('@${assignee.identifier}'),
                                  ),
                                  if (assignee.isGroup && stackGroupBadge)
                                    groupBadge,
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      trailing: assignee.isGroup && !stackGroupBadge
                          ? ExcludeSemantics(child: groupBadge)
                          : null,
                    );
                  },
                ),
              ),
            ),
          ),
        if (selected != null &&
            !_results.any((item) => _sameAssignee(item, selected)))
          DFieldDescription(
            key: const Key('assignment-selected-summary'),
            child: Text(appL10n.selected((selected.identifier).toString())),
          ),
      ],
    );
  }

  Widget _note() => DCollapsible(
    open: _noteOpen,
    disabled: _saving,
    onOpenChange: (open) => setState(() => _noteOpen = open),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DCollapsibleTrigger(
            key: const Key('assignment-note-toggle'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: DSpacing.sm),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: DSpacing.sm,
                runSpacing: DSpacing.xs,
                children: [
                  DIcon(_noteOpen ? DIcons.chevronDown : DIcons.plus, size: 16),
                  Text(
                    _noteOpen
                        ? appL10n.hideNote
                        : _noteController.text.isEmpty
                        ? appL10n.addANote
                        : appL10n.editNote,
                  ),
                  DFieldDescription(child: Text(appL10n.optional)),
                ],
              ),
            ),
          ),
        ),
        DCollapsibleContent(
          keepMounted: true,
          child: DField(
            enabled: !_saving,
            children: [
              DFieldLabel(
                focusNode: _noteFocus,
                child: Text(appL10n.noteOptional),
              ),
              DTextarea(
                key: const Key('assignment-note'),
                controller: _noteController,
                focusNode: _noteFocus,
                semanticLabel: appL10n.noteOptional,
                enabled: !_saving,
                minLines: 3,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                hintText: appL10n.addContextForTheAssignee,
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _errorMessage() => DAlert(
    key: const Key('assignment-error'),
    variant: DAlertVariant.destructive,
    description: DAlertDescription(child: Text(_error!)),
    action: _suggestions == null || _searchFailed
        ? DAlertAction(
            child: DButton(
              key: Key(
                _suggestions == null
                    ? 'assignment-retry-suggestions'
                    : 'assignment-retry-search',
              ),
              label: Text(appL10n.retry),
              onPressed: _saving || _searching
                  ? null
                  : _suggestions == null
                  ? _retrySuggestions
                  : () {
                      _searchFailed = false;
                      _scheduleSearch(
                        _searchController.text.trim(),
                        immediate: true,
                      );
                    },
              variant: DButtonVariant.outline,
            ),
          )
        : null,
  );
}

class AssignmentAssigneeAvatar extends StatelessWidget {
  const AssignmentAssigneeAvatar({
    super.key,
    required this.assignee,
    required this.size,
  });

  final AssignmentAssignee assignee;
  final double size;

  /// Someone's face, or a group's mark where a group stands in for people.
  @override
  Widget build(BuildContext context) {
    if (assignee.isGroup) return GroupFace(size: size);
    final theme = Theme.of(context);
    return DAvatar.frame(
      child: SizedBox.square(
        dimension: size,
        child: AvatarImage(
          url: assignee.avatarUrl,
          size: size,
          fallback: ColoredBox(
            color: theme.shell.mention,
            child: Center(
              child: DIcon(
                DIcons.user,
                size: size * 0.58,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AssignmentDetailRow extends StatelessWidget {
  const AssignmentDetailRow({
    super.key,
    required this.siteUrl,
    required this.assignment,
    required this.targetLabel,
    this.onTap,
  });

  final String siteUrl;
  final Assignment assignment;
  final String targetLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = <String>[
      if (assignment.assignee.isGroup)
        context.l10n.groupAssignmentsheet(
          (assignment.assignee.groupName).toString(),
        )
      else
        '@${assignment.assignee.username}',
      if (_nullableText(assignment.status) case final status?)
        context.l10n.statusAssignmentsheet((status).toString()),
      if (_nullableText(assignment.note) case final note?)
        context.l10n.note((note).toString()),
    ];
    final label = [
      context.l10n.assignedTo(
        (targetLabel).toString(),
        assignment.assignee.labelFor(assignNamePolicy(context, siteUrl)),
      ),
      ...subtitle,
      if (onTap != null) context.l10n.editAssignmentAssignmentsheet,
    ].join('. ');

    return DItem(
      variant: DItemVariant.muted,
      onPressed: onTap,
      semanticLabel: label,
      children: [
        DItemMedia(
          variant: DItemMediaVariant.avatar,
          child: ExcludeSemantics(
            child: AssignmentAssigneeAvatar(
              assignee: assignment.assignee,
              size: 34,
            ),
          ),
        ),
        DItemContent(
          children: [
            DItemTitle(
              maxLines: null,
              child: ExcludeSemantics(
                child: AssigneeName(
                  siteUrl: siteUrl,
                  assignee: assignment.assignee,
                  builder: (context, label) => Text(
                    context.l10n.assignedTo((targetLabel).toString(), label),
                  ),
                ),
              ),
            ),
            DItemDescription(
              maxLines: null,
              child: ExcludeSemantics(child: Text(subtitle.join('\n'))),
            ),
          ],
        ),
        if (onTap != null)
          const DItemActions(children: [DIcon(DIcons.pencil, size: 16)]),
      ],
    );
  }
}

String assignmentSummary(
  Assignment assignment,
  String targetLabel,
  NamePolicy policy,
) {
  final identity = assignment.assignee.isGroup
      ? appL10n.groupAssignmentsheetValue(
          (assignment.assignee.groupName).toString(),
        )
      : appL10n.userAssignmentsheet((assignment.assignee.username).toString());
  final parts = <String>[
    appL10n.assignedTo(
      (targetLabel).toString(),
      assignment.assignee.labelFor(policy),
    ),
    identity,
    if (_nullableText(assignment.status) case final status?)
      appL10n.statusAssignmentsheetValue((status).toString()),
    if (_nullableText(assignment.note) case final note?)
      appL10n.noteAssignmentsheet((note).toString()),
  ];
  return parts.join(', ');
}

String _assigneeKey(AssignmentAssignee assignee) =>
    '${assignee.isGroup ? 'group' : 'user'}:${assignee.identifier.toLowerCase()}';

bool _sameAssignee(AssignmentAssignee left, AssignmentAssignee? right) =>
    right != null && _assigneeKey(left) == _assigneeKey(right);

String? _nullableText(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

String _errorText(Object error) =>
    failureText(error, fallback: appL10n.assignmentRequestFailed);

/// Builds with an assignee's label under the site's current name policy: a
/// person leads by the site's setting, a group by its name.
class AssigneeName extends StatelessWidget {
  const AssigneeName({
    super.key,
    required this.siteUrl,
    required this.assignee,
    required this.builder,
  });

  final String siteUrl;
  final AssignmentAssignee assignee;
  final Widget Function(BuildContext context, String label) builder;

  @override
  Widget build(BuildContext context) {
    final siteState = PluginUiScope.maybe(
      context,
      assignmentControllerService,
    )?.siteState;
    if (siteState == null) {
      return builder(context, assignee.labelFor(NamePolicy.usernameFirst));
    }
    return PluginNamePolicyBuilder(
      siteConfig: siteState.siteConfigListenable(siteUrl),
      builder: (context, policy) => builder(context, assignee.labelFor(policy)),
    );
  }
}

/// The policy to word a string with at the moment it is built: a tooltip,
/// a semantic label or a toast, none of which a config change needs to
/// reword while it is on screen.
NamePolicy assignNamePolicy(BuildContext context, String siteUrl) =>
    PluginUiScope.maybe(
      context,
      assignmentControllerService,
    )?.namePolicy(siteUrl) ??
    NamePolicy.usernameFirst;
