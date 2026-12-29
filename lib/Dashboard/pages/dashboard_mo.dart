import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_snake_navigationbar/flutter_snake_navigationbar.dart';
import 'package:hugeicons/hugeicons.dart';

import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../BoM/pages/bom_list_page.dart';
import '../../DashboardHome/dashboard_navigation.dart';
import '../../DashboardHome/model/dashboard_models.dart';
import '../../DashboardHome/pages/dashboard_link_screen.dart';
import '../../DashboardHome/pages/dashboard_page.dart';
import '../../WorkCenters/pages/work_center_list_page.dart'
    show workCenterRoute;
import '../../DashboardHome/widgets/dashboard_greeting.dart';
import '../../DashboardHome/widgets/dashboard_speed_dial.dart';
import '../../LoginPage/services/storage_service.dart';
import '../../MO/pages/MoList/pages/mo_list.dart';
import '../../Rating/review_service.dart';
import '../../Scrap/pages/scrap_list_page.dart';
import '../../WorkOrders/pages/work_order_list_page.dart';
import '../../core/company/infrastructure/company_refresh_bus.dart';
import '../../core/company/providers/company_provider.dart';
import '../../core/company/widgets/company_selector_widget.dart';
import '../../core/providers/motion_provider.dart';
import '../../service/offline_lists.dart';
import '../../shared/utils/image_utils.dart' show decodeBinaryImage;
import '../../shared/widgets/snackbar.dart';
import '../infrastructure/profile_refresh_bus.dart';
import '../models/profile.dart';
import '../services/app_bootstrapper.dart';
import '../services/profile_service.dart';
import '../widgets/profile_avatar.dart';

import '../../shared/widgets/app_update_alert.dart';
import 'configuration.dart';

/// Main dashboard screen of the manufacturing app.
///
/// Serves as the central hub after login, featuring:
/// - Bottom navigation with the Dashboard, Manufacturing Orders (MO), Work
///   Orders, Scrap and Bills of Materials (BoM)
/// - Top app bar with company selector and profile avatar
/// - Real-time profile & company refresh via event buses
/// - In-app review prompt after initial usage
/// - Back-button handling (reset to home or exit app)
///
/// Uses snake-style navigation bar and supports dark/light themes + motion reduction.
class DashboardMoPage extends StatefulWidget {
  const DashboardMoPage({super.key});

  @override
  State<DashboardMoPage> createState() => _DashboardMoPageState();
}

class _DashboardMoPageState extends State<DashboardMoPage> {
  int _currentIndex = 0;
  late StorageService storageService;
  List<Profile> profiles = [];
  String profileImageUrl = '';

  /// The page of the tab at [index] in the bottom bar (see [ShellTab]).
  ///
  /// Built on demand — a tab nobody opens is never created — and rebuilt on
  /// every switch, which is what lets each list refresh itself on opening.
  Widget _pageAt(int index) => switch (index) {
    ShellTab.manufacturingOrders => const MOListPage(),
    ShellTab.workOrders => const WorkOrderListPage(),
    ShellTab.scrap => const ScrapListPage(),
    ShellTab.billsOfMaterials => const BomListPage(),
    _ => DashboardPage(
      userName: userName,
      userAvatar: DashboardAvatar(
        imageBytes: profileImageBytes,
        // The picture comes with the profile, a moment after the name.
        loading: _profileLoading,
      ),
      userLoading: _userInfoLoading,
      onOpen: _openFromDashboard,
    ),
  };
  Uint8List? profileImageBytes;
  String mail = 'Unknown';
  String userName = 'Unknown';

  /// The greeting waits on the user's name and picture: true until the stored
  /// name has been read or the profile request has finished, answered or not.
  bool _userInfoLoading = true;

  /// The profile picture of the top bar is shimmering until the first profile
  /// request has finished, answered or not. Later reloads leave it alone.
  bool _profileLoading = true;
  List<dynamic> loggedInUsers = [];
  late final StreamSubscription profileSub;
  late final StreamSubscription companySub;

  final List<String> _titles = const [
    "Dashboard",
    "Manufacturing Orders",
    "Bill of Materials",
    "Work Orders",
    "Scrap Items",
  ];

  @override
  void initState() {
    super.initState();
    storageService = StorageService();
    _primeUserName();

    // Listen for profile refresh events
    profileSub = ProfileRefreshBus.onProfileRefresh.listen((_) {
      if (!mounted) return;
      loadProfile();
    });

    // Listen for company refresh events
    companySub = CompanyRefreshBus.stream.listen((_) async {
      if (!mounted) return;
      await AppBootstrapper.reloadAppBlocs(context);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        loadProfile();
        if (mounted) {
          ReviewService().checkAndShowRating(context);
        }
      });
    });
  }

  /// Opens the list a dashboard card leads to, filtered to what it counted, on
  /// a screen of its own — the dashboard stays where it is, behind it, and a
  /// back arrow returns to it.
  void _openFromDashboard(DashboardLink link) {
    Navigator.of(
      context,
    ).push<void>(workCenterRoute(context, DashboardLinkScreen(link: link)));
  }

  /// Greets by name from the first frame: the profile request takes a moment,
  /// but the name was stored when the user signed in.
  Future<void> _primeUserName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString('userName') ?? '';
      if (!mounted || stored.trim().isEmpty) return;
      // A profile that already answered is the fresher word.
      setState(() {
        if (userName == 'Unknown') userName = stored;
        _userInfoLoading = false;
      });
    } catch (_) {
      // No stored name: the greeting simply has none until the profile loads.
    }
  }

  /// Loads current user profile and updates avatar + account data.
  ///
  /// Also refreshes the offline lists, fetches profile from backend,
  /// decodes avatar if available, and syncs it to stored accounts.
  Future<void> loadProfile() async {
    try {
      await _fetchProfile();
    } finally {
      // Answered or not, the greeting stops waiting.
      if (mounted && (_userInfoLoading || _profileLoading)) {
        setState(() {
          _userInfoLoading = false;
          _profileLoading = false;
        });
      }
    }
  }

  Future<void> _fetchProfile() async {
    // Not awaited: the pickers' lists are refreshed behind the dashboard.
    unawaited(OfflineLists.refresh());
    final profileService = ProfileService();
    await profileService.initializeClient();
    await profileService.initializeClient();
    profiles = await profileService.loadProfile();

    final storedAccounts = await storageService.getAccounts();
    setState(() {
      loggedInUsers = storedAccounts;
    });

    if (profiles.isNotEmpty) {
      final profile = profiles.first;
      final base64Image = profile.image;

      mail = profile.mail;
      userName = profile.name;

      await storageService.getLoginStatus();

      // Sync image to the stored account of the user signed in right now.
      // Matching on `userId` here wrote this photo onto another server's
      // account with the same id, so the switcher showed one picture for all.
      // Updating in place also never adds an unusable login-less entry.
      await storageService.updateCurrentAccountImage(base64Image);

      final imageBytes = decodeBinaryImage(base64Image);
      if (imageBytes != null) {
        setState(() {
          profileImageBytes = imageBytes;
        });
      }
    }
  }

  /// Builds items for the bottom snake navigation bar
  List<BottomNavigationBarItem> _navBarItems() {
    final colorScheme = Theme.of(context).colorScheme;

    return [
      BottomNavigationBarItem(
        icon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(HugeIcons.strokeRoundedDashboardSquare01),
        ),
        label: 'Dashboard',
        activeIcon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(
            HugeIcons.strokeRoundedDashboardSquare01,
            color: colorScheme.primary,
          ),
        ),
      ),
      BottomNavigationBarItem(
        icon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(HugeIcons.strokeRoundedFactory02),
        ),
        label: 'MO',
        activeIcon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(
            HugeIcons.strokeRoundedFactory02,
            color: colorScheme.primary,
          ),
        ),
      ),
      BottomNavigationBarItem(
        icon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(HugeIcons.strokeRoundedFileManagement),
        ),
        label: 'BoM',
        activeIcon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(
            HugeIcons.strokeRoundedFileManagement,
            color: colorScheme.primary,
          ),
        ),
      ),
      BottomNavigationBarItem(
        icon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(HugeIcons.strokeRoundedSettings02),
        ),
        label: 'Work Order',
        activeIcon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(
            HugeIcons.strokeRoundedSettings02,
            color: colorScheme.primary,
          ),
        ),
      ),
      BottomNavigationBarItem(
        icon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(HugeIcons.strokeRoundedDelete02),
        ),
        label: 'Scrap',
        activeIcon: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.0),
          child: Icon(
            HugeIcons.strokeRoundedDelete02,
            color: colorScheme.primary,
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);

    // The update check sits on the dashboard: it is reached only after sign-in
    // and the App Lock, so the dialog never covers either.
    return AppUpdateAlert(
      child: PopScope(
        // Back returns to the first tab, and from there leaves the app.
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_currentIndex != 0) {
            setState(() {
              _currentIndex = 0;
            });
            return;
          }
          SystemNavigator.pop();
        },
        child: Scaffold(
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          appBar: AppBar(
            forceMaterialTransparency: true,
            backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
            title: Text(
              _titles[_currentIndex],
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black,
                fontSize: 22,
              ),
            ),
            automaticallyImplyLeading: false,
            actions: [
              SizedBox(
                width: 160,
                child: CompanySelectorWidget(
                  onCompanyChanged: () async {
                    if (!mounted) return;
                    final provider = context.read<CompanyProvider>();
                    final companyName =
                        provider.selectedCompany?['name']?.toString() ??
                        'company';
                    await loadProfile();
                    CompanyRefreshBus.notify();
                    if (!context.mounted) return;

                    CustomSnackbar.showSuccess(
                      context,
                      'Switched to $companyName',
                    );
                  },
                ),
              ),
              SizedBox(width: 10),
              GestureDetector(
                onTap: () {
                  Navigator.of(context).push(
                    PageRouteBuilder(
                      pageBuilder: (context, animation, secondaryAnimation) =>
                          Configuration(
                            refreshProfile: loadProfile,
                            profileImageBytes: profileImageBytes,
                            userName: userName.isNotEmpty
                                ? userName
                                : "Unknown",
                            mail: mail.isNotEmpty ? mail : "Unknown",
                          ),
                      transitionDuration: motionProvider.reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 300),
                      reverseTransitionDuration: motionProvider.reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 300),
                      transitionsBuilder:
                          (context, animation, secondaryAnimation, child) {
                            if (motionProvider.reduceMotion) return child;
                            return FadeTransition(
                              opacity: animation,
                              child: child,
                            );
                          },
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.only(right: 16.0),
                  child: ProfileAvatar(
                    imageBytes: profileImageBytes,
                    loading: _profileLoading,
                  ),
                ),
              ),
            ],
          ),
          body: _pageAt(_currentIndex),
          // The lists have a create button of their own; the dashboard's makes
          // any of the three records.
          floatingActionButton: _currentIndex == ShellTab.dashboard
              ? DashboardSpeedDial(onOpen: _openFromDashboard)
              : null,
          // The bar is pinned to the bottom edge, which is under the system
          // navigation bar on an edge-to-edge screen; its own colour is carried
          // down so the inset below it does not show as a gap.
          bottomNavigationBar: ColoredBox(
            color: isDark ? Colors.grey.shade900 : Colors.white,
            child: SafeArea(
              top: false,
              child: SnakeNavigationBar.color(
                behaviour: SnakeBarBehaviour.pinned,
                snakeShape: SnakeShape.indicator,
                padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 0),
                backgroundColor: isDark ? Colors.grey[900] : Colors.white,
                selectedItemColor: theme.primaryColor,
                unselectedItemColor: isDark ? Colors.grey[400] : Colors.black,
                showSelectedLabels: true,
                showUnselectedLabels: true,
                currentIndex: _currentIndex,
                onTap: (index) {
                  setState(() {
                    _currentIndex = index;
                  });
                },
                items: _navBarItems(),
                snakeViewColor: theme.primaryColor,
                unselectedLabelStyle: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                ),
                selectedLabelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: theme.primaryColor,
                ),
                shadowColor: Colors.transparent,
                elevation: 0,
                height: 70,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
