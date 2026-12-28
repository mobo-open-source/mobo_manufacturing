import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/colors/app_colors.dart';
import '../../core/security/app_lock.dart';
import '../../shared/utils/image_utils.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/utils/timezone_mismatch.dart';
import '../../shared/widgets/confirmation_dialog_widget.dart';
import '../../shared/widgets/empty_lottie.dart';
import '../../shared/widgets/error_lottie.dart';
import '../../shared/widgets/profile_image.dart';
import '../../shared/widgets/snackbar.dart';
import '../providers/profile_provider.dart';
import '../widgets/edit_address_widget.dart';
import '../widgets/profile_field.dart';
import '../widgets/profile_shimmer.dart';
import '../../shared/widgets/safe_scaffold.dart';

/// Full-screen view for the current user's profile.
///
/// Displays and manages:
/// - Personal details (name, email, phone, mobile, website, job title)
/// - Company (read-only) and Related Company
/// - The profile photo
/// - The address
///
/// A single [ProfileProvider] (Provider/ChangeNotifier) owns the fetch/edit/save
/// lifecycle and the per-server discovery of which fields exist, while this
/// widget only lays the rows out. Every user can edit their own profile, as in
/// Odoo's own preferences; what a user may change is decided by the server,
/// which refuses a write the user has no right to.
class ProfileFormPage extends StatelessWidget {
  /// Callback to refresh parent screen profile data after changes.
  final Future<void> Function()? refreshProfile;

  const ProfileFormPage({super.key, this.refreshProfile});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<ProfileProvider>(
      create: (_) => ProfileProvider()..initialize(),
      child: _ProfileFormView(refreshProfile: refreshProfile),
    );
  }
}

class _ProfileFormView extends StatefulWidget {
  final Future<void> Function()? refreshProfile;

  const _ProfileFormView({this.refreshProfile});

  @override
  State<_ProfileFormView> createState() => _ProfileFormViewState();
}

class _ProfileFormViewState extends State<_ProfileFormView> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _mobileController = TextEditingController();
  final _websiteController = TextEditingController();
  final _jobTitleController = TextEditingController();
  final _street1Controller = TextEditingController();
  final _street2Controller = TextEditingController();
  final _cityController = TextEditingController();
  final _zipController = TextEditingController();

  late final ProfileProvider _provider;
  bool _isEditing = false;

  /// A photo picked in this edit session. Held until Save, then written
  /// together with the text changes.
  Uint8List? _pickedImage;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ProfileProvider>();
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onProviderChanged());
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _mobileController.dispose();
    _websiteController.dispose();
    _jobTitleController.dispose();
    _street1Controller.dispose();
    _street2Controller.dispose();
    _cityController.dispose();
    _zipController.dispose();
    super.dispose();
  }

  /// Keeps the edit controllers in step with what the server last returned.
  ///
  /// Runs from the provider's own notification, not from a build, so changing
  /// the controllers can never trigger a rebuild while the tree is building.
  /// Skipped while editing so a background refresh cannot overwrite typing.
  void _onProviderChanged() {
    if (!mounted || _isEditing) return;
    final data = _provider.userData;
    if (data != null) _seedControllers(data);
  }

  // ------------------------------------------------------------- validation

  String? _nameError(String value) =>
      value.trim().isEmpty ? 'Name is required' : null;

  String? _emailError(String value) {
    final v = value.trim();
    if (v.isEmpty) return 'Email is required';
    return RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$').hasMatch(v)
        ? null
        : 'Please enter a valid email address';
  }

  String? _websiteError(String value) {
    final v = value.trim();
    if (v.isEmpty) return null;
    return RegExp(
          r'^(https?:\/\/)?(www\.)?[a-zA-Z0-9-]+(\.[a-zA-Z]{2,})+(\/.*)?$',
        ).hasMatch(v)
        ? null
        : 'Please enter a valid website URL';
  }

  /// Phone/Mobile get real format checking (digits, spaces and `+ ( ) -`,
  /// 7–15 digits) rather than only a numeric keyboard.
  String? _phoneError(String value, String label) {
    final v = value.trim();
    if (v.isEmpty) return null;
    if (!RegExp(r'^[0-9+\-\s()]+$').hasMatch(v)) {
      return 'Only digits, spaces and + - ( ) are allowed';
    }
    final digitCount = v.replaceAll(RegExp(r'[^0-9]'), '').length;
    if (digitCount < 7 || digitCount > 15) {
      return 'Enter a valid $label number';
    }
    return null;
  }

  String? _errorFor(String field, String value) => switch (field) {
    'name' => _nameError(value),
    'email' => _emailError(value),
    'website' => _websiteError(value),
    'phone' => _phoneError(value, 'phone'),
    'mobile' => _phoneError(value, 'mobile'),
    _ => null,
  };

  // ---------------------------------------------------------------- changes

  /// The text-editable rows currently on screen, keyed by Odoo field name.
  /// Filtered by availability, so a field this server does not define is
  /// neither diffed for unsaved changes nor sent on save.
  Map<String, TextEditingController> get _editableFields =>
      <String, TextEditingController>{
        'name': _nameController,
        'email': _emailController,
        'phone': _phoneController,
        'mobile': _mobileController,
        'website': _websiteController,
        'function': _jobTitleController,
      }..removeWhere((field, _) => !_provider.isProfileFieldAvailable(field));

  /// The text fields that differ from the loaded profile, by Odoo field name.
  Map<String, dynamic> _changedText(Map<String, dynamic> userData) {
    final changes = <String, dynamic>{};
    _editableFields.forEach((field, controller) {
      final value = controller.text.trim();
      if (value != _provider.normalizeForEdit(userData[field])) {
        changes[field] = value;
      }
    });
    return changes;
  }

  /// A photo picked this session that differs from the saved one.
  bool get _imageChanged =>
      _pickedImage != null && !listEquals(_pickedImage, _provider.userAvatar);

  bool get _hasChanges {
    final data = _provider.userData;
    return data != null && (_changedText(data).isNotEmpty || _imageChanged);
  }

  bool get _fieldsValid => _editableFields.entries.every(
    (e) => _errorFor(e.key, e.value.text) == null,
  );

  /// Save is offered only once something differs from the loaded profile and
  /// every field passes its validator.
  bool get _canSave => _hasChanges && _fieldsValid;

  void _seedControllers(Map<String, dynamic> userData) {
    String text(String field) => _provider.normalizeForEdit(userData[field]);
    _nameController.text = text('name');
    _emailController.text = text('email');
    _phoneController.text = text('phone');
    _mobileController.text = text('mobile');
    _websiteController.text = text('website');
    _jobTitleController.text = text('function');
  }

  void _startEditing() {
    final data = _provider.userData;
    if (data != null) _seedControllers(data);
    setState(() => _isEditing = true);
  }

  void _cancelEdit() {
    final data = _provider.userData;
    if (data != null) _seedControllers(data);
    setState(() {
      _pickedImage = null;
      _isEditing = false;
    });
  }

  Future<void> _save() async {
    final data = _provider.userData;
    if (data == null) return;
    final changes = _changedText(data);
    if (_imageChanged) changes['image_1920'] = base64Encode(_pickedImage!);
    if (changes.isEmpty) {
      _cancelEdit();
      return;
    }

    final ok = await _runWrite(
      'Saving Changes',
      () => _provider.saveProfileEdits(changes),
      success: 'Profile updated successfully',
      failure: 'Failed to save changes',
    );
    if (!mounted || !ok) return;
    // On failure the screen stays in edit mode, so what was typed survives
    // for a retry.
    setState(() {
      _pickedImage = null;
      _isEditing = false;
    });
    final fresh = _provider.userData;
    if (fresh != null) _seedControllers(fresh);
  }

  Future<void> _handleBack() async {
    final navigator = Navigator.of(context);
    if (_isEditing && _hasChanges) {
      final shouldLeave = await ConfirmationDialogWidget.show(
        context: context,
        title: 'Discard Changes?',
        subTitle: 'You have unsaved changes. Do you want to discard them?',
        negativeButtonText: 'Keep Editing',
        positiveButtonText: 'Discard',
      );
      if (shouldLeave != true) return;
    }
    await widget.refreshProfile?.call();
    navigator.pop();
  }

  /// Runs a profile write behind the blocking "Saving..." dialog, then reports
  /// the outcome. Returns whether it succeeded.
  Future<bool> _runWrite(
    String label,
    Future<void> Function() action, {
    required String success,
    required String failure,
  }) async {
    showProfileLoadingDialog(context, label);
    String? error;
    try {
      await action();
    } catch (e) {
      error = odooErrorMessage(e, fallback: failure);
    }
    if (!mounted) return error == null;
    Navigator.of(context, rootNavigator: true).pop();
    if (error == null) {
      HapticFeedback.mediumImpact();
      CustomSnackbar.showSuccess(context, success);
    } else {
      HapticFeedback.vibrate();
      CustomSnackbar.showError(context, error);
    }
    return error == null;
  }

  // ---------------------------------------------------------------- dialogs

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await AppLock.errand(
        () => ImagePicker().pickImage(
          source: source,
          imageQuality: 80,
          maxWidth: 600,
        ),
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() => _pickedImage = bytes);
    } catch (_) {
      if (mounted) CustomSnackbar.showError(context, 'Failed to pick image');
    }
  }

  void _showImageSourceActionSheet() {
    final parentContext = context;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget option(
      BuildContext sheetContext,
      IconData icon,
      String label,
      ImageSource source,
    ) {
      return InkWell(
        onTap: () {
          Navigator.pop(sheetContext);
          _pickImage(source);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              HugeIcon(
                icon: icon,
                size: 24,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
              const SizedBox(width: 16),
              Text(
                label,
                style: TextStyle(
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
            ],
          ),
        ),
      );
    }

    showModalBottomSheet(
      context: parentContext,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      backgroundColor: Theme.of(parentContext).scaffoldBackgroundColor,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: isDark ? Colors.grey[700] : Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            option(
              sheetContext,
              HugeIcons.strokeRoundedCamera02,
              'Take Photo',
              ImageSource.camera,
            ),
            const Divider(),
            option(
              sheetContext,
              HugeIcons.strokeRoundedImageCrop,
              'Choose from Gallery',
              ImageSource.gallery,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  int? _idOf(dynamic many2one) =>
      many2one is List && many2one.isNotEmpty ? many2one[0] as int? : null;

  String? _nameOf(dynamic many2one) =>
      many2one is List && many2one.length > 1 && many2one[1] != null
      ? many2one[1].toString()
      : null;

  Future<void> _showEditAddress() async {
    final data = _provider.userData;
    if (data == null) return;

    String text(String field) => _provider.normalizeForEdit(data[field]);
    _street1Controller.text = text('street');
    _street2Controller.text = text('street2');
    _cityController.text = text('city');
    _zipController.text = text('zip');

    final address = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      // `showDialog` renders through the Navigator's Overlay, which sits above
      // this route's own widget tree, so the dialog cannot see the provider
      // scoped around this screen. Re-providing the same instance here keeps
      // that scoping local to the profile screen.
      builder: (_) => ChangeNotifierProvider<ProfileProvider>.value(
        value: _provider,
        child: EditAddressWidget(
          street1Controller: _street1Controller,
          street2Controller: _street2Controller,
          cityController: _cityController,
          zipController: _zipController,
          initialCountryId: _idOf(data['country_id']),
          initialStateId: _idOf(data['state_id']),
        ),
      ),
    );
    if (address == null || !mounted) return;

    await _runWrite(
      'Updating Address',
      () => _provider.updateAddressFields(address),
      success: 'Address updated successfully',
      failure: 'Failed to update address',
    );
  }

  Future<void> _showRelatedCompanyPicker() async {
    final data = _provider.userData;
    if (data == null) return;
    final picked = await showRelatedCompanyPicker(
      context,
      search: _provider.searchCompanies,
      selectedId: _idOf(data['parent_id']),
    );
    if (picked == null || !mounted) return;

    await _runWrite(
      'Updating Related Company',
      () => _provider.updateRelatedCompany(picked['id'] as int?),
      success: 'Related Company updated',
      failure: 'Failed to update related company',
    );
  }

  Future<void> _showTimezonePicker() async {
    final data = _provider.userData;
    if (data == null) return;
    final picked = await showRelatedCompanyPicker(
      context,
      search: _provider.searchTimezones,
      selectedId: _provider.normalizeForEdit(data['tz']),
      title: 'Select Timezone',
      searchHint: 'Search timezones...',
      emptyMessage: 'No timezones found',
    );
    final code = picked?['id'];
    if (code is! String || !mounted) return;

    await _runWrite(
      'Updating Timezone',
      () => _provider.updateTimezone(code),
      success: 'Timezone updated',
      failure: 'Failed to update timezone',
    );
  }

  /// Tells why the app's dates can differ from Odoo's: the app shows them in the
  /// device's timezone, and the user's Odoo timezone is another one.
  Widget _timezoneNotice(String? timezone) {
    final mismatch = TimezoneMismatch.between(timezone);
    if (mismatch == null) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4, right: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline_rounded,
              size: 16,
              color: Colors.orange.shade700,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Your device is on ${mismatch.deviceOffset}, but your Odoo '
              'timezone is $timezone (${mismatch.userOffset}). The app shows '
              "dates in the device's timezone, so they can differ from what "
              'Odoo shows.',
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ build

  Widget _profilePhoto(bool isDark, ProfileProvider provider) {
    final imageBytes = _pickedImage ?? provider.userAvatar;
    final name = provider.normalizeForEdit(provider.userData?['name']);
    return Center(
      child: Column(
        children: [
          Stack(
            children: [
              Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isDark ? Colors.grey[600]! : Colors.grey[300]!,
                    width: 3,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: ProfileImage(
                  avatarBytes: imageBytes,
                  isSvg: imageBytes != null && isSvgBytes(imageBytes),
                  size: 120,
                  isProfile: true,
                  backgroundColor: AppColors.white,
                ),
              ),
              if (_isEditing)
                Positioned(
                  bottom: 8,
                  right: 8,
                  child: InkWell(
                    onTap: _showImageSourceActionSheet,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isDark ? Colors.grey[900]! : Colors.white,
                          width: 3,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const HugeIcon(
                        icon: HugeIcons.strokeRoundedCamera02,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (name.isNotEmpty)
            Text(
              name,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w400,
                color: isDark ? Colors.grey[400] : Colors.grey[800],
                letterSpacing: 0.1,
              ),
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }

  /// The profile rows this server can actually store, in display order. A
  /// field the connected Odoo does not define is left out entirely rather
  /// than shown as an empty row — the write path has nowhere to put it.
  List<Widget> _buildRows(
    ProfileProvider provider,
    Map<String, dynamic> userData,
  ) {
    final rows = <Widget>[];

    void add(String field, Widget Function() row, {double gap = 16}) {
      if (!provider.isProfileFieldAvailable(field)) return;
      if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
      rows.add(row());
    }

    // The shown value comes straight from the loaded profile; the controller
    // only matters while editing.
    String shown(String field) => provider.normalizeForEdit(userData[field]);

    add(
      'name',
      () => ProfileField(
        label: 'Full Name',
        isRequired: true,
        value: shown('name'),
        icon: HugeIcons.strokeRoundedUserAccount,
        isEditing: _isEditing,
        controller: _nameController,
        validator: _nameError,
      ),
    );
    add(
      'email',
      () => ProfileField(
        label: 'Email',
        isRequired: true,
        value: shown('email'),
        icon: HugeIcons.strokeRoundedMail01,
        isEditing: _isEditing,
        controller: _emailController,
        keyboardType: TextInputType.emailAddress,
        validator: _emailError,
      ),
    );
    add(
      'phone',
      () => ProfileField(
        label: 'Phone',
        value: shown('phone'),
        icon: HugeIcons.strokeRoundedCall02,
        isEditing: _isEditing,
        controller: _phoneController,
        keyboardType: TextInputType.phone,
        validator: (v) => _phoneError(v, 'phone'),
      ),
    );
    add(
      'mobile',
      () => ProfileField(
        label: 'Mobile',
        value: shown('mobile'),
        icon: HugeIcons.strokeRoundedSmartPhone01,
        isEditing: _isEditing,
        controller: _mobileController,
        keyboardType: TextInputType.phone,
        validator: (v) => _phoneError(v, 'mobile'),
      ),
    );
    add(
      'website',
      () => ProfileField(
        label: 'Website',
        value: shown('website'),
        icon: HugeIcons.strokeRoundedWebDesign02,
        isEditing: _isEditing,
        controller: _websiteController,
        keyboardType: TextInputType.url,
        validator: _websiteError,
      ),
    );
    add(
      'function',
      () => ProfileField(
        label: 'Job Title',
        value: shown('function'),
        icon: HugeIcons.strokeRoundedWorkHistory,
        isEditing: _isEditing,
        controller: _jobTitleController,
      ),
    );
    add(
      'tz',
      () => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProfileField(
            label: 'Timezone',
            value: provider.timezoneLabel(shown('tz')),
            icon: HugeIcons.strokeRoundedClock01,
            isEditing: _isEditing,
            onEdit: _isEditing ? _showTimezonePicker : null,
          ),
          _timezoneNotice(shown('tz')),
        ],
      ),
    );
    // Read-only: tapping explains why.
    add(
      'company_id',
      () => ProfileField(
        label: 'Company',
        value: _nameOf(userData['company_id']) ?? '',
        icon: HugeIcons.strokeRoundedBuilding05,
        isEditing: _isEditing,
        onNonEditableTap: () => CustomSnackbar.showInfo(
          context,
          'Company cannot be modified from this screen',
        ),
      ),
    );
    add(
      'parent_id',
      () => ProfileField(
        label: 'Related Company',
        value: _nameOf(userData['parent_id']) ?? '',
        icon: HugeIcons.strokeRoundedBuilding01,
        isEditing: _isEditing,
        onEdit: _isEditing ? _showRelatedCompanyPicker : null,
      ),
    );

    const addressFields = [
      'street',
      'street2',
      'city',
      'zip',
      'state_id',
      'country_id',
    ];
    if (addressFields.any(provider.isProfileFieldAvailable)) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 20));
      rows.add(
        ProfileField(
          label: 'Address',
          value: provider.formatAddress(userData),
          icon: HugeIcons.strokeRoundedLocation05,
          isEditing: _isEditing,
          onEdit: _isEditing ? _showEditAddress : null,
        ),
      );
    }
    return rows;
  }

  Widget _offlineBanner(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2A2A2A) : const Color(0xFFFFF3CD),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFFFEEBA),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.wifi_off_rounded,
            size: 18,
            color: isDark ? Colors.white70 : const Color(0xFF856404),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'You are offline. Reconnect to save changes.',
              style: TextStyle(
                fontSize: 12.5,
                color: isDark ? Colors.white70 : const Color(0xFF856404),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final barColor = isDark ? Colors.grey[900]! : Colors.white;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop) await _handleBack();
      },
      child: SafeScaffold(
        backgroundColor: barColor,
        appBar: AppBar(
          title: Text(
            'Profile Details',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black,
              fontSize: 18,
            ),
          ),
          leading: IconButton(
            onPressed: _handleBack,
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedArrowLeft01,
              color: isDark ? Colors.white : Colors.black,
            ),
          ),
          backgroundColor: barColor,
          surfaceTintColor: Colors.transparent,
          actions: [
            ...[
              if (_isEditing)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextButton(
                    onPressed: _cancelEdit,
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.2,
                        color: isDark ? Colors.grey[400] : Colors.grey[600],
                      ),
                    ),
                  ),
                ),
              // Rebuilt on every keystroke, so Save lights up as soon as a
              // field differs from the loaded profile and dims again when the
              // edit is undone or a required field is emptied.
              ListenableBuilder(
                listenable: Listenable.merge([
                  _provider,
                  _nameController,
                  _emailController,
                  _phoneController,
                  _mobileController,
                  _websiteController,
                  _jobTitleController,
                ]),
                builder: (context, _) {
                  final loaded = _provider.userData != null;
                  final canSave = !_isEditing || _canSave;
                  final enabled = loaded && canSave;
                  return TextButton(
                    onPressed: !enabled
                        ? null
                        : () => _isEditing ? _save() : _startEditing(),
                    child: Text(
                      _isEditing ? 'Save' : 'Edit',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                        color: !enabled
                            ? (isDark ? Colors.grey[600] : Colors.grey[400])
                            : _isEditing
                            ? (isDark ? Colors.white : Colors.black)
                            : (AppColors.primary),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
        body: Consumer<ProfileProvider>(
          builder: (context, provider, _) {
            // Gated on the whole initial load, not merely on `userData` being
            // non-null: a cached profile can populate it almost instantly,
            // well before the live fetch finishes. Waiting keeps the shimmer
            // up for the entire load so the screen appears once, fully
            // populated, instead of flashing stale values and then jumping.
            if (!provider.initialLoadComplete) return const ProfileShimmer();

            final userData = provider.userData;
            if (userData == null) {
              if (!provider.hasInternet) {
                return ErrorLottie(
                  title: 'No Internet Connection',
                  subTitle:
                      'You are offline. Profile will appear when data is available.',
                  onPressed: () => provider.fetchUserProfile(),
                );
              }
              if (provider.error != null) {
                return ErrorLottie(
                  title: 'Error',
                  subTitle: 'Something went wrong. Please try again later',
                  onPressed: () => provider.fetchUserProfile(),
                );
              }
              return const EmptyLottie(title: 'No profile data available');
            }

            return RefreshIndicator(
              onRefresh: () => provider.fetchUserProfile(),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!provider.hasInternet) ...[
                      _offlineBanner(isDark),
                      const SizedBox(height: 16),
                    ],
                    _profilePhoto(isDark, provider),
                    const SizedBox(height: 32),
                    const Text(
                      'Personal Information',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 20),
                    ..._buildRows(provider, userData),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
