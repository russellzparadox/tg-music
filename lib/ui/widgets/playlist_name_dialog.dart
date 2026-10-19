import 'package:flutter/material.dart';

import '../theme/expressive_shapes.dart';
import 'oneui_dialog.dart';

/// Longest playlist name accepted by the dialog.
const int kPlaylistNameMax = 60;

/// Asks for a playlist name. Returns the trimmed name, or null on cancel.
///
/// [takenNames] are the other playlists' names. An exact (case-insensitive)
/// match only shows a warning; the user may still save the duplicate.
Future<String?> showPlaylistNameDialog(
  BuildContext context, {
  String? initialName,
  Iterable<String> takenNames = const [],
}) {
  return showAppDialog<String>(
    context: context,
    builder: (_) => _PlaylistNameDialog(
      initialName: initialName,
      takenNames: takenNames.toList(),
    ),
  );
}

/// Confirms deleting a playlist. Returns true only when the user confirms.
Future<bool> confirmDeletePlaylist(BuildContext context, String name) async {
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        title: const Text('Delete playlist?'),
        content: Text(
          '"$name" will be removed. Your songs stay in the library.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({this.initialName, required this.takenNames});

  final String? initialName;
  final List<String> takenNames;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _clean => _controller.text.trim();

  bool get _isDuplicate {
    final lower = _clean.toLowerCase();
    if (lower.isEmpty || lower == widget.initialName?.trim().toLowerCase()) {
      return false;
    }
    return widget.takenNames.any((n) => n.trim().toLowerCase() == lower);
  }

  void _submit() {
    if (_clean.isEmpty) return;
    Navigator.of(context).pop(_clean);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canSave = _clean.isNotEmpty;
    final renaming = widget.initialName != null;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(Corners.lg),
      borderSide: BorderSide.none,
    );

    return AlertDialog(
      title: Text(renaming ? 'Rename playlist' : 'New playlist'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: kPlaylistNameMax,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'Name',
          filled: true,
          fillColor: theme.colorScheme.surfaceContainerHighest,
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          helperText: _isDuplicate
              ? 'A playlist with this name already exists'
              : null,
          helperStyle: TextStyle(color: theme.colorScheme.error),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canSave ? _submit : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
