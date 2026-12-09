part of '../../utils/extensions/dom_extensions.dart';

bool _pseudoReadyGlitch = false;
final _selectorCacheGlitch = <String, pseudom.SelectorGroups>{};

pseudom.SelectorGroups selectorGlitch(String selector) {
  if (!_pseudoReadyGlitch) {
    _initPseudoSelector();
    _pseudoReadyGlitch = true;
  }
  if (_selectorCacheGlitch.length > 512) _selectorCacheGlitch.clear();
  return _selectorCacheGlitch.putIfAbsent(
    selector,
    () => pseudom.parse(_fixSelector(selector)),
  );
}
