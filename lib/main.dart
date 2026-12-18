import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:graphql_flutter/graphql_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

// --- IMPORTS FILE KAMU ---
import 'package:qrypta/src/core/config/config_validator.dart';
import 'package:qrypta/src/core/config/config_error_app.dart';
import 'package:qrypta/src/core/config/theme/app_theme.dart';
import 'package:qrypta/src/core/providers/foundation_providers.dart';
import 'package:qrypta/src/core/services/network/network_health_service.dart';
import 'package:qrypta/src/core/services/sync/startup_sync_coordinator.dart';
import 'package:qrypta/src/core/utils/qa_telemetry.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/auth_providers.dart';
import 'package:qrypta/src/features/authentication/presentation/screens/auth_wrapper.dart';
import 'package:qrypta/src/features/authentication/presentation/screens/pin_verification_screen.dart';
import 'package:qrypta/src/features/home/presentation/screens/home_screen.dart';

// Import the canonical graphqlClientProvider
import 'package:qrypta/src/core/graphql/graphql_provider.dart'
    as app_graphql_provider;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Global error trace untuk build --release (Tahap 2 Jalur B / OBS-01)
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    QaTelemetry.logError(
      'flutter_error',
      details.exception,
      stack: details.stack,
      meta: {'library': details.library ?? 'unknown'},
    );
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    QaTelemetry.logError('platform_error', error, stack: stack);
    debugPrint('Uncaught platform error: $error');
    return false;
  };

  qaLog('app_boot', 'starting');

  // Validate compile-time configuration against Golden Rule R5
  try {
    ConfigValidator.validate();
    qaLog('config_validate', 'ok');
  } on ConfigValidationException catch (e) {
    qaLog('config_validate', 'error', meta: {'errorType': e.runtimeType.toString()});
    debugPrint("Configuration Validation Failed (R5):\n$e");
    runApp(ConfigErrorApp(exception: e));
    return;
  }

  // Initialize Hive and open default stores.
  try {
    await Hive.initFlutter();
    await Hive.openBox('graphqlClientStore');
    await Hive.openBox('tx_intents');
    await Hive.openBox('outbox_box');
    await Hive.openBox('audit_transactions_box');
    await Hive.openBox('btid_credential_box');
    qaLog('hive_init', 'ok');
  } on Object catch (e) {
    QaTelemetry.logError('hive_init', e);
    debugPrint("Warning: Gagal inisialisasi Hive: $e");
  }

  final sharedPrefs = await SharedPreferences.getInstance();

  // The container will now create the GraphQL client using its provider.
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(sharedPrefs),
    ],
  );

  // Read the client from the provider to pass it to the GraphQLProvider widget.
  final qlClient = container.read(app_graphql_provider.graphqlClientProvider);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: GraphQLProvider(
        client: ValueNotifier(qlClient),
        child: const MyApp(),
      ),
    ),
  );
}

// 1. Root Widget Aplikasi
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Qrypta',
      theme: AppTheme.darkTheme,
      debugShowCheckedModeBanner: false,
      home: const Initializer(),
    );
  }
}

// 2. Layar Inisialisasi
class Initializer extends ConsumerStatefulWidget {
  const Initializer({super.key});

  @override
  ConsumerState<Initializer> createState() => _InitializerState();
}

class _InitializerState extends ConsumerState<Initializer> {
  String? _initError;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      // Inisialisasi migrasi data audit warisan (Phase 2.4)
      try {
        await ref.read(auditMigrationServiceProvider).migrateAuditStore();
      } on Object catch (e) {
        debugPrint("Warning: Audit migration store init: $e");
      }

      // Cek status login
      await ref.read(authStateProvider.future);

      // Jalankan recovery transaksi tertunda & mulai outbox periodic sync (P0 #2 & #4)
      await ref.read(startupSyncCoordinatorProvider).initializeOnStartup();

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const AppLockWrapper()),
        );
      }
    } on Object catch (e, stack) {
      debugPrint("Error during initialization: $e\n$stack");
      if (mounted) {
        setState(() {
          _initError = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initError != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline, color: Colors.redAccent, size: 48),
                const SizedBox(height: 16),
                const Text(
                  'Gagal memuat inisialisasi aplikasi',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  _initError!,
                  style: const TextStyle(color: Colors.grey, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _initError = null;
                    });
                    _initialize();
                  },
                  child: const Text('Coba Lagi'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return const Scaffold(
      backgroundColor: Colors.black, // Biar tidak putih silau saat loading
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

// 3. Wrapper Utama (App Lock Logic)
class AppLockWrapper extends ConsumerStatefulWidget {
  const AppLockWrapper({super.key});

  @override
  ConsumerState<AppLockWrapper> createState() => _AppLockWrapperState();
}

class _AppLockWrapperState extends ConsumerState<AppLockWrapper>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // Kunci aplikasi jika user keluar atau minimize app
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      final hasWallet = ref.read(authStateProvider).value ?? false;
      if (hasWallet) {
        ref.read(appLockProvider.notifier).lock();
      }
    } else if (state == AppLifecycleState.resumed) {
      qaLog('app_lifecycle', 'resumed');
      unawaited(ref.read(networkHealthProvider.notifier).checkHealth());
      unawaited(ref.read(startupSyncCoordinatorProvider).onAppResumed());
    }
  }

  void _handleUnlock() {
    ref.read(appLockProvider.notifier).unlock();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<NetworkHealthReport>(networkHealthProvider, (previous, next) {
      final ezsignRecovered = next.ezsignStatus == ComponentStatus.healthy &&
          previous?.ezsignStatus != ComponentStatus.healthy;
      final rpcRecovered = next.rpcStatus == ComponentStatus.healthy &&
          previous?.rpcStatus != ComponentStatus.healthy;
      if (ezsignRecovered || rpcRecovered) {
        unawaited(
          ref.read(startupSyncCoordinatorProvider).onNetworkRecovered(
                rpcHealthy: rpcRecovered,
                ezsignHealthy: ezsignRecovered,
              ),
        );
      }
    });

    final authState = ref.watch(authStateProvider);
    final isLocked = ref.watch(appLockProvider);

    return authState.when(
      data: (hasWallet) {
        if (!hasWallet) {
          return const AuthWrapper();
        }

        if (isLocked) {
          return PinVerificationScreen(
            title: 'Enter PIN',
            subtitle: 'Unlock Qrypta Wallet',
            onVerificationSuccess: _handleUnlock,
            // Callback error simpel
            onVerificationFailed: (attempts) {
              debugPrint("Gagal unlock. Percobaan: $attempts");
            },
          );
        } else {
          return const HomeScreen();
        }
      },
      loading:
          () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (err, stack) => Scaffold(body: Center(child: Text('Error: $err'))),
    );
  }
}

// 4. Provider AppLock
final appLockProvider = StateNotifierProvider<AppLockNotifier, bool>((ref) {
  return AppLockNotifier();
});

class AppLockNotifier extends StateNotifier<bool> {
  AppLockNotifier() : super(true); // Default terkunci

  void lock() => state = true;
  void unlock() => state = false;
}
