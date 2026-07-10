import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'screens/home_page.dart';

class BeaconApp extends StatelessWidget {
  const BeaconApp({super.key});

  @override
  Widget build(BuildContext context) {
    return WithForegroundTask(
      child: MaterialApp(
        title: 'Beacon',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFF41424),
            brightness: Brightness.light,
          ),
          fontFamily: 'Roboto',
          scaffoldBackgroundColor: const Color(0xFFFFFBFA),
          useMaterial3: true,
        ),
        home: const BeaconHomePage(),
      ),
    );
  }
}
