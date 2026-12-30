import 'package:flutter/widgets.dart';

import 'app_spacing.dart';

/// Bottom system inset plus the page's design spacing.
double bottomContentInset(
  BuildContext context, {
  double spacing = AppSpacing.xl,
}) => MediaQuery.viewPaddingOf(context).bottom + spacing;

/// Bottom inset for top-level tab views hosted above the floating pill tab bar.
double floatingTabBarBottomInset(
  BuildContext context, {
  double extraSpacing = 112,
}) => MediaQuery.viewPaddingOf(context).bottom + extraSpacing;
