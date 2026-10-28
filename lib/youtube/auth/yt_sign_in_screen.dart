import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/diagnostics.dart';
import 'yt_auth.dart';
import 'yt_session.dart';

/// Google sign-in in a WebView, for YouTube Music. Opens [ytSignInUrl] with the
/// WebView's own user agent (a forged one makes Google refuse sign-in). Once
/// the page reaches music.youtube.com, the cookies are read through the native
/// channel; when they hold the sign-in cookie, they are saved and the screen
/// closes with `true`. If Google refuses, the user can retry or paste a cookie
/// copied from a desktop browser. Cookies are never shown or logged.
class YtSignInScreen extends StatefulWidget {
  const YtSignInScreen({super.key, required this.session});

  final YtSession session;

  @override
  State<YtSignInScreen> createState() => _YtSignInScreenState();
}

class _YtSignInScreenState extends State<YtSignInScreen> {
  late final WebViewController _controller;
  bool _loading = true;
  bool _checking = false;
  bool _failed = false;
  bool _blocked = false;
  bool _notSignedIn = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) => isAllowedSignInNavigation(req.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (url) {
            if (mounted) setState(() => _loading = false);
            _onUrl(url);
          },
          onUrlChange: (change) => _onUrl(change.url),
          onWebResourceError: (error) {
            // Only the main page matters; sub-resources may fail harmlessly.
            if (error.isForMainFrame ?? false) {
              Diagnostics.log('yt', 'sign-in page failed to load');
              if (mounted) {
                setState(() {
                  _loading = false;
                  _failed = true;
                });
              }
            }
          },
        ),
      );
    unawaited(_start());
  }

  /// Starts from a clean WebView so an earlier refusal is not remembered.
  Future<void> _start() async {
    try {
      await WebViewCookieManager().clearCookies();
      await _controller.clearCache();
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: WebView not cleared (${e.runtimeType})');
    }
    if (!mounted) return;
    await _controller.loadRequest(Uri.parse(ytSignInUrl));
  }

  /// Retries a page that failed to load, or restarts after a refusal.
  void _retry() {
    setState(() {
      _failed = false;
      _blocked = false;
      _notSignedIn = false;
      _loading = true;
    });
    unawaited(_start());
  }

  void _onUrl(String? url) {
    if (isGoogleRejectionUrl(url)) {
      if (Uri.tryParse(url ?? '')?.path case final path?) {
        Diagnostics.log('yt', 'sign-in: Google refused ($path)');
      }
      if (mounted && !_blocked) setState(() => _blocked = true);
      return;
    }
    unawaited(_maybeFinish(url));
  }

  Future<void> _maybeFinish(String? url) async {
    if (_checking || !isYtMusicUrl(url)) return;
    setState(() => _checking = true);
    try {
      var cookie = '';
      for (var i = 0; i < 10; i++) {
        // Cookies can land a moment after the page finishes: up to ~5 s.
        cookie = await widget.session.readWebCookies();
        if (isSignedInCookie(cookie)) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
      }
      if (!isSignedInCookie(cookie)) {
        Diagnostics.log('yt', 'sign-in: no sign-in cookie yet');
        // On music.youtube.com without a sign-in cookie, say what to do next.
        if (mounted) setState(() => _notSignedIn = true);
        return;
      }
      await _save(cookie);
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: could not finish (${e.runtimeType})');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<bool> _save(String cookie) async {
    final saved = await widget.session.saveCookie(cookie);
    if (!mounted) return saved;
    if (saved) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Could not save your sign-in. Try again.'),
        ),
      );
    }
    return saved;
  }

  Future<void> _pasteCookie() async {
    final cookie = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const YtCookieEntryScreen()),
    );
    if (cookie == null || !mounted) return;
    await _save(cookie);
  }

  Widget _panel(String message, List<Widget> actions) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 16),
            ...actions,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_blocked) {
      body = _panel(
        "Google didn't allow sign-in from this screen. This sometimes "
        'happens with in-app sign-in, VPNs or new devices.',
        [
          FilledButton(onPressed: _retry, child: const Text('Try again')),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _pasteCookie,
            child: const Text('Sign in with a cookie'),
          ),
        ],
      );
    } else if (_failed) {
      body = _panel(
        'The sign-in page could not load. Check your connection and try '
        'again. If Google is blocked on your network, turn on a VPN. The '
        "app's Telegram proxy does not apply to YouTube sign-in.",
        [FilledButton.tonal(onPressed: _retry, child: const Text('Retry'))],
      );
    } else {
      body = WebViewWidget(controller: _controller);
    }
    final busy = _loading || _checking;
    final navigator = Navigator.of(context);
    return PopScope(
      // Back goes to the previous page inside Google's sign-in first.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _controller.canGoBack()) {
          await _controller.goBack();
        } else {
          navigator.pop(false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Sign in to YouTube Music'),
          // Always reserve the 2 px so the page does not jump on navigation.
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: Opacity(
              opacity: busy ? 1 : 0,
              child: const LinearProgressIndicator(minHeight: 2),
            ),
          ),
        ),
        body: Column(
          children: [
            if (_notSignedIn)
              MaterialBanner(
                content: const Text(
                  'Not signed in yet. Tap Sign in at the top of the page.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _notSignedIn = false),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// Paste a `Cookie` header copied from a desktop browser. Pops the cleaned
/// cookie when it holds a sign-in cookie; the value is never logged.
class YtCookieEntryScreen extends StatefulWidget {
  const YtCookieEntryScreen({super.key});

  @override
  State<YtCookieEntryScreen> createState() => _YtCookieEntryScreenState();
}

class _YtCookieEntryScreenState extends State<YtCookieEntryScreen> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final cookie = normalizePastedCookie(_text.text);
    if (!isSignedInCookie(cookie)) {
      setState(() {
        _error =
            'That does not look like a signed-in YouTube Music cookie. It '
            'must contain SAPISID or __Secure-3PAPISID.';
      });
      return;
    }
    Navigator.of(context).pop(cookie);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sign in with a cookie')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'On a desktop browser signed in to music.youtube.com, open '
            'DevTools, go to Network, pick any music.youtube.com request and '
            'copy the "cookie" request header. Paste it here.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            minLines: 4,
            maxLines: 8,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Cookie',
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _submit, child: const Text('Sign in')),
        ],
      ),
    );
  }
}
