import 'package:material_ui/material_ui.dart';

import 'live_game.dart';

/// The board, clocks and controls for one live game against a person.
class OnlineGameScreen extends StatefulWidget {
  const OnlineGameScreen({super.key, required this.game});

  final LiveGame game;

  @override
  State<OnlineGameScreen> createState() => _OnlineGameScreenState();
}

class _OnlineGameScreenState extends State<OnlineGameScreen> {
  @override
  Widget build(BuildContext context) => const Scaffold();
}
