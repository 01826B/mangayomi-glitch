import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/translate/assistant_admin_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/remote_upscale_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// Loads the Glitch Assistant's state and saves its settings, with the row
/// builders shared by Server management and the feature pages'
/// `AssistantServerSettingsGlitch` groups.
mixin AssistantSettingsControllerGlitch<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  /// The Assistant's `/api/state` reply; null until the first load succeeds.
  Map<String, dynamic>? assistant;

  /// Series with translations stored on the Assistant.
  List<dynamic> storedTranslations = const [];
  String? error;
  bool busy = false;
  Timer? _timer;
  int _reconnecting = 0;

  Map? get assistantSettings => assistant?['settings'] as Map?;
  String label(String korean, String english) =>
      context.koGlitch ? korean : english;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<RemoteUpscaleConfigGlitch> _config() =>
      ref.read(remoteUpscaleConfigProviderGlitch.future);

  String _reason(Object e) {
    final code = e is HttpException ? e.message : e.runtimeType.toString();
    return switch (code) {
      'assistant_update_required' => label(
        '어시스턴트를 먼저 업데이트하세요.',
        'Update Assistant first.',
      ),
      'token_required' => label(
        '서버에 토큰을 먼저 설정하세요.',
        'Set a server token locally first.',
      ),
      'unauthorized' => label('서버 토큰을 확인하세요.', 'Check the server token.'),
      'reconnect_required' => label(
        '서버 주소와 토큰을 확인한 뒤 다시 연결하세요.',
        'Check the server address and token, then reconnect.',
      ),
      _ => code,
    };
  }

  Future<void> load() async {
    if (busy || !mounted) return;
    try {
      final state = await assistantAdminGlitch(await _config(), '/api/state');
      if (!mounted) return;
      final cache = await assistantAdminGlitch(
        await _config(),
        '/api/translation/cache',
      );
      if (!mounted) return;
      setState(() {
        assistant = state;
        storedTranslations = cache['series'] is List
            ? cache['series'] as List
            : const [];
        error = null;
        _reconnecting = 0;
      });
      _timer?.cancel();
      if (state['install']?['busy'] == true ||
          (state['update']?['stage'] ?? '') != '' ||
          state['remote']?['busy'] == true) {
        _timer = Timer(const Duration(seconds: 2), load);
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = _reason(e));
        if ((assistant?['update']?['stage'] ?? '') != '' &&
            _reconnecting++ < 60) {
          _timer = Timer(const Duration(seconds: 2), load);
        }
      }
    }
  }

  Future<void> run(String path, Map<String, Object?> body) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final connection = ref.read(remoteUpscaleConfigProviderGlitch.notifier);
    try {
      final old = await _config();
      var next = old;
      if (path == '/api/settings') {
        if (body['Token'] case final String token) {
          next = next.copyWith(token: token);
        }
        if (body['Listen'] case final String listen) {
          final address = Uri.tryParse(
            'http://${listen.startsWith(':') ? 'localhost$listen' : listen}',
          );
          if (address != null && address.hasPort) {
            next = next.copyWith(
              url: Uri.parse(old.url).replace(port: address.port).toString(),
            );
          }
        }
      }
      await assistantAdminGlitch(old, path, body);
      Map<String, dynamic>? state;
      var connectedWithNew = false;
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        try {
          state = await assistantAdminGlitch(next, '/api/state');
          connectedWithNew = true;
        } catch (_) {
          try {
            state = await assistantAdminGlitch(old, '/api/state');
            connectedWithNew = false;
          } catch (_) {
            continue;
          }
        }
        if (state['remote']?['busy'] != true) break;
      }
      if (state == null || state['remote']?['busy'] == true) {
        throw const HttpException('reconnect_required');
      }
      if ((state['remote']?['error'] ?? '') != '') {
        if (mounted) setState(() => assistant = state);
        throw HttpException(state['remote']['error'] as String);
      }
      if (connectedWithNew &&
          (next.token != old.token || next.url != old.url)) {
        await connection.set(next);
      }
      if (mounted) setState(() => assistant = state);
    } catch (e) {
      if (mounted) {
        setState(() => error = _reason(e));
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (error == null) unawaited(load());
      }
    }
  }

  Future<void> _edit(
    String field,
    String title, {
    bool secret = false,
    bool number = false,
    int? minimum,
    int? maximum,
    int unit = 1,
    bool multiline = false,
    String? reset,
    String? Function(String)? check,
  }) async {
    final form = GlobalKey<FormState>();
    final current = assistant!['settings'][field];
    final controller = TextEditingController(
      text: secret
          ? ''
          : current is num && unit > 1
          ? '${current ~/ unit}'
          : '$current',
    );
    final value = await showDialog<String>(
      context: context,
      builder: (context) => ShioriDialog(
        title: title,
        content: Form(
          key: form,
          child: TextFormField(
            validator: number
                ? (text) {
                    final value = int.tryParse(text?.trim() ?? '');
                    if (value == null) {
                      return label('정수를 입력하세요.', 'Enter a whole number.');
                    }
                    if (minimum != null && value < minimum) {
                      return label(
                        '$minimum 이상을 입력하세요.',
                        'Enter $minimum or more.',
                      );
                    }
                    if (maximum != null && value > maximum) {
                      return label(
                        '$maximum 이하를 입력하세요.',
                        'Enter $maximum or less.',
                      );
                    }
                    return null;
                  }
                : check == null
                ? null
                : (text) => check(text?.trim() ?? ''),
            controller: controller,
            autofocus: true,
            obscureText: secret,
            autocorrect: false,
            enableSuggestions: false,
            maxLines: multiline ? 8 : 1,
            keyboardType: number
                ? TextInputType.number
                : multiline
                ? TextInputType.multiline
                : TextInputType.text,
            decoration: InputDecoration(
              hintText: secret && assistant!['${field}Configured'] == true
                  ? label('새 값', 'New value')
                  : null,
            ),
          ),
        ),
        actions: [
          if (reset != null)
            ShioriButton.quiet(
              onPressed: () => Navigator.pop(context, reset),
              label: label('기본값 초기화', 'Reset to default'),
            ),
          if (secret && field != 'Token')
            ShioriButton.quiet(
              onPressed: () => Navigator.pop(context, ''),
              label: label('키 삭제', 'Delete key'),
            ),
          ShioriButton.quiet(
            onPressed: () => Navigator.pop(context),
            label: label('취소', 'Cancel'),
          ),
          ShioriButton(
            onPressed: () {
              if (form.currentState!.validate() &&
                  (!secret || controller.text.trim().isNotEmpty)) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            label: label('저장', 'Save'),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    final Object parsed = number ? int.parse(value) * unit : value;
    await run('/api/settings', {field: parsed});
  }

  Future<void> _model(String field, String title, {String? provider}) async {
    try {
      final List<dynamic> models;
      if (provider == null) {
        models = (assistant!['translateModels'] as List)
            .where(
              (model) => field != 'LocalApiModel' || model['cloud'] != true,
            )
            .toList();
      } else {
        final result = await assistantAdminGlitch(
          await _config(),
          '/api/translation/models',
          {'provider': provider},
        );
        models = result['models'] as List;
      }
      if (!mounted) return;
      final selected = await showShioriChoice<String>(
        context,
        title: title,
        selected: '${assistantSettings?[field] ?? ''}',
        options: [
          for (final model in models)
            ShioriChoice(
              '${model['name'] ?? model['id']}',
              '${model['title'] ?? model['name'] ?? model['id']}',
            ),
        ],
      );
      if (selected != null && mounted) {
        await run('/api/settings', {field: selected});
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = _reason(e));
      }
    }
  }

  /// A row showing the Assistant setting [key]; tapping it edits the value
  /// in a dialog, or picks a model when [model] is set.
  Widget field(
    String key,
    String korean,
    String english, {
    bool secret = false,
    bool number = false,
    int? minimum,
    int? maximum,
    int unit = 1,
    bool multiline = false,
    String? reset,
    bool model = false,
    String? provider,
    String? Function(String)? check,
    String? empty,
  }) {
    final title = label(korean, english);
    final raw = assistantSettings?[key];
    final value = raw is num && unit > 1 ? '${raw ~/ unit}' : '${raw ?? ''}';
    return ShioriSettingRow(
      key: ValueKey('assistant-$key'),
      title: title,
      subtitle: secret
          ? (assistant?['${key}Configured'] == true ? '••••••' : '—')
          : value.isEmpty
          ? empty
          : value,
      enabled: !busy,
      onTap: () => model
          ? _model(key, title, provider: provider)
          : _edit(
              key,
              title,
              secret: secret,
              number: number,
              minimum: minimum,
              maximum: maximum,
              unit: unit,
              multiline: multiline,
              reset: reset,
              check: check,
            ),
    );
  }

  Widget toggle(String key, String korean, String english) => ShioriSwitchRow(
    key: ValueKey('assistant-$key'),
    title: label(korean, english),
    value: assistantSettings?[key] == true,
    onChanged: busy ? null : (v) => run('/api/settings', {key: v}),
  );

  Future<void> _deleteStored(String? series) async {
    final yes = await showShioriConfirm(
      context,
      title: series == null
          ? label('번역 캐시 전체 삭제', 'Delete all cached translations')
          : label('번역 캐시 삭제', 'Delete cached translations'),
      message: series == null
          ? label(
              '어시스턴트에 저장된 모든 작품의 번역이 삭제됩니다.',
              'Translations stored on the assistant for every series are deleted.',
            )
          : label(
              '$series의 저장된 번역이 삭제됩니다.',
              'Stored translations of $series are deleted.',
            ),
      confirmLabel: label('삭제', 'Delete'),
      cancelLabel: label('취소', 'Cancel'),
      destructive: true,
    );
    if (yes == true && mounted) {
      await run('/api/translation/cache/delete', {
        if (series == null) 'all': true else 'series': series,
      });
    }
  }

  String _storedSummary(Map entry) {
    final pages = entry['pages'] ?? 0;
    final novels = entry['novels'] ?? 0;
    final bytes = (entry['bytes'] ?? 0) as num;
    final size = bytes >= 1 << 20
        ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB'
        : '${(bytes / 1024).round()} KB';
    return label(
      '회차 ${entry['chapters'] ?? 0} · 만화 페이지 $pages · 소설 회차 $novels · $size',
      'Chapters ${entry['chapters'] ?? 0} · manga pages $pages · novel chapters $novels · $size',
    );
  }

  /// The translations stored on the Assistant, one row per series with a
  /// delete button, then a row deleting them all.
  List<Widget> storedTranslationRows() => [
    ShioriSettingRow(
      title: label('저장된 번역', 'Stored translations'),
      subtitle: storedTranslations.isEmpty
          ? label('없음', 'None')
          : label(
              '작품 ${storedTranslations.length}개',
              '${storedTranslations.length} series',
            ),
    ),
    for (final entry in storedTranslations.whereType<Map>())
      ShioriSettingRow(
        title: '${entry['name']}',
        subtitle: _storedSummary(entry),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: label('삭제', 'Delete'),
          onPressed: busy ? null : () => _deleteStored('${entry['name']}'),
        ),
      ),
    if (storedTranslations.isNotEmpty)
      ShioriSettingRow(
        key: const ValueKey('assistant-cache-clear'),
        title: label('번역 캐시 전체 삭제', 'Delete all cached translations'),
        destructive: true,
        enabled: !busy,
        onTap: () => _deleteStored(null),
      ),
  ];
}
