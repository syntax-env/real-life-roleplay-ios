import 'package:flutter/material.dart';
import 'screens/launcher_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RealLifeRoleplayApp());
}

class RealLifeRoleplayApp extends StatelessWidget {
  const RealLifeRoleplayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Real Life Roleplay',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1A6BFF),
          brightness: Brightness.dark,
        ),
      ),
      home: const LauncherShell(),
    );
  }
}
