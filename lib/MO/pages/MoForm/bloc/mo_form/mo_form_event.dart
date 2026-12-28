import 'dart:async';

import 'package:equatable/equatable.dart';

import '../../../../../shared/models/scrap_result.dart';
import '../../models/produce_outcome.dart';
import '../../models/unbuild_outcome.dart';

/// Base class for all events in the Manufacturing Order (MO) form BLoC.
///
/// All events must extend this class and implement proper `props` for correct
/// equality comparison (used by `flutter_bloc` to detect state changes).
abstract class MoFormEvent extends Equatable {
  const MoFormEvent();

  @override
  List<Object?> get props => [];
}

/// Triggers initial loading (or full refresh) of all data needed for the MO form.
///
/// Usually dispatched when entering the MO detail screen.
class LoadMoFormData extends MoFormEvent {
  final int moId;

  const LoadMoFormData(this.moId);

  @override
  List<Object?> get props => [moId];
}

/// Re-reads everything the MO screen shows (header, components, work orders,
/// scraps, unbuilds) without covering the page with the loading shimmer.
///
/// For actions performed outside the bloc (e.g. a work-order button) so the
/// rest of the screen picks up what they changed on the server.
class RefreshMoFormData extends MoFormEvent {
  final int moId;

  /// Completed once the reload is over, whatever it found — for the page's
  /// pull-to-refresh spinner, which has to know when to stop.
  final Completer<void>? done;

  const RefreshMoFormData(this.moId, {this.done});

  @override
  List<Object?> get props => [moId];
}

/// Periodic tick event (fired every second) to increment duration of all running work orders.
///
/// Dispatched automatically by the global timer when at least one work order is in progress.
class TickWorkOrder extends MoFormEvent {}

/// Updates one or more header fields of the manufacturing order (product, quantity, dates, responsible, BOM…).
class UpdateManufacturingDetails extends MoFormEvent {
  /// Map of fields to update (Odoo-style field names as keys)
  final Map<String, dynamic> updatedDetails;
  final int moId;

  const UpdateManufacturingDetails(this.updatedDetails, this.moId);

  @override
  List<Object?> get props => [updatedDetails, moId];
}

/// Starts a work order (sets it to "In Progress" on backend and begins local timer tracking).
class StartWorkOrder extends MoFormEvent {
  final int moId;
  final int workOrderId;

  const StartWorkOrder(this.moId, this.workOrderId);

  @override
  List<Object?> get props => [moId, workOrderId];
}

/// Pauses a running work order (stops timer counting and updates backend).
class PauseWorkOrder extends MoFormEvent {
  final int moId;
  final int workOrderId;

  const PauseWorkOrder(this.moId, this.workOrderId);

  @override
  List<Object?> get props => [moId, workOrderId];
}

/// Marks a work order as completed ("Done") and stops local timer tracking.
class StopWorkOrder extends MoFormEvent {
  final int moId;
  final int workOrderId;

  const StopWorkOrder(this.moId, this.workOrderId);

  @override
  List<Object?> get props => [moId, workOrderId];
}

/// Blocks a work order (registers a stop/block at a work center with reason & description).
class BlockWorkOrder extends MoFormEvent {
  final int moId;
  final int workOrderId;
  final int? workCenterId;
  final int? reasonId;
  final String? description;

  const BlockWorkOrder({
    required this.moId,
    required this.workOrderId,
    this.workCenterId,
    this.reasonId,
    this.description,
  });

  @override
  List<Object?> get props => [
    moId,
    workOrderId,
    workCenterId,
    reasonId,
    description,
  ];
}

/// Removes block status from a work order at the specified work center.
class UnblockWorkOrder extends MoFormEvent {
  final int moId;
  final int workOrderId;
  final int? workCenterId;

  const UnblockWorkOrder(this.moId, this.workOrderId, this.workCenterId);

  @override
  List<Object?> get props => [moId, workOrderId, workCenterId];
}

/// Triggers scrapping of one or more components/materials of the MO.
class ScrapMo extends MoFormEvent {
  final Map<String, dynamic> scrapDetails;

  const ScrapMo(this.scrapDetails);

  @override
  List<Object?> get props => [scrapDetails];
}

/// Confirms a scrap that Odoo flagged as exceeding the available quantity.
///
/// Emitted after the user accepts the `stock.warn.insufficient.qty.scrap`
/// confirmation raised by [ScrapMo].
class ConfirmInsufficientScrap extends MoFormEvent {
  final InsufficientScrapWarning warning;
  final int moId;

  const ConfirmInsufficientScrap(this.warning, this.moId);

  @override
  List<Object?> get props => [warning, moId];
}

/// Dismisses the pending insufficient-quantity confirmation without scrapping.
///
/// The draft `stock.scrap` record created for it is removed again, matching the
/// wizard's Discard button.
class DismissInsufficientScrap extends MoFormEvent {
  final InsufficientScrapWarning warning;

  const DismissInsufficientScrap(this.warning);

  @override
  List<Object?> get props => [warning];
}

/// Clears the current error so the same snackbar is not shown twice.
class ClearMoFormError extends MoFormEvent {
  const ClearMoFormError();
}

/// Clears the current success message so the same snackbar is not shown twice.
class ClearMoFormSuccess extends MoFormEvent {
  const ClearMoFormSuccess();
}

/// Marks the entire manufacturing order as fully produced ("Produce All").
class ProduceAllMo extends MoFormEvent {
  final List<dynamic> moItem;

  const ProduceAllMo(this.moItem);

  @override
  List<Object?> get props => [moItem];
}

/// Performs an unbuild operation (reverse production / disassemble finished goods).
///
/// [quantity] is how much to unbuild; null for Odoo's default (what the order
/// produced).
class UnbuildMo extends MoFormEvent {
  final List<dynamic> moItem;
  final double? quantity;

  const UnbuildMo(this.moItem, {this.quantity});

  @override
  List<Object?> get props => [moItem, quantity];
}

/// *Confirm* on Odoo's *Insufficient Quantity To Unbuild* question.
class ConfirmInsufficientUnbuild extends MoFormEvent {
  final UnbuildNeedsConfirmation warning;
  final int moId;

  const ConfirmInsufficientUnbuild(this.warning, this.moId);

  @override
  List<Object?> get props => [warning, moId];
}

/// *Discard* on that question: the draft unbuild is deleted again.
class DismissInsufficientUnbuild extends MoFormEvent {
  final UnbuildNeedsConfirmation warning;

  const DismissInsufficientUnbuild(this.warning);

  @override
  List<Object?> get props => [warning];
}

/// *Produce* with a quantity less than (or equal to) the whole order; Odoo then
/// asks whether to create a backorder for the rest.
class ProduceQuantityMo extends MoFormEvent {
  final int moId;
  final double quantity;

  const ProduceQuantityMo(this.moId, this.quantity);

  @override
  List<Object?> get props => [moId, quantity];
}

/// Sets the form's *Quantity* being produced (`qty_producing`), without
/// producing yet.
class SetQtyProducingMo extends MoFormEvent {
  final int moId;
  final double quantity;

  const SetQtyProducingMo(this.moId, this.quantity);

  @override
  List<Object?> get props => [moId, quantity];
}

/// The page opened [MoFormState.ordersToOpen]; forget them.
class OrdersOpened extends MoFormEvent {
  const OrdersOpened();
}

/// Stars or unstars the order (`priority`).
class ToggleMoPriority extends MoFormEvent {
  final int moId;

  const ToggleMoPriority(this.moId);

  @override
  List<Object?> get props => [moId];
}

/// Re-reads the order if it changed on the server since the last check —
/// sent periodically while the form is open, so changes made in Odoo show up
/// without reopening it.
class SyncMoFormIfChanged extends MoFormEvent {
  final int moId;

  const SyncMoFormIfChanged(this.moId);

  @override
  List<Object?> get props => [moId];
}

/// Cancels the manufacturing order.
class CancelMo extends MoFormEvent {
  final List<dynamic> moItem;

  const CancelMo(this.moItem);

  @override
  List<Object?> get props => [moItem];
}

/// Confirms the manufacturing order (usually moves from Draft → Confirmed).
class ConfirmMo extends MoFormEvent {
  final List<dynamic> moItem;

  const ConfirmMo(this.moItem);

  @override
  List<Object?> get props => [moItem];
}

/// Schedules the work orders of the manufacturing order (Odoo's Plan button).
class PlanMo extends MoFormEvent {
  final List<dynamic> moItem;

  const PlanMo(this.moItem);

  @override
  List<Object?> get props => [moItem];
}

/// Clears the schedule of the work orders (Odoo's Unplan button).
class UnplanMo extends MoFormEvent {
  final List<dynamic> moItem;

  const UnplanMo(this.moItem);

  @override
  List<Object?> get props => [moItem];
}

/// Updates an existing component/stock move line (product, quantity, to-consume flag…).
class UpdateProductMove extends MoFormEvent {
  final int productMoveId;
  final int productId;
  final String productName;
  final double quantity;
  final double toConsume;

  const UpdateProductMove({
    required this.productMoveId,
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.toConsume,
  });

  @override
  List<Object?> get props => [
    productMoveId,
    productId,
    productName,
    quantity,
    toConsume,
  ];
}

/// Adds a new component/product line to the manufacturing order.
class AddProductToLine extends MoFormEvent {
  final int moId;
  final int productId;
  final String productName;
  final double toConsume;
  final double quantity;
  final int moProductId;

  const AddProductToLine({
    required this.moId,
    required this.productId,
    required this.productName,
    required this.toConsume,
    required this.quantity,
    required this.moProductId,
  });

  @override
  List<Object?> get props => [
    moId,
    productId,
    productName,
    toConsume,
    quantity,
    moProductId,
  ];
}

/// Deletes a component/stock move line from the manufacturing order.
class DeleteProductMove extends MoFormEvent {
  final int productMoveId;

  const DeleteProductMove(this.productMoveId);

  @override
  List<Object?> get props => [productMoveId];
}

/// Updates the consumed/picked quantity for a specific component move (real consumption tracking).
class UpdateConsume extends MoFormEvent {
  final int productMoveId;
  final bool picked;

  const UpdateConsume(this.productMoveId, this.picked);

  @override
  List<Object?> get props => [productMoveId, picked];
}

/// Informs the UI which field is currently being edited (used for focus/highlighting).
class UpdateEditingField extends MoFormEvent {
  final String? field;

  const UpdateEditingField(this.field);

  @override
  List<Object?> get props => [field];
}

/// The *Generate* button beside the Lot/Serial Number field
/// (`action_generate_serial`).
///
/// Odoo names the lot itself (product sequence, else the next number after the
/// product's last lot). On Odoo 19 a serial order of several units answers with
/// the serial-numbers wizard instead, which the page then opens.
class GenerateProducingLot extends MoFormEvent {
  final int moId;

  const GenerateProducingLot(this.moId);

  @override
  List<Object?> get props => [moId];
}

/// Picks the lot/serial number the order will produce.
///
/// Pass [lotId] to use an existing lot, or [newName] to use the lot of that
/// name — created when it does not exist, like typing into Odoo's many2one and
/// choosing *Create "…"*.
class SetProducingLot extends MoFormEvent {
  final int moId;
  final int? lotId;
  final String? newName;

  const SetProducingLot(this.moId, {this.lotId, this.newName})
    : assert(
        (lotId == null) != (newName == null),
        'Pass exactly one of lotId or newName',
      );

  @override
  List<Object?> get props => [moId, lotId, newName];
}

/// Empties the Lot/Serial Number field.
class ClearProducingLot extends MoFormEvent {
  final int moId;

  const ClearProducingLot(this.moId);

  @override
  List<Object?> get props => [moId];
}

/// Odoo 17's *Mass Produce* button (`action_serial_mass_produce_wizard`).
class OpenSerialMassProduce extends MoFormEvent {
  final int moId;

  const OpenSerialMassProduce(this.moId);

  @override
  List<Object?> get props => [moId];
}

/// A wizard Odoo raised (backorder, consumption warning, serial numbers) has
/// been answered; [outcome] is how that ended. It may be the next wizard in the
/// chain, an error, or completion.
class ProduceOutcomeReceived extends MoFormEvent {
  final int moId;
  final ProduceOutcome outcome;

  const ProduceOutcomeReceived(this.moId, this.outcome);

  @override
  List<Object?> get props => [moId, outcome];
}

/// The user closed the pending wizard without answering it.
class DismissProduceWizard extends MoFormEvent {
  const DismissProduceWizard();
}
