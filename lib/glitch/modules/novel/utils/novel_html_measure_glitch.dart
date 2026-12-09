import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class NovelHtmlMeasureGlitch {
  NovelHtmlMeasureGlitch(this.context, this.width)
    : _focus = FocusManager(),
      _root = RenderConstrainedBox(
        additionalConstraints: BoxConstraints.tightFor(width: width),
      ) {
    _owner = BuildOwner(focusManager: _focus);
    _root.layout(BoxConstraints.tightFor(width: width));
    _root.attach(_pipeline);
  }

  final BuildContext context;
  final double width;
  final FocusManager _focus;
  final PipelineOwner _pipeline = PipelineOwner();
  final RenderConstrainedBox _root;
  late final BuildOwner _owner;
  RenderObjectToWidgetElement<RenderBox>? _element;

  double measure(Widget child) {
    final widget = MediaQuery(
      data: MediaQuery.of(context),
      child: Directionality(
        textDirection: Directionality.of(context),
        child: InheritedTheme.captureAll(context, child),
      ),
    );
    _element = RenderObjectToWidgetAdapter<RenderBox>(
      container: _root,
      child: widget,
    ).attachToRenderTree(_owner, _element);
    _owner.buildScope(_element!);
    _pipeline.flushLayout();
    _owner.finalizeTree();
    return _root.size.height;
  }

  void dispose() {
    if (_element != null) {
      _element = RenderObjectToWidgetAdapter<RenderBox>(container: _root)
          .attachToRenderTree(_owner, _element);
      _owner.buildScope(_element!);
      _owner.finalizeTree();
    }
    _root.detach();
    _root.dispose();
    _pipeline.dispose();
    _focus.dispose();
  }
}
