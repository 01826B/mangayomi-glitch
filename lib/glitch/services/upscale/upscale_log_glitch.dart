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
    'time': time.toIso8601String(),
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
      try {
        _root = await directory();
        final file = _file;
        if (await file.exists()) {
          final data =
              jsonDecode(await file.readAsString()) as Map<String, dynamic>;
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
        }
      } catch (_) {
        _enabled = false;
        _entries.clear();
      }
      _loaded = true;
      notifyListeners();
    });
  }

  Future<void> setEnabled(bool value) async {
    await load();
    if (_enabled == value) return;
    _epoch++;
    await _enqueue(() async {
      _enabled = value;
      await _persist();
      notifyListeners();
    });
  }

  Future<void> clear() async {
    await load();
    _epoch++;
    await _enqueue(() async {
      _entries.clear();
      await _persist();
      notifyListeners();
    });
  }

  Future<void> record(UpscaleLogEntryGlitch entry) async {
    await load();
    if (!_enabled) return;
    final epoch = _epoch;
    await _enqueue(() async {
      if (!_enabled || epoch != _epoch) return;
      _entries.insert(0, entry);
      if (_entries.length > _maxEntries) {
        _entries.removeRange(_maxEntries, _entries.length);
      }
      await _persist();
      notifyListeners();
    });
  }

  Future<void> _persist() async {
    try {
      await _root.create(recursive: true);
      final temp = File('${_file.path}.tmp');
      await temp.writeAsString(
        jsonEncode({
          'enabled': _enabled,
          'entries': _entries.map((entry) => entry.toJson()).toList(),
        }),
      );
      await temp.rename(_file.path);
    } catch (_) {}
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.catchError((_) {});
    return next;
  }
}
