import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:share_plus/share_plus.dart';

import '../core/api_client.dart';
import '../data/repositories/inventory_repo.dart';
import '../data/repositories/party_repo.dart';
import '../l10n/auto_translate.dart';
import '../l10n/gtext.dart';
import '../theme/gp_colors.dart';

/// Bring items or customers/suppliers in from an Excel (.xlsx) or CSV file.
/// Flow: download the template, fill it in, choose the file, check the preview (errors are listed row by row), then import.
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});
  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  String _type = 'items';
  String _mode = 'skip';
  bool _busy = false;
  String? _error;
  String? _fileName;
  String? _b64;
  Map<String, dynamic>? _preview;
  Map<String, dynamic>? _result;

  String get _label => _type == 'items' ? 'items' : 'customers & suppliers';

  void _reset() {
    _fileName = null;
    _b64 = null;
    _preview = null;
    _result = null;
    _error = null;
  }

  Future<void> _template() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = Uint8List.fromList(await ApiClient.I.getBytes('/import/template', query: {'type': _type}));
      await Share.shareXFiles(
        [XFile.fromData(bytes, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')],
        fileNameOverrides: ['aviraxo-$_type-template.xlsx'],
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() async {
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
      _reset();
      _fileName = f.name;
      _b64 = base64Encode(f.bytes!);
      _busy = true;
    });
    try {
      final r = await ApiClient.I.post('/import/preview', {'type': _type, 'file_base64': _b64, 'file_name': f.name, 'mode': _mode});
      if (mounted) setState(() => _preview = r);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _commit() async {
    if (_busy || _b64 == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ApiClient.I.post('/import/commit', {'type': _type, 'file_base64': _b64, 'file_name': _fileName, 'mode': _mode});
      await Future.wait([InventoryRepo().refresh(), PartyRepo().refresh()]);
      if (mounted) {
        setState(() {
          _result = r;
          _preview = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: GPColors.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: GPColors.line)),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    final sum = (p?['summary'] as Map?) ?? const {};
    final importable = ((sum['ok'] ?? 0) as num) + (_mode == 'update' ? ((sum['exists'] ?? 0) as num) : 0);
    return Scaffold(
      appBar: AppBar(title: const Text('Import from Excel')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('1. What are you importing?', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'items', label: Text('Items'), icon: Icon(Icons.inventory_2_rounded)),
              ButtonSegment(value: 'parties', label: Text('Parties'), icon: Icon(Icons.groups_rounded)),
            ],
            selected: {_type},
            onSelectionChanged: _busy ? null : (s) => setState(() {
                  _type = s.first;
                  _reset();
                }),
          ),
          const SizedBox(height: 12),
          const Text('2. Download the template and fill it in', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text('Keep the header row. Columns marked * are required. The template has an example row and instructions.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _busy ? null : _template, icon: const Icon(Icons.download_rounded), label: const Text('Download template')),
          const SizedBox(height: 12),
          const Text('3. Choose your file', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey(_mode),
            initialValue: _mode,
            isExpanded: true,
            decoration: InputDecoration(labelText: trs('If a $_label with the same name already exists')),
            items: const [
              DropdownMenuItem(value: 'skip', child: Text('Skip it')),
              DropdownMenuItem(value: 'update', child: Text('Update it with the file')),
            ],
            onChanged: _busy ? null : (v) => setState(() => _mode = v ?? _mode),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _busy ? null : _pick, icon: const Icon(Icons.upload_file_rounded), label: Text(_fileName == null ? 'Choose .xlsx or .csv file' : 'Choose a different file')),
          if (_fileName != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_fileName!, style: TextStyle(color: GPColors.ink2))),
        ])),
        if (_busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (_error != null)
          _card(Text(_error!, style: TextStyle(color: GPColors.danger, fontWeight: FontWeight.w700))),
        if (p != null) ..._previewCards(p, sum, importable),
        if (_result != null) _resultCard(_result!),
      ]),
    );
  }

  List<Widget> _previewCards(Map<String, dynamic> p, Map sum, num importable) {
    final rows = [for (final r in (p['rows'] as List)) r as Map];
    final ignored = [for (final c in (p['ignored_columns'] as List? ?? const [])) '$c'];
    Widget chip(String t, Color c) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
          child: Text(t, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: c)),
        );
    return [
      _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('4. Check the preview', style: TextStyle(fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          chip('${sum['total'] ?? 0} rows', GPColors.ink2),
          chip('${sum['ok'] ?? 0} ready', GPColors.success),
          chip('${sum['exists'] ?? 0} already exist', GPColors.warning),
          chip('${sum['duplicate'] ?? 0} repeated in file', GPColors.warning),
          chip('${sum['error'] ?? 0} with errors', GPColors.danger),
        ]),
        if (ignored.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Columns not recognised and ignored: ${ignored.join(', ')}', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
          ),
        const SizedBox(height: 10),
        for (final r in rows.take(300)) _rowTile(r),
        if (((sum['total'] ?? 0) as num) > 300)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('Showing the first 300 rows. All rows are imported.', style: TextStyle(color: GPColors.ink2, fontSize: 12))),
        const SizedBox(height: 12),
        Text('Rows with errors are skipped and listed again after the import. Nothing is written until you tap Import.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: GPColors.primary, foregroundColor: GPColors.onPrimary, elevation: 0),
            onPressed: (_busy || importable <= 0) ? null : _commit,
            child: Text(importable <= 0 ? 'Nothing to import' : 'Import ${importable.toInt()} ${importable == 1 ? 'row' : 'rows'}', style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
        ),
      ])),
    ];
  }

  Widget _rowTile(Map r) {
    final status = '${r['status']}';
    final errs = [for (final e in (r['errors'] as List? ?? const [])) '$e'];
    final data = (r['data'] as Map?) ?? const {};
    final color = status == 'ok' ? GPColors.success : (status == 'error' ? GPColors.danger : GPColors.warning);
    final name = '${data['name'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.35))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 44, child: Text('Row ${r['row']}', style: TextStyle(color: GPColors.ink2, fontSize: 12))),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name.isEmpty ? '(no name)' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (errs.isNotEmpty) Text(errs.join('; '), style: TextStyle(color: color, fontSize: 12)),
            if (status == 'exists' && errs.isEmpty) Text(_mode == 'update' ? 'Already exists, will be updated' : 'Already exists, will be skipped', style: TextStyle(color: color, fontSize: 12)),
          ]),
        ),
      ]),
    );
  }

  Widget _resultCard(Map r) {
    final problems = [for (final p in (r['problems'] as List? ?? const [])) p as Map];
    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.check_circle_rounded, color: GPColors.success),
        const SizedBox(width: 8),
        const Text('Import finished', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      ]),
      const SizedBox(height: 8),
      Text('${r['created'] ?? 0} added • ${r['updated'] ?? 0} updated • ${r['skipped'] ?? 0} skipped'),
      if (problems.isNotEmpty) ...[
        const SizedBox(height: 10),
        const Text('Skipped rows', style: TextStyle(fontWeight: FontWeight.w800)),
        for (final p in problems) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Row ${p['row']}: ${p['message']}', style: TextStyle(color: GPColors.ink2, fontSize: 13))),
        const SizedBox(height: 6),
        Text('Fix these rows in your file and import the file again. Rows already added are skipped the second time.', style: TextStyle(color: GPColors.ink2, fontSize: 12)),
      ],
      const SizedBox(height: 10),
      OutlinedButton(onPressed: () => setState(_reset), child: const Text('Import another file')),
    ]));
  }
}
