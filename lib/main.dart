import 'package:flutter/material.dart';

import 'controllers/onda_chain_controller.dart';
import 'screens/onda_chat_screen.dart';

void main() {
  runApp(const TwinglOndaApp());
}

class TwinglOndaApp extends StatelessWidget {
  const TwinglOndaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TwinglOnda',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const _OndaHomeShell(),
    );
  }
}

class _OndaHomeShell extends StatefulWidget {
  const _OndaHomeShell();

  @override
  State<_OndaHomeShell> createState() => _OndaHomeShellState();
}

class _OndaHomeShellState extends State<_OndaHomeShell> {
  late final OndaChainController _ondaController = OndaChainController();

  @override
  void dispose() {
    _ondaController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OndaChatScreen(controller: _ondaController);
  }
}
