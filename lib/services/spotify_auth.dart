import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Access to the library of whoever uses Crocuta on Spotify.
///
/// Authorization Code with PKCE, no secret: Crocuta has no server and no
/// credentials of its own to distribute (like sync, which goes through
/// each person's own Drive). Whoever imports creates a free app on
/// developer.spotify.com and pastes its Client ID here; that app's secret
/// isn't needed and must never be asked for.

/// Where Spotify redirects after consent.
///
/// An explicit loopback IP: since 2025 Spotify no longer accepts
/// `localhost`, and wants `http` only for loopback. Nothing listens on that
/// port: the sign-in page runs in a web view, which sees the address before
/// loading it and takes the code from there. No local server, so no
/// incoming network permissions to ask the system for.
const spotifyRedirectUri = 'http://127.0.0.1:8888/callback';

/// What is requested: liked songs and saved albums, playlists (including
/// private and collaborative ones), followed artists. Read-only.
const spotifyScopes = [
  'user-library-read',
  'playlist-read-private',
  'playlist-read-collaborative',
  'user-follow-read',
];

const _unreserved =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

/// The PKCE code_verifier (RFC 7636 §4.1): 64 unreserved characters, from
/// a cryptographic generator.
String pkceVerifier([Random? random]) {
  final r = random ?? Random.secure();
  return String.fromCharCodes([
    for (var i = 0; i < 64; i++) _unreserved.codeUnitAt(r.nextInt(66)),
  ]);
}

/// The S256 code_challenge: SHA-256 of the verifier in base64url without `=`.
String pkceChallenge(String verifier) => base64Url
    .encode(sha256.convert(ascii.encode(verifier)).bytes)
    .replaceAll('=', '');

/// A random value for `state`, against responses we didn't ask for.
String randomState([Random? random]) => pkceVerifier(random).substring(0, 24);

/// The address of Spotify's consent page.
Uri spotifyAuthorizeUrl({
  required String clientId,
  required String challenge,
  required String state,
  String redirectUri = spotifyRedirectUri,
  List<String> scopes = spotifyScopes,
}) => Uri.https('accounts.spotify.com', '/authorize', {
  'client_id': clientId,
  'response_type': 'code',
  'redirect_uri': redirectUri,
  'code_challenge_method': 'S256',
  'code_challenge': challenge,
  'state': state,
  'scope': scopes.join(' '),
});

/// How the return from Spotify went: a code, or an error to report.
class SpotifyRedirect {
  final String? code;
  final String? error;

  const SpotifyRedirect._({this.code, this.error});
}

/// Reads the address Spotify redirected to.
///
/// Null if it isn't the return (the web view also goes through sign-in
/// pages, from Google, Apple). A `state` different from the one sent is an
/// error: it isn't the response to our request.
SpotifyRedirect? parseSpotifyRedirect(
  String url, {
  required String expectedState,
  String redirectUri = spotifyRedirectUri,
}) {
  final uri = Uri.tryParse(url.trim());
  final want = Uri.parse(redirectUri);
  if (uri == null ||
      uri.scheme != want.scheme ||
      uri.host != want.host ||
      uri.port != want.port ||
      uri.path != want.path) {
    return null;
  }
  final q = uri.queryParameters;
  if (q['state'] != expectedState) {
    return const SpotifyRedirect._(
      error: 'The answer from Spotify does not match this login. Try again.',
    );
  }
  if (q['error'] case final e?) {
    return SpotifyRedirect._(
      error: e == 'access_denied'
          ? 'Access was not allowed on Spotify.'
          : 'Spotify answered: $e',
    );
  }
  final code = q['code'];
  if (code == null || code.isEmpty) {
    return const SpotifyRedirect._(error: 'Spotify sent no code.');
  }
  return SpotifyRedirect._(code: code);
}

/// The access tokens. They last an hour; the refresh token renews them
/// without going through the consent page again.
class SpotifyTokens {
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String scope;

  const SpotifyTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.scope = '',
  });

  /// Expired, or about to be: one minute of margin, because a page of a long
  /// playlist can start valid and arrive expired.
  bool isExpired(DateTime now) =>
      !now.isBefore(expiresAt.subtract(const Duration(minutes: 1)));

  /// From the token endpoint's response. When refreshing, Spotify may not
  /// send a new refresh token: then the previous one stays.
  factory SpotifyTokens.fromResponse(
    Map<String, dynamic> j, {
    required DateTime now,
    String? previousRefresh,
  }) {
    final access = j['access_token'] as String?;
    final refresh = (j['refresh_token'] as String?) ?? previousRefresh;
    if (access == null || refresh == null) {
      throw const SpotifyAuthException('Spotify sent an incomplete answer.');
    }
    return SpotifyTokens(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: now.add(
        Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 3600),
      ),
      scope: (j['scope'] as String?) ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'access': accessToken,
    'refresh': refreshToken,
    'expires': expiresAt.millisecondsSinceEpoch,
    'scope': scope,
  };

  factory SpotifyTokens.fromJson(Map<String, dynamic> j) => SpotifyTokens(
    accessToken: j['access'] as String,
    refreshToken: j['refresh'] as String,
    expiresAt: DateTime.fromMillisecondsSinceEpoch(j['expires'] as int),
    scope: (j['scope'] as String?) ?? '',
  );
}

class SpotifyAuthException implements Exception {
  final String message;

  /// The refresh token is no longer valid (revoked, app deleted): the user
  /// must reconnect, retrying isn't enough.
  final bool needsLogin;

  const SpotifyAuthException(this.message, {this.needsLogin = false});

  @override
  String toString() => message;
}

/// The two calls to the token endpoint, without a secret.
class SpotifyAuth {
  final http.Client client;
  final String clientId;
  final DateTime Function() now;

  SpotifyAuth({
    required this.client,
    required this.clientId,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  static final _tokenUrl = Uri.https('accounts.spotify.com', '/api/token');

  Future<SpotifyTokens> exchangeCode(
    String code,
    String verifier, {
    String redirectUri = spotifyRedirectUri,
  }) => _post({
    'grant_type': 'authorization_code',
    'code': code,
    'redirect_uri': redirectUri,
    'client_id': clientId,
    'code_verifier': verifier,
  });

  Future<SpotifyTokens> refresh(SpotifyTokens old) => _post({
    'grant_type': 'refresh_token',
    'refresh_token': old.refreshToken,
    'client_id': clientId,
  }, previousRefresh: old.refreshToken);

  Future<SpotifyTokens> _post(
    Map<String, String> body, {
    String? previousRefresh,
  }) async {
    final resp = await client.post(
      _tokenUrl,
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: body,
    );
    Map<String, dynamic> json;
    try {
      json = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      json = const {};
    }
    if (resp.statusCode != 200) {
      final err = json['error'] as String?;
      final desc = json['error_description'] as String?;
      // invalid_grant: code or refresh token no longer valid.
      // invalid_client: wrong Client ID or app deleted.
      throw SpotifyAuthException(switch (err) {
        'invalid_client' =>
          'Spotify does not know this Client ID. Check it on '
              'developer.spotify.com.',
        'invalid_grant' => 'The Spotify login expired. Connect again.',
        _ => 'Spotify login failed (${desc ?? err ?? resp.statusCode}).',
      }, needsLogin: err == 'invalid_grant' || err == 'invalid_client');
    }
    return SpotifyTokens.fromResponse(
      json,
      now: now(),
      previousRefresh: previousRefresh,
    );
  }
}

/// The tokens of a session, renewed when they expire.
///
/// One renewal at a time: two parallel requests that find the token
/// expired must wait for the same renewal, not make two — the second
/// might use a refresh token the first has just replaced.
class SpotifySession {
  final SpotifyAuth auth;
  final Future<void> Function(SpotifyTokens tokens) onTokens;
  SpotifyTokens _tokens;
  Future<SpotifyTokens>? _refreshing;

  SpotifySession({
    required this.auth,
    required SpotifyTokens tokens,
    required this.onTokens,
  }) : _tokens = tokens;

  SpotifyTokens get tokens => _tokens;

  /// A valid token. With [force] it is renewed anyway: for a 401 that
  /// arrived with a token that by the clock was still good.
  Future<String> accessToken({bool force = false}) async {
    if (!force && !_tokens.isExpired(auth.now())) return _tokens.accessToken;
    final pending = _refreshing ??= _refresh();
    try {
      return (await pending).accessToken;
    } finally {
      if (identical(_refreshing, pending)) _refreshing = null;
    }
  }

  Future<SpotifyTokens> _refresh() async {
    final fresh = await auth.refresh(_tokens);
    _tokens = fresh;
    await onTokens(fresh);
    return fresh;
  }
}
