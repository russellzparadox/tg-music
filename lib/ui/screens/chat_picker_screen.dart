import 'dart:async';

import '../../core/text.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/tg_chat.dart';
import '../../state/providers.dart';
import '../../state/sources_providers.dart';
import '../theme/apple_style.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/form_field_style.dart';
import '../widgets/message_view.dart';
import '../widgets/oneui_dialog.dart';

/// Picks the Telegram chats that music is pulled from. Shown on first run
/// (onboarding) and from Settings.
class ChatPickerScreen extends ConsumerStatefulWidget {
  const ChatPickerScreen({super.key, this.onboarding = false});

  final bool onboarding;

  @override
  ConsumerState<ChatPickerScreen> createState() => _ChatPickerScreenState();
}

/// A row in the picker: a loaded chat, a chat added by username, or a
/// source chat that is not in the loaded list.
class _Entry {
  const _Entry({
    required this.id,
    required this.title,
    this.kind,
    this.photoPath,
    this.archived = false,
  });

  factory _Entry.fromChat(TgChat chat) => _Entry(
    id: chat.id,
    title: chat.title,
    kind: chat.kind,
    photoPath: chat.photoPath,
    archived: chat.archived,
  );

  final int id;
  final String title;
  final TgChatKind? kind;
  final String? photoPath;
  final bool archived;
}

class _ChatPickerScreenState extends ConsumerState<ChatPickerScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();

  /// Null until the existing sources have loaded.
  Set<int>? _selected;
  Set<int> _initial = {};
  final Map<int, String> _sourceTitles = {};
  final Map<int, _Entry> _added = {};
  bool _busy = false;
  bool _loadingMore = false;
  bool _allLoaded = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadSources();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadChats());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadSources() async {
    try {
      final sources = await ref.read(sourceChatsProvider.future);
      if (!mounted) return;
      setState(() {
        _initial = sources.map((s) => s.chatId).toSet();
        _selected = {..._initial};
        _sourceTitles
          ..clear()
          ..addAll({for (final s in sources) s.chatId: s.title});
      });
    } catch (_) {
      if (mounted) setState(() => _selected = {});
    }
  }

  Future<void> _loadChats() async {
    if (_loadingMore) return;
    setState(() {
      _loadingMore = true;
      _loadError = null;
    });
    try {
      await ref.read(chatServiceProvider).loadChats();
      // One call loads every page of the main list and the archive.
      _allLoaded = true;
    } catch (e) {
      if (mounted) setState(() => _loadError = friendlyError(e));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (!_allLoaded && _scroll.position.extentAfter < 400) _loadChats();
  }

  void _toggle(int id) {
    final next = {...?_selected};
    if (!next.remove(id)) next.add(id);
    setState(() => _selected = next);
  }

  bool get _hasChanges {
    final selected = _selected;
    if (selected == null) return false;
    return selected.length != _initial.length ||
        !selected.containsAll(_initial);
  }

  List<_Entry> _entries(List<TgChat> chats) {
    final byId = <int, _Entry>{for (final c in chats) c.id: _Entry.fromChat(c)};
    for (final e in _added.values) {
      byId.putIfAbsent(e.id, () => e);
    }
    for (final id in _selected ?? const <int>{}) {
      byId.putIfAbsent(
        id,
        () => _Entry(id: id, title: _sourceTitles[id] ?? 'Chat $id'),
      );
    }
    return byId.values.toList();
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _addByUsername() async {
    final text = await showAppDialog<String>(
      context: context,
      builder: (_) => const _AddChatDialog(),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      final chat = await ref
          .read(chatServiceProvider)
          .findPublicChat(text.trim());
      if (!mounted) return;
      if (chat == null) {
        _snack('No public chat found for "${text.trim()}"');
        return;
      }
      setState(() {
        _added[chat.id] = _Entry.fromChat(chat);
        _selected = {...?_selected, chat.id};
      });
    } catch (e) {
      _snack(friendlyError(e));
    }
  }

  /// Onboarding only: open the library without choosing a chat now.
  Future<void> _skip() async {
    final nav = Navigator.of(context);
    await ref.read(chatPickerSkippedProvider.notifier).set(true);
    if (mounted && nav.canPop()) nav.pop();
  }

  Future<void> _save() async {
    final selected = _selected;
    if (selected == null) return;
    final titles = {
      for (final e in _entries(ref.read(chatsProvider).value ?? const []))
        e.id: e.title,
    };
    final toAdd = selected.difference(_initial);
    final toRemove = _initial.difference(selected);
    // Read everything needed from ref before any await: the widget may be
    // disposed mid-save when the root gate switches to Home.
    final repo = ref.read(repositoryProvider);
    final sync = ref.read(syncServiceProvider);

    setState(() => _busy = true);
    try {
      for (final id in toAdd) {
        await repo.addSourceChat(id, titles[id] ?? 'Chat $id');
      }
      for (final id in toRemove) {
        await repo.removeSourceChat(id);
      }
      // Sync only the chats that were added; Home shows its progress.
      if (toAdd.isNotEmpty) {
        unawaited(sync.syncChats(toAdd).catchError((Object e) {}));
      }
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chats = ref.watch(chatsProvider);
    final entries = _entries(chats.value ?? const []);
    final query = _search.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? entries
        : entries.where((e) => e.title.toLowerCase().contains(query)).toList();
    final selected = _selected;
    final canSave =
        selected != null &&
        !_busy &&
        _hasChanges &&
        (!widget.onboarding || selected.isNotEmpty);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.onboarding,
        title: Text(
          widget.onboarding ? 'Choose music sources' : 'Music sources',
        ),
        actions: [
          if (widget.onboarding)
            TextButton(
              key: const ValueKey('chat-picker-skip'),
              onPressed: _busy ? null : _skip,
              child: const Text('Skip for now'),
            ),
          TextButton.icon(
            key: const ValueKey('chat-picker-add'),
            onPressed: _addByUsername,
            icon: const Icon(Icons.add),
            label: const Text('Add'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Pick the chats and channels to import audio from. Only audio files are imported.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                if (context.isApple)
                  AppleSearchField(
                    controller: _search,
                    placeholder: 'Search chats',
                    margin: EdgeInsets.zero,
                    onChanged: (_) => setState(() {}),
                  )
                else
                  SearchBar(
                    controller: _search,
                    hintText: 'Search chats',
                    leading: const Icon(Icons.search),
                    onChanged: (_) => setState(() {}),
                  ),
              ],
            ),
          ),
          Expanded(child: _body(chats, visible, selected)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: FilledButton(
            onPressed: canSave ? _save : null,
            child: _busy
                ? ExpressiveLoader(
                    size: 20,
                    color: Theme.of(context).colorScheme.onPrimary,
                  )
                : Text(widget.onboarding ? 'Start listening' : 'Save'),
          ),
        ),
      ),
    );
  }

  Widget _body(
    AsyncValue<List<TgChat>> chats,
    List<_Entry> visible,
    Set<int>? selected,
  ) {
    if (selected == null) {
      return const Center(child: ExpressiveLoader(size: 56));
    }
    if (visible.isEmpty) {
      if (chats.hasError || _loadError != null) {
        return MessageView(
          icon: Icons.error_outline,
          title: 'Could not load your chats',
          message: _loadError ?? friendlyError(chats.error!),
          action: OutlinedButton.icon(
            onPressed: _loadChats,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        );
      }
      if (!chats.hasValue) {
        return const Center(child: ExpressiveLoader(size: 56));
      }
      return MessageView(
        icon: Icons.forum_outlined,
        title: _search.text.trim().isEmpty
            ? 'No chats yet'
            : 'No matching chats',
        message: 'Add a public chat with Add above.',
      );
    }

    return ListView.builder(
      controller: _scroll,
      itemCount: visible.length + 1,
      itemBuilder: (context, i) {
        if (i == visible.length) {
          // Every chat arrives in one load, so there is no "load more".
          if (!_loadingMore) return const SizedBox(height: 24);
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: ExpressiveLoader(size: 24)),
          );
        }
        final entry = visible[i];
        final checked = selected.contains(entry.id);
        return CheckboxListTile(
          key: ValueKey(entry.id),
          value: checked,
          onChanged: (_) => _toggle(entry.id),
          controlAffinity: ListTileControlAffinity.trailing,
          secondary: _ChatAvatar(entry: entry),
          title: Text(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: _KindLabel(kind: entry.kind, archived: entry.archived),
        );
      },
    );
  }
}

class _ChatAvatar extends StatelessWidget {
  const _ChatAvatar({required this.entry});

  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = entry.title.trim();
    final initial = initialOf(title);
    final photo = entry.photoPath;
    return CircleAvatar(
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
      foregroundImage: photo == null || photo.isEmpty
          ? null
          : FileImage(File(photo)),
      child: Text(initial),
    );
  }
}

class _KindLabel extends StatelessWidget {
  const _KindLabel({required this.kind, this.archived = false});

  final TgChatKind? kind;
  final bool archived;

  @override
  Widget build(BuildContext context) {
    final (icon, label) = switch (kind) {
      TgChatKind.private => (Icons.person_outline, 'Private chat'),
      TgChatKind.group => (Icons.group_outlined, 'Group'),
      TgChatKind.supergroup => (Icons.groups_outlined, 'Supergroup'),
      TgChatKind.channel => (Icons.campaign_outlined, 'Channel'),
      TgChatKind.secret => (Icons.lock_outline, 'Secret chat'),
      null => (Icons.tag, 'Chat'),
    };
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: color)),
        if (archived) ...[
          const SizedBox(width: 12),
          Icon(Icons.archive_outlined, size: 16, color: color),
          const SizedBox(width: 6),
          Text('Archived', style: TextStyle(color: color)),
        ],
      ],
    );
  }
}

class _AddChatDialog extends StatefulWidget {
  const _AddChatDialog();

  @override
  State<_AddChatDialog> createState() => _AddChatDialogState();
}

class _AddChatDialogState extends State<_AddChatDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add a chat'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onSubmitted: (v) => Navigator.of(context).pop(v),
        decoration: formFieldDecoration(
          context,
          label: '@username or t.me link',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Find'),
        ),
      ],
    );
  }
}
