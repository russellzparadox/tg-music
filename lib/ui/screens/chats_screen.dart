import 'package:flutter/material.dart';

import 'chats_tab.dart';

/// Source chats, opened from the Chats row in Settings. Wraps the same body the
/// bottom bar used to show, so the chats list behaves exactly as before.
class ChatsScreen extends StatelessWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chats')),
      body: const ChatsTab(),
    );
  }
}
