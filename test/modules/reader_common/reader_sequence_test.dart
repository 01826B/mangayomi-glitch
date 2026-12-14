import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/reader_common/engine/reader_page_controller.dart';
import 'package:mangayomi/modules/reader_common/engine/reader_sequence.dart';

class _Entry extends ReaderEntry {
  _Entry(super.chapter);
  int? pages;
}

/// Five chapters of plain boxes: the engine with no text or image code behind it.
class _Sequence extends ReaderSequence<_Entry> {
  _Sequence(this.host);
  final State host;
  final list = [
    for (var i = 1; i <= 5; i++)
      Chapter(name: 'c$i', mangaId: 1, updatedAt: 0)..id = i,
  ];
  int at = 3;
  final activated = <int>[];
  final prepared = <int>[];
  double progress = 0;

  @override
  BuildContext get context => host.context;
  @override
  bool get mounted => host.mounted;
  @override
  bool dragging = false;
  @override
  Chapter get current => list[at - 1];
  @override
  final scroll = ScrollController();
  @override
  final pages = ReaderPageController();
  @override
  List<Chapter> readingList() => list;
  @override
  bool get skipBoundary => false;
  @override
  bool get reverse => false;
  @override
  Axis get axis => continuous ? Axis.vertical : Axis.horizontal;
  @override
  bool get turnAnimated => true;
  @override
  double get openingProgress => 0;
  @override
  _Entry create(Chapter chapter) => _Entry(chapter);
  @override
  void prepare(_Entry entry) => prepared.add(entry.chapter.id!);
  @override
  int? count(_Entry entry) => entry.pages;
  @override
  bool missingBefore(_Entry entry) => false;
  @override
  double estimate(_Entry entry, int part) => 300;
  @override
  double progressAt(_Entry entry, int part) => part / entry.pages!;
  @override
  Object layoutKey(BuildContext context) => 0;
  @override
  Widget page(BuildContext context, _Entry entry, int part) =>
      SizedBox(height: 500, child: Text('${entry.chapter.name} p$part'));
  @override
  Widget boundary(BuildContext context, _Entry entry, ReaderItemKind kind) =>
      Text('${entry.chapter.name} ${kind.name}');
  @override
  void activate(_Entry entry) {
    at = entry.chapter.id!;
    activated.add(at);
  }

  @override
  void report(_Entry entry, int part, double progress) =>
      this.progress = progress;

  void lay(int id, int pages) {
    entries[id]!.pages = pages;
    notifyListeners();
  }
}

class _Host extends StatefulWidget {
  const _Host({required this.paged});
  final bool paged;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late final sequence = _Sequence(this);
  @override
  Widget build(BuildContext context) => MaterialApp(
    home: NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is ScrollStartNotification && n.dragDetails != null) {
          sequence.dragging = true;
        } else if (n is ScrollEndNotification) {
          sequence.dragging = false;
          sequence.settled();
        } else if (n is ScrollUpdateNotification && !widget.paged) {
          sequence.positionChanged();
        }
        return false;
      },
      child: sequence.build(
        layoutRevision: 0,
        paged: widget.paged,
        spread: false,
        curl: false,
      ),
    ),
  );
}

void main() {
  Future<_Sequence> open(WidgetTester tester, {required bool paged}) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_Host(paged: paged));
    final sequence = tester.state<_HostState>(find.byType(_Host)).sequence;
    sequence.lay(3, 4);
    await tester.pumpAndSettle();
    return sequence;
  }

  Offset where(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text));

  testWidgets('prepares the chapter ahead before the one behind', (
    tester,
  ) async {
    final sequence = await open(tester, paged: false);
    expect(sequence.prepared, [3, 4, 2]);
    expect(find.text('c3 p0'), findsOneWidget);
    expect(where(tester, 'c3 p0').dy, 0);
  });

  testWidgets(
    'scroll: chapters join, change and leave without moving the page',
    (tester) async {
      final sequence = await open(tester, paged: false);
      // The previous chapter is laid out while its loading page is half on screen.
      sequence.scroll.jumpTo(-250);
      await tester.pump();
      final first = where(tester, 'c3 boundary');
      expect(find.text('c2 loading'), findsOneWidget);
      sequence.lay(2, 6);
      await tester.pump();
      expect(where(tester, 'c3 boundary'), first);
      expect(find.text('c2 p5'), findsOneWidget);
      expect(find.text('c2 loading'), findsNothing);

      // Reading on: the next chapter takes over once the finger is up, while the scroll still coasts, and nothing jumps.
      sequence.scroll.jumpTo(2300);
      await tester.pumpAndSettle();
      sequence.lay(4, 4);
      await tester.pump();
      expect(sequence.activated, [2, 3], reason: 'a jump lands at once');
      final gesture = await tester.startGesture(const Offset(200, 300));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        final held = sequence.scroll.offset;
        await gesture.moveBy(const Offset(0, -100));
        await tester.pump();
        expect(sequence.scroll.offset, held + 100);
        await tester.pump();
        expect(sequence.scroll.offset, held + 100);
      }
      expect(find.text('c4 p0'), findsOneWidget);
      expect(sequence.activated, [2, 3]);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(sequence.activated, [2, 3, 4]);
      await tester.pumpAndSettle();
      expect(sequence.entries.keys, containsAll([3, 4, 5]));
      expect(sequence.entries.containsKey(2), false);
      final shown = find.textContaining('c4 p').first;
      final before = tester.getTopLeft(shown);
      sequence.lay(5, 2);
      await tester.pump();
      expect(tester.getTopLeft(shown), before);
    },
  );

  testWidgets(
    'paged: a chapter laid out behind keeps the page under the finger',
    (tester) async {
      final sequence = await open(tester, paged: true);
      expect(find.text('c3 p0'), findsOneWidget);
      final gesture = await tester.startGesture(const Offset(200, 300));
      await gesture.moveBy(const Offset(60, 0));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      final held = where(tester, 'c3 p0');
      sequence.lay(2, 6);
      await tester.pump();
      expect(where(tester, 'c3 p0'), held);
      await gesture.moveBy(const Offset(300, 0));
      await tester.pump();
      expect(sequence.activated, isEmpty);
      await gesture.up();
      await tester.pumpAndSettle();
      // The boundary page is a page like any other: one more turn reaches the chapter behind it.
      expect(find.text('c3 boundary'), findsOneWidget);
      sequence.turn(false);
      await tester.pumpAndSettle();
      expect(find.text('c2 p5'), findsOneWidget);
      expect(sequence.activated, [2]);
    },
  );

  testWidgets('paged: a chapter laid out behind does not derail a turn', (
    tester,
  ) async {
    final sequence = await open(tester, paged: true);
    sequence.turn(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    sequence.lay(2, 6);
    await tester.pumpAndSettle();
    expect(find.text('c3 p1'), findsOneWidget);
    expect(find.text('c2 p5'), findsNothing);
    sequence.turn(false);
    await tester.pumpAndSettle();
    sequence.turn(false);
    await tester.pumpAndSettle();
    expect(find.text('c3 boundary'), findsOneWidget);
    // A jump to the progress a page reported lands on that page.
    sequence.jump(3, 3 / 4);
    await tester.pumpAndSettle();
    expect(find.text('c3 p3'), findsOneWidget);
  });
}
