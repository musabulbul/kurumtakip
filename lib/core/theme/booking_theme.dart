import 'package:flutter/material.dart';

import 'admin_theme.dart';

/// The customer-facing booking app uses the same design system as the admin
/// app (Material 3, Inter, shared tokens) with the Mebs brand colour.
ThemeData buildBookingTheme() => buildAdminTheme(seed: mebsBrandPink);
