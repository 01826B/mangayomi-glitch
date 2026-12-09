import 'package:material_ui/material_ui.dart';

class NovelRetainedHtmlGlitch extends StatefulWidget {
  const NovelRetainedHtmlGlitch({
    super.key,
    required this.revision,
    required this.builder,
  });
  final Object revision;
  final WidgetBuilder builder;
  @override
  State<NovelRetainedHtmlGlitch> createState() => _RetainedState();
}

class _RetainedState extends State<NovelRetainedHtmlGlitch> {
  Object? _revision;
  Widget? _child;
  @override
  Widget build(BuildContext context) {
    final revision = (
      widget.revision,
      Theme.of(context),
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    if (_revision != revision) {
      _revision = revision;
      _child = widget.builder(context);
    }
    return _child!;
  }
}
