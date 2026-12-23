import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';

final Set<String> _loadedLibraries = {};

/// Runs a deferred library's `loadLibrary` once; later calls with the same
/// [name] return at once.
Future<void> loadDeferred(String name, Future<void> Function() load) async {
  if (_loadedLibraries.contains(name)) return;
  await load();
  _loadedLibraries.add(name);
}

/// Shows a part of the app that is downloaded the first time it's needed
/// (a `deferred as` import on the web). A quiet spinner covers the moment it
/// takes; after that it opens at once.
class DeferredWidget extends StatefulWidget {
  const DeferredWidget({super.key, required this.name, required this.load, required this.builder});

  /// Names the library, so it is fetched once.
  final String name;

  /// The library's `loadLibrary`.
  final Future<void> Function() load;
  final Widget Function() builder;

  @override
  State<DeferredWidget> createState() => _DeferredWidgetState();
}

class _DeferredWidgetState extends State<DeferredWidget> {
  late bool _ready = _loadedLibraries.contains(widget.name);
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (!_ready) _start();
  }

  void _start() {
    loadDeferred(widget.name, widget.load).then((_) {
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
