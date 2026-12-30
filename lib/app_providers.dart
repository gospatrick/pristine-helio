import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'providers/air_quality_provider.dart';
import 'providers/cleaning_services_provider.dart';
import 'providers/customer_auth_provider.dart';
import 'providers/dashboard_config_provider.dart';
import 'providers/esp32_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/weather_provider.dart';
import 'services/cleaning_services_repository.dart';
import 'services/customer_auth_service.dart';
import 'services/esp32_service.dart';
import 'services/firebase_realtime_service.dart';
import 'services/open_meteo_air_quality_service.dart';
import 'services/open_meteo_weather_service.dart';

/// AppProviders — single root provider registry shared across the application.
class AppProviders extends StatelessWidget {
  final Widget child;
  final Esp32Transport? esp32Transport;
  final FirebaseRealtimeService? firebaseRealtimeService;
  final CustomerAuthService? customerAuthService;
  final CleaningServicesRepository? cleaningServicesRepository;
  final OpenMeteoWeatherService? weatherService;
  final OpenMeteoAirQualityService? airQualityService;
  final Duration? esp32PollInterval;
  final bool autoLoadAuth;
  final bool autoFetchEnvironmental;
  final bool? allowSampleCleaningProviders;

  const AppProviders({
    super.key,
    required this.child,
    this.esp32Transport,
    this.firebaseRealtimeService,
    this.customerAuthService,
    this.cleaningServicesRepository,
    this.weatherService,
    this.airQualityService,
    this.esp32PollInterval,
    this.autoLoadAuth = true,
    this.autoFetchEnvironmental = true,
    this.allowSampleCleaningProviders,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SettingsProvider()..load()),
        ChangeNotifierProvider(
          create: (_) => DashboardConfigProvider()..load(),
        ),
        ChangeNotifierProvider(
          create: (_) => WeatherProvider(
            service: weatherService,
            autoFetch: autoFetchEnvironmental,
          )..load(),
        ),
        ChangeNotifierProvider(
          create: (_) => AirQualityProvider(
            service: airQualityService,
            autoFetch: autoFetchEnvironmental,
          )..load(),
        ),
        ChangeNotifierProvider(
          create: (_) => Esp32Provider(
            transport: esp32Transport,
            firebaseService: firebaseRealtimeService,
            pollInterval: esp32PollInterval ?? const Duration(seconds: 4),
          )..load(),
        ),
        ChangeNotifierProxyProvider<Esp32Provider, CustomerAuthProvider>(
          create: (ctx) {
            final esp32 = ctx.read<Esp32Provider>();
            final auth = CustomerAuthProvider(service: customerAuthService);
            if (autoLoadAuth) {
              unawaited(() async {
                await esp32.ready;
                await auth.load(esp32.firebaseConfig);
              }());
            }
            return auth;
          },
          update: (_, esp32, auth) => auth!..updateConfig(esp32.firebaseConfig),
        ),
        ChangeNotifierProxyProvider2<Esp32Provider, CustomerAuthProvider,
            CleaningServicesProvider>(
          create: (ctx) {
            final esp32 = ctx.read<Esp32Provider>();
            final auth = ctx.read<CustomerAuthProvider>();
            final services = CleaningServicesProvider(
              repository: cleaningServicesRepository,
              allowDevelopmentSamples: allowSampleCleaningProviders ?? true,
            );
            unawaited(() async {
              await esp32.ready;
              await services.syncContext(
                esp32.firebaseConfig,
                idToken: auth.session?.idToken,
                customerUid: auth.session?.uid,
              );
            }());
            return services;
          },
          update: (_, esp32, auth, services) {
            if (services == null) {
              return CleaningServicesProvider(
                repository: cleaningServicesRepository,
                allowDevelopmentSamples: allowSampleCleaningProviders ?? true,
              );
            }
            if (esp32.firebaseConfig.isConfigured && auth.isAuthenticated) {
              unawaited(
                services.syncContext(
                  esp32.firebaseConfig,
                  idToken: auth.session?.idToken,
                  customerUid: auth.session?.uid,
                ),
              );
            }
            return services;
          },
        ),
      ],
      child: child,
    );
  }
}
