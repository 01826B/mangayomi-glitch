part of '../../../modules/reader_common/engine/reader_sequence.dart';

class _ScrollGeometryGlitch<E extends ReaderEntry> {
  _ScrollGeometryGlitch(this.sequence);
  final ReaderSequence<E> sequence;
  final _sizes = <int, List<double>>{};
  final _positions = <int, List<double>>{};

  List<double> extents(E entry) =>
      _sizes.putIfAbsent(entry.chapter.id!, () => sequence._extents(entry));

  List<double>? tops(int id) => sequence.entries.containsKey(id)
      ? _positions.putIfAbsent(id, () => sequence._tops(id, this)!)
      : null;
}

extension _ScrollUpdateGlitch<E extends ReaderEntry> on ReaderSequence<E> {
  void _scrollUpdatedGlitch() {
    final geometry = _ScrollGeometryGlitch(this);
    _stand(geometry);
    _approach(geometry);
  }
}
