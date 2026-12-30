import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../providers/air_quality_provider.dart';
import '../providers/cleaning_services_provider.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/weather_provider.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/pristine_brand_mark.dart';
import 'air_quality_screen.dart';
import 'customer_login_screen.dart';
import 'firebase_auth_screen.dart';
import 'overview_screen.dart';
import 'profile_screen.dart';
import 'readings_screen.dart';
import 'services_screen.dart';
import 'settings_screen.dart';

/// HomeShell — Five-destination navigation shell:
///   0: Overview
///   1: Readings
///   2: Air Quality
///   3: Profile
///   4: Services
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;
  late DateTime _now;
  Timer? _clockTimer;

  static const List<({String label, IconData icon, IconData activeIcon})>
      _destinations = [
    (
      label: 'Overview',
      icon: Icons.dashboard_outlined,
      activeIcon: Icons.dashboard_rounded,
    ),
    (
      label: 'Readings',
      icon: Icons.sensors_outlined,
      activeIcon: Icons.sensors_rounded,
    ),
    (
      label: 'Air Quality',
      icon: Icons.air_outlined,
      activeIcon: Icons.air_rounded,
    ),
    (
      label: 'Profile',
      icon: Icons.person_outline_rounded,
      activeIcon: Icons.person_rounded,
    ),
    (
      label: 'Services',
      icon: Icons.cleaning_services_outlined,
      activeIcon: Icons.cleaning_services_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _now = DateTime.now();
      });
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  void _selectIndex(int index) {
    if (index < 0 || index >= _destinations.length) return;
    if (_selectedIndex == index) return;
    setState(() => _selectedIndex = index);
  }

  String _formatHeaderDate(DateTime dt) {
    final local = dt.toLocal();
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${weekdays[local.weekday - 1]}, ${local.day} ${months[local.month - 1]} ${local.year}';
  }

  String _formatHeaderTime(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  Future<void> _handleLogOut(
    CustomerAuthProvider auth,
    Esp32Provider esp32,
    SettingsProvider settings,
    CleaningServicesProvider services,
  ) async {
    await esp32.clearInMemorySessionOnLogout();
    settings.clearInMemorySessionOnLogout();
    services.clearInMemorySessionOnLogout();
    if (auth.status == CustomerAuthStatus.localDiagnosticFallback) {
      auth.exitLocalDiagnosticFallback();
      return;
    }
    await auth.logout();
  }

  void _handleSignIn(BuildContext context, CustomerAuthProvider auth) {
    if (auth.status == CustomerAuthStatus.localDiagnosticFallback) {
      auth.exitLocalDiagnosticFallback();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => auth.config.isConfigured
            ? const CustomerLoginScreen()
            : const FirebaseAuthScreen(),
      ),
    );
  }

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const SettingsScreen(standalone: true),
      ),
    );
  }

  Widget _buildActiveScreen() {
    switch (_selectedIndex) {
      case 0:
        return OverviewScreen(
          onOpenAirQuality: () => _selectIndex(2),
          onViewCleaningServices: () => _selectIndex(4),
        );
      case 1:
        return const ReadingsScreen();
      case 2:
        return const AirQualityScreen();
      case 3:
        return const ProfileScreen(embedded: true);
      case 4:
        return const ServicesScreen();
      default:
        return OverviewScreen(
          onOpenAirQuality: () => _selectIndex(2),
          onViewCleaningServices: () => _selectIndex(4),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final auth = context.watch<CustomerAuthProvider>();
    final settings = context.watch<SettingsProvider>();
    final services = context.read<CleaningServicesProvider>();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final useDesktopRail = screenWidth >= 840;
    final extendedRail = screenWidth >= 1120;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.f5): () {
          esp32.refresh();
          context.read<WeatherProvider>().refresh();
          context.read<AirQualityProvider>().refresh();
        },
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () {
          esp32.refresh();
          context.read<WeatherProvider>().refresh();
          context.read<AirQualityProvider>().refresh();
        },
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
            _selectIndex(0),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () =>
            _selectIndex(1),
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
            _selectIndex(2),
        const SingleActivator(LogicalKeyboardKey.digit4, alt: true): () =>
            _selectIndex(3),
        const SingleActivator(LogicalKeyboardKey.digit5, alt: true): () =>
            _selectIndex(4),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: AppTheme.bgDeep,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: AppTheme.primaryDarkBlue,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            toolbarHeight: 66,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(2),
              child: Container(
                height: 2,
                color: AppTheme.daylightBlue.withValues(alpha: 0.65),
              ),
            ),
            title: Row(
              children: [
                const PristineBrandMark(size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Pristine',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_formatHeaderDate(_now)} · ${_formatHeaderTime(_now)}',
                        key: const Key('header_date_time'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.lightSkyBlue.withValues(alpha: 0.90),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              DataSourceChip(
                mode: esp32.dataSourceMode,
                onDarkSurface: true,
                onTap: () => showDataSourceDialog(context),
              ),
              const SizedBox(width: 4),
              PopupMenuButton<String>(
                key: const Key('header_account_menu'),
                tooltip: 'Account & Settings',
                color: AppTheme.bgCard,
                surfaceTintColor: Colors.transparent,
                icon: const Icon(
                  Icons.account_circle_outlined,
                  color: AppTheme.sunriseYellow,
                  size: 25,
                ),
                onSelected: (value) {
                  switch (value) {
                    case 'sign_in':
                      _handleSignIn(context, auth);
                    case 'log_out':
                      _handleLogOut(auth, esp32, settings, services);
                    case 'settings':
                      _openSettings(context);
                  }
                },
                itemBuilder: (context) => [
                  if (!auth.isAuthenticated)
                    const PopupMenuItem<String>(
                      value: 'sign_in',
                      child: Row(
                        children: [
                          Icon(
                            Icons.login_rounded,
                            size: 18,
                            color: AppTheme.primaryDarkBlue,
                          ),
                          SizedBox(width: 10),
                          Text('Sign In'),
                        ],
                      ),
                    )
                  else
                    const PopupMenuItem<String>(
                      value: 'log_out',
                      child: Row(
                        children: [
                          Icon(
                            Icons.logout_rounded,
                            size: 18,
                            color: AppTheme.secondaryBlue,
                          ),
                          SizedBox(width: 10),
                          Text('Log Out'),
                        ],
                      ),
                    ),
                  const PopupMenuItem<String>(
                    value: 'settings',
                    child: Row(
                      children: [
                        Icon(
                          Icons.settings_outlined,
                          size: 18,
                          color: AppTheme.primaryDarkBlue,
                        ),
                        SizedBox(width: 10),
                        Text('Settings'),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: useDesktopRail
              ? Row(
                  children: [
                    NavigationRail(
                      key: const Key('pristine_nav_rail'),
                      selectedIndex: _selectedIndex,
                      onDestinationSelected: _selectIndex,
                      extended: extendedRail,
                      backgroundColor: AppTheme.primaryDarkBlue,
                      indicatorColor:
                          AppTheme.sunriseYellow.withValues(alpha: 0.18),
                      selectedIconTheme: const IconThemeData(
                        color: AppTheme.sunriseYellow,
                      ),
                      unselectedIconTheme: IconThemeData(
                        color: AppTheme.lightSkyBlue.withValues(alpha: 0.78),
                      ),
                      selectedLabelTextStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.sunriseYellow,
                      ),
                      unselectedLabelTextStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.lightSkyBlue.withValues(alpha: 0.78),
                      ),
                      destinations: _destinations
                          .map(
                            (d) => NavigationRailDestination(
                              icon: Icon(d.icon),
                              selectedIcon: Icon(d.activeIcon),
                              label: Text(d.label),
                            ),
                          )
                          .toList(growable: false),
                    ),
                    const VerticalDivider(
                      width: 1,
                      color: AppTheme.secondaryBlue,
                    ),
                    Expanded(child: _buildActiveScreen()),
                  ],
                )
              : _buildActiveScreen(),
          bottomNavigationBar: useDesktopRail
              ? null
              : Container(
                  decoration: const BoxDecoration(
                    color: AppTheme.primaryDarkBlue,
                    border: Border(
                      top: BorderSide(color: AppTheme.secondaryBlue, width: 1),
                    ),
                  ),
                  child: NavigationBar(
                    key: const Key('pristine_nav_bar'),
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: _selectIndex,
                    backgroundColor: AppTheme.primaryDarkBlue,
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    destinations: _destinations
                        .map(
                          (d) => NavigationDestination(
                            icon: Icon(d.icon),
                            selectedIcon: Icon(d.activeIcon),
                            label: d.label,
                          ),
                        )
                        .toList(growable: false),
                  ),
                ),
        ),
      ),
    );
  }
}
