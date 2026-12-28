import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/network/odoo_user_agent_client.dart';
import '../../core/providers/motion_provider.dart';
import '../../shared/utils/server_address.dart';
import '../../core/security/server_trust.dart';
import '../services/network_service.dart';
import '../services/odoo_server_database.dart';
import '../widgets/login_layout.dart';

import 'credential_page.dart';
import '../../shared/utils/odoo_error.dart';

/// Login screen for entering server URL and selecting database.
///
/// Features:
/// • URL autocomplete from history
/// • Auto database fetch with debounce
/// • Protocol switching (HTTP / HTTPS)
/// • Error handling with user-friendly messages
/// • Navigation to credential page after validation
class LoginScreen extends StatefulWidget {
  /// Why the user was brought back here, shown under the form on arrival —
  /// e.g. the database they were signed in to has expired.
  final String? initialError;

  /// Overridable so the screen can be tested without a server.
  final NetworkService? networkService;

  /// Creates the LoginScreen widget.
  const LoginScreen({super.key, this.initialError, this.networkService});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

/// State class for [LoginScreen].
///
/// Manages:
/// • URL input and suggestions
/// • Database list fetching
/// • Error handling and loading states
/// • Form validation and navigation
class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _urlController = TextEditingController();

  /// Owned here rather than left to [RawAutocomplete] because the autocomplete
  /// is given this state's controller, and it requires both or neither.
  final FocusNode _urlFocusNode = FocusNode();

  String selectedProtocol = 'https://';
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
  String? _errorMessage;

  /// A message about the account rather than the server address — set from
  /// [LoginScreen.initialError] or when the credentials screen hands one back.
  ///
  /// Kept apart from [_errorMessage] because loading the database list resets
  /// that on every address change, which would wipe this one at once. It goes
  /// when the user edits the server address, protocol or database.
  String? _notice;

  /// The address text last seen, so the controller's selection-only
  /// notifications (e.g. focusing the field) are not mistaken for an edit.
  String _lastUrlText = '';

  /// Identifies the latest lookup, so a slow answer for an address the user has
  /// since edited cannot fill in the databases of the one now on screen.
  int _probeId = 0;

  /// The address (scheme + host) whose databases are showing, or null while
  /// none are. Leaving the field only looks an address up if it is not this
  /// one already.
  String? _probedAddress;
  Timer? _debounce;
  final _formKey = GlobalKey<FormState>();
  late final NetworkService _networkService =
      widget.networkService ?? NetworkService();
  bool showError = false;
  final List<String> _urlSuggestions = [];
  Map<String, Map<String, String>> urlHistory = {};

  /// Initializes listeners and loads saved URL history.
  @override
  void initState() {
    super.initState();
    _notice = widget.initialError;
    if (_selectedDatabase != null && !_databases.contains(_selectedDatabase)) {
      _selectedDatabase = null;
    }
    _urlController.addListener(_onUrlChanged);
    _urlFocusNode.addListener(_onUrlFocusChanged);
    _loadUrlHistory();
  }

  /// Loads saved URL history and prepares autocomplete suggestions.
  ///
  /// Reads from SharedPreferences and reconstructs:
  /// • Full URL suggestions
  /// • Database and username mapping
  Future<void> _loadUrlHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final urls = prefs.getStringList('urlHistory') ?? [];

    _urlSuggestions.clear();
    urlHistory.clear();

    for (String entry in urls) {
      try {
        final decoded = jsonDecode(entry);
        final url = (decoded['url'] ?? '').toString().trim();
        final protocol = (decoded['protocol'] ?? 'https://')
            .toString()
            .toLowerCase();
        // Hosts are case-insensitive, but the writers of this history
        // (spread across several screens) don't agree on casing, so two
        // logins to the same server can be saved as two different-looking
        // strings. Lowercasing here is what actually collapses them back
        // into one suggestion.
        final fullUrl = '$protocol${url.toLowerCase()}';

        if (!_urlSuggestions.contains(fullUrl)) {
          _urlSuggestions.add(fullUrl);
        }

        urlHistory[fullUrl] = {
          'db': decoded['db'] ?? '',
          'username': decoded['username'] ?? '',
        };
      } catch (_) {
        if (entry.isNotEmpty) {
          final normalized = entry.trim().toLowerCase();
          if (!_urlSuggestions.contains(normalized)) {
            _urlSuggestions.add(normalized);
          }
          urlHistory[normalized] = {'db': '', 'username': '', 'password': ''};
        }
      }
    }

    setState(() {});
  }

  /// Handles typing in the server address.
  ///
  /// A second after the user stops typing the address is validated and looked
  /// up ([_checkAddress]); every edit restarts that second. Only an actual
  /// change of the text counts — the controller also notifies when just the
  /// selection moves (focusing the field, placing the caret), which is not
  /// typing and must not restart the check.
  ///
  /// Whatever was looked up belongs to the address before the edit, so it goes
  /// at once — the database list, any error, and any answer still on its way.
  /// That includes clearing the field, which leaves nothing to check and a
  /// clean screen.
  ///
  /// If the user types or pastes a URL with an explicit `http://`/`https://`
  /// prefix, the prefix is stripped from the field (the dropdown already
  /// shows the protocol) and `selectedProtocol` is updated to match.
  void _onUrlChanged() {
    final raw = _urlController.text;
    if (raw == _lastUrlText) return;
    _lastUrlText = raw;
    if (_notice != null) setState(() => _notice = null);

    final match = RegExp(r'^(https?://)', caseSensitive: false).firstMatch(raw);
    if (match != null) {
      final protocol = match.group(1)!.toLowerCase();
      final host = raw.substring(protocol.length);
      setState(() => selectedProtocol = protocol);
      _urlController.value = _urlController.value.copyWith(
        text: host,
        selection: TextSelection.collapsed(offset: host.length),
        composing: TextRange.empty,
      );
      return;
    }

    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _probeId++;
    setState(() {
      _databases = [];
      _selectedDatabase = null;
      _serverPicksDatabase = false;
      _databaseSettled = false;
      _probedAddress = null;
      _errorMessage = null;
      _isLoading = false;
    });

    if (raw.trim().isEmpty) return;
    _debounce = Timer(const Duration(seconds: 1), _checkAddress);
  }

  /// Validates the address, then looks it up.
  ///
  /// Run a second after typing stops, and when the user leaves the field. Text
  /// that cannot be an address gets a plain message instead of a network
  /// error, and no request.
  Future<void> _checkAddress() async {
    if (!mounted) return;
    final host = _urlController.text.trim();
    if (host.isEmpty) return;

    if (!ServerAddress.isWellFormedHost(host)) {
      setState(() {
        _databases = [];
        _selectedDatabase = null;
        _serverPicksDatabase = false;
        _databaseSettled = false;
        _probedAddress = null;
        _isLoading = false;
        showError = true;
        _errorMessage =
            'Enter a valid server address, for example odoo.example.com.';
      });
      return;
    }
    await _fetchDatabaseList();
  }

  /// Fetches the database list from the server using only the currently
  /// selected protocol.
  ///
  /// Mirrors mobo_vansales: a single attempt with `selectedProtocol`, no
  /// automatic retry with the other scheme and no manual database fallback.
  /// On failure a specific, typed error message is shown so the user can
  /// switch the protocol dropdown manually and retry.
  ///
  /// [preferredDatabase] is selected instead of the alphabetically-first
  /// entry when present in the fetched list — used when a suggestion from
  /// history is picked, so the database the user signed into last time isn't
  /// silently swapped out for whichever one sorts first.
  Future<void> _fetchDatabaseList({String? preferredDatabase}) async {
    final probe = ++_probeId;
    setState(() {
      _isLoading = true;
      _databases.clear();
      _selectedDatabase = null;
      _serverPicksDatabase = false;
      _databaseSettled = false;
      _probedAddress = null;
      _errorMessage = null;
    });

    // The scheme and host looked up, kept for the checks in the handlers below.
    var address = '';
    try {
      final rawUrl = _urlController.text.trim();
      final match = RegExp(
        r'^(https?://)',
        caseSensitive: false,
      ).firstMatch(rawUrl);

      String protocol;
      String host;
      if (match != null) {
        protocol = match.group(1)!.toLowerCase();
        host = rawUrl.substring(protocol.length);
        selectedProtocol = protocol;
      } else {
        protocol = selectedProtocol;
        host = rawUrl;
      }

      address = '$protocol$host';
      final dbList = await _networkService.fetchDatabaseList(address);
      if (!mounted || probe != _probeId) return;

      if (dbList.isEmpty) {
        setState(() {
          _databases = [];
          _errorMessage = 'No databases found on this server.';
        });
      } else {
        final uniqueDbList = dbList.toSet().toList()
          ..sort((a, b) => a.compareTo(b));
        setState(() {
          _databases = uniqueDbList;
          _errorMessage = null;
          _probedAddress = '$protocol$host';
          _selectedDatabase =
              (preferredDatabase != null &&
                  uniqueDbList.contains(preferredDatabase))
              ? preferredDatabase
              : uniqueDbList.first;
        });
      }
    } on UntrustedCertificateException {
      if (!mounted || probe != _probeId) return;
      setState(() {
        _databases = [];
        _errorMessage = UntrustedCertificateException.userMessage;
      });
    } on HandshakeException catch (e) {
      if (!mounted || probe != _probeId) return;
      final msg = e.toString().toLowerCase();
      setState(() {
        _databases = [];
        _errorMessage =
            (msg.contains('tls') ||
                msg.contains('ssl') ||
                msg.contains('handshake'))
            ? 'SSL/TLS handshake failed. The server may not support HTTPS. '
                  'Try switching to HTTP instead of HTTPS.'
            : 'Secure connection failed. Try using HTTP instead of HTTPS, '
                  'or contact your administrator.';
      });
    } on SocketException catch (e) {
      if (!mounted || probe != _probeId) return;
      final msg = e.toString().toLowerCase();
      String message;
      if (msg.contains('network is unreachable') ||
          msg.contains('no route to host')) {
        message =
            'No internet connection. Please check your network settings and try again.';
      } else if (msg.contains('connection refused')) {
        message =
            'Connection refused. Please verify the server URL and port are correct, '
            'and that the server is running.';
      } else if (msg.contains('connection timed out') ||
          msg.contains('timed out')) {
        message =
            'Connection timed out. The server may be slow or unreachable. Please try again.';
      } else if (msg.contains('host lookup failed') ||
          msg.contains('failed host lookup')) {
        message =
            'Server not found. Please check the server URL for typos and verify your DNS settings.';
      } else if (msg.contains('ssl') ||
          msg.contains('certificate') ||
          msg.contains('tls')) {
        message =
            'SSL certificate error. Try switching from HTTPS to HTTP, '
            'or contact your administrator about the server certificate.';
      } else {
        message =
            'Network error: ${e.message}. Please check your internet connection and server URL.';
      }
      setState(() {
        _databases = [];
        _errorMessage = message;
      });
    } on TimeoutException catch (_) {
      if (!mounted || probe != _probeId) return;
      setState(() {
        _databases = [];
        _errorMessage =
            'Connection timed out. The server may be slow or unreachable. '
            'Try switching between HTTP and HTTPS, then try again.';
      });
    } on TlsException catch (_) {
      if (!mounted || probe != _probeId) return;
      setState(() {
        _databases = [];
        _errorMessage =
            'TLS/SSL error. The server certificate may be invalid or the server '
            'does not support HTTPS. Try switching to HTTP.';
      });
    } on DatabaseListingDisabledException {
      if (!mounted || probe != _probeId) return;
      if (await _useServerPickedDatabase(probe, address) ||
          await _useRememberedDatabase(probe, address)) {
        return;
      }
      setState(() {
        _databases = [];
        // Odoo's own words for a hidden list with no database it picks.
        _errorMessage =
            'The database manager has been disabled by the administrator';
      });
    } on FormatException catch (e) {
      if (!mounted || probe != _probeId) return;
      // An HTML page instead of the list, e.g. from a proxy that blocks it,
      // can still come from a server that picks its own database.
      if (address.isNotEmpty &&
          (await _useServerPickedDatabase(probe, address) ||
              await _useRememberedDatabase(probe, address))) {
        return;
      }
      final msg = e.toString().toLowerCase();
      setState(() {
        _databases = [];
        _errorMessage =
            (msg.contains('html') ||
                msg.contains('<!doctype') ||
                msg.contains('<html'))
            ? 'Invalid server response. This may not be an Odoo server, '
                  'Check if HTTPS should be HTTP.'
            : 'Server returned an unexpected data format. '
                  'Please verify this is a valid Odoo server URL.';
      });
    } on HttpException catch (e) {
      if (!mounted || probe != _probeId) return;
      final msg = e.message.toLowerCase();
      setState(() {
        _databases = [];
        _errorMessage =
            (msg.contains('301') ||
                msg.contains('302') ||
                msg.contains('redirect'))
            ? 'Server redirected the request. Try switching between HTTP and HTTPS.'
            : 'HTTP error: ${e.message}. Please verify the server URL is correct.';
      });
    } catch (e) {
      if (!mounted || probe != _probeId) return;
      final msg = e.toString().toLowerCase();
      String message;
      if (msg.contains('ssl') ||
          msg.contains('certificate') ||
          msg.contains('tls') ||
          msg.contains('handshake')) {
        message =
            'SSL/Certificate error. Try switching from HTTPS to HTTP '
            'or contact your administrator.';
      } else if (msg.contains('http') && msg.contains('https')) {
        message = 'Protocol mismatch. Try switching between HTTP and HTTPS.';
      } else if (msg.contains('refused') || msg.contains('unreachable')) {
        message =
            'Cannot reach the server. Please check the URL and your internet connection.';
      } else {
        message =
            '${odooErrorMessage(e, fallback: 'The server did not answer as '
                'expected.')} Please verify your server URL and try again.';
      }
      setState(() {
        _databases = [];
        _errorMessage = message;
      });
    } finally {
      if (mounted && probe == _probeId) {
        setState(() {
          showError = true;
          _isLoading = false;
        });
      }
    }
  }

  /// Switches the form to a server that does not list its databases but picks
  /// its own (see [OdooServerDatabase.serverPicksDatabase]).
  ///
  /// Returns true when it did, and also when a newer lookup started meanwhile
  /// (that one then sets the form); false leaves the failure to the caller.
  Future<bool> _useServerPickedDatabase(int probe, String address) async {
    // Checked over the same default client the sign-in uses, so this mode is
    // only offered where that sign-in can go through.
    final picksDatabase = await withOdooUserAgentClient(
      (client) =>
          OdooServerDatabase.serverPicksDatabase(address, client: client),
    );
    if (!mounted || probe != _probeId) return true;
    if (!picksDatabase) return false;
    setState(() {
      _databases = [];
      _selectedDatabase = null;
      _serverPicksDatabase = true;
      _databaseSettled = true;
      _probedAddress = address;
      _errorMessage = null;
    });
    return true;
  }

  /// Settles on the database last signed into on [address]'s server, as a
  /// browser falls back to the one in its session cookie. Only for a server
  /// that hides its list and picks no database itself. Returns whether there
  /// was one; a newer lookup is left to set the form itself.
  Future<bool> _useRememberedDatabase(int probe, String address) async {
    final remembered = await OdooServerDatabase.rememberedDatabase(address);
    if (remembered == null) return false;
    if (!mounted || probe != _probeId) return true;
    setState(() {
      _databases = [remembered];
      _selectedDatabase = remembered;
      _serverPicksDatabase = false;
      _databaseSettled = true;
      _probedAddress = address;
      _errorMessage = null;
    });
    return true;
  }

  /// Disposes controllers and timers to prevent memory leaks.
  @override
  void dispose() {
    _urlController.dispose();
    _urlFocusNode.removeListener(_onUrlFocusChanged);
    _urlFocusNode.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  /// Refreshes the saved server suggestions when the URL field gains focus.
  ///
  /// Registered once, in [initState]. Doing it from `fieldViewBuilder` — as
  /// this used to — attaches another listener on every rebuild, so the history
  /// was reloaded once per rebuild and the listeners were never released.
  void _onUrlFocusChanged() {
    if (_urlFocusNode.hasFocus) {
      _loadUrlHistory();
      return;
    }
    _lookUpWhenFinished();
  }

  /// Checks the address as soon as the user leaves the field — or presses Done,
  /// which does the same — rather than waiting out the second after typing. An
  /// address that was already looked up, or is being, is left alone.
  void _lookUpWhenFinished() {
    final host = _urlController.text.trim();
    if (host.isEmpty) return;
    if (_probedAddress == '$selectedProtocol$host' || _isLoading) return;

    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _checkAddress();
  }

  /// The server step, laid out as in mobo CRM: the address field with its
  /// scheme picker and saved-server suggestions, the database picker once the
  /// server has listed its databases, a message line, and Next.
  @override
  Widget build(BuildContext context) {
    final shownMessage = (showError ? _errorMessage : null) ?? _notice;

    return LoginLayout(
      title: 'Sign In',
      subtitle: 'Configure your server connection',
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildInputField(controller: _urlController, label: 'Server URL'),
              const SizedBox(height: 16),
              if (!_databaseSettled && _databases.isNotEmpty) ...[
                _buildDropdown(),
                const SizedBox(height: 16),
              ],
              LoginInsecureProtocolNote(protocol: selectedProtocol),
              LoginErrorDisplay(error: shownMessage),
              LoginButton(
                text: 'Next',
                isLoading: _isLoading,
                isEnabled:
                    _urlController.text.trim().isNotEmpty &&
                    (_selectedDatabase != null || _serverPicksDatabase),
                onPressed:
                    (!_serverPicksDatabase &&
                        (_databases.isEmpty || _selectedDatabase == null))
                    ? null
                    : _goToCredentials,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the credentials step for the chosen server and database.
  ///
  /// The credentials screen hands back the reason when it had to give up (an
  /// expired database), to be shown here.
  Future<void> _goToCredentials() async {
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);
    setState(() => showError = true);
    if (_errorMessage != null) return;
    if (!_formKey.currentState!.validate()) return;

    final url = _urlController.text.trim().replaceFirst(
      RegExp(r'^https?://'),
      '',
    );
    // Empty when the server picks its own database: the credentials step
    // learns its name at sign-in.
    final finalDb = _serverPicksDatabase ? '' : _selectedDatabase!;
    final duration = motionProvider.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 300);

    final notice = await Navigator.push<String>(
      context,
      PageRouteBuilder<String>(
        pageBuilder: (context, animation, secondaryAnimation) =>
            CredentialsPage(
              protocol: selectedProtocol,
              url: url,
              database: finalDb,
              serverPicksDatabase: _serverPicksDatabase,
            ),
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          if (motionProvider.reduceMotion) return child;
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
    if (!mounted || notice == null) return;
    setState(() => _notice = notice);
  }

  /// Builds server URL input field with autocomplete support.
  ///
  /// Features:
  /// • URL history suggestions
  /// • Protocol selector dropdown
  /// • Loading indicator
  /// • Validation support
  Widget _buildInputField({
    required TextEditingController controller,
    required String label,
    bool obscure = false,
    Function(String)? onChanged,
  }) {
    // `optionsViewBuilder` below reads `fieldWidth` to size the suggestions
    // card to the field's own width, instead of leaving it to auto-size (and
    // potentially run narrower/wider than the field it belongs to).
    return LayoutBuilder(
      builder: (context, constraints) => _buildAutocompleteField(
        controller: controller,
        label: label,
        obscure: obscure,
        onChanged: onChanged,
        fieldWidth: constraints.maxWidth,
      ),
    );
  }

  Widget _buildAutocompleteField({
    required TextEditingController controller,
    required String label,
    required bool obscure,
    required Function(String)? onChanged,
    required double fieldWidth,
  }) {
    return RawAutocomplete<String>(
      /// The page's own controller and focus node are handed to the
      /// autocomplete instead of letting it create its own. With two
      /// controllers they had to be kept in step from inside
      /// `fieldViewBuilder`, and writing to a controller during build notifies
      /// the enclosing `Form`, which then rebuilds mid-build — the
      /// "setState() called during build" crash. One controller removes the
      /// need for any syncing.
      textEditingController: controller,
      focusNode: _urlFocusNode,

      /// What picking an entry writes into the field: the host, not the whole
      /// address — the scheme goes to the dropdown. Writing the whole address
      /// and then trimming it to the host made the trim look like a fresh edit
      /// to the autocomplete, which answered by opening the list again.
      displayStringForOption: (option) => ServerAddress.parse(option).host,
      optionsBuilder: (TextEditingValue textEditingValue) {
        // Once a database list is already showing for the current URL, the
        // suggestion overlay would just pop up over/behind it for no benefit
        // — so it's suppressed rather than left to collide with it.
        if (_databases.isNotEmpty || _serverPicksDatabase) {
          return const Iterable<String>.empty();
        }

        final input = textEditingValue.text.trim().toLowerCase();
        if (input.isEmpty) return _urlSuggestions;

        // Picking a saved server moves its scheme into the dropdown and leaves
        // only the host here — which is that very entry, so it is not offered
        // again. This has to hold however often the options are re-evaluated:
        // a pick triggers several re-evaluations (the lookup that follows
        // rebuilds the screen), and a flag that skipped only the first one let
        // the list come back, with the chosen server as its one entry.
        if (_urlSuggestions.any(
          (url) => url.toLowerCase() == '$selectedProtocol$input',
        )) {
          return const Iterable<String>.empty();
        }

        // Prefix matches are ranked first so typing the start of a known
        // server surfaces it immediately; a plain substring match is only
        // used as a fallback for the rest.
        final prefixMatches = _urlSuggestions
            .where((url) => url.toLowerCase().startsWith(input))
            .toList();
        final substringMatches = _urlSuggestions.where(
          (url) =>
              !prefixMatches.contains(url) && url.toLowerCase().contains(input),
        );

        return [...prefixMatches, ...substringMatches];
      },
      onSelected: (String selection) async {
        String host = selection;
        String protocol = selectedProtocol;
        if (selection.startsWith('https://')) {
          protocol = 'https://';
          host = selection.substring(8);
        } else if (selection.startsWith('http://')) {
          protocol = 'http://';
          host = selection.substring(7);
        }

        setState(() => selectedProtocol = protocol);

        /// Text and caret are set together: assigning only the text leaves the
        /// caret wherever it was, which is out of range whenever the suggestion
        /// is shorter than what was typed.
        controller.value = TextEditingValue(
          text: host,
          selection: TextSelection.collapsed(offset: host.length),
        );

        /// The assignment above runs through `_onUrlChanged`, which re-arms
        /// its own debounced fetch. Left alone, that fetch would fire ~1s
        /// later and silently replace the database restored below with
        /// whichever one sorts first — cancelling it makes this the only
        /// fetch that runs for this selection.
        if (_debounce?.isActive ?? false) _debounce!.cancel();

        await _fetchDatabaseList(
          preferredDatabase: urlHistory[selection]?['db'],
        );
      },

      fieldViewBuilder:
          (context, fieldController, focusNode, onFieldSubmitted) {
            /// `fieldController` and `focusNode` are the ones passed in above,
            /// so there is nothing to synchronise here.
            return TextFormField(
              controller: fieldController,
              focusNode: focusNode,
              obscureText: obscure,
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return '$label is required';
                }
                return null;
              },
              // Assigning `controller.text` here would collapse the caret to
              // the end on every keystroke, making the middle of a URL
              // uneditable — the field already writes to this controller.
              onChanged: onChanged,
              cursorColor: Colors.black,
              style: GoogleFonts.manrope(
                color: Colors.black,
                fontSize: 14,
                fontWeight: FontWeight.w400,
              ),
              decoration: loginUrlDecoration(
                hint: 'Enter Server Address',
                isLoading: _isLoading,
                prefix: LoginProtocolPrefix(
                  selectedProtocol: selectedProtocol,
                  onChanged: (value) {
                    setState(() {
                      selectedProtocol = value;
                      _notice = null;
                    });
                    if (_debounce?.isActive ?? false) _debounce!.cancel();
                    _checkAddress();
                  },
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
              // an unbounded list here was spilling down over the Next
              // button since this overlay paints in the root `Overlay`,
              // above the rest of the page, regardless of what's visually
              // beneath it in the page's own widget tree.
              constraints: const BoxConstraints(maxHeight: 200),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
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
                      padding: const EdgeInsets.all(12.0),
                      child: Text(
                        option,
                        style: GoogleFonts.manrope(
                          fontSize: 14,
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

  /// The database picker, as in mobo CRM.
  Widget _buildDropdown() {
    return LoginDropdownField(
      hint: 'Select Database',
      value: _selectedDatabase,
      items: _databases,
      onChanged: (value) {
        setState(() {
          _selectedDatabase = value;
          _notice = null;
        });
      },
      validator: (value) {
        if (value == null || value.isEmpty) {
          return 'Please select a database';
        }
        return null;
      },
    );
  }
}
