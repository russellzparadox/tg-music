import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/smart_playlist.dart';
import '../../state/smart_playlist_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';
import '../widgets/form_field_style.dart';
import '../widgets/playlist_name_dialog.dart';

/// The rule kinds the editor offers. Text rules are split by field, so each
/// kind has one value input.
enum SmartRuleKind {
  genre,
  artist,
  album,
  year,
  playCount,
  lastPlayed,
  added,
  liked,
  source,
  duration,
}

/// The kind a rule belongs to.
SmartRuleKind smartRuleKindOf(SmartRule rule) => switch (rule) {
  SmartTextRule(:final field) => switch (field) {
    SmartTextField.genre => SmartRuleKind.genre,
    SmartTextField.artist => SmartRuleKind.artist,
    SmartTextField.album => SmartRuleKind.album,
  },
  SmartYearRule() => SmartRuleKind.year,
  SmartPlayCountRule() => SmartRuleKind.playCount,
  SmartLastPlayedRule() => SmartRuleKind.lastPlayed,
  SmartAddedRule() => SmartRuleKind.added,
  SmartLikedRule() => SmartRuleKind.liked,
  SmartSourceRule() => SmartRuleKind.source,
  SmartDurationRule() => SmartRuleKind.duration,
};

/// A fresh rule of [kind] with sensible starting values.
SmartRule smartDefaultRule(SmartRuleKind kind) => switch (kind) {
  SmartRuleKind.genre => const SmartTextRule(
    field: SmartTextField.genre,
    op: SmartTextOp.contains,
    text: '',
  ),
  SmartRuleKind.artist => const SmartTextRule(
    field: SmartTextField.artist,
    op: SmartTextOp.contains,
    text: '',
  ),
  SmartRuleKind.album => const SmartTextRule(
    field: SmartTextField.album,
    op: SmartTextOp.contains,
    text: '',
  ),
  SmartRuleKind.year => const SmartYearRule(),
  SmartRuleKind.playCount => const SmartPlayCountRule(
    compare: SmartCompare.atLeast,
    count: 1,
  ),
  SmartRuleKind.lastPlayed => const SmartLastPlayedRule(within: true, days: 30),
  SmartRuleKind.added => const SmartAddedRule(days: 14),
  SmartRuleKind.liked => const SmartLikedRule(liked: true),
  SmartRuleKind.source => const SmartSourceRule(source: SmartSource.telegram),
  SmartRuleKind.duration => const SmartDurationRule(minSeconds: 180),
};

/// Changing a rule's kind. Moving between the text kinds keeps the operator
/// and the typed text; any other change starts from [smartDefaultRule].
SmartRule smartSwitchKind(SmartRule current, SmartRuleKind next) {
  final fallback = smartDefaultRule(next);
  if (current is SmartTextRule && fallback is SmartTextRule) {
    return SmartTextRule(
      field: fallback.field,
      op: current.op,
      text: current.text,
    );
  }
  return fallback;
}

/// Why a rule cannot be saved, or null when it is complete. The same rules
/// [SmartRule.fromJson] needs to read the rule back.
String? smartRuleError(SmartRule rule) => switch (rule) {
  SmartTextRule(:final text) =>
    text.trim().isEmpty ? 'Type a value to match' : null,
  SmartYearRule(:final min, :final max) =>
    min == null && max == null
        ? 'Enter a year, or both years for a range'
        : (min != null && max != null && min > max)
        ? 'The first year is after the last'
        : null,
  SmartPlayCountRule(:final count) =>
    count < 0 ? 'Enter 0 or more plays' : null,
  SmartLastPlayedRule(:final days) ||
  SmartAddedRule(days: final days) => days < 1 ? 'Enter at least 1 day' : null,
  SmartLikedRule() || SmartSourceRule() => null,
  SmartDurationRule(:final minSeconds, :final maxSeconds) =>
    minSeconds == null && maxSeconds == null
        ? 'Enter a minimum or a maximum length'
        : (minSeconds != null && maxSeconds != null && minSeconds > maxSeconds)
        ? 'The minimum is longer than the maximum'
        : null,
};

/// The label of a sort order in the pickers.
String smartSortLabel(SmartSort sort) => switch (sort) {
  SmartSort.mostPlayed => 'Most played',
  SmartSort.recentlyPlayed => 'Recently played',
  SmartSort.recentlyAdded => 'Recently added',
  SmartSort.title => 'Title',
  SmartSort.random => 'Random',
};

const _sortOrder = [
  SmartSort.mostPlayed,
  SmartSort.recentlyPlayed,
  SmartSort.recentlyAdded,
  SmartSort.title,
  SmartSort.random,
];

String _kindLabel(SmartRuleKind kind) => switch (kind) {
  SmartRuleKind.genre => 'Genre',
  SmartRuleKind.artist => 'Artist',
  SmartRuleKind.album => 'Album',
  SmartRuleKind.year => 'Release year',
  SmartRuleKind.playCount => 'Play count',
  SmartRuleKind.lastPlayed => 'Last played',
  SmartRuleKind.added => 'Date added',
  SmartRuleKind.liked => 'Liked',
  SmartRuleKind.source => 'Source',
  SmartRuleKind.duration => 'Length',
};

String _sourceLabel(SmartSource source) => switch (source) {
  SmartSource.telegram => 'Telegram',
  SmartSource.device => 'Device',
  SmartSource.youtube => 'YouTube',
};

/// The count line under the rules, for a draft (null when it is incomplete).
String smartCountLabel(int count) =>
    count == 1 ? '1 song matches' : '$count songs match';

/// Create a smart playlist, or edit one when [playlist] is given (saved
/// playlists only). Saves through [smartPlaylistDaoProvider] and pops with
/// the saved playlist.
class SmartPlaylistEditor extends ConsumerStatefulWidget {
  const SmartPlaylistEditor({super.key, this.playlist});

  final SmartPlaylist? playlist;

  @override
  ConsumerState<SmartPlaylistEditor> createState() =>
      _SmartPlaylistEditorState();
}

/// One rule row in the editor. [id] keeps the row's widget and fields in
/// place while its rule changes.
class _RuleRow {
  _RuleRow(this.id, this.rule);
  final int id;
  SmartRule rule;
}

class _SmartPlaylistEditorState extends ConsumerState<SmartPlaylistEditor> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.playlist?.name ?? '',
  );
  late final TextEditingController _limitController = TextEditingController(
    text: widget.playlist?.limit?.toString() ?? '',
  );
  late SmartMatch _match = widget.playlist?.match ?? SmartMatch.all;
  late SmartSort _sort = widget.playlist?.sort ?? SmartSort.recentlyAdded;
  int _nextId = 0;
  late final List<_RuleRow> _rows = [
    for (final rule in widget.playlist?.rules ?? const <SmartRule>[])
      _RuleRow(_nextId++, rule),
  ];
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _limitController.dispose();
    super.dispose();
  }

  bool get _editing => widget.playlist != null;

  /// The limit as typed: null for no limit, or null with [_limitInvalid] set.
  int? get _limit {
    final text = _limitController.text.trim();
    if (text.isEmpty) return null;
    return int.tryParse(text);
  }

  bool get _limitInvalid {
    if (_limitController.text.trim().isEmpty) return false;
    final limit = _limit;
    return limit == null || limit < 1;
  }

  /// The playlist as it stands, or null while any rule or the limit is
  /// incomplete. The name is not part of the count, so it is a fixed value
  /// here and the count does not refresh on every keystroke of the name.
  SmartPlaylist? get _draft {
    if (_limitInvalid) return null;
    for (final row in _rows) {
      if (smartRuleError(row.rule) != null) return null;
    }
    return SmartPlaylist(
      name: 'draft',
      match: _match,
      rules: [for (final row in _rows) row.rule],
      sort: _sort,
      limit: _limit,
    );
  }

  bool get _canSave =>
      !_saving && _nameController.text.trim().isNotEmpty && _draft != null;

  void _setRule(int id, SmartRule rule) {
    setState(() {
      for (final row in _rows) {
        if (row.id == id) row.rule = rule;
      }
    });
  }

  void _removeRow(int id) {
    setState(() => _rows.removeWhere((row) => row.id == id));
  }

  void _addRow() {
    setState(() {
      _rows.add(_RuleRow(_nextId++, smartDefaultRule(SmartRuleKind.genre)));
    });
  }

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null || !_canSave) return;
    final navigator = Navigator.of(context);
    final dao = ref.read(smartPlaylistDaoProvider);
    final name = _nameController.text;
    final rules = draft.rules;
    setState(() => _saving = true);
    try {
      final SmartPlaylist saved;
      if (_editing) {
        saved = SmartPlaylist(
          id: widget.playlist!.id,
          name: name,
          match: _match,
          rules: rules,
          sort: _sort,
          limit: _limit,
          createdAt: widget.playlist!.createdAt,
        );
        await dao.update(saved);
      } else {
        saved = await dao.create(
          SmartPlaylist(
            name: name,
            match: _match,
            rules: rules,
            sort: _sort,
            limit: _limit,
          ),
        );
      }
      navigator.pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final draft = _draft;
    final count = draft == null
        ? null
        : ref
              .watch(smartPlaylistTracksProvider(draft))
              .whenData((tracks) => tracks.length);

    final String countText;
    if (draft == null) {
      countText = 'Finish the rules to see the songs that match';
    } else {
      countText = switch (count) {
        AsyncData(:final value) => smartCountLabel(value),
        AsyncError() => 'Could not count the songs',
        _ => 'Counting songs...',
      };
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Edit smart playlist' : 'New smart playlist'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + context.appleBottomInset),
        children: [
          TextField(
            controller: _nameController,
            maxLength: kPlaylistNameMax,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            decoration: formFieldDecoration(context, label: 'Name'),
          ),
          const SizedBox(height: 8),
          _SectionTitle('Match'),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<SmartMatch>(
              segments: const [
                ButtonSegment(value: SmartMatch.all, label: Text('All rules')),
                ButtonSegment(value: SmartMatch.any, label: Text('Any rule')),
              ],
              selected: {_match},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _match = s.first),
            ),
          ),
          const SizedBox(height: 16),
          _SectionTitle('Rules'),
          if (_rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No rules: every song in the library matches.',
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ),
          for (final row in _rows) ...[
            _RuleRowEditor(
              // The kind is part of the key, so a kind change rebuilds the
              // fields with the new rule's starting values.
              key: ValueKey('${row.id}-${smartRuleKindOf(row.rule).name}'),
              rule: row.rule,
              onChanged: (rule) => _setRule(row.id, rule),
              onRemove: () => _removeRow(row.id),
            ),
            const SizedBox(height: 8),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _addRow,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add rule'),
            ),
          ),
          const SizedBox(height: 16),
          _SectionTitle('Sort and limit'),
          DropdownButtonFormField<SmartSort>(
            initialValue: _sort,
            decoration: formFieldDecoration(context, label: 'Sort by'),
            items: [
              for (final sort in _sortOrder)
                DropdownMenuItem(
                  value: sort,
                  child: Text(smartSortLabel(sort)),
                ),
            ],
            onChanged: (sort) {
              if (sort != null) setState(() => _sort = sort);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _limitController,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: formFieldDecoration(
              context,
              label: 'Limit (optional)',
              helper: 'Leave empty for no limit',
              error: _limitInvalid ? 'Enter at least 1 song' : null,
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              countText,
              style: theme.textTheme.titleMedium?.copyWith(
                color: count is AsyncError ? scheme.error : scheme.primary,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton(
            onPressed: _canSave ? _save : null,
            child: const Text('Save'),
          ),
        ),
      ),
    );
  }
}

/// A section label above a group of fields.
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    if (context.isApple) return AppleGroupLabel(text);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    );
  }
}

/// One rule: its kind, the operator when it has one, and the value input(s).
/// Keeps its own text controllers, so typing never resets the field.
class _RuleRowEditor extends StatefulWidget {
  const _RuleRowEditor({
    super.key,
    required this.rule,
    required this.onChanged,
    required this.onRemove,
  });

  final SmartRule rule;
  final ValueChanged<SmartRule> onChanged;
  final VoidCallback onRemove;

  @override
  State<_RuleRowEditor> createState() => _RuleRowEditorState();
}

class _RuleRowEditorState extends State<_RuleRowEditor> {
  late final TextEditingController _text = TextEditingController(
    text: widget.rule is SmartTextRule
        ? (widget.rule as SmartTextRule).text
        : '',
  );
  late final TextEditingController _first = TextEditingController(
    text: _firstText(widget.rule),
  );
  late final TextEditingController _second = TextEditingController(
    text: _secondText(widget.rule),
  );

  /// The first number field: a year's start, a play count, a day count or a
  /// minimum length in minutes.
  static String _firstText(SmartRule rule) => switch (rule) {
    SmartYearRule(:final min) => min?.toString() ?? '',
    SmartPlayCountRule(:final count) => count.toString(),
    SmartLastPlayedRule(:final days) => days.toString(),
    SmartAddedRule(:final days) => days.toString(),
    SmartDurationRule(:final minSeconds) =>
      minSeconds == null ? '' : (minSeconds ~/ 60).toString(),
    _ => '',
  };

  /// The second number field: a year's end, or a maximum length in minutes.
  static String _secondText(SmartRule rule) => switch (rule) {
    SmartYearRule(:final max) => max?.toString() ?? '',
    SmartDurationRule(:final maxSeconds) =>
      maxSeconds == null ? '' : (maxSeconds ~/ 60).toString(),
    _ => '',
  };

  @override
  void dispose() {
    _text.dispose();
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  int? _parse(TextEditingController c) => int.tryParse(c.text.trim());

  /// Rebuilds the rule from the typed fields. Empty counts read as 0 (which
  /// the day and length checks then flag), empty years and lengths as open.
  void _emit(SmartRule rule) => widget.onChanged(rule);

  Widget _valueFields(BuildContext context) {
    final rule = widget.rule;
    return switch (rule) {
      SmartTextRule(:final field, :final op) => Row(
        children: [
          _Choice<SmartTextOp>(
            value: op,
            options: const [
              (SmartTextOp.is_, 'is'),
              (SmartTextOp.contains, 'contains'),
            ],
            onChanged: (next) =>
                _emit(SmartTextRule(field: field, op: next, text: _text.text)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _text,
              textCapitalization: TextCapitalization.words,
              decoration: formFieldDecoration(context, label: 'Value'),
              onChanged: (v) =>
                  _emit(SmartTextRule(field: field, op: op, text: v)),
            ),
          ),
        ],
      ),
      SmartYearRule() => Row(
        children: [
          Expanded(
            child: _NumberField(
              controller: _first,
              label: 'From year',
              maxLength: 4,
              onChanged: (_) => _emit(
                SmartYearRule(min: _parse(_first), max: _parse(_second)),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _NumberField(
              controller: _second,
              label: 'To year',
              maxLength: 4,
              onChanged: (_) => _emit(
                SmartYearRule(min: _parse(_first), max: _parse(_second)),
              ),
            ),
          ),
        ],
      ),
      SmartPlayCountRule(:final compare) => Row(
        children: [
          _Choice<SmartCompare>(
            value: compare,
            options: const [
              (SmartCompare.atLeast, 'at least'),
              (SmartCompare.atMost, 'at most'),
            ],
            onChanged: (next) => _emit(
              SmartPlayCountRule(compare: next, count: _parse(_first) ?? 0),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _NumberField(
              controller: _first,
              label: 'Plays',
              onChanged: (_) => _emit(
                SmartPlayCountRule(
                  compare: compare,
                  count: _parse(_first) ?? 0,
                ),
              ),
            ),
          ),
        ],
      ),
      SmartLastPlayedRule(:final within) => Row(
        children: [
          _Choice<bool>(
            value: within,
            options: const [(true, 'within'), (false, 'not within')],
            onChanged: (next) => _emit(
              SmartLastPlayedRule(within: next, days: _parse(_first) ?? 0),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _NumberField(
              controller: _first,
              label: 'Last N days',
              onChanged: (_) => _emit(
                SmartLastPlayedRule(within: within, days: _parse(_first) ?? 0),
              ),
            ),
          ),
        ],
      ),
      SmartAddedRule() => Row(
        children: [
          Expanded(
            child: _NumberField(
              controller: _first,
              label: 'Added within N days',
              onChanged: (_) =>
                  _emit(SmartAddedRule(days: _parse(_first) ?? 0)),
            ),
          ),
        ],
      ),
      SmartLikedRule(:final liked) => Row(
        children: [
          Expanded(
            child: Text(
              liked ? 'Liked songs' : 'Songs that are not liked',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
          Switch(
            value: liked,
            onChanged: (v) => _emit(SmartLikedRule(liked: v)),
          ),
        ],
      ),
      SmartSourceRule(:final source) => _Choice<SmartSource>(
        value: source,
        wide: true,
        options: [for (final s in SmartSource.values) (s, _sourceLabel(s))],
        onChanged: (next) => _emit(SmartSourceRule(source: next)),
      ),
      SmartDurationRule() => Row(
        children: [
          Expanded(
            child: _NumberField(
              controller: _first,
              label: 'Min minutes',
              onChanged: (_) => _emit(
                SmartDurationRule(
                  minSeconds: _minutes(_first),
                  maxSeconds: _minutes(_second),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _NumberField(
              controller: _second,
              label: 'Max minutes',
              onChanged: (_) => _emit(
                SmartDurationRule(
                  minSeconds: _minutes(_first),
                  maxSeconds: _minutes(_second),
                ),
              ),
            ),
          ),
        ],
      ),
    };
  }

  /// Minutes typed in a length field as seconds, or null when empty.
  int? _minutes(TextEditingController c) {
    final minutes = _parse(c);
    return minutes == null ? null : minutes * 60;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final kind = smartRuleKindOf(widget.rule);
    final error = smartRuleError(widget.rule);
    final fill = context.apple?.fill ?? scheme.surfaceContainerHigh;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(Corners.l),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _Choice<SmartRuleKind>(
                  value: kind,
                  wide: true,
                  label: 'Rule',
                  options: [
                    for (final k in SmartRuleKind.values) (k, _kindLabel(k)),
                  ],
                  onChanged: (next) =>
                      _emit(smartSwitchKind(widget.rule, next)),
                ),
              ),
              IconButton(
                tooltip: 'Remove rule',
                icon: const Icon(Icons.close_rounded),
                onPressed: widget.onRemove,
              ),
            ],
          ),
          const SizedBox(height: 8),
          _valueFields(context),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 4),
              child: Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

/// A dropdown for an operator, a source or a rule kind.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.wide = false,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final String? label;

  /// Takes the whole row width instead of a compact operator slot.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final field = DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      decoration: formFieldDecoration(context, label: label),
      items: [
        for (final (v, text) in options)
          DropdownMenuItem<T>(value: v, child: Text(text)),
      ],
      onChanged: (next) {
        if (next != null) onChanged(next);
      },
    );
    return wide ? field : SizedBox(width: 150, child: field);
  }
}

/// A digits-only field for years, counts, days and minutes.
class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.onChanged,
    this.maxLength,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;
  final int? maxLength;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
      ],
      decoration: formFieldDecoration(context, label: label),
      onChanged: onChanged,
    );
  }
}
