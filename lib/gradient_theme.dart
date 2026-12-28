import 'package:flutter/material.dart';

class GradientTheme extends ThemeExtension<GradientTheme> {
  final LinearGradient primary;
  final LinearGradient secondary;

  const GradientTheme({
    required this.primary,
    required this.secondary,
  });

  @override
  ThemeExtension<GradientTheme> copyWith() => this;

  @override
  ThemeExtension<GradientTheme> lerp(
      ThemeExtension<GradientTheme>? other, double t) {
    return this;
  }
}