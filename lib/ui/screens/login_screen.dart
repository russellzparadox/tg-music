import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../telegram/auth_service.dart';
import '../util/errors.dart';

/// Phone, code, 2FA password and other-device login. One widget for every
/// login step; the step comes from [state].
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, required this.state});

  final AuthState state;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.runtimeType != widget.state.runtimeType) {
      _code.clear();
      _password.clear();
      _error = null;
    }
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  AuthService get _auth => ref.read(authServiceProvider);

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submitPhone() {
    final phone = _phone.text.replaceAll(RegExp(r'[\s\-()]'), '');
    if (!phone.startsWith('+') || phone.length < 8) {
      setState(() => _error =
          'Start with + and your country code, like +1 555 123 4567.');
      return;
    }
    _run(() => _auth.submitPhone(phone));
  }

  void _submitCode() {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    _run(() => _auth.submitCode(code));
  }

  void _submitPassword() {
    if (_password.text.isEmpty) return;
    _run(() => _auth.submitPassword(_password.text));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state;

    final (String title, String subtitle, Widget body) = switch (state) {
      AuthWaitCode(:final phoneNumber, :final codeTypeDescription) => (
          'Enter the code',
          'We sent a code via $codeTypeDescription to $phoneNumber.',
          _codeFields(),
        ),
      AuthWaitPassword(:final hint) => (
          'Two-step verification',
          hint.isEmpty
              ? 'Your account is protected with a password.'
              : 'Your account is protected with a password. Hint: $hint',
          _passwordFields(),
        ),
      AuthWaitOtherDevice(:final link) => (
          'Confirm on another device',
          'Telegram sent a login request to your other devices. Open this link '
              'on a device where you are signed in, or confirm there.',
          _otherDevice(link),
        ),
      _ => (
          'Sign in to Telegram',
          'Enter your phone number with the country code.',
          _phoneFields(),
        ),
    };

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Icon(Icons.send_rounded, size: 48, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text(title, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                body,
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _phoneFields() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitPhone(),
            decoration: const InputDecoration(
              labelText: 'Phone number',
              hintText: '+1 555 123 4567',
              helperText: 'Include your country code, e.g. +44 or +98',
              prefixIcon: Icon(Icons.phone_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submitPhone,
            child: _busy ? const _Spinner() : const Text('Continue'),
          ),
        ],
      );

  Widget _codeFields() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitCode(),
            decoration: const InputDecoration(
              labelText: 'Login code',
              prefixIcon: Icon(Icons.pin_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submitCode,
            child: _busy ? const _Spinner() : const Text('Verify'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _busy ? null : () => _run(() => _auth.resendCode()),
            child: const Text('Resend code'),
          ),
        ],
      );

  Widget _passwordFields() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _password,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitPassword(),
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submitPassword,
            child: _busy ? const _Spinner() : const Text('Sign in'),
          ),
        ],
      );

  Widget _otherDevice(String link) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card.filled(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(link),
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: link)),
            icon: const Icon(Icons.copy),
            label: const Text('Copy link'),
          ),
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
        ],
      );
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2.5),
      );
}
