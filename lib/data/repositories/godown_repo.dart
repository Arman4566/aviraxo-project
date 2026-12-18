import '../../core/api_client.dart';

class Godown {
  final int id;
  final String name;
  final String address;
  final bool isDefault;
  final double stockUnits;
  Godown({required this.id, required this.name, required this.address, required this.isDefault, required this.stockUnits});

  factory Godown.fromJson(Map<String, dynamic> j) => Godown(
        id: (j['id'] as num).toInt(),
        name: (j['name'] ?? '') as String,
        address: (j['address'] ?? '') as String,
        isDefault: (j['is_default'] ?? false) as bool,
        stockUnits: double.tryParse('${j['stock_units'] ?? 0}') ?? 0,
      );
}

/// One item's quantity in one godown.
class GodownStock {
  final int itemId;
  final String itemName;
  final String unit;
  final int godownId;
  final String godownName;
  final double qty;
  GodownStock({required this.itemId, required this.itemName, required this.unit, required this.godownId, required this.godownName, required this.qty});

  factory GodownStock.fromJson(Map<String, dynamic> j) => GodownStock(
        itemId: (j['item_id'] as num).toInt(),
        itemName: (j['name'] ?? '') as String,
        unit: (j['unit'] ?? '') as String,
        godownId: (j['godown_id'] as num).toInt(),
        godownName: (j['godown_name'] ?? '') as String,
        qty: double.tryParse('${j['qty'] ?? 0}') ?? 0,
      );
}

/// Godowns (stock locations) and stock transfer. The server keeps one stock ledger; a godown is a tag on each movement.
class GodownRepo {
  Future<List<Godown>> list() async {
    final r = await ApiClient.I.get('/godowns');
    return (r['godowns'] as List).map((j) => Godown.fromJson(j as Map<String, dynamic>)).toList();
  }

  Future<Godown> create(String name, {String address = ''}) async {
    final r = await ApiClient.I.post('/godowns', {'name': name, 'address': address});
    return Godown.fromJson(r['godown'] as Map<String, dynamic>);
  }

  Future<void> rename(int id, String name) => ApiClient.I.put('/godowns/$id', {'name': name});

  Future<void> delete(int id) => ApiClient.I.delete('/godowns/$id');

  Future<List<GodownStock>> stock({int? itemId}) async {
    final r = await ApiClient.I.get('/godowns/stock', query: {if (itemId != null) 'item_id': itemId});
    return (r['stock'] as List).map((j) => GodownStock.fromJson(j as Map<String, dynamic>)).toList();
  }

  Future<void> transfer({required int fromId, required int toId, required int itemId, required double qty, String note = ''}) =>
      ApiClient.I.post('/godowns/transfer', {
        'from_godown_id': fromId,
        'to_godown_id': toId,
        'item_id': itemId,
        'qty': qty,
        'note': note,
      });
}
