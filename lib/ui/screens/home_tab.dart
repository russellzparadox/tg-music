import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/message_view.dart';

/// Home tab: quick picks and listening sections. Stub until the Home sections
/// package fills it in; it only holds the layout slot in the bottom bar.
class HomeTab extends ConsumerWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const MessageView(
      icon: Icons.home_outlined,
      title: 'Nothing here yet',
    );
  }
}
