import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/product_move/product_move_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/product_move/product_move_state.dart';
import '../../models/stock_move.dart';
import '../../service/mo_form_service.dart';
import '../../../../../shared/utils/odoo_error.dart';

/// BLoC responsible for loading and managing detailed stock move line information
/// for the Product Move / Inventory Moves page of a Manufacturing Order (MO).
///
/// Responsibilities:
/// • Loads detailed move lines (including lot/serial numbers) for all
///   component/raw material moves (from `moveProducts`)
/// • Resolves the name of the lot/serial the order produced
/// • Emits loading → loaded (with move lines) or error states
/// • Uses `MoFormService` to fetch move line data from Odoo
class ProductMoveBloc extends Bloc<ProductMoveEvent, ProductMoveState> {
  final List<dynamic> moItem;
  final List<StockMove> moveProducts;

  ProductMoveBloc({required this.moItem, required this.moveProducts})
    : super(ProductMoveInitial()) {
    on<LoadProductMoveEvent>(_onLoadProductMoves);
  }

  /// Handles the initial loading of detailed move line records.
  ///
  /// Flow:
  /// 1. Emits loading state
  /// 2. Initializes Odoo service client
  /// 3. Loads move lines for each component move (via `move.id`)
  /// 4. Resolves the produced lot/serial name
  /// 5. Emits loaded state
  /// 6. On any error (network, parsing, Odoo failure) → emits error state
  Future<void> _onLoadProductMoves(
    LoadProductMoveEvent event,
    Emitter<ProductMoveState> emit,
  ) async {
    emit(ProductMoveLoading());

    try {
      final odooMoService = MoFormService();
      await odooMoService.initializeClient();

      // ─── Load component move lines ──────────────────────────────────────
      // One entry per component, in `moveProducts` order: the page indexes
      // this list by component. (Finished-product lines used to be prepended
      // here, which shifted every component onto its neighbour's lot.)
      final moveLines = <dynamic>[];
      for (var move in moveProducts) {
        final lines = await odooMoService.loadProductsMoveLine(move.id);
        moveLines.add(lines);
      }

      // `lot_producing_id` up to Odoo 18, `lot_producing_ids` from 19.
      final producedLot = await odooMoService.producedLotLabel(moItem[0]);

      emit(ProductMoveLoaded(moveLines: moveLines, producedLot: producedLot));
    } catch (e) {
      emit(
        ProductMoveError(
          message: odooErrorMessage(
            e,
            fallback: 'Could not load the inventory moves. Please try again.',
          ),
        ),
      );
    }
  }
}
