import 'package:flutter/material.dart' hide Text;
import '../../l10n/gtext.dart';
import '../../models/onboarding_data.dart';
import '../../theme/gp_colors.dart';
import '../../data/models/app_settings.dart';
import '../../data/repositories/app_settings_repo.dart';
import 'tax_list_screen.dart';

class TaxSettingsScreen extends StatefulWidget {
  final OnboardingData data;
  const TaxSettingsScreen({super.key, required this.data});

  @override
  State<TaxSettingsScreen> createState() => _TaxSettingsScreenState();
}

class _TaxSettingsScreenState extends State<TaxSettingsScreen> {
  final _repo = AppSettingsRepo.I;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: _repo.watchSettings(),
      builder: (context, snap) {
        final gstType = snap.data?.draft?.gstType ?? "Within State";

        return Scaffold(
          appBar: AppBar(
            title: const Text("Tax & GST", style: TextStyle(fontWeight: FontWeight.w900)),
                      ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("Tax List", style: TextStyle(fontWeight: FontWeight.w900)),
                subtitle: Text((snap.data?.taxRates ?? const [0, 5, 12, 18, 28]).map((r) => "$r%").join("  ")),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TaxListScreen())),
              ),
              const Divider(),

              const Text("GST Details", style: TextStyle(fontWeight: FontWeight.w900)),
              _field("GSTIN", widget.data.gstin ?? "Not set"),
              _field("Business State", widget.data.state ?? "Not set"),

              const Divider(),

              const Text("GST Behavior", style: TextStyle(fontWeight: FontWeight.w900)),
              RadioGroup<String>(
                groupValue: gstType,
                onChanged: (v) { if (v != null) _repo.setGstType(v); },
                child: Column(children: [
              RadioListTile(
                value: "Within State",
                title: const Text("CGST + SGST (Within State)"),
              ),
              RadioListTile(
                value: "Inter State",
                title: const Text("IGST (Inter State)"),
              ),
                ]),
              ),

              const Divider(),

              const Text("Invoice Tax Display", style: TextStyle(fontWeight: FontWeight.w900)),
              SwitchListTile(
                value: snap.data?.showGstBreakup ?? true,
                onChanged: (v) => _repo.update((x) => x.showGstBreakup = v),
                title: const Text("Show CGST / SGST / IGST breakup"),
                subtitle: const Text("On the invoice PDF"),
              ),
              SwitchListTile(
                value: snap.data?.showHsnSac ?? true,
                onChanged: (v) => _repo.update((x) => x.showHsnSac = v),
                title: const Text("Show HSN / SAC code"),
                subtitle: const Text("Under each item on the invoice PDF"),
              ),

              const Divider(),

              const Text("Taxes & GST options", style: TextStyle(fontWeight: FontWeight.w900)),
              _sw(snap.data?.additionalCess ?? true, (x, v) => x.additionalCess = v, "Additional CESS", "Cess % and flat cess on each sale item"),
              _sw(snap.data?.reverseCharge ?? false, (x, v) => x.reverseCharge = v, "Reverse Charge", "Mark sales where the buyer pays the GST"),
              _sw(snap.data?.stateOfSupply ?? true, (x, v) => x.stateOfSupply = v, "State of Supply", "Decides CGST+SGST or IGST from the customer's state"),
              _sw(snap.data?.eWayBill ?? true, (x, v) => x.eWayBill = v, "E-Way Bill No.", "Ask for the 12-digit E-Way bill number on a sale"),
              _sw(snap.data?.compositeScheme ?? false, (x, v) => x.compositeScheme = v, "Composite Scheme",
                  "You pay GST at a fixed rate, so invoices charge no GST"),
              _sw(snap.data?.enableTcs ?? false, (x, v) => x.enableTcs = v, "Enable TCS", "Tax collected at source: added to the invoice total"),
              _sw(snap.data?.enableTds ?? false, (x, v) => x.enableTds = v, "Enable TDS", "Tax deducted at source by the buyer: deducted from the invoice total"),
            ],
          ),
        );
      },
    );
  }

  Widget _sw(bool value, void Function(AppSettings s, bool v) set, String title, String subtitle) {
    return SwitchListTile(
      value: value,
      onChanged: (v) => _repo.update((x) => set(x, v)),
      title: Text(title),
      subtitle: Text(subtitle),
    );
  }

  Widget _field(String label, String value) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: GPColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(value, style: TextStyle(color: GPColors.ink2)),
      ]),
    );
  }
}
