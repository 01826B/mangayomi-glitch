import 'dart:io';

const _alone = <String>{
  'test/glitch/modules/manga/reader/upscale_interaction_glitch_test.dart',
  'test/glitch/modules/manga/reader/subsampling_scale_image_view/src/page_drag_glitch_test.dart',
  'test/glitch/modules/novel/widgets/novel_boundary_theme_glitch_test.dart',
  'test/glitch/services/download_engine/assistant_probe_glitch_test.dart',
  'test/modules/more/about/licenses_screen_test.dart',
  'test/services/download_manager/download_retry_test.dart',
};

void main(List<String> args) {
  final size = int.parse(args.firstOrNull ?? '400000');
  final out = Directory('build/test_bundles_glitch');
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);
  final files =
      Directory('test')
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.path.replaceAll(r'\', '/'))
          .where((p) => p.endsWith('_test.dart'))
          .toList()
        ..sort();
  final alone = <String>[];
  final kinds = <String, List<(String, int)>>{'plain': [], 'widget': []};
  for (final path in files) {
    final text = File(path).readAsStringSync();
    if (_alone.contains(path) ||
        text.contains(RegExp('^@', multiLine: true)) ||
        !text.contains(
          RegExp(r'^void main\(\) (async )?\{', multiLine: true),
        )) {
      alone.add(path);
      continue;
    }
    final widget =
        text.contains('testWidgets(') ||
        text.contains('TestWidgetsFlutterBinding');
    if (widget &&
        text.contains(RegExp(r'^\s*test\(|runAsync', multiLine: true))) {
      alone.add(path);
      continue;
    }
    kinds[widget ? 'widget' : 'plain']!.add((path, text.length));
  }
  final paths = <String>[];
  for (final MapEntry(key: kind, value: list) in kinds.entries) {
    list.sort((a, b) => b.$2.compareTo(a.$2));
    final total = list.fold(0, (sum, f) => sum + f.$2);
    final bundles = List.generate(
      (total / size).ceil(),
      (_) => (<String>[], [0]),
    );
    for (final (path, bytes) in list) {
      final least = bundles.reduce((a, b) => a.$2[0] <= b.$2[0] ? a : b);
      least.$1.add(path);
      least.$2[0] += bytes;
    }
    for (final (i, bundle) in bundles.indexed) {
      final members = bundle.$1..sort();
      final file = File('${out.path}/${kind}_$i.dart');
      file.writeAsStringSync(
        [
          if (kind == 'plain') "import 'dart:io';",
          "import 'package:flutter_test/flutter_test.dart';",
          for (final (n, path) in members.indexed)
            "import '../../$path' as t$n;",
          'void main() {',
          if (kind == 'plain') '  setUp(() => HttpOverrides.global = null);',
          for (final (n, path) in members.indexed)
            "  group('$path', t$n.main);",
          '}',
          '',
        ].join('\n'),
      );
      paths.add(file.path);
    }
  }
  stdout.writeln([...paths, ...alone].join(' '));
}
