import '../models/bom.dart';
import '../models/product.dart';
import '../models/user_model.dart';
import 'mo_form_service.dart';

/// Looks up on the server what a picker's loaded list may not have.
typedef PickerSearch =
    Future<List<Map<String, dynamic>>> Function(String query);

/// The server search of each picker, or null while the list it was given is
/// complete: below [MoFormService.pickerLimit] nothing was left out, and
/// filtering on the device finds everything.
class PickerSearches {
  const PickerSearches._();

  static PickerSearch? products(List<Product> loaded) => _isComplete(loaded)
      ? null
      : (query) async => [
          for (final p in await MoFormService().searchProducts(query))
            p.toJson(),
        ];

  static PickerSearch? boms(List<Bom> loaded) => _isComplete(loaded)
      ? null
      : (query) async => [
          for (final b in await MoFormService().searchBoms(query)) b.toJson(),
        ];

  static PickerSearch? users(List<UserModel> loaded) => _isComplete(loaded)
      ? null
      : (query) async => [
          for (final u in await MoFormService().searchUsers(query)) u.toJson(),
        ];

  static bool _isComplete(List<Object> loaded) =>
      loaded.length < MoFormService.pickerLimit;
}
