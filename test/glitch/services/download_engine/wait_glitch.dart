Future<void> untilGlitch(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('The awaited condition was not reached');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
