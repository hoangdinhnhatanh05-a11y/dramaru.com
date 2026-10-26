import 'package:flutter/material.dart';

// Shared colors of the app, taken from the original mini-drama design.
const kAccent = Color.fromRGBO(254, 44, 85, 1);
const kGold = Color.fromRGBO(255, 193, 7, 1);
const kVipGold = Color.fromRGBO(255, 221, 153, 1);
const kBackground = Color(0xFF0E0E12);
const kSurface = Color(0xFF1A1A21);
const kMuted = Color.fromRGBO(255, 255, 255, 0.6);

final appTheme = ThemeData(
  brightness: Brightness.dark,
  colorScheme: ColorScheme.fromSeed(
    seedColor: kAccent,
    brightness: Brightness.dark,
  ).copyWith(primary: kAccent, surface: kSurface),
  scaffoldBackgroundColor: kBackground,
  appBarTheme: const AppBarTheme(
    backgroundColor: kBackground,
    elevation: 0,
    centerTitle: true,
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: kAccent,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  ),
);
