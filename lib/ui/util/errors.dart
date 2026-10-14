import 'dart:async';

import '../../telegram/td_client.dart';

/// Turns TDLib / network errors into a sentence the user can act on.
String friendlyError(Object error) {
  if (error is TdException) return _tdMessage(error.message);
  if (error is TimeoutException) {
    return 'Telegram is taking too long to respond. Check your connection and try again.';
  }
  return 'Something went wrong. Please try again.';
}

String _tdMessage(String m) {
  final flood = RegExp(r'FLOOD_WAIT_(\d+)').firstMatch(m);
  if (flood != null) {
    return 'Too many attempts. Try again in ${flood.group(1)} seconds.';
  }
  return switch (m) {
    'PHONE_NUMBER_INVALID' =>
      "That phone number doesn't look right. Include your country code, like +1 555 123 4567.",
    'PHONE_CODE_INVALID' =>
      'That code is not correct. Check your Telegram messages and try again.',
    'PHONE_CODE_EXPIRED' => 'That code has expired. Request a new one.',
    'PASSWORD_HASH_INVALID' => 'Wrong password. Try again.',
    'PHONE_NUMBER_BANNED' => 'This phone number cannot be used with Telegram.',
    'USERNAME_NOT_OCCUPIED' ||
    'USERNAME_INVALID' =>
      'No public chat was found for that username or link.',
    _ => _humanize(m),
  };
}

String _humanize(String code) {
  final words = code.replaceAll('_', ' ').toLowerCase().trim();
  if (words.isEmpty) return 'Something went wrong. Please try again.';
  return '${words[0].toUpperCase()}${words.substring(1)}.';
}
