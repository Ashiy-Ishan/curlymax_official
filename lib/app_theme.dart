import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppAppearance extends ValueNotifier<ThemeMode> {
  AppAppearance(this.prefs)
    : super(
        ThemeMode.values.firstWhere(
          (mode) => mode.name == prefs.getString('appearance'),
          orElse: () => ThemeMode.system,
        ),
      );
  final SharedPreferences prefs;
  Future<void> select(ThemeMode mode) async {
    await prefs.setString('appearance', mode.name);
    value = mode;
  }
}

ThemeData curlyTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: dark ? const Color(0xFFCEFF5E) : const Color(0xFF6D28D2),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFCEFF5E) : const Color(0xFF6D28D2),
        onPrimary: dark ? const Color(0xFF11180E) : Colors.white,
        primaryContainer: dark
            ? const Color(0xFF33481F)
            : const Color(0xFFEDE5FC),
        onPrimaryContainer: dark
            ? const Color(0xFFE9FFC5)
            : const Color(0xFF351071),
        secondary: dark ? const Color(0xFFB5D38A) : const Color(0xFF5D4D86),
        surface: dark ? const Color(0xFF0A0D08) : Colors.white,
        onSurface: dark ? Colors.white : const Color(0xFF2A2B3F),
        onSurfaceVariant: dark
            ? const Color(0xFF9AA396)
            : const Color(0xFF59596A),
        surfaceContainerLow: dark
            ? const Color(0xFF161B13)
            : const Color(0xFFF6F7F9),
        surfaceContainer: dark
            ? const Color(0xFF1C2318)
            : const Color(0xFFF1EFF7),
        surfaceContainerHigh: dark
            ? const Color(0xFF252E20)
            : const Color(0xFFEDE9F5),
        outline: dark ? const Color(0xFF9AA396) : const Color(0xFF747386),
        outlineVariant: dark
            ? const Color(0xFF262D22)
            : const Color(0xFFDFDCE7),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF11180E) : scheme.surface,
      indicatorColor: scheme.primaryContainer,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    textTheme: const TextTheme(
      headlineLarge: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -1),
      headlineMedium: TextStyle(fontWeight: FontWeight.w700),
      titleLarge: TextStyle(fontWeight: FontWeight.w700),
    ),
  );
}

class AppearanceScope extends InheritedNotifier<AppAppearance> {
  const AppearanceScope({
    super.key,
    required AppAppearance appearance,
    required super.child,
  }) : super(notifier: appearance);
  static AppAppearance? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

class AppearancePicker extends StatelessWidget {
  const AppearancePicker({super.key});
  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.of(context);
    if (appearance == null) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.palette_outlined),
      title: const Text('Appearance'),
      trailing: DropdownButton<ThemeMode>(
        value: appearance.value,
        onChanged: (mode) {
          if (mode != null) appearance.select(mode);
        },
        items: const [
          DropdownMenuItem(value: ThemeMode.system, child: Text('System')),
          DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
          DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
        ],
      ),
    );
  }
}
