import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/SwitchAccount/switch_credentials_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../LoginPage/models/session_model.dart';
import '../../../LoginPage/services/network_service.dart';
import '../../../LoginPage/services/odoo_server_database.dart';
import '../../../LoginPage/widgets/login_layout.dart';
import '../../../core/network/odoo_user_agent_client.dart';
import '../../../shared/utils/server_address.dart';
import '../dashboard_mo.dart';

/// Screen for entering and validating the Odoo server URL and database selection.
///
/// This is typically the first screen in the multi-account / switch-account flow.
/// It allows the user to:
/// - Input server address (with http/https protocol selection)
/// - See previously used servers as autocomplete suggestions
/// - Automatically fetch available databases from the server
/// - Select a database from the list
/// - Proceed to credentials login once server + database are valid
///
/// Features:
/// - The protocol dropdown is the single source of truth: it is the scheme the
///   server is probed with and the scheme the account is saved with. A scheme
///   typed, pasted or picked from history moves into the dropdown, and the app
///   never switches `http://` / `https://` behind the user's back — when the
///   chosen one does not work, the error says which to try instead.
/// - Debounced URL validation with loading indicator
/// - History persistence via SharedPreferences (last 10 entries)
/// - User-friendly error messages for common connection issues
/// - Dark/light theme background support
class ServerUrlScreen extends StatefulWidget {
  final String serverUrl;
  final String database;
  final SessionModel session;

  /// Overridable so the screen can be tested without a server.
  final NetworkService? networkService;

  const ServerUrlScreen({
    super.key,
    required this.serverUrl,
    required this.database,
    required this.session,
    this.networkService,
  });

  @override
  State<ServerUrlScreen> createState() => _ServerUrlScreenState();
}

class _ServerUrlScreenState extends State<ServerUrlScreen> {
  // ────────────────────────────────────────────────
  // State variables
  // ────────────────────────────────────────────────
  final TextEditingController _urlController = TextEditingController();

  /// Owned here because the autocomplete is given this screen's controller, and
  /// it requires a controller and focus node together or neither.
  final FocusNode _urlFocusNode = FocusNode();
  String _url = '';
  List<String> _urlSuggestions = [];
  Map<String, Map<String, String>> urlHistory = {};
  List<String> _databases = [];
  String? _selectedDatabase;

  /// Whether the server hides its database list (`list_db = False`) but picks
  /// its own database, so there is none to choose and Next goes on without one.
  bool _serverPicksDatabase = false;

  /// The server hides its database list and the database is settled without
  /// the user: its own ([_serverPicksDatabase]) or the one last signed into on
  /// it. The database field stays hidden then.
  bool _databaseSettled = false;
  bool _isLoading = false;

  /// True from the Next tap until the credentials screen it opens is closed.
  bool _openingCredentials = false;
  String? _errorMessage;

  /// A message about the account rather than the server address — handed back
  /// by the credentials screen when it had to give up (an expired database).
  ///
  /// Kept apart from [_errorMessage] because every address probe resets that,
  /// which would wipe this one at once. It goes when the user edits the server
  /// address, protocol or database.
  String? _notice;
  bool hideHistorySuggestions = false;
  Timer? _debounce;
  String selectedProtocol = ServerAddress.https;
  bool showError = false;

  /// Identifies the latest probe, so a slow answer for an address the user has
  /// since edited cannot overwrite the result for the one now on screen.
  int _probeId = 0;

  /// The address a lookup is under way for, so leaving the field right after
  /// one started does not start a second.
  String? _probingUrl;

  /// The address (scheme + host) the current database list (or its absence)
  /// belongs to, or null while none is known. Next is only offered for that
  /// exact address, so an edit made after the last probe can never be paired
  /// with the previous server's databases.
  String? _probedUrl;

  late final NetworkService _networkService =
      widget.networkService ?? NetworkService();

  /// The address as it currently reads: the field's host with the dropdown's
  /// scheme (or a scheme still written out in the text).
  ServerAddress get _address => ServerAddress.parse(
    _urlController.text,
    fallbackProtocol: selectedProtocol,
  );

  /// Whether the probed address is the one on screen and a database is chosen.
  bool get _canContinue {
    if (_probedUrl == null || _probedUrl != _address.url) return false;
    if (_serverPicksDatabase) return true;
    return _databases.isNotEmpty && _selectedDatabase != null;
  }

  // ────────────────────────────────────────────────
  // Lifecycle
  // ────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _urlFocusNode.addListener(_onUrlFocusChanged);
    _loadUrlHistory();
    _prefillData();
  }

  @override
  void dispose() {
    _urlFocusNode.removeListener(_onUrlFocusChanged);
    _urlController.dispose();
    _urlFocusNode.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  /// Initializes form fields with widget-provided server URL and database.
  ///
  /// - Splits protocol from URL and updates text controller
  /// - Fetches available databases from server
  /// - Auto-selects the database if the server lists it. A server that lists
  ///   none and settles on none goes on with it too, without a field: it is
  ///   the database the account this screen was opened from is signed into
  /// - Calls `setState()` to reflect changes
  Future<void> _prefillData() async {
    if (widget.serverUrl.isEmpty) return;

    // The saved address carries its scheme; it goes into the dropdown, and only
    // the host stays in the field.
    final address = ServerAddress.parse(
      widget.serverUrl,
      fallbackProtocol: selectedProtocol,
    );
    selectedProtocol = address.protocol;

    _url = address.host;
    _urlController.text = address.host;

    // Fetch DB list
    await _fetchDatabaseList();

    if (!mounted) return;
    if (widget.database.isNotEmpty && !_databaseSettled) {
      if (_databases.contains(widget.database)) {
        _selectedDatabase = widget.database;
      } else if (_databases.isEmpty && _probedUrl == _address.url) {
        // The server answered but lists nothing and settles on nothing.
        _databases = [widget.database];
        _selectedDatabase = widget.database;
        _databaseSettled = true;
        showError = false;
        _errorMessage = null;
      }
    }

    setState(() {});
  }

  // ────────────────────────────────────────────────
  // History persistence
  // ────────────────────────────────────────────────

  /// Loads previously saved server URLs + associated metadata from SharedPreferences.
  Future<void> _loadUrlHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final urls = prefs.getStringList('urlHistory') ?? [];
    _urlSuggestions.clear();
    urlHistory.clear();
    for (String entry in urls) {
      try {
        final decoded = jsonDecode(entry);
        final url = (decoded['url'] ?? '').toString().trim();
        // Screens have written the scheme as `https://` and as bare `https`;
        // `'$protocol$url'` turned the second into the host `httpshost`.
        final protocol = ServerAddress.normalizeProtocol(
          decoded['protocol']?.toString(),
        );
        final fullUrl = '$protocol$url';
        _urlSuggestions.add(fullUrl);
        urlHistory[fullUrl] = {
          'db': decoded['db'] ?? '',
          'username': decoded['username'] ?? '',
        };
      } catch (_) {
        if (entry.isNotEmpty) {
          _urlSuggestions.add(entry);
          urlHistory[entry] = {'db': '', 'username': '', 'password': ''};
        }
      }
    }
    _urlSuggestions = _urlSuggestions.toSet().toList();
    setState(() {});
  }

  /// Saves the current server + database + username to history (most recent first).
  /// Keeps only the last 10 entries.
  Future<void> saveUrlHistory({
    required String protocol,
    required String url,
    required String database,
    required String username,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> history = prefs.getStringList('urlHistory') ?? [];
    // Same shape every other writer of this history uses (`https://`, with the
    // separator) — a bare `https` here broke the suggestions built from it.
    final address = ServerAddress.parse(url, fallbackProtocol: protocol);
    final finalProtocol = address.protocol;
    final finalUrl = address.host;
    final entry = jsonEncode({
      'protocol': finalProtocol,
      'url': finalUrl,
      'db': database,
      'username': username,
    });

    // Remove older entry with same server
    history.removeWhere((e) {
      final d = jsonDecode(e);
      return d['url'] == finalUrl && d['protocol'] == finalProtocol;
    });
    history.insert(0, entry);
    await prefs.setStringList('urlHistory', history.take(10).toList());
  }

  // ────────────────────────────────────────────────
  // Business logic
  // ────────────────────────────────────────────────

  /// Handles every edit of the address field (typing, paste, a history pick):
  /// keeps the field and the protocol dropdown in agreement, drops whatever was
  /// looked up for the address before the edit (all of it, when the field was
  /// cleared), and schedules the check — validate, then look up — for a second
  /// after typing stops ([_checkAddress]).
  ///
  /// A scheme written out in [value] is moved into the dropdown and removed
  /// from the field, so there is only ever one scheme on screen and it is the
  /// one used. Before this, a pasted `https://` was probed as typed while the
  /// dropdown still showed `http://` (and the reverse), and flipping the
  /// dropdown afterwards was ignored for as long as the text carried a scheme.
  void _handleUrlChanged(String value) {
    if (_notice != null) setState(() => _notice = null);
    final scheme = ServerAddress.schemeOf(value);
    if (scheme != null) {
      final host = value.trimLeft().substring(scheme.length);
      setState(() => selectedProtocol = scheme);
      _urlController.value = TextEditingValue(
        text: host,
        selection: TextSelection.collapsed(offset: host.length),
      );
    }

    if (_debounce?.isActive ?? false) _debounce!.cancel();

    // Whatever was looked up belongs to the address before this edit, so it
    // goes at once — the database list, any error, and any answer still on its
    // way. Clearing the field is the same, with nothing left to check.
    _probeId++;
    _probingUrl = null;
    final cleared = _address.host.isEmpty;
    setState(() {
      _url = _address.host;
      _databases = [];
      _selectedDatabase = null;
      _serverPicksDatabase = false;
      _databaseSettled = false;
      _probedUrl = null;
      _errorMessage = null;
      _isLoading = false;
    });

    if (cleared) return;
    _debounce = Timer(const Duration(seconds: 1), _checkAddress);
  }

  /// Validates the address, then looks it up.
  ///
  /// Run a second after typing stops, and when the user leaves the field. Text
  /// that cannot be an address gets a plain message instead of a network
  /// error, and no request.
  Future<void> _checkAddress() async {
    if (!mounted) return;
    final address = _address;
    if (address.host.isEmpty) return;

    if (!ServerAddress.isWellFormedHost(address.host)) {
      _probeId++;
      _probingUrl = null;
      setState(() {
        _databases = [];
        _selectedDatabase = null;
        _serverPicksDatabase = false;
        _databaseSettled = false;
        _probedUrl = null;
        _isLoading = false;
        showError = true;
        _errorMessage =
            'Enter a valid server address, for example odoo.example.com.';
      });
      return;
    }
    await _fetchDatabaseList();
  }

  /// Checks the address as soon as the user leaves the field — or presses Done,
  /// which does the same — rather than waiting out the second after typing. An
  /// address that was already looked up, or is being, is left alone.
  void _onUrlFocusChanged() {
    if (_urlFocusNode.hasFocus) return;

    final address = _address;
    if (address.host.isEmpty) return;
    if (_probedUrl == address.url || _probingUrl == address.url) return;

    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _checkAddress();
  }

  /// Asks the server for its databases using exactly the protocol selected in
  /// the dropdown — one attempt, no silent retry with the other scheme.
  ///
  /// Retrying `http://` after `https://` failed (or the reverse) made the
  /// screen show one scheme while the account was saved with another, and sent
  /// the password in clear text without the user having chosen to. Instead the
  /// error says which protocol to switch to ([describeConnectionError]).
  ///
  /// The address is read from the field when this runs, never passed in, and
  /// only the latest probe may write its result.
  Future<void> _fetchDatabaseList() async {
    final address = _address;
    if (address.host.isEmpty) return;

    final probe = ++_probeId;
    _probingUrl = address.url;
    setState(() {
      _isLoading = true;
      _databases = [];
      _serverPicksDatabase = false;
      _databaseSettled = false;
      _errorMessage = null;
      _probedUrl = null;
    });

    try {
      final dbList = await _networkService.fetchDatabaseList(address.url);
      if (!mounted || probe != _probeId) return;

      if (dbList.isEmpty) {
        // Reachable, but nothing to pick from.
        setState(() {
          _databases = [];
          _selectedDatabase = null;
          _probedUrl = address.url;
          showError = true;
          _errorMessage =
              'The database manager has been disabled by the administrator';
        });
        return;
      }

      /// De-duplicated because the dropdown requires exactly one item per
      /// value, and sorted to match the login screen's ordering.
      final uniqueDbList = dbList.toSet().toList()
        ..sort((a, b) => a.compareTo(b));

      setState(() {
        _databases = uniqueDbList;
        _probedUrl = address.url;
        showError = false;

        /// A database chosen for a previously typed server must not survive
        /// into this list: the dropdown asserts as soon as its value is
        /// missing from its items, which is what happens when the URL is
        /// edited to point at a different Odoo instance.
        if (!uniqueDbList.contains(_selectedDatabase)) {
          _selectedDatabase = uniqueDbList.length == 1
              ? uniqueDbList.first
              : null;
        }
      });
    } on DatabaseListingDisabledException {
      if (!mounted || probe != _probeId) return;
      if (await _useServerPickedDatabase(probe, address) ||
          await _useRememberedDatabase(probe, address)) {
        return;
      }
      // The server answered, so this protocol works — it just does not list
      // its databases (`list_db = False`) and settles on none. Odoo's own
      // words for that.
      setState(() {
        _databases = [];
        _selectedDatabase = null;
        _probedUrl = address.url;
        showError = true;
        _errorMessage =
            'The database manager has been disabled by the administrator';
      });
    } catch (e) {
      if (!mounted || probe != _probeId) return;
      // An HTML page instead of the list, e.g. from a proxy that blocks it,
      // can still come from a server that picks its own database.
      if (e is FormatException &&
          (await _useServerPickedDatabase(probe, address) ||
              await _useRememberedDatabase(probe, address))) {
        return;
      }
      setState(() {
        _databases = [];
        _selectedDatabase = null;
        _probedUrl = null;
        showError = true;
        _errorMessage = describeConnectionError(e, protocol: address.protocol);
      });
    } finally {
      if (probe == _probeId) _probingUrl = null;
      if (mounted && probe == _probeId) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Switches the form to a server that does not list its databases but picks
  /// its own (see [OdooServerDatabase.serverPicksDatabase]).
  ///
  /// Returns true when it did, and also when a newer probe started meanwhile
  /// (that one then sets the form); false leaves the failure to the caller.
  Future<bool> _useServerPickedDatabase(
    int probe,
    ServerAddress address,
  ) async {
    // Checked over the same default client the sign-in uses, so this mode is
    // only offered where that sign-in can go through.
    final picksDatabase = await withOdooUserAgentClient(
      (client) =>
          OdooServerDatabase.serverPicksDatabase(address.url, client: client),
    );
    if (!mounted || probe != _probeId) return true;
    if (!picksDatabase) return false;
    setState(() {
      _databases = [];
      _selectedDatabase = null;
      _serverPicksDatabase = true;
      _databaseSettled = true;
      _probedUrl = address.url;
      showError = false;
      _errorMessage = null;
    });
    return true;
  }

  /// Settles on the database last signed into on [address]'s server, as a
  /// browser falls back to the one in its session cookie. Only for a server
  /// that hides its list and picks no database itself. Returns whether there
  /// was one; a newer probe is left to set the form itself.
  Future<bool> _useRememberedDatabase(int probe, ServerAddress address) async {
    final remembered = await OdooServerDatabase.rememberedDatabase(address.url);
    if (remembered == null) return false;
    if (!mounted || probe != _probeId) return true;
    setState(() {
      _databases = [remembered];
      _selectedDatabase = remembered;
      _serverPicksDatabase = false;
      _databaseSettled = true;
      _probedUrl = address.url;
      showError = false;
      _errorMessage = null;
    });
    return true;
  }

  /// Leaves Add Account for the screen that opened it (Configuration).
  ///
  /// Configuration stays underneath for the whole flow, so this is a plain pop.
  /// Only if nothing is underneath — it is never opened that way — does it fall
  /// back to the dashboard.
  void _goBack() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      navigator.pushReplacement(
        MaterialPageRoute(builder: (context) => DashboardMoPage()),
      );
    }
  }

  // ────────────────────────────────────────────────
  // UI Building
  // ────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final shownMessage = (showError ? _errorMessage : null) ?? _notice;

    return PopScope(
      // Back (the system gesture or the arrow below) returns to the screen that
      // opened Add Account — Configuration — rather than pushing a second
      // Dashboard on top of the stack.
      canPop: Navigator.of(context).canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      child: LoginLayout(
        title: 'Add Account',
        subtitle: 'Enter your server details to continue',
        backButton: Positioned(
          top: MediaQuery.of(context).padding.top + 8,
          left: 16,
          child: IconButton(
            tooltip: 'Back',
            icon: Icon(
              HugeIcons.strokeRoundedArrowLeft01,
              color: _isLoading ? Colors.white54 : Colors.white,
              size: 24,
            ),
            onPressed: _isLoading ? null : _goBack,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // URL + protocol input with autocomplete
            _UrlInputField(
              controller: _urlController,
              focusNode: _urlFocusNode,
              protocol: selectedProtocol,
              url: _url,
              isLoading: _isLoading,
              urlSuggestions: _urlSuggestions,
              urlHistory: urlHistory,
              hideHistorySuggestions: hideHistorySuggestions,
              onUrlChanged: _handleUrlChanged,
              onProtocolChanged: (value) {
                // An explicit choice: probe the address now on screen with
                // exactly this scheme.
                if (_debounce?.isActive ?? false) {
                  _debounce!.cancel();
                }
                setState(() {
                  selectedProtocol = value;
                  _notice = null;
                });
                _checkAddress();
              },
              onDatabaseSelected: (db) {
                setState(() {
                  _selectedDatabase = db;
                  _notice = null;
                });
              },
            ),
            const SizedBox(height: 16),

            // Database dropdown
            if (!_databaseSettled && _databases.isNotEmpty) ...[
              LoginDropdownField(
                hint: 'Database',
                value: _selectedDatabase,
                items: _databases,
                onChanged: (db) => setState(() {
                  _selectedDatabase = db;
                  _notice = null;
                }),
                validator: null,
              ),
              const SizedBox(height: 16),
            ],

            LoginInsecureProtocolNote(protocol: selectedProtocol),
            LoginErrorDisplay(error: shownMessage),

            // Only offered for the address that was actually probed — see
            // `_canContinue`.
            LoginButton(
              text: 'Next',
              isLoading: _isLoading,
              isEnabled: _canContinue && !_openingCredentials,
              loadingWidget: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Checking',
                    style: GoogleFonts.manrope(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 12),
                  LoadingAnimationWidget.staggeredDotsWave(
                    color: Colors.white,
                    size: 28,
                  ),
                ],
              ),
              onPressed: () async {
                // Ignored until the credentials screen it
                // opens has been closed, so a double tap
                // cannot open it twice.
                if (_openingCredentials) return;
                _openingCredentials = true;
                try {
                  // Read from the field at tap time, not from
                  // state captured by an earlier debounce.
                  final address = _address;
                  // Empty when the server picks its own database: the
                  // credentials screen learns its name at sign-in.
                  final String finalDb = _serverPicksDatabase
                      ? ''
                      : _selectedDatabase!;
                  if (finalDb.isEmpty && !_serverPicksDatabase) {
                    setState(() {
                      showError = true;
                      _errorMessage = "Database name is required";
                    });
                    return;
                  }

                  // The credentials screen hands back the
                  // reason when it had to give up (an
                  // expired database), to be shown here.
                  final notice = await Navigator.push<String>(
                    context,
                    MaterialPageRoute<String>(
                      builder: (_) => SwitchCredentialsScreen(
                        serverUrl: address.host,
                        database: finalDb,
                        serverPicksDatabase: _serverPicksDatabase,
                        // The dropdown's scheme: the one the
                        // server was probed with.
                        protocol: address.protocol,
                        urlInput: address.host,
                        session: widget.session,
                      ),
                    ),
                  );
                  if (!mounted || notice == null) return;
                  setState(() => _notice = notice);
                } finally {
                  _openingCredentials = false;
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _UrlInputField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String protocol;
  final String url;
  final bool isLoading;
  final List<String> urlSuggestions;
  final Map<String, Map<String, String>> urlHistory;
  final void Function(String) onUrlChanged;
  final ValueChanged<String> onProtocolChanged;
  final void Function(String) onDatabaseSelected;
  final bool hideHistorySuggestions;

  const _UrlInputField({
    required this.controller,
    required this.focusNode,
    required this.protocol,
    required this.url,
    required this.isLoading,
    required this.urlSuggestions,
    required this.urlHistory,
    required this.onUrlChanged,
    required this.onProtocolChanged,
    required this.onDatabaseSelected,
    required this.hideHistorySuggestions,
  });

  @override
  Widget build(BuildContext context) {
    // `optionsViewBuilder` below reads `constraints.maxWidth` to size the
    // suggestions card to the field's own width, instead of leaving it to
    // auto-size (and potentially run narrower/wider than the field).
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildField(context, constraints.maxWidth),
    );
  }

  Widget _buildField(BuildContext context, double fieldWidth) {
    return RawAutocomplete<String>(
      /// Without these the autocomplete builds a controller of its own while
      /// the field below is driven by `controller`, so it only ever sees an
      /// empty value and no suggestion ever matches. Sharing one controller
      /// also means selecting a suggestion fills the field, which is what the
      /// history list is for.
      textEditingController: controller,
      focusNode: focusNode,

      /// What picking an entry writes into the field: the host, not the whole
      /// address — the scheme goes to the dropdown. Writing the whole address
      /// and then trimming it to the host, as this used to, made the trim look
      /// like a fresh edit to the autocomplete, which answered by opening the
      /// list again with the chosen server in it.
      displayStringForOption: (option) => ServerAddress.parse(option).host,
      optionsBuilder: (value) {
        if (hideHistorySuggestions) return const Iterable<String>.empty();

        final input = value.text.trim().toLowerCase();
        if (input.isEmpty) return const Iterable<String>.empty();

        // Picking a history entry moves its scheme into the dropdown and leaves
        // only the host here. That is the entry itself, so do not offer it again
        // right after it was chosen.
        if (urlSuggestions.any((u) => u.toLowerCase() == '$protocol$input')) {
          return const Iterable<String>.empty();
        }

        return urlSuggestions.where((u) => u.toLowerCase().contains(input));
      },

      onSelected: (selection) {
        onUrlChanged(selection);
        final entry = urlHistory[selection];
        if (entry != null && entry['db']?.isNotEmpty == true) {
          onDatabaseSelected(entry['db']!);
        }
      },

      fieldViewBuilder: (context, ctrl, fieldFocusNode, onSubmitted) {
        // The sign-in screen's server field: same text, icons and prefix.
        return TextFormField(
          controller: ctrl,
          focusNode: fieldFocusNode,
          cursorColor: Colors.black,
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Server address is required';
            }
            return null;
          },
          onChanged: onUrlChanged,
          style: GoogleFonts.manrope(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: Colors.black,
          ),
          decoration: loginUrlDecoration(
            hint: 'Server Address',
            isLoading: isLoading,
            prefix: LoginProtocolPrefix(
              selectedProtocol: const ['http://', 'https://'].contains(protocol)
                  ? protocol
                  : 'https://',
              onChanged: onProtocolChanged,
            ),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: fieldWidth,
              margin: const EdgeInsets.only(top: 5),
              // Capped instead of left to grow with the suggestion count —
              // an unbounded list here was spilling down over whatever sits
              // below the field, since this overlay paints in the root
              // `Overlay`, above the rest of the page.
              constraints: const BoxConstraints(maxHeight: 200),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options.elementAt(index);
                  return InkWell(
                    onTap: () {
                      onSelected(option);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                      child: Text(
                        option,
                        style: GoogleFonts.manrope(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
