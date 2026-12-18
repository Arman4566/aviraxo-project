import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:share_plus/share_plus.dart';

import '../../core/api_client.dart';
import '../../core/messenger.dart';
import '../../data/repositories/inventory_repo.dart';
import '../../data/repositories/party_repo.dart';
import '../../l10n/auto_translate.dart';
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';

/// Settings > Import / Export.
/// Export: one Excel workbook with every kind of record (items, parties, sales, purchases, payments, expenses), to share or save.
/// Import: pick an Excel/CSV file; the app checks it, shows what will happen, then adds the items and parties to this account.
class DataTransferScreen extends StatefulWidget {
  const DataTransferScreen({super.key});
  @override
  State<DataTransferScreen> createState() => _DataTransferScreenState();
}

class _DataTransferScreenState extends State<DataTransferScreen> {
  bool _busy = false;
  String? _error;

  // export
  Uint8List? _file;
  String _fileName = '';

  // import
  String? _pickedName;
  String? _b64;
  String _mode = 'skip';
  Map<String, dynamic>? _preview;
  Map<String, dynamic>? _result;

  String _stamp() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  String _clean(Object e) => e.toString().replaceFirst('Exception: ', '');

  Future<void> _export() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _file = null;
    });
    try {
      final bytes = Uint8List.fromList(await ApiClient.I.getBytes('/import/export-all', timeout: const Duration(seconds: 120)));
      if (!mounted) return;
      setState(() {
        _file = bytes;
        _fileName = 'aviraxo-all-data-${_stamp()}.xlsx';
      });
    } catch (e) {
      if (mounted) setState(() => _error = _clean(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _xlsxMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  Future<void> _share() async {
    final f = _file;
    if (f == null) return;
    try {
      await Share.shareXFiles([XFile.fromData(f, mimeType: _xlsxMime)], fileNameOverrides: [_fileName]);
    } catch (e) {
      AppMessenger.error(_clean(e));
    }
  }

  Future<void> _save() async {
    final f = _file;
    if (f == null) return;
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save Excel file',
        fileName: _fileName,
        bytes: f,
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
      );
      if (path != null) AppMessenger.info('Saved $_fileName');
    } catch (e) {
      AppMessenger.error(_clean(e));
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    // Any file type is offered on purpose: with a type filter Android hides Excel files that other apps saved with an
    // unusual type (WhatsApp, Downloads, email). The extension is checked after the file is chosen.
    FilePickerResult? res;
    try {
      res = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the file picker: ${e.toString().replaceFirst('Exception: ', '')}');
      return;
    }
    final f = res?.files.single;
    if (f == null) return;
    final lower = f.name.toLowerCase();
    if (!lower.endsWith('.xlsx') && !lower.endsWith('.csv')) {
      setState(() => _error = 'Please choose an Excel (.xlsx) or CSV file. "${f.name}" is a different type. If your file is .xls, open it in Excel or Google Sheets and save it as .xlsx first.');
      return;
    }
    if (f.bytes == null) {
      setState(() => _error = 'Could not read that file. Move it to your phone\'s Downloads folder and choose it again.');
      return;
    }
    if (f.bytes!.length > 5 * 1024 * 1024) {
      setState(() => _error = 'That file is bigger than 5 MB. Split it into smaller files.');
      return;
    }
    setState(() {
      _pickedName = f.name;
      _b64 = base64Encode(f.bytes!);
      _preview = null;
      _result = null;
    });
    await _runPreview();
  }

  Future<void> _runPreview() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ApiClient.I.post('/import/preview-all', {'file_base64': _b64, 'file_name': _pickedName, 'mode': _mode});
      if (mounted) setState(() => _preview = r);
    } catch (e) {
      if (mounted) setState(() => _error = _clean(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int _n(Map? m, String k) => ((m?[k] ?? 0) as num).toInt();

  int get _importable {
    var t = 0;
    for (final k in ['items', 'parties']) {
      final s = (_preview?[k] as Map?)?['summary'] as Map?;
      t += _n(s, 'ok') + (_mode == 'update' ? _n(s, 'exists') : 0);
    }
    return t;
  }

  Future<void> _commit() async {
    if (_busy || _b64 == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ApiClient.I.post('/import/commit-all', {'file_base64': _b64, 'file_name': _pickedName, 'mode': _mode});
      await Future.wait([InventoryRepo().refresh(), PartyRepo().refresh()]);
      if (mounted) {
        setState(() {
          _result = r;
          _preview = null;
          _b64 = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _clean(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: GPColors.line)),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import / Export', style: TextStyle(fontWeight: FontWeight.w900))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.file_download_rounded, color: GPColors.primary),
            const SizedBox(width: 8),
            const Expanded(child: Text('Export', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
          ]),
          const SizedBox(height: 6),
          Text(
            'Creates one Excel file with all your data: items, customers and suppliers, sales invoices and their items, purchases, payments and expenses. '
            'Use it as a backup or to move your data to another app such as Vyapar.',
            style: TextStyle(color: GPColors.ink2),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary, elevation: 0),
              onPressed: _busy ? null : _export,
              icon: const Icon(Icons.table_view_rounded),
              label: Text(_file == null ? 'Export to Excel' : 'Export again', style: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
          if (_file != null) ...[
            const SizedBox(height: 12),
            Text('$_fileName is ready (${(_file!.length / 1024).toStringAsFixed(0)} KB).', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _share, icon: const Icon(Icons.share_rounded, size: 18), label: const Text('Share'))),
              const SizedBox(width: 10),
              Expanded(child: OutlinedButton.icon(onPressed: _save, icon: const Icon(Icons.download_rounded, size: 18), label: const Text('Download'))),
            ]),
          ],
        ])),
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.file_upload_rounded, color: GPColors.primary),
            const SizedBox(width: 8),
            const Expanded(child: Text('Import', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
          ]),
          const SizedBox(height: 6),
          Text(
            'Choose an Excel (.xlsx) or CSV file. Items and customers/suppliers in it are added to this account. '
            'A file exported from Aviraxo works as it is. Sales and purchase history is not imported.',
            style: TextStyle(color: GPColors.ink2),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(_mode),
            initialValue: _mode,
            isExpanded: true,
            decoration: InputDecoration(labelText: trs('If the same name already exists')),
            items: const [
              DropdownMenuItem(value: 'skip', child: Text('Skip it')),
              DropdownMenuItem(value: 'update', child: Text('Update it with the file')),
            ],
            onChanged: _busy ? null : (v) {
              setState(() => _mode = v ?? _mode);
            },
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: GPColors.commit, foregroundColor: GPColors.onPrimary, elevation: 0),
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(_pickedName == null ? 'Import from Excel' : 'Choose a different file', style: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
          if (_pickedName != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_pickedName!, style: TextStyle(color: GPColors.ink2))),
        ])),
        if (_busy) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
        if (_error != null) _card(Text(_error!, style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700))),
        if (_preview != null) _previewCard(),
        if (_result != null) _resultCard(),
      ]),
    );
  }

  Widget _section(String title, Map? p) {
    if (p == null) return const SizedBox.shrink();
    final s = (p['summary'] as Map?) ?? const {};
    final rows = [for (final r in (p['rows'] as List? ?? const [])) r as Map];
    final bad = rows.where((r) => r['status'] == 'error' || r['status'] == 'duplicate').toList();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        Text(
          '${_n(s, 'total')} rows: ${_n(s, 'ok')} new • ${_n(s, 'exists')} already exist • ${_n(s, 'duplicate') + _n(s, 'error')} with problems',
          style: TextStyle(color: GPColors.ink2),
        ),
        for (final r in bad.take(30))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Row ${r['row']}: ${[for (final e in (r['errors'] as List? ?? const [])) '$e'].join('; ')}', style: TextStyle(color: GPColors.danger, fontSize: 12)),
          ),
        if (bad.length > 30) Text('…and ${bad.length - 30} more rows with problems.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
      ]),
    );
  }

  Widget _previewCard() {
    final n = _importable;
    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Check before importing', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _section('Items', _preview!['items'] as Map?),
      _section('Customers & suppliers', _preview!['parties'] as Map?),
      const SizedBox(height: 10),
      Text('Rows with problems are skipped and listed again afterwards. Nothing is saved until you tap Import.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        height: 48,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: GPColors.commit, foregroundColor: GPColors.onPrimary, elevation: 0),
          onPressed: (_busy || n <= 0) ? null : _commit,
          child: Text(n <= 0 ? 'Nothing to import' : 'Import $n ${n == 1 ? 'row' : 'rows'}', style: const TextStyle(fontWeight: FontWeight.w900)),
        ),
      ),
    ]));
  }

  Widget _resultCard() {
    Widget one(String title, Map? m) {
      if (m == null) return const SizedBox.shrink();
      final problems = [for (final p in (m['problems'] as List? ?? const [])) p as Map];
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          Text('${m['created'] ?? 0} added • ${m['updated'] ?? 0} updated • ${m['skipped'] ?? 0} skipped'),
          for (final p in problems.take(20)) Text('Row ${p['row']}: ${p['message']}', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          if (problems.length > 20) Text('…and ${problems.length - 20} more skipped rows.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
        ]),
      );
    }

    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.check_circle_rounded, color: GPColors.success),
        const SizedBox(width: 8),
        const Text('Import finished', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      ]),
      one('Items', _result!['items'] as Map?),
      one('Customers & suppliers', _result!['parties'] as Map?),
    ]));
  }
}
