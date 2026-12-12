import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

@immutable
class UpscaleLogEntryGlitch {
  const UpscaleLogEntryGlitch({
    required this.time,
    required this.mode,
    required this.backend,
    required this.elapsed,
    this.failure,
    this.requestedMode,
  });

  final DateTime time;
  final int mode;
  final String backend;
  final Duration elapsed;
  final String? failure;
  final int? requestedMode;

  Map<String, Object?> toJson() => {
    'time': time.toUtc().toIso8601String(),
    'mode': mode,
    'backend': backend,
    'elapsedMs': elapsed.inMilliseconds,
    'failure': failure,
    if (requestedMode != null) 'requestedMode': requestedMode,
  };

  factory UpscaleLogEntryGlitch.fromJson(Map<String, dynamic> json) =>
      UpscaleLogEntryGlitch(
        time: DateTime.parse(json['time'] as String),
        mode: json['mode'] as int,
        backend: json['backend'] as String,
        elapsed: Duration(milliseconds: json['elapsedMs'] as int),
        failure: json['failure'] as String?,
        requestedMode: json['requestedMode'] as int?,
      );
}

class UpscaleLogStoreGlitch extends ChangeNotifier {
  UpscaleLogStoreGlitch({Future<Directory> Function()? directory})
    : directory = directory ?? getApplicationSupportDirectory;

  static final instance = UpscaleLogStoreGlitch();
  static const _maxEntries = 200;
  final Future<Directory> Function() directory;
  final List<UpscaleLogEntryGlitch> _entries = [];
  bool _enabled = false;
  bool _loaded = false;
  Future<void> _queue = Future<void>.value();
  int _epoch = 0;

  bool get enabled => _enabled;
  List<UpscaleLogEntryGlitch> get entries => List.unmodifiable(_entries);

  File get _file => File('${_root.path}/upscale_log_glitch_v1.json');
  late Directory _root;

  Future<void> load() async {
    if (_loaded) return;
    await _enqueue(() async {
      if (_loaded) return;
      _root = await directory();
      final file = _file;
      if (await file.exists()) {
        final contents = await file.readAsString();
        try {
          final data = jsonDecode(contents);
          if (data is! Map<String, dynamic>) {
            throw const FormatException('Invalid upscale log');
          }
          _enabled = data['enabled'] == true;
          final rows = data['entries'];
          if (rows is List) {
            for (final row in rows.take(_maxEntries)) {
              if (row is Map<String, dynamic>) {
                try {
                  _entries.add(UpscaleLogEntryGlitch.fromJson(row));
                } catch (_) {}
              }
            }
          }
          _entries.sort((a, b) => b.time.compareTo(a.time));
        } on FormatException {
          _enabled = false;
          _entries.clear();
        }
      }
      _loaded = true;
      notifyListeners();
    });
  }

  Future<void> setEnabled(bool value) async {
    _epoch++;
    await load();
    await _enqueue(() async {
      if (_enabled == value) return;
      await _persist(value, _entries);
      _enabled = value;
      notifyListeners();
    });
  }

  Future<void> clear() async {
    _epoch++;
    await load();
    await _enqueue(() async {
      if (_entries.isEmpty) return;
      await _persist(_enabled, const []);
      _entries.clear();
      notifyListeners();
    });
  }

  /// An opt-in snapshot that is invalidated by clearing or toggling the log.
  Future<int?> beginExecution() async {
    final epoch = _epoch;
    await load();
    await _queue;
    return _enabled && epoch == _epoch ? epoch : null;
  }

  Future<void> record(UpscaleLogEntryGlitch entry, {int? generation}) async {
    final epoch = generation ?? _epoch;
    await load();
    await _enqueue(() async {
      if (!_enabled || epoch != _epoch) return;
      final next = [..._entries];
      final index = next.indexWhere((old) => !old.time.isAfter(entry.time));
      next.insert(index < 0 ? next.length : index, entry);
      if (next.length > _maxEntries) next.removeLast();
      await _persist(_enabled, next);
      _entries
        ..clear()
        ..addAll(next);
      notifyListeners();
    });
  }

  Future<void> _persist(
    bool enabled,
    List<UpscaleLogEntryGlitch> entries,
  ) async {
    await _root.create(recursive: true);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'enabled': enabled,
        'entries': entries.map((entry) => entry.toJson()).toList(),
      }),
      flush: true,
    );
    await temp.rename(_file.path);
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.catchError((_) {});
    return next;
  }
}
