import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/profile_form.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/settings.dart';
import 'package:mobo_manufacturing_app/core/colors/app_colors.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:typed_data';

import '../../LoginPage/services/storage_service.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../core/providers/motion_provider.dart';
import '../../core/security/secure_storage_service.dart';
import '../../core/session/account_switcher.dart';
import '../../globals.dart';
import '../../shared/utils/image_utils.dart' show decodeBinaryImage;
import '../../shared/widgets/snackbar.dart';
import '../../shared/widgets/saving_overlay.dart';
import '../models/profile.dart';
import '../services/app_bootstrapper.dart';
import '../services/profile_service.dart';
import '../widgets/logout_dialog.dart';
import 'SwitchAccount/server_url_screen.dart';
import 'dashboard_mo.dart';
import '../../shared/widgets/dialog_heading.dart';
import '../../shared/widgets/safe_scaffold.dart';
import '../../shared/widgets/mobo/mobo_theme.dart' show MoboTheme;

/// Configuration / Profile & Account management screen.
///
/// Displays:
/// - Current user profile card (tappable → edit profile)
/// - Settings entry point
/// - Expandable list of saved accounts with switch functionality
/// - Add new account button
/// - Logout option
///
/// Supports dark/light theme, motion reduction preference, and graceful profile fallback.
class Configuration extends StatefulWidget {
  final Uint8List? profileImageBytes;
  final String? userName;
  final String? mail;
  final Future<void> Function()? refreshProfile;

  const Configuration({
    super.key,
    required this.profileImageBytes,
    required this.userName,
    required this.mail,
    this.refreshProfile,
  });

  @override
  State<Configuration> createState() => _ConfigurationState();
}

class _ConfigurationState extends State<Configuration> {
  /// Identifies the account currently being switched to, so only that row shows
  /// a spinner instead of every row at once.
  String? _switchingAccountKey;
  late StorageService storageService;
  List<Profile> profiles = [];
  String? currentUrl;
  String? currentDatabase;

  /// Identity of the account that is currently signed in, read from stored
  /// login state so it is available immediately and without a network call.
  int? currentUserId;
  String? currentUserLogin;

  /// Held in a field rather than created inline in the `FutureBuilder`, which
  /// would start a fresh read of the account list on every rebuild.
  late Future<List<Map<String, dynamic>>> _accountsFuture;

  /// True from the Add Account tap until the screen it opens is closed. The
  /// tap reads the stored session before it navigates, so a quick second tap
  /// would otherwise open the flow twice.
  bool _openingAddAccount = false;

  @override
  void initState() {
    super.initState();
    storageService = StorageService();
    _accountsFuture = storageService.getAccounts();
    loadProfile();
    _loadStoredAccounts();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadStoredAccounts();
  }

  /// Reloads the stored account list and the identity of the active account.
  Future<void> _loadStoredAccounts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        currentUrl = prefs.getString('url') ?? "";
        currentDatabase = prefs.getString('database') ?? "";
        currentUserId = prefs.getInt('userId');
        currentUserLogin = prefs.getString('userLogin');
        _accountsFuture = storageService.getAccounts();
      });
    } catch (_) {
      if (!mounted) return;
      CustomSnackbar.showError(context, 'Could not load the saved accounts.');
    }
  }

  /// Reads a stored account id that may have been persisted as an int or as a
  /// string, depending on which build wrote it.
  int? _accountUserId(dynamic value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    return null;
  }

  /// Fetches the current user's profile data from the backend.
  ///
  /// Initializes the [ProfileService] client and loads profile list.
  /// Updates UI via [setState] when data is ready.
  Future<void> loadProfile() async {
    final profileService = ProfileService();
    await profileService.initializeClient();
    profiles = await profileService.loadProfile();
    setState(() {});
    await _loadStoredAccounts();
  }

  /// Identity of a stored account, used to tell the rows apart.
  String _accountKey(Map<String, dynamic> account) =>
      '${account['url']}|${account['database']}|${account['userLogin']}';

  /// Label for a stored account.
  ///
  /// An account saved without a display name used to be filtered out of the
  /// list entirely; falling back to its login keeps it reachable.
  String _accountDisplayName(Map<String, dynamic> account) {
    final storedName = (account['userName'] ?? '').toString();
    if (storedName.isNotEmpty) return storedName;
    final login = (account['userLogin'] ?? '').toString();
    return login.isNotEmpty ? login : 'Account';
  }

  /// Asks before removing a saved account, then removes it.
  ///
  /// Only accounts other than the active one are listed, so this never deletes
  /// the session the user is currently signed in with.
  Future<void> _confirmRemoveAccount(Map<String, dynamic> account) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final name = _accountDisplayName(account);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: MoboTheme.surface(isDark),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titlePadding: EdgeInsets.zero,
        title: DialogHeading(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Text(
            'Delete Account',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 18,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
        ),
        content: Text(
          'Remove $name from this device? You will need to sign in again to '
          'add it back.',
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: isDark ? Colors.grey[300] : Colors.black87,
          ),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  style: ElevatedButton.styleFrom(
                    foregroundColor: AppStyle.primaryColor,
                    backgroundColor: Colors.transparent,
                    elevation: 0,
                    side: BorderSide(color: AppStyle.primaryColor),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppStyle.primaryColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppStyle.primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text(
                    'Delete',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _removeAccount(account);
    }
  }

  /// Drops a saved account from this device and refreshes the list.
  Future<void> _removeAccount(Map<String, dynamic> account) async {
    final url = (account['url'] ?? '').toString();
    final database = (account['database'] ?? '').toString();
    final userLogin = (account['userLogin'] ?? '').toString();
    final name = _accountDisplayName(account);

    try {
      await storageService.removeAccountByIdentity(
        url: url,
        database: database,
        userLogin: userLogin,
      );

      /// The saved password is keyed by the same url/database/login triple —
      /// leaving it behind would keep credentials on the device for an account
      /// the user just removed.
      await SecureStorageService().deletePassword(
        url: url,
        database: database,
        username: userLogin,
      );

      /// Nothing on the device could end its session once it is gone, so it
      /// is ended on the server now rather than left live in Odoo's Devices.
      unawaited(
        CompanySessionManager.endServerSession(
          url: url,
          database: database,
          sessionId: (account['sessionId'] ?? '').toString(),
        ),
      );

      await _loadStoredAccounts();
      if (!mounted) return;
      CustomSnackbar.showSuccess(context, '$name removed from this device');
    } catch (_) {
      if (!mounted) return;
      CustomSnackbar.showError(
        context,
        'Could not remove the account. Please try again.',
      );
    }
  }

  /// Checks if bytes represent an SVG image (looks for `<svg` tag)
  bool isSvgBytes(Uint8List bytes) {
    final str = utf8.decode(bytes, allowMalformed: true);
    return str.contains('<svg');
  }

  /// Checks if base64 string represents an SVG image
  bool isSvgBase64(String data) {
    try {
      final decoded = utf8.decode(base64Decode(data), allowMalformed: true);
      return decoded.contains('<svg');
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);
    // Null (no image, or one that cannot be decoded) falls through to the
    // dashboard's bytes and then the placeholder icon.
    final Uint8List? headerImage = profiles.isEmpty
        ? null
        : decodeBinaryImage(profiles.first.image);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) widget.refreshProfile?.call();
      },
      child: SafeScaffold(
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        appBar: AppBar(
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          elevation: 0,
          leading: IconButton(
            icon: Icon(
              HugeIcons.strokeRoundedArrowLeft01,
              color: isDark ? Colors.white : Colors.black,
              size: 28,
            ),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            'Configuration',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 22,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
          automaticallyImplyLeading: false,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              // Profile Card (tap to edit)
              GestureDetector(
                onTap: () {
                  Navigator.of(context).push(
                    PageRouteBuilder(
                      pageBuilder: (context, animation, secondaryAnimation) =>
                          ProfileFormPage(refreshProfile: loadProfile),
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
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [AppStyle.primaryColor, AppStyle.primaryColor],
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.3),
                            width: 2,
                          ),
                        ),
                        child: ClipOval(
                          child: SizedBox(
                            width: 100,
                            height: 100,
                            child: headerImage != null
                                ? isSvgBytes(headerImage)
                                      ? SvgPicture.memory(
                                          headerImage,
                                          fit: BoxFit.cover,
                                        )
                                      : Image.memory(
                                          headerImage,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(
                                                HugeIcons.strokeRoundedUser,
                                                color: Colors.white,
                                                size: 30,
                                              ),
                                        )
                                : widget.profileImageBytes != null
                                ? isSvgBytes(widget.profileImageBytes!)
                                      ? SvgPicture.memory(
                                          widget.profileImageBytes!,
                                          fit: BoxFit.cover,
                                        )
                                      : Image.memory(
                                          widget.profileImageBytes!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(
                                                HugeIcons.strokeRoundedUser,
                                                color: Colors.white,
                                                size: 30,
                                              ),
                                        )
                                : Icon(
                                    HugeIcons.strokeRoundedUser,
                                    size: 30,
                                    color: Colors.white,
                                  ),
                          ),
                        ),
                      ),

                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profiles.isNotEmpty
                                  ? (profiles.first.name)
                                  : (widget.userName ?? "No Name"),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              profiles.isNotEmpty &&
                                      profiles.first.mail.isNotEmpty
                                  ? profiles.first.mail
                                  : (widget.mail ?? 'No Email'),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward_ios,
                        color: Colors.white.withValues(alpha: 0.7),
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // Card containing Settings, Switch Accounts, Logout
              Container(
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[850] : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    // Settings
                    ListTile(
                      leading: Icon(
                        HugeIcons.strokeRoundedSettings02,
                        color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                      ),
                      title: Text(
                        'Settings',
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black87,
                          fontWeight: FontWeight.normal,
                          fontSize: 16,
                        ),
                      ),
                      subtitle: Text(
                        'App preferences and sync options',
                        style: TextStyle(
                          color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          PageRouteBuilder(
                            pageBuilder:
                                (context, animation, secondaryAnimation) =>
                                    const SettingsPage(),
                            transitionDuration: motionProvider.reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 300),
                            reverseTransitionDuration:
                                motionProvider.reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 300),
                            transitionsBuilder:
                                (
                                  context,
                                  animation,
                                  secondaryAnimation,
                                  child,
                                ) {
                                  if (motionProvider.reduceMotion) return child;
                                  return FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  );
                                },
                          ),
                        );
                      },
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: isDark ? Colors.grey[800] : Colors.grey[200],
                      indent: 20,
                      endIndent: 20,
                    ),

                    // Switch Accounts (Expandable)
                    Theme(
                      data: Theme.of(context).copyWith(
                        dividerColor: Colors.transparent,
                        splashColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                      ),
                      child: ExpansionTile(
                        leading: Icon(
                          HugeIcons.strokeRoundedUserSwitch,
                          color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                        ),
                        title: Text(
                          'Switch Accounts',
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                            fontWeight: FontWeight.normal,
                            fontSize: 16,
                          ),
                        ),
                        subtitle: Text(
                          "Manage and switch between accounts",
                          style: TextStyle(
                            color: isDark
                                ? Colors.grey[400]!
                                : Colors.grey[600]!,
                          ),
                        ),
                        children: [
                          FutureBuilder<List<Map<String, dynamic>>>(
                            future: _accountsFuture,
                            builder: (context, snapshot) {
                              final accounts = snapshot.data ?? [];
                              if (accounts.isEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    children: [
                                      Icon(
                                        HugeIcons.strokeRoundedUserAdd01,
                                        size: 30,
                                        color: isDark
                                            ? Colors.grey[600]
                                            : Colors.grey[400],
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        "No Additional Accounts",
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87,
                                          fontSize: 16,
                                        ),
                                      ),
                                      SizedBox(height: 5),
                                      Text(
                                        'Add multiple accounts to switch between them quickly',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: isDark
                                              ? Colors.grey[400]!
                                              : Colors.grey[600]!,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }

                              /// The active account is recognised from stored
                              /// login state rather than from the fetched
                              /// profile. `profiles` arrives over the network,
                              /// so while it is still empty — the first frames,
                              /// or permanently when the device is offline or
                              /// the fetch fails — the id compared against was
                              /// null and the account the user is *already*
                              /// signed into was listed as one to switch to.
                              ///
                              /// Identity is (server, database, login): the
                              /// same key `StorageService.saveAccount` dedupes
                              /// on, and it is known without any request.
                              final seenAccounts = <String>{};

                              final otherAccounts = accounts.where((user) {
                                final userUrl = (user['url'] ?? '').toString();
                                final userDatabase = (user['database'] ?? '')
                                    .toString();
                                final userLogin = (user['userLogin'] ?? '')
                                    .toString();

                                /// Without a server and database there is
                                /// nothing to sign in to, so such an entry is
                                /// unusable rather than merely unnamed.
                                if (userUrl.isEmpty || userDatabase.isEmpty) {
                                  return false;
                                }

                                final sameServer =
                                    userUrl == currentUrl &&
                                    userDatabase == currentDatabase;

                                /// Older entries were saved without a login, so
                                /// fall back to the user id for those.
                                final sameUser = userLogin.isNotEmpty
                                    ? userLogin.toLowerCase() ==
                                          (currentUserLogin ?? '').toLowerCase()
                                    : _accountUserId(user['userId']) != null &&
                                          _accountUserId(user['userId']) ==
                                              currentUserId;

                                if (sameServer && sameUser) return false;

                                /// Collapses duplicates left behind by builds
                                /// that wrote the same account twice.
                                return seenAccounts.add(
                                  '$userUrl|$userDatabase|'
                                  '${userLogin.toLowerCase()}',
                                );
                              }).toList();

                              return Column(
                                children: [
                                  if (otherAccounts.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Column(
                                        children: [
                                          Icon(
                                            HugeIcons.strokeRoundedUserAdd01,
                                            size: 30,
                                            color: isDark
                                                ? Colors.grey[600]
                                                : Colors.grey[400],
                                          ),
                                          const SizedBox(height: 16),
                                          Text(
                                            "No Additional Accounts",
                                            style: TextStyle(
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black87,
                                              fontSize: 16,
                                            ),
                                          ),
                                          SizedBox(height: 5),
                                          Text(
                                            'Add multiple accounts to switch between them quickly',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 14,
                                              color: isDark
                                                  ? Colors.grey[400]!
                                                  : Colors.grey[600]!,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ...otherAccounts.map((user) {
                                    // Never throws: a malformed or Odoo 20
                                    // dict-shaped stored image is just no avatar.
                                    final Uint8List? avatar = decodeBinaryImage(
                                      user['image'],
                                    );

                                    return Container(
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? Colors.grey[800]
                                            : Colors.grey[50],
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: AppColors.divider,
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        child: ListTile(
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),

                                          /// Tapping anywhere on the row
                                          /// switches to that account; the
                                          /// trailing menu holds the
                                          /// destructive action instead.
                                          onTap: _switchingAccountKey != null
                                              ? null
                                              : () async {
                                                  setState(() {
                                                    _switchingAccountKey =
                                                        _accountKey(user);
                                                  });
                                                  await switchAccount(user);
                                                  // The screen is gone after
                                                  // a successful switch.
                                                  if (!mounted) return;
                                                  setState(() {
                                                    _switchingAccountKey = null;
                                                  });
                                                },
                                          leading: CircleAvatar(
                                            backgroundColor:
                                                AppStyle.primaryColor,
                                            child: avatar == null
                                                ? const Icon(
                                                    HugeIcons.strokeRoundedUser,
                                                    color: Colors.white,
                                                  )
                                                : isSvgBytes(avatar)
                                                ? ClipOval(
                                                    child: SvgPicture.memory(
                                                      avatar,
                                                      width: 40,
                                                      height: 40,
                                                      fit: BoxFit.cover,
                                                    ),
                                                  )
                                                : ClipOval(
                                                    child: Image.memory(
                                                      avatar,
                                                      width: 40,
                                                      height: 40,
                                                      fit: BoxFit.cover,
                                                    ),
                                                  ),
                                          ),
                                          title: Text(
                                            _accountDisplayName(user),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w500,
                                              fontSize: 16,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black87,
                                            ),
                                          ),
                                          subtitle: Text(
                                            user['database'] ?? "",
                                            style: TextStyle(
                                              fontWeight: FontWeight.w400,
                                              fontSize: 13,
                                              color: isDark
                                                  ? Colors.grey[400]!
                                                  : Colors.grey[600]!,
                                            ),
                                          ),
                                          trailing:
                                              _switchingAccountKey ==
                                                  _accountKey(user)
                                              ? LoadingAnimationWidget.staggeredDotsWave(
                                                  color: AppStyle.primaryColor,
                                                  size: 20,
                                                )
                                              : PopupMenuButton<String>(
                                                  /// Locked while a switch is
                                                  /// in flight, so an account
                                                  /// cannot be deleted out from
                                                  /// under the switch.
                                                  enabled:
                                                      _switchingAccountKey ==
                                                      null,
                                                  tooltip: 'Account options',
                                                  position:
                                                      PopupMenuPosition.over,
                                                  color: isDark
                                                      ? MoboTheme
                                                            .darkPopupSurface
                                                      : Colors.white,
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          12,
                                                        ),
                                                  ),
                                                  icon: HugeIcon(
                                                    icon: HugeIcons
                                                        .strokeRoundedMoreVertical,
                                                    color: isDark
                                                        ? Colors.grey[400]!
                                                        : Colors.black,
                                                    size: 20,
                                                  ),
                                                  onSelected: (value) {
                                                    if (value == 'delete') {
                                                      _confirmRemoveAccount(
                                                        user,
                                                      );
                                                    }
                                                  },

                                                  itemBuilder: (_) => [
                                                    PopupMenuItem<String>(
                                                      value: 'delete',
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          const HugeIcon(
                                                            icon: HugeIcons
                                                                .strokeRoundedDelete02,
                                                            color: Colors.red,
                                                            size: 20,
                                                          ),
                                                          const SizedBox(
                                                            width: 12,
                                                          ),
                                                          Text(
                                                            'Delete',
                                                            style: TextStyle(
                                                              color: Colors.red,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              fontSize: 14,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                        ),
                                      ),
                                    );
                                  }),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                      horizontal: 16,
                                    ),
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed: () async {
                                          if (_openingAddAccount) return;
                                          _openingAddAccount = true;
                                          try {
                                            final prefs =
                                                await SharedPreferences.getInstance();
                                            final url =
                                                prefs.getString('url') ?? '';
                                            final database =
                                                prefs.getString('database') ??
                                                '';
                                            final session =
                                                await CompanySessionManager.getCurrentSession();

                                            if (session == null ||
                                                !context.mounted) {
                                              return;
                                            }

                                            // This screen stays underneath for the
                                            // whole Add Account flow (server address
                                            // → credentials → code): it is where
                                            // Back, and "Back to Configuration" on a
                                            // refused account, return to. Popping it
                                            // first left nothing to return to.
                                            await Navigator.push(
                                              context,
                                              PageRouteBuilder(
                                                pageBuilder:
                                                    (
                                                      context,
                                                      animation,
                                                      secondaryAnimation,
                                                    ) => ServerUrlScreen(
                                                      serverUrl: url,
                                                      database: database,
                                                      session: session,
                                                    ),
                                                transitionDuration:
                                                    motionProvider.reduceMotion
                                                    ? Duration.zero
                                                    : const Duration(
                                                        milliseconds: 300,
                                                      ),
                                                reverseTransitionDuration:
                                                    motionProvider.reduceMotion
                                                    ? Duration.zero
                                                    : const Duration(
                                                        milliseconds: 300,
                                                      ),
                                                transitionsBuilder:
                                                    (
                                                      context,
                                                      animation,
                                                      secondaryAnimation,
                                                      child,
                                                    ) {
                                                      if (motionProvider
                                                          .reduceMotion) {
                                                        return child;
                                                      }
                                                      return FadeTransition(
                                                        opacity: animation,
                                                        child: child,
                                                      );
                                                    },
                                              ),
                                            );
                                          } finally {
                                            _openingAddAccount = false;
                                          }
                                        },
                                        icon: const Icon(
                                          HugeIcons.strokeRoundedUserAdd01,
                                        ),
                                        label: Text(
                                          "Add Account",
                                          style: TextStyle(
                                            fontWeight: FontWeight.w500,
                                            color: Colors.white,
                                            fontSize: 16,
                                          ),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              AppStyle.primaryColor,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 12,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      color: isDark ? Colors.grey[800] : Colors.grey.shade200,
                      indent: 20,
                      endIndent: 20,
                    ),

                    // Logout
                    ListTile(
                      leading: const Icon(
                        Icons.logout,
                        color: Color(0xFFD32F2F),
                      ),
                      title: Text(
                        'Logout',
                        style: TextStyle(
                          color: isDark
                              ? const Color(0xFFD32F2F)
                              : const Color(0xFFD32F2F),
                          fontWeight: FontWeight.normal,
                          fontSize: 16,
                        ),
                      ),
                      subtitle: Text(
                        'Sign out from this device',
                        style: TextStyle(
                          color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                        ),
                      ),
                      onTap: () {
                        showDialog(
                          context: context,
                          builder: (context) =>
                              LogoutDialog(storageService: storageService),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Switches the active account to the selected one and reloads application
  /// state.
  ///
  /// The order below is what keeps the incoming user from seeing the outgoing
  /// user's data:
  ///   1. clear the widget tree's state — the blocs and providers live above the
  ///      navigator, so they are not disposed by the navigation in step 4
  ///   2. repoint storage, the cached Odoo client and the offline caches at the
  ///      new account, verifying its stored session still works
  ///   3. rebuild the company context, which decides the `allowed_company_ids`
  ///      sent with every request
  ///   4. only then load the new account's data and show the dashboard
  ///
  /// A failed switch leaves the previous account active and reports why, rather
  /// than dropping the user on a dashboard that cannot load.
  Future<void> switchAccount(Map<String, dynamic> user) async {
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);

    // A blocking dialog for the whole switch: it takes a moment, it ends by
    // replacing every screen, and nothing may be tapped meanwhile.
    final closeLoading = showBlockingLoadingDialog(
      context,
      message: 'Switching account',
      hint: 'Loading your data…',
    );

    try {
      AppBootstrapper.resetAppState(context);

      final result = await AccountSwitcher.switchTo(user);

      if (!mounted) return;

      if (!result.success) {
        // The previous account is still active — put its data back on screen.
        await AppBootstrapper.reloadAppBlocs(context);
        if (!mounted) return;

        /// The switch attempt may have refreshed stored session ids, so re-read
        /// the list instead of leaving the rows showing pre-attempt data.
        await _loadStoredAccounts();
        if (!mounted) return;
        closeLoading();
        CustomSnackbar.showError(
          context,
          result.message ?? 'Could not switch account.',
        );
        return;
      }

      await AppBootstrapper.reloadAppBlocs(context);
      if (!mounted) return;

      // Closed before the dashboard replaces the screens, so the dialog is not
      // left to be swept away with them.
      closeLoading();
      Navigator.pushAndRemoveUntil(
        context,
        PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) =>
              const DashboardMoPage(),
          transitionDuration: motionProvider.reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 300),
          reverseTransitionDuration: motionProvider.reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (motionProvider.reduceMotion) return child;
            return FadeTransition(opacity: animation, child: child);
          },
        ),
        (route) => false,
      );
    } finally {
      // Whatever happened — an exception, the screen going away — the dialog
      // must not stay on top of the app.
      closeLoading();
    }
  }
}
