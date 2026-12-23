import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';

/// Shows a part of the app that is downloaded the first time it's needed
/// (a `deferred as` import on the web). A quiet spinner covers the moment it
/// takes; after that it opens at once.
class DeferredWidget extends StatefulWidget {
  const DeferredWidget({super.key, required this.load, required this.builder});

  /// The library's `loadLibrary`.
  final Future<void> Function() load;
  final Widget Function() builder;

  static final Set<Object> _loaded = {};

  @override
  State<DeferredWidget> createState() => _DeferredWidgetState();
}

class _DeferredWidgetState extends State<DeferredWidget> {
  late bool _ready = DeferredWidget._loaded.contains(widget.load);
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (!_ready) _start();
  }

  void _start() {
    widget.load().then((_) {
      DeferredWidget._loaded.add(widget.load);
      if (mounted) setState(() => _ready = true);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.builder();
    final p = context.palette;
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Couldn\'t load this part of the app.', style: context.text.bodyLarge),
            const SizedBox(height: Gap.s),
            TextButton(
              onPressed: () {
                setState(() => _error = null);
                _start();
              },
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    return Center(
      child: SizedBox(
        width: 28,
        height: 28,
        child: CircularProgressIndicator(strokeWidth: 3, color: p.moss),
      ),
    );
  }
}
