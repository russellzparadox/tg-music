import 'package:flutter/material.dart';

import '../../core/models/library_query.dart';
import '../theme/apple_style.dart';
import '../widgets/apple_list.dart';
import 'groups_tab.dart';

/// Genres, or Years when the segmented toggle says so.
class GenresTab extends StatefulWidget {
  const GenresTab({super.key});

  @override
  State<GenresTab> createState() => _GenresTabState();
}

class _GenresTabState extends State<GenresTab> {
  GroupField _field = GroupField.genre;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 4 + context.appleTopInset, 16, 8),
          child: context.isApple
              ? AppleSegmented<GroupField>(
                  value: _field,
                  options: const [
                    (GroupField.genre, 'Genres'),
                    (GroupField.year, 'Years'),
                  ],
                  onChanged: (f) => setState(() => _field = f),
                )
              : SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<GroupField>(
                    segments: const [
                      ButtonSegment(
                        value: GroupField.genre,
                        label: Text('Genres'),
                        icon: Icon(Icons.category_outlined),
                      ),
                      ButtonSegment(
                        value: GroupField.year,
                        label: Text('Years'),
                        icon: Icon(Icons.calendar_today_outlined),
                      ),
                    ],
                    selected: {_field},
                    onSelectionChanged: (s) => setState(() => _field = s.first),
                  ),
                ),
        ),
        Expanded(
          // The toggle above already cleared the floating header.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: GroupsTab(key: ValueKey(_field), field: _field),
          ),
        ),
      ],
    );
  }
}
