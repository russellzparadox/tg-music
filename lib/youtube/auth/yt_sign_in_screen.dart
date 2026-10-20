import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/diagnostics.dart';
import 'yt_auth.dart';
import 'yt_session.dart';

/// Google sign-in in a WebView, for YouTube Music. Opens [ytSignInUrl]. Once
/// the page reaches music.youtube.com, the cookies are read through the native
/// channel; when they hold the sign-in cookie, they are saved and the screen
/// closes with `true`. Cookies are never shown or logged.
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

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_userAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (url) {
            if (mounted) setState(() => _loading = false);
            _maybeFinish(url);
          },
          onUrlChange: (change) => _maybeFinish(change.url),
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
      )
      ..loadRequest(Uri.parse(ytSignInUrl));
  }

  /// Desktop Chrome: Google refuses sign-in in some embedded browsers.
  static const _userAgent =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/134.0.0.0 Safari/537.36';

  /// Retries a page that failed to load.
  void _retry() {
    setState(() {
      _failed = false;
      _loading = true;
    });
    unawaited(_controller.reload());
  }

  Future<void> _maybeFinish(String? url) async {
    if (_checking || url == null) return;
    final host = Uri.tryParse(url)?.host;
    if (host != 'music.youtube.com') return;
    setState(() => _checking = true);
    try {
      final cookie = await widget.session.readWebCookies();
      if (!isSignedInCookie(cookie)) return;
      final saved = await widget.session.saveCookie(cookie);
      if (!mounted) return;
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
    } catch (e) {
      Diagnostics.log('yt', 'sign-in: could not finish ($e)');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sign in to YouTube Music'),
        bottom: _loading || _checking
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: _failed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'The sign-in page could not load. Check your connection '
                      'and try again.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonal(
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : WebViewWidget(controller: _controller),
    );
  }
}
