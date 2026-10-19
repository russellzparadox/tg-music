/// The kinds of proxy TDLib can use.
enum ProxyKind { mtproto, socks5, http }

/// A proxy the user typed or pasted: what TDLib needs to add one.
class ProxySpec {
  const ProxySpec({
    required this.kind,
    required this.server,
    required this.port,
    this.secret = '',
    this.username = '',
    this.password = '',
  });

  final ProxyKind kind;
  final String server;
  final int port;

  /// MTProto only: the proxy secret.
  final String secret;

  /// SOCKS5 and HTTP only (may be empty).
  final String username;
  final String password;

  /// The first problem with the fields, or null when they can be saved.
  String? validate() {
    if (server.trim().isEmpty) return 'Enter the server address.';
    if (port < 1 || port > 65535) {
      return 'The port must be between 1 and 65535.';
    }
    if (kind == ProxyKind.mtproto && secret.trim().isEmpty) {
      return 'An MTProto proxy needs its secret.';
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is ProxySpec &&
      other.kind == kind &&
      other.server == server &&
      other.port == port &&
      other.secret == secret &&
      other.username == username &&
      other.password == password;

  @override
  int get hashCode =>
      Object.hash(kind, server, port, secret, username, password);

  @override
  String toString() => 'ProxySpec($kind, $server:$port)';
}

/// Parses a proxy link pasted from Telegram:
///
/// * `https://t.me/proxy?server=H&port=P&secret=S` (also `telegram.me` and
///   `telegram.dog`, and `http://`) and `tg://proxy?...`: MTProto.
/// * `https://t.me/socks?server=H&port=P&user=U&pass=W` and `tg://socks?...`:
///   SOCKS5. `username` and `password` are accepted as the names of the
///   user and pass fields.
///
/// Throws [FormatException] with a message the user can read.
ProxySpec parseProxyLink(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const FormatException('Paste a proxy link.');
  final uri = Uri.tryParse(text);
  if (uri == null || !uri.hasScheme) {
    throw const FormatException(
      'That is not a proxy link. It should start with https://t.me/ or tg://.',
    );
  }
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final path = uri.path.toLowerCase();

  final String kindName;
  if (scheme == 'tg') {
    // tg://proxy?... and tg://socks?... put the name in the host part.
    kindName = host;
  } else if (scheme == 'https' || scheme == 'http') {
    const hosts = {'t.me', 'telegram.me', 'telegram.dog', 'www.t.me'};
    if (!hosts.contains(host)) {
      throw const FormatException('That link is not a Telegram proxy link.');
    }
    kindName = path.replaceAll('/', '');
  } else {
    throw const FormatException('That is not a Telegram proxy link.');
  }

  final ProxyKind kind;
  switch (kindName) {
    case 'proxy':
      kind = ProxyKind.mtproto;
    case 'socks':
      kind = ProxyKind.socks5;
    default:
      throw const FormatException('That is not a Telegram proxy link.');
  }

  final q = uri.queryParameters;
  final server = (q['server'] ?? '').trim();
  if (server.isEmpty) {
    throw const FormatException('The link has no server.');
  }
  final port = int.tryParse((q['port'] ?? '').trim());
  if (port == null) {
    throw const FormatException('The link has no valid port.');
  }
  final secret = (q['secret'] ?? '').trim();
  if (kind == ProxyKind.mtproto && secret.isEmpty) {
    throw const FormatException('The link has no secret.');
  }
  final spec = ProxySpec(
    kind: kind,
    server: server,
    port: port,
    secret: kind == ProxyKind.mtproto ? secret : '',
    username: (q['user'] ?? q['username'] ?? '').trim(),
    password: (q['pass'] ?? q['password'] ?? '').trim(),
  );
  final problem = spec.validate();
  if (problem != null) throw FormatException(problem);
  return spec;
}
