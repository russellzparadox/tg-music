import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/data/countries.dart';
import '../../state/providers.dart';
import '../../state/sources_providers.dart';
import '../../telegram/auth_service.dart';
import '../login/country_picker.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../widgets/brand_mark.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/connection_notice.dart';
import '../widgets/form_field_style.dart';
import 'proxy_settings_screen.dart';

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
  late Country _country;
  bool _busy = false;
  bool _obscure = true;
  bool _editPhone = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _country = defaultCountry(
      WidgetsBinding.instance.platformDispatcher.locale.countryCode,
    );
  }

  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.runtimeType != widget.state.runtimeType) {
      _code.clear();
      _password.clear();
      _error = null;
      _editPhone = false;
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

  /// A full number pasted or typed with a leading "+" moves its country into
  /// the selector and leaves only the national digits in the field.
  void _onPhoneChanged(String text) {
    final parts = parseInternationalNumber(text, complete: false);
    if (parts == null) return;
    _phone.value = TextEditingValue(
      text: parts.national,
      selection: TextSelection.collapsed(offset: parts.national.length),
    );
    setState(() => _country = parts.country);
  }

  Future<void> _pickCountry() async {
    final picked = await showCountryPicker(context, selected: _country);
    if (picked != null && mounted) setState(() => _country = picked);
  }

  void _submitPhone() {
    final raw = _phone.text.trim();
    var country = _country;
    var national = raw;
    if (raw.startsWith('+')) {
      final parts = parseInternationalNumber(raw);
      if (parts == null) {
        setState(
          () => _error = 'Enter the full number with its country code, like +98 912 123 4567.',
        );
        return;
      }
      country = parts.country;
      national = parts.national;
    }
    if (national.replaceAll(RegExp(r'\D'), '').length < 4) {
      setState(() => _error = 'Enter a valid phone number.');
      return;
    }
    setState(() {
      _country = country;
      _error = null;
    });
    final number = buildSubmittedPhone(country.dialCode, national);
    _run(() async {
      await _auth.submitPhone(number);
      if (mounted) setState(() => _editPhone = false);
    });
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
      AuthWaitCode() when _editPhone => (
        'Change the number',
        'Enter the phone number to send the code to.',
        _phoneFields(),
      ),
      AuthWaitCode(:final phoneNumber, :final codeTypeDescription) => (
        'Enter the code',
        'We sent a code via $codeTypeDescription to $phoneNumber.',
        _codeFields(),
      ),
      AuthWaitPassword(:final hint) => (
        'Two-step verification',
        'Your account is protected with a password.',
        _passwordFields(hint),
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

    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        // The login is the root while Telegram is on: give a way out.
        leadingWidth: Navigator.canPop(context) ? null : 104,
        leading: Navigator.canPop(context)
            ? null
            : TextButton(
                key: const ValueKey('login-not-now'),
                onPressed: () =>
                    ref.read(telegramEnabledProvider.notifier).set(false),
                child: const Text('Not now'),
              ),
        actions: [
          TextButton(
            key: const ValueKey('login-proxy'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ProxySettingsScreen(),
              ),
            ),
            child: const Text('Proxy'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Center(
                  child: AnimatedSize(
                    duration: reduceMotion(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    child: BrandMark(size: keyboardOpen ? 72 : 144),
                  ),
                ),
                SizedBox(height: keyboardOpen ? 12 : 24),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                const ConnectionNotice(),
                body,
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(Corners.l),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            color: theme.colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _error!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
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
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 128,
            child: InkWell(
              borderRadius: BorderRadius.circular(Corners.lg),
              onTap: _busy ? null : _pickCountry,
              child: InputDecorator(
                decoration: formFieldDecoration(
                  context,
                  label: 'Country',
                  suffix: const Icon(Icons.arrow_drop_down),
                ),
                child: Text(
                  '${_country.flag} +${_country.dialCode}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+]')),
              ],
              autofillHints: const [AutofillHints.telephoneNumber],
              textInputAction: TextInputAction.done,
              onChanged: _onPhoneChanged,
              onSubmitted: (_) => _submitPhone(),
              decoration: formFieldDecoration(
                context,
                label: 'Phone number',
                hint: '555 123 4567',
                helper: 'Paste a +number to set the country',
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _busy ? null : _submitPhone,
        child: _busy ? const _Spinner() : const Text('Continue'),
      ),
      if (_editPhone) ...[
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : () => setState(() => _editPhone = false),
          child: const Text('Cancel'),
        ),
      ],
    ],
  );

  Widget _codeFields() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        // Distinct keys so Flutter builds a fresh field (and keyboard config)
        // when the login step changes, instead of reusing the previous one.
        key: const ValueKey('login-code'),
        autofocus: true,
        controller: _code,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submitCode(),
        decoration: formFieldDecoration(
          context,
          label: 'Login code',
        ).copyWith(prefixIcon: const Icon(Icons.pin_outlined)),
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
      TextButton(
        key: const ValueKey('login-change-number'),
        onPressed: _busy ? null : () => setState(() => _editPhone = true),
        child: const Text('Wrong number? Change it'),
      ),
    ],
  );

  Widget _passwordFields(String hint) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        key: const ValueKey('login-password'),
        autofocus: true,
        controller: _password,
        keyboardType: TextInputType.text,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: const [AutofillHints.password],
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submitPassword(),
        decoration: formFieldDecoration(
          context,
          label: 'Password',
          helper: hint.isEmpty ? null : 'Hint: $hint',
          suffix: IconButton(
            tooltip: _obscure ? 'Show password' : 'Hide password',
            icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ).copyWith(prefixIcon: const Icon(Icons.lock_outline)),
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
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: link));
          if (!mounted) return;
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Link copied')));
        },
        icon: const Icon(Icons.copy),
        label: const Text('Copy link'),
      ),
      const SizedBox(height: 16),
      const Center(child: ExpressiveLoader(size: 40)),
    ],
  );
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => ExpressiveLoader(
    size: 20,
    color: Theme.of(context).colorScheme.onPrimary,
  );
}
