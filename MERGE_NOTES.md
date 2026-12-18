# Merge notes
Base: lib-updated.zip (latest, round 2). Matches all 7 screenshots: Sale (Credit/Cash, godown, Pmt terms/Due, E-Way),
Add Item (Batch/MRP/Mfg/Exp/Model/Size, Totals & Taxes, CESS), Cash In-Hand (Bank Transfer / Adjust Cash),
General (decimals, date format, theme, security, multifirm, godown), Taxes & GST (CESS, reverse charge, TCS, TDS).
Patch zips (sale_features, cash_in_hand, settings_tax, item_details_cess) are older versions of the same files and use a
different model (cessPercent, cash/ folder, inv_sale_details.dart). They are superseded and NOT copied.
Backend: not included. Keep your own backend (CHANGES.md version, npm run migrate). The patch backends are older and use cess_percent, not cess_rate.
Aviraxo_Web_Prompts: separate website project, not part of the app.
