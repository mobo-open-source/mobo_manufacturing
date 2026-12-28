import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';

import '../../../../../Dashboard/services/settings_storage_service.dart';
import '../../BoM/bloc/bom_bloc.dart';
import '../../BoM/bloc/bom_event.dart';
import '../../BoM/service/bom_service.dart';
import '../../DashboardHome/bloc/dashboard_bloc.dart';
import '../../DashboardHome/bloc/dashboard_event.dart';
import '../../DashboardHome/service/dashboard_service.dart';
import '../../MO/pages/MoForm/bloc/mo_form/mo_form_bloc.dart';
import '../../MO/pages/MoForm/bloc/product_move/product_move_bloc.dart';
import '../../MO/pages/MoForm/bloc/traceability/traceability_bloc.dart';
import '../../MO/pages/MoForm/service/mo_form_service.dart';
import '../../MO/pages/MoList/bloc/create_mo_bloc.dart';
import '../../MO/pages/MoList/bloc/mo_list_bloc.dart';
import '../../MO/pages/MoList/bloc/mo_list_event.dart';
import '../../core/company/providers/company_provider.dart';
import '../../MO/pages/MoList/service/mo_list_service.dart';
import '../../MO/services/manufacturing_order_service.dart';
import '../../Scrap/bloc/scrap_bloc.dart';
import '../../Scrap/bloc/scrap_event.dart';
import '../../WorkOrders/providers/work_order_provider.dart';
import '../../WorkOrders/service/work_order_service.dart';

/// Central bootstrapper responsible for injecting global Providers and Blocs.
///
/// This class ensures that all required application-wide state managers
/// (Providers and BLoCs) are initialized and available in the widget tree.
///
/// Responsibilities:
///   • Register global ChangeNotifiers (e.g., WorkOrderProvider)
///   • Register feature-specific Blocs (MO, Scrap, Traceability, etc.)
///   • Control eager vs lazy initialization of dependencies
///   • Provide helper method to refresh core blocs when needed
///
/// Usage:
///   Wrap the root widget with [AppBootstrapper.provideAll]
///
/// Example:
///   return AppBootstrapper.provideAll(
///     child: MyApp(),
///   );
class AppBootstrapper {
  /// Wraps the given widget with all required Providers and BlocProviders.
  ///
  /// Initializes application-wide dependencies and injects them into the
  /// widget tree using MultiProvider and MultiBlocProvider.
  ///
  /// Initialization Behavior:
  ///   • WorkOrderProvider → eagerly initialized and preloaded
  ///   • MOListBloc → eagerly loads first page of Manufacturing Orders
  ///   • ScrapBloc → eagerly loads first page of Scrap items
  ///   • BomBloc → lazily created; its tab loads it when first opened
  ///   • DashboardBloc → lazily created; the dashboard tab loads it when opened
  ///   • Other Blocs → lazily initialized when first accessed
  ///
  /// Parameters:
  ///   • [child] - Root widget that requires access to global providers/blocs
  ///
  /// Returns:
  ///   A widget tree wrapped with required dependency providers.
  static Widget provideAll({required Widget child}) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (context) {
            final provider = WorkOrderProvider(WorkOrderService());
            provider.initialize();

            return provider;
          },
          lazy: false,
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<MOListBloc>(
            create: (context) =>
                MOListBloc(ManufacturingOrderService())
                  ..add(const FetchMOList(page: 0)),
            lazy: false,
          ),

          BlocProvider<MoFormBloc>(
            create: (context) =>
                MoFormBloc(MoFormService(), SettingsStorageService()),
            lazy: true,
          ),

          BlocProvider<CreateMOBloC>(
            create: (context) => CreateMOBloC(MoListService()),
            lazy: true,
          ),

          BlocProvider<ProductMoveBloc>(
            create: (context) => ProductMoveBloc(moItem: [], moveProducts: []),
            lazy: true,
          ),

          BlocProvider<TraceabilityBloc>(
            create: (context) => TraceabilityBloc(moItem: [], moveProducts: []),
            lazy: true,
          ),
          BlocProvider<ScrapBloc>(
            create: (context) =>
                ScrapBloc()..add(const LoadScrapItems(page: 0)),
            lazy: false,
          ),

          // Lazy: a tab nobody opens costs no request. The BoM page asks for
          // its first page itself, and `BomReloaded` below only refetches a
          // list that was loaded before.
          BlocProvider<BomBloc>(
            create: (context) => BomBloc(BomService()),
            lazy: true,
          ),

          // Lazy as well: the dashboard asks for its numbers when it opens, and
          // `DashboardReloaded` below only reloads a dashboard that was.
          BlocProvider<DashboardBloc>(
            create: (context) => DashboardBloc(DashboardService()),
            lazy: true,
          ),
        ],
        child: child,
      ),
    );
  }

  /// Reloads critical application data across main feature blocs.
  ///
  /// Typically used after:
  ///   • Login / Logout
  ///   • Company switch
  ///   • Manual refresh triggers
  ///
  /// Actions Performed:
  ///   • Rebuilds the company context (company list + selection)
  ///   • Reloads Manufacturing Order list (page 0)
  ///   • Reloads Scrap items list (page 0)
  ///   • Reloads the Bill of Materials list (page 0), if it was ever opened
  ///   • Reloads the dashboard's numbers, if it was ever opened
  ///   • Re-initializes Work Order provider data
  ///
  /// Parameters:
  ///   • [context] - Build context used to access registered blocs/providers
  static Future<void> reloadAppBlocs(BuildContext context) async {
    // Everything is read up front: `context` must not be touched after the
    // await below.
    final companyProvider = context.read<CompanyProvider>();
    final moListBloc = context.read<MOListBloc>();
    final scrapBloc = context.read<ScrapBloc>();
    final bomBloc = context.read<BomBloc>();
    final dashboardBloc = context.read<DashboardBloc>();
    final workOrderProvider = context.read<WorkOrderProvider>();

    // Companies first — it rebuilds the company context that decides the
    // `allowed_company_ids` sent with every request below.
    //
    // It is also the only thing that refills the company selector, and the
    // login screens used to skip it: `CompanyProvider` is created once in
    // `main.dart`, where it initializes against a session that does not exist
    // yet, and a logout clears it via [resetAppState]. So after a fresh login
    // the selector was stuck on "No companies" until the app was restarted.
    await companyProvider.initialize();

    moListBloc.add(const FetchMOList(page: 0));
    scrapBloc.add(LoadScrapItems(page: 0));
    bomBloc.add(const BomReloaded());
    dashboardBloc.add(const DashboardReloaded());
    workOrderProvider.initialize();
  }

  /// Discards all in-tree state belonging to the account being left behind.
  ///
  /// Every bloc and provider registered by [provideAll] sits *above* the
  /// navigator, so the `pushAndRemoveUntil` that follows an account switch or a
  /// logout does not dispose any of them. Unless their state is cleared here the
  /// incoming user is shown the outgoing user's manufacturing orders, work
  /// orders, scrap, bills of materials and companies — indefinitely if the
  /// first refetch fails.
  ///
  /// Must be called *before* the new session is activated, so nothing in the
  /// tree can render a half switched state, and paired with
  /// [reloadAppBlocs] once the new session is live.
  static void resetAppState(BuildContext context) {
    context.read<MOListBloc>().add(const ResetMOList());
    context.read<ScrapBloc>().add(const ResetScrap());
    context.read<BomBloc>().add(const BomReset());
    context.read<DashboardBloc>().add(const DashboardReset());
    context.read<WorkOrderProvider>().reset();
    context.read<CompanyProvider>().reset();
  }
}
