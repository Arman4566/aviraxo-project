import 'package:flutter/material.dart' hide Text;

import '../../core/messenger.dart';
import '../../data/models/item_entity.dart';
import '../../data/repositories/godown_repo.dart';
import '../../data/repositories/inventory_repo.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';

/// Godown management & stock transfer: add stock locations, see what each holds, move stock between them.
class GodownsScreen extends StatefulWidget {
  const GodownsScreen({super.key});

  @override
  State<GodownsScreen> createState() => _GodownsScreenState();
}

class _GodownsScreenState extends State<GodownsScreen> {
  final _repo = GodownRepo();
  List<Godown>? _godowns;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final g = await _repo.list();
      if (mounted) setState(() { _godowns = g; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<String?> _askName(String title, {String initial = ''}) async {
    final c = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Godown name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    return (name == null || name.isEmpty) ? null : name;
  }

  Future<void> _add() async {
    final name = await _askName('New godown');
    if (name == null) return;
    try {
      await _repo.create(name);
      await _load();
    } catch (e) {
      AppMessenger.error(e);
    }
  }

  Future<void> _rename(Godown g) async {
    final name = await _askName('Rename godown', initial: g.name);
    if (name == null) return;
    try {
      await _repo.rename(g.id, name);
      await _load();
    } catch (e) {
      AppMessenger.error(e);
    }
  }

  Future<void> _delete(Godown g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete godown?'),
        content: Text('"${g.name}" will be removed. A godown that still holds stock cannot be deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.delete(g.id);
      await _load();
    } catch (e) {
      AppMessenger.error(e);
    }
  }

  Future<void> _transfer() async {
    final godowns = _godowns ?? const <Godown>[];
    if (godowns.length < 2) {
      AppMessenger.info('Add a second godown first');
      return;
    }
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TransferSheet(godowns: godowns, repo: _repo),
    );
    if (done == true) {
      AppMessenger.info('Stock transferred');
      await InventoryRepo().refresh();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _godowns;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Godowns', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [IconButton(tooltip: 'Add godown', icon: const Icon(Icons.add_business_rounded), onPressed: _add)],
      ),
      body: list == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final g in list)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: GPColors.line)),
                      child: ListTile(
                        leading: Icon(g.isDefault ? Icons.warehouse_rounded : Icons.store_mall_directory_rounded, color: GPColors.primary),
                        title: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w900)),
                        subtitle: Text('${g.stockUnits.toStringAsFixed(g.stockUnits == g.stockUnits.roundToDouble() ? 0 : 1)} units in stock'
                            '${g.isDefault ? ' • default' : ''}'),
                        trailing: g.isDefault
                            ? null
                            : PopupMenuButton<String>(
                                onSelected: (v) => v == 'rename' ? _rename(g) : _delete(g),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                                ],
                              ),
                      ),
                    ),
                  const SizedBox(height: 70),
                ],
              ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: GPColors.primary,
        foregroundColor: GPColors.onPrimary,
        onPressed: _transfer,
        icon: const Icon(Icons.swap_horiz_rounded),
        label: const Text('Transfer stock', style: TextStyle(fontWeight: FontWeight.w900)),
      ),
    );
  }
}

class _TransferSheet extends StatefulWidget {
  final List<Godown> godowns;
  final GodownRepo repo;
  const _TransferSheet({required this.godowns, required this.repo});

  @override
  State<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<_TransferSheet> {
  final _qty = TextEditingController();
  final _note = TextEditingController();
  List<ItemEntity> _items = [];
  ItemEntity? _item;
  late int _from = widget.godowns.first.id;
  late int _to = widget.godowns[1].id;
  List<GodownStock> _stock = [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    InventoryRepo().getAll().then((all) {
      if (mounted) setState(() => _items = all.where((i) => i.stockEnabled).toList());
    });
  }

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickItem(ItemEntity? it) async {
    setState(() { _item = it; _stock = []; });
    if (it == null) return;
    try {
      final s = await widget.repo.stock(itemId: it.id);
      if (mounted) setState(() => _stock = s);
    } catch (_) {}
  }

  double _have(int godownId) => _stock.where((s) => s.godownId == godownId).fold(0.0, (a, s) => a + s.qty);

  Future<void> _save() async {
    final q = double.tryParse(_qty.text.trim()) ?? 0;
    if (_item == null) return setState(() => _error = 'Choose an item');
    if (_from == _to) return setState(() => _error = 'Choose two different godowns');
    if (q <= 0) return setState(() => _error = 'Enter a quantity');
    setState(() { _busy = true; _error = null; });
    try {
      await widget.repo.transfer(fromId: _from, toId: _to, itemId: _item!.id, qty: q, note: _note.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.toString().replaceFirst('Exception: ', ''); });
    }
  }

  @override
  Widget build(BuildContext context) {
    DropdownButtonFormField<int> godownPicker(String label, int value, ValueChanged<int> on) => DropdownButtonFormField<int>(
          initialValue: value,
          decoration: InputDecoration(labelText: label),
          items: [for (final g in widget.godowns) DropdownMenuItem(value: g.id, child: Text('${g.name}  (${_item == null ? '-' : _have(g.id).toStringAsFixed(0)})'))],
          onChanged: (v) { if (v != null) setState(() => on(v)); },
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Transfer stock', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
          const SizedBox(height: 12),
          DropdownButtonFormField<ItemEntity>(
            initialValue: _item,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Item'),
            items: [for (final i in _items) DropdownMenuItem(value: i, child: Text(i.name, overflow: TextOverflow.ellipsis))],
            onChanged: _pickItem,
          ),
          const SizedBox(height: 10),
          godownPicker('From godown', _from, (v) => _from = v),
          const SizedBox(height: 10),
          godownPicker('To godown', _to, (v) => _to = v),
          const SizedBox(height: 10),
          TextField(controller: _qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Quantity')),
          const SizedBox(height: 10),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700))),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: GPColors.commit, foregroundColor: GPColors.onPrimary, elevation: 0),
              onPressed: _busy ? null : _save,
              child: const Text('Transfer', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ]),
      ),
    );
  }
}
