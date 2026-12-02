import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Generates a PO Token (proof-of-origin) with a hidden WebView running
/// YouTube's BotGuard: it's the only way to unlock full streams
/// for web clients (same route as yt-dlp + bgutil-ytdlp-pot-provider).
///
/// The JS bundle (assets/pot_bundle.js) exposes `window.__bgGenPot(binding)`.
/// NB: evaluateJavascript on iOS does NOT resolve Promises, so the result
/// comes back through the bridge `callHandler('potResult', ...)`.
class PotService {
  bool _starting = false;
  Completer<void>? _ready;
  HeadlessInAppWebView? _webview;

  /// Last error that occurred (for diagnostics).
  String? lastError;

  final Map<String, (String, DateTime)> _cache = {};
  final Map<String, Completer<String>> _pending = {};
  static const _ttl = Duration(hours: 5);

  bool get isReady => _ready?.isCompleted == true && !_starting;

  /// Starts the hidden webview and injects the bundle (idempotent).
  Future<void> start() async {
    if (_starting) {
      await (_ready?.future ?? Future.value()).catchError((_) {});
      return;
    }
    _starting = true;
    _ready = Completer<void>();
    try {
      final bundle = await rootBundle.loadString('assets/pot_bundle.js');
      final webview = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri('https://www.youtube.com/')),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          transparentBackground: true,
          cacheEnabled: true,
        ),
        onLoadStop: (controller, uri) async {
          // If YouTube sends us to the cookie consent page (typical
          // in the EU), we go back to the homepage with the consent bypass.
          final host = uri?.host ?? '';
          if (!host.contains('youtube.com')) {
            developer.log('POT redirect from $host → homepage with ucbcb=1');
            await controller.loadUrl(
              urlRequest: URLRequest(
                url: WebUri('https://www.youtube.com/?ucbcb=1&hl=it'),
              ),
            );
            return;
          }
          try {
            // Bridge: the JS delivers the token via callHandler because
            // evaluateJavascript Promises are unreliable on iOS.
            controller.addJavaScriptHandler(
              handlerName: 'potResult',
              callback: (args) {
                if (args.length >= 2) {
                  final binding = args[0] as String;
                  final err = args[1] as String?;
                  final token = args.length > 2 ? args[2] as String? : null;
                  final c = _pending.remove(binding);
                  if (c != null && !c.isCompleted) {
                    if (err != null || token == null || token.isEmpty) {
                      lastError = err ?? 'token vuoto';
                      c.completeError(Exception(lastError));
                    } else {
                      _cache[binding] = (token, DateTime.now().add(_ttl));
                      c.complete(token);
                    }
                  }
                }
                return null;
              },
            );
            await controller.evaluateJavascript(source: bundle);
            developer.log('POT bundle iniettato');
            await controller.evaluateJavascript(
              source: "window.__bgWarmup ? window.__bgWarmup() : false",
            );
            developer.log('POT webview pronta');
            if (!_ready!.isCompleted) _ready!.complete();
          } catch (e) {
            lastError = 'inject: $e';
            developer.log('POT inject errore: $e');
            if (!_ready!.isCompleted) _ready!.completeError(e);
          }
        },
        onConsoleMessage: (controller, msg) {
          developer.log('POT console[${msg.messageLevel}]: ${msg.message}');
        },
      );
      await webview.run();
      _webview = webview;
    } catch (e) {
      lastError = 'start: $e';
      developer.log('POT start errore: $e');
      if (!_ready!.isCompleted) _ready!.completeError(e);
    } finally {
      _starting = false;
    }
    await _ready!.future.catchError((_) {});
  }

  /// PO token for [contentBinding] (visitorData for the player, videoId
  /// for media URLs). Returns null if unavailable.
  Future<String?> generatePot(String contentBinding) async {
    try {
      final cached = _cache[contentBinding];
      if (cached != null && DateTime.now().isBefore(cached.$2)) {
        return cached.$1;
      }
      final existing = _pending[contentBinding];
      if (existing != null) return await existing.future;

      await start();
      final controller = _webview?.webViewController;
      if (controller == null) {
        lastError = 'webview non disponibile';
        return null;
      }

      final c = Completer<String>();
      _pending[contentBinding] = c;
      final escaped = jsonEncode(contentBinding);

      // Fire-and-forget: the result arrives from the potResult bridge.
      unawaited(
        controller.evaluateJavascript(
          source:
              '''
        (function(){
          try {
            window.__bgGenPot($escaped)
              .then(function(t){
                window.flutter_inappwebview.callHandler('potResult', $escaped, null, t);
              })
              .catch(function(e){
                window.flutter_inappwebview.callHandler('potResult', $escaped, String(e), null);
              });
          } catch(e) {
            window.flutter_inappwebview.callHandler('potResult', $escaped, String(e), null);
          }
        })();
      ''',
        ),
      );

      final token = await c.future.timeout(const Duration(seconds: 60));
      developer.log('POT ok (${token.length} char)');
      return token;
    } catch (e) {
      lastError = 'generatePot: $e';
      developer.log('POT generatePot errore: $e');
      return null;
    } finally {
      _pending.remove(contentBinding);
    }
  }

  String? _cachedWebVd;
  DateTime? _webVdAt;

  /// The WEBVIEW's VisitorData: tokens are tied to this session,
  /// so player requests must use the same value. Cached ~6h:
  /// without it, every resolve would do a JS round-trip.
  Future<String?> webVisitorData() async {
    if (_cachedWebVd != null &&
        _webVdAt != null &&
        DateTime.now().difference(_webVdAt!) < const Duration(hours: 6)) {
      return _cachedWebVd;
    }
    try {
      await start();
      final controller = _webview?.webViewController;
      if (controller == null) return null;
      final r = await controller
          .evaluateJavascript(
            source:
                "(window.ytcfg && window.ytcfg.get) ? window.ytcfg.get('VISITOR_DATA') : null",
          )
          .timeout(const Duration(seconds: 15));
      if (r == null || r == 'null' || r.toString().isEmpty) {
        lastError = 'visitorData webview assente';
        return null;
      }
      _cachedWebVd = r.toString();
      _webVdAt = DateTime.now();
      return _cachedWebVd;
    } catch (e) {
      lastError = 'webVisitorData: $e';
      return null;
    }
  }

  void dispose() {
    _webview?.dispose();
    _webview = null;
  }
}
