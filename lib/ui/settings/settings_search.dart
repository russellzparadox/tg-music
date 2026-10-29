import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../support/support_screen.dart';
import '../screens/backup_screen.dart';
import '../screens/chat_picker_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/diagnostics_screen.dart';
import '../screens/equalizer_screen.dart';
import '../screens/history_screen.dart';
import '../screens/lyrics_sources_screen.dart';
import '../screens/proxy_settings_screen.dart';
import '../screens/recycle_bin_screen.dart';
import '../screens/source_pages.dart';
import '../screens/stats_screen.dart';
import '../screens/storage_screen.dart';
import '../theme/apple_style.dart';
import '../widgets/apple_list.dart';
import 'settings_index.dart';

/// How long a row stays highlighted after a search result reveals it.
const Duration kSettingsHighlightDuration = Duration(milliseconds: 1400);

/// Lower-cases and folds the text for matching: Arabic yeh and kaf become the
/// Persian letters, Persian and Arabic digits become Latin ones, and zero
/// width joiners, tatweel and Arabic vowel marks are dropped.
String normalizeSettingsText(String input) {
  final out = StringBuffer();
  for (final unit in input.runes) {
    if (unit == 0x200C ||
        unit == 0x200D ||
        unit == 0x0640 ||
        (unit >= 0x064B && unit <= 0x065F)) {
      continue;
    }
    if (unit >= 0x06F0 && unit <= 0x06F9) {
      out.writeCharCode(0x30 + unit - 0x06F0);
      continue;
    }
    if (unit >= 0x0660 && unit <= 0x0669) {
      out.writeCharCode(0x30 + unit - 0x0660);
      continue;
    }
    out.writeCharCode(switch (unit) {
      0x064A || 0x0649 => 0x06CC,
      0x0643 => 0x06A9,
      _ => unit,
    });
  }
  return out.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Score of [entry] for [tokens] (already normalized), or -1 when some token
/// is found in none of its fields. A token in the title counts more than one
/// in the subtitle, section or keywords.
int _scoreEntry(SettingsEntry entry, List<String> tokens) {
  final title = normalizeSettingsText(entry.title);
  final rest = normalizeSettingsText(
    [entry.subtitle ?? '', entry.section, ...entry.keywords].join(' '),
  );
  var total = 0;
  for (final token in tokens) {
    if (title.contains(token)) {
      total += title.startsWith(token) ? 4 : 3;
    } else if (rest.contains(token)) {
      total += 1;
    } else {
      return -1;
    }
  }
  if (title == tokens.join(' ')) total += 5;
  return total;
}

/// Entries matching every word of [query], best matches first and index order
/// among equals. [available] drops entries whose row is not on screen.
List<SettingsEntry> searchSettings(
  String query, {
  Iterable<SettingsEntry> entries = kSettingsIndex,
  bool Function(SettingsEntry entry)? available,
}) {
  final tokens = normalizeSettingsText(query)
      .split(' ')
      .where((t) => t.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return const [];
  final hits = <({int score, int order, SettingsEntry entry})>[];
  var order = 0;
  for (final entry in entries) {
    order++;
    if (available != null && !available(entry)) continue;
    final score = _scoreEntry(entry, tokens);
    if (score > 0) hits.add((score: score, order: order, entry: entry));
  }
  hits.sort(
    (a, b) => a.score != b.score
        ? b.score.compareTo(a.score)
        : a.order.compareTo(b.order),
  );
  return [for (final hit in hits) hit.entry];
}

/// The sub-page a [SettingsPage] stands for.
Widget settingsPageScreen(SettingsPage page) => switch (page) {
  SettingsPage.equalizer => const EqualizerScreen(),
  SettingsPage.storage => const StorageScreen(),
  SettingsPage.chatPicker => const ChatPickerScreen(),
  SettingsPage.syncedChats => const ChatsScreen(),
  SettingsPage.proxy => const ProxySettingsScreen(),
  SettingsPage.telegramConnect => const TelegramConnectScreen(),
  SettingsPage.device => const DeviceMusicSettingsScreen(),
  SettingsPage.youtube => const YouTubeSettingsScreen(),
  SettingsPage.history => const HistoryScreen(),
  SettingsPage.stats => const StatsScreen(),
  SettingsPage.lyricsSources => const LyricsSourcesScreen(),
  SettingsPage.recycleBin => const RecycleBinScreen(),
  SettingsPage.backup => const BackupScreen(),
  SettingsPage.diagnostics => const DiagnosticsScreen(),
  SettingsPage.support => const SupportScreen(),
};

/// Wraps one Settings row. Its id is what search results scroll to; when the
/// id is set in [highlight] the row flashes a tint that fades out.
class SettingsAnchor extends StatefulWidget {
  const SettingsAnchor({
    super.key,
    required this.id,
    required this.highlight,
    required this.child,
  });

  final String id;
  final ValueListenable<String?> highlight;
  final Widget child;

  @override
  State<SettingsAnchor> createState() => _SettingsAnchorState();
}

class _SettingsAnchorState extends State<SettingsAnchor>
    with SingleTickerProviderStateMixin {
  // Starts at 1 (the fade is over), so nothing is tinted until asked.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: kSettingsHighlightDuration,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    widget.highlight.addListener(_onHighlight);
  }

  @override
  void didUpdateWidget(SettingsAnchor old) {
    super.didUpdateWidget(old);
    if (old.highlight != widget.highlight) {
      old.highlight.removeListener(_onHighlight);
      widget.highlight.addListener(_onHighlight);
    }
  }

  @override
  void dispose() {
    widget.highlight.removeListener(_onHighlight);
    _fade.dispose();
    super.dispose();
  }

  void _onHighlight() {
    if (widget.highlight.value == widget.id) _fade.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final tint = Theme.of(context).colorScheme.primary;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _fade,
              builder: (_, _) => ColoredBox(
                color: tint.withValues(alpha: 0.18 * (1 - _fade.value)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The search results that replace the Settings groups while a query is
/// typed. Tapping one calls [onOpen] with its entry.
class SettingsSearchResults extends StatelessWidget {
  const SettingsSearchResults({
    super.key,
    required this.query,
    required this.matches,
    required this.onOpen,
  });

  final String query;
  final List<SettingsEntry> matches;
  final ValueChanged<SettingsEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (matches.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
        child: Text(
          'No settings match "$query"',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final chev = context.isApple ? const AppleChevron() : null;
    return AppleGroup(
      separatorInset: 16,
      children: [
        for (final entry in matches)
          ListTile(
            title: Text(entry.title),
            subtitle: Text(
              entry.subtitle == null
                  ? entry.section
                  : '${entry.section} · ${entry.subtitle}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: chev,
            onTap: () => onOpen(entry),
          ),
      ],
    );
  }
}
