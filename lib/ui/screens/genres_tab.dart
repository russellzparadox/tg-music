import 'package:flutter/material.dart';

import '../../core/models/library_query.dart';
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
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SizedBox(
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
          child: GroupsTab(key: ValueKey(_field), field: _field),
        ),
      ],
    );
  }
}
