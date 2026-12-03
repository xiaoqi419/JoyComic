/// Neutral elevation tokens for covers, cards, and floating actions.
library;

import 'package:flutter/material.dart';

class AppShadows {
  AppShadows._();

  static const List<BoxShadow> coverElevation = [
    BoxShadow(
      color: Color(0x38000000),
      blurRadius: 22,
      spreadRadius: -6,
      offset: Offset(0, 10),
    ),
    BoxShadow(
      color: Color(0x14000000),
      blurRadius: 36,
      spreadRadius: -10,
      offset: Offset(0, 6),
    ),
  ];

  static const List<BoxShadow> card = [
    BoxShadow(
      color: Color(0x16000000),
      blurRadius: 14,
      spreadRadius: -4,
      offset: Offset(0, 4),
    ),
  ];

  static const List<BoxShadow> glassPill = [
    BoxShadow(
      color: Color(0x1E000000),
      blurRadius: 24,
      spreadRadius: -4,
      offset: Offset(0, 8),
    ),
    BoxShadow(
      color: Color(0x0D000000),
      blurRadius: 8,
      spreadRadius: -2,
      offset: Offset(0, 2),
    ),
  ];

  static const List<BoxShadow> actionBar = [
    BoxShadow(
      color: Color(0x55000000),
      blurRadius: 20,
      spreadRadius: -2,
      offset: Offset(0, -6),
    ),
  ];
}
