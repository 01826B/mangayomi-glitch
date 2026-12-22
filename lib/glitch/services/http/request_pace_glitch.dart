import 'dart:async';

/// No more than each count of requests starts within its period.
class RequestPaceGlitch {
  RequestPaceGlitch(this.rules);

  final List<(int, Duration)> rules;
  final _starts = <Duration>[];

  /// Books the next start and tells how long it is away.
  Duration reserve(Duration now) {
    var start = now;
    for (final (count, period) in rules) {
      if (_starts.length < count) continue;
      final free = _starts[_starts.length - count] + period;
      if (free > start) start = free;
    }
    _starts.add(start);
    if (_starts.length > 256) _starts.removeRange(0, 128);
    return start - now;
  }
}

typedef PaceAskGlitch = Future<List<(int, Duration)>> Function(Uri url);

/// The limits one extension declares, read once for each host.
class SourcePaceGlitch {
  SourcePaceGlitch(this._ask);

  static final _clock = Stopwatch()..start();
  static final _sources = <Object, SourcePaceGlitch>{};
  static final _owners = Expando<SourcePaceGlitch>();
  static Future<void>? _turn;

  final PaceAskGlitch _ask;
  final _hosts = <String, Future<RequestPaceGlitch?>>{};
  final _paces = <String, RequestPaceGlitch>{};

  /// Ties the limits to the header map itself, so nothing about them can
  /// reach a site.
  static Map<String, String> tie(
    Map<String, String> headers,
    Object key,
    PaceAskGlitch ask,
  ) {
    _owners[headers] = _sources.putIfAbsent(key, () => SourcePaceGlitch(ask));
    while (_sources.length > 32) {
      _sources.remove(_sources.keys.first);
    }
    return headers;
  }

  static SourcePaceGlitch? of(Map<String, String>? headers) =>
      headers == null ? null : _owners[headers];

  static Map<String, String> carry(
    Map<String, String>? from,
    Map<String, String> to,
  ) {
    _owners[to] = of(from);
    return to;
  }

  /// One extension at a time: a wall of covers must not take the sessions the
  /// reader needs.
  Future<RequestPaceGlitch?> _read(Uri url) async {
    final last = _turn;
    final done = Completer<void>();
    _turn = done.future;
    try {
      await last;
      return await _readNow(url);
    } finally {
      if (identical(_turn, done.future)) _turn = null;
      done.complete();
    }
  }

  Future<RequestPaceGlitch?> _readNow(Uri url) async {
    try {
      final rules = await _ask(url);
      // One limiter often covers several hosts, so equal limits share a count.
      return rules.isEmpty
          ? null
          : _paces.putIfAbsent('$rules', () => RequestPaceGlitch(rules));
    } catch (_) {
      return null;
    }
  }

  Future<void> wait(Uri url) async {
    final pace = await (_hosts[url.host] ??= _read(
      url,
    )).timeout(const Duration(seconds: 5), onTimeout: () => null);
    final delay = pace?.reserve(_clock.elapsed) ?? Duration.zero;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
  }
}
