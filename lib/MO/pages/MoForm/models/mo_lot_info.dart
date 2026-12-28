/// The lot/serial side of a manufacturing order, read off the `mrp.production`
/// record and shaped by the Odoo version it came from.
///
/// This is the Dart twin of the `lot_producing_id(s)` block in the MO form view.
/// The supported versions disagree on the details, so every rule below cites the
/// view attribute it mirrors:
///
/// | | 17 / 18 | 19 | 20 |
/// |---|---|---|---|
/// | field | `lot_producing_id` (many2one) | `lot_producing_ids` (many2many) | same as 19 |
/// | shown | `state != 'draft'` and tracked | not draft/cancel, tracked, and not a done serial MO with qty > 1 | same as 19 |
/// | generate | button while no lot is set | *Generate Lot* / *Generate Serial* (the latter even with a lot set when qty ≠ 1) | *Generate Lot Number* / *Generate Serial Numbers*, and *Edit Serial Numbers* once serials exist and (qty > 1 or count > 1) |
/// | clear | the many2one's own ✕ | *Clear* unless done or a serial MO with qty > 1 | *Clear* unless done or a serial MO with qty > 1 **or** count > 1 |
class MoLotInfo {
  /// Major version of the Odoo server (17, 18, 19, 20…); 0 when unknown.
  final int major;

  /// `product_tracking`: `none`, `lot` or `serial`.
  final String tracking;

  /// `mrp.production.state`.
  final String state;

  /// `product_qty` — quantity to produce.
  final double productQty;

  /// `qty_producing`.
  final double qtyProducing;

  /// Ids of the lot(s)/serial(s) set to be produced.
  final List<int> lotIds;

  /// Name of the lot when the server already sent it (a many2one pair), which
  /// is the case on 17/18. On 19 the many2many only carries ids, so names are
  /// fetched separately.
  final String? lotName;

  /// `serial_numbers_count` (19 only).
  final int serialCount;

  /// `show_serial_mass_produce` (17 only) — the server's own answer to "should
  /// the *Mass Produce* button be offered?".
  final bool showSerialMassProduce;

  /// `product_id`.
  final int? productId;

  /// `company_id`.
  final int? companyId;

  const MoLotInfo({
    required this.major,
    required this.tracking,
    required this.state,
    required this.productQty,
    required this.qtyProducing,
    required this.lotIds,
    required this.lotName,
    required this.serialCount,
    required this.showSerialMassProduce,
    required this.productId,
    required this.companyId,
  });

  /// Reads the lot data out of a `search_read` row of `mrp.production`.
  factory MoLotInfo.fromMo(Map<dynamic, dynamic> mo, {required int major}) {
    final isMany2many = major >= 19;
    final raw = mo[isMany2many ? 'lot_producing_ids' : 'lot_producing_id'];

    var lotIds = <int>[];
    String? lotName;
    if (isMany2many) {
      if (raw is List) lotIds = raw.whereType<int>().toList();
    } else if (raw is List && raw.isNotEmpty && raw.first is int) {
      lotIds = [raw.first as int];
      lotName = raw.length > 1 ? raw[1]?.toString() : null;
    }

    return MoLotInfo(
      major: major,
      tracking: _text(mo['product_tracking'], fallback: 'none'),
      state: _text(mo['state'], fallback: ''),
      productQty: _number(mo['product_qty']),
      qtyProducing: _number(mo['qty_producing']),
      lotIds: lotIds,
      lotName: lotName,
      serialCount: _number(mo['serial_numbers_count']).toInt(),
      showSerialMassProduce: mo['show_serial_mass_produce'] == true,
      productId: _many2oneId(mo['product_id']),
      companyId: _many2oneId(mo['company_id']),
    );
  }

  // ── Version-dependent facts ────────────────────────────────────────

  /// True on 19+, where one MO can carry several serial numbers.
  bool get usesManyLots => major >= 19;

  /// Name of the field holding the lot(s) on this server.
  String get lotField =>
      usesManyLots ? 'lot_producing_ids' : 'lot_producing_id';

  // ── Tracking ───────────────────────────────────────────────────────

  bool get isTracked => tracking != 'none' && tracking.isNotEmpty;
  bool get isSerial => tracking == 'serial';
  bool get isLot => tracking == 'lot';
  bool get hasLots => lotIds.isNotEmpty;

  /// A serial-tracked order of more than one unit: needs one serial number per
  /// unit, so it is produced through the serial-numbers sheet rather than a
  /// single lot field.
  bool get isSerialBatch => isSerial && productQty > 1;

  // ── What the form shows ────────────────────────────────────────────

  /// Whether the Lot/Serial Number field is shown at all.
  bool get isVisible {
    if (!isTracked) return false;
    if (state == 'draft' || state.isEmpty) return false;
    if (usesManyLots) {
      if (state == 'cancel') return false;
      if (state == 'done' && isSerialBatch) return false;
    }
    return true;
  }

  /// States in which the production can still be changed.
  bool get isOpen =>
      state == 'confirmed' || state == 'progress' || state == 'to_close';

  /// 19 hides the single-lot field for serial orders that carry (or will
  /// carry) several numbers and shows a count instead.
  bool get showsSerialCount =>
      usesManyLots && isSerial && (productQty > 1 || serialCount > 1);

  /// Whether the order cannot be finished until a lot/serial is set.
  ///
  /// 17/18 refuse (*You need to supply a Lot/Serial Number…*) and 19 stops after
  /// generating one. 20's `button_mark_done` creates the missing lot(s) itself
  /// (`lot_producing_ids = [Command.create(_prepare_stock_lot_values())]`), so
  /// leaving the field empty is fine there.
  bool get requiredToFinish => major < 20;

  /// The lot can be picked/typed.
  ///
  /// On 19 the tags field is read-only once a lot is set (`readonly=
  /// "lot_producing_ids"`): it has to be cleared first.
  bool get canPick => isOpen && !showsSerialCount && !(usesManyLots && hasLots);

  /// A *Generate* button applies.
  bool get canGenerate {
    if (!isOpen || !isTracked) return false;
    if (!usesManyLots) return !hasLots;
    if (isLot) return !hasLots;
    if (!hasLots) return true;
    // Serial with numbers already set: the secondary button that adds or edits
    // them. 19 offers it when qty != 1; 20 (`Edit Serial Numbers`) when more
    // than one unit or serial number is involved.
    return major >= 20 ? (productQty > 1 || serialCount > 1) : productQty != 1;
  }

  /// The lot can be cleared.
  bool get canClear {
    if (!hasLots || !isOpen) return false;
    if (!usesManyLots) return true;
    // 20 also refuses once several serial numbers are set, even for a quantity
    // that has since dropped to 1.
    return major >= 20 ? !showsSerialCount : !isSerialBatch;
  }

  /// A *Mass Produce* button applies (Odoo 17's header button).
  ///
  /// The flag is the server's own `show_serial_mass_produce` compute, which
  /// already checks state, serial tracking and the produced quantity. Later
  /// versions dropped the field (18 reaches the wizard from *Mark as Done*, 19
  /// from *Generate Serial*), so it is simply absent there.
  bool get canMassProduce => isOpen && showSerialMassProduce;

  /// Label of the Generate button, worded as each version's form view words it.
  String get generateLabel {
    if (major >= 20) {
      if (isSerial) {
        return hasLots ? 'Edit Serial Numbers' : 'Generate Serial Numbers';
      }
      if (isLot) return 'Generate Lot Number';
      return 'Generate';
    }
    if (isSerial) return 'Generate Serial';
    if (isLot) return 'Generate Lot';
    return 'Generate';
  }

  /// Label of the field.
  String get fieldLabel => 'Lot/Serial Number';

  // ── Parsing helpers ────────────────────────────────────────────────

  static double _number(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  static String _text(dynamic value, {required String fallback}) {
    // Odoo reports an empty selection as `false`.
    if (value is String && value.isNotEmpty) return value;
    return fallback;
  }

  static int? _many2oneId(dynamic value) {
    if (value is List && value.isNotEmpty && value.first is int) {
      return value.first as int;
    }
    if (value is int) return value;
    return null;
  }

  /// The first lot id of [mo], whichever field this server uses — what Odoo
  /// itself passes as `default_lot_id` to the Unbuild wizard.
  static int? primaryLotId(Map<dynamic, dynamic> mo) {
    final single = mo['lot_producing_id'];
    if (single is List && single.isNotEmpty && single.first is int) {
      return single.first as int;
    }
    final many = mo['lot_producing_ids'];
    if (many is List) {
      for (final id in many) {
        if (id is int) return id;
      }
    }
    return null;
  }
}
