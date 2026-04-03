import 'package:flutter/material.dart';
import 'screens/sprint_home.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SprintFATApp());
}

class SprintFATApp extends StatelessWidget {
  const SprintFATApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SprintFAT',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const SprintHomePage(),
    );
  }
}
