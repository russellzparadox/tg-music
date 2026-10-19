import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/telegram/proxy_link.dart';

void main() {
  group('proxy links', () {
    test('t.me/proxy is an MTProto proxy', () {
      final spec = parseProxyLink(
        'https://t.me/proxy?server=1.2.3.4&port=443&secret=ee00aa',
      );
      expect(spec.kind, ProxyKind.mtproto);
      expect(spec.server, '1.2.3.4');
      expect(spec.port, 443);
      expect(spec.secret, 'ee00aa');
    });

    test('tg://proxy is an MTProto proxy', () {
      final spec = parseProxyLink(
        'tg://proxy?server=proxy.example&port=8443&secret=abc',
      );
      expect(spec.kind, ProxyKind.mtproto);
      expect(spec.server, 'proxy.example');
      expect(spec.port, 8443);
      expect(spec.secret, 'abc');
    });

    test('telegram.me and http forms are accepted too', () {
      expect(
        parseProxyLink('http://telegram.me/proxy?server=h&port=1&secret=s')
            .kind,
        ProxyKind.mtproto,
      );
      expect(
        parseProxyLink('https://telegram.dog/proxy?server=h&port=1&secret=s')
            .kind,
        ProxyKind.mtproto,
      );
    });

    test('t.me/socks is a SOCKS5 proxy with optional user and password', () {
      final spec = parseProxyLink(
        'https://t.me/socks?server=10.0.0.1&port=1080&user=ann&pass=s3cret',
      );
      expect(spec.kind, ProxyKind.socks5);
      expect(spec.server, '10.0.0.1');
      expect(spec.port, 1080);
      expect(spec.username, 'ann');
      expect(spec.password, 's3cret');
      expect(spec.secret, '');
    });

    test('tg://socks without credentials', () {
      final spec = parseProxyLink('tg://socks?server=10.0.0.2&port=1080');
      expect(spec.kind, ProxyKind.socks5);
      expect(spec.username, '');
      expect(spec.password, '');
    });

    test('surrounding spaces are ignored', () {
      final spec = parseProxyLink('  tg://socks?server=h&port=9  ');
      expect(spec.server, 'h');
      expect(spec.port, 9);
    });
  });

  group('rejected links', () {
    test('an empty paste asks for a link', () {
      expect(() => parseProxyLink('  '), throwsFormatException);
    });

    test('plain text is not a link', () {
      expect(() => parseProxyLink('not a link'), throwsFormatException);
    });

    test('another website is not a Telegram link', () {
      expect(
        () => parseProxyLink(
          'https://example.com/proxy?server=h&port=1&secret=s',
        ),
        throwsFormatException,
      );
    });

    test('an unknown Telegram path is rejected', () {
      expect(
        () => parseProxyLink('https://t.me/joinchat/abc'),
        throwsFormatException,
      );
    });

    test('a missing server is rejected', () {
      expect(
        () => parseProxyLink('tg://proxy?port=1&secret=s'),
        throwsFormatException,
      );
    });

    test('a missing or bad port is rejected', () {
      expect(
        () => parseProxyLink('tg://proxy?server=h&secret=s'),
        throwsFormatException,
      );
      expect(
        () => parseProxyLink('tg://proxy?server=h&port=abc&secret=s'),
        throwsFormatException,
      );
      expect(
        () => parseProxyLink('tg://proxy?server=h&port=70000&secret=s'),
        throwsFormatException,
      );
    });

    test('an MTProto link without a secret is rejected', () {
      expect(
        () => parseProxyLink('https://t.me/proxy?server=h&port=443'),
        throwsFormatException,
      );
    });
  });
}
