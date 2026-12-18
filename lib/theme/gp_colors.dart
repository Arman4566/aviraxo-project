import 'package:flutter/material.dart';

/// Aviraxo palette with two modes (light / dark) and a frosted-glass look.
///
/// Colours that change with the mode are getters, so they always return the value for the mode that is active
/// ([dark] is set by the app root before anything is built). Because they are not compile-time constants, widgets that
/// use them cannot be `const`; the root rebuilds the whole tree when the mode changes, so every screen follows.
class GPColors {
  /// Set by the app root. Do not set this from screens; use AppPrefs.I.setThemeMode instead.
  static bool dark = false;

  /// App style from Settings > General: 'standard' (orange), 'trending' (indigo) or 'modern' (teal).
  /// Set by the app root from AppPrefs.I.uiStyle.
  static String style = 'standard';

  // Brand (follows [style])
  static Color get primary => switch (style) {
        'trending' => dark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
        'modern' => dark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
        _ => dark ? const Color(0xFFFB923C) : const Color(0xFFEA580C), // links, focus, selected states (design guide: brand-primary-action)
      };
  static Color get primaryDeep => switch (style) {
        'trending' => dark ? const Color(0xFFA5B4FC) : const Color(0xFF3730A3),
        'modern' => dark ? const Color(0xFF5EEAD4) : const Color(0xFF115E59),
        _ => dark ? const Color(0xFFFDBA74) : const Color(0xFFC2410C), // emphasis text
      };
  static Color get tint => switch (style) {
        'trending' => dark ? const Color(0x40818CF8) : const Color(0x1F4F46E5),
        'modern' => dark ? const Color(0x402DD4BF) : const Color(0x1F0D9488),
        _ => dark ? const Color(0x40FB923C) : const Color(0x1FF59E0B), // selected cards, chips (see-through wash)
      };
  static const Color onPrimary = Colors.white;         // text/icons placed on primary
  static const Color accent = Color(0xFFF59E0B);       // yellow-amber: second series in charts, highlights
  static const Color commit = Color(0xFF16A34A);       // the one terminal action on a screen (Save, Charge, Collect)
  static const Color sandbox = Color(0xFF7C3AED);      // practice / test mode only
  static const Color highlight = Color(0xFFFEF08A);    // search match highlight (use with dark text)
  static const Color white = Colors.white;

  // Neutrals (text, lines, glass surfaces)
  static Color get ink => dark ? const Color(0xFFFFFBF2) : const Color(0xFF1C1917);           // main text
  static Color get ink2 => dark ? const Color(0xFFE7DCCB) : const Color(0xFF57534E);          // secondary text
  static Color get line => dark ? const Color(0xFF4A3F30) : const Color(0xFFF0E3CC);         // dividers and thin borders
  static Color get surface => dark ? const Color(0xF2261E14) : const Color(0xF2FFFFFF);       // cards: near-solid so numbers stay crisp
  static Color get bg => dark ? const Color(0xFF17120C) : const Color(0xFFFFFBF2);            // base colour behind the glass

  // Glass details
  static Color get glassEdge => dark ? const Color(0xFF4A3F30) : const Color(0xFFF0E3CC);     // bright rim of a glass panel
  static Color get glassSolid => dark ? const Color(0xFF261E14) : const Color(0xFFFFFFFF);    // where it must be opaque (menus)
  static Color get glassShadow => dark ? const Color(0x66000000) : const Color(0x141C1917);

  // Meaning (readable in both modes)
  static const Color success = Color(0xFF16A34A);      // money in, paid, verified (emerald)
  static const Color danger = Color(0xFFDC2626);       // void, out of stock, errors (hazard red)
  static const Color warning = Color(0xFFCA8A04);      // due soon, low stock (golden yellow)
  static const Color info = Color(0xFF0A8FD6);         // neutral information

  // Chart series (colour-blind friendly order)
  static const List<Color> series = [
    Color(0xFFEA580C), Color(0xFF16A34A), Color(0xFFEAB308), Color(0xFFC2410C), Color(0xFF84CC16), Color(0xFFF59E0B),
  ];
}
