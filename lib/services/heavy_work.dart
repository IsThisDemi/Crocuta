import 'dart:async';

/// One heavy job at a time: beat analysis and vocal separation never run
/// together.
///
/// They are the app's two neural networks, and on iPhone each takes a few
/// hundred megabytes while working. Together, with the rest of the app,
/// they exceeded iOS's memory limit, which killed Crocuta a few seconds
/// after a track started with AutoMix on. Queued, they take the same
/// time, and the mix is ready minutes before it's needed anyway.
Future<T> heavyWork<T>(Future<T> Function() job) {
  final done = Completer<T>();
  _queue = _queue.then((_) async {
    try {
      done.complete(await job());
    } catch (e, st) {
      done.completeError(e, st);
    }
  });
  return done.future;
}

Future<void> _queue = Future.value();
