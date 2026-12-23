// The top players at each speed (settled ratings only).

import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../ui/widgets.dart';
import 'online_api.dart';

class LeaderboardScreen extends StatefulWidget {
  const LeaderboardScreen({super.key, required this.api, this.speed = 'blitz', this.myId});

  final OnlineApi api;
  final String speed;

  /// This account's player, shown in bold when listed.
  final String? myId;

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen> {
  late String _speed = widget.speed;
  List<OnlinePlayer>? _players;
  String? _error;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final n = ++_asked;
    setState(() {
      _players = null;
      _error = null;
    });
    try {
      final list = await widget.api.leaderboard(_speed);
      if (mounted && n == _asked) setState(() => _players = list);
    } on ApiException catch (e) {
      if (mounted && n == _asked) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final players = _players;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Leaderboard', style: context.text.titleLarge)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Gap.xl),
          children: [
            Readable(
              maxWidth: 600,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'The strongest players on Learn Chess. Ratings show here once they have settled, after a few rated games.',
                    style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
                  ),
                  const SizedBox(height: Gap.l),
                  Wrap(
                    spacing: Gap.s,
                    runSpacing: Gap.s,
                    children: [
                      for (final s in onlineSpeeds)
                        ChoiceChip(
                          key: Key('leaderboard-$s'),
                          label: Text(speedWord(s)),
                          selected: s == _speed,
                          onSelected: (_) {
                            if (s == _speed) return;
                            _speed = s;
                            _load();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: Gap.l),
                  if (_error != null)
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(_error!, style: context.text.bodyMedium),
                          const SizedBox(height: Gap.m),
                          BigButton(label: 'Try again', outlined: true, onPressed: _load),
                        ],
                      ),
                    )
                  else if (players == null)
                    const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CircularProgressIndicator()))
                  else if (players.isEmpty)
                    Text('Nobody here yet at this speed. Play a few rated games and you could be first.',
                        style: context.text.bodyMedium!.copyWith(color: p.inkSoft))
                  else
                    Panel(
                      padding: const EdgeInsets.symmetric(vertical: Gap.s),
                      child: Column(
                        children: [
                          for (var i = 0; i < players.length; i++)
                            ListTile(
                              key: Key('leaderboard-row-${players[i].id}'),
                              dense: true,
                              leading: SizedBox(
                                width: 32,
                                child: Text('${i + 1}',
                                    textAlign: TextAlign.right, style: context.text.titleMedium!.copyWith(color: p.inkSoft)),
                              ),
                              title: Text(
                                players[i].username,
                                style: context.text.titleMedium!.copyWith(
                                    color: players[i].id == widget.myId ? p.moss : p.ink),
                              ),
                              trailing: Text(players[i].rating(_speed).text, style: context.text.titleMedium),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
